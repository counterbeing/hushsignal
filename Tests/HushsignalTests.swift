import XCTest
import AVFoundation
import SwiftUI
import UIKit
@testable import Hushsignal

final class Probe: @unchecked Sendable {
    private let lock = NSLock()
    private var hits = 0
    private var handoffHits = 0
    private var soloHits = 0
    var secondOnly: Int { lock.withLock { soloHits } }
    var secondAndThirdOnly: Int { lock.withLock { handoffHits } }
    var simultaneous: Int { lock.withLock { hits } }

    func inspect(_ buffer: AVAudioPCMBuffer) {
        let count = Int(buffer.frameLength)
        guard count >= 1024, let data = buffer.floatChannelData?[0] else { return }
        func magnitude(_ frequency: Double) -> Double {
            let c = 2 * cos(2 * .pi * frequency / buffer.format.sampleRate)
            var a = 0.0, b = 0.0
            for i in 0..<count {
                let y = Double(data[i]) + c * a - b
                b = a
                a = y
            }
            return sqrt(max(0, a*a+b*b-c*a*b)) / Double(count)
        }
        if magnitude(440) < 0.001 && magnitude(660) > 0.002 && magnitude(880) > 0.002 {
            lock.withLock { handoffHits += 1 }
        }
        if magnitude(440) < 0.001 && magnitude(660) > 0.002 && magnitude(880) < 0.001 {
            lock.withLock { soloHits += 1 }
        }
        // Both independent tones must be present in the same rendered mix.
        if magnitude(440) > 0.002 && magnitude(660) > 0.002 && magnitude(1300) < 0.001 {
            lock.withLock { hits += 1 }
        }
    }
}

final class HushsignalTests: XCTestCase {
    func testLiveZoomTracksFocusAndBoundsAcrossRotations() {
        let phone = CGSize(width: 400, height: 800)
        let image = CGSize(width: 1920, height: 1080)
        let focus = CGPoint(x: 100, y: 400)
        var zoom = LiveZoom()
        zoom.move(from: focus, to: focus, by: 2, in: phone, image: image)
        XCTAssertEqual(zoom.scale, 2)
        XCTAssertEqual(zoom.offset(in: phone, image: image), CGSize(width: 100, height: 0))
        XCTAssertEqual(zoom.visibleSize(in: phone, image: image), CGSize(width: 400, height: 450))
        zoom.move(from: .zero, to: CGPoint(x: 5000, y: -5000), by: 1, in: phone, image: image)
        XCTAssertEqual(zoom.offset(in: phone, image: image), CGSize(width: 200, height: 0))
        let landscape = CGSize(width: 800, height: 400)
        XCTAssertEqual(zoom.offset(in: landscape, image: image).width, 2800 / 9.0, accuracy: 0.01)
        zoom.move(from: focus, to: focus, by: 25, in: phone, image: image)
        XCTAssertEqual(zoom.scale, 6)
        zoom.move(from: .zero, to: CGPoint(x: -5000, y: 5000), by: 1, in: phone, image: image)
        XCTAssertEqual(zoom.offset(in: phone, image: image), CGSize(width: -1000, height: 275))
        zoom.move(from: focus, to: focus, by: 0.01, in: phone, image: image)
        XCTAssertEqual(zoom, LiveZoom())
    }

    func testLiveZoomKeepsPillarboxesCenteredAndIgnoresUnreadyFrames() {
        var zoom = LiveZoom()
        let tablet = CGSize(width: 1200, height: 800)
        let vertical = CGSize(width: 720, height: 1280)
        let anchor = CGPoint(x: 600, y: 420)
        zoom.move(from: anchor, to: .zero, by: 3, in: tablet, image: .zero)
        zoom.move(from: anchor, to: .zero, by: .nan, in: tablet, image: vertical)
        XCTAssertEqual(zoom, LiveZoom())
        zoom.move(from: anchor, to: CGPoint(x: 300, y: 480), by: 2, in: tablet, image: vertical)
        XCTAssertEqual(zoom.offset(in: tablet, image: vertical), CGSize(width: 0, height: 40))
        zoom.move(from: .zero, to: CGPoint(x: 1000, y: -1000), by: 1, in: tablet, image: vertical)
        XCTAssertEqual(zoom.offset(in: tablet, image: vertical), CGSize(width: 0, height: -400))
    }

    func testNativeTabletWindowsAndPhoneLayout() throws {
        // The runtime dictionary resolves device-specific keys and omits the
        // other idiom. Check both families in the actual packaged plist.
        let data = try Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any])
        XCTAssertEqual(Set(try XCTUnwrap(plist["UIDeviceFamily"] as? [Int])), [1, 2])
        let orientations = try XCTUnwrap(plist["UISupportedInterfaceOrientations~ipad"] as? [String])
        let phone = try XCTUnwrap(plist["UISupportedInterfaceOrientations"] as? [String])
        XCTAssertEqual(Set(phone), Set(["Portrait", "LandscapeLeft", "LandscapeRight"]
            .map { "UIInterfaceOrientation" + $0 }))
        XCTAssertEqual(Set(orientations), Set(["Portrait", "PortraitUpsideDown", "LandscapeLeft", "LandscapeRight"]
            .map { "UIInterfaceOrientation" + $0 }))
        func grid(_ w: CGFloat, _ h: CGFloat, _ n: Int, _ tablet: Bool = true) -> Int {
            MonitorLayout(size: CGSize(width: w, height: h), count: n, tablet: tablet).columns
        }
        XCTAssertEqual(grid(1376, 932, 1), 1)
        XCTAssertEqual(grid(1376, 932, 2), 2)
        XCTAssertEqual(grid(1376, 932, 6), 3)
        XCTAssertEqual(grid(1032, 1272, 2), 1)
        XCTAssertEqual(grid(1032, 1272, 4), 2)
        XCTAssertEqual(grid(670, 900, 4), 1)
        XCTAssertEqual(grid(320, 570, 10), 1)
        XCTAssertEqual(grid(402, 750, 2, false), 1)
        XCTAssertEqual(grid(790, 320, 2, false), 2)
        for size in [CGSize(width: 1376, height: 925), CGSize(width: 820, height: 520),
                     CGSize(width: 700, height: 360), CGSize(width: 1000, height: 345)] {
            let layout = ReplayLayout(size: size, tablet: true)
            let width = try XCTUnwrap(layout.previewWidth)
            XCTAssertGreaterThanOrEqual(size.width - width - 2 * layout.inset - 16, 330)
            XCTAssertLessThanOrEqual(width * 9 / 16 + 84, size.height)
        }
        XCTAssertNil(ReplayLayout(size: .init(width: 1032, height: 1240), tablet: true).previewWidth)
        XCTAssertNil(ReplayLayout(size: .init(width: 340, height: 300), tablet: true).previewWidth)
    }

    func testApplicationIdentityAndPermissionCopy() throws {
        let app = Bundle.main
        XCTAssertEqual(app.bundleIdentifier, "com.corylogan.hushsignal")
        XCTAssertEqual(app.bundleURL.lastPathComponent, "Hushsignal.app")
        XCTAssertEqual(app.executableURL?.lastPathComponent, "Hushsignal")
        for key in ["CFBundleDisplayName", "CFBundleName", "CFBundleExecutable"] {
            XCTAssertEqual(app.object(forInfoDictionaryKey: key) as? String, "Hushsignal", key)
        }
        let prompt = try XCTUnwrap(app.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") as? String)
        XCTAssertTrue(prompt.hasPrefix("Hushsignal "))
        XCTAssertNil(app.object(forInfoDictionaryKey: "NSCameraUsageDescription"))
        XCTAssertNil(app.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription"))
    }

    @MainActor
    func testPiPRequiresAButtonAndDoesNotOwnPinnedAudio() throws {
        let home = Home()
        home.startDemo()
        defer { home.signOut() }
        let room = try XCTUnwrap(home.rooms.first)
        room.toggle(.background)
        home.open(room)
        let picture = try XCTUnwrap(home.video?.picture)
        for phase in [ScenePhase.active, .inactive, .background, .active] {
            home.changePhase(phase)
            XCTAssertNil(picture.pip)
            XCTAssertNil(home.pipID)
            XCTAssertEqual(room.audioMode, .background)
        }
        home.close()
        XCTAssertNil(picture.pip)
        XCTAssertEqual(room.audioMode, .background)
    }

    func testOvernightCoverageBridgesOnlyShortVisualGaps() throws {
        let end = History.duration
        let rows = [(0.0,10.0),(20,30),(41,51)].map {
            History.Recording(start_time: $0.0, end_time: $0.1, motion: 1, objects: 1)
        }
        let events = [9.0,20.0].map {
            History.Review(camera: "demo", start_time: $0, end_time: $0+1,
                           data: .init(audio: ["tone"],objects: nil))
        }
        var pages = [Double:History]()
        for i in 1...12 {
            let bound = 3600*Double(i)
            pages[bound] = History(camera: "demo", end: bound, recordings: i == 1 ? rows : [],
                                   reviews: i == 1 ? events : [])
        }
        let h = History(ending: end, pages: pages)
        XCTAssertEqual(h.end - h.start, 43200)
        XCTAssertTrue(h.coverageKnown && h.reviewKnown)
        XCTAssertEqual(h.displaySpans.filter { $0.lane == .recorded }.map(\.start), [0,41])
        XCTAssertEqual(h.displaySpans.filter { $0.lane == .recorded }.map(\.end), [30,51])
        XCTAssertEqual(h.spans.filter { $0.lane == .recorded }.count, 3)
        XCTAssertEqual(h.displaySpans.filter { $0.lane == .motion }.count, 3)
        XCTAssertEqual(h.displaySpans.filter { $0.lane == .object }.count, 3)
        XCTAssertEqual(h.displaySpans.filter { $0.lane == .audio }.count, 2)
        for time in [10.0,15,19,30,40,51] { XCTAssertEqual(h.recorded(time), false) }
        for time in [0.0,9,20,29,41,50] { XCTAssertEqual(h.recorded(time), true) }
        pages.removeValue(forKey: 7200)
        let partial = History(ending: end, pages: pages)
        XCTAssertFalse(partial.coverageKnown)
        XCTAssertNil(partial.recorded(4500))
        XCTAssertEqual(partial.recorded(20), true)
        XCTAssertEqual(partial.recorded(7400), false)
    }

    func testZoomAnchorsSelectedMomentAndAdaptsTicks() {
        func scale(_ zoom: Double, _ width: CGFloat) -> TimelineWindow {
            TimelineWindow(start: 0, end: 43200, selected: 18000, zoom: zoom, width: width)
        }
        let normal = scale(2,280)
        XCTAssertEqual(normal.duration,10800)
        XCTAssertEqual(normal.tick,3600)
        XCTAssertEqual(scale(2,420).tick,1800)
        XCTAssertEqual(scale(0,280).duration,43200)
        for level in [0.0,1,2,3,5,7] {
            let window = scale(level, 280)
            XCTAssertEqual(window.position(18000),normal.position(18000),accuracy: 0.00001)
            XCTAssertEqual(window.time(window.position(18000)),18000)
        }
        XCTAssertLessThan(scale(6,280).tick,normal.tick)
    }

    @MainActor
    func testBundledDemoMixesLocallyAndHasIsolatedHistory() async throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.corylogan.hushsignal")
        XCTAssertEqual(Vault.key[kSecAttrService as String] as? String, Bundle.main.bundleIdentifier)
        let home = Home()
        home.startDemo()
        let api = try XCTUnwrap(home.client)
        let demo = try XCTUnwrap(api.demo)
        XCTAssertNil(api.access)
        XCTAssertThrowsError(try api.socket("harbor"))
        XCTAssertEqual(home.rooms.map(\.camera.id), ["harbor","cove"])
        let desk = home.desk
        let probe = Probe()
        try await desk.activate()
        desk.mixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { pcm,_ in probe.inspect(pcm) }
        defer { desk.mixer.removeTap(onBus: 0); home.signOut() }
        XCTAssertEqual(desk.engine.mainMixerNode.outputVolume, 0)
        for room in home.rooms {
            let history = try await api.history(room.camera, ending: demo.start+600)
            XCTAssertEqual(history.recorded(demo.start+4), true)
            XCTAssertEqual(history.recorded(demo.start+16), false)
            let (url, offset) = try demo.recording(room.camera, time: demo.start+4)
            XCTAssertTrue(url.isFileURL)
            XCTAssertEqual(offset, 4)
            let tracks = try await AVURLAsset(url: url).load(.tracks)
            XCTAssertTrue(tracks.contains { $0.mediaType == .audio })
            XCTAssertTrue(tracks.contains { $0.mediaType == .video })
        }
        home.rooms.forEach { $0.toggle(.background) }
        for _ in 0..<70 where probe.simultaneous < 2 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(home.rooms.allSatisfy { $0.state.active })
        XCTAssertGreaterThan(probe.simultaneous, 0)
        home.rooms.first?.stop()
        XCTAssertEqual(home.rooms.last?.state, .playing)
    }

    @MainActor
    func testPasswordAutoFillFieldTraits() async throws {
        // Inspect only public field traits on a new, empty login form.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: SignIn(home: Home()))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        func inputs(_ view: UIView) -> [UITextField] {
            if let field = view as? UITextField { return [field] }
            return view.subviews.flatMap { inputs($0) }
        }
        for _ in 0..<30 where inputs(controller.view).count < 3 {
            try await Task.sleep(for: .milliseconds(100))
        }
        let fields = inputs(controller.view)
        XCTAssertEqual(fields.count, 3)
        let server = try XCTUnwrap(fields.first { $0.textContentType == .URL })
        let username = try XCTUnwrap(fields.first { $0.textContentType == .username })
        let password = try XCTUnwrap(fields.first { $0.textContentType == .password })
        XCTAssertEqual(server.keyboardType, .URL)
        XCTAssertEqual(server.returnKeyType, .next)
        XCTAssertEqual(username.returnKeyType, .next)
        XCTAssertEqual(password.returnKeyType, .go)
        XCTAssertTrue(password.isSecureTextEntry)
        XCTAssertFalse(username.isSecureTextEntry)
    }

    @MainActor
    func testSignInRequestsKeepTheHTTPSPortAndProxyPrefix() async throws {
        let origin = "https://127.0.0.1:18972"
        let initial = Frigate(try Access.address(origin))
        var fingerprint: String?
        do {
            try await initial.login(UUID().uuidString, password: UUID().uuidString)
            XCTFail("The disposable TLS certificate must first be verified")
        } catch Issue.certificate(let value) { fingerprint = value }
        initial.close()
        let pin = try XCTUnwrap(fingerprint)
        func counts() async throws -> [String:Int] {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18971/fixture"))
            let (data, _) = try await URLSession.shared.data(from: url)
            return try JSONDecoder().decode([String:Int].self, from: data)
        }
        for prefix in ["", "/frigate", "/front%20door/frigate", "/front%2Fdoor"] {
            for suffix in ["", "/", "///"] {
                let path = prefix + suffix
                do {
                    let before = try await counts()
                    let address = try Access.address(origin + path)
                    XCTAssertEqual(address.absoluteString, origin + prefix + "/")
                    let api = Frigate(address, pin: pin)
                    defer { api.close() }
                    try await api.login(UUID().uuidString, password: UUID().uuidString)
                    let cameras = try await api.cameras()
                    XCTAssertEqual(cameras.count, 3)
                    let first = try XCTUnwrap(cameras.first)
                    let socket = try api.socket(first.id)
                    defer { socket.cancel(with: .goingAway, reason: nil) }
                    socket.resume()
                    try await socket.send(.string(#"{"type":"mse","value":"avc1.640029"}"#))
                    _ = try await socket.receive()
                    guard case .data(let packet) = try await socket.receive(), !packet.isEmpty else {
                        XCTFail("No video init segment"); continue
                    }
                    let history = try await api.history(first, ending: floor(Date.now.timeIntervalSince1970))
                    XCTAssertTrue(history.coverageKnown && history.reviewKnown)
                    let (vod, _) = try await api.playback(first, at: Date.now.addingTimeInterval(-600))
                    XCTAssertTrue(vod.absoluteString.hasPrefix(origin + prefix + "/vod/nursery/start/"))
                    let after = try await counts()
                    for (route, delta) in [("/live/mse/api/ws",1), ("/api/nursery/recordings",2), ("/api/review",1)] {
                        let key = "GET " + prefix + route
                        XCTAssertEqual(after[key, default: 0], before[key, default: 0] + delta, key)
                    }
                    for (method, route) in [("GET","auth/first_time_login"), ("POST","login"),
                                            ("GET","profile"), ("GET","config")] {
                        let key = method + " " + prefix + "/api/" + route
                        XCTAssertEqual(after[key, default: 0], before[key, default: 0] + 1, key + " for " + path)
                    }
                } catch {
                    XCTFail("Sign-in failed for synthetic path '\(path)' with \(Issue.signInMessage(error))")
                }
            }
        }
    }

    @MainActor
    func testRecordingManifestThroughRootAndProxy() async throws {
        // AVPlayer uses system trust. Use the simulator-only loopback HTTP
        // fixture here, independently of the pinned HTTPS/WSS checks above.
        let origin = "http://127.0.0.1:18971"
        for path in ["", "/", "/frigate", "/frigate/"] {
            let client = Frigate(try Access.address(origin + path))
            defer { client.close() }
            try await client.login(UUID().uuidString, password: UUID().uuidString)
            let cameras = try await client.cameras()
            let camera = try XCTUnwrap(cameras.first)
            let (url, cookie) = try await client.playback(camera, at: Date.now.addingTimeInterval(-600))
            let prefix = path.contains("frigate") ? "/frigate" : ""
            XCTAssertTrue(url.absoluteString.hasPrefix(origin + prefix + "/vod/nursery/start/"))
            let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey:[cookie]])
            let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            player.isMuted = true
            defer { player.pause() }
            player.play()
            for _ in 0..<60 where player.currentTime().seconds < 0.2 { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertGreaterThan(player.currentTime().seconds, 0.1)
        }
    }

    @MainActor
    func testViewerHandoffKeepsOnlyNewRoomAndPinnedRoom() async throws {
        let base = try Access.address("http://127.0.0.1:18971")
        let api = Frigate(base)
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let home = Home()
        let list = ["nursery", "yard", "den"].enumerated().map { i, name in
            Camera(id: name, name: name, sources: [name], order: i, recorded: true)
        }
        home.configure(list, api: api)
        let a = home.rooms[0], b = home.rooms[1], c = home.rooms[2]
        func counts() async throws -> [String:Int] {
            let (data, _) = try await URLSession.shared.data(from: base.appending(path: "fixture"))
            return try JSONDecoder().decode([String:Int].self, from: data)
        }
        let before = try await counts()
        let desk = home.desk, probe = Probe()
        try await desk.activate()
        desk.mixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { pcm,_ in probe.inspect(pcm) }
        defer {
            desk.mixer.removeTap(onBus: 0)
            home.close()
            home.rooms.forEach { $0.stop() }
            api.close()
        }
        XCTAssertEqual(desk.engine.mainMixerNode.outputVolume, 0)
        c.toggle(.background)
        home.open(a)
        for _ in 0..<70 where !a.state.active || !c.state.active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(a.state.active && c.state.active)
        XCTAssertFalse(b.selected)
        home.step(1)
        for _ in 0..<60 where probe.secondAndThirdOnly < 3 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertGreaterThanOrEqual(probe.secondAndThirdOnly, 3)
        XCTAssertEqual(a.state, .stopped)
        XCTAssertEqual(b.audioMode, .foreground)
        XCTAssertEqual(c.audioMode, .background)
        b.toggle(.background)
        home.step(-1)
        XCTAssertEqual(b.audioMode, .background)
        home.step(1)
        let after = try await counts()
        for id in ["yard", "den"] {
            let key = "requests_" + id + "_audio"
            XCTAssertEqual(after[key, default: 0] - before[key, default: 0], 1)
            XCTAssertEqual(after[id + "_audio"], 1)
        }
        b.toggle(.foreground)
        home.open(b)
        home.reconcile()
        XCTAssertFalse(b.selected, "Reopening the active page must preserve a deliberate mute")
        home.step(-1)
        XCTAssertEqual(a.audioMode, .foreground)
        home.close()
        XCTAssertFalse(a.selected)
        XCTAssertEqual(c.audioMode, .background)
        a.toggle(.foreground)
        home.open(a)
        home.close()
        XCTAssertEqual(a.audioMode, .foreground, "A grid listener stays on when returning from its own page")
    }

    @MainActor
    func testSignInChecksTheDestinationBeforePostingAndRefusesRedirects() async throws {
        let base = try Access.address("http://127.0.0.1:18971")
        for bad in ["https://", "https://a.example:99999", "https://a.example/bad path",
                    "https://example.org/../login", "https://a.example//api"] {
            XCTAssertThrowsError(try Access.address(bad))
        }
        for (route, expected) in [("missing", Issue.wrongServer), ("html", .wrongServer),
                                  ("redirect", .redirect), ("rejected", .login), ("unavailable", .offline)] {
            let client = Frigate(base.appending(path: route))
            defer { client.close() }
            do {
                try await client.login(UUID().uuidString, password: UUID().uuidString)
                XCTFail("Expected a recoverable sign-in failure")
            } catch {
                XCTAssertEqual(Issue.signInMessage(error), Issue.signInMessage(expected))
            }
            XCTAssertNil(client.access)
        }
        let (data, _) = try await URLSession.shared.data(from: base.appending(path: "fixture"))
        let counts = try JSONDecoder().decode([String:Int].self, from: data)
        XCTAssertEqual(counts["unexpected-post", default: 0], 0)
        let older = Frigate(base.appending(path: "older"))
        defer { older.close() }
        try await older.login(UUID().uuidString, password: UUID().uuidString)
        XCTAssertNotNil(older.access)
    }

    @MainActor
    func testHistoryCoverageAndReviewLabels() async throws {
        let api = Frigate(try Access.address("http://127.0.0.1:18971"))
        defer { api.close() }
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let list = try await api.cameras()
        let end = 1_800_000_000.0
        let history = try await api.history(list[0], ending: end)
        XCTAssertEqual(history.spans.filter { $0.lane == .recorded }.count, 2)
        XCTAssertEqual(history.recorded(end - 2100), true)
        XCTAssertEqual(history.recorded(end - 1800), false)
        XCTAssertEqual(history.recorded(end - 600), true)
        XCTAssertEqual(history.spans.filter { $0.lane == .audio }.map(\.name), ["bark"])
        XCTAssertTrue(history.spans.contains { $0.lane == .object && $0.name == "person" })
        XCTAssertEqual(history.spans.filter { $0.lane == .motion }.count, 2)
        let empty = try await api.history(list[1], ending: end)
        XCTAssertTrue(empty.reviewKnown && empty.coverageKnown && empty.spans.isEmpty)
        let denied = try await api.history(list[2], ending: end)
        XCTAssertFalse(denied.reviewKnown || denied.coverageKnown)
        XCTAssertNil(denied.recorded(end - 200))
    }

    @MainActor
    func testLiveHandoffVisibilityAndServerIsolation() async throws {
        let base = try Access.address("http://127.0.0.1:18971")
        let api = Frigate(base)
        defer { api.close() }
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let list = try await api.cameras()
        let suite = "test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = Home()
        home.configure(list, api: api, defaults: defaults)
        let a = home.rooms[0], b = home.rooms[1], c = home.rooms[2]
        defer {
            home.close()
            for room in home.rooms { home.grid(room.camera.id, visible: false); room.stop() }
        }
        func counts() async throws -> [String:Int] {
            let (data, _) = try await URLSession.shared.data(from: base.appending(path: "fixture"))
            return try JSONDecoder().decode([String:Int].self, from: data)
        }
        XCTAssertEqual(home.visibleRooms.count, 3)
        let before = try await counts()
        home.grid("nursery", visible: true)
        let feed = try XCTUnwrap(home.streams["nursery"])
        let picture = try XCTUnwrap(feed.picture)
        let layer = picture.layer
        let tile = VideoSurface.Canvas()
        let viewer = VideoSurface.Canvas()
        tile.display(picture, viewer: false)
        XCTAssertTrue(layer.superlayer === tile.layer)
        for _ in 0..<50 where feed.codec.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(feed.codec.isEmpty)
        home.open(a)
        XCTAssertTrue(home.video === feed)
        XCTAssertTrue(home.video?.picture?.layer === layer)
        viewer.display(picture, viewer: true)
        tile.display(picture, viewer: false)
        XCTAssertTrue(layer.superlayer === viewer.layer)
        home.step(1)
        home.step(-1)
        home.close()
        viewer.display(picture, viewer: true)
        XCTAssertTrue(layer.superlayer === tile.layer, "The departing viewer must not reclaim the layer")
        try await Task.sleep(for: .milliseconds(500))
        let after = try await counts()
        XCTAssertEqual((after["requests_nursery_video"] ?? 0) - (before["requests_nursery_video"] ?? 0), 1)
        XCTAssertEqual(after["nursery_video"], 1)
        XCTAssertFalse(home.streams["yard"]!.selected)
        home.grid("yard", visible: true)
        b.toggle(.background)
        for _ in 0..<40 where !b.state.active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(b.state.active)
        home.include(b, false)
        XCTAssertEqual(b.state, .stopped)
        XCTAssertFalse(home.streams["yard"]!.selected)
        XCTAssertEqual(CameraVisibility(base, defaults: defaults).hidden(in: list), ["yard"])
        let other = CameraVisibility(try Access.address("https://example.org"), defaults: defaults)
        XCTAssertTrue(other.hidden(in: list).isEmpty)
        home.open(a)
        home.step(1)
        XCTAssertTrue(home.current === c)
        home.include(c, false)
        XCTAssertNil(home.video)
        home.include(a, false)
        XCTAssertTrue(home.visibleRooms.isEmpty)
        XCTAssertEqual(home.rooms.count, 3)
        try await Task.sleep(for: .milliseconds(500))
        let stopped = try await counts()
        XCTAssertEqual(stopped["nursery_video"] ?? 0, 0)
        XCTAssertEqual(stopped["yard_video"] ?? 0, 0)
        XCTAssertEqual(stopped["yard_audio"] ?? 0, 0)
        home.include(a, true)
        XCTAssertEqual(home.visibleRooms.map(\.camera.id), ["nursery"])
    }

    func testNoOutputCycleAndRecovery() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 2))
        let ring = try Playout(format)
        func buffer(_ count: UInt32, _ value: Float) throws -> AVAudioPCMBuffer {
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
            pcm.frameLength = count
            for i in 0..<Int(count) {
                pcm.floatChannelData![0][i] = value
                pcm.floatChannelData![1][i] = -value
            }
            return pcm
        }
        let input = try buffer(800, 0.25)
        let output = try buffer(1024, 1)
        let list = output.mutableAudioBufferList
        try ring.enqueue(input)
        XCTAssertEqual(ring.render(list, frames: 1024), 0, "Wait for the priming interval")
        XCTAssertEqual(output.floatChannelData![0][30], 0)
        for _ in 0..<8 { try ring.enqueue(input) }
        XCTAssertThrowsError(try ring.enqueue(input)) {
            guard case Issue.offline = $0 else { return XCTFail("Expected a recoverable disconnect") }
        }
        XCTAssertEqual(ring.consumed, 0, "Receiving data cannot prove playback")
        for _ in 0..<7 { XCTAssertEqual(ring.render(list, frames: 1024), 1024) }
        try ring.enqueue(buffer(800, 0.5))
        // 7200 - (7 * 1024) = 32 frames left from the first fill.
        XCTAssertEqual(ring.render(list, frames: 1024), 832)
        XCTAssertEqual(output.floatChannelData![0][31], 0.25)
        XCTAssertEqual(output.floatChannelData![1][32], -0.5, "Both channels must wrap")
        XCTAssertEqual(output.floatChannelData![1][832], 0, "Clear stale audio on underrun")
        try ring.enqueue(input)
        XCTAssertEqual(ring.render(list, frames: 1024), 0)
        try ring.enqueue(input)
        XCTAssertEqual(ring.render(list, frames: 1024), 1024)
        XCTAssertEqual(ring.consumed, 9024)
    }

    func testNoCredentialURLsOrDowngrade() throws {
        XCTAssertThrowsError(try Access.address("https://user@example.org"))
        XCTAssertThrowsError(try Access.address("http://192.0.2.1:8971"))
        XCTAssertThrowsError(try Access.address("https://example.org?token=x"))
        XCTAssertEqual(try Access.address("house.example:8971/frigate").absoluteString, "https://house.example:8971/frigate/")
    }

    func testCameraAccessAndSourceDeduplication() throws {
        let json = #"{"cameras":{"foo":{"live":{"streams":{"high":"foo","low":"foo"}}},"hidden":{},"bar":{"enabled":false}}}"#
        let list = try Camera.parse(Data(json.utf8), allowed: ["foo","bar"])
        XCTAssertEqual(list.map(\.id), ["foo"])
        XCTAssertEqual(list.first?.sources, ["foo"])
    }

    func testRejectMalformedAndUnconfiguredSamples() {
        var parser = Fragment(.sound)
        for bytes: [UInt8] in [[0], [0,0,0,0,1,2,3,4], [0,0,0,9,109,100,97,116,0], [255,255,255,255,1,2,3,4]] {
            XCTAssertThrowsError(try parser.accept(Data(bytes)))
        }
    }

    @MainActor
    func testPinnedTLSAndCodecNegotiation() async throws {
        let address = try Access.address("https://127.0.0.1:18972")
        let first = Frigate(address)
        var pin: String?
        do {
            try await first.login(UUID().uuidString, password: UUID().uuidString)
            XCTFail("An untrusted certificate must be rejected before credentials are sent")
        } catch Issue.certificate(let value) {
            pin = value
        }
        first.close()
        let client = Frigate(address, pin: try XCTUnwrap(pin))
        defer { client.close() }
        try await client.login(UUID().uuidString, password: UUID().uuidString)
        let list = try await client.cameras()
        let bad = Frigate(address, pin: "untrusted")
        do {
            try await bad.login(UUID().uuidString, password: UUID().uuidString)
            XCTFail("Wrong pin accepted")
        } catch Issue.certificate { }
        bad.close()
        XCTAssertEqual(list.count, 3)
        let desk = SoundDesk()
        for (source, name) in [("voice","FLAC"), ("voice_opus","Opus")] {
            let room = Feed(Camera(id: source, name: name, sources: [source], order: 1, recorded: false),
                            client: client, desk: desk)
            room.toggle(.background)
            for _ in 0..<50 where !room.state.active { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertEqual(room.state, .playing, name)
            XCTAssertEqual(room.codec, name)
            room.stop()
        }
    }

    @MainActor
    func testAutoAndManualSourcesPreserveListeners() async throws {
        let base = try Access.address("http://127.0.0.1:18971")
        let api = Frigate(base)
        defer { api.close() }
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let cameras = try await api.cameras()
        let desk = SoundDesk()
        let yard = Feed(try XCTUnwrap(cameras.first { $0.id == "yard" }), client: api, desk: desk)
        let patio = Feed(try XCTUnwrap(cameras.first { $0.id == "patio" }), client: api, desk: desk)
        defer { yard.stop(); patio.stop() }
        func requests(_ key: String) async throws -> Int {
            let (data, _) = try await URLSession.shared.data(from: base.appending(path: "fixture"))
            return try JSONDecoder().decode([String:Int].self, from: data)["requests_\(key)_audio"] ?? 0
        }

        XCTAssertEqual(yard.camera.sources, ["yard_preview","yard"])
        let auto = await yard.bestVideoSource()
        XCTAssertEqual(auto, "yard")
        XCTAssertFalse(desk.engine.isRunning, "Viewing must not start audio")
        XCTAssertEqual(yard.state, .stopped)
        yard.toggle(.background)
        for _ in 0..<45 where !yard.state.active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(yard.state, .playing)
        let count = try await requests("yard")
        yard.choose("yard_preview")
        let manual = await yard.bestVideoSource()
        XCTAssertEqual(manual, "yard_preview")
        XCTAssertEqual(yard.source, "yard")
        XCTAssertEqual(yard.state, .playing)
        yard.choose(nil)
        let restored = await yard.bestVideoSource()
        XCTAssertEqual(restored, "yard")
        let fallback = await patio.bestVideoSource()
        XCTAssertNil(fallback)
        XCTAssertEqual(patio.state, .noAudio)
        XCTAssertFalse(patio.selected)
        patio.toggle(.background)
        for _ in 0..<40 where patio.state != .noAudio { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(patio.state, .noAudio)
        XCTAssertEqual(patio.source, "")
        XCTAssertNil(patio.audioMode)
        XCTAssertFalse(patio.selected)
        let tries = try await requests("patio")
        try await Task.sleep(for: .milliseconds(2300))
        let after = try await requests("patio")
        let active = try await requests("yard")
        XCTAssertEqual(tries, after, "Missing audio must not enter a retry loop")
        XCTAssertEqual(active, count, "Viewing or changing a preference must not restart the playing room")
        XCTAssertEqual(yard.state, .playing)
    }

    @MainActor
    func testMasterMuteAndBackgroundShareOneStream() async throws {
        let base = try Access.address("http://127.0.0.1:18971")
        let api = Frigate(base)
        defer { api.close() }
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let cameras = try await api.cameras()
        let home = Home()
        let room = Feed(try XCTUnwrap(cameras.first { $0.id == "nursery" }), client: api, desk: home.desk)
        let other = Feed(try XCTUnwrap(cameras.first { $0.id == "yard" }), client: api, desk: home.desk)
        home.rooms = [room, other]
        defer { room.stop(); other.stop() }
        func requests() async throws -> Int {
            let (data, _) = try await URLSession.shared.data(from: base.appending(path: "fixture"))
            return try JSONDecoder().decode([String:Int].self, from: data)["requests_nursery_audio"] ?? 0
        }
        func waitForSound(_ feed: Feed) async throws {
            for _ in 0..<50 where !feed.state.active { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertEqual(feed.state, .playing)
        }
        let baseline = try await requests()
        XCTAssertFalse(room.selected)
        room.toggle(.background)
        try await waitForSound(room)
        XCTAssertEqual(room.audioMode, .background)
        XCTAssertTrue(room.selected)
        room.toggle(.background)
        XCTAssertEqual(room.audioMode, .foreground)
        XCTAssertEqual(room.state, .playing)
        room.toggle(.background)
        XCTAssertEqual(room.audioMode, .background)
        other.toggle(.foreground)
        try await waitForSound(other)
        home.changePhase(.inactive)
        XCTAssertTrue(other.selected)
        home.changePhase(.background)
        XCTAssertEqual(room.audioMode, .background)
        XCTAssertEqual(room.state, .playing)
        XCTAssertEqual(other.state, .stopped)
        XCTAssertNil(other.audioMode)
        home.changePhase(.active)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(other.state, .stopped)
        let after = try await requests()
        XCTAssertEqual(after - baseline, 1, "Changing modes or phases must not open duplicate streams")
        room.toggle(.foreground)
        XCTAssertNil(room.audioMode, "Mute also clears background listening")
        XCTAssertEqual(room.state, .stopped)
        XCTAssertFalse(home.desk.engine.isRunning)
        room.toggle(.foreground)
        try await waitForSound(room)
        XCTAssertEqual(room.audioMode, .foreground)
        room.toggle(.foreground)
        XCTAssertEqual(room.state, .stopped)
    }

    @MainActor
    func testRepeatedStartupWithAnotherRoomPlaying() async throws {
        let api = Frigate(try Access.address("http://127.0.0.1:18971"))
        defer { api.close() }
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let list = try await api.cameras()
        let desk = SoundDesk()
        let first = Feed(try XCTUnwrap(list.first { $0.id == "nursery" }), client: api, desk: desk)
        let second = Feed(try XCTUnwrap(list.first { $0.id == "yard" }), client: api, desk: desk)
        defer { first.stop(); second.stop() }
        first.toggle(.background)
        for _ in 0..<40 where !first.state.active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(first.state, .playing)
        for index in 0..<10 {
            second.toggle(.background)
            if index.isMultiple(of: 2) {
                // Cancel while connecting or still waiting for the first output cycle.
                try await Task.sleep(for: .milliseconds(65))
            } else {
                for _ in 0..<40 where !second.state.active { try await Task.sleep(for: .milliseconds(100)) }
                XCTAssertEqual(second.state, .playing)
            }
            second.stop()
            XCTAssertEqual(second.state, .stopped)
            XCTAssertTrue(desk.engine.isRunning)
            XCTAssertEqual(first.state, .playing)
        }
        first.stop()
        XCTAssertFalse(desk.engine.isRunning)
    }

    @MainActor
    func testMixedOutputReconnectAndRecordings() async throws {
        let base = try Access.address("http://127.0.0.1:18971")
        let api = Frigate(base)
        defer { api.close() }
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let list = try await api.cameras()
        XCTAssertEqual(list.map(\.id), ["nursery","yard","patio"])
        guard list.count == 3 else { return }
        let desk = SoundDesk()
        let a = Feed(list[0], client: api, desk: desk)
        let b = Feed(list[1], client: api, desk: desk)
        let probe = Probe()
        try await desk.activate()
        desk.mixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { pcm,_ in probe.inspect(pcm) }
        XCTAssertEqual(desk.engine.mainMixerNode.outputVolume, 0)
        defer {
            desk.mixer.removeTap(onBus: 0)
            a.stop()
            b.stop()
        }
        a.toggle(.background)
        b.toggle(.background)
        for _ in 0..<90 where probe.simultaneous < 4 { try await Task.sleep(for:.milliseconds(100)) }
        XCTAssertEqual(a.state, .playing)
        XCTAssertEqual(b.state, .playing)
        XCTAssertEqual(b.source, "yard")
        XCTAssertGreaterThanOrEqual(probe.simultaneous, 4)
        XCTAssertTrue(AVAudioSession.sharedInstance().categoryOptions.contains(.mixWithOthers))
        guard probe.simultaneous > 0 else { return }
        let soloBefore = probe.secondOnly
        _ = try await URLSession.shared.data(from: base.appending(path:"fixture").appending(queryItems:[.init(name:"drop",value:"1")]))
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(a.state.active)
        XCTAssertTrue(a.selected)
        XCTAssertEqual(b.state, .playing)
        XCTAssertNotNil(a.lostSince)
        XCTAssertNil(b.lostSince)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertGreaterThan(probe.secondOnly, soloBefore)
        XCTAssertEqual(desk.cuesScheduled, 1)
        XCTAssertFalse(a.state.active)
        XCTAssertEqual(b.state, .playing)
        let before = probe.simultaneous
        for _ in 0..<140 where probe.simultaneous < before+3 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(a.state, .playing)
        XCTAssertGreaterThan(probe.simultaneous, before)
        XCTAssertNil(a.lostSince)
        XCTAssertEqual(desk.cuesScheduled, 1)
        a.stop()
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(a.state, .stopped)
        XCTAssertEqual(b.state, .playing)
        b.stop()
        let (url,cookie) = try await api.playback(list[0], at: Date.now.addingTimeInterval(-600))
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey:[cookie]])
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.isMuted = true
        defer { player.pause() }
        player.play()
        for _ in 0..<80 where !(player.currentTime().seconds > 0.5) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertGreaterThan(player.currentTime().seconds, 0.5)
        guard player.currentTime().seconds > 0.5 else { return }
        let hasAudio = player.currentItem?.tracks.contains { $0.isEnabled && $0.assetTrack?.mediaType == .audio }
        XCTAssertEqual(hasAudio, true, "Expected audio in the multiplexed HLS recording")
        let position = CMTime(seconds: 7, preferredTimescale: 600)
        player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
        for _ in 0..<25 where player.currentTime().seconds < 6.5 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(player.currentTime().seconds, 6.5)
    }
}
