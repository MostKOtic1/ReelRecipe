import SwiftUI
import SwiftData
import PhotosUI

struct RecipeListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Recipe.created, order: .reverse) private var recipes: [Recipe]
    @State private var importing = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(recipes) { recipe in
                    NavigationLink(recipe.title) { RecipeDetailView(recipe: recipe) }
                }
                .onDelete { $0.forEach { context.delete(recipes[$0]) } }
            }
            .overlay {
                if recipes.isEmpty {
                    ContentUnavailableView("No recipes yet", systemImage: "fork.knife",
                                           description: Text("Tap + to import one from a video."))
                }
            }
            .navigationTitle("Recipes")
            .toolbar { Button("Import", systemImage: "plus") { importing = true } }
            .sheet(isPresented: $importing) { ImportView() }
        }
    }
}

private struct DraftRow: Identifiable {
    let id = UUID()
    var ingredient: Ingredient
}

struct ImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var link = ""
    @State private var caption = ""
    @State private var video: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?
    // Review fields, so mistakes can be fixed before saving.
    @State private var reviewing = false
    @State private var title = ""
    @State private var rows: [DraftRow] = []
    @State private var steps = ""

    var body: some View {
        NavigationStack {
            Form {
                if reviewing { review } else { sources }
                if busy { ProgressView("Reading recipe…") }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(busy)
            .navigationTitle(reviewing ? "Check it" : "Import")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if reviewing {
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
                }
            }
            .onChange(of: video) { _, item in
                guard let item else { return }
                run {
                    guard let picked = try await item.loadTransferable(type: PickedVideo.self) else {
                        throw ImportError("Couldn't open that video.")
                    }
                    defer { try? FileManager.default.removeItem(at: picked.url) }
                    return try await Extractor.text(fromVideo: picked.url)
                }
            }
        }
    }

    @ViewBuilder private var sources: some View {
        Section("TikTok link") {
            TextField("https://…", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Read caption") { run { try await Extractor.tikTokCaption(for: link) } }
                .disabled(link.isEmpty)
        }
        Section("Paste a caption (Instagram or anywhere)") {
            TextEditor(text: $caption).frame(minHeight: 100)
            Button("Make recipe") { run { caption } }.disabled(caption.isEmpty)
        }
        Section("Saved or screen-recorded video") {
            PhotosPicker("Choose video", selection: $video, matching: .videos)
        }
    }

    @ViewBuilder private var review: some View {
        Section("Title") { TextField("Title", text: $title) }
        Section("Ingredients (swipe to remove)") {
            ForEach($rows) { $row in
                HStack {
                    TextField("Qty", value: $row.ingredient.quantity, format: .number)
                        .keyboardType(.decimalPad).frame(width: 55)
                    TextField("Unit", text: $row.ingredient.unit).frame(width: 60)
                    TextField("Name", text: $row.ingredient.name)
                }
            }
            .onDelete { rows.remove(atOffsets: $0) }
            Button("Add ingredient") {
                rows.append(DraftRow(ingredient: Ingredient(name: "", quantity: nil, unit: "")))
            }
        }
        Section("Steps (one per line)") { TextEditor(text: $steps).frame(minHeight: 160) }
    }

    private func run(_ source: @escaping () async throws -> String) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let result = try await Extractor.recipe(from: try await source())
                title = result.title
                rows = result.ingredients.map {
                    DraftRow(ingredient: Ingredient(name: $0.name, quantity: $0.quantity, unit: $0.unit))
                }
                steps = result.steps.joined(separator: "\n")
                reviewing = true
            } catch {
                self.error = error.localizedDescription
                video = nil
            }
        }
    }

    private func save() {
        context.insert(Recipe(title: title,
                              ingredients: rows.map(\.ingredient).filter { !$0.name.isEmpty },
                              steps: steps.split(separator: "\n").map(String.init),
                              sourceLink: link))
        dismiss()
    }
}

struct RecipeDetailView: View {
    @Bindable var recipe: Recipe

    var body: some View {
        List {
            Toggle("Add to shopping list", isOn: $recipe.inShoppingList)
            Section("Ingredients") {
                ForEach(recipe.ingredients.indices, id: \.self) { Text(recipe.ingredients[$0].display) }
            }
            Section("Steps") {
                ForEach(recipe.steps.indices, id: \.self) { Text("\($0 + 1). \(recipe.steps[$0])") }
            }
            if let url = URL(string: recipe.sourceLink), url.scheme == "https" {
                Link("Watch original video", destination: url)
            }
        }
        .navigationTitle(recipe.title)
    }
}
