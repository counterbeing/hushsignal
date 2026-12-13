import XCTest
import UIKit

final class Flow: XCTestCase {
    @MainActor private func signedIn(photoFixture: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        if photoFixture {
            let server = app.textFields["server"]
            XCTAssertTrue(server.waitForExistence(timeout: 12))
            server.tap()
            app.buttons["clearServer"].tap()
            server.typeText("http://127.0.0.1:18971/photos/")
        }
        let name = app.textFields["username"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("fixture")
        let password = app.secureTextFields["password"]
        password.tap()
        password.typeText(String(UUID().uuidString.prefix(8)).lowercased() + "\n")
        XCTAssertTrue(app.buttons["listen-nursery"].waitForExistence(timeout: 10))
        return app
    }

    #if targetEnvironment(simulator)
    // This is the only integration test that adds images to Photos. Opt in
    // with a dedicated clean simulator. Never touch a physical library.
    @MainActor func testShutterWritesSyntheticHDPhotosAfterSwipe() throws {
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(device.hasPrefix("Hushsignal Photos "), "Needs an isolated Photos test simulator")
        let app = signedIn(photoFixture: true)
        let a = app.buttons["listen-nursery"], b = app.buttons["listen-yard"]
        a.tap()
        b.tap()
        app.buttons["watch-nursery"].tap()
        let shutter = app.buttons["snapshot"]
        let title = app.staticTexts["cameraTitle"]
        let status = app.staticTexts["snapshotFeedback"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func expectSaved(_ camera: String, _ size: String) {
            let ready = NSPredicate(format: "label CONTAINS 'Saved to Photos' AND label CONTAINS %@ AND label CONTAINS %@", camera, size)
            let match = XCTNSPredicateExpectation(predicate: ready, object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 12), .completed)
        }
        func live(_ name: String) {
            waitForCamera(title, name)
            let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: title)
            XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 10), .completed)
            XCTAssertTrue(shutter.label.contains(name))
            XCTAssertTrue(shutter.isHittable)
        }
        live("Nursery")
        XCTAssertGreaterThanOrEqual(shutter.frame.width, 43.99)
        XCTAssertGreaterThanOrEqual(shutter.frame.height, 43.99)
        XCTAssertFalse(springboard.alerts.firstMatch.exists)
        XCTAssertEqual(app.staticTexts["videoSource"].label, "nursery")
        capture("Synthetic viewer shutter")
        shutter.tap()
        let permission = springboard.alerts.firstMatch
        if permission.waitForExistence(timeout: 2.5) {
            XCTAssertTrue(permission.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'Hushsignal' AND label CONTAINS[c] 'photos'")).firstMatch.exists)
            let allow = permission.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow' OR label == 'Add Photos Only'")).firstMatch
            XCTAssertTrue(allow.exists)
            allow.tap()
        }
        expectSaved("Nursery", "1920 × 1080")
        capture("HD snapshot saved from low preview")
        app.swipeLeft()
        live("Yard")
        XCTAssertEqual(app.staticTexts["videoSource"].label, "yard")
        shutter.tap()
        expectSaved("Yard", "1280 × 720")
        app.swipeLeft()
        live("Patio")
        shutter.tap()
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertTrue(app.alerts.buttons["Save this size"].exists)
        cancel.tap()
        app.buttons["Close viewer"].tap()
        XCTAssertTrue(a.waitForExistence(timeout: 6))
        XCTAssertTrue(a.isSelected && b.isSelected)
        XCTAssertEqual(a.value as? String, "Playing")
        XCTAssertEqual(b.value as? String, "Playing")
    }
    #endif

    #if targetEnvironment(simulator)
    @MainActor func testTabletDemoOverviewViewerAndHistory() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Native iPad layouts")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture", "-showLogin"]
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait }
        func rotate(_ orientation: UIDeviceOrientation) {
            XCUIDevice.shared.orientation = orientation
            let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
                MainActor.assumeIsolated { (app.frame.width > app.frame.height) == orientation.isLandscape }
            }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 8), .completed)
        }
        func photo(_ name: String) {
            let png = XCUIScreen.main.screenshot().pngRepresentation
            let shot = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            shot.name = "Hushsignal-iPad-" + name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func playing(_ item: XCUIElement) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        }
        rotate(.portrait)
        let start = app.buttons["tryDemo"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let first = app.buttons["watch-harbor"], second = app.buttons["watch-cove"]
        for tile in [first, second] { playing(tile) }
        let pin = app.buttons["listen-harbor"]
        pin.tap()
        playing(pin)
        if app.frame.height > app.frame.width * 1.27 {
            XCTAssertGreaterThan(second.frame.minY, first.frame.maxY)
        }
        XCTAssertTrue(second.isHittable)
        photo("Portrait")
        rotate(.landscapeLeft)
        for tile in [first, second] { playing(tile) }
        XCTAssertGreaterThan(second.frame.minX, first.frame.maxX)
        XCTAssertGreaterThan(first.frame.width, app.frame.width * 0.44)
        XCTAssertTrue(pin.isSelected)
        photo("Overview")
        first.tap()
        let title = app.staticTexts["cameraTitle"]
        waitForCamera(title, "Harbor")
        app.swipeLeft()
        waitForCamera(title, "Cove")
        playing(title)
        playing(app.buttons["speaker-cove"])
        let shutter = app.buttons["snapshot"]
        XCTAssertTrue(shutter.isHittable)
        XCTAssertTrue(shutter.label.contains("Cove"))
        XCTAssertTrue(app.buttons["viewerPiP"].exists)
        photo("Live")
        app.buttons["Recordings"].tap()
        let slider = app.sliders["timelineZoom"]
        let strip = app.descendants(matching: .any)["timeline"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        XCTAssertTrue(slider.isHittable && strip.isHittable)
        XCTAssertGreaterThan(strip.frame.minX, app.frame.width * 0.5)
        let audio = app.buttons["activity-Audio"].firstMatch
        XCTAssertTrue(audio.waitForExistence(timeout: 6))
        audio.tap()
        let status = app.staticTexts["playbackNote"]
        let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Playing from'"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 10), .completed)
        let moment = app.staticTexts["selectedMoment"]
        let selected = moment.label
        slider.adjust(toNormalizedSliderPosition: 0.59)
        XCTAssertEqual(selected, moment.label)
        photo("History")
        rotate(.portrait)
        XCTAssertTrue(slider.isHittable && strip.isHittable)
        XCTAssertLessThan(strip.frame.minX, app.frame.width * 0.4)
        XCTAssertEqual(selected, moment.label)
        XCTAssertTrue(status.exists)
        photo("Portrait-History")
        app.buttons["Done"].tap()
        waitForCamera(title, "Cove")
        app.buttons["Close viewer"].tap()
        playing(first)
        playing(second)
        XCTAssertTrue(pin.isSelected)
        XCTAssertFalse(app.buttons["speaker-cove"].isSelected)
        app.buttons["exitDemo"].tap()
    }
    #endif

    @MainActor func testOfflineDemoSimulatesLossAndRecovers() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        let demo = app.buttons["tryDemo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 10))
        demo.tap()
        let pin = app.buttons["listen-harbor"]
        let caption = app.staticTexts["state-harbor"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        pin.tap()
        func expect(_ text: String, _ timeout: TimeInterval = 10) {
            let p = NSPredicate(format: "label CONTAINS %@", text)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: p, object: caption)],
                                          timeout: timeout), .completed)
        }
        expect("Playing")
        let other = app.buttons["listen-cove"]
        other.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: other)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        app.buttons["demoLoss"].tap()
        expect("Not listening", 4)
        XCTAssertTrue(pin.isSelected)
        XCTAssertEqual(other.value as? String, "Playing")
        capture("Demo loss and pinned selection")
        expect("Background · Playing", 12)
        XCTAssertTrue(pin.isSelected)
        XCTAssertEqual(other.value as? String, "Playing")
        app.buttons["exitDemo"].tap()
    }

    @MainActor func testHushsignalHeadersAndVersionInOfflineDemo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        let header = app.staticTexts["signInName"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertEqual(header.label, "Hushsignal")
        capture("Hushsignal sign-in")
        app.buttons["tryDemo"].tap()
        let monitor = app.staticTexts["monitorName"]
        XCTAssertTrue(monitor.waitForExistence(timeout: 8))
        XCTAssertEqual(monitor.label, "Hushsignal")
        capture("Hushsignal demo monitor")
        app.buttons["Server settings"].tap()
        XCTAssertTrue(app.navigationBars["Hushsignal Settings"].waitForExistence(timeout: 5))
        let footer = app.staticTexts["settingsVersion"]
        if !footer.isHittable { app.swipeUp() }
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
        XCTAssertTrue(footer.label.hasPrefix("Hushsignal "), footer.label)
        XCTAssertTrue(footer.label.contains("Build "), footer.label)
        capture("Hushsignal settings and version")
        app.buttons["Done"].tap()
        app.buttons["exitDemo"].tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
    }

    @MainActor func testBundledDemoEntryListeningReplayAndExit() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        let start = app.buttons["tryDemo"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        func playing(_ item: XCUIElement) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        }
        for id in ["harbor", "cove"] {
            playing(app.buttons["watch-\(id)"])
            app.buttons["listen-\(id)"].tap()
            playing(app.buttons["listen-\(id)"])
        }
        capture("Hushsignal offline demo")
        app.buttons["watch-harbor"].tap()
        waitForCamera(app.staticTexts["cameraTitle"], "Harbor")
        app.swipeLeft()
        waitForCamera(app.staticTexts["cameraTitle"], "Cove")
        app.buttons["Recordings"].tap()
        let event = app.buttons["activity-Audio"].firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 5))
        if !event.isHittable { app.swipeUp() }
        event.tap()
        let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Playing from'"),
                                                object: app.staticTexts["playbackNote"])
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 8), .completed)
        capture("Hushsignal offline recording")
        app.buttons["Done"].tap()
        app.buttons["Close viewer"].tap()
        app.buttons["exitDemo"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["connect"].isEnabled)
    }

    #if targetEnvironment(simulator)
    @MainActor func testLiveZoomPreservesVideoSocketAndBothListeners() async throws {
        XCUIDevice.shared.orientation = .portrait
        let app = signedIn()
        func counts() async throws -> [String:Int] {
            let endpoint = try XCTUnwrap(URL(string: "http://127.0.0.1:18971/fixture"))
            let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            let (data, _) = try await URLSession.shared.data(for: request)
            return try JSONDecoder().decode([String:Int].self, from: data)
        }
        func playing(_ item: XCUIElement) {
            let condition = NSPredicate(format: "value == 'Playing'")
            let ready = XCTNSPredicateExpectation(predicate: condition, object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        }
        for name in ["nursery","yard"] {
            let pin = app.buttons["listen-\(name)"]
            pin.tap()
            playing(pin)
        }
        let first = app.buttons["watch-nursery"]
        playing(first)
        let before = try await counts()
        first.tap()
        let title = app.staticTexts["cameraTitle"]
        waitForCamera(title, "Nursery")
        let viewfinder = app.descendants(matching: .any)["viewfinder"].firstMatch
        let original = viewfinder.frame
        viewfinder.pinch(withScale: 2.5, velocity: 3)
        let reset = app.buttons["resetZoom"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        app.swipeLeft()
        waitForCamera(title, "Nursery")
        playing(title)
        XCTAssertTrue(reset.isHittable)
        XCTAssertGreaterThan(viewfinder.frame.height, original.height)
        // XCTest starts the pinch at opposite corners. If the image fills
        // the screen, its lower corner falls on the audio buttons on iPad.
        let coversControls = viewfinder.frame.intersects(app.buttons["listen-nursery"].frame)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        if coversControls { center.tap(); XCTAssertFalse(title.exists) }
        viewfinder.pinch(withScale: 0.2, velocity: -2)
        if coversControls { center.tap(); waitForCamera(title, "Nursery") }
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: reset)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 3), .completed)
        XCTAssertEqual(viewfinder.frame.height, original.height, accuracy: 1)
        let after = try await counts()
        for key in ["nursery_video", "nursery_audio", "yard_audio"] {
            XCTAssertEqual(after[key], 1, key)
            XCTAssertEqual(try XCTUnwrap(before["requests_" + key]), after["requests_" + key], key)
        }
        app.buttons["Close viewer"].tap()
        playing(first)
        assertColorBars(first)
        for name in ["nursery","yard"] { playing(app.buttons["listen-\(name)"]) }
        app.buttons["Server settings"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        let signOut = app.buttons["Sign out"]
        for _ in 0..<3 where !signOut.exists || !signOut.isHittable { app.swipeUp() }
        XCTAssertTrue(signOut.waitForExistence(timeout: 5))
        signOut.tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 5))
    }

    @MainActor func testPinchPanAndResetLiveCamera() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture", "-showLogin"]
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait }
        let demo = app.buttons["tryDemo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 10))
        demo.tap()
        let first = app.buttons["watch-harbor"]
        func playing(_ item: XCUIElement) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        }
        playing(first)
        let pin = app.buttons["listen-harbor"]
        pin.tap()
        playing(pin)
        first.tap()
        let title = app.staticTexts["cameraTitle"]
        let reset = app.buttons["resetZoom"]
        waitForCamera(title, "Harbor")
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
                MainActor.assumeIsolated { (app.frame.width > app.frame.height) == orientation.isLandscape }
            }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 8), .completed)
            let name = orientation.isLandscape ? "Landscape" : "Portrait"
            playing(title)
            XCTAssertFalse(reset.exists)
            capture(name + " original")
            app.pinch(withScale: 2.5, velocity: 3)
            XCTAssertTrue(reset.waitForExistence(timeout: 4))
            XCTAssertTrue(reset.isHittable)
            XCTAssertTrue(app.buttons["snapshot"].isHittable)
            XCTAssertTrue(app.buttons["viewerPiP"].exists)
            XCTAssertTrue(app.buttons["listen-harbor"].isSelected)
            capture(name + " pinch")
            let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.53))
            center.press(forDuration: 0.1, thenDragTo: edge)
            waitForCamera(title, "Harbor")
            playing(title)
            XCTAssertTrue(reset.exists)
            capture(name + " pan")
            if orientation.isLandscape {
                let percent = reset.value as? String
                XCUIDevice.shared.orientation = .portrait
                waitForCamera(title, "Harbor")
                XCTAssertEqual(reset.value as? String, percent)
                XCUIDevice.shared.orientation = orientation
                waitForCamera(title, "Harbor")
                XCTAssertEqual(reset.value as? String, percent)
            }
            center.tap()
            XCTAssertFalse(title.exists)
            center.tap()
            waitForCamera(title, "Harbor")
            reset.tap()
            XCTAssertFalse(reset.exists)
            assertDemoScene(app, daylight: true)
            app.swipeLeft()
            waitForCamera(title, "Cove")
            assertDemoScene(app, daylight: false)
            app.pinch(withScale: 2.1, velocity: 3)
            XCTAssertTrue(reset.waitForExistence(timeout: 4))
            app.buttons["Previous camera"].tap()
            waitForCamera(title, "Harbor")
            XCTAssertFalse(reset.exists)
            assertDemoScene(app, daylight: true)
            XCTAssertTrue(app.buttons["listen-harbor"].isSelected)
        }
        app.buttons["Close viewer"].tap()
        playing(first)
        XCTAssertTrue(pin.isSelected)
        app.buttons["exitDemo"].tap()
    }
    #endif

    @MainActor func testCommittedSwipeKeepsIncomingSceneAcrossRotation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        let start = app.buttons["tryDemo"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let harbor = app.buttons["watch-harbor"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: harbor)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        harbor.tap()
        defer { XCUIDevice.shared.orientation = .portrait }
        let title = app.staticTexts["cameraTitle"]
        waitForCamera(title, "Harbor")
        let sound = app.buttons["speaker-harbor"]
        let active = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: sound)
        XCTAssertEqual(XCTWaiter.wait(for: [active], timeout: 8), .completed)
        sound.tap()
        let startDrag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5))
        startDrag.tap()
        XCTAssertFalse(title.exists)
        startDrag.tap()
        waitForCamera(title, "Harbor")
        for x in [0.48, 0.62, 0.48] {
            let shortDrag = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
            startDrag.press(forDuration: 0.12, thenDragTo: shortDrag, withVelocity: .slow, thenHoldForDuration: 0.4)
            waitForCamera(title, "Harbor")
            XCTAssertEqual(sound.value as? String, "Off")
            assertDemoScene(app, daylight: true)
        }
        capture("Start synthetic swipe check")
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
                MainActor.assumeIsolated { (app.frame.width > app.frame.height) == orientation.isLandscape }
            }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 5), .completed)
            for left in [true, false, true, false] {
                if left { app.swipeLeft() } else { app.swipeRight() }
                waitForCamera(title, left ? "Cove" : "Harbor")
                assertDemoScene(app, daylight: !left)
                let current = app.buttons[left ? "speaker-cove" : "speaker-harbor"]
                XCTAssertEqual(current.value as? String, "Playing")
            }
            capture(orientation.isLandscape ? "Landscape harbor" : "Portrait harbor")
        }
        capture("End synthetic swipe check")
        app.buttons["Close viewer"].tap()
        XCTAssertTrue(harbor.exists)
        XCTAssertEqual(sound.value as? String, "Off")
        XCTAssertEqual(app.buttons["speaker-cove"].value as? String, "Off")
        app.buttons["exitDemo"].tap()
    }

    // Sample the sky inside the fitted 16:9 viewport, independent of letterboxing.
    // A label alone can't detect the wrong camera on a reused video surface.
    @MainActor private func assertDemoScene(_ app: XCUIApplication, daylight: Bool) {
        let shot = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: shot.size, format: format).image { _ in
            shot.draw(in: CGRect(origin: .zero, size: shot.size))
        }
        guard let image = normalized.cgImage else { return XCTFail("Missing frame") }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let videoHeight = min(h, w*9/16)
        let sideways = app.frame.width > app.frame.height && w < h
        let sampleRect = sideways
            ? CGRect(x: w*0.74, y: h*0.48, width: w*0.08, height: h*0.04)
            : CGRect(x: w*0.5-videoHeight*0.06, y: h*0.5-videoHeight*0.32,
                     width: videoHeight*0.12, height: videoHeight*0.08)
        guard let sample = image.cropping(to: sampleRect) else { return XCTFail("Missing sky") }
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.interpolationQuality = .high
            context?.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        XCTAssertGreaterThan(pixel[2], 60, "Black surface after swipe")
        XCTAssertEqual(pixel[1] > 154, daylight, "Wrong scene after swipe: \(pixel)")
    }

    @MainActor func testPasswordAutoFillMenu() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        let username = app.textFields["username"]
        XCTAssertTrue(username.waitForExistence(timeout: 12))
        let password = app.secureTextFields["password"]
        XCTAssertTrue(password.exists)
        XCTAssertFalse(app.buttons["connect"].isEnabled)
        username.tap()
        // Only check the system affordance. Never open the credential picker.
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func visible(_ label: String) -> XCUIElement? {
            for scope in [app, system] {
                for element in [scope.menuItems[label], scope.buttons[label], scope.staticTexts[label]] {
                    if element.exists && element.isHittable { return element }
                }
            }
            return nil
        }
        if visible("Passwords") == nil {
            password.tap()
            password.press(forDuration: 1.1)
            if let menu = visible("AutoFill") { menu.tap() }
        }
        guard visible("Passwords") != nil else {
            throw XCTSkip("This simulator keyboard does not expose the system Passwords menu.")
        }
    }

    @MainActor func testServerNextUsernameNextPasswordGo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        let server = app.textFields["server"]
        XCTAssertTrue(server.waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["signInName"].label, "Hushsignal")
        capture("Hushsignal sign-in")
        server.tap()
        server.typeText("\n")
        app.textFields["username"].typeText("fixture\n")
        let password = app.secureTextFields["password"]
        XCTAssertFalse(app.buttons["connect"].isEnabled)
        password.typeText(String(UUID().uuidString.prefix(8)).lowercased())
        XCTAssertTrue(app.buttons["connect"].isEnabled)
        password.typeText("\n")
        XCTAssertTrue(app.buttons["watch-yard"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.secureTextFields["password"].exists)
    }

    @MainActor func testCorrectServerAndRetryWithoutReenteringCredentials() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()
        let server = app.textFields["server"]
        let name = app.textFields["username"]
        let password = app.secureTextFields["password"]
        let submit = app.buttons["connect"]
        let notice = app.staticTexts["loginNotice"]
        XCTAssertTrue(server.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["pasteServer"].exists)
        name.tap()
        name.typeText("fixture\n")
        password.typeText(String(UUID().uuidString.prefix(8)).lowercased())
        let base = "http://127.0.0.1:18971"
        func setServer(_ value: String) {
            server.tap()
            app.buttons["clearServer"].tap()
            server.typeText(value)
            XCTAssertEqual(server.value as? String, value)
            XCTAssertTrue(submit.isEnabled)
            XCTAssertFalse(notice.exists)
            XCTAssertFalse(app.buttons["watch-yard"].exists)
        }
        func retained() {
            XCTAssertEqual(name.value as? String, "fixture")
            XCTAssertTrue(submit.isEnabled, "The existing password must still be available for a manual retry")
            XCTAssertTrue(password.exists)
            XCTAssertFalse(app.buttons["watch-yard"].exists)
        }
        for (url, message) in [(base + "?bad", "HTTPS"), (base + "/missing", "base path"),
                               (base + "/unavailable", "temporarily"), (base + "/rejected", "rejected")] {
            setServer(url)
            submit.tap()
            XCTAssertTrue(notice.waitForExistence(timeout: 10))
            XCTAssertTrue(notice.label.contains(message), notice.label)
            retained()
        }
        setServer("https://127.0.0.1:18972")
        submit.tap()
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        cancel.tap()
        retained()
        setServer(base)
        submit.tap()
        XCTAssertTrue(app.buttons["watch-yard"].waitForExistence(timeout: 10))
        XCTAssertFalse(password.exists)
    }

    // The outgoing title stays visible until the interactive slide finishes.
    @MainActor private func waitForCamera(_ title: XCUIElement, _ expected: String) {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 3), .completed)
        XCTAssertEqual(title.label, expected)
    }

    @MainActor func testOpenMixSwipeAndSignOut() {
        let app = signedIn()
        let name = app.textFields["username"]
        let first = app.buttons["listen-nursery"]
        let second = app.buttons["listen-yard"]
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        for id in ["nursery", "yard", "patio"] {
            let tile = app.buttons["watch-\(id)"]
            let listen = app.buttons["listen-\(id)"]
            let speaker = app.buttons["speaker-\(id)"]
            let pip = app.buttons["pip-\(id)"]
            for control in [speaker, listen, pip] {
                // Accessibility frames can differ from 44 by a few floating-point ULPs.
                XCTAssertGreaterThanOrEqual(control.frame.height, 44 - 0.00001)
                XCTAssertGreaterThanOrEqual(control.frame.width, 44 - 0.00001)
                XCTAssertTrue(tile.frame.contains(control.frame), "Audio controls must overlay the video")
                if control != pip || pip.isEnabled { XCTAssertTrue(control.isHittable) }
            }
            XCTAssertLessThanOrEqual(speaker.frame.maxX, listen.frame.minX)
            XCTAssertTrue(listen.label.contains("Background listening"))
            XCTAssertTrue(speaker.label.contains("Sound"))
            XCTAssertLessThanOrEqual(pip.frame.maxX, speaker.frame.minX)
            if pip.value as? String == "Unavailable on this device" { XCTAssertFalse(pip.isEnabled) }
        }
        let live = app.buttons["watch-yard"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: live)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 12), .completed)
        XCTAssertEqual(app.staticTexts["monitorName"].label, "Hushsignal")
        capture("Camera overview")
        // Auto must choose the source with working audio before enabling either mode.
        app.buttons["watch-yard"].tap()
        let source = app.staticTexts["videoSource"]
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertEqual(source.label, "yard")
        XCTAssertEqual(app.staticTexts["cameraTitle"].value as? String, "Playing")
        XCTAssertFalse(app.staticTexts["Connecting…"].exists)
        XCTAssertEqual(second.value as? String, "Off")
        app.buttons["Close viewer"].tap()
        assertColorBars(live)
        func playing(_ element: XCUIElement) {
            let ready = NSPredicate(format: "value == 'Playing'")
            let wait = XCTNSPredicateExpectation(predicate: ready, object: element)
            XCTAssertEqual(XCTWaiter.wait(for:[wait], timeout:10), .completed, "\(element.debugDescription)")
        }
        let speaker = app.buttons["speaker-nursery"]
        speaker.tap()
        playing(speaker)
        XCTAssertEqual(first.value as? String, "Off")
        XCTAssertFalse(app.buttons["Close viewer"].exists)
        capture("Foreground sound only")
        first.tap()
        playing(first)
        playing(speaker)
        capture("Background keeps the speaker on")
        first.tap()
        XCTAssertEqual(first.value as? String, "Off")
        playing(speaker)
        second.tap()
        playing(second)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertEqual(speaker.value as? String, "Off")
        XCTAssertEqual(first.value as? String, "Off")
        playing(second)
        first.tap()
        playing(first)
        playing(speaker)
        XCTAssertTrue(app.staticTexts["state-nursery"].label.contains("Background"))
        capture("Two independent listeners")
        app.buttons["watch-nursery"].tap()
        let viewport = app.staticTexts["cameraTitle"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertEqual(viewport.label, "Nursery")
        sleep(2)
        XCTAssertEqual(viewport.value as? String, "Playing")
        playing(speaker)
        speaker.tap()
        XCTAssertEqual(speaker.value as? String, "Off")
        XCTAssertEqual(first.value as? String, "Off")
        first.tap()
        playing(speaker)
        playing(first)
        XCTAssertTrue(app.staticTexts["viewerAudio"].label.contains("Background"))
        capture("Nursery video")
        app.swipeLeft()
        waitForCamera(viewport, "Back yard")
        sleep(2)
        XCTAssertEqual(viewport.value as? String, "Playing")
        XCTAssertEqual(source.label, "yard")
        // The other camera's controls only appear once we slide to its page.
        playing(second)
        capture("Second camera")
        app.swipeLeft()
        waitForCamera(viewport, "Patio")
        let silent = app.staticTexts["viewerAudio"]
        XCTAssertTrue(silent.waitForExistence(timeout: 6))
        XCTAssertEqual(silent.label, "No audio")
        playing(viewport)
        let retry = app.buttons["listen-patio"]
        XCTAssertEqual(retry.value as? String, "No audio")
        let silentSpeaker = app.buttons["speaker-patio"]
        XCTAssertEqual(silentSpeaker.value as? String, "No audio")
        silentSpeaker.tap()
        sleep(1)
        XCTAssertEqual(silentSpeaker.value as? String, "No audio")
        retry.tap()
        sleep(1)
        XCTAssertEqual(retry.value as? String, "No audio")
        XCTAssertEqual(viewport.value as? String, "Playing")
        capture("Video only remains watchable")
        app.swipeRight()
        waitForCamera(viewport, "Back yard")
        playing(viewport)
        let pip = app.buttons["viewerPiP"]
        if pip.value as? String == "Unavailable on this device" {
            XCTAssertFalse(pip.isEnabled)
            capture("PiP disabled on unsupported simulator")
        } else if pip.isEnabled {
            pip.tap()
            sleep(2)
            XCTAssertEqual(pip.value as? String, "Active")
            pip.tap()
        }
        app.buttons["Close viewer"].tap()
        playing(first)
        playing(second)
        XCTAssertEqual(app.staticTexts["state-patio"].label, "No audio")
        XCTAssertEqual(app.buttons["listen-patio"].value as? String, "No audio")
        assertColorBars(live)
        capture("Camera overlay with silent room")
        app.buttons["sources-yard"].tap()
        app.buttons["yard_preview"].tap()
        app.buttons["watch-yard"].tap()
        XCTAssertTrue(source.waitForExistence(timeout: 6))
        XCTAssertEqual(source.label, "yard_preview")
        XCTAssertTrue(app.staticTexts["viewerAudio"].label.contains("yard"))
        capture("Manual silent video and independent audio")
        app.buttons["Close viewer"].tap()
        playing(first)
        playing(second)
        XCUIDevice.shared.press(.home)
        sleep(6)
        app.activate()
        playing(first)
        playing(second)
        for id in ["nursery","yard"] {
            XCTAssertEqual(app.staticTexts["state-\(id)"].value as? String, "background rendered")
        }
        first.tap()
        playing(second)
        XCTAssertEqual(first.value as? String, "Off")
        playing(speaker)
        speaker.tap()
        app.buttons["speaker-yard"].tap()
        app.buttons["Server settings"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 4))
        let signOut = app.buttons["Sign out"]
        for _ in 0..<3 where !signOut.exists || !signOut.isHittable { app.swipeUp() }
        XCTAssertTrue(signOut.waitForExistence(timeout: 4))
        signOut.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 4))
    }

    @MainActor func testActivityTimeline() {
        let app = signedIn()
        app.buttons["watch-nursery"].tap()
        app.buttons["Recordings"].tap()
        defer { XCUIDevice.shared.orientation = .portrait }
        let timeline = app.descendants(matching: .any)["timeline"].firstMatch
        let slider = app.sliders["timelineZoom"]
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        XCTAssertTrue(timeline.isHittable && slider.isHittable)
        let moment = app.staticTexts["selectedMoment"]
        let original = moment.label
        capture("Overnight recording coverage and activity")
        // At default zoom this point lies inside the fixture's 9-minute gap.
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.45)).tap()
        let note = app.staticTexts["playbackNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 4))
        XCTAssertTrue(note.label.contains("No recording"), note.label)
        XCTAssertNotEqual(moment.label, original)
        let anchored = moment.label
        slider.adjust(toNormalizedSliderPosition: 0.65)
        XCTAssertEqual(anchored, moment.label)
        timeline.swipeRight()
        XCTAssertNotEqual(anchored, moment.label)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertTrue(slider.isHittable && timeline.isHittable)
        XCTAssertLessThanOrEqual(slider.frame.maxY, app.frame.maxY)
        XCTAssertGreaterThan(timeline.frame.minX, app.frame.width * 0.4)
        capture("Landscape video and zoom together")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        let audioEvent = app.buttons["activity-Audio"].firstMatch
        if !audioEvent.isHittable { app.swipeUp() }
        XCTAssertTrue(audioEvent.label.contains("Bark"))
        audioEvent.tap()
        let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Playing from'"), object: note)
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 10), .completed)
        capture("Playing a synthetic sound event")
        app.buttons["Jump to date and time"].tap()
        XCTAssertTrue(app.buttons["Jump and play"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        app.buttons["Done"].tap()
        app.buttons["Next camera"].tap()
        app.buttons["Recordings"].tap()
        XCTAssertTrue(app.staticTexts["noRecordings"].waitForExistence(timeout: 5))
        capture("Empty twelve hours")
        app.buttons["Done"].tap()
        app.buttons["Close viewer"].tap()
    }

    @MainActor func testMonitorSelection() {
        let app = signedIn()
        app.buttons["listen-yard"].tap()
        func toggle(_ id: String) {
            let row = app.switches["include-\(id)"]
            XCTAssertTrue(row.waitForExistence(timeout: 4))
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        app.buttons["Server settings"].tap()
        toggle("yard")
        XCTAssertTrue(app.navigationBars["Hushsignal Settings"].exists)
        capture("Camera visibility settings")
        app.buttons["Done"].tap()
        XCTAssertFalse(app.buttons["watch-yard"].exists)
        app.buttons["watch-nursery"].tap()
        app.swipeLeft()
        waitForCamera(app.staticTexts["cameraTitle"], "Patio")
        app.buttons["Close viewer"].tap()
        app.buttons["Server settings"].tap()
        toggle("nursery")
        toggle("patio")
        app.buttons["Done"].tap()
        let choose = app.buttons["chooseCameras"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        capture("All cameras hidden")
        choose.tap()
        for id in ["nursery", "yard", "patio"] { toggle(id) }
        app.buttons["Done"].tap()
        XCTAssertEqual(app.buttons["listen-yard"].value as? String, "Off")
    }

    // The loopback yard fixture always has vivid SMPTE bars in the center.
    // A live socket or a ready display layer alone cannot prove it is onscreen.
    @MainActor private func assertColorBars(_ tile: XCUIElement) {
        let width = 64, height = 36
        for _ in 0..<4 {
            guard let image = tile.screenshot().image.cgImage else { return XCTFail("Missing test image") }
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            let count = rgba.withUnsafeMutableBytes { storage -> Int in
                guard let context = CGContext(data: storage.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                var chromatic = 0
                for row in 14..<22 {
                    for col in 10..<54 {
                        let i = 4 * (row * width + col)
                        let high = max(storage[i], storage[i+1], storage[i+2])
                        let low = min(storage[i], storage[i+1], storage[i+2])
                        if high - low > 80 { chromatic += 1 }
                    }
                }
                return chromatic
            }
            if count > 120 { return }
            RunLoop.current.run(until: Date.now.addingTimeInterval(0.2))
        }
        XCTFail("A live display layer did not return to its grid tile")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
