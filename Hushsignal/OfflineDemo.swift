import Foundation

/// All demo media lives in the app bundle. The reserved .invalid URL is an
/// internal identity only. Frigate.request rejects every demo network request.
struct OfflineDemo {
    let start = floor(Date.now.timeIntervalSince1970) - 600
    let cameras = ["harbor", "cove"].enumerated().map { index, name in
        Camera(id: name, name: name.capitalized, sources: [name], order: index, recorded: true)
    }

    func history(_ camera: Camera, end: Double) -> History {
        let times = [start, start - 900, start - 1800].filter { $0 < end && $0+12 > end-3600 }
        let recordings = times.map {
            History.Recording(start_time: max(end-3600, $0), end_time: min(end, $0+12), motion: 1, objects: 1)
        }
        let reviews = times.filter { $0+4 < end && $0+8 > end-3600 }.map {
            History.Review(camera: camera.id, start_time: max(end-3600, $0+4), end_time: min(end, $0+8),
                           data: .init(audio: ["Chime"], objects: ["Sailboat"]))
        }
        return History(camera: camera.id, end: end, recordings: recordings, reviews: reviews)
    }

    func recording(_ camera: Camera, time: Double) throws -> (URL, Double) {
        guard let clip = [start, start-900, start-1800].first(where: { time >= $0 && time < $0+12 }),
              let url = Bundle.main.url(forResource: camera.id, withExtension: "mp4") else { throw Issue.empty }
        return (url, time-clip)
    }

    // Feed the same decoder and mixer as a live subscription. Read exactly
    // one track so listening in the background never spins up a video decoder.
    static func events(_ id: String, kind: Fragment.Kind) throws -> [Fragment.Event] {
        let sound = kind == .sound
        guard let url = Bundle.main.url(forResource: id + (sound ? "-sound" : "-picture"),
                                        withExtension: sound ? "m4a" : "mp4") else { throw Issue.media }
        var data = try Data(contentsOf: url, options: .mappedIfSafe)
        var parser = Fragment(kind)
        var events = [Fragment.Event]()
        while !data.isEmpty {
            let size = data.prefix(4).reduce(0) { $0 * 256 + Int($1) }
            guard size >= 8 && size <= data.count else { throw Issue.media }
            events += try parser.accept(data.prefix(size))
            data = data.dropFirst(size)
        }
        guard events.count > 1 else { throw Issue.media }
        return events
    }
}
