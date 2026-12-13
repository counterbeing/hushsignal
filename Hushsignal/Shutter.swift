import Photos
import SwiftUI

struct PhotoWriter {
    var authorization: () -> PHAuthorizationStatus = {
        PHPhotoLibrary.authorizationStatus(for: .addOnly)
    }
    var request: () async -> PHAuthorizationStatus = {
        await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    }
    var write: (Data) async throws -> Void = { data in
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }

    enum Failure: Error { case denied, save }

    func save(_ image: Snapshot) async throws {
        let existing = authorization()
        let permission = existing == .notDetermined ? await request() : existing
        try Task.checkCancellation()
        guard permission == .authorized || permission == .limited else { throw Failure.denied }
        do { try await write(image.data) }
        catch { throw Failure.save }
    }
}

@MainActor final class Shutter: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var confirmation: Snapshot?
    @Published private(set) var message: String?
    private var operation: Task<Void,Never>?
    private var dismiss: Task<Void,Never>?
    private let photos: PhotoWriter

    init(photos: PhotoWriter = .init()) { self.photos = photos }

    func take(_ video: Feed) {
        guard !busy, confirmation == nil else { return }
        let camera = video.camera
        guard video.state.active, video.picture != nil else {
            show("No fresh video from \(camera.name). Try again when it’s live.")
            return
        }
        let status = photos.authorization()
        guard status != .denied, status != .restricted else { failure(PhotoWriter.Failure.denied); return }
        busy = true
        show("Capturing \(camera.name)…", temporary: false)
        operation = Task {
            do {
                let shot = try await Snapshot.capture(camera, client: video.client, preview: video)
                try Task.checkCancellation()
                if shot.needsConfirmation {
                    busy = false
                    message = nil
                    confirmation = shot
                } else { await save(shot) }
            } catch {
                guard !Task.isCancelled else { return }
                busy = false
                show("Couldn’t capture a fresh frame from \(camera.name). Check the live streams and try again.")
            }
        }
    }

    func decide(savePhoto: Bool) {
        guard let shot = confirmation else { return }
        confirmation = nil
        guard savePhoto else { return }
        busy = true
        operation = Task { await save(shot) }
    }

    private func save(_ shot: Snapshot) async {
        show("Saving \(shot.camera.name)…", temporary: false)
        do {
            try await photos.save(shot)
            guard !Task.isCancelled else { return }
            busy = false
            show("Saved to Photos\n\(shot.detail)")
        } catch {
            guard !Task.isCancelled else { return }
            busy = false
            failure(error)
        }
    }

    private func failure(_ error: Error) {
        if case PhotoWriter.Failure.denied = error {
            show("Photo access is off. Allow Hushsignal to add photos in Settings.")
        } else {
            show("Couldn’t save to Photos. Check available storage and try again.")
        }
    }

    private func show(_ text: String, temporary: Bool = true) {
        dismiss?.cancel()
        message = text
        guard temporary else { return }
        UIAccessibility.post(notification: .announcement, argument: text)
        dismiss = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.message = nil
        }
    }

    func reset() {
        operation?.cancel()
        dismiss?.cancel()
        confirmation = nil
        busy = false
        message = nil
    }
}

struct SnapshotFeedback: View {
    @ObservedObject var shutter: Shutter
    var body: some View {
        ZStack {
            if let message = shutter.message {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.ivory)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                    .background(Color.graphite.opacity(0.94), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 14).padding(.bottom, 65)
                    .accessibilityIdentifier("snapshotFeedback")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
        .alert("Save the available frame?", isPresented: Binding(
            get: { shutter.confirmation != nil },
            set: { _ in }), presenting: shutter.confirmation) { _ in
            Button("Save this size") { shutter.decide(savePhoto: true) }
            Button("Cancel", role: .cancel) { shutter.decide(savePhoto: false) }
        } message: { shot in
            Text("Some live streams couldn’t be checked. This frame may be smaller than the best available.\n\n\(shot.detail)")
        }
    }
}
