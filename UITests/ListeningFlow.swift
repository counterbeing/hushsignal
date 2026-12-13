import XCTest
import UIKit

#if targetEnvironment(simulator)
@MainActor
final class ListeningFlow: XCTestCase {
    private let app = XCUIApplication()
    private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var pins: [XCUIElement] { ["harbor", "cove"].map { app.buttons["listen-" + $0] } }
    private var stop: XCUIElement { system.buttons["Stop All"].firstMatch }
    private var confirm: XCUIElement { system.buttons["Confirm Stop All"].firstMatch }

    private func capture(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func start() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Hushsignal ") == true,
                          "Use a dedicated simulator without personal notifications")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-fixture", "-showLogin", "-testLive"]
        app.launch()
        let start = app.buttons["tryDemo"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        for pin in pins {
            XCTAssertTrue(pin.waitForExistence(timeout: 6))
            pin.tap()
            playing(pin)
        }
    }

    private func playing(_ pin: XCUIElement) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: pin)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        XCTAssertTrue(pin.isSelected)
    }

    private func revealNotifications() {
        let top = system.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.002))
        let bottom = system.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.82))
        top.press(forDuration: 0.1, thenDragTo: bottom)
        sleep(1)
    }

    private func showCard() {
        // Do not start a system gesture during ActivityKit's first render.
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(2)
        capture("Listening Island")
        revealNotifications()
        capture("Listening notification center")
        let question = system.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Live Activities from Hushsignal'")).firstMatch
        if question.exists {
            // The second-use prompt can sit over the card's intent buttons.
            // This suite runs only in a dedicated, synthetic simulator.
            let always = system.buttons["Always Allow"].firstMatch
            let allow = system.buttons["Allow"].firstMatch
            if always.exists { always.tap() }
            else if allow.exists { allow.tap() }
            sleep(1)
        }
        XCTAssertTrue(stop.waitForExistence(timeout: 12))
        XCTAssertTrue(system.staticTexts["Listening · 2 of 2"].firstMatch.waitForExistence(timeout: 6))
        sleep(1) // Wait for the system presentation transition.
    }

    func testListeningOnSystemSurface() throws {
        try start()
        showCard()
        stop.tap()
        // ActivityKit may throttle the visible update for several seconds.
        // Require one tap, and still finish within the same 15-second challenge.
        XCTAssertTrue(confirm.waitForExistence(timeout: 12))
        capture("Listening confirmation")
        confirm.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
        sleep(1)
        capture("Listening ended")
        XCTAssertFalse(confirm.exists)
        XCTAssertFalse(stop.exists)
        app.activate()
        for pin in pins {
            XCTAssertTrue(pin.waitForExistence(timeout: 6))
            XCTAssertFalse(pin.isSelected)
            XCTAssertEqual(pin.value as? String, "Off")
        }
        app.buttons["exitDemo"].tap()
    }

    func testRecoveryOpenAndDismissal() throws {
        try start()
        app.buttons["timedDemoLoss"].tap()
        showCard()
        let degraded = system.staticTexts["Listening · 1 of 2"].firstMatch
        let recovered = system.staticTexts["Listening · 2 of 2"].firstMatch
        XCTAssertTrue(degraded.waitForExistence(timeout: 23))
        sleep(1) // Wait for ActivityKit's text transition before capturing.
        capture("Listening loss")
        XCTAssertTrue(recovered.waitForExistence(timeout: 13))
        sleep(1)
        capture("Listening recovered")
        system.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        pins.forEach { playing($0) }
        showCard()
        XCTAssertTrue(recovered.waitForExistence(timeout: 6))
        recovered.swipeLeft(velocity: .fast)
        sleep(1)
        capture("Listening options")
        if system.buttons["Clear"].firstMatch.exists {
            system.buttons["Clear"].firstMatch.tap()
        }
        sleep(2)
        capture("Listening dismissed")
        XCTAssertFalse(stop.exists)
        app.activate()
        pins.forEach { playing($0) }
        XCUIDevice.shared.press(.home)
        sleep(2)
        revealNotifications()
        capture("Listening after dismissal")
        XCTAssertFalse(stop.exists)
        app.activate()
        pins.forEach { playing($0) }
        app.buttons["exitDemo"].tap()
    }
}
#endif
