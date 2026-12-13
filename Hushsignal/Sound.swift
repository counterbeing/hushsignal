import AVFoundation

// Activation can wait on the audio daemon. Serialize changes off the UI thread.
private actor AudioPolicy {
    private var lastChange = 0
    func apply(active: Bool, change: Int) throws {
        guard change > lastChange else { return }
        lastChange = change
        let audio = AVAudioSession.sharedInstance()
        if active {
            if audio.category != .playback || !audio.categoryOptions.contains(.mixWithOthers) {
                try audio.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try audio.setActive(true)
        } else {
            try audio.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

// Each listener has its own decoder and bounded playout buffer. All share
// the system output through a single mixer. No artificial keep-alive sound.
@MainActor final class SoundDesk {
    private(set) var engine = AVAudioEngine()
    private var attached = Set<AVAudioSourceNode>()
    #if DEBUG
    private var testMixer: AVAudioMixerNode?
    #endif

    var mixer: AVAudioMixerNode {
        #if DEBUG
        // Keep generated tones inside the test process. The tests measure
        // their mix upstream of this app's muted output, never system volume.
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-fixture") || process.environment["XCTestConfigurationFilePath"] != nil {
            if let testMixer { return testMixer }
            let node = AVAudioMixerNode()
            engine.mainMixerNode.outputVolume = 0
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: nil)
            testMixer = node
            return node
        }
        #endif
        return engine.mainMixerNode
    }
    var needsPlayback = false
    // A dropped listener has a finite chance to recover. This holds the existing
    // graph without injecting any audio to keep the app alive.
    private var recovering = Set<UUID>()
    private var repair: Task<Void, Never>?
    private var cue: AVAudioSourceNode?
    private var cueFinish: Task<Void, Never>?
    private var lastCue: ContinuousClock.Instant?
    private(set) var interrupted = false
    #if DEBUG
    private(set) var cuesScheduled = 0
    private(set) var cueFramesRendered: UInt64 = 0
    #endif

    func beginRecovery(_ id: UUID) { recovering.insert(id) }

    func endRecovery(_ id: UUID) {
        guard recovering.remove(id) != nil else { return }
        if recovering.isEmpty { stopCue() }
        releaseIfIdle()
    }

    func setInterrupted(_ value: Bool) {
        interrupted = value
        if value {
            repair?.cancel()
            repair = nil
            stopCue()
        }
    }

    // Configuration notifications may arrive before or after a render stall.
    // Coalesce them, let a headphone-removal pause win, then restart the
    // existing graph. No transport is replaced for an ordinary output change.
    func repairOutput() {
        guard !interrupted, !attached.isEmpty, repair == nil else { return }
        let graph = engine
        repair = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self, self.engine === graph else { return }
            defer { if !Task.isCancelled { self.repair = nil } }
            guard !self.interrupted, !self.attached.isEmpty, !graph.isRunning else { return }
            do {
                try await self.activate()
                guard !Task.isCancelled, !self.interrupted, self.engine === graph,
                      !self.attached.isEmpty else { self.releaseIfIdle(); return }
                guard graph.outputNode.outputFormat(forBus: 0).channelCount > 0 else { throw Issue.offline }
                if !graph.isRunning { try graph.start() }
            } catch {
                // The incoming packet watchdog escalates a sustained stall to
                // normal per-room backoff. Do not spin on an unavailable route.
                self.releaseIfIdle()
            }
        }
    }

    // One soft descending tone with a quiet delayed reflection. Use the same
    // output path (including the muted test mixer) as the monitored audio.
    func playLossCue(before deadline: ContinuousClock.Instant) {
        let now = ContinuousClock.now
        // A delayed timer can wake after suspension. Drop a stale cue.
        guard now < deadline, !interrupted, !recovering.isEmpty, cue == nil, engine.isRunning,
              lastCue.map({ now - $0 >= .seconds(2) }) ?? true,
              engine.outputNode.outputFormat(forBus: 0).channelCount > 0,
              let buffer = LossCue.buffer() else { return }
        do {
            let playback = try Playout(buffer.format)
            try playback.enqueue(buffer)
            let source = playback.source(buffer.format)
            do { try add(source, format: buffer.format) }
            catch { remove(source); return }
            cue = source
            lastCue = now
            #if DEBUG
            cuesScheduled += 1
            #endif
            cueFinish = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(820))
                guard !Task.isCancelled, let self, self.cue === source else { return }
                #if DEBUG
                self.cueFramesRendered += playback.consumed
                #endif
                self.stopCue()
            }
        } catch { return }
    }

    func stopCue() {
        cueFinish?.cancel()
        cueFinish = nil
        if let node = cue {
            cue = nil
            remove(node)
        }
    }

    private let policy = AudioPolicy()
    private var change = 0
    private var pending = 0

    func activate() async throws {
        guard !interrupted else { throw Issue.offline }
        change += 1
        pending += 1
        defer { pending -= 1 }
        try await policy.apply(active: true, change: change)
    }

    func add(_ node: AVAudioSourceNode, format: AVAudioFormat) throws {
        let output = engine.outputNode.outputFormat(forBus: 0)
        guard output.sampleRate > 0, output.channelCount > 0 else { throw Issue.offline }
        engine.attach(node)
        attached.insert(node)
        engine.connect(node, to: mixer, format: format)
        if !engine.isRunning { try engine.start() }
    }

    func remove(_ node: AVAudioSourceNode) {
        guard attached.remove(node) != nil else { releaseIfIdle(); return }
        if attached.isEmpty && recovering.isEmpty { engine.stop() }
        engine.detach(node)
        releaseIfIdle()
    }

    func releaseIfIdle() {
        guard attached.isEmpty && recovering.isEmpty else { return }
        if engine.isRunning { engine.stop() }
        repair?.cancel()
        repair = nil
        if !interrupted && !needsPlayback && pending == 0 {
            change += 1
            Task { [change, policy] in try? await policy.apply(active: false, change: change) }
        }
    }

    func reset() {
        repair?.cancel()
        repair = nil
        stopCue()
        recovering.removeAll()
        attached.removeAll()
        #if DEBUG
        testMixer = nil
        #endif
        engine = AVAudioEngine()
    }
}

// A probe uses this same decoder, but never attaches an output node or plays audio.
@MainActor final class AudioDecoder {
    private var decoder: AVAudioConverter?
    private var verbatim: AVAudioFormat?
    let format: AVAudioFormat

    init(_ description: CMAudioFormatDescription) throws {
        let input = AVAudioFormat(cmAudioFormatDescription: description)
        guard (8000...96000).contains(input.sampleRate), (1...2).contains(input.channelCount),
              [kAudioFormatMPEG4AAC, kAudioFormatFLAC, kAudioFormatOpus].contains(input.streamDescription.pointee.mFormatID),
              let output = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: input.channelCount)
        else { throw Issue.audio }
        format = output
        if input.streamDescription.pointee.mFormatID == kAudioFormatFLAC {
            // go2rtc wraps G.711 / PCM as a single verbatim mono 16-bit FLAC subframe.
            guard input.channelCount == 1 else { throw Issue.audio }
            verbatim = output
            return
        }
        guard let converter = AVAudioConverter(from: input, to: output) else { throw Issue.audio }
        converter.primeMethod = .none
        var cookieSize = 0
        if let cookie = CMAudioFormatDescriptionGetMagicCookie(description, sizeOut: &cookieSize), cookieSize > 0 {
            converter.magicCookie = Data(bytes: cookie, count: cookieSize)
        }
        decoder = converter
    }

    // RFC 9639 §9.1 and §9.2.4. Reject other FLAC encodings and truncated frames.
    private func linearSamples(_ data: Data, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let bytes = [UInt8](data)
        guard bytes.count >= 13, bytes[0] == 0xff, bytes[1] == 0xf9, bytes[2] >> 4 == 7,
              bytes[3] == 0x08 else { throw Issue.audio }
        let leading = (~bytes[4]).leadingZeroBitCount
        guard leading != 1, leading <= 7 else { throw Issue.audio }
        let countOffset = 4 + max(1, leading)
        let offset = countOffset + 4
        guard offset + 4 <= bytes.count, bytes[offset-1] == 0x02 else { throw Issue.audio }
        let frames = Int(bytes[countOffset]) * 256 + Int(bytes[countOffset+1]) + 1
        guard bytes.count == offset + 2 * frames + 2,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let samples = pcm.floatChannelData?[0] else { throw Issue.audio }
        for i in 0..<frames {
            let index = offset + 2*i
            let value = Int16(bitPattern: UInt16(bytes[index]) << 8 | UInt16(bytes[index+1]))
            samples[i] = Float(value) / 32768
        }
        pcm.frameLength = AVAudioFrameCount(frames)
        return pcm
    }

    func decode(_ data: Data) throws -> AVAudioPCMBuffer {
        guard data.count < 65536 else { throw Issue.audio }
        if let verbatim {
            return try linearSamples(data, format: verbatim)
        }
        guard let decoder else { throw Issue.audio }
        let packet = AVAudioCompressedBuffer(format: decoder.inputFormat, packetCapacity: 1, maximumPacketSize: data.count)
        data.copyBytes(to: packet.data.assumingMemoryBound(to: UInt8.self), count: data.count)
        packet.byteLength = UInt32(data.count)
        packet.packetCount = 1
        packet.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: packet.byteLength)
        guard let pcm = AVAudioPCMBuffer(pcmFormat: decoder.outputFormat, frameCapacity: 8192) else { throw Issue.audio }
        var used = false
        var error: NSError?
        let status = decoder.convert(to: pcm, error: &error) { _, out in
            if used { out.pointee = .noDataNow; return nil }
            used = true
            out.pointee = .haveData
            return packet
        }
        guard status != .error, error == nil else { throw Issue.audio }
        return pcm
    }
}

// AVAudioEngine can report running before output begins. Let Core Audio
// request frames at its own pace, without synchronously starting a player.
final class Playout: @unchecked Sendable {
    private let ring: OpaquePointer
    init(_ format: AVAudioFormat) throws {
        guard let storage = LCMake(format.channelCount, UInt32(format.sampleRate * 0.9),
                                   UInt32(format.sampleRate * 0.18)) else { throw Issue.audio }
        ring = storage
    }
    deinit { LCFree(ring) }

    var consumed: UInt64 { LCConsumed(ring) }

    func enqueue(_ pcm: AVAudioPCMBuffer) throws {
        // A stalled output is a recoverable disconnect, never a playing room.
        guard LCEnqueue(ring, pcm.audioBufferList, pcm.frameLength) else { throw Issue.offline }
    }

    func render(_ output: UnsafeMutablePointer<AudioBufferList>, frames: AVAudioFrameCount) -> UInt32 {
        LCRender(ring, output, frames)
    }

    func source(_ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { [self] silent, _, frames, output in
            silent.pointee = ObjCBool(render(output, frames: frames) == 0)
            return noErr
        }
    }
}

@MainActor final class SoundChannel {
    let desk: SoundDesk
    private var node: AVAudioSourceNode?
    private var playout: Playout?
    private var decoder: AudioDecoder?
    private var played: UInt64 = 0
    private(set) var lastSignal = Date.now
    var onPlayed: (() -> Void)?
    var onStall: (() -> Void)?
    private var stalledAt: ContinuousClock.Instant?

    init(_ desk: SoundDesk) { self.desk = desk }

    func configure(_ description: CMAudioFormatDescription) throws {
        guard node == nil else { throw Issue.audio }
        let decoder = try AudioDecoder(description)
        let playout = try Playout(decoder.format)
        let source = playout.source(decoder.format)
        self.decoder = decoder
        self.playout = playout
        node = source
        do { try desk.add(source, format: decoder.format) }
        catch { throw OutputFailure.unavailable }
    }

    func receive(_ data: Data) throws {
        guard let decoder, let playout else { throw Issue.offline }
        if !desk.engine.isRunning {
            if let stalledAt {
                if ContinuousClock.now - stalledAt >= .seconds(2) { throw OutputFailure.unavailable }
            } else {
                stalledAt = .now
                played = playout.consumed
                onStall?()
                desk.repairOutput()
            }
            return
        }
        stalledAt = nil
        let pcm = try decoder.decode(data)
        let frames = Int(pcm.frameLength)
        guard frames > 0 else { return }
        if let channel = pcm.floatChannelData,
           (0..<Int(pcm.format.channelCount)).contains(where: { index in
               UnsafeBufferPointer(start: channel[index], count: frames).contains { abs($0) > 0.0001 }
           }) { lastSignal = .now }

        try playout.enqueue(pcm)
        let rendered = playout.consumed
        if rendered > played {
            played = rendered
            onPlayed?()
        }
    }

    func stop() {
        onPlayed = nil
        onStall = nil
        if let node { desk.remove(node) } else { desk.releaseIfIdle() }
        node = nil
        playout = nil
        decoder = nil
        played = 0
    }
}
