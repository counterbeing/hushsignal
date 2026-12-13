import AVFoundation

// go2rtc sends an ISO BMFF initialization segment followed by one sample per moof/mdat.
// Request exactly one track per socket so listening never starts a video decoder.
struct Fragment {
    enum Kind { case sound, picture }
    enum Event { case configuration(CMFormatDescription, String), sample(Data) }
    let kind: Kind
    private var configured = false
    private var pending = false

    init(_ kind: Kind) { self.kind = kind }

    private struct Box {
        let name: String
        let all: Data
        var content: Data { all.dropFirst(8) }

        static func list(_ data: Data) throws -> [Box] {
            var bytes = data
            var result: [Box] = []
            while !bytes.isEmpty {
                guard bytes.count >= 8, result.count < 256 else { throw Issue.media }
                let size = bytes.prefix(4).reduce(0) { $0 * 256 + Int($1) }
                guard size >= 8, size <= bytes.count else { throw Issue.media }
                let name = String(decoding: bytes.dropFirst(4).prefix(4), as: UTF8.self)
                result.append(Box(name:name, all:bytes.prefix(size)))
                bytes = bytes.dropFirst(size)
            }
            return result
        }

        func one(_ type: String, skip: Int = 0) throws -> Box {
            let choices = try Self.list(content.dropFirst(skip)).filter { $0.name == type }
            guard choices.count == 1, let value = choices.first else { throw Issue.media }
            return value
        }
    }

    private func format(_ moov: Box) throws -> Event {
        let stsd = try moov.one("trak").one("mdia").one("minf").one("stbl").one("stsd")
        let entries = try Box.list(stsd.content.dropFirst(8))
        guard entries.count == 1, let entry = entries.first, entry.all.count >= 36 else { throw Issue.media }
        var result: CMFormatDescription?
        let names = ["avc1":"H.264", "hvc1":"HEVC", "hev1":"HEVC", "mp4a":"AAC", "fLaC":"FLAC", "Opus":"Opus"]
        guard let label = names[entry.name] else { throw Issue.media }
        let status = try entry.all.withUnsafeBytes { raw -> OSStatus in
            guard let p = raw.bindMemory(to: UInt8.self).baseAddress else { throw Issue.media }
            switch kind {
            case .sound:
                guard ["mp4a","fLaC","Opus"].contains(entry.name) else { throw Issue.audio }
                return CMAudioFormatDescriptionCreateFromBigEndianSoundDescriptionData(
                    allocator: nil, bigEndianSoundDescriptionData: p, size: raw.count, flavor: .isoFamily,
                    formatDescriptionOut: &result)
            case .picture:
                guard ["avc1","hvc1","hev1"].contains(entry.name), raw.count >= 86 else { throw Issue.media }
                return CMVideoFormatDescriptionCreateFromBigEndianImageDescriptionData(
                    allocator: nil, bigEndianImageDescriptionData: p, size: raw.count, stringEncoding: CFStringBuiltInEncodings.UTF8.rawValue,
                    flavor: .isoFamily, formatDescriptionOut: &result)
            }
        }
        guard status == noErr, let result else { throw Issue.media }
        return .configuration(result, label)
    }

    mutating func accept(_ data: Data) throws -> [Event] {
        var events: [Event] = []
        for box in try Box.list(data) {
            switch box.name {
            case "moov":
                guard !configured else { throw Issue.media }
                events.append(try format(box))
                configured = true
            case "moof":
                let trun = try box.one("traf").one("trun").content
                guard configured, !pending, trun.count >= 8, trun.dropFirst(4).prefix(4).elementsEqual([0,0,0,1]) else {
                    throw Issue.media
                }
                pending = true
            case "mdat":
                guard pending, !box.content.isEmpty else { throw Issue.media }
                events.append(.sample(box.content))
                pending = false
            default: break
            }
        }
        return events
    }
}
