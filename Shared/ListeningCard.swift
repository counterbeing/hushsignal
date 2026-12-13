import ActivityKit
import AppIntents
import Foundation

// This is the complete payload available to the widget. Numbers are local
// display positions. Never pass camera IDs, server details or error text.
struct ListeningCard: ActivityAttributes {
    let session: UUID
    let endsAt: Date

    enum Status: String, Codable, Hashable {
        case listening, quiet, connecting, reconnecting, paused, unavailable
        var heard: Bool { self == .listening || self == .quiet }
        var title: String {
            switch self {
            case .listening: "Listening"
            case .quiet: "Quiet"
            case .connecting: "Connecting"
            case .reconnecting: "Reconnecting"
            case .paused: "Paused"
            case .unavailable: "Unavailable"
            }
        }
    }

    struct Room: Hashable, Codable, Identifiable {
        let id: Int
        let status: Status
    }

    struct ContentState: Codable, Hashable {
        let rooms: [Room]
        let total: Int
        let heard: Int
        let freshUntil: Date
        let confirmation: UUID?
        let ended: Bool

        init(_ pinned: [Room], until: Date, confirmation: UUID? = nil, ended: Bool = false) {
            // Keep the payload small and prioritize rooms needing attention.
            let failed = pinned.filter { !$0.status.heard }
            let good = pinned.filter { $0.status.heard }
            rooms = Array((failed + good).prefix(3)).sorted { $0.id < $1.id }
            total = pinned.count
            heard = good.count
            freshUntil = until
            self.confirmation = confirmation
            self.ended = ended
        }

        func isCurrent(at date: Date, stale: Bool) -> Bool {
            !stale && !ended && date < freshUntil
        }
    }
}

// LiveActivityIntent runs in the host app. The extension links only the
// intent declaration, without shared storage or access to any media.
struct StopListeningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop all live audio"
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Session") var session: String
    @Parameter(title: "Confirmation") var confirmation: String

    init() {}
    init(session: UUID, confirmation: UUID?) {
        self.session = session.uuidString
        self.confirmation = confirmation?.uuidString ?? "request"
    }

    @MainActor func perform() async throws -> some IntentResult {
        #if !LISTENING_WIDGET
        if let id = UUID(uuidString: session) {
            await ListeningSession.owner?.handle(session: id, confirmation: confirmation)
        }
        #endif
        return .result()
    }
}

struct OpenListeningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open Hushsignal"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }
    func perform() async throws -> some IntentResult { .result() }
}
