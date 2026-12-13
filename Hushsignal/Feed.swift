import AVFoundation

// MSE source negotiation is identical for a silent capability check and playback.
@MainActor final class Subscription {
    nonisolated static let videoOffer = "avc1.640029,hvc1.1.6.L153.B0"
    let socket: URLSessionWebSocketTask
    private var parser: Fragment

    init(_ client: Frigate, source: String, kind: Fragment.Kind) throws {
        socket = try client.socket(source)
        parser = Fragment(kind)
    }

    func send(_ offer: String) async throws {
        socket.resume()
        try await socket.send(.string(#"{"type":"mse","value":"\#(offer)"}"#))
    }

    func next() async throws -> [Fragment.Event] {
        let message = try await socket.receive()
        try Task.checkCancellation()
        switch message {
        case .string(let text):
            struct Reply: Decodable { let type: String; let value: String? }
            let reply = try JSONDecoder().decode(Reply.self, from: Data(text.utf8))
            let value = reply.value?.lowercased() ?? ""
            if reply.type == "error" {
                if parser.kind == .sound && (value.contains("codec") || value.contains("no audio")) {
                    throw StreamError.noTrack
                }
                if value.contains("stream not found") { throw StreamError.missing }
                throw Issue.offline
            }
            if reply.type == "mse" && !value.isEmpty {
                let audio = ["mp4a","flac","opus"].contains(where: value.contains)
                let video = ["avc1","hvc1","hev1"].contains(where: value.contains)
                if parser.kind == .sound && !audio { throw StreamError.noTrack }
                if parser.kind == .picture && !video { throw Issue.media }
            }
            return []
        case .data(let data):
            return try parser.accept(data)
        @unknown default:
            throw Issue.media
        }
    }

    // Require consecutive decoded packets, including legitimate silence. Never send
    // these buffers to the mixer. Cancel the socket on timeout or a camera swipe.
    func probe(_ offer: String) async throws {
        let ws = socket
        let deadline = Task {
            try await Task.sleep(for: .seconds(2))
            ws.cancel(with: .goingAway, reason: nil)
        }
        defer {
            deadline.cancel()
            ws.cancel(with: .goingAway, reason: nil)
        }
        try await withTaskCancellationHandler {
            try await send(offer)
            var decoder: AudioDecoder?
            var packets = 0
            while packets < 2 {
                for event in try await next() {
                    switch event {
                    case .configuration(let format, _): decoder = try AudioDecoder(format)
                    case .sample(let bytes):
                        guard let decoder else { throw Issue.audio }
                        if try decoder.decode(bytes).frameLength > 0 { packets += 1 }
                    }
                }
            }
        } onCancel: { ws.cancel(with: .goingAway, reason: nil) }
    }
}

private enum StreamError: Error { case noTrack, missing }

private struct Candidate: Equatable {
    static let audio = "mp4a.40.2,flac,opus"
    static let video = Subscription.videoOffer
    let id: String
    let offer: String
}

// A codec mismatch is evidence about a source. An unreachable server is not.
private struct Attempts {
    private var skip = Set<String>()
    private var missing = Set<String>()
    private var silent = Set<String>()
    private(set) var transportFailure = false

    func shouldTry(_ choice: Candidate) -> Bool { !skip.contains(choice.id) }

    mutating func record(_ error: Error, for choice: Candidate) {
        switch error {
        case StreamError.noTrack:
            silent.insert(choice.id)
            if choice.offer == Candidate.audio { skip.insert(choice.id) }
        case StreamError.missing:
            missing.insert(choice.id)
            skip.insert(choice.id)
        case Issue.audio, Issue.media, is DecodingError:
            silent.insert(choice.id)
        default:
            transportFailure = true
            skip.insert(choice.id)
        }
    }

    func noAudio(_ sources: [String]) -> Bool {
        !transportFailure && !silent.isEmpty && Set(sources).isSubset(of: silent.union(missing))
    }
}

@MainActor final class Feed: ObservableObject {
    enum State: Equatable {
        case stopped, connecting, retrying, playing, quiet, interrupted, noAudio, offline(String)
        var title: String {
            switch self {
            case .stopped: "Off"
            case .connecting: "Connecting…"
            case .retrying: "Reconnecting…"
            case .playing: "Playing"
            case .quiet: "Playing · quiet"
            case .interrupted: "Paused"
            case .noAudio: "No audio"
            case .offline(let detail): detail
            }
        }
        var active: Bool { self == .playing || self == .quiet }
    }

    let camera: Camera
    let client: Frigate
    private let desk: SoundDesk
    let picture: Picture?
    private weak var listener: Feed?
    var listeningChanged: (() -> Void)?
    @Published private(set) var state: State = .stopped {
        didSet { if oldValue != state && audioMode == .background { listeningChanged?() } }
    }
    enum AudioMode { case foreground, background }
    @Published private(set) var audioMode: AudioMode? {
        didSet { if oldValue == .background || audioMode == .background { listeningChanged?() } }
    }

    func listeningStatus(at now: Date) -> ListeningCard.Status {
        guard picture == nil, audioMode == .background else { return .unavailable }
        if client.expired { return .unavailable }
        if state == .interrupted || desk.interrupted { return .paused }
        if lostSince != nil { return .reconnecting }
        switch state {
        case .playing, .quiet:
            let age = now.timeIntervalSince(lastProgress)
            guard hasRendered, age >= 0, age < 4, desk.engine.isRunning else { return .unavailable }
            return state == .quiet ? .quiet : .listening
        case .connecting: return .connecting
        case .retrying, .offline: return .reconnecting
        default: return .unavailable
        }
    }

    @Published private var viewing = false
    var selected: Bool { viewing || audioMode != nil }
    @Published private(set) var source = ""
    @Published private(set) var codec = ""
    @Published private(set) var preferred: String?
    private var run: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var audio: SoundChannel?
    private var lastProgress = Date.distantPast
    private var playingSince: Date?
    private var healthy: Candidate?
    private var monitor: Task<Void,Never>?
    private var detected: Candidate?
    private var detectionTime = Date.distantPast
    private var videoPriority: String?
    private let listenerID = UUID()
    private var hasRendered = false
    private var recovery: Task<Void, Never>?
    private var cueIssued = false
    private var simulatedLossUntil: ContinuousClock.Instant?
    @Published private(set) var lostSince: Date?
    private(set) var background = false

    var recovering: Bool { lostSince != nil && recovery != nil }

    func setBackground(_ value: Bool) {
        let returning = background && !value
        background = value
        // A suspended task can still look active on wake. Recheck progress
        // before presenting the room or waiting out a long background retry.
        guard returning, audioMode != nil else { return }
        if state.active && Date.now.timeIntervalSince(lastProgress) >= 4 {
            lostOutput()
            start()
        } else if case .offline = state, !client.expired { start() }
    }

    func simulateLoss(duration: Duration = .seconds(4)) {
        guard client.demo != nil, picture == nil, state.active else { return }
        simulatedLossUntil = .now + duration
    }

    private var demoOffline: Bool {
        simulatedLossUntil.map { .now < $0 } ?? false
    }

    // Only a room whose frames actually reached Core Audio can signal a loss.
    // The same task spans every retry and holds the shared graph for at most
    // 20 seconds. Never create a background keep-alive or synthesize a feed.
    private func beginLoss() {
        guard picture == nil, audioMode != nil, hasRendered, lostSince == nil else { return }
        lostSince = .now
        desk.beginRecovery(listenerID)
        let end = ContinuousClock.now + Monitoring.recoveryWindow
        recovery = Task { [weak self] in
            do {
                try await Task.sleep(for: Monitoring.debounce)
                if let room = self, !room.cueIssued, room.lostSince != nil, room.audioMode != nil {
                    room.cueIssued = true
                    room.desk.playLossCue(before: end)
                }
                try await ContinuousClock().sleep(until: end)
                guard let self else { return }
                self.recovery = nil
                self.desk.endRecovery(self.listenerID)
            } catch { return }
        }
    }

    private func finishLoss() {
        recovery?.cancel()
        recovery = nil
        desk.endRecovery(listenerID)
        if lostSince != nil { lostSince = nil }
    }

    func lostOutput() {
        guard picture == nil, state.active else { return }
        beginLoss()
        state = .offline("Audio output unavailable")
    }

    func lossLabel(at now: Date) -> String {
        guard let lostSince else { return state.title }
        let elapsed = max(0, Int(now.timeIntervalSince(lostSince)))
        let age = elapsed < 60 ? "\(elapsed)s" : elapsed < 3600 ? "\(elapsed / 60)m" : "\(elapsed / 3600)h"
        let reason: String
        if case .offline(let detail) = state, detail.contains("output") {
            reason = "Output unavailable"
        } else if client.expired {
            reason = "Sign in again"
        } else {
            reason = "Reconnecting"
        }
        return "Not listening · \(age) · \(reason)"
    }

    init(_ camera: Camera, client: Frigate, desk: SoundDesk, picture: Picture? = nil, listener: Feed? = nil) {
        self.camera = camera
        self.client = client
        self.desk = desk
        self.picture = picture
        self.listener = listener
    }

    // The speaker is the master mute. Headphones extend the same subscription
    // into the background and demote it to foreground playback when turned off.
    func toggle(_ control: AudioMode) {
        guard picture == nil else { return }
        switch (audioMode, control) {
        case (nil, _):
            audioMode = control
            start()
        case (_, .foreground):
            stop()
        case (.foreground, .background):
            audioMode = .background
        case (.background, .background):
            audioMode = .foreground
        }
    }

    func leaveForeground() {
        if audioMode == .foreground { stop() }
    }

    func start() {
        if picture != nil { viewing = true }
        guard selected else { return }
        if picture == nil, desk.interrupted { pause(); return }
        cancel()
        state = .connecting
        run = Task { [weak self] in await self?.loop() }
    }
    func stop() {
        viewing = false
        audioMode = nil
        finishLoss()
        simulatedLossUntil = nil
        hasRendered = false
        cueIssued = false
        cancel()
        state = .stopped
    }
    func pause() {
        guard selected else { return }
        finishLoss()
        cancel()
        state = .interrupted
    }
    func resume() {
        if selected && state == .interrupted { start() }
    }
    func choose(_ value: String?) {
        guard value != preferred else { return }
        preferred = value
        // Video switches immediately. Retain any playing audio mix.
        if !selected { healthy = nil }
    }

    func preferenceChanged() {
        guard let listener, selected, state != .interrupted else { return }
        if let choice = listener.preferred, source == choice { return }
        healthy = nil
        start()
    }

    // If a listener finishes connecting after the viewer, align Auto video to it.
    func followAudio() {
        guard let listener, listener.preferred == nil, listener.state.active,
              selected, state != .interrupted, source != listener.source, videoPriority != listener.source else { return }
        start()
    }

    private func cancel() {
        run?.cancel()
        run = nil
        cleanup()
    }
    private func cleanup() {
        monitor?.cancel()
        monitor = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        audio?.stop()
        audio = nil
        picture?.flush()
    }

    private var candidates: [Candidate] {
        var sources = camera.sources
        if let first = preferred ?? videoPriority {
            sources = [first] + sources.filter { $0 != first }
        }
        let offers = picture == nil ? [Candidate.audio,"mp4a.40.2","flac","opus"] : [Candidate.video]
        var list = offers.flatMap { offer in sources.map { Candidate(id: $0, offer: offer) } }
        if let first = healthy ?? detected, preferred == nil || preferred == first.id {
            list = [first] + list.filter { $0 != first }
        }
        return list
    }

    // Resolve on the room, not globally. A playing listener already proves its
    // audio source. Otherwise use a short-lived result or a silent decoder probe.
    func bestVideoSource() async -> String? {
        if client.demo != nil { return camera.id }
        if selected { return preferred ?? (state.active ? source : healthy?.id) }
        if Date.now.timeIntervalSince(detectionTime) < 60, detected != nil || state == .noAudio {
            return preferred ?? detected?.id
        }
        var attempts = Attempts()
        for choice in candidates where attempts.shouldTry(choice) {
            guard !Task.isCancelled, !selected else { break }
            do {
                let check = try Subscription(client, source: choice.id, kind: .sound)
                try await check.probe(choice.offer)
                guard !Task.isCancelled, !selected else { break }
                detected = choice
                detectionTime = .now
                if state == .noAudio { state = .stopped }
                return preferred ?? choice.id
            } catch {
                attempts.record(error, for: choice)
            }
        }
        if !Task.isCancelled && !selected && attempts.noAudio(camera.sources) { noAudio() }
        return preferred ?? (state.active ? source : nil)
    }

    private func noAudio() {
        audioMode = nil
        source = ""
        codec = ""
        detected = nil
        healthy = nil
        detectionTime = .now
        state = .noAudio
    }

    private func loop() async {
        if let listener {
            let priority: String?
            if let preferred = listener.preferred { priority = preferred }
            else if camera.sources.count == 1 { priority = camera.sources.first }
            else { priority = await listener.bestVideoSource() }
            guard !Task.isCancelled else { return }
            if videoPriority != priority { healthy = nil }
            videoPriority = priority
        }
        var attempt = 0
        while !Task.isCancelled {
            var attempts = Attempts()
            var lost = false
            var outputFailed = false
            for choice in candidates where attempts.shouldTry(choice) {
                guard !Task.isCancelled else { return }
                do {
                    try await connect(choice)
                } catch {
                    guard !Task.isCancelled else { return }
                    lost = state.active
                    outputFailed = error is OutputFailure
                    if picture == nil {
                        beginLoss()
                        if lost { state = .retrying }
                    }
                    let denied = (socket?.response as? HTTPURLResponse)?.statusCode == 401
                    cleanup()
                    if denied || (error as? URLError)?.code == .badServerResponse {
                        try? await client.checkSession()
                    }
                    guard !Task.isCancelled else { return }
                    if client.expired {
                        state = .offline(Issue.session.localizedDescription)
                        return
                    }
                    if outputFailed { break }
                    if lost {
                        state = .retrying
                        if let since = playingSince, Date.now.timeIntervalSince(since) > 5 { attempt = 0 }
                        break
                    }
                    attempts.record(error, for: choice)
                    if denied { break }
                }
            }
            if picture == nil && !hasRendered && !lost && attempts.noAudio(camera.sources) {
                noAudio()
                return
            }
            attempt += 1
            let issue: Issue = picture == nil ? .audio : .media
            if outputFailed { state = .offline("Audio output unavailable · retrying") }
            else if lost || attempts.transportFailure || hasRendered { state = .offline("Disconnected · retrying") }
            else { state = .offline(issue.localizedDescription) }
            let conserve = background && picture == nil && !recovering && !desk.engine.isRunning
            try? await Task.sleep(for: Monitoring.retryDelay(attempt: attempt, conservingPower: conserve))
            guard !Task.isCancelled else { return }
            state = .retrying
        }
    }

    #if DEBUG
    var inBackground = false
    private var backgroundCallbacks = 0
    @Published var backgroundVerified = false
    #endif

    private func progress(_ choice: Candidate) {
        #if DEBUG
        if inBackground && !backgroundVerified {
            backgroundCallbacks += 1
            if backgroundCallbacks >= 100 { backgroundVerified = true }
        }
        #endif
        lastProgress = .now
        if picture == nil {
            hasRendered = true
            if lostSince != nil { finishLoss() }
            // Do not ping repeatedly for a feed that alternates between a few
            // valid frames and another drop. Rearm only after stable playout.
            if cueIssued, state.active, let playingSince, Date.now.timeIntervalSince(playingSince) >= 5 {
                cueIssued = false
            }
        }
        if !state.active {
            playingSince = .now
            healthy = choice
            if picture == nil { detected = choice; detectionTime = .now }
        }
        let quiet = audio.map { Date.now.timeIntervalSince($0.lastSignal) > 15 } ?? false
        let next: State = quiet ? .quiet : .playing
        if state != next { state = next }
    }

    private func playDemo(_ choice: Candidate) async throws {
        if demoOffline { throw Issue.offline }
        let kind: Fragment.Kind = picture == nil ? .sound : .picture
        let events = try await Task.detached(priority: .userInitiated) {
            try OfflineDemo.events(choice.id, kind: kind)
        }.value
        try Task.checkCancellation()
        guard case .configuration(let format, let name) = events.first else { throw Issue.media }
        codec = name
        if let picture {
            try picture.configure(format)
        } else {
            try await activateOutput()
            if Task.isCancelled { desk.releaseIfIdle(); throw CancellationError() }
            let channel = SoundChannel(desk)
            channel.onPlayed = { [weak self] in self?.progress(choice) }
            channel.onStall = { [weak self] in self?.lostOutput() }
            audio = channel
            try channel.configure(format)
        }
        let clock = ContinuousClock()
        var deadline = clock.now
        let period = Duration.seconds(kind == .sound ? 1024.0 / 48000.0 : 1.0 / 15.0)
        while !Task.isCancelled {
            for event in events.dropFirst() {
                try Task.checkCancellation()
                if demoOffline { throw Issue.offline }
                guard case .sample(let bytes) = event else { throw Issue.media }
                try audio?.receive(bytes)
                try picture?.receive(bytes)
                if picture?.ready == true { progress(choice) }
                deadline += period
                if deadline < clock.now - .milliseconds(180) { deadline = clock.now }
                try await clock.sleep(until: deadline)
            }
        }
    }

    private func activateOutput() async throws {
        do { try await desk.activate() }
        catch { throw OutputFailure.unavailable }
    }

    private func connect(_ choice: Candidate) async throws {
        source = choice.id
        if client.demo != nil { return try await playDemo(choice) }
        codec = ""
        let subscription = try Subscription(client, source: source, kind: picture == nil ? .sound : .picture)
        let ws = subscription.socket
        socket = ws
        if picture == nil {
            let channel = SoundChannel(desk)
            channel.onPlayed = { [weak self] in self?.progress(choice) }
            channel.onStall = { [weak self] in self?.lostOutput() }
            audio = channel
        }
        lastProgress = .now
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.socket === ws else { return }
                if Date.now.timeIntervalSince(self.lastProgress) > (self.state.active ? 4 : 9) {
                    ws.cancel(with: .goingAway, reason: nil)
                    return
                }
            }
        }
        try await subscription.send(choice.offer)
        while !Task.isCancelled {
            for event in try await subscription.next() {
                switch event {
                case .configuration(let format, let name):
                    codec = name
                    if let audio {
                        try await activateOutput()
                        if Task.isCancelled {
                            desk.releaseIfIdle()
                            throw CancellationError()
                        }
                        try audio.configure(format)
                    }
                    try picture?.configure(format)
                case .sample(let bytes):
                    try audio?.receive(bytes)
                    try picture?.receive(bytes)
                    if picture?.ready == true { progress(choice) }
                }
            }
        }
    }
}
