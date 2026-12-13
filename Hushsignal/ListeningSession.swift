import ActivityKit
import Foundation
import UIKit

/// A session lasts from the first pin to the last unpin. Dismissing the
/// system presentation consumes its one opportunity to appear, never a pin.
struct ListeningState {
    private(set) var session: UUID?
    private(set) var deadline = Date.distantPast
    private(set) var suppressed = false
    private(set) var pins: [ListeningCard.Room] = []
    private(set) var confirmation: UUID?
    private(set) var confirmUntil = Date.distantPast

    mutating func observe(_ rooms: [ListeningCard.Room], now: Date) {
        guard !rooms.isEmpty else { self = Self(); return }
        if session == nil {
            session = UUID()
            // End a little before the system's eight-hour lifetime.
            deadline = now.addingTimeInterval(8 * 3600 - 30)
        }
        if now >= deadline { suppress() }
        if now >= confirmUntil || pins.map(\.id) != rooms.map(\.id) { confirmation = nil }
        pins = rooms
    }

    mutating func suppress() {
        suppressed = true
        confirmation = nil
    }

    mutating func accept(_ id: UUID, token: String, now: Date) -> Bool {
        guard !suppressed, session == id, now < deadline else { return false }
        if token == "request" {
            if confirmation == nil || now >= confirmUntil {
                confirmation = UUID()
                confirmUntil = now.addingTimeInterval(15)
            }
            return false
        }
        guard now < confirmUntil, token == confirmation?.uuidString else { return false }
        confirmation = nil
        return true
    }

    func content(at now: Date) -> ListeningCard.ContentState? {
        guard session != nil, !suppressed, now < deadline else { return nil }
        let until = min(deadline, now.addingTimeInterval(45))
        let confirming = now < confirmUntil ? confirmation : nil
        return ListeningCard.ContentState(pins, until: confirming == nil ? until : min(until, confirmUntil),
                                          confirmation: confirming)
    }
}

@MainActor final class ListeningSession {
    typealias Card = Activity<ListeningCard>
    static weak var owner: ListeningSession?
    private weak var home: Home?
    private(set) var state = ListeningState()
    private var card: Card?
    private var updates: Task<Void,Never>?
    private var lifecycle: Task<Void,Never>?
    private var timer: Task<Void,Never>?
    private var pending = false
    private let authorized: () -> Bool

    init(_ home: Home, authorized: @escaping () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled }) {
        self.home = home
        self.authorized = authorized
    }

    // The app never restores listening on launch. Retire orphaned cards
    // from a previous process before accepting any new session.
    func attach() {
        Self.owner = self
        let orphans = Card.activities
        if !orphans.isEmpty {
            updates = Task { [weak self] in
                for orphan in orphans { await Self.finish(orphan) }
                self?.updates = nil
                self?.refresh()
            }
        }
        refresh()
    }

    func refresh() {
        guard let home else { return }
        let now = Date.now
        let pins = home.rooms.enumerated().compactMap { i, feed -> ListeningCard.Room? in
            guard feed.audioMode == .background else { return nil }
            return .init(id: i + 1, status: feed.listeningStatus(at: now))
        }
        guard !pins.isEmpty || state.session != nil else { return }
        state.observe(pins, now: now)
        // Coalesce synchronous changes (for example Stop All), and serialize
        // ActivityKit writes so a late update can never follow an end.
        pending = true
        guard updates == nil else { return }
        updates = Task { [weak self] in
            guard let self else { return }
            while self.pending {
                self.pending = false
                await self.publish()
            }
            self.updates = nil
        }
    }

    private func publish() async {
        timer?.cancel()
        timer = nil
        let now = Date.now
        if let card, card.attributes.session != state.session || state.suppressed ||
            !authorized() || now >= state.deadline {
            lifecycle?.cancel()
            self.card = nil
            await Self.finish(card)
        }
        guard let id = state.session, let content = state.content(at: .now) else { return }
        guard authorized() else { state.suppress(); return }
        let update = ActivityContent(state: content, staleDate: content.freshUntil)
        if let card {
            guard Self.live(card) else { dismiss(card); return }
            await card.update(update)
        } else {
            // Pinning is a foreground user action. Never wake the app or
            // start another activity to extend a dismissed/expired card.
            guard UIApplication.shared.applicationState == .active else { return }
            do {
                let attributes = ListeningCard(session: id, endsAt: state.deadline)
                let started = try Card.request(attributes: attributes, content: update, pushType: nil)
                card = started
                lifecycle = Task { [weak self] in
                    for await value in started.activityStateUpdates {
                        if Task.isCancelled { return }
                        if value == .dismissed || value == .ended {
                            self?.dismiss(started)
                            return
                        }
                    }
                }
            } catch {
                // Activity authorization or system capacity never gates audio.
                state.suppress()
                return
            }
        }
        guard card?.attributes.session == id, state.session == id else { return }
        // Refresh only while the local activity exists. If iOS suspends us,
        // the stale date lets the system replace the listening count.
        let next = min(state.deadline, state.confirmation == nil ? now.addingTimeInterval(25) : state.confirmUntil)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
            catch { return }
            self?.refresh()
        }
    }

    private static func live(_ card: Card) -> Bool {
        card.activityState == .active || card.activityState == .stale
    }

    private func dismiss(_ old: Card) {
        guard old.id == card?.id else { return }
        if state.session == old.attributes.session { state.suppress() }
        card = nil
        timer?.cancel()
    }

    private static func finish(_ old: Card) async {
        let final = ListeningCard.ContentState([], until: .now, ended: true)
        await old.end(ActivityContent(state: final, staleDate: .now), dismissalPolicy: .immediate)
    }

    func handle(session: UUID, confirmation: String) async {
        guard let card, Self.live(card), card.attributes.session == session, authorized(),
              card.content.state.isCurrent(at: .now, stale: card.activityState == .stale) else {
            // An action from an outdated system view must never stop a new session.
            refresh()
            return
        }
        if state.accept(session, token: confirmation, now: .now) {
            home?.stopAllAudio()
        }
        refresh()
        await updates?.value
    }
}
