import SwiftUI
import SwiftData
import EventKit

struct ShoppingListView: View {
    @Query(filter: #Predicate<Recipe> { $0.inShoppingList }) private var recipes: [Recipe]
    @State private var checked = Set<String>()
    @State private var message: String?

    /// Combines matching ingredients (same name and unit) across the chosen recipes.
    private var items: [Ingredient] {
        var merged: [String: Ingredient] = [:]
        for item in recipes.flatMap(\.ingredients) {
            let key = item.name.lowercased() + "|" + item.unit.lowercased()
            if var existing = merged[key] {
                // If either amount is unknown, show no total rather than a wrong one.
                existing.quantity = existing.quantity.flatMap { a in item.quantity.map { a + $0 } }
                merged[key] = existing
            } else {
                merged[key] = item
            }
        }
        return merged.values.sorted { $0.name < $1.name }
    }

    private var remaining: [String] { items.map(\.display).filter { !checked.contains($0) } }

    var body: some View {
        NavigationStack {
            List(items, id: \.self) { item in
                Button {
                    checked.formSymmetricDifference([item.display])
                } label: {
                    Label(item.display, systemImage: checked.contains(item.display) ? "checkmark.circle.fill" : "circle")
                }
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView("Nothing to buy", systemImage: "cart",
                                           description: Text("Turn on \"Add to shopping list\" in a recipe."))
                }
            }
            .navigationTitle("Shopping")
            .toolbar {
                if !remaining.isEmpty {
                    ShareLink(item: remaining.map { "• " + $0 }.joined(separator: "\n"))
                    Button("Add to Reminders", systemImage: "checklist") { Task { await exportToReminders() } }
                }
            }
            .alert(message ?? "", isPresented: .init(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        }
    }

    private func exportToReminders() async {
        let store = EKEventStore()
        do {
            guard try await store.requestFullAccessToReminders(),
                  let list = store.defaultCalendarForNewReminders() else {
                message = "Allow Reminders access in Settings."
                return
            }
            let lines = remaining
            for line in lines {
                let reminder = EKReminder(eventStore: store)
                reminder.title = line
                reminder.calendar = list
                try store.save(reminder, commit: false)
            }
            try store.commit()
            message = "Added \(lines.count) items to Reminders."
        } catch {
            message = error.localizedDescription
        }
    }
}
