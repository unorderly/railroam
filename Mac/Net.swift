import Foundation
import Network
import RailroamCore

struct NetError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Runs `body`, and cancels `connection` if it takes too long, which makes `body` fail.
func limited<T: Sendable>(
    _ seconds: Double, _ connection: NWConnection, _ body: @escaping @Sendable () async throws -> T
) async throws -> T {
    let watchdog = Task {
        try await Task.sleep(for: .seconds(seconds))
        connection.cancel()
    }
    defer { watchdog.cancel() }
    return try await body()
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func callAsFunction() -> Bool {
        lock.withLock {
            defer { done = true }
            return !done
        }
    }
}

extension NWConnection {
    func open() async throws {
        let once = Once()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            stateUpdateHandler = { state in
                switch state {
                case .ready: if once() { c.resume() }
                case .failed(let error): if once() { c.resume(throwing: error) }
                case .cancelled: if once() { c.resume(throwing: NetError("cancelled")) }
                default: break
                }
            }
            start(queue: .global(qos: .utility))
        }
    }

    func write(_ text: String) async throws { try await write(Data(text.utf8)) }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            send(content: data, completion: .contentProcessed { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            })
        }
    }

    /// nil at the end of the stream.
    func read() async throws -> Data? {
        try await withCheckedThrowingContinuation { c in
            receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, done, error in
                if let data, !data.isEmpty { c.resume(returning: data) }
                else if let error { c.resume(throwing: error) }
                else if done { c.resume(returning: nil) }
                else { c.resume(returning: Data()) }
            }
        }
    }
}

/// Network access pinned to one interface, whatever the Mac's default is.
struct BoundClient: Sendable {
    let interface: NWInterface

    func connection(_ host: String, tls: Bool, port: UInt16? = nil) -> NWConnection {
        let parameters: NWParameters = tls ? .tls : .tcp
        parameters.requiredInterface = interface
        parameters.preferNoProxies = true
        return NWConnection(host: NWEndpoint.Host(host), port: .init(integerLiteral: port ?? (tls ? 443 : 80)), using: parameters)
    }

    struct Response: Sendable {
        var status: Int
        /// Where a redirect leads.
        var location: String?
        var setCookies: [String]
        var body: Data
        /// From sending the request to the last byte.
        var seconds: Double
    }

    func get(_ host: String, _ path: String, tls: Bool = true, headers: String = "", timeout: Double) async throws -> Response {
        try await request("GET \(path)", host, headers.isEmpty ? "" : headers + "\r\n\r\n", tls: tls, timeout: timeout)
    }

    private func request(_ line: String, _ host: String, _ rest: String, tls: Bool, port: UInt16? = nil, timeout: Double) async throws -> Response {
        let connection = connection(host, tls: tls, port: port)
        let authority = port.map { "\(host):\($0)" } ?? host
        defer { connection.cancel() }
        return try await limited(timeout, connection) {
            try await connection.open()
            let start = ContinuousClock.now
            // HTTP/1.0 keeps the reply free of chunked encoding.
            try await connection.write("\(line) HTTP/1.0\r\nHost: \(authority)\r\nUser-Agent: Mozilla/5.0\r\nAccept: */*\r\nConnection: close\r\n" + (rest.isEmpty ? "\r\n" : rest))
            var data = Data(), headerEnd: Data.Index?, length: Int?, status = 0, location: String?
            var cookies: [String] = []
            while true {
                if headerEnd == nil, let range = data.range(of: Data("\r\n\r\n".utf8)) {
                    headerEnd = range.upperBound
                    let lines = String(decoding: data[..<range.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                    cookies = lines.filter { $0.lowercased().hasPrefix("set-cookie:") }.map { $0.dropFirst(11).trimmingCharacters(in: .whitespaces) }
                    location = lines.first { $0.lowercased().hasPrefix("location:") }.map { $0.dropFirst(9).trimmingCharacters(in: .whitespaces) }
                    status = lines.first?.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
                    length = lines.first { $0.lowercased().hasPrefix("content-length:") }
                        .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }
                }
                if let headerEnd, let length, data.count - headerEnd >= length { break }
                guard let chunk = try await connection.read() else { break }
                data.append(chunk)
                guard data.count <= 4_000_000 else { throw NetError("reply too large") }
            }
            guard let headerEnd else { throw NetError("no reply") }
            let body = Data(data[headerEnd...])
            if let length, body.count < length { throw NetError("cut off") }
            return Response(status: status, location: location, setCookies: cookies, body: body, seconds: (ContinuousClock.now - start).seconds)
        }
    }

    private func send(_ request: URLRequest, timeout: Double) async throws -> Response {
        guard let url = request.url, let host = url.host() else { throw NetError("missing portal host") }
        let path = url.path(percentEncoded: true) + (url.query(percentEncoded: true).map { "?" + $0 } ?? "")
        var rest = (request.allHTTPHeaderFields ?? [:]).map { "\($0): \($1)\r\n" }.joined()
        if let body = request.httpBody {
            rest += "Content-Length: \(body.count)\r\n\r\n" + String(decoding: body, as: UTF8.self)
        } else { rest += "\r\n" }
        return try await self.request("\(request.httpMethod ?? "GET") \(path)", host, rest, tls: url.scheme == "https",
                                      port: url.port.flatMap(UInt16.init(exactly:)), timeout: timeout)
    }

    func feed(_ address: String) async -> Data? {
        guard let url = URL(string: address), let response = try? await send(URLRequest(url: url), timeout: 4), response.status == 200 else { return nil }
        return response.body
    }

    /// Keep cookies for just this login, and never leave the original portal.
    func acceptTerms(on network: TrainPortal, stillConnected: @Sendable () async -> Bool) async -> Bool {
        guard let origin = network.loginPage else { return false }
        var cookies: [String: String] = [:], page = Data()
        func withCookies(_ request: URLRequest) -> URLRequest {
            var request = request
            if !cookies.isEmpty {
                request.setValue(cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
            }
            return request
        }
        if var url = network.preparation {
            for _ in 0..<4 {
                guard await stillConnected(), let response = try? await send(withCookies(URLRequest(url: url)), timeout: 5) else { return false }
                for header in response.setCookies {
                    for cookie in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url) {
                        cookies[cookie.name] = cookie.value
                    }
                }
                if response.status == 200 { page = response.body; break }
                guard (300..<400).contains(response.status), let location = response.location,
                      let next = URL(string: location, relativeTo: url)?.absoluteURL, next.host() == origin.host(),
                      next.scheme == origin.scheme, next.port == origin.port, next.user() == nil else { return false }
                url = next
            }
            guard !page.isEmpty else { return false }
        }
        guard let request = network.loginRequest(page: page, cookies: cookies), await stillConnected(),
              let reply = try? await send(withCookies(request), timeout: 15) else { return false }
        return (200..<400).contains(reply.status)
    }

    enum Reach: Sendable { case online, login, offline }

    func reach() async -> Reach {
        guard let r = try? await get("captive.apple.com", "/hotspot-detect.html", tls: false, timeout: 4) else { return .offline }
        return String(decoding: r.body, as: UTF8.self).contains("Success") ? .online : .login
    }

    /// Deutsche Bahn's login page. There are two kinds, and an ICE can have either.
    struct Portal: Sendable {
        var host: String
        /// Whether this Mac has accepted the terms.
        var isLoggedIn: Bool
        /// The page is a plain form. The other kind answers with JSON.
        var isForm = false
    }

    /// nil when this Wi-Fi isn't Deutsche Bahn's. The names only exist inside the trains.
    func portal(first known: String?, knownNetwork: Bool = false) async -> Portal? {
        for host in [known].compactMap({ $0 }) + ["login.wifionice.de", "wifi.bahn.de"].filter({ $0 != known }) {
            guard let r = try? await get(host, "/cna/wifi/user_info", timeout: 5) else { continue }
            if r.status == 200, let json = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any],
               let result = json["result"] as? [String: Any], let state = result["authenticated"] {
                return Portal(host: host, isLoggedIn: "\(state)" == "1")
            }
            // A public landing page alone must never turn on train mode.
            guard knownNetwork || String(decoding: r.body, as: UTF8.self).contains("auth_register_online") else { continue }
            // The form doesn't say whether we're through, but the internet does.
            let state = await reach()
            guard state != .offline else { continue }
            return Portal(host: host, isLoggedIn: state == .online, isForm: true)
        }
        return nil
    }

    /// Sends what the button on the login page sends.
    func acceptTerms(of portal: Portal) async -> Bool {
        if portal.isForm { return await submitForm(portal.host) }
        let rest = "Content-Type: application/json\r\nContent-Length: 2\r\nX-Csrf-Token: csrf\r\nX-Requested-With: XMLHttpRequest\r\n\r\n{}"
        let r = try? await request("POST /cna/logon", portal.host, rest, tls: true, timeout: 15)
        return r?.status == 200
    }

    private func submitForm(_ host: String) async -> Bool {
        let page = Data("http://captive.apple.com/hotspot-detect.html".utf8).base64EncodedString().replacing("=", with: "%3D")
        let form = "enc_url=\(page)&tncs=true"
        let rest = "Content-Type: application/x-www-form-urlencoded\r\nContent-Length: \(form.utf8.count)\r\nOrigin: https://\(host)\r\n\r\n\(form)"
        var reply = try? await request("POST /auth_register_online", host, rest, tls: true, timeout: 15)
        // Goes where the browser would, as long as that's still the login page.
        for _ in 0..<4 {
            guard let next = reply?.location.flatMap({ URL(string: $0, relativeTo: URL(string: "https://\(host)/")) }), next.host() == host else { break }
            reply = try? await get(host, next.path(percentEncoded: true) + (next.query(percentEncoded: true).map { "?" + $0 } ?? ""), timeout: 10)
        }
        return (200..<400).contains(reply?.status ?? 0)
    }

    /// Whose network this link reaches the internet through.
    func provider() async -> String? {
        guard let r = try? await get("speed.cloudflare.com", "/meta", headers: "Referer: https://speed.cloudflare.com/", timeout: 8), r.status == 200,
              let json = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any],
              let name = json["asOrganization"] as? String, !name.isEmpty else { return nil }
        return name
    }

    func measureKbps(bytes: Int) async -> Double? {
        guard let r = try? await get("speed.cloudflare.com", "/__down?bytes=\(bytes)", timeout: 12), r.status == 200 else { return nil }
        return Double(r.body.count) * 8 / 1000 / r.seconds
    }
}

extension BoundClient {
    /// What the iPhone app says. Ends when it isn't there or goes quiet.
    func phoneReports() -> AsyncStream<PhoneReport> {
        AsyncStream { continuation in
            let connection = connection(PhoneReport.phone, tls: false, port: PhoneReport.port)
            let task = Task {
                defer { continuation.finish() }
                guard (try? await limited(5, connection, { try await connection.open() })) != nil else { return }
                var buffer = LineBuffer()
                while let data = try? await limited(10, connection, { try await connection.read() }) {
                    for line in buffer.add(data) {
                        if let report = try? JSONDecoder().decode(PhoneReport.self, from: line) { continuation.yield(report) }
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                connection.cancel()
            }
        }
    }
}

/// Keeps one TLS connection open and sends a tiny request over it. The reply has to come
/// from the real server, so neither a login page nor the train's router can fake it.
actor Prober {
    private let client: BoundClient
    private var open: (connection: NWConnection, host: String)?
    /// Two companies, so an outage at one of them doesn't look like being offline.
    private static let hosts = ["cp.cloudflare.com", "www.gstatic.com"]

    init(_ client: BoundClient) { self.client = client }

    func stop() {
        open?.connection.cancel()
        open = nil
    }

    /// Milliseconds, or nil when neither server answered.
    func probe() async -> Double? {
        if let open {
            if let rtt = try? await Self.ask(open.connection, open.host) { return rtt }
            stop()
        }
        // Either the link is gone or just this connection. Ask both servers at once to find out.
        let client = client
        return await withTaskGroup(of: (NWConnection, String, Double)?.self) { group in
            for host in Self.hosts {
                group.addTask {
                    let connection = client.connection(host, tls: true)
                    do {
                        try await limited(4, connection) { try await connection.open() }
                        return (connection, host, try await Self.ask(connection, host))
                    } catch {
                        connection.cancel()
                        return nil
                    }
                }
            }
            var result: Double?
            for await answer in group {
                guard let answer else { continue }
                if result == nil {
                    result = answer.2
                    open = (answer.0, answer.1)
                } else { answer.0.cancel() }
            }
            return result
        }
    }

    private static func ask(_ connection: NWConnection, _ host: String) async throws -> Double {
        try await limited(2.5, connection) {
            let start = ContinuousClock.now
            try await connection.write("HEAD /generate_204 HTTP/1.1\r\nHost: \(host)\r\n\r\n")
            var data = Data()
            while data.range(of: Data("\r\n\r\n".utf8)) == nil {
                guard let chunk = try await connection.read() else { throw NetError("closed") }
                data.append(chunk)
            }
            return (ContinuousClock.now - start).seconds * 1000
        }
    }
}

extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
