import XCTest

final class InventoryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    private var status: XCUIElement { app.staticTexts["inventory-status"] }
    private var quantity: XCUIElement { app.staticTexts["item-quantity"] }

    private func tab(_ title: String) { app.tabBars.buttons[title].tap() }
    private func section(_ title: String) { app.segmentedControls.buttons[title].tap() }
    private func item(_ id: String) -> XCUIElement { app.cells["item-" + id] }

    private func open(_ id: String) {
        XCTAssertTrue(item(id).waitForExistence(timeout: 5))
        item(id).tap()
    }

    private func search(_ query: String) {
        let field = app.textFields["inventory-search"]
        field.tap()
        field.typeText(query + "\n")
    }

    private func back() { app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap() }
    private func save() { app.buttons["save-item"].tap() }
    private func add() { app.buttons["add-item"].tap() }
    private func remove() { app.buttons["remove-item"].tap() }

    func testInitialExploreTab() {
        XCTAssertTrue(app.navigationBars["Explore"].exists)
        XCTAssertEqual(status.label, "Results: 16")
    }

    func testAllTopLevelTabsAreAvailable() {
        XCTAssertTrue(app.tabBars.buttons["Explore"].exists)
        XCTAssertTrue(app.tabBars.buttons["Saved"].exists)
        XCTAssertTrue(app.tabBars.buttons["Cart"].exists)
    }

    func testBooksSection() {
        section("Books")
        XCTAssertEqual(status.label, "Results: 4")
        XCTAssertTrue(item("atlas").exists)
        XCTAssertFalse(item("beacon").exists)
    }

    func testToolsSection() {
        section("Tools")
        XCTAssertEqual(status.label, "Results: 6")
        XCTAssertTrue(item("beacon").exists)
        XCTAssertFalse(item("atlas").exists)
    }

    func testHomeSection() {
        section("Home")
        XCTAssertEqual(status.label, "Results: 6")
        XCTAssertTrue(item("cedar").exists)
    }

    func testReturningToAllClearsCategoryFilter() {
        section("Books")
        section("All")
        XCTAssertEqual(status.label, "Results: 16")
    }

    func testSearchByName() {
        search("Atlas")
        XCTAssertEqual(status.label, "Results: 1")
        XCTAssertTrue(item("atlas").exists)
    }

    func testSearchByCategory() {
        search("Books")
        XCTAssertEqual(status.label, "Results: 4")
    }

    func testSearchWithinNestedSection() {
        section("Books")
        search("Field")
        XCTAssertEqual(status.label, "Results: 1")
        XCTAssertTrue(item("field").exists)
    }

    func testSearchWithNoMatches() {
        search("unlisted")
        XCTAssertEqual(status.label, "Results: 0")
    }

    func testPriceSortReordersCatalog() {
        app.buttons["inventory-sort"].tap()
        XCTAssertEqual(app.cells.element(boundBy: 0).identifier, "item-delta")
        app.buttons["inventory-sort"].tap()
        XCTAssertEqual(app.cells.element(boundBy: 0).identifier, "item-atlas")
    }

    func testPriceSortRespectsCategory() {
        section("Books")
        app.buttons["inventory-sort"].tap()
        XCTAssertEqual(app.cells.element(boundBy: 0).identifier, "item-atlas")
        XCTAssertEqual(app.cells.element(boundBy: 1).identifier, "item-field")
    }

    func testOpeningDetailShowsOverview() {
        open("atlas")
        XCTAssertTrue(app.navigationBars["Atlas"].exists)
        XCTAssertEqual(app.staticTexts["item-attributes"].label, "Books · $12")
    }

    func testNestedActivitySectionStartsEmpty() {
        open("atlas")
        section("Activity")
        XCTAssertEqual(app.staticTexts["item-activity"].label, "No saved activity")
        section("Overview")
        XCTAssertTrue(app.staticTexts["item-attributes"].exists)
    }

    func testSavingUpdatesNestedActivity() {
        open("atlas")
        save()
        section("Activity")
        XCTAssertEqual(app.staticTexts["item-activity"].label, "In Saved")
    }

    func testDetailBackPreservesCategory() {
        section("Books")
        open("atlas")
        back()
        XCTAssertEqual(status.label, "Results: 4")
        XCTAssertTrue(app.segmentedControls.buttons["Books"].isSelected)
    }

    func testExploreKeepsDetailStackWhenChangingTabs() {
        open("atlas")
        tab("Saved")
        XCTAssertTrue(app.navigationBars["Saved"].exists)
        tab("Explore")
        XCTAssertTrue(app.navigationBars["Atlas"].exists)
    }

    func testNestedDetailSectionSurvivesChangingTabs() {
        open("atlas")
        section("Activity")
        tab("Cart")
        tab("Explore")
        XCTAssertTrue(app.staticTexts["item-activity"].exists)
    }

    func testSavedStartsEmpty() {
        tab("Saved")
        XCTAssertEqual(status.label, "Results: 0")
    }

    func testSavedShowsItemFromExplore() {
        open("atlas")
        save()
        tab("Saved")
        XCTAssertEqual(status.label, "Results: 1")
        XCTAssertTrue(item("atlas").exists)
    }

    func testSavedDetailHasItsOwnBackStack() {
        open("atlas")
        save()
        tab("Saved")
        open("atlas")
        tab("Cart")
        tab("Saved")
        XCTAssertTrue(app.navigationBars["Atlas"].exists)
        back()
        XCTAssertTrue(app.navigationBars["Saved"].exists)
        tab("Explore")
        XCTAssertTrue(app.navigationBars["Atlas"].exists)
    }

    func testRemovingSavedItemUpdatesItsList() {
        open("atlas")
        save()
        tab("Saved")
        open("atlas")
        save()
        back()
        XCTAssertEqual(status.label, "Results: 0")
    }

    func testCartStartsEmpty() {
        tab("Cart")
        XCTAssertEqual(status.label, "Total: $0")
        XCTAssertEqual(app.staticTexts["inventory-empty"].label, "Your cart is empty")
    }

    func testAddingUpdatesQuantity() {
        open("atlas")
        add()
        add()
        XCTAssertEqual(quantity.label, "Quantity: 2")
    }

    func testAddFromExploreUpdatesCart() {
        open("atlas")
        add()
        tab("Cart")
        XCTAssertEqual(status.label, "Total: $12")
        XCTAssertTrue(item("atlas").exists)
    }

    func testRemovingLastCartItemClearsCart() {
        open("atlas")
        add()
        tab("Cart")
        open("atlas")
        remove()
        back()
        XCTAssertTrue(app.staticTexts["inventory-empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(status.label, "Total: $0")
        XCTAssertTrue(app.tables["cart-inventory"].cells["item-atlas"].waitForNonExistence(timeout: 5))
    }

    func testRemoveIsDisabledAtZero() {
        open("atlas")
        XCTAssertFalse(app.buttons["remove-item"].isEnabled)
    }

    func testCartModificationUpdatesExploreDetail() {
        open("atlas")
        add()
        tab("Cart")
        open("atlas")
        add()
        tab("Explore")
        XCTAssertEqual(quantity.label, "Quantity: 2")
    }

    func testCartTotalsAcrossItems() {
        open("atlas")
        add()
        back()
        open("beacon")
        add()
        tab("Cart")
        XCTAssertEqual(status.label, "Total: $40")
    }

    func testSearchStateIsIndependentAcrossRootTabs() {
        search("Atlas")
        tab("Saved")
        XCTAssertEqual(status.label, "Results: 0")
        tab("Explore")
        XCTAssertEqual(status.label, "Results: 1")
    }
}
