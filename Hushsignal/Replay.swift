import AVKit
import SwiftUI

private extension History.Lane {
    var color: Color {
        switch self {
        case .recorded: .seaGlass
        case .motion: .orange
        case .object: .cyan
        case .audio: .purple
        }
    }
    var icon: String {
        switch self {
        case .recorded: "video"
        case .motion: "figure.walk.motion"
        case .object: "viewfinder"
        case .audio: "waveform"
        }
    }
}

// Keep the selected instant at the same horizontal fraction at every zoom.
// At minimum zoom the full twelve hours are visible.
struct TimelineWindow {
    let start, end, duration, origin, tick: Double
    init(start: Double, end: Double, selected: Double, zoom: Double, width: CGFloat) {
        self.start = start
        self.end = end
        let span = (end - start) / pow(2, zoom)
        duration = span
        origin = selected - (selected - start) / (end - start) * span
        let steps: [Double] = [15,30,60,120,300,600,900,1800,3600,7200,10800,21600]
        tick = steps.first { $0 * width >= 64 * span } ?? 21600
    }
    func position(_ time: Double) -> Double { (time - origin) / duration }
    func time(_ position: Double) -> Double { clamp(origin + position * duration) }
    func clamp(_ time: Double) -> Double { min(end-1, max(start, floor(time))) }
}

private struct ActivityStrip: View {
    let history: History
    let selected: Double
    let zoom: Double
    let jump: (Double) -> Void
    @GestureState private var scrub: Double?
    private let row: CGFloat = 23

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(History.Lane.allCases, id: \.self) { lane in
                    Label(lane.rawValue, systemImage: lane.icon)
                        .foregroundStyle(lane.color).frame(height: row)
                }
            }.font(.caption.weight(.medium)).padding(.top, row)
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let base = TimelineWindow(start: history.start, end: history.end, selected: selected, zoom: zoom, width: width)
                let cursor = scrub ?? selected
                let scale = TimelineWindow(start: history.start, end: history.end, selected: cursor, zoom: zoom, width: width)
                let spans = history.displaySpans
                Canvas { context, size in
                    func x(_ time: Double) -> CGFloat { size.width * scale.position(time) }
                    for (i, lane) in History.Lane.allCases.enumerated() {
                        let y = CGFloat(i+1)*row + 4
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: row-8)),
                                     with: .color(Color.oat.opacity(0.08)))
                        for span in spans where span.lane == lane && span.end >= scale.origin
                            && span.start <= scale.origin + scale.duration {
                            let rect = CGRect(x: x(span.start), y: y, width: max(1.5, x(span.end)-x(span.start)), height: row-8)
                            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(lane.color))
                        }
                    }
                    let offset = Double(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: cursor)))
                    let first = ceil((scale.origin + offset) / scale.tick) * scale.tick - offset
                    for time in stride(from: first, through: scale.origin + scale.duration, by: scale.tick) {
                        let tick = CGRect(x: x(time), y: row-2, width: 1, height: row*4)
                        context.fill(Path(tick), with: .color(Color.oat.opacity(0.25)))
                        let date = Date(timeIntervalSince1970: time)
                        let label = Text(date, style: .time).font(.caption2.monospacedDigit()).foregroundColor(.mist)
                        context.draw(label, at: CGPoint(x: min(max(29, x(time)), width-29), y: row/2))
                    }
                    let marker = CGRect(x: x(cursor)-1, y: row-3, width: 2, height: row*4+3)
                    context.fill(Path(marker), with: .color(Color.ivory))
                }
                .clipped().contentShape(Rectangle())
                .onTapGesture { point in jump(base.time(point.x/width)) }
                .simultaneousGesture(DragGesture(minimumDistance: 9)
                    .updating($scrub) { value, state, _ in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        state = zoom < 0.01 ? base.time(value.location.x / width)
                            : base.clamp(selected - value.translation.width / width * base.duration)
                    }
                    .onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        if zoom < 0.01 { jump(base.time(value.location.x/width)) }
                        else { jump(base.clamp(selected - value.translation.width/width * base.duration)) }
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Recording timeline")
                .accessibilityValue(Date(timeIntervalSince1970: selected).formatted(date: .omitted, time: .standard))
                .accessibilityAdjustableAction { direction in
                    jump(base.clamp(selected + (direction == .increment ? 10 : -10)))
                }
                .accessibilityIdentifier("timeline")
            }.frame(height: row*5)
        }
    }
}

// Recorded video stays inline. Only the live feed's explicit button opts into PiP.
private struct RecordedVideo: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let view = AVPlayerViewController()
        view.allowsPictureInPicturePlayback = false
        view.player = player
        return view
    }
    func updateUIViewController(_ view: AVPlayerViewController, context: Context) {
        if view.player !== player { view.player = player }
    }
}

struct ReplayLayout {
    let previewWidth: CGFloat?
    let inset: CGFloat

    init(size: CGSize, tablet: Bool) {
        let wide = tablet && size.width >= 800
        inset = wide ? 24 : 12
        guard size.width > size.height, size.width >= 600 else {
            previewWidth = nil
            return
        }
        if wide {
            // Reserve at least 340 points for scrubbing. Keep video and the
            // playback note in view in short, wide Stage Manager windows.
            let available = size.width - 2 * inset - 16
            previewWidth = min(available * 0.58, available - 340, max(240, (size.height - 96) * 16 / 9))
        } else {
            previewWidth = min(size.width * 0.43, size.height * 1.45)
        }
    }
}

struct Replay: View {
    @ObservedObject var room: Feed
    @Environment(\.dismiss) private var dismiss
    @State private var end = floor(Date.now.timeIntervalSince1970)
    @State private var selected = floor(Date.now.timeIntervalSince1970)-600
    @State private var history: History?
    @State private var pages: [Double:History] = [:]
    @State private var loading = true
    @State private var zoom = 2.0
    @State private var eventLimit = 80
    @State private var firstLoad = true
    @State private var loadingError: String?
    @State private var date = Date.now
    @State private var seconds = 0.0
    @State private var picking = false
    @State private var player: AVPlayer?
    @State private var task: Task<Void,Never>?
    @State private var note = ""

    private var muted: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-fixture") { return true }
        #endif
        return room.selected
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                let layout = ReplayLayout(size: space.size, tablet: UIDevice.current.userInterfaceIdiom == .pad)
                if let width = layout.previewWidth {
                    HStack(alignment: .top, spacing: 16) {
                        ScrollView { preview }.frame(width: width)
                        ScrollView { controls }
                    }.padding(.horizontal, layout.inset)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) { preview; controls }
                            .padding(.horizontal, max(16, layout.inset))
                    }
                }
            }
            .background(Color.ink)
            .foregroundStyle(Color.oat)
            .tint(.seaGlass)
            .toolbarBackground(Color.ink, for: .navigationBar)
            .navigationTitle(room.camera.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        date = moment
                        seconds = Double(Calendar.current.component(.second, from: date))
                        picking = true
                    } label: { Image(systemName: "calendar") }.accessibilityLabel("Jump to date and time")
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $picking) { datePicker }
            .task(id: end) { await loadPages(ending: end) }
            .onChange(of: room.selected) { _, _ in player?.isMuted = muted }
            .onDisappear { stop() }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let player {
                    RecordedVideo(player: player).accessibilityIdentifier("recordedVideo")
                } else {
                    Color.graphite.overlay {
                        Button { jump(selected) } label: {
                            Image(systemName: "play.circle").font(.system(size: 44))
                        }.accessibilityLabel("Play selected time")
                    }
                }
            }
            .aspectRatio(16.0/9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(Color.mist).accessibilityIdentifier("playbackNote")
            }
            if room.selected {
                Button("Stop live sound to hear the recording") { room.stop() }.font(.footnote)
            }
        }
    }

    private var scaleLabel: String {
        let minutes = Int(round(History.duration / pow(2, zoom) / 60))
        return minutes % 60 == 0 ? "\(minutes/60) hr" : "\(minutes) min"
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            navigation
            if let history {
                ActivityStrip(history: history, selected: selected, zoom: zoom, jump: jump)
                HStack {
                    Image(systemName: "minus.magnifyingglass").accessibilityHidden(true)
                    Slider(value: $zoom, in: 0...7, step: 0.25)
                        .accessibilityLabel("Timeline zoom")
                        .accessibilityIdentifier("timelineZoom")
                        .accessibilityValue("\(scaleLabel) visible")
                    Image(systemName: "plus.magnifyingglass").accessibilityHidden(true)
                    Text(scaleLabel).font(.caption.monospacedDigit()).foregroundStyle(Color.mist)
                }.frame(minHeight: 44)
                Text("Drag the timeline or tap a moment to play. Slide to zoom.")
                    .font(.caption).foregroundStyle(Color.mist)
                if loading { ProgressView("Loading earlier hours…").font(.caption) }
                else { activity(history) }
            } else if loading {
                ProgressView("Loading activity…").frame(maxWidth: .infinity)
            }
            if let loadingError { Text(loadingError).font(.callout) }
        }.padding(.bottom, 20)
    }

    // Sequential, cancellable one-hour pages. Show the selected hour first and
    // retain only the current and adjacent half-day windows while replay is open.
    @MainActor private func loadPages(ending bound: Double) async {
        loading = true
        if firstLoad, let demo = room.client.demo { selected = demo.start }
        firstLoad = false
        pages = pages.filter { abs($0.key - bound) < 2 * History.duration }
        let hours = (0..<12).map { bound - 3600 * Double($0) }
        let priority = hours.first { $0 > selected && $0 - 3600 <= selected } ?? bound
        do {
            for hour in [priority] + hours.filter({ $0 != priority }) {
                try Task.checkCancellation()
                if pages[hour] == nil {
                    let page = try await room.client.history(room.camera, ending: hour)
                    try Task.checkCancellation()
                    guard end == bound else { return }
                    pages[hour] = page
                }
                history = History(ending: bound, pages: pages)
                if pages[hour]?.coverageKnown == false && pages[hour]?.reviewKnown == false { break }
            }
            pages = pages.filter { $0.value.coverageKnown && $0.value.reviewKnown }
        } catch {
            guard !Task.isCancelled else { return }
            loadingError = Issue.message(error)
        }
        loading = false
    }

    private var moment: Date { Date(timeIntervalSince1970: selected) }

    private var navigation: some View {
        HStack {
            Button { move(end - History.duration) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("Previous 12 hours")
            Spacer()
            VStack(spacing: 2) {
                Text(moment.formatted(date: .abbreviated, time: .standard))
                    .font(.subheadline.weight(.semibold).monospacedDigit()).accessibilityIdentifier("selectedMoment")
                Text("\(Date(timeIntervalSince1970: end - History.duration), style: .time) – \(Date(timeIntervalSince1970: end), style: .time)")
                    .font(.caption).foregroundStyle(Color.mist)
            }
            Spacer()
            Button { move(min(end + History.duration, floor(Date.now.timeIntervalSince1970))) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.disabled(end >= Date.now.timeIntervalSince1970-60).accessibilityLabel("Next 12 hours")
        }
    }

    private var datePicker: some View {
        NavigationStack {
            Form {
                DatePicker("Date and time", selection: $date, in: ...Date.now)
                    .listRowBackground(Color.graphite)
                Stepper("Seconds   \(Int(seconds))", value: $seconds, in: 0...59)
                    .listRowBackground(Color.graphite)
                Button("Jump and play") {
                    picking = false
                    let minute = Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date
                    let target = min(floor(Date.now.timeIntervalSince1970)-1, minute.timeIntervalSince1970+seconds)
                    if target < end-History.duration || target >= end {
                        move(min(target+1800, floor(Date.now.timeIntervalSince1970)))
                    }
                    jump(target)
                }.listRowBackground(Color.graphite)
            }
            .scrollContentBackground(.hidden).background(Color.ink)
            .foregroundStyle(Color.oat).tint(.seaGlass)
            .toolbarBackground(Color.ink, for: .navigationBar)
            .navigationTitle("Jump to time").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { picking = false } }
        }.presentationDetents([.medium, .large])
    }

    @ViewBuilder private func activity(_ history: History) -> some View {
        let events = history.spans.filter { $0.lane != .recorded }
        if !history.coverageKnown {
            Text("Recording coverage unavailable. You can still try a time.")
        } else if !history.spans.contains(where: { $0.lane == .recorded }) {
            Text("No recordings in these 12 hours.").accessibilityIdentifier("noRecordings")
        } else if !history.motionKnown || !history.objectsKnown {
            Text("Some segment activity data is unavailable.")
        }
        if !history.reviewKnown {
            Text("Review events unavailable.")
        } else if !events.contains(where: { $0.lane == .audio }) {
            Text("No audio events reported for these 12 hours.").font(.caption).foregroundStyle(Color.mist)
        }
        if events.isEmpty && history.reviewKnown && history.coverageKnown {
            Text("No activity reported.").foregroundStyle(Color.mist)
        }
        LazyVStack(spacing: 0) {
            ForEach(events.prefix(eventLimit)) { event in
                Button { jump(ceil(event.start)) } label: {
                    HStack {
                        Image(systemName: event.lane.icon).foregroundStyle(event.lane.color).frame(width: 24)
                        Text(event.name.isEmpty ? event.lane.rawValue : event.name.capitalized)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(Date(timeIntervalSince1970: event.start), style: .time)
                            .font(.caption.monospacedDigit()).foregroundStyle(Color.mist)
                        Image(systemName: "play.fill").font(.caption)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("activity-\(event.lane.rawValue)")
                Divider()
            }
            if events.count > eventLimit { Button("More activity") { eventLimit += 80 }.frame(minHeight: 44) }
        }
    }

    private func move(_ newEnd: Double) {
        guard newEnd != end else { return }
        stop()
        selected = newEnd - 1800
        note = ""
        history = nil
        eventLimit = 80
        loading = true
        loadingError = nil
        end = newEnd
    }

    private func stop() {
        task?.cancel()
        player?.pause()
        player = nil
    }

    private func jump(_ time: Double) {
        stop()
        selected = time
        if history?.recorded(time) == false {
            note = "No recording at this time."
            return
        }
        note = "Loading recording…"
        let requested = moment
        task = Task { @MainActor in
            do {
                let asset: AVURLAsset
                var offset = 0.0
                if let demo = room.client.demo {
                    let clip = try demo.recording(room.camera, time: requested.timeIntervalSince1970)
                    asset = AVURLAsset(url: clip.0)
                    offset = clip.1
                } else {
                    let (url, cookie) = try await room.client.playback(room.camera, at: requested)
                    asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey:[cookie]])
                }
                try Task.checkCancellation()
                let item = AVPlayerItem(asset: asset)
                let engine = AVPlayer(playerItem: item)
                engine.isMuted = muted
                engine.audiovisualBackgroundPlaybackPolicy = .pauses
                player = engine
                if offset > 0 {
                    await engine.seek(to: CMTime(seconds: offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    try Task.checkCancellation()
                }
                engine.play()
                for _ in 0..<100 {
                    try await Task.sleep(for: .milliseconds(150))
                    if item.status == .failed { break }
                    if engine.timeControlStatus == .playing {
                        let tracks = item.tracks.compactMap(\.assetTrack)
                        note = tracks.isEmpty || tracks.contains(where: { $0.mediaType == .audio })
                            ? "Playing from \(requested.formatted(date: .omitted, time: .standard))"
                            : "No recorded audio track detected."
                        return
                    }
                }
                engine.pause()
                note = "Couldn’t play this recording. Check your session, certificate trust and camera codec."
            } catch {
                if !Task.isCancelled { note = Issue.message(error) }
            }
        }
    }
}
