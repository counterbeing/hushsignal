import AVFoundation
import XCTest
@testable import Hushsignal

@MainActor
final class MonitoringTests: XCTestCase {
    private func wait(_ message: String, seconds: Double = 5, file: StaticString = #filePath,
                      line: UInt = #line, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(seconds)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    private func fixture(_ missing: Bool? = nil) async throws -> [String:Int] {
        var url = URL(string: "http://127.0.0.1:18971/fixture")!
        if let missing { url.append(queryItems: [.init(name: "missing_track", value: missing ? "1" : "0")]) }
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode([String:Int].self, from: data)
    }

    private func rooms() async throws -> (Home, Frigate) {
        let api = Frigate(try Access.address("http://127.0.0.1:18971"))
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        let home = Home()
        home.configure(try await api.cameras(), api: api)
        return (home, api)
    }

    func testLossToneEnvelopeAndBoundedBackoff() throws {
        let buffer = try XCTUnwrap(LossCue.buffer())
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        let count = Int(buffer.frameLength)
        let peak = UnsafeBufferPointer(start: samples, count: count).map(abs).max() ?? 0
        XCTAssertEqual(samples[0], 0)
        XCTAssertEqual(samples[count-1], 0)
        XCTAssertGreaterThan(peak, 0.03)
        XCTAssertLessThan(peak, 0.09)
        XCTAssertEqual(Double(count) / buffer.format.sampleRate, 0.64, accuracy: 0.001)
        for (index, seconds) in [2,4,8,16,30,30].enumerated() {
            XCTAssertEqual(Monitoring.retryDelay(attempt: index+1, conservingPower: false), .seconds(seconds))
        }
        XCTAssertEqual(Monitoring.retryDelay(attempt: 1, conservingPower: true), .seconds(30))
    }

    func testMissingTrackKeepsLastPinnedListenerUntilAudioIsRenderedAgain() async throws {
        let (home, api) = try await rooms()
        let room = home.rooms[0]
        defer { room.stop(); api.close() }
        let baseline = try await fixture(false)
        room.toggle(.background)
        try await wait("Initial playout") { room.state.active }
        home.changePhase(.background)
        XCTAssertEqual(home.desk.engine.mainMixerNode.outputVolume, 0)
        _ = try await fixture(true)
        try await wait("Loss detected") { room.lostSince != nil && !room.state.active }
        let loss = try XCTUnwrap(room.lostSince)
        XCTAssertEqual(room.lossLabel(at: loss.addingTimeInterval(65)), "Not listening · 1m · Reconnecting")
        XCTAssertTrue(room.recovering)
        XCTAssertTrue(home.desk.engine.isRunning)
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        try await wait("Debounced cue traversed muted playout") { home.desk.cueFramesRendered > 0 }
        try await Task.sleep(for: .milliseconds(350))
        let after = try await fixture(false)
        XCTAssertGreaterThan(after["temporary_no_audio",default: 0], baseline["temporary_no_audio",default: 0])
        XCTAssertEqual(room.audioMode, .background)
        XCTAssertFalse(room.state.active)
        XCTAssertNotEqual(room.state, .noAudio)
        XCTAssertEqual(room.lostSince, loss)
        XCTAssertEqual(home.desk.cuesScheduled, 1)
        try await wait("Real playout re-established", seconds: 8) { room.state.active }
        XCTAssertNil(room.lostSince)
        XCTAssertEqual(room.audioMode, .background)
        XCTAssertEqual(home.desk.cuesScheduled, 1)
        XCTAssertTrue(AVAudioSession.sharedInstance().categoryOptions.contains(.mixWithOthers))
        room.stop()
        XCTAssertFalse(home.desk.engine.isRunning)
    }

    func testSimultaneousLossOnePulseAndOnlyThePinnedRoomSurvivesBackground() async throws {
        let home = Home()
        home.startDemo()
        defer { home.signOut() }
        let a = home.rooms[0], b = home.rooms[1]
        a.toggle(.background)
        b.toggle(.background)
        try await wait("Both demo tracks rendering") { a.state.active && b.state.active }
        a.simulateLoss()
        b.simulateLoss()
        try await wait("Both rooms detect loss") { a.lostSince != nil && b.lostSince != nil }
        try await wait("Shared pulse") { home.desk.cueFramesRendered > 0 }
        XCTAssertEqual(home.desk.cuesScheduled, 1)
        XCTAssertEqual(home.desk.engine.mainMixerNode.outputVolume, 0)
        a.toggle(.background)
        XCTAssertEqual(a.audioMode, .foreground)
        home.changePhase(.background)
        XCTAssertEqual(a.state, .stopped)
        XCTAssertNil(a.lostSince)
        XCTAssertEqual(b.audioMode, .background)
        try await wait("Second room reconnects", seconds: 8) { b.state.active }
        XCTAssertEqual(home.desk.cuesScheduled, 1)
        XCTAssertNil(b.lostSince)
        XCTAssertFalse(a.selected)
        XCTAssertNil(home.pipID)
    }

    func testShortGlitchIntentionalStopAndVideoOnlyAreSilent() async throws {
        let (home, api) = try await rooms()
        defer { home.rooms.forEach { $0.stop() }; api.close() }
        let a = home.rooms[0], silent = home.rooms[2]
        silent.toggle(.background)
        try await wait("Video-only is never listed as playing") { silent.state == .noAudio }
        XCTAssertNil(silent.audioMode)
        XCTAssertNil(silent.lostSince)
        a.toggle(.foreground)
        try await wait("Playing") { a.state.active }
        a.lostOutput()
        XCTAssertFalse(a.state.active)
        try await wait("Next real render cleared short glitch") { a.state.active && a.lostSince == nil }
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        a.lostOutput()
        a.toggle(.foreground)
        try await Task.sleep(for: .seconds(1.8))
        XCTAssertEqual(a.state, .stopped)
        XCTAssertNil(a.lostSince)
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        XCTAssertFalse(home.desk.engine.isRunning)
    }

    func testNoCueWithoutOutputOrAfterSuspensionDeadline() async throws {
        let home = Home()
        home.startDemo()
        defer { home.signOut() }
        let id = UUID()
        home.desk.beginRecovery(id)
        defer { home.desk.endRecovery(id) }
        XCTAssertFalse(home.desk.engine.isRunning)
        home.desk.playLossCue(before: .now + .seconds(1))
        XCTAssertFalse(home.desk.engine.isRunning)
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        home.rooms[0].toggle(.background)
        try await wait("Usable output") { home.rooms[0].state.active }
        home.desk.playLossCue(before: .now - .seconds(1))
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        XCTAssertEqual(home.desk.engine.mainMixerNode.outputVolume, 0)
    }

    func testEngineRestartPreservesSocketsAndGraphForTwoRooms() async throws {
        let (home, api) = try await rooms()
        defer { home.rooms.forEach { $0.stop() }; api.close() }
        let a = home.rooms[0], b = home.rooms[1]
        a.toggle(.background)
        b.toggle(.foreground)
        try await wait("Both fixture streams started") { a.state.active && b.state.active }
        let probe = Probe()
        home.desk.mixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { pcm, _ in probe.inspect(pcm) }
        defer { home.desk.mixer.removeTap(onBus: 0) }
        try await wait("Both distinct tones rendered") { probe.simultaneous >= 3 }
        let before = try await fixture()
        let graph = home.desk.engine
        graph.stop()
        let change = Notification(name: .AVAudioEngineConfigurationChange, object: graph)
        home.engineChanged(change)
        home.engineChanged(change)
        XCTAssertFalse(a.state.active || b.state.active)
        home.routeChanged(Notification(name: AVAudioSession.routeChangeNotification,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue]))
        try await wait("Existing graph restarted") { graph.isRunning && a.state.active && b.state.active }
        XCTAssertTrue(home.desk.engine === graph)
        let restarted = probe.simultaneous
        try await wait("Both tones back after restart") { probe.simultaneous >= restarted + 3 }
        let after = try await fixture()
        for key in ["requests_nursery_audio", "requests_yard_audio"] {
            XCTAssertEqual(before[key], after[key], key)
        }
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        XCTAssertEqual(graph.mainMixerNode.outputVolume, 0)
        XCTAssertTrue(AVAudioSession.sharedInstance().categoryOptions.contains(.mixWithOthers))
    }

    func testInterruptionMissingEndResumeAndHeadphonePrivacy() async throws {
        let home = Home()
        home.startDemo()
        defer { home.signOut() }
        let a = home.rooms[0]
        a.toggle(.background)
        try await wait("Playing") { a.state.active }
        let begin = Notification(name: AVAudioSession.interruptionNotification,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        let end = Notification(name: AVAudioSession.interruptionNotification,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                       AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        home.interruption(begin)
        XCTAssertTrue(home.audioPaused)
        XCTAssertEqual(a.state, .interrupted)
        XCTAssertTrue(home.desk.interrupted)
        home.resumeAudio()
        try await wait("Manual resume without end notification") { a.state.active }
        home.changePhase(.background)
        // iOS 16+ no longer supplies the old "was suspended" reason. Deliver
        // an ordinary interruption and deliberately omit the end notification.
        home.interruption(Notification(name: AVAudioSession.interruptionNotification,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
                       AVAudioSessionInterruptionReasonKey: AVAudioSession.InterruptionReason.default.rawValue]))
        XCTAssertTrue(home.audioPaused)
        home.changePhase(.active)
        try await wait("Foreground recovery without end") { a.state.active }
        XCTAssertFalse(home.audioPaused)
        home.interruption(begin)
        home.interruption(end)
        try await wait("Automatic resume when allowed") { a.state.active }
        home.interruption(begin)
        home.interruption(Notification(name: AVAudioSession.interruptionNotification,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue]))
        home.changePhase(.active)
        XCTAssertTrue(home.audioPaused)
        XCTAssertEqual(a.state, .interrupted)
        home.resumeAudio()
        try await wait("User resumed") { a.state.active }
        home.interruption(begin)
        home.routeChanged(Notification(name: AVAudioSession.routeChangeNotification,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]))
        home.interruption(end)
        home.changePhase(.active)
        home.rebuild()
        XCTAssertTrue(home.audioPaused)
        XCTAssertEqual(a.state, .interrupted)
        XCTAssertEqual(a.audioMode, .background)
        XCTAssertFalse(home.desk.engine.isRunning)
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        home.resumeAudio()
        try await wait("Explicit resume after removal") { a.state.active }
        home.interruption(Notification(name: AVAudioSession.interruptionNotification,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
                       AVAudioSessionInterruptionReasonKey: AVAudioSession.InterruptionReason.routeDisconnected.rawValue]))
        home.changePhase(.active)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(a.state, .interrupted)
        XCTAssertTrue(home.audioPaused)
        XCTAssertEqual(a.audioMode, .background)
        XCTAssertFalse(home.desk.engine.isRunning)
        XCTAssertEqual(home.desk.cuesScheduled, 0)
    }

    func testScheduledDemoLossRespectsCancelAndAffectsOnlyOnePinnedRoom() async throws {
        let home = Home()
        home.startDemo()
        defer { home.signOut() }
        let a = home.rooms[0], b = home.rooms[1]
        XCTAssertFalse(home.simulateDemoLoss(after: .milliseconds(200)))
        a.toggle(.background)
        b.toggle(.background)
        try await wait("Both playing") { a.state.active && b.state.active }
        XCTAssertTrue(home.simulateDemoLoss(after: .milliseconds(200)))
        XCTAssertEqual(home.demoLossTarget, "Harbor")
        home.cancelDemoLoss()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNil(home.demoLossTarget)
        XCTAssertTrue(a.state.active && b.state.active)
        XCTAssertTrue(home.simulateDemoLoss(after: .milliseconds(200)))
        home.changePhase(.background)
        try await wait("Only Harbor stopped") { a.lostSince != nil && b.state.active }
        XCTAssertNil(home.demoLossTarget)
        XCTAssertEqual(a.listeningStatus(at: .now), .reconnecting)
        XCTAssertTrue(b.listeningStatus(at: .now).heard)
        try await wait("One pulse for Harbor") { home.desk.cueFramesRendered > 0 }
        XCTAssertEqual(home.desk.cuesScheduled, 1)
        XCTAssertTrue(b.state.active)
        XCTAssertNil(b.lostSince)
        try await wait("Both audible again", seconds: 7) { a.state.active && b.state.active }
        XCTAssertEqual(home.desk.cuesScheduled, 1)
        XCTAssertTrue(a.listeningStatus(at: .now).heard)
        XCTAssertNil(home.pipID)
    }

    func testQuietPacketsRemainHealthyAndNeverPing() async throws {
        let (home, api) = try await rooms()
        let camera = Camera(id: "quiet", name: "Quiet", sources: ["quiet"], order: 0, recorded: true)
        let room = Feed(camera, client: api, desk: home.desk)
        defer { room.stop(); api.close() }
        room.toggle(.background)
        try await wait("Valid silent audio is rendered") { room.state.active }
        let initial = try await fixture()
        for _ in 0..<34 {
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertTrue(room.state.active)
            XCTAssertNil(room.lostSince)
        }
        XCTAssertEqual(room.state, .quiet)
        XCTAssertEqual(room.listeningStatus(at: .now), .quiet)
        XCTAssertEqual(room.audioMode, .background)
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        XCTAssertEqual(home.desk.engine.mainMixerNode.outputVolume, 0)
        let after = try await fixture()
        XCTAssertEqual(initial["requests_quiet_audio"], after["requests_quiet_audio"])
    }

    func testLongLossReleasesIdleEngineAndPreservesSelection() async throws {
        let home = Home()
        home.startDemo()
        let a = home.rooms[0]
        defer { home.signOut() }
        a.toggle(.background)
        try await wait("Playing") { a.state.active }
        home.changePhase(.background)
        a.simulateLoss(duration: .seconds(60))
        try await wait("Grace period") { a.recovering }
        XCTAssertTrue(home.desk.engine.isRunning)
        try await wait("Grace expired", seconds: 23) { !a.recovering && !home.desk.engine.isRunning }
        XCTAssertEqual(home.desk.cuesScheduled, 1)
        XCTAssertNotNil(a.lostSince)
        XCTAssertEqual(a.audioMode, .background)
        XCTAssertFalse(a.state.active)
        a.stop()
        XCTAssertNil(a.lostSince)
    }
}
