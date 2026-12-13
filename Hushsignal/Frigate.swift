import Foundation
import CryptoKit
import Security

enum Issue: Error, LocalizedError {
    case address, wrongServer, redirect, login, session, permission, transport, data, keychain, cameras, media, audio, offline, empty, limited
    case certificate(String)
    var errorDescription: String? {
        switch self {
        case .address: "Use the HTTPS address of your Frigate server, including its port if needed."
        case .wrongServer: "Frigate sign-in wasn’t found. Check the server address, port and base path."
        case .redirect: "This address redirects elsewhere. Enter the final Frigate HTTPS address directly."
        case .login: "Sign-in was rejected. Check your Frigate username and password."
        case .session: "Your session expired. Sign out and reconnect."
        case .permission: "Your account doesn’t have access to this camera."
        case .transport: "Can’t reach Frigate. Check the address, network and Local Network permission."
        case .data: "Unexpected response. Use Frigate’s authenticated address, usually on port 8971."
        case .keychain: "Unable to access the iOS Keychain. Unlock your device and retry."
        case .cameras: "No enabled cameras are available to this account."
        case .media: "No compatible live video. Check go2rtc and H.264 or HEVC."
        case .audio: "No playable audio. Check the camera’s go2rtc audio track."
        case .offline: "Stream disconnected."
        case .empty: "No recording at this time. Choose another moment."
        case .limited: "Too many sign-in attempts. Try again later."
        case .certificate: "Verify the server certificate."
        }
    }

    static func signInMessage(_ error: Error) -> String {
        switch error {
        case Issue.empty, Issue.data: return Issue.wrongServer.localizedDescription
        case Issue.offline: return "The server is temporarily unavailable. Check the address or try again later."
        case Issue.permission: return "This account cannot access Frigate. Check permissions with the server administrator."
        case Issue.session: return "Frigate didn’t accept the new session. Check the server and proxy settings."
        default: return message(error)
        }
    }

    static func message(_ error: Error) -> String {
        (error as? Issue ?? .transport).localizedDescription
    }
}

struct Camera: Identifiable, Equatable {
    let id: String
    let name: String
    let sources: [String]
    let order: Int
    let recorded: Bool
    // Explicit live mappings are the complete shutter scope. The ordinary
    // player may also try the camera ID as a compatibility fallback.
    var liveSources: [String]? = nil
    var incompleteLiveMapping = false

    static func parse(_ data: Data, allowed: [String]?) throws -> [Camera] {
        struct Config: Decodable {
            struct Entry: Decodable {
                struct Live: Decodable { let streams: [String:String]? }
                struct UI: Decodable { let order: Int? }
                struct Record: Decodable { let enabled: Bool? }
                let enabled: Bool?
                let friendly_name: String?
                let live: Live?
                let ui: UI?
                let record: Record?
            }
            let cameras: [String:Entry]
        }
        guard let config = try? JSONDecoder().decode(Config.self, from: data) else { throw Issue.data }
        let list = config.cameras.compactMap { id, entry -> Camera? in
            guard entry.enabled != false, allowed?.contains(id) != false,
                  id.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil else { return nil }
            let label = id.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").capitalized
            let streams = entry.live?.streams ?? [:]
            var sources: [String] = []
            for s in streams.keys.sorted().compactMap({ streams[$0] }) {
                if !sources.contains(s), !s.isEmpty, !s.contains("://") { sources.append(s) }
            }
            let liveSources = streams.isEmpty ? [id] : sources
            if !sources.contains(id) { sources.append(id) }
            return Camera(id: id, name: entry.friendly_name ?? label, sources: sources,
                          order: entry.ui?.order ?? 0, recorded: entry.record?.enabled ?? true,
                          liveSources: liveSources,
                          incompleteLiveMapping: Set(streams.values).count > liveSources.count)
        }.sorted { ($0.order, $0.name, $0.id) < ($1.order, $1.name, $1.id) }
        guard !list.isEmpty else { throw Issue.cameras }
        return list
    }
}

struct Access: Codable {
    let base: URL
    let pin: String?
    let cookieName: String
    var token: String

    static func address(_ input: String) throws -> URL {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace || $0.isNewline }),
              !value.contains("\\"), !value.contains(":////"),
              var parts = URLComponents(string: value.contains("://") ? value : "https://" + value),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, (1...65535).contains(parts.port ?? 443) else { throw Issue.address }
        var permitted = parts.scheme?.lowercased() == "https"
        #if DEBUG && targetEnvironment(simulator)
        if host == "127.0.0.1", parts.scheme == "http" { permitted = true }
        #endif
        // Only remove literal separators at the end. Assigning to .path
        // decodes encoded separators and can change a reverse-proxy route.
        var prefix = parts.percentEncodedPath
        while prefix.last == "/" { prefix.removeLast() }
        parts.percentEncodedPath = prefix
        guard permitted, !host.contains("%"), !host.contains("/"),
              !parts.path.contains("//"), !parts.path.contains("\\"),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw Issue.address }
        parts.scheme = parts.scheme?.lowercased()
        parts.percentEncodedPath = prefix + "/"
        guard let url = parts.url else { throw Issue.address }
        return url
    }
}

enum Vault {
    static var key: [String:Any] {
        var account = "session"
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-fixture") { account = "synthetic" }
        #endif
        return [kSecClass as String:kSecClassGenericPassword,
                kSecAttrService as String:"com.corylogan.hushsignal", kSecAttrAccount as String:account]
    }

    static func read() throws -> Access? {
        var query = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Issue.keychain }
        return try JSONDecoder().decode(Access.self, from: data)
    }

    static func write(_ session: Access) throws {
        let values: [String:Any] = [
            kSecValueData as String:try JSONEncoder().encode(session),
            kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Issue.keychain }
    }

    static func clear() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Issue.keychain }
    }
}

// Restrict manually supplied cookies and any optional certificate pin to one server.
private final class Trust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let base: URL
    let pin: String?
    private let lock = NSLock()
    private var rejected: String?
    var fingerprint: String? { lock.withLock { rejected } }
    init(_ base: URL, pin: String?) { self.base = base; self.pin = pin }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased() == base.host?.lowercased(), space.port == (base.port ?? 443),
              let trust = space.serverTrust,
              let cert = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(cert) as Data).map { String(format: "%02X", $0) }.joined(separator: ":")
        if pin == digest {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else if pin == nil && SecTrustEvaluateWithError(trust, nil) {
            completionHandler(.performDefaultHandling, nil)
        } else {
            lock.withLock { rejected = digest }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

@MainActor final class Frigate {
    let base: URL
    private let trust: Trust
    private let session: URLSession
    private(set) var access: Access?
    var expired = false
    private var saved = false
    private var closed = false
    let demo: OfflineDemo?
    init(_ base: URL, pin: String? = nil, access: Access? = nil, demo: OfflineDemo? = nil) {
        self.demo = demo
        self.base = base
        self.access = access
        self.saved = access != nil
        trust = Trust(base, pin: pin)
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 60 * 60 * 24
        session = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    func close() {
        closed = true
        session.invalidateAndCancel()
        access = nil
    }

    func persist() throws {
        guard let access, !closed else { throw Issue.session }
        try Vault.write(access)
        saved = true
    }

    private func request(_ path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        guard demo == nil, !closed, !expired else { throw Issue.session }
        var url = base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        if let access {
            request.setValue("\(access.cookieName)=\(access.token)", forHTTPHeaderField: "Cookie")
        }
        request.setValue("1", forHTTPHeaderField: "X-Cache-Bypass")
        return request
    }

    func socket(_ source: String) throws -> URLSessionWebSocketTask {
        var req = try request("live/mse/api/ws", query: [URLQueryItem(name:"src",value:source)])
        guard var parts = req.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: true) }) else { throw Issue.address }
        parts.scheme = base.scheme == "https" ? "wss" : "ws"
        // A literal plus in a source name must survive query decoding.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        req.url = parts.url
        let task = session.webSocketTask(with: req)
        task.maximumMessageSize = 8 * 1024 * 1024
        return task
    }

    private func exchange(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: req) }
        catch {
            if let digest = trust.fingerprint { throw Issue.certificate(digest) }
            throw error
        }
        try Task.checkCancellation()
        guard !closed, let http = response as? HTTPURLResponse else { throw Issue.data }
        // Trust declines all redirects, including 307/308 which could resend the POST body.
        guard !(300..<400).contains(http.statusCode), http.url == req.url else { throw Issue.redirect }
        return (data, http)
    }

    private func fetch(_ req: URLRequest) async throws -> Data {
        let (data, http) = try await exchange(req)
        switch http.statusCode {
        case 200..<300: break
        case 401:
            if access == nil { throw Issue.login }
            expired = true
            throw Issue.session
        case 403: throw access == nil ? Issue.login : Issue.permission
        case 404: throw Issue.empty
        case 429: throw Issue.limited
        case 500...599: throw Issue.offline
        default: throw Issue.data
        }
        if let header = http.value(forHTTPHeaderField: "Set-Cookie") {
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie":header], for: base)
            if let cookie = cookies.first(where: { $0.name == (access?.cookieName ?? "frigate_token") })
                ?? cookies.first(where: { access == nil && $0.value.split(separator: ".").count == 3 }),
               !cookie.value.isEmpty, access?.token != cookie.value {
                access = Access(base: base, pin: trust.pin, cookieName: cookie.name, token: cookie.value)
                if saved { try persist() }
            }
        }
        return data
    }

    // Before sending a password, check the public endpoint used by Frigate's
    // login page. Ignore cookies from the probe. This checks routing, not identity.
    private func validateLoginRoute() async throws {
        struct LoginInfo: Decodable { let admin_first_time_login: Bool }
        let (data, response) = try await exchange(request("api/auth/first_time_login"))
        switch response.statusCode {
        case 200:
            guard (try? JSONDecoder().decode(LoginInfo.self, from: data)) != nil else { throw Issue.wrongServer }
        case 401, 404:
            // Older Frigate releases expose only the POST route. Require the
            // endpoint to explicitly advertise POST on a bodyless GET.
            let (_, route) = try await exchange(request("api/login"))
            let methods = route.value(forHTTPHeaderField: "Allow")?.uppercased()
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
            guard route.statusCode == 405, methods.contains("POST") else { throw Issue.wrongServer }
        case 429: throw Issue.limited
        case 500...599: throw Issue.offline
        default: throw Issue.wrongServer
        }
    }

    func login(_ user: String, password: String) async throws {
        try await validateLoginRoute()
        var req = try request("api/login")
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "X-CSRF-TOKEN")
        req.httpBody = try JSONEncoder().encode(["user":user,"password":password])
        _ = try await fetch(req)
        guard access != nil else { throw Issue.data }
    }

    func cameras() async throws -> [Camera] {
        struct Profile: Decodable { let allowed_cameras: [String]? }
        let profile = try await fetch(request("api/profile"))
        guard let user = try? JSONDecoder().decode(Profile.self, from: profile) else { throw Issue.data }
        return try await Camera.parse(fetch(request("api/config")), allowed: user.allowed_cameras)
    }

    func checkSession() async throws { _ = try await fetch(request("api/profile")) }
}

extension Frigate {
    func playback(_ camera: Camera, at moment: Date) async throws -> (URL,HTTPCookie) {
        struct Interval: Decodable { let start_time: Double; let end_time: Double }
        let start = floor(moment.timeIntervalSince1970)
        let end = min(start + 300, floor(Date.now.timeIntervalSince1970))
        guard start < end else { throw Issue.empty }
        let data = try await fetch(request("api/\(camera.id)/recordings", query: [
            .init(name:"after",value:String(Int(start))),.init(name:"before",value:String(Int(end)))
        ]))
        let windows = try JSONDecoder().decode([Interval].self, from: data)
        var through = start
        for window in windows.sorted(by: { $0.start_time < $1.start_time }) {
            if window.start_time > through { break }
            through = max(through, window.end_time)
        }
        let until = min(end, floor(through))
        guard until > start, let access else { throw Issue.empty }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .originURL: base, .path: base.path.isEmpty ? "/" : base.path,
            .name: access.cookieName, .value: access.token
        ]
        if base.scheme == "https" { properties[.secure] = "TRUE" }
        guard let cookie = HTTPCookie(properties: properties) else { throw Issue.session }
        return (base.appending(path:"vod/\(camera.id)/start/\(Int(start))/end/\(Int(until))/master.m3u8"),cookie)
    }
}

// Frigate's recording rows describe coverage and non-zero activity in each
// retained segment. Only review entries with audio labels mark audio events.
struct History {
    struct Recording: Decodable {
        let start_time, end_time: Double
        let motion, objects: Double?
    }
    struct Review: Decodable {
        struct Labels: Decodable { let audio, objects: [String]? }
        let camera: String
        let start_time: Double
        let end_time: Double?
        let data: Labels?
    }
    enum Lane: String, CaseIterable { case recorded = "Recorded", motion = "Motion", object = "Objects", audio = "Audio" }
    struct Span: Identifiable {
        let lane: Lane
        let start, end: Double
        let name: String
        var id: String { "\(lane.rawValue)-\(start)-\(end)-\(name)" }
    }
    let start: Double
    let end: Double
    let spans: [Span]
    static let duration: Double = 12 * 3600
    static let visualGap: Double = 10
    private let coverage: [Range<Double>]
    let coverageKnown: Bool
    let reviewKnown: Bool
    let motionKnown: Bool
    let objectsKnown: Bool

    init(camera: String, end: Double, recordings: [Recording]?, reviews: [Review]?) {
        let start = end - 3600
        self.start = start
        self.end = end
        coverage = recordings == nil ? [] : [start..<end]
        coverageKnown = recordings != nil
        reviewKnown = reviews != nil
        motionKnown = recordings?.allSatisfy { $0.motion != nil } == true
        objectsKnown = recordings?.allSatisfy { $0.objects != nil } == true
        var items: [Span] = []
        func add(_ lane: Lane, _ from: Double, _ to: Double, _ name: String = "") {
            let a = max(start, from), b = min(end, to)
            guard a < b else { return }
            items.append(Span(lane: lane, start: a, end: b, name: name))
        }
        for segment in recordings ?? [] {
            add(.recorded, segment.start_time, segment.end_time)
            if (segment.motion ?? 0) > 0 { add(.motion, segment.start_time, segment.end_time) }
            if (segment.objects ?? 0) > 0 { add(.object, segment.start_time, segment.end_time) }
        }
        for item in reviews ?? [] where item.camera == camera {
            for label in item.data?.audio ?? [] where !label.isEmpty {
                add(.audio, item.start_time, item.end_time ?? end, label)
            }
            for label in item.data?.objects ?? [] where !label.isEmpty {
                add(.object, item.start_time, item.end_time ?? end, label)
            }
        }
        // Coalesce consecutive recording segments without filling real gaps.
        var merged: [Span] = []
        for span in items.sorted(by: { ($0.lane.rawValue, $0.name, $0.start) < ($1.lane.rawValue, $1.name, $1.start) }) {
            if let last = merged.last, last.lane == span.lane, last.name == span.name,
               span.start <= last.end && span.name.isEmpty {
                merged[merged.count-1] = Span(lane: last.lane, start: last.start, end: max(last.end, span.end), name: "")
            } else { merged.append(span) }
        }
        spans = merged.sorted { $0.start > $1.start }
    }

    // Aggregate hour-sized responses without turning a failed request into a gap.
    init(ending end: Double, pages: [Double:History]) {
        let hours = (0..<12).compactMap { pages[end - 3600 * Double($0)] }
        self.start = end - Self.duration
        self.end = end
        coverage = hours.flatMap(\.coverage)
        coverageKnown = hours.count == 12 && hours.allSatisfy(\.coverageKnown)
        reviewKnown = hours.count == 12 && hours.allSatisfy(\.reviewKnown)
        motionKnown = hours.count == 12 && hours.allSatisfy(\.motionKnown)
        objectsKnown = hours.count == 12 && hours.allSatisfy(\.objectsKnown)
        spans = hours.flatMap(\.spans)
    }

    // Only the recording lane is visually bridged, never the seek index or activity.
    var displaySpans: [Span] {
        var bands = [Span]()
        for span in spans.reversed() where span.lane == .recorded {
            if let last = bands.last, span.start - last.end <= Self.visualGap {
                bands[bands.count - 1] = Span(lane: .recorded, start: last.start,
                                              end: max(last.end, span.end), name: "")
            } else { bands.append(span) }
        }
        return bands + spans.filter { $0.lane != .recorded }
    }

    func recorded(_ time: Double) -> Bool? {
        guard coverage.contains(where: { $0.contains(time) }) else { return nil }
        return spans.contains { $0.lane == .recorded && $0.start <= time && time < $0.end }
    }
}

extension Frigate {
    func history(_ camera: Camera, ending end: Double) async throws -> History {
        if let demo { return demo.history(camera, end: end) }
        let range = [URLQueryItem(name: "after", value: String(Int(end) - 3600)),
                     URLQueryItem(name: "before", value: String(Int(end)))]
        func load<T: Decodable>(_ type: T.Type, path: String, extra: [URLQueryItem] = []) async throws -> T? {
            do {
                let data = try await fetch(request(path, query: range + extra))
                return try JSONDecoder().decode(type, from: data)
            } catch {
                try Task.checkCancellation()
                if expired { throw Issue.session }
                return nil
            }
        }
        let segments = try await load([History.Recording].self, path: "api/\(camera.id)/recordings")
        let events = try await load([History.Review].self, path: "api/review",
                                    extra: [.init(name: "cameras", value: camera.id)])
        return History(camera: camera.id, end: end, recordings: segments, reviews: events)
    }
}
