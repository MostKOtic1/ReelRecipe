import SwiftUI
import SwiftData

@main
struct ReelRecipeApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
            .modelContainer(for: Recipe.self)
    }
}
