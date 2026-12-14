import Foundation
import GRDB
import Testing
@testable import StrengthCore

/// Fixture: scripts/build-off.py's output for a 10-row sample (3 US products survive), plus one
/// row with NULL protein added by hand (0070000000048) to check the store never invents macros.
@Suite struct ProductStoreTests {
    private func store() throws -> ProductStore {
        let url = try #require(Bundle.module.url(forResource: "off-sample", withExtension: "sqlite", subdirectory: "Fixtures"))
        return try ProductStore(url: url)
    }

    @Test func findsByEAN13() throws {
        let food = try #require(try store().food(barcode: "3017620422003"))
        #expect(food.name == "Hazelnut Spread \"Classic")
        #expect(food.brand == "Nutty")
        #expect(food.source == .off)
        #expect(food.id == nil)
        #expect(food.barcode == "3017620422003")
        #expect(food.kcal == 539)
        #expect(food.sodiumMg == 41)
        #expect(food.servingGrams == 15)
    }

    @Test func upcMatchesEAN() throws {
        let food = try #require(try store().food(barcode: "012345678905"))
        #expect(food.name == "Creamy Peanut Butter")
        #expect(food.barcode == "0012345678905")
    }

    @Test func missingMacroIsNotFound() throws {
        let s = try store()
        #expect(try s.food(barcode: "0070000000048") == nil)
        #expect(try s.food(barcode: "0049000028911")?.protein == 0)
        #expect(try s.food(barcode: "0000000000000") == nil)
        #expect(try s.food(barcode: "not a code") == nil)
    }

    @Test func localLabelFoodWinsOverOFF() throws {
        let db = try AppDatabase.inMemory()
        // Saved under the 12-digit UPC; the scan reads the 13-digit EAN.
        try db.saveFood(Food(name: "My PB", barcode: "012345678905", source: .label,
                             kcal: 600, protein: 24, carbs: 18, fat: 52))
        let hit = try #require(try db.lookupBarcode("0012345678905", products: store()))
        #expect(hit.name == "My PB")
        #expect(hit.id != nil)
        #expect(try db.lookupBarcode("3017620422003", products: store())?.source == .off)
        #expect(try db.lookupBarcode("3017620422003", products: nil) == nil)
    }

    @Test func localFoodMatchesWithoutProductData() throws {
        let db = try AppDatabase.inMemory()
        try db.saveFood(Food(name: "Bar", barcode: "0070000000017", source: .custom,
                             kcal: 400, protein: 20, carbs: 40, fat: 15))
        #expect(try db.lookupBarcode("070000000017", products: nil)?.name == "Bar")
        #expect(try db.food(barcode: "0070000000024") == nil)
    }

    @Test func invalidBarcodeIsNotStored() throws {
        let db = try AppDatabase.inMemory()
        let saved = try db.saveFood(Food(name: "Odd", barcode: "12345", source: .label,
                                         kcal: 100, protein: 1, carbs: 1, fat: 1))
        #expect(saved.barcode == nil)
    }

    @Test func logFoodSavesOFFProductOnce() throws {
        let db = try AppDatabase.inMemory()
        let off = try #require(try store().food(barcode: "012345678905"))
        let entry = FoodLogEntry(day: "2026-12-13", meal: .lunch, name: off.name, grams: 32,
                                 kcal: 188, protein: 8, carbs: 6.4, fat: 16, origin: .barcode)
        let saved = try db.addEntry(entry, saving: off)
        let local = try #require(try db.food(barcode: "012345678905"))
        #expect(local.source == .off)
        #expect(saved.foodId == local.id)
        #expect(try db.searchFoods("").map(\.id) == [local.id])
        // Logging the local copy again doesn't duplicate the food.
        try db.addEntry(entry, saving: local)
        #expect(try db.writer.read { try Food.filter(Column("barcode") == "0012345678905").fetchCount($0) } == 1)
    }

    @Test func barcodeNormalisation() {
        #expect(Barcode.normalized("012345678905") == "0012345678905")
        #expect(Barcode.normalized("0012345678905") == "0012345678905")
        #expect(Barcode.normalized("00012345678905") == "0012345678905")
        #expect(Barcode.normalized(" 9638-5074 ") == "96385074")
        #expect(Barcode.normalized("12345") == nil)
        #expect(Barcode.normalized("") == nil)
        // UPC-E 0 425261 4 expands to UPC-A 042100005264.
        #expect(Barcode.expandUPCE("04252614") == "042100005264")
        #expect(Barcode.expandUPCE("01234565") == "012345000065")
        #expect(Barcode.expandUPCE("21234565") == nil)
    }
}
