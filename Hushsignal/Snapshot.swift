import AVFoundation
import CoreImage
import VideoToolbox
import os

// A single independently decodable AVC/HEVC access unit from the same
// length-prefixed fMP4 samples used for live video. Never use an old preview.
struct StillFrame {
    let format: CMVideoFormatDescription
    let data: Data
    let width: Int
    let height: Int
    var area: Int { width * height }

    init?(format: CMVideoFormatDescription, data: Data) {
        let size = CMVideoFormatDescriptionGetDimensions(format)
        let w = Int(size.width), h = Int(size.height)
        guard (1...8192).contains(w), (1...8192).contains(h), w * h <= 24_000_000,
              data.count <= 8 * 1024 * 1024 else { return nil }
        let hevc = CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC
        var length: Int32 = 0
        let status: OSStatus
        if hevc {
            status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0,
                parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: &length)
        } else {
            guard CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264 else { return nil }
            status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0,
                parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: &length)
        }
        guard status == noErr, [1,2,4].contains(length) else { return nil }
        var bytes = data[...]
        var independent = false
        let header = Int(length)
        for _ in 0..<512 {
            if bytes.isEmpty { break }
            guard bytes.count >= header else { return nil }
            let count = bytes.prefix(header).reduce(0) { $0 * 256 + Int($1) }
            bytes = bytes.dropFirst(header)
            guard count >= (hevc ? 2 : 1), count <= bytes.count, let first = bytes.first else { return nil }
            if hevc ? (16...21).contains((first >> 1) & 63) : (first & 31) == 5 { independent = true }
            bytes = bytes.dropFirst(count)
        }
        guard independent, bytes.isEmpty else { return nil }
        self.format = format
        self.data = data
        width = w
        height = h
    }

    // MSE carries compressed video, not an encoded photo. Decode once at
    // source dimensions, then use PNG to avoid another lossy encoding pass.
    func png() throws -> Data {
        var session: VTDecompressionSession?
        guard VTDecompressionSessionCreate(allocator: nil, formatDescription: format,
            decoderSpecification: nil, imageBufferAttributes: nil, outputCallback: nil,
            decompressionSessionOut: &session) == noErr, let session else { throw Issue.media }
        defer { VTDecompressionSessionInvalidate(session) }
        let sample = try Picture.sample(format, data)
        let result = OSAllocatedUnfairLock<CVImageBuffer?>(uncheckedState: nil)
        // No asynchronous or temporal flags. Delivery completes before return.
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [],
            infoFlagsOut: nil) { status, flags, pixels, _, _ in
                if status == noErr, !flags.contains(.frameDropped) { result.withLock { $0 = pixels } }
            }
        guard status == noErr, let pixels = result.withLockUnchecked({ $0 }),
              CVPixelBufferGetWidth(pixels) == width, CVPixelBufferGetHeight(pixels) == height,
              let rgb = CGColorSpace(name: CGColorSpace.sRGB) else { throw Issue.media }
        let image = CIImage(cvPixelBuffer: pixels, options: [.applyOrientationProperty: false])
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let data = context.pngRepresentation(of: image, format: .RGBA8, colorSpace: rgb),
              !data.isEmpty else { throw Issue.media }
        return data
    }
}

struct Snapshot {
    let camera: Camera
    let source: String
    let width: Int
    let height: Int
    let data: Data
    let needsConfirmation: Bool
    var size: String { "\(width) × \(height)" }
    var detail: String { "\(camera.name) · \(source) · \(size)" }

    // Keep the selected camera immutable. Only try its own Frigate live
    // mappings, never a guessed stream suffix or a global go2rtc listing.
    @MainActor static func capture(_ camera: Camera, client: Frigate, preview: Feed? = nil) async throws -> Snapshot {
        guard preview == nil || (preview?.camera.id == camera.id && preview?.client === client)
            else { throw Issue.media }
        var sources = camera.liveSources ?? camera.sources
        // If the player is already showing the camera-ID compatibility
        // fallback, include that known live picture in the comparison.
        if let preview, preview.state.active, preview.source == camera.id, !sources.contains(camera.id) {
            sources.insert(camera.id, at: 0)
        }
        guard !sources.isEmpty else { throw Issue.media }
        let deadline = ContinuousClock.now + .seconds(7)
        // Limit retained compressed frames and the number of temporary sockets.
        // Incomplete coverage always requires an explicit fallback decision.
        let candidates = Array(sources.prefix(6))
        var frames = [(String, StillFrame)]()
        await withTaskGroup(of: (String, StillFrame?).self) { group in
            var remaining = candidates.makeIterator()
            func addNext() {
                guard !Task.isCancelled, ContinuousClock.now < deadline, let source = remaining.next() else { return }
                group.addTask { @MainActor in
                    if let preview, preview.source == source, preview.state.active, let picture = preview.picture {
                        return (source, await picture.nextStill(until: deadline))
                    }
                    guard client.demo == nil else { return (source, nil) }
                    let limit = min(deadline, ContinuousClock.now + .seconds(5))
                    return (source, try? await keyframe(client, source: source, until: limit))
                }
            }
            addNext()
            addNext()
            for await (source, frame) in group {
                if let frame { frames.append((source,frame)) }
                addNext()
            }
        }
        try Task.checkCancellation()
        // Inspect actual format dimensions. Stream labels and API order carry
        // no dependable information about image size or recording quality.
        frames.sort { a, b in a.1.area == b.1.area ? a.0 < b.0 : a.1.area > b.1.area }
        for (index, pair) in frames.enumerated() {
            try Task.checkCancellation()
            let (source, frame) = pair
            let encode = Task.detached(priority: .userInitiated) { try frame.png() }
            guard let png = try? await encode.value else { continue }
            try Task.checkCancellation()
            return Snapshot(camera: camera, source: source, width: frame.width, height: frame.height, data: png,
                needsConfirmation: index > 0 || frames.count != sources.count || camera.incompleteLiveMapping)
        }
        throw Issue.media
    }

    @MainActor private static func keyframe(_ client: Frigate, source: String,
                                            until deadline: ContinuousClock.Instant) async throws -> StillFrame {
        guard !Task.isCancelled, ContinuousClock.now < deadline else { throw Issue.media }
        let stream = try Subscription(client, source: source, kind: .picture)
        let socket = stream.socket
        let timeout = Task {
            do { try await ContinuousClock().sleep(until: deadline) } catch { return }
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer {
            timeout.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
        }
        return try await withTaskCancellationHandler {
            try await stream.send(Subscription.videoOffer)
            var format: CMFormatDescription?
            while ContinuousClock.now < deadline {
                try Task.checkCancellation()
                for event in try await stream.next() {
                    switch event {
                    case .configuration(let value, _): format = value
                    case .sample(let bytes):
                        if let format, let frame = StillFrame(format: format, data: bytes) { return frame }
                    }
                }
            }
            throw Issue.media
        } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
    }
}
