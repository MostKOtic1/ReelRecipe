import Foundation
import SwiftData
import FoundationModels

struct Ingredient: Codable, Hashable {
    var name: String
    var quantity: Double?
    var unit: String

    var display: String {
        let amount = quantity.map { $0.formatted(.number.precision(.fractionLength(0...2))) }
        return [amount, unit, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

@Model
final class Recipe {
    var title: String
    var ingredients: [Ingredient]
    var steps: [String]
    var sourceLink: String
    var created = Date()
    var inShoppingList = false

    init(title: String, ingredients: [Ingredient], steps: [String], sourceLink: String) {
        self.title = title
        self.ingredients = ingredients
        self.steps = steps
        self.sourceLink = sourceLink
    }
}

// The shape the on-device model must fill in.
@Generable
struct ExtractedRecipe {
    @Guide(description: "Short dish name")
    var title: String
    var ingredients: [ExtractedIngredient]
    @Guide(description: "Cooking steps in order")
    var steps: [String]
}

@Generable
struct ExtractedIngredient {
    @Guide(description: "Ingredient name only, lowercase")
    var name: String
    @Guide(description: "Amount as a number. Leave empty if the source gives none.")
    var quantity: Double?
    @Guide(description: "Unit such as cup, tbsp, g. Empty string if none.")
    var unit: String
}
