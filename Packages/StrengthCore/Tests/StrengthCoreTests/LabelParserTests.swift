import Foundation
import Testing
@testable import StrengthCore

@Suite struct LabelParserTests {
    private func close(_ a: Double?, _ b: Double, _ tol: Double = 0.1) -> Bool {
        guard let a else { return false }
        return abs(a - b) <= tol
    }

    @Test func parsesUSLabel() {
        let lines = [
            "Nutrition Facts",
            "8 servings per container",
            "Serving size 2/3 cup (55g)",
            "Amount per serving",
            "Calories 230",
            "% Daily Value*",
            "Total Fat 8g 10%",
            "Saturated Fat 1g 5%",
            "Trans Fat 0g",
            "Cholesterol 0mg 0%",
            "Sodium 160mg 7%",
            "Total Carbohydrate 37g 13%",
            "Dietary Fiber 4g 14%",
            "Total Sugars 12g",
            "Includes 10g Added Sugars 20%",
            "Protein 3g",
            "*The % Daily Value tells you how much a nutrient in a serving of food contributes to a daily diet.",
            "2,000 calories a day is used for general nutrition advice.",
        ]
        let n = LabelParser.parse(lines)
        #expect(n.servingGrams == 55)
        #expect(n.servingLabel == "2/3 cup")
        #expect(n.per100g == false)
        #expect(n.kcal == 230)
        #expect(n.fat == 8)
        #expect(n.sodiumMg == 160)
        #expect(n.carbs == 37)
        #expect(n.fiber == 4)
        #expect(n.sugar == 12)
        #expect(n.protein == 3)

        let food = n.toFood(name: "Granola")
        #expect(food.source == .label)
        #expect(food.name == "Granola")
        #expect(close(food.kcal, 418.2))
        #expect(close(food.fat, 14.5))
        #expect(close(food.protein, 5.45, 0.01))
        #expect(close(food.sodiumMg, 290.9))
        #expect(food.servingGrams == 55)
        #expect(food.servingLabel == "2/3 cup")
    }

    @Test func parsesKilojoulesOnly() {
        let n = LabelParser.parse(["Energy 1046 kJ", "Protein 5 g"])
        #expect(close(n.kcal, 250))
        #expect(n.protein == 5)
    }

    @Test func prefersKcalWhenBothEnergyUnitsPresent() {
        let n = LabelParser.parse(["Energy 1046kJ / 250kcal"])
        #expect(n.kcal == 250)
    }

    @Test func parsesPer100gColumn() {
        let lines = [
            "Nutrition Information",
            "Per 100g Per serving (30g)",
            "Energy 1600kJ 480kJ",
            "Fat 12.5g 3.8g",
            "of which saturates 2g 0.6g",
            "Carbohydrate 60g 18g",
            "of which sugars 20g 6g",
            "Fibre 5,5g 1,7g",
            "Protein 8g 2.4g",
            "Sodium 0.4g 0.12g",
        ]
        let n = LabelParser.parse(lines)
        #expect(n.per100g)
        #expect(n.servingGrams == 30)
        #expect(close(n.kcal, 382.4))
        #expect(n.fat == 12.5)
        #expect(n.carbs == 60)
        #expect(n.sugar == 20)
        #expect(n.fiber == 5.5)
        #expect(n.protein == 8)
        #expect(close(n.sodiumMg, 400))

        let food = n.toFood(name: "Cereal")
        #expect(close(food.kcal, 382.4))
        #expect(food.fat == 12.5)
        #expect(food.servingGrams == 30)
    }

    @Test func per100gColumnSecond() {
        let n = LabelParser.parse(["Per serving (30g) Per 100g", "Energy 480kJ 1600kJ", "Protein 2.4g 8g"])
        #expect(n.per100g)
        #expect(n.servingGrams == 30)
        #expect(close(n.kcal, 382.4))
        #expect(n.protein == 8)
    }

    @Test func missingServingDefaultsTo100g() {
        let n = LabelParser.parse(["Calories 200", "Protein 10g", "Fat 5g", "Carbohydrate 20g"])
        #expect(n.servingGrams == nil)
        #expect(n.per100g == false)
        let food = n.toFood(name: "Thing")
        #expect(food.kcal == 200)
        #expect(food.protein == 10)
        #expect(food.servingGrams == nil)
    }

    @Test func emptyOrJunkInputParsesNothing() {
        let n = LabelParser.parse(["", "hello world", "1234567890123456789012345 g"])
        #expect(n.kcal == nil)
        #expect(n.protein == nil)
        #expect(n.toFood(name: "x").kcal.isFinite)
    }

    @Test func invalidServingIsIgnored() {
        let n = LabelParser.parse(["Serving size (0g)", "Calories 100"])
        #expect(n.servingGrams == nil)
        #expect(n.toFood(name: "x").kcal == 100)
    }

    @Test func caloriesNumberOnNextLine() {
        let n = LabelParser.parse(["Calories", "230", "Protein 3g"])
        #expect(n.kcal == 230)
        #expect(n.protein == 3)
    }

    @Test func groupsOCRPiecesIntoRows() {
        // Cells of one table row arrive separately and out of order; the tall "230" overlaps its row.
        let pieces = [
            OCRPiece(text: "230", minX: 0.7, minY: 0.18, maxY: 0.30),
            OCRPiece(text: "Calories", minX: 0.1, minY: 0.20, maxY: 0.26),
            OCRPiece(text: "Total Fat 8g", minX: 0.1, minY: 0.34, maxY: 0.38),
            OCRPiece(text: "10%", minX: 0.8, minY: 0.345, maxY: 0.385),
            OCRPiece(text: "Serving size\n2/3 cup (55g)", minX: 0.1, minY: 0.05, maxY: 0.12),
        ]
        #expect(LabelParser.rows(pieces) == ["Serving size", "2/3 cup (55g)", "Calories 230", "Total Fat 8g 10%"])
    }

    @Test func clampsTinyServing() {
        let n = LabelNutrition(servingGrams: 0.01, kcal: 100)
        #expect(n.validServingGrams == nil)
        #expect(n.toFood(name: "x").kcal == 100)
    }

    @Test func servingSizeGramsOnNextLine() {
        let n = LabelParser.parse(["Serving size", "2/3 cup (55g)", "Calories 230"])
        #expect(n.servingGrams == 55)
        #expect(n.servingLabel == "2/3 cup")
    }

    @Test func fixesOCRLetterDigitConfusions() {
        let n = LabelParser.parse([
            "Serving size 1 oz (28g)",
            "Calories 23O",
            "Total Fat 1Og 13%",
            "Sodium l6Omg",
            "Total Carbohydrate l2g",
            "Protein I5g",
            "Dietary Fiber |g",
        ])
        #expect(n.servingGrams == 28)
        #expect(n.servingLabel == "1 oz")
        #expect(n.kcal == 230)
        #expect(n.fat == 10)
        #expect(n.sodiumMg == 160)
        #expect(n.carbs == 12)
        #expect(n.protein == 15)
    }

    @Test func confusionFixLeavesWordsAlone() {
        let n = LabelParser.parse(["Total Fat 8g", "Sodium 140mg", "Total Carbohydrate 20g", "Protein 7g", "Calories 110", "Serving size 12oz (340g)"])
        #expect(n.fat == 8)
        #expect(n.sodiumMg == 140)
        #expect(n.carbs == 20)
        #expect(n.protein == 7)
        #expect(n.kcal == 110)
        #expect(n.servingGrams == 340)
        #expect(n.servingLabel == "12oz")
    }
}
