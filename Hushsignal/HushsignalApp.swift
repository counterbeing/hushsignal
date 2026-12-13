import SwiftUI
import AVKit
import CryptoKit
import Combine
#if DEBUG && targetEnvironment(simulator)
import OSLog
#endif

@main struct HushsignalApp: App {
    @StateObject private var home = Home()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.ink.ignoresSafeArea()
                if home.rooms.isEmpty { SignIn(home: home) }
                else {
                    Dashboard(home: home)
                    if let video = home.video, let sound = home.current, let picture = video.picture {
                        Viewer(home: home, video: video, sound: sound, picture: picture)
                            .zIndex(1)
                    }
                }
                SnapshotFeedback(shutter: home.shutter).zIndex(1.5)
                if phase != .active {
                    Color.ink.ignoresSafeArea().overlay { Image(systemName: "lock.fill").font(.title2).foregroundStyle(Color.mist) }
                        .zIndex(2)
                }
            }
            .preferredColorScheme(.dark)
            .foregroundStyle(Color.oat)
            .tint(.seaGlass)
            .alert("Picture in Picture", isPresented: Binding(get: { home.pipError != nil },
                set: { if !$0 { home.pipError = nil } })) {
                Button("OK") {}
            } message: { Text(home.pipError ?? "") }
            .task {
                home.attachListeningCard()
                await home.restore()
            }
            .onChange(of: phase) { _, value in home.changePhase(value) }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) {
                home.interruption($0)
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) {
                home.routeChanged($0)
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange).receive(on: DispatchQueue.main)) {
                home.engineChanged($0)
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: DispatchQueue.main)) { _ in
                home.rebuild()
            }
        }
    }
}

@MainActor final class Home: ObservableObject {
    @Published var rooms: [Feed] = []
    @Published var video: Feed?
    @Published var busy = false
    @Published var notice: String?
    @Published var fingerprint: String?
    @Published var savedLogin = false
    @Published var host = ""
    @Published var audioPaused = false
    @Published var presentingReplay = false {
        didSet {
            // A live foreground listener opened by the viewer shouldn't
            // compete with its recording. A pinned listener remains explicit.
            if presentingReplay, !oldValue, !preserveGridSound, current?.audioMode == .foreground {
                replayMuted = current
                current?.leaveForeground()
            } else if !presentingReplay, oldValue {
                if let room = replayMuted, current === room, !background, !room.selected,
                   !interrupted, !audioPaused { room.toggle(.foreground) }
                replayMuted = nil
            }
        }
    }
    private weak var replayMuted: Feed?
    private var preserveGridSound = false
    private(set) var client: Frigate?
    let desk = SoundDesk()
    let shutter = Shutter()
    private var background = false
    private var interrupted = false
    private var requiresResume = false
    private var resumeOnReturn: Task<Void,Never>?
    private var demoSchedule: Task<Void,Never>?
    @Published private(set) var demoLossTarget: String?

    private(set) var listening: ListeningSession?

    func attachListeningCard() {
        guard listening == nil else { return }
        #if DEBUG
        let process = ProcessInfo.processInfo
        if process.environment["XCTestConfigurationFilePath"] != nil ||
            (process.arguments.contains("-fixture") && !process.arguments.contains("-testLive")) { return }
        #endif
        let session = ListeningSession(self)
        listening = session
        session.attach()
    }

    func stopAllAudio() {
        cancelDemoLoss()
        replayMuted = nil
        desk.stopCue()
        rooms.forEach { $0.stop() }
        audioPaused = false
        desk.releaseIfIdle()
    }

    private var restored = false
    private var refresh: Task<Void,Never>?
    var current: Feed? { rooms.first { $0.camera.id == video?.camera.id } }

    func restore() async {
        guard !restored else { return }
        #if DEBUG
        // Host-based tests use an isolated API client and never restore an account.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil &&
            !ProcessInfo.processInfo.arguments.contains("-fixture") { return }
        #endif
        restored = true
        #if DEBUG
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-showLogin") { return }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-fixture") {
            try? Vault.clear()
            host = "http://127.0.0.1:18971"
            return
        }
        #endif
        await reconnect()
    }

    func reconnect() async {
        busy = true
        defer { busy = false }
        do {
            guard let access = try Vault.read() else { return }
            host = access.base.absoluteString
            savedLogin = true
            try await connect(Frigate(access.base, pin: access.pin, access: access))
        } catch {
            if case Issue.session = error { savedLogin = false }
            notice = Issue.message(error)
        }
    }

    func signIn(_ user: String, password: String, pin: String? = nil) async -> Bool {
        guard !busy else { return false }
        busy = true
        notice = nil
        fingerprint = nil
        defer { busy = false }
        do {
            let api = Frigate(try Access.address(host), pin: pin)
            do { try await api.login(user.trimmingCharacters(in: .whitespacesAndNewlines), password: password) }
            catch { api.close(); throw error }
            try await connect(api)
            return true
        } catch Issue.certificate(let digest) {
            fingerprint = digest
        } catch { notice = Issue.signInMessage(error) }
        return false
    }

    private func connect(_ api: Frigate) async throws {
        do {
            let cameras = try await api.cameras()
            try api.persist()
            client = api
            refresh = Task { [weak self, weak api] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(300))
                    guard !Task.isCancelled, let self, let api else { return }
                    // Long-lived audio sockets do not receive Frigate's rolling Set-Cookie.
                    if self.rooms.contains(where: { $0.selected }) {
                        try? await api.checkSession()
                        if api.expired { self.expire(); return }
                    }
                }
            }
            configure(cameras, api: api)
            #if DEBUG && targetEnvironment(simulator)
            // Opt-in local smoke check. No camera identifiers, account data or
            // media are logged. The normal two-packet probe has no output node.
            if ProcessInfo.processInfo.arguments.contains("-verifySession") {
                let log = Logger(subsystem: "com.corylogan.hushsignal", category: "Verification")
                log.notice("Connected cameras \(cameras.count, privacy: .public)")
                if ProcessInfo.processInfo.arguments.contains("-verifyAudio"), let room = rooms.first {
                    Task {
                        let result = await room.bestVideoSource()
                        if !room.selected, room.preferred == nil {
                            log.notice("First camera decoded audio \(result != nil, privacy: .public)")
                        }
                    }
                }
            }
            #endif
            notice = nil
        } catch { api.close(); throw error }
    }

    private func expire() {
        signOut()
        notice = "Session expired. Please sign in again."
    }

    var isDemo: Bool { client?.demo != nil }

    func startDemo() {
        guard !busy, !savedLogin, rooms.isEmpty else { return }
        let demo = OfflineDemo()
        let api = Frigate(URL(string: "https://demo.hushsignal.invalid/")!, demo: demo)
        client = api
        notice = nil
        configure(demo.cameras, api: api)
    }

    func signOut() {
        shutter.reset()
        let demo = isDemo
        cancelDemoLoss()
        resumeOnReturn?.cancel()
        resumeOnReturn = nil
        refresh?.cancel()
        refresh = nil
        onGrid.removeAll()
        pipRequest?.cancel()
        pipRequest = nil
        if let pipID { streams[pipID]?.picture?.releasePiP() }
        pipID = nil
        desk.needsPlayback = false
        close()
        streams.removeAll()
        preferences = nil
        hidden = []
        rooms.forEach { $0.stop() }
        rooms = []
        client?.close()
        client = nil
        savedLogin = false
        notice = nil
        audioPaused = false
        interrupted = false
        requiresResume = false
        desk.setInterrupted(false)
        desk.releaseIfIdle()
        if demo { return }
        do { try Vault.clear() } catch { notice = Issue.message(error); savedLogin = true }
    }

    // Keep every discovered camera available in Settings. Persist only digests
    // of the server and excluded ids, so newly discovered cameras default on.
    @Published private(set) var hidden = Set<String>()
    @Published private(set) var pipID: String?
    @Published var pipError: String?
    private var preferences: CameraVisibility?
    private(set) var streams: [String:Feed] = [:]
    private var onGrid = Set<String>()
    var visibleRooms: [Feed] { rooms.filter { !hidden.contains($0.camera.id) } }

    func configure(_ cameras: [Camera], api: Frigate, defaults: UserDefaults = .standard) {
        let visibility = CameraVisibility(api.base, defaults: defaults)
        preferences = isDemo ? nil : visibility
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-fixture"), api.base.host == "127.0.0.1" {
            cameras.forEach { visibility.set($0.id, included: true) }
        }
        #endif
        hidden = isDemo ? [] : visibility.hidden(in: cameras)
        let listeners = cameras.map { Feed($0, client: api, desk: desk) }
        for room in listeners {
            let id = room.camera.id
            let picture = Picture()
            let stream = Feed(room.camera, client: api, desk: desk, picture: picture, listener: room)
            picture.onPause = { [weak stream] paused in
                if paused { stream?.pause() } else { stream?.resume() }
            }
            picture.onDismiss = { [weak self] in self?.endPiP(id) }
            streams[id] = stream
        }
        rooms = listeners
        for room in listeners {
            room.listeningChanged = { [weak self] in self?.listening?.refresh() }
        }
        listening?.refresh()
    }

    func include(_ room: Feed, _ included: Bool) {
        let id = room.camera.id
        preferences?.set(id, included: included)
        if included { hidden.remove(id) }
        else {
            hidden.insert(id)
            onGrid.remove(id)
            room.stop()
            if pipID == id { endPiP(id) }
            if video?.camera.id == id { close() }
            if !rooms.contains(where: { $0.selected }) { audioPaused = false }
        }
        reconcile()
    }

    func grid(_ id: String, visible: Bool) {
        if visible && !hidden.contains(id) { onGrid.insert(id) }
        else { onGrid.remove(id) }
        reconcile()
    }

    func neighbor(_ direction: Int) -> Feed? {
        let list = visibleRooms
        guard let index = list.firstIndex(where: { $0.camera.id == video?.camera.id }), list.count > 1 else { return nil }
        return list[(index + direction + list.count) % list.count]
    }

    // Multiple surfaces may need the same camera. Resolve the union before
    // changing any subscriptions to avoid a stop/start at the handoff.
    func reconcile() {
        var wanted = Set<String>()
        if !background {
            if let video {
                if !presentingReplay {
                    wanted.insert(video.camera.id)
                    for offset in [-1, 1] {
                        if let room = neighbor(offset) { wanted.insert(room.camera.id) }
                    }
                }
            } else { wanted = onGrid }
        }
        if let pipID { wanted.insert(pipID) }
        for (id, stream) in streams {
            stream.picture?.inViewer = video != nil
            let needed = wanted.contains(id) && !hidden.contains(id)
            if needed && !stream.selected { stream.start() }
            else if !needed && stream.selected { stream.stop() }
        }
    }

    func open(_ room: Feed) {
        guard let next = streams[room.camera.id], !hidden.contains(room.camera.id),
              video !== next else { return }
        // Called only for an explicit selection or completed page transition.
        // A foreground-only listener goes with its page. Headphones survive.
        current?.leaveForeground()
        preserveGridSound = room.audioMode == .foreground
        video = next
        if !room.selected, room.state != .noAudio, !background, !interrupted, !audioPaused {
            room.toggle(.foreground)
        }
        reconcile()
    }

    func step(_ direction: Int) {
        if let room = neighbor(direction) { open(room) }
    }

    func close() {
        if !preserveGridSound { current?.leaveForeground() }
        preserveGridSound = false
        replayMuted = nil
        presentingReplay = false
        video = nil
        reconcile()
    }

    private var pipRequest: Task<Void, Never>?

    func togglePiP(_ stream: Feed) {
        guard let picture = stream.picture, picture.supportsPiP else { return }
        let id = stream.camera.id
        if pipID == id {
            picture.pip?.stopPictureInPicture()
            if !picture.floating { endPiP(id) }
            return
        }
        guard !background, pipID == nil, stream.state.active, streams[id] === stream, !hidden.contains(id) else { return }
        pipID = id
        desk.needsPlayback = true
        pipRequest = Task {
            do {
                try await desk.activate()
                guard !Task.isCancelled, pipID == id, streams[id] === stream else {
                    desk.releaseIfIdle()
                    return
                }
                picture.preparePiP()
                // AVKit determines eligibility asynchronously after registration.
                for _ in 0..<30 {
                    if picture.pip?.isPictureInPicturePossible == true { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard !Task.isCancelled, pipID == id, streams[id] === stream else { return }
                pipRequest = nil
                guard !background, stream.state.active else { endPiP(id); return }
                picture.startPiP()
                if picture.problem != nil { endPiP(id) }
            } catch {
                guard !Task.isCancelled, pipID == id else { return }
                pipError = "Check your audio output and try again."
                endPiP(id)
            }
        }
    }

    private func endPiP(_ id: String) {
        guard pipID == id else { return }
        pipRequest?.cancel()
        pipRequest = nil
        streams[id]?.picture?.releasePiP()
        if let picture = streams[id]?.picture, let problem = picture.problem {
            pipError = problem
            picture.problem = nil
        }
        pipID = nil
        desk.needsPlayback = false
        desk.releaseIfIdle()
        reconcile()
    }

    func changePhase(_ phase: ScenePhase) {
        if phase != .active { resumeOnReturn?.cancel(); resumeOnReturn = nil }
        if phase != .active, pipRequest != nil, let pipID { endPiP(pipID) }
        #if DEBUG
        rooms.forEach { $0.inBackground = phase == .background }
        #endif
        if phase == .background {
            background = true
            rooms.forEach { $0.leaveForeground(); $0.setBackground(true) }
            if !rooms.contains(where: { $0.selected }) { audioPaused = false }
            reconcile()
        } else if phase == .active {
            background = false
            listening?.refresh()
            if client?.expired == true { expire(); return }
            reconcile()
            // A suspended app may never get an interruption-ended notification.
            // A foreground return is an opportunity to reacquire the session,
            // except after a route removal or an explicit do-not-resume.
            if interrupted && !requiresResume {
                // Give an in-flight .ended its right of refusal before
                // recovering a genuinely missing end notification.
                resumeOnReturn?.cancel()
                resumeOnReturn = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled, let self, self.interrupted,
                          !self.requiresResume, !self.background else { return }
                    self.resumeAudio()
                }
            }
            rooms.forEach { $0.setBackground(false) }
            if !interrupted && !audioPaused { rooms.forEach { $0.resume() } }
        }
    }

    func interruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        resumeOnReturn?.cancel()
        resumeOnReturn = nil
        if type == .began {
            if !audioPaused { requiresResume = false }
            let reason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            if reason == AVAudioSession.InterruptionReason.routeDisconnected.rawValue {
                requiresResume = true
            }
            interrupted = true
            desk.setInterrupted(true)
            pauseListeners()
        } else {
            guard interrupted else { return }
            interrupted = false
            desk.setInterrupted(false)
            let options = AVAudioSession.InterruptionOptions(rawValue:
                note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if !options.contains(.shouldResume) { requiresResume = true }
            if !requiresResume { resumeAudio() }
            else { pauseListeners() }
            if !rooms.contains(where: { $0.selected }) { desk.releaseIfIdle() }
        }
    }

    private func pauseListeners() {
        desk.stopCue()
        rooms.forEach { $0.pause() }
        audioPaused = rooms.contains { $0.selected }
        if !audioPaused { requiresResume = false }
    }

    func routeChanged(_ note: Notification) {
        guard let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt else { return }
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            requiresResume = true
            pauseListeners()
        } else {
            recoverOutput()
        }
    }

    func engineChanged(_ note: Notification) {
        guard let engine = note.object as? AVAudioEngine, engine === desk.engine else { return }
        recoverOutput()
    }

    private func recoverOutput() {
        guard !interrupted, !audioPaused, !desk.engine.isRunning else { return }
        rooms.forEach { $0.lostOutput() }
        desk.repairOutput()
    }

    func resumeAudio() {
        resumeOnReturn?.cancel()
        resumeOnReturn = nil
        requiresResume = false
        interrupted = false
        desk.setInterrupted(false)
        audioPaused = false
        rooms.forEach { $0.resume() }
    }

    func rebuild() {
        rooms.forEach { $0.pause() }
        desk.reset()
        if !interrupted && !audioPaused { resumeAudio() }
    }

    // A timed interruption lets a reviewer lock the phone first. A real
    // account can never reach this path, even after a scheduled demo exit.
    @discardableResult
    func simulateDemoLoss(after delay: Duration = .zero) -> Bool {
        guard isDemo, let room = rooms.first(where: {
            $0.state.active && (delay == .zero || $0.audioMode == .background)
        }) else { return false }
        cancelDemoLoss()
        if delay == .zero { room.simulateLoss(); return true }
        demoLossTarget = room.camera.name
        demoSchedule = Task { [weak self, weak room] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.isDemo else { return }
            self.demoLossTarget = nil
            self.demoSchedule = nil
            if room?.audioMode == .background { room?.simulateLoss() }
        }
        return true
    }

    func cancelDemoLoss() {
        demoSchedule?.cancel()
        demoSchedule = nil
        demoLossTarget = nil
    }
}

struct CameraVisibility {
    let defaults: UserDefaults
    private let key: String

    init(_ server: URL, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = "hidden-v1." + Self.digest(server.absoluteString)
    }

    private static func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    func hidden(in cameras: [Camera]) -> Set<String> {
        let saved = Set(defaults.stringArray(forKey: key) ?? [])
        return Set(cameras.map(\.id).filter { saved.contains(Self.digest($0)) })
    }

    func set(_ id: String, included: Bool) {
        var saved = Set(defaults.stringArray(forKey: key) ?? [])
        let digest = Self.digest(id)
        if included { saved.remove(digest) } else { saved.insert(digest) }
        defaults.set(Array(saved), forKey: key)
    }
}
