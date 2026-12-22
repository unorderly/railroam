import Network
import SwiftUI
import WebKit

/// A Wi-Fi's login page, loaded over that Wi-Fi. A browser would use the iPhone and never see the page.
struct LoginView: View {
    let client: BoundClient
    let url: URL
    /// The Wi-Fi has let us through.
    let done: () -> Void
    @State private var page: WebPage?
    @State private var problem: String?

    var body: some View {
        Group {
            if let page { WebView(page) } else if let problem {
                ContentUnavailableView("Couldn't Open the Login Page", systemImage: "wifi.exclamationmark", description: Text(problem))
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            do {
                let tunnel = try Tunnel(through: client)
                defer { tunnel.stop() }
                var configuration = WebPage.Configuration()
                configuration.websiteDataStore = .nonPersistent()
                configuration.websiteDataStore.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: try await tunnel.start())]
                let page = WebPage(configuration: configuration)
                page.load(URLRequest(url: url))
                self.page = page
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(2))
                    if await client.reach() == .online { return done() }
                }
            } catch is CancellationError {} catch { problem = "\(error)" }
        }
    }
}

/// A proxy on this Mac that passes everything on over one connection, because a web page can't be
/// tied to one itself. Only runs while the login page is open.
final class Tunnel: Sendable {
    private let listener: NWListener

    init(through client: BoundClient) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { inner in Task { await Self.serve(inner, client) } }
    }

    func start() async throws -> NWEndpoint {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once() { c.resume() }
                case .failed(let error): if once() { c.resume(throwing: error) }
                case .cancelled: if once() { c.resume(throwing: CancellationError()) }
                default: break
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
        }
        guard let port = listener.port else { throw NetError("no port") }
        return .hostPort(host: .ipv4(.loopback), port: port)
    }

    func stop() { listener.cancel() }

    private static func serve(_ inner: NWConnection, _ client: BoundClient) async {
        defer { inner.cancel() }
        do {
            try await inner.open()
            var data = Data()
            while data.range(of: Data("\r\n\r\n".utf8)) == nil {
                guard data.count < 16_384, let chunk = try await inner.read() else { return }
                data.append(chunk)
            }
            // "CONNECT wifi.bahn.de:443 HTTP/1.1"
            let words = String(decoding: data, as: UTF8.self).prefix { $0 != "\r\n" }.split(separator: " ")
            guard words.count > 1, words[0] == "CONNECT", let colon = words[1].lastIndex(of: ":"), let port = UInt16(words[1][colon...].dropFirst()) else {
                return try await inner.write("HTTP/1.1 405 Method Not Allowed\r\n\r\n")
            }
            #if DEBUG
            print("tunnel", words[1], "over", client.interface.name)
            #endif
            let outer = client.connection(String(words[1][..<colon]), tls: false, port: port)
            defer { outer.cancel() }
            do { try await limited(10, outer) { try await outer.open() } } catch {
                return try await inner.write("HTTP/1.1 502 Bad Gateway\r\n\r\n")
            }
            try await inner.write("HTTP/1.1 200 Connection Established\r\n\r\n")
            await withTaskGroup { group in
                for (from, to) in [(inner, outer), (outer, inner)] {
                    group.addTask { while let data = try? await from.read(), (try? await to.write(data)) != nil {} }
                }
                // Either side hanging up ends it for both.
                await group.next()
                inner.cancel()
                outer.cancel()
            }
        } catch {}
    }
}
