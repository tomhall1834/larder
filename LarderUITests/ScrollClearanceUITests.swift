import XCTest

/// Every screen's last row scrolls clear of the quick actions and the tab bar drawn over the tabs
/// (Tommy, 14/12: lists were cut off at the bottom on a few screens). Each test opens a screen on
/// sample data, scrolls to the end, and checks the lowest text or button ends above the bars.
/// Run with the LarderUITests scheme.
@MainActor
final class ScrollClearanceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Sample data in memory, and Claude answered by fixtures.
        app.launchArguments = ["-LarderUITest", "-LarderFixtures"]
        app.launch()
        XCTAssertTrue(bars.waitForExistence(timeout: 10), "The quick actions and tab bar didn't appear")
    }

    private var bars: XCUIElement { app.otherElements["tabBars"] }

    private func openTab(_ title: String) {
        bars.buttons[title].firstMatch.tap()
    }

    private func openLarder(_ section: String) {
        openTab("Larder")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", section))
            .allElementsBoundByIndex.first { !bars.buttons[$0.label].exists }?.tap()
    }

    // MARK: Tabs

    func testToday() { openTab("Today"); assertLastRowClear("Today") }
    func testWeek() { openTab("Week"); assertLastRowClear("Week") }
    func testLarder() { openLarder("Larder"); assertLastRowClear("Larder") }
    func testShopping() { openLarder("Shopping"); assertLastRowClear("Shopping") }
    func testRecipes() { openLarder("Recipes"); assertLastRowClear("Recipes") }
    func testFitness() { openTab("Fitness"); assertLastRowClear("Fitness") }
    func testSettings() { openTab("Settings"); assertLastRowClear("Settings") }

    // MARK: Pushed screens

    func testRecipe() {
        openLarder("Recipes")
        let list = waitForScroller()
        list.cells.element(boundBy: 1).tap()
        _ = app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 5)
        assertLastRowClear("Recipe")
    }

    func testIdeas() {
        openLarder("Larder")
        bars.buttons["Cook?"].firstMatch.tap()
        _ = app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 5)
        assertLastRowClear("Ideas")
    }

    // MARK: Checking

    /// Scrolls the screen's main list to the end, then checks its lowest text or button.
    private func assertLastRowClear(_ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let scroller = waitForScroller()
        XCTAssertTrue(scroller.exists, "\(screen): no list or scroll view", file: file, line: line)
        var previous = lowestFrame(in: scroller)
        for _ in 0..<30 {
            scroller.swipeUp(velocity: .fast)
            let now = lowestFrame(in: scroller)
            if now == previous { break }
            previous = now
        }
        // Let the scroll settle.
        _ = app.wait(for: .runningForeground, timeout: 1)
        let last = lowestFrame(in: scroller)
        let top = bars.frame.minY
        XCTAssertLessThanOrEqual(last.maxY, top + 1,
                                 "\(screen): the last row ends at \(Int(last.maxY)) pt, under the bars from \(Int(top)) pt",
                                 file: file, line: line)
    }

    /// Waits up to 10 s for a pushed screen's list to appear.
    private func waitForScroller() -> XCUIElement {
        let deadline = Date.now.addingTimeInterval(10)
        while Date.now < deadline {
            let scroller = mainScroller()
            if scroller.exists, !lowestFrame(in: scroller).isEmpty { return scroller }
            _ = app.wait(for: .runningForeground, timeout: 0.5)
        }
        return mainScroller()
    }

    /// The tallest list or vertical scroll view on screen (not a chip row).
    private func mainScroller() -> XCUIElement {
        let candidates = app.collectionViews.allElementsBoundByIndex + app.scrollViews.allElementsBoundByIndex
        return candidates.filter { $0.exists && $0.frame.height > 200 }
            .max { $0.frame.height < $1.frame.height } ?? app.collectionViews.firstMatch
    }

    /// The frame of the lowest visible text or button in it.
    private func lowestFrame(in scroller: XCUIElement) -> CGRect {
        let elements = scroller.staticTexts.allElementsBoundByIndex + scroller.buttons.allElementsBoundByIndex
        return elements.map(\.frame)
            .filter { $0.height > 1 && $0.width > 1 }
            .max { $0.maxY < $1.maxY } ?? .zero
    }
}
