import SwiftUI
import SwiftData

@main
struct ReelRecipeApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Recipes", systemImage: "book") { RecipeListView() }
                Tab("Shopping", systemImage: "cart") { ShoppingListView() }
            }
        }
        .modelContainer(for: Recipe.self)
    }
}
