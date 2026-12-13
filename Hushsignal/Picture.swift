import AVKit
import SwiftUI

@MainActor final class Picture: NSObject, ObservableObject, @preconcurrency AVPictureInPictureControllerDelegate,
                                @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    let layer = AVSampleBufferDisplayLayer()
    // SwiftUI can update a departing viewer after the grid has laid out.
    // Only the currently designated surface may take the live layer.
    fileprivate weak var tile: VideoSurface.Canvas?
    var inViewer = false {
        didSet {
            if oldValue && !inViewer { tile?.display(self, viewer: false) }
        }
    }
    private var format: CMVideoFormatDescription?
    @Published private(set) var presentationSize: CGSize = .zero
    private(set) var pip: AVPictureInPictureController?
    @Published var floating = false
    @Published var problem: String?
    var onPause: ((Bool) -> Void)?
    var onDismiss: (() -> Void)?
    private var paused = false

    var ready: Bool { layer.isReadyForDisplay }

    override init() {
        super.init()
        layer.videoGravity = .resizeAspect
    }

    var supportsPiP: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    // AVKit can promote a full-screen presentation when leaving the app.
    // No content source exists until a person taps this particular feed's PiP button.
    func preparePiP() {
        guard supportsPiP, pip == nil else { return }
        let content = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: content)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        pip = controller
    }

    func configure(_ description: CMVideoFormatDescription) throws {
        let size = CMVideoFormatDescriptionGetDimensions(description)
        guard (1...8192).contains(size.width), (1...8192).contains(size.height) else { throw Issue.media }
        let presented = CMVideoFormatDescriptionGetPresentationDimensions(description,
            usePixelAspectRatio: true, useCleanAperture: true)
        if presented != presentationSize { presentationSize = presented }
        format = description
    }

    // Only observe a new independently decodable frame after a shutter tap.
    // Never pause or read back the display layer, including during PiP.
    private var shutter: AsyncStream<StillFrame>.Continuation?

    func nextStill(until deadline: ContinuousClock.Instant) async -> StillFrame? {
        guard shutter == nil else { return nil }
        let (stream, continuation) = AsyncStream<StillFrame>.makeStream(bufferingPolicy: .bufferingNewest(1))
        shutter = continuation
        let timeout = Task {
            try? await ContinuousClock().sleep(until: deadline)
            continuation.finish()
        }
        defer {
            timeout.cancel()
            shutter = nil
        }
        for await frame in stream { return frame }
        return nil
    }

    func receive(_ data: Data) throws {
        let renderer = layer.sampleBufferRenderer
        guard let format, renderer.status != .failed, !renderer.requiresFlushToResumeDecoding else { throw Issue.media }
        if let shutter, let frame = StillFrame(format: format, data: data) {
            shutter.yield(frame)
            shutter.finish()
        }
        guard renderer.isReadyForMoreMediaData else { return }
        let buffer = try Self.sample(format, data)
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        renderer.enqueue(buffer)
    }

    nonisolated static func sample(_ format: CMVideoFormatDescription, _ data: Data) throws -> CMSampleBuffer {
        guard !data.isEmpty else { throw Issue.media }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count,
                    blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0,
                    blockBufferOut: &block) == noErr, let block else { throw Issue.media }
        let status = data.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                          dataLength: bytes.count)
        }
        // Live camera pictures are displayed as they arrive, with no playback queue.
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var length = data.count
        var buffer: CMSampleBuffer?
        guard status == noErr, CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format,
                    sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                    sampleSizeArray: &length, sampleBufferOut: &buffer) == noErr, let buffer else { throw Issue.media }
        return buffer
    }

    func flush() {
        shutter?.finish()
        format = nil
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    func releasePiP() {
        let controller = pip
        pip = nil
        controller?.delegate = nil
        controller?.stopPictureInPicture()
        controller?.contentSource = nil
        floating = false
        if paused { paused = false; onPause?(false) }
    }

    func startPiP() {
        guard let pip else {
            problem = "This device doesn’t support Picture in Picture. Try a supported iPhone or iPad."
            return
        }
        guard pip.isPictureInPicturePossible else {
            problem = "Picture in Picture isn’t ready. Check the live stream and device settings."
            return
        }
        pip.startPictureInPicture()
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) { if controller === pip { floating = true } }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        guard controller === pip else { return }
        problem = "Couldn’t start Picture in Picture on this device."
        onDismiss?()
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        floating = false
        if paused { paused = false; onPause?(false) }
        onDismiss?()
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        guard controller === pip else { return }
        paused = !playing
        onPause?(paused)
        controller.invalidatePlaybackState()
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { paused }
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                     completion completionHandler: @escaping () -> Void) { completionHandler() }
}

struct VideoSurface: UIViewRepresentable {
    let picture: Picture
    let viewer: Bool
    final class Canvas: UIView {
        func display(_ picture: Picture, viewer: Bool) {
            if !viewer { picture.tile = self }
            guard viewer == picture.inViewer, picture.layer.superlayer !== layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers?.first?.removeFromSuperlayer()
            // Reparent the exact live layer. Its most recent frame stays decoded.
            layer.addSublayer(picture.layer)
            picture.layer.frame = bounds
            CATransaction.commit()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers?.first?.frame = bounds
            CATransaction.commit()
        }
    }
    func makeUIView(context: Context) -> Canvas {
        let view = Canvas()
        view.display(picture, viewer: viewer)
        return view
    }
    func updateUIView(_ uiView: Canvas, context: Context) { uiView.display(picture, viewer: viewer) }
}
