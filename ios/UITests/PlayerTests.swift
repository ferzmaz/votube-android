import XCTest

@MainActor final class PlayerTests: XCTestCase {
    private lazy var app = XCUIApplication()

    private var status: String { app.staticTexts["probe"].exists ? app.staticTexts["probe"].label : "no probe" }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        report("\(name): \(status)")
    }

    /// The console of the test runner is not always part of the log, so the text is attached too.
    private func report(_ text: String) {
        print("STATUS \(text)")
        let note = XCTAttachment(string: text)
        note.name = "status"
        note.lifetime = .keepAlways
        add(note)
    }

    @discardableResult private func wait(_ seconds: Double, for text: String...) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let now = status
            if text.allSatisfy({ now.contains($0) }) { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func seconds() -> Double {
        let parts = status.split(separator: " ")
        return parts.count > 2 ? Double(parts[2]) ?? -1 : -1
    }

    func testFeed() {
        app.launchArguments = ["--probe"]
        app.launch()
        Thread.sleep(forTimeInterval: 15)
        shot("feed")
        app.buttons["Настройки VOT"].tap()
        XCTAssertTrue(app.buttons["Готово"].waitForExistence(timeout: 8), status)
        Thread.sleep(forTimeInterval: 1.5)
        shot("settings")
    }

    func testSettingsButton() {
        var opened = 0
        app.launchArguments = ["--probe"]
        for launch in 1...4 {
            app.launch()
            Thread.sleep(forTimeInterval: 5)
            for tap in 1...3 {
                app.buttons["Настройки VOT"].tap()
                if app.buttons["Готово"].waitForExistence(timeout: 8) {
                    opened += 1
                    app.buttons["Готово"].tap()
                    Thread.sleep(forTimeInterval: 1.5)
                } else {
                    shot("settings-missing-\(launch)-\(tap)")
                }
            }
        }
        report("settings opened \(opened) of 12")
        XCTAssertEqual(opened, 12)
    }

    func testPlayback() {
        app.launchArguments = ["--open", "https://m.youtube.com/sample"]
        app.launch()
        XCTAssertTrue(wait(60, for: "expanded playing"), status)
        shot("sample")
        let before = seconds()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 10)
        app.activate()
        wait(5, for: "expanded")
        let after = seconds()
        report("background sound: \(before) -> \(after)")
        XCTAssertGreaterThan(after - before, 8, "Sound stopped in the background")
        shot("sample-returned")

        point(app.frame.width / 2, 130).press(forDuration: 0.05, thenDragTo: point(app.frame.width / 2, 580), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(wait(5, for: "mini playing"), status)
        Thread.sleep(forTimeInterval: 1)
        shot("sample-mini")
        app.buttons["Пауза"].tap()
        XCTAssertTrue(wait(5, for: "mini paused"), status)
        app.buttons["Воспроизвести"].tap()
        XCTAssertTrue(wait(5, for: "mini playing"), status)
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(wait(5, for: "hidden"), status)
        shot("sample-closed")
    }

    func testPlayer() {
        app.launchArguments = ["--open", "https://m.youtube.com/watch?v=8jPQjjsBbIc"]
        app.launch()
        XCTAssertTrue(wait(60, for: "expanded playing"), status)
        Thread.sleep(forTimeInterval: 6)
        shot("player")
        let width = app.frame.width
        let top = app.windows.firstMatch.frame.height > 800 ? 62.0 : 20.0
        point(width / 2, top + 90).tap()
        Thread.sleep(forTimeInterval: 1)
        shot("controls")

        point(width / 2, top + 60).press(forDuration: 0.05, thenDragTo: point(width / 2, top + 520), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(wait(5, for: "mini"), status)
        Thread.sleep(forTimeInterval: 1)
        shot("mini")
        let mini = app.otherElements["miniPlayer"]
        if mini.exists {
            mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: point(130, 330), withVelocity: .default, thenHoldForDuration: 0.2)
            Thread.sleep(forTimeInterval: 1)
            shot("mini-moved")
            mini.pinch(withScale: 1.6, velocity: 2)
            Thread.sleep(forTimeInterval: 1)
            shot("mini-resized")
            mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
            XCTAssertTrue(wait(5, for: "expanded"), status)
        }

        let before = seconds()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 10)
        shot("background")
        app.activate()
        Thread.sleep(forTimeInterval: 1)
        report("background sound: \(before) -> \(seconds())")
        shot("returned")

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 3)
        shot("landscape")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 3)
        shot("portrait-again")

        point(width / 2, top + 100).tap()
        Thread.sleep(forTimeInterval: 0.7)
        point(74, top + 27).tap()
        wait(20, for: "translate=success")
        shot("translated")
    }
}
