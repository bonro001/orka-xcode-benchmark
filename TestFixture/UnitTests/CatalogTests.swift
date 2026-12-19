import XCTest
@testable import TestFixture

final class CatalogTests: XCTestCase {
    func testSeedHasUniqueIDs() {
        XCTAssertEqual(Set(CatalogItem.seed.map(\.id)).count, 16)
    }

    func testNameSorting() {
        XCTAssertEqual(Catalog().visible(.catalog).first?.id, "atlas")
    }

    func testPriceSorting() {
        XCTAssertEqual(Catalog().visible(.catalog, cheapestFirst: true).first?.id, "delta")
    }

    func testSearchChecksNamesAndCategories() {
        XCTAssertEqual(Catalog().visible(.catalog, query: "  FIELD ").map(\.id), ["field"])
        XCTAssertEqual(Catalog().visible(.catalog, query: "Books").count, 4)
    }

    func testSearchHasNoMatches() {
        XCTAssertTrue(Catalog().visible(.catalog, query: "unlisted").isEmpty)
    }

    func testSavingAndUnSaving() {
        var catalog = Catalog()
        catalog.toggleSaved("atlas")
        XCTAssertEqual(catalog.visible(.saved).map(\.id), ["atlas"])
        catalog.toggleSaved("atlas")
        XCTAssertTrue(catalog.visible(.saved).isEmpty)
    }

    func testSavedSearchFiltersOnlySavedItems() {
        var catalog = Catalog()
        catalog.toggleSaved("atlas")
        catalog.toggleSaved("beacon")
        XCTAssertEqual(catalog.visible(.saved, query: "books").map(\.id), ["atlas"])
    }

    func testCartQuantityAndTotal() {
        var catalog = Catalog()
        catalog.adjust("atlas", by: 2)
        catalog.adjust("beacon", by: 1)
        XCTAssertEqual(catalog.total, 52)
        XCTAssertEqual(catalog.visible(.cart).map(\.id), ["atlas", "beacon"])
    }

    func testRemovingLastItemClearsCartEntry() {
        var catalog = Catalog()
        catalog.adjust("atlas", by: 1)
        catalog.adjust("atlas", by: -2)
        XCTAssertTrue(catalog.quantities.isEmpty)
        XCTAssertEqual(catalog.total, 0)
    }

    func testUnknownIDCannotBeSavedOrPurchased() {
        var catalog = Catalog()
        catalog.adjust("unknown", by: 10)
        catalog.toggleSaved("unknown")
        XCTAssertTrue(catalog.quantities.isEmpty)
        XCTAssertTrue(catalog.saved.isEmpty)
    }

    func testCartAndSavedAreIndependent() {
        var catalog = Catalog()
        catalog.toggleSaved("atlas")
        catalog.adjust("atlas", by: 1)
        catalog.adjust("atlas", by: -1)
        XCTAssertTrue(catalog.visible(.cart).isEmpty)
        XCTAssertEqual(catalog.visible(.saved).map(\.id), ["atlas"])
    }

    func testEmptyInventory() {
        let catalog = Catalog(items: [])
        XCTAssertTrue(catalog.visible(.catalog).isEmpty)
        XCTAssertEqual(catalog.total, 0)
    }
}
