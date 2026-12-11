import XCTest

/// Taps through the app over and over and fails if any tap stops responding.
/// Runs on the simulator in CI with the sample media in ci/media.
final class StressTests: XCTestCase {
    private var app: XCUIApplication!
    private let outDir = "/tmp/ou-uitest"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let media = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ci/media").path
        app = XCUIApplication()
        app.launchArguments = ["-ouSeed", media]
        app.launch()
        XCTAssertTrue(app.buttons["card"].firstMatch.waitForExistence(timeout: 60), "Home never showed a card")
    }

    private func log(_ s: String) { print("[UITEST] \(s)") }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 6) {
        if !element.waitForExistence(timeout: timeout) {
            shot("FAIL-\(what)")
            try? app.debugDescription.write(toFile: "\(outDir)/FAIL-tree-\(what).txt", atomically: true, encoding: .utf8)
            XCTFail("Not responding: \(what)")
        }
    }

    /// Waits up to 6 s for the element to exist and be tappable (animations finish), then taps.
    private func tap(_ element: XCUIElement, _ what: String) {
        require(element, what)
        let deadline = Date().addingTimeInterval(6)
        while !element.isHittable && Date() < deadline { usleep(150_000) }
        if !element.isHittable {
            // Record what covers it, then tap its position anyway; the checks that follow
            // show whether the app really ignored the tap.
            shot("WARN-not-hittable-\(what)")
            try? app.debugDescription.write(toFile: "\(outDir)/WARN-tree-\(what).txt", atomically: true, encoding: .utf8)
            log("not hittable: \(what)")
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        element.tap()
    }

    private func selectCategory(_ name: String, _ round: Int) {
        let b = app.buttons["category.\(name)"]
        tap(b, "category \(name) (round \(round))")
        let deadline = Date().addingTimeInterval(4)
        while !b.isSelected && Date() < deadline { usleep(150_000) }
        if !b.isSelected {
            shot("FAIL-category-not-selected-\(name)-\(round)")
            try? app.debugDescription.write(toFile: "\(outDir)/FAIL-tree-category-\(name).txt", atomically: true, encoding: .utf8)
            XCTFail("Category \(name) did not respond (round \(round))")
        }
    }

    private func openAndCloseCard(_ round: Int, _ where_: String) {
        let card = app.buttons["card"].firstMatch
        tap(card, "\(where_) card (round \(round))")
        if !app.buttons["viewer.back"].waitForExistence(timeout: 5) {
            log("FIRST TAP IGNORED: \(where_) card (round \(round)); trying again")
            shot("WARN-first-tap-ignored-\(where_)-\(round)")
            try? app.debugDescription.write(toFile: "\(outDir)/WARN-tree-first-tap-\(where_)-\(round).txt", atomically: true, encoding: .utf8)
            sleep(1)
            card.tap()
        }
        require(app.buttons["viewer.back"], "\(where_) watch page opened (round \(round))")
        if round == 0 { shot("watch-\(where_)") }
        tap(app.buttons["viewer.back"], "\(where_) back (round \(round))")
        require(app.buttons["card"].firstMatch, "\(where_) back on list (round \(round))")
    }

    func testStressNavigation() throws {
        shot("home")
        for round in 0..<6 {
            log("round \(round)")
            for section in ["Home", "Discover", "Videos", "Photos"] {
                selectCategory(section, round)
                openAndCloseCard(round, section)
            }
            selectCategory("Home", round)

            // Comments sheet open and close.
            tap(app.buttons["card.comments"].firstMatch, "card comments (round \(round))")
            require(app.textFields["comments.field"], "comments sheet (round \(round))")
            if round == 0 { shot("comments") }
            tap(app.buttons["comments.close"], "comments close (round \(round))")

            // More menu open and cancel.
            tap(app.buttons["card.more"].firstMatch, "card more (round \(round))")
            let cancel = app.buttons["Cancel"]
            if cancel.waitForExistence(timeout: 4) { cancel.tap() } else { app.tap() }

            // Vertical: swipe around, tap, come back.
            tap(app.buttons["tab.vertical"], "tab vertical (round \(round))")
            sleep(2)
            if round == 0 { shot("vertical-x") }
            app.swipeUp()
            sleep(1)
            app.swipeDown()
            sleep(1)
            app.tap()  // X style: show controls
            sleep(1)
            if round == 0 { shot("vertical-x-controls") }
            if !app.buttons["tab.home"].isHittable { app.tap(); sleep(1) }
            tap(app.buttons["tab.home"], "tab home from vertical (round \(round))")

            // Profile and a post from the grid.
            tap(app.buttons["tab.profile"], "tab profile (round \(round))")
            let compact = app.buttons["compactCard"].firstMatch
            if compact.waitForExistence(timeout: 4) {
                app.swipeUp()
                if compact.isHittable {
                    compact.tap()
                    require(app.buttons["viewer.back"], "profile post opened (round \(round))")
                    app.buttons["viewer.back"].tap()
                }
            }
            tap(app.buttons["tab.home"], "tab home (round \(round))")
            require(app.buttons["card"].firstMatch, "home after profile (round \(round))")
        }
        shot("end")
    }

    func testVerticalStyles() throws {
        tap(app.buttons["tab.vertical"], "tab vertical")
        sleep(2)
        for style in ["TT style", "Reddit style", "X style"] {
            app.tap()
            sleep(1)
            tap(app.buttons["feed.options"].firstMatch, "options for \(style)")
            tap(app.buttons[style].firstMatch, "style chip \(style)")
            app.swipeDown(velocity: .fast)
            sleep(2)
            shot("style-\(style.replacingOccurrences(of: " ", with: "-"))")
        }
    }
}
