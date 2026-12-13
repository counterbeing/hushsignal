import SwiftUI
import AVKit

extension Color {
    // Fixed sRGB values keep chrome consistent without tinting camera content.
    static let ink = Color(.sRGB, red: 16/255, green: 23/255, blue: 20/255)
    static let graphite = Color(.sRGB, red: 24/255, green: 34/255, blue: 30/255)
    static let seaGlass = Color(.sRGB, red: 175/255, green: 207/255, blue: 181/255)
    static let oat = Color(.sRGB, red: 243/255, green: 240/255, blue: 232/255)
    static let ivory = Color(.sRGB, red: 246/255, green: 245/255, blue: 235/255)
    static let mist = Color(.sRGB, red: 179/255, green: 191/255, blue: 182/255)
}

private let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Hushsignal"

private struct AppNameHeader: View {
    var compact = false

    var body: some View {
        Text(displayName)
            .font(.system(compact ? .title2 : .largeTitle, design: .serif, weight: .semibold))
            .tracking(compact ? -0.4 : -0.8)
            .foregroundStyle(Color.ivory)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(compact ? "monitorName" : "signInName")
    }
}

struct SignIn: View {
    @ObservedObject var home: Home
    @State private var user = ""
    @State private var password = ""
    private enum Field { case server, username, password }
    @FocusState private var focus: Field?
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 10) {
                        AppNameHeader()
                        Text(home.savedLogin ? "Reconnect to Frigate" : "Sign in to your Frigate server")
                            .font(.body).foregroundStyle(Color.mist)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        field("network") {
                            TextField("Frigate server", text: $home.host, prompt: Text("https://frigate.example:8971").foregroundColor(.mist))
                                .textContentType(.URL).keyboardType(.URL)
                                .focused($focus, equals: .server)
                                .accessibilityLabel("Frigate server").accessibilityIdentifier("server")
                                .submitLabel(.next)
                                .onSubmit { focus = .username }
                                .privacySensitive()
                            if !home.savedLogin {
                                if !home.host.isEmpty && focus == .server {
                                    Button {
                                        home.host = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .frame(width: 44, height: 44)
                                    }
                                    .accessibilityLabel("Clear server address").accessibilityIdentifier("clearServer")
                                } else {
                                    PasteButton(payloadType: String.self) { values in
                                        guard !home.busy, !home.savedLogin, let text = values.first else { return }
                                        home.host = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                        focus = .server
                                    }
                                    .labelStyle(.iconOnly).tint(.seaGlass)
                                    .accessibilityLabel("Paste server address").accessibilityIdentifier("pasteServer")
                                }
                            }
                        }
                        .onChange(of: home.host) { _, _ in
                            guard !home.busy else { return }
                            home.notice = nil
                            home.fingerprint = nil
                        }
                        .padding(.horizontal, 18).background(Color.graphite, in: RoundedRectangle(cornerRadius: 16))
                        .disabled(home.busy || home.savedLogin)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        if !home.savedLogin {
                            // Keep the native credential pair together. AutoFill can set
                            // both values in one interaction without requiring Return.
                            VStack(spacing: 0) {
                                field("person") {
                                    TextField("Username", text: $user, prompt: Text("Username").foregroundColor(.mist))
                                        .textContentType(.username)
                                        .focused($focus, equals: .username)
                                        .accessibilityLabel("Username").accessibilityIdentifier("username")
                                        .submitLabel(.next)
                                        .onSubmit { focus = .password }
                                }
                                Divider()
                                field("lock") {
                                    SecureField("Password", text: $password, prompt: Text("Password").foregroundColor(.mist))
                                        .textContentType(.password)
                                        .focused($focus, equals: .password)
                                        .accessibilityLabel("Password").accessibilityIdentifier("password")
                                        .submitLabel(.go)
                                        .onSubmit {
                                            if home.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { focus = .server }
                                            else if user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { focus = .username }
                                            else if valid { submit() }
                                        }
                                }
                            }
                            .padding(.horizontal, 18).background(Color.graphite, in: RoundedRectangle(cornerRadius: 16))
                            .disabled(home.busy)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .privacySensitive()
                            Label("Paste the server address above. Use AutoFill → Passwords for the username and password.",
                                  systemImage: "key")
                                .font(.footnote).foregroundStyle(Color.mist).fixedSize(horizontal: false, vertical: true)
                        }
                        if let notice = home.notice {
                            Text(notice).font(.callout).foregroundStyle(.orange)
                                .accessibilityIdentifier("loginNotice")
                        }
                        Button { submit() } label: {
                            Group {
                                if home.busy { ProgressView().tint(Color.ink) }
                                else { Text(home.savedLogin ? "Reconnect" : "Sign in").font(.headline) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Color.seaGlass, in: Capsule()).foregroundStyle(Color.ink)
                        }
                        .accessibilityIdentifier("connect")
                        .disabled(!valid).opacity(valid || home.busy ? 1 : 0.68)
                        if home.savedLogin { Button("Forget this server") { home.signOut() }.disabled(home.busy) }
                        else {
                            Button {
                                focus = nil
                                home.startDemo()
                            } label: {
                                Label("Try offline demo", systemImage: "play.circle")
                                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .accessibilityIdentifier("tryDemo")
                            .disabled(home.busy)
                        }
                    }
                    Label("Your session stays in Keychain. Camera streams go directly from your server to this device.",
                          systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(Color.mist).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 455, minHeight: max(0, proxy.size.height - 64), alignment: .center)
                .padding(.horizontal, 26).padding(.vertical, 32).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .alert("Verify server identity", isPresented: Binding(get: { home.fingerprint != nil },
            set: { if !$0 { Task { @MainActor in home.fingerprint = nil } } })) {
                Button("Cancel", role: .cancel) {}
                if let digest = home.fingerprint {
                    Button("Trust matching certificate") { submit(pin: digest) }
                }
            } message: {
                Text("iOS couldn’t verify \(home.host). Compare this SHA-256 fingerprint with your server through a trusted channel before signing in.\n\n\(home.fingerprint ?? "")")
            }
    }

    private var valid: Bool {
        !home.busy && (home.savedLogin || (
            !home.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
        ))
    }

    private func submit(pin: String? = nil) {
        guard valid else { return }
        focus = nil
        let destination = home.host
        Task {
            guard destination == home.host else { return }
            if home.savedLogin { await home.reconnect() }
            else if await home.signIn(user, password: password, pin: pin) {
                // Failed attempts stay in this form only. No automatic retry on edits.
                password = ""
                user = ""
            }
        }
    }

    private func field<Content: View>(_ symbol: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 13) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(Color.seaGlass)
            content()
        }.frame(minHeight: 56)
    }
}

// Size the grid to the current app window, including split windows.
// Two tall, stacked previews fit a portrait iPad. In landscape they sit side by side.
struct MonitorLayout {
    let columns: Int
    let inset: CGFloat
    let spacing: CGFloat

    init(size: CGSize, count: Int, tablet: Bool) {
        let wide = tablet && size.width >= 680
        inset = wide ? 20 : 8
        spacing = wide ? 14 : 8
        if tablet {
            if !wide || count < 2 || (count == 2 && size.height > size.width * 1.15) {
                columns = 1
            } else {
                columns = count > 4 && size.width >= 1080 ? 3 : 2
            }
        } else {
            columns = max(1, Int((size.width - 8) / 308))
        }
    }
}

struct Dashboard: View {
    @ObservedObject var home: Home
    @State private var showingSettings = false
    @State private var showDemoHelp = false
    private var tablet: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                AppNameHeader(compact: true)
                Spacer()
                if home.isDemo {
                    Button("Exit demo") { home.signOut() }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        .accessibilityIdentifier("exitDemo")
                }
                Button { showingSettings = true } label: {
                    Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44)
                }.accessibilityLabel("Server settings")
            }
            .padding(.leading, tablet ? 20 : 16).padding(.trailing, tablet ? 12 : 6)
            .padding(.vertical, tablet ? 8 : 0).padding(.bottom, 4)
            GeometryReader { space in
                monitor(size: space.size)
            }
        }
        .accessibilityHidden(home.video != nil)
        .task {
            while !Task.isCancelled {
                if home.client?.expired == true {
                    home.signOut()
                    home.notice = "Session expired. Please sign in again."
                    return
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                List {
                    Section(home.isDemo ? "Offline demo" : "Frigate server") {
                        Text(home.isDemo ? "Bundled sample scenes" : home.client?.base.host ?? "").font(.headline)
                        Label("\(home.rooms.count) cameras", systemImage: "video")
                    }.listRowBackground(Color.graphite)
                    Section("Show on monitor") {
                        ForEach(home.rooms, id: \.camera.id) { room in
                            Toggle(room.camera.name, isOn: Binding(
                                get: { !home.hidden.contains(room.camera.id) },
                                set: { home.include(room, $0) }))
                                .accessibilityIdentifier("include-\(room.camera.id)")
                        }
                    }.tint(.seaGlass).listRowBackground(Color.graphite)
                    Section("Listening") {
                        Label("Speaker starts sound or mutes this camera everywhere.", systemImage: "speaker.wave.2.fill")
                        Label("Headphones keep sound on outside the app. Turn them off to keep listening only in the app.", systemImage: "headphones")
                        Text("Both controls share one stream per camera. Listen to multiple cameras alongside other apps.")
                        Text("The Lock Screen can show room numbers and playback status. Dismissing the Live Activity keeps sound on.")
                        Text("Network loss and interruptions can stop sound. Disconnecting headphones pauses it.")
                        Button("Stop all audio") { home.stopAllAudio() }
                    }.listRowBackground(Color.graphite)
                    Section {
                        if home.isDemo {
                            Text("No server or account is used in the demo.")
                            Button("Exit demo") { showingSettings = false; home.signOut() }
                        } else {
                            Text("Signing out removes your saved session from this device and closes all streams.")
                            Button("Sign out", role: .destructive) { showingSettings = false; home.signOut() }
                        }
                    } header: {
                        Text("Privacy")
                    } footer: {
                        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
                        Text("\(displayName) \(version)  ·  Build \(build)").foregroundStyle(Color.mist)
                            .accessibilityIdentifier("settingsVersion")
                    }
                    .listRowBackground(Color.graphite)
                }
                .scrollContentBackground(.hidden).background(Color.ink)
                .foregroundStyle(Color.oat)
                .navigationTitle("\(displayName) Settings").navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Color.ink, for: .navigationBar)
                .toolbar { Button("Done") { showingSettings = false } }
            }
        }
    }

    private func monitor(size: CGSize) -> some View {
        let rooms = home.visibleRooms
        let layout = MonitorLayout(size: size, count: rooms.count, tablet: tablet)
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: layout.spacing), count: layout.columns)
        return ScrollView {
            VStack(spacing: 8) {
                if home.isDemo {
                    VStack(spacing: 0) {
                        Text("Offline demo · Synthetic scenes and chimes")
                            .font(.footnote).foregroundStyle(Color.mist)
                        HStack(spacing: 18) {
                            if let name = home.demoLossTarget {
                                Button("Cancel \(name) loss test") { home.cancelDemoLoss() }
                                    .accessibilityIdentifier("cancelDemoLoss")
                            } else {
                                Button("Simulate audio loss") {
                                    showDemoHelp = !home.simulateDemoLoss()
                                }
                                .accessibilityHint("Briefly disconnects the first playing scene.")
                                .accessibilityIdentifier("demoLoss")
                                Button {
                                    showDemoHelp = !home.simulateDemoLoss(after: .seconds(20))
                                } label: { Label("In 20s", systemImage: "timer") }
                                .accessibilityLabel("Simulate loss in 20 seconds")
                                .accessibilityHint("Lock your device to test the first pinned scene.")
                                .accessibilityIdentifier("timedDemoLoss")
                            }
                        }
                        .font(.footnote.weight(.medium)).frame(minHeight: 44)
                        .alert("Start listening first", isPresented: $showDemoHelp) {
                            Button("OK") {}
                        } message: { Text("Tap headphones on a scene and wait for Playing. The timer needs background listening.") }
                    }
                }
                if home.audioPaused && home.rooms.contains(where: { $0.selected }) {
                    Button("Audio paused  ·  Resume listening") { home.resumeAudio() }
                        .frame(minHeight: 44).foregroundStyle(.orange)
                }
                if home.visibleRooms.isEmpty {
                    ContentUnavailableView {
                        Label("No cameras selected", systemImage: "video.slash")
                    } actions: {
                        Button("Choose cameras") { showingSettings = true }
                            .accessibilityIdentifier("chooseCameras")
                    }.padding(.top, 60)
                }
                LazyVGrid(columns: columns, spacing: layout.spacing) {
                    ForEach(rooms, id: \.camera.id) { room in
                        if let stream = home.streams[room.camera.id] {
                            RoomTile(home: home, room: room, stream: stream)
                        }
                    }
                }
                .padding(.horizontal, layout.inset).padding(.bottom, layout.inset)
            }
            .frame(minHeight: tablet && !rooms.isEmpty ? size.height : 0,
                   alignment: tablet ? .center : .top)
        }
    }
}

private struct LiveSurface: View {
    @ObservedObject var stream: Feed
    var viewer = true
    var zoom = LiveZoom()
    var body: some View {
        ZStack {
            if viewer { Color.ink } else { Color.graphite }
            if let picture = stream.picture {
                GeometryReader { proxy in
                    VideoSurface(picture: picture, viewer: viewer)
                        .scaleEffect(zoom.scale)
                        .offset(zoom.offset(in: proxy.size, image: picture.presentationSize))
                }
            }
            if !stream.state.active {
                VStack(spacing: 6) {
                    if stream.state == .connecting || stream.state == .retrying { ProgressView() }
                    Text(stream.state.title).font(.caption).multilineTextAlignment(.center)
                }.padding(.horizontal, 12)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

private struct PiPButton: View {
    @ObservedObject var home: Home
    @ObservedObject var stream: Feed
    var grid = false

    var body: some View {
        let active = home.pipID == stream.camera.id
        let supported = stream.picture?.supportsPiP == true
        let ready = supported && (active || (stream.state.active && home.pipID == nil))
        Button { home.togglePiP(stream) } label: {
            GlassIcon(symbol: active ? "pip.exit" : "pip.enter", selected: active)
        }
        .buttonStyle(.plain)
        .disabled(!ready).opacity(ready ? 1 : 0.48)
        .accessibilityLabel(grid ? "Picture in Picture for \(stream.camera.name)" : "Picture in Picture")
        .accessibilityValue(!supported ? "Unavailable on this device" : active ? "Active" : ready ? "Inline" : "Not ready")
        .accessibilityIdentifier(grid ? "pip-\(stream.camera.id)" : "viewerPiP")
    }
}

struct RoomTile: View {
    @ObservedObject var home: Home
    @ObservedObject var room: Feed
    @ObservedObject var stream: Feed

    var body: some View {
        tile
            .modifier(GridVisibility { home.grid(room.camera.id, visible: $0) })
            .onDisappear { home.grid(room.camera.id, visible: false) }
            .onChange(of: room.state) { _, state in
                if state.active { stream.followAudio() }
            }
    }

    private var tile: some View {
        Button { home.open(room) } label: {
            Color.graphite.aspectRatio(16.0/9, contentMode: .fit)
                .overlay { LiveSurface(stream: stream, viewer: false) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View \(room.camera.name)")
        .accessibilityHint("Opens full-screen video")
        .accessibilityValue(stream.state.title)
        .accessibilityIdentifier("watch-\(room.camera.id)")
        .overlay(alignment: .topTrailing) {
            if room.camera.sources.count > 1 {
                Menu {
                    Picker("Preferred stream", selection: Binding(get: { room.preferred }, set: { value in
                        guard value != room.preferred else { return }
                        room.choose(value)
                        stream.preferenceChanged()
                    })) {
                        Text("Automatic").tag(String?.none)
                        ForEach(room.camera.sources, id: \.self) { name in Text(name).tag(Optional(name)) }
                    }
                } label: { GlassIcon(symbol: "slider.horizontal.3") }
                .accessibilityLabel("Preferred stream")
                .accessibilityIdentifier("sources-\(room.camera.id)")
                .padding(4)
            }
        }
        .overlay(alignment: .topLeading) {
            CameraCaption(sound: room)
                .padding(.leading, 9).padding(.top, 9).padding(.trailing, 54)
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 2) {
                PiPButton(home: home, stream: stream, grid: true)
                AudioControls(room: room)
            }.padding(5)
        }
        .foregroundStyle(Color.ivory)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct GridVisibility: ViewModifier {
    let report: (Bool) -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.02, report)
        } else {
            content.onAppear { report(true) }
        }
    }
}

// The glyph is smaller than its 44-point touch target. Keep the video visible
// through the material, with an opaque alternative for Reduce Transparency.
private struct GlassIcon: View {
    let symbol: String
    var selected = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var fill: Color {
        if reduceTransparency { return selected ? .seaGlass : .graphite }
        if selected { return .seaGlass.opacity(contrast == .increased ? 1 : 0.86) }
        return .ink.opacity(contrast == .increased ? 0.82 : 0.48)
    }

    var body: some View {
        Group {
            if #available(iOS 26.0, *), !reduceTransparency {
                glyph.glassEffect(.clear.interactive(), in: Circle())
            } else {
                glyph.background(.ultraThinMaterial, in: Circle())
            }
        }
        .overlay {
            Circle().strokeBorder(Color.ivory.opacity(selected ? 0.95 : 0.3), lineWidth: selected ? 1.5 : 0.7)
        }
        .overlay(alignment: .bottomTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .symbolRenderingMode(.palette).foregroundStyle(Color.ink, Color.seaGlass)
                    .background(Color.seaGlass, in: Circle())
                    .overlay { Circle().stroke(Color.ink, lineWidth: 1) }
            }
        }
        .frame(width: 44, height: 44).contentShape(Rectangle())
        .accessibilityHidden(true)
    }

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(selected ? Color.ink : Color.ivory)
            .shadow(color: .black.opacity(selected ? 0 : 0.56), radius: 1)
            .frame(width: 36, height: 36)
            .background(fill, in: Circle())
    }
}

private struct AudioControls: View {
    @ObservedObject var room: Feed

    var body: some View {
        HStack(spacing: 2) {
            control(.foreground)
            control(.background)
        }
    }

    private func control(_ mode: Feed.AudioMode) -> some View {
        let background = mode == .background
        let enabled = background ? room.audioMode == .background : room.selected
        let icon = background ? "headphones" : enabled ? "speaker.wave.2.fill" : "speaker.slash.fill"
        let name = background ? "Background listening" : "Sound"
        let prefix = background ? "listen" : "speaker"
        return Button { room.toggle(mode) } label: {
            GlassIcon(symbol: icon, selected: enabled)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) for \(room.camera.name)")
        .accessibilityAddTraits(enabled ? .isSelected : [])
        .accessibilityValue(enabled || room.state == .noAudio ? room.state.title : "Off")
        .accessibilityHint(hint(mode))
        .accessibilityIdentifier("\(prefix)-\(room.camera.id)")
    }

    private func hint(_ mode: Feed.AudioMode) -> String {
        if room.state == .noAudio {
            return mode == .background ? "Retry audio for background listening" : "Retry audio in this app"
        }
        if mode == .foreground {
            return room.selected ? "Mute this camera and stop background listening" : "Turn on sound in this app"
        }
        return room.audioMode == .background ? "Keep sound only in the app"
            : "Turn on sound and keep it on outside the app"
    }
}

// One compact, noninteractive caption for the tile and full-screen viewer.
private struct CameraCaption: View {
    @ObservedObject var sound: Feed
    var videoState: Feed.State?
    var videoSource: String?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let videoState {
                Text(sound.camera.name).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("cameraTitle").accessibilityValue(videoState.title)
                if let videoSource, sound.camera.sources.count > 1 && videoState.active {
                    Text(videoSource).font(.caption2).accessibilityIdentifier("videoSource")
                }
            } else {
                Text(sound.camera.name).font(.subheadline.weight(.semibold))
            }
            if sound.state != .stopped {
                Group {
                    if sound.lostSince != nil {
                        TimelineView(.periodic(from: .now, by: 1)) { time in
                            Text(sound.lossLabel(at: time.date))
                        }
                    } else { Text(status) }
                }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(sound.state.active ? Color.seaGlass : sound.selected ? .orange : .oat)
                    .accessibilityIdentifier(videoState == nil ? "state-\(sound.camera.id)" : "viewerAudio")
                    #if DEBUG
                    .accessibilityValue(ProcessInfo.processInfo.arguments.contains("-fixture") && sound.backgroundVerified ? "background rendered" : "")
                    #endif
            }
        }
        .lineLimit(2)
        .foregroundStyle(Color.ivory)
        .opacity(solid || contrast == .increased ? 1 : 0.9)
        .shadow(color: .black.opacity(0.8), radius: 1.5)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Color.ink.opacity(solid ? 1 : contrast == .increased ? 0.9 : 0.68),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .allowsHitTesting(false)
    }

    private var status: String {
        guard sound.selected else { return sound.state.title }
        let mode = sound.audioMode == .background ? "Background" : "In app"
        let source = sound.state.active && videoState != nil && sound.source != videoSource ? " · \(sound.source)" : ""
        return "\(mode) · \(sound.state.title)\(source)"
    }
}

private struct SnapshotButton: View {
    @ObservedObject var shutter: Shutter
    let video: Feed
    let transitioning: Bool

    var body: some View {
        Button { shutter.take(video) } label: {
            GlassIcon(symbol: shutter.busy ? "hourglass" : "camera.fill")
        }
        .accessibilityIdentifier("snapshot")
        .accessibilityLabel("Save snapshot of \(video.camera.name)")
        .accessibilityHint("Adds a fresh frame from the largest available live stream to Photos.")
        .disabled(shutter.busy || shutter.confirmation != nil || transitioning)
    }
}

struct Viewer: View {
    @ObservedObject var home: Home
    @ObservedObject var video: Feed
    @ObservedObject var sound: Feed
    @ObservedObject var picture: Picture
    @State private var controls = true
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var wide: Bool { sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var sliding = false
    @State private var zoom = LiveZoom()

    // The incoming surface keeps its identity and decoded layer through
    // commit. Never reset an outgoing canvas to the center and reuse it for
    // the new camera. The grid takes back each layer only on viewer close.
    private var pages: [Feed] {
        guard let center = home.video else { return [] }
        guard offset != 0, let next = home.neighbor(offset < 0 ? 1 : -1),
              let adjacent = home.streams[next.camera.id], adjacent !== center else { return [center] }
        return [center, adjacent]
    }

    private func pager(size: CGSize) -> some View {
        let width = size.width
        return ZStack {
            ForEach(pages, id: \.camera.id) { stream in
                let current = home.video === stream
                LiveSurface(stream: stream, zoom: current ? zoom : LiveZoom())
                    .offset(x: current ? offset : offset + (offset < 0 ? width : -width))
                    .accessibilityHidden(!current)
                    .transition(.identity)
            }
        }
        .frame(width: width, height: size.height)
        .clipped()
        .overlay {
            videoFocus(size: size)
            LiveGestures { event in
                guard !sliding, home.video === video else { return }
                switch event {
                case .tap: controls.toggle()
                case .cancel: offset = 0
                case .pinch(let start, let end, let factor):
                    zoom.move(from: start, to: end, by: factor, in: size, image: picture.presentationSize)
                case .endPinch:
                    if zoom.scale < 1.04 { zoom = LiveZoom() }
                case .drag(let translation, let delta, let velocity):
                    if zoom.magnified {
                        zoom.move(from: .zero, to: CGPoint(x: delta.width, y: delta.height),
                                  by: 1, in: size, image: picture.presentationSize)
                    } else {
                        slide(translation, endVelocity: velocity, width: width)
                    }
                }
            }
            .id(video.camera.id)
        }
        .onChange(of: video.camera.id) { _, _ in
            zoom = LiveZoom()
            offset = 0
        }
        .onChange(of: size) { _, _ in
            if !sliding { offset = 0 }
        }
    }

    // Match the accessibility target to the picture. Keep the touch
    // recognizers over the entire screen for taps and camera swipes.
    private func videoFocus(size: CGSize) -> some View {
        let visible = zoom.visibleSize(in: size, image: picture.presentationSize)
        return Color.clear.frame(width: visible.width, height: visible.height)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("viewfinder")
            .accessibilityLabel("Live video")
            .accessibilityValue("\(Int((zoom.scale * 100).rounded())) percent")
            .accessibilityHint("Pinch to zoom. Drag to pan when zoomed, or swipe to switch cameras at original size.")
            .accessibilityAction { controls.toggle() }
            .accessibilityAdjustableAction { direction in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                zoom.move(from: center, to: center, by: direction == .increment ? 2 : 0.5,
                          in: size, image: picture.presentationSize)
            }
    }

    private func slide(_ d: CGSize, endVelocity: CGFloat?, width: CGFloat) {
        guard home.visibleRooms.count > 1 else { offset = 0; return }
        guard let endVelocity else {
            guard !reduceMotion, abs(d.width) >= 9, abs(d.width) > abs(d.height) else { return }
            offset = min(width, max(-width, d.width))
            return
        }
        // Keep the same thumb travel on an iPad and a landscape phone.
        // UIKit can report little velocity at the end of a short flick.
        let reach = min(540, width)
        let projected = d.width + endVelocity * 0.2
        let flick = abs(d.width) >= min(48, reach * 0.11) && projected * d.width > 0 &&
            abs(projected) > reach * 0.42
        let commit = abs(d.width) > abs(d.height) * 1.2 && (abs(d.width) > reach * 0.21 || flick)
        let direction = d.width < 0 ? 1 : -1
        if reduceMotion {
            offset = 0
            if commit { home.step(direction) }
            return
        }
        sliding = true
        withAnimation(.easeOut(duration: 0.20), completionCriteria: .removed) {
            offset = commit ? -CGFloat(direction) * width : 0
        } completion: {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if commit && home.video === video { home.step(direction) }
                offset = 0
                sliding = false
            }
        }
    }

    private var resetButton: some View {
        let label = Double(zoom.scale).formatted(.number.precision(.fractionLength(1))) + "×"
        return Button { zoom = LiveZoom() } label: {
            HStack(spacing: 5) {
                Image(systemName: "minus.magnifyingglass")
                Text(label)
                    .monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).frame(height: 36)
            .background(Color.ink.opacity(0.8), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Reset zoom")
        .accessibilityValue("\(Int((zoom.scale * 100).rounded())) percent")
        .accessibilityIdentifier("resetZoom")
    }

    var body: some View {
        ZStack {
            Color.ink.ignoresSafeArea()
            GeometryReader { proxy in
                pager(size: proxy.size)
            }.ignoresSafeArea()
            if controls {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 4) {
                        CameraCaption(sound: sound, videoState: video.state, videoSource: video.source)
                            .padding(.top, 4)
                        Spacer(minLength: 4)
                        if home.audioPaused {
                            Button("Resume") { home.resumeAudio() }
                                .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                                .accessibilityLabel("Resume listening")
                        }
                        PiPButton(home: home, stream: video)
                        Button { home.close() } label: { GlassIcon(symbol: "xmark") }
                            .accessibilityLabel("Close viewer")
                    }
                    Spacer()
                    HStack(spacing: wide ? 12 : 2) {
                        if home.visibleRooms.count > 1 {
                            Button { home.step(-1) } label: { GlassIcon(symbol: "chevron.left") }
                                .accessibilityLabel("Previous camera")
                            Button { home.step(1) } label: { GlassIcon(symbol: "chevron.right") }
                                .accessibilityLabel("Next camera")
                        }
                        if video.camera.recorded && !picture.floating {
                            Button { home.presentingReplay = true; home.reconcile() } label: {
                                GlassIcon(symbol: "clock.arrow.circlepath")
                            }.accessibilityLabel("Recordings")
                        }
                        Spacer(minLength: 4)
                        SnapshotButton(shutter: home.shutter, video: video, transitioning: sliding || offset != 0)
                        Spacer(minLength: 4)
                        AudioControls(room: sound)
                    }
                }
                // Leave the middle of the picture open for a wide pinch-in.
                .overlay(alignment: .topTrailing) {
                    if zoom.magnified { resetButton.padding(.top, 52) }
                }
                .padding(.horizontal, wide ? 24 : 9).padding(.vertical, wide ? 16 : 6)
                .buttonStyle(.plain)
                .foregroundStyle(Color.ivory)
            } else if sound.lostSince != nil || sound.state == .interrupted {
                // Keep a loss or pause visible even with player controls hidden.
                CameraCaption(sound: sound, videoState: video.state)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAction(named: controls ? "Hide controls" : "Show controls") { controls.toggle() }
        .accessibilityAction(named: "Next camera") { home.step(1) }
        .accessibilityAction(named: "Previous camera") { home.step(-1) }
        .statusBarHidden()
        .onChange(of: sound.state) { _, state in
            if state.active { video.followAudio() }
        }
        .modifier(ReplayPresentation(home: home, sound: sound))
    }
}

// Keep the presentation stable as a window is resized. The recording player
// and timeline adapt inside it, without replacing the live feed or the player.
private struct ReplayPresentation: ViewModifier {
    @ObservedObject var home: Home
    let sound: Feed

    @ViewBuilder func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.fullScreenCover(isPresented: $home.presentingReplay, onDismiss: { home.reconcile() }) {
                Replay(room: sound)
            }
        } else {
            content.sheet(isPresented: $home.presentingReplay, onDismiss: { home.reconcile() }) {
                Replay(room: sound)
            }
        }
    }
}
