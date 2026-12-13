import ActivityKit
import AVFoundation
import XCTest
@testable import Hushsignal

final class ListeningTests: XCTestCase {
    let first = ListeningCard.Room(id: 1, status: .listening)
    let second = ListeningCard.Room(id: 2, status: .quiet)

    func testFreshQuietLossAndExpiry() throws {
        var state = ListeningState()
        let now = Date.now
        state.observe([first, second], now: now)
        let session = try XCTUnwrap(state.session)
        let healthy = try XCTUnwrap(state.content(at: now))
        XCTAssertEqual(healthy.heard, 2)
        XCTAssertTrue(healthy.isCurrent(at: now, stale: false))
        XCTAssertFalse(healthy.isCurrent(at: now, stale: true))
        XCTAssertFalse(healthy.isCurrent(at: now.addingTimeInterval(46), stale: false))
        state.observe([.init(id: 1, status: .reconnecting), second], now: now)
        let degraded = try XCTUnwrap(state.content(at: now))
        XCTAssertEqual(degraded.total, 2)
        XCTAssertEqual(degraded.heard, 1)
        XCTAssertEqual(state.session, session)
        state.observe([.init(id: 1, status: .paused), .init(id: 2, status: .unavailable)], now: now)
        XCTAssertEqual(state.content(at: now)?.heard, 0)
        state.observe([first, second], now: state.deadline)
        XCTAssertTrue(state.suppressed)
        XCTAssertNil(state.content(at: state.deadline))
        XCTAssertEqual(state.pins.count, 2)
        let final = ListeningCard.ContentState([], until: now, ended: true)
        XCTAssertFalse(final.isCurrent(at: now, stale: false))
    }

    func testOnlyCurrentConfirmationCanStopSameSession() throws {
        let now = Date.now
        var state = ListeningState()
        state.observe([first], now: now)
        let id = try XCTUnwrap(state.session)
        XCTAssertFalse(state.accept(id, token: "request", now: now))
        let old = try XCTUnwrap(state.confirmation)
        state.observe([first, second], now: now)
        XCTAssertFalse(state.accept(id, token: old.uuidString, now: now))
        XCTAssertFalse(state.accept(id, token: "request", now: now))
        let late = try XCTUnwrap(state.confirmation)
        XCTAssertFalse(state.accept(id, token: late.uuidString, now: now.addingTimeInterval(16)))
        state.observe([], now: now)
        state.observe([first, second], now: now)
        let next = try XCTUnwrap(state.session)
        XCTAssertNotEqual(id, next)
        XCTAssertFalse(state.accept(id, token: late.uuidString, now: now))
        XCTAssertFalse(state.accept(next, token: "request", now: now))
        let confirm = try XCTUnwrap(state.confirmation)
        XCTAssertFalse(state.accept(id, token: confirm.uuidString, now: now))
        XCTAssertTrue(state.accept(next, token: confirm.uuidString, now: now))
        XCTAssertFalse(state.accept(next, token: confirm.uuidString, now: now))
    }

    func testGenericSmallPayloadPrioritizesLosses() throws {
        var rows = (1...100).map { ListeningCard.Room(id: $0, status: .listening) }
        rows.append(.init(id: 101, status: .reconnecting))
        let card = ListeningCard.ContentState(rows, until: .now)
        XCTAssertEqual(card.heard, 100)
        XCTAssertEqual(card.total, 101)
        XCTAssertTrue(card.rooms.contains { $0.id == 101 })
        let json = try JSONEncoder().encode(card)
        XCTAssertLessThan(json.count, 1024)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String:Any])
        XCTAssertEqual(Set(object.keys), ["rooms","total","heard","freshUntil","ended"])
        let rooms = try XCTUnwrap(object["rooms"] as? [[String:Any]])
        for room in rooms { XCTAssertEqual(Set(room.keys), ["id","status"]) }
    }

    @MainActor func testSuppressionNeverControlsPlayback() async throws {
        let home = Home()
        home.startDemo()
        defer { home.signOut() }
        let card = ListeningSession(home, authorized: { false })
        let room = home.rooms[0]
        room.toggle(.foreground)
        card.refresh()
        XCTAssertNil(card.state.session)
        room.toggle(.background)
        card.refresh()
        for _ in 0..<60 where !room.state.active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(card.state.suppressed)
        XCTAssertEqual(room.audioMode, .background)
        XCTAssertTrue(room.listeningStatus(at: .now).heard)
        XCTAssertEqual(room.listeningStatus(at: .now.addingTimeInterval(6)), .unavailable)
        var dismissed = ListeningState()
        dismissed.observe([first], now: .now)
        dismissed.suppress()
        dismissed.observe([first, second], now: .now)
        XCTAssertNil(dismissed.content(at: .now))
        XCTAssertTrue(room.state.active)
        room.toggle(.background)
        card.refresh()
        XCTAssertNil(card.state.session)
        XCTAssertTrue(room.state.active)
        home.stopAllAudio()
        XCTAssertFalse(room.selected)
        XCTAssertFalse(home.desk.engine.isRunning)
    }

    @MainActor func testStopAllIsLocalAndCancelsConfirmationAndRecovery() async throws {
        let home = Home()
        home.startDemo()
        defer { home.signOut() }
        let other = Home()
        other.startDemo()
        defer { other.signOut() }
        other.rooms[0].toggle(.background)
        for room in home.rooms { room.toggle(.background) }
        for _ in 0..<60 where !home.rooms.allSatisfy({ $0.state.active }) || !other.rooms[0].state.active {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(home.rooms.allSatisfy { $0.state.active })
        XCTAssertTrue(home.simulateDemoLoss(after: .seconds(2)))
        home.stopAllAudio()
        XCTAssertFalse(home.desk.engine.isRunning)
        XCTAssertTrue(home.rooms.allSatisfy { !$0.selected && $0.state == .stopped })
        XCTAssertNil(home.demoLossTarget)
        XCTAssertEqual(home.desk.cuesScheduled, 0)
        XCTAssertTrue(other.rooms[0].state.active)
        XCTAssertTrue(other.desk.engine.isRunning)
    }
}
