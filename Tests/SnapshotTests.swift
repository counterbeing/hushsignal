import XCTest
import Photos
import ImageIO
@testable import Hushsignal

@MainActor final class SnapshotTests: XCTestCase {
    private func connect(_ path: String = "/photos/") async throws -> (Frigate, [Camera]) {
        let api = Frigate(try Access.address("http://127.0.0.1:18971" + path))
        try await api.login(UUID().uuidString, password: UUID().uuidString)
        return (api, try await api.cameras())
    }

    private func counts() async throws -> [String:Int] {
        let url = URL(string: "http://127.0.0.1:18971/fixture")!
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode([String:Int].self, from: data)
    }

    private func wait(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(35)) }
        XCTAssertTrue(condition())
    }

    private func size(_ data: Data, _ width: Int, _ height: Int) throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, height)
    }

    func testLargestMappedSourceUsesActualPixelsAndViewerSession() async throws {
        let (api, cameras) = try await connect()
        defer { api.close() }
        XCTAssertEqual(cameras.map(\.id), ["nursery","yard","patio"])
        let before = try await counts()
        let first = try await Snapshot.capture(cameras[0], client: api)
        XCTAssertEqual(first.source, "red+hd")
        XCTAssertFalse(first.needsConfirmation)
        try size(first.data, 1920, 1080)
        let second = try await Snapshot.capture(cameras[1], client: api)
        XCTAssertEqual(second.source, "blue_hd")
        XCTAssertFalse(second.needsConfirmation)
        try size(second.data, 1280, 720)
        let after = try await counts()
        XCTAssertEqual(after["GET /photos/live/mse/api/ws",default:0] - before["GET /photos/live/mse/api/ws",default:0], 4)
        for key in ["requests_other_camera_video","requests_red+hd_audio","requests_blue_hd_audio"] {
            XCTAssertEqual(before[key], after[key])
        }
    }

    func testNoCameraIDSuffixGuessAndEncodedPrefix() async throws {
        let config = #"{"cameras":{"yard":{"live":{"streams":{"Main":"red+hd"}}}}}"#
        let camera = try XCTUnwrap(Camera.parse(Data(config.utf8), allowed: ["yard"]).first)
        XCTAssertEqual(camera.liveSources, ["red+hd"])
        let (api, _) = try await connect("/front%20door/frigate/")
        defer { api.close() }
        let before = try await counts()
        let image = try await Snapshot.capture(camera, client: api)
        let after = try await counts()
        XCTAssertEqual(before["requests_yard_video"], after["requests_yard_video"])
        XCTAssertEqual(image.source, "red+hd")
        XCTAssertFalse(image.needsConfirmation)
        try size(image.data, 1920, 1080)
    }

    func testUnverifiedStreamsRequireConfirmationAndStaleOffersNeverSave() async throws {
        let config = #"{"cameras":{"yard":{"live":{"streams":{"Preview":"yard","Missing":""}}}}}"#
        let camera = try XCTUnwrap(Camera.parse(Data(config.utf8), allowed: ["yard"]).first)
        let (api, _) = try await connect()
        defer { api.close() }
        let shot = try await Snapshot.capture(camera, client: api)
        XCTAssertTrue(shot.needsConfirmation)
        let stalled = Camera(id: "stall_photo", name: "Stalled", sources: ["stall_photo"], order: 0, recorded: false)
        let start = ContinuousClock.now
        do {
            _ = try await Snapshot.capture(stalled, client: api)
            XCTFail("A format description alone is not a live photo")
        } catch { XCTAssertTrue(error is Issue) }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(7))
    }

    func testHEVCIndependentFrame() async throws {
        let info = try await counts()
        try XCTSkipUnless(info["hevc"] == 1, "Fixture encoder lacks libx265")
        let (api, _) = try await connect()
        defer { api.close() }
        let camera = Camera(id: "green", name: "Synthetic", sources: ["green"], order: 0, recorded: false)
        let image = try await Snapshot.capture(camera, client: api)
        try size(image.data, 1024, 576)
    }

    func testMissingMainRequiresConfirmationAndOfflineNeverWrites() async throws {
        let (api, cameras) = try await connect()
        let home = Home()
        home.configure(cameras, api: api)
        let room = home.rooms[2]
        let preview = try XCTUnwrap(home.streams[room.camera.id])
        defer { preview.stop(); api.close() }
        var saved = [Data]()
        let shutter = Shutter(photos: PhotoWriter(authorization: { .authorized },
            request: { XCTFail(); return .denied }, write: { saved.append($0) }))
        shutter.take(preview)
        XCTAssertTrue(shutter.message?.contains("No fresh video") == true)
        preview.start()
        try await wait { preview.state.active }
        shutter.take(preview)
        try await wait { !shutter.busy }
        let first = try XCTUnwrap(shutter.confirmation)
        XCTAssertEqual(first.source, "patio")
        XCTAssertTrue(first.needsConfirmation)
        XCTAssertTrue(saved.isEmpty)
        shutter.decide(savePhoto: false)
        XCTAssertNil(shutter.confirmation)
        XCTAssertTrue(saved.isEmpty)
        shutter.take(preview)
        try await wait { shutter.confirmation != nil }
        shutter.decide(savePhoto: true)
        try await wait { !shutter.busy }
        XCTAssertEqual(saved.count, 1)
        try size(try XCTUnwrap(saved.first), 640, 360)
        let unavailable = Camera(id: "missing_hd", name: "Test", sources: ["missing_hd"], order: 0, recorded: false)
        do {
            _ = try await Snapshot.capture(unavailable, client: api)
            XCTFail("An offline camera cannot produce a photo")
        } catch { XCTAssertTrue(error is Issue) }
    }

    func testCameraAtTapSurvivesSwipeAndTwoPinnedStreams() async throws {
        let (api, cameras) = try await connect("/photos")
        let home = Home()
        home.configure(cameras, api: api)
        let a = home.rooms[0], b = home.rooms[1]
        defer { home.close(); a.stop(); b.stop(); api.close() }
        a.toggle(.background)
        b.toggle(.background)
        home.open(a)
        try await wait { a.state.active && b.state.active && home.video?.state.active == true }
        let before = try await counts()
        var saved = [Data]()
        let shutter = Shutter(photos: PhotoWriter(authorization: { .authorized },
            request: { XCTFail(); return .denied }, write: { data in
                try await Task.sleep(for: .milliseconds(200))
                saved.append(data)
            }))
        let live = try XCTUnwrap(home.video)
        XCTAssertEqual(live.source, "nursery")
        shutter.take(live)
        shutter.take(live)
        home.step(1)
        XCTAssertFalse(shutter.message?.contains("Saved") == true)
        try await wait { !shutter.busy }
        XCTAssertEqual(saved.count, 1)
        try size(try XCTUnwrap(saved.first), 1920, 1080)
        XCTAssertTrue(shutter.message?.contains("Nursery") == true)
        XCTAssertEqual(home.current?.camera.id, "yard")
        XCTAssertTrue(a.state.active && b.state.active)
        XCTAssertTrue(a.audioMode == .background && b.audioMode == .background)
        XCTAssertNil(home.pipID)
        let after = try await counts()
        for key in ["requests_nursery_video","requests_nursery_audio","requests_yard_audio"] {
            XCTAssertEqual(after[key],before[key],key)
        }
    }

    func testPhotoPrivacyDeniedSaveFailureAndDelayedSuccess() async throws {
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription"))
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription"))
        let home = Home()
        home.startDemo()
        let video = try XCTUnwrap(home.streams["harbor"])
        defer { video.stop(); home.signOut() }
        var requests = 0
        var writes = 0
        var allow = false
        var fails = true
        let shutter = Shutter(photos: PhotoWriter(authorization: { .notDetermined },
            request: { requests += 1; return allow ? .authorized : .denied }, write: { _ in
                writes += 1
                if fails { throw Issue.offline }
                try await Task.sleep(for: .milliseconds(350))
            }))
        video.start()
        try await wait { video.state.active }
        XCTAssertEqual(requests, 0)
        shutter.take(video)
        try await wait { !shutter.busy }
        XCTAssertTrue(shutter.message?.contains("access is off") == true)
        XCTAssertEqual(writes, 0)
        allow = true
        shutter.take(video)
        try await wait { !shutter.busy }
        XCTAssertTrue(shutter.message?.contains("Couldn’t save") == true)
        fails = false
        shutter.take(video)
        try await wait { writes == 2 }
        XCTAssertTrue(shutter.busy)
        XCTAssertFalse(shutter.message?.contains("Saved") == true)
        try await wait { !shutter.busy }
        XCTAssertTrue(shutter.message?.contains("Saved to Photos") == true)
        XCTAssertTrue(shutter.message?.contains("640 × 360") == true)
    }
}
