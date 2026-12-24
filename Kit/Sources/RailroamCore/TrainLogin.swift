import Foundation

extension TrainPortal {
    /// Deutsche Bahn has its own discovery, even when macOS hides the network name.
    public var usesDBLogin: Bool { self == .ice || self == .regional }

    public var loginPage: URL? {
        switch self {
        case .inoui: URL(string: "https://wifi.sncf/")
        case .normandie: URL(string: "https://wifi.normandie.fr/")
        case .cd: URL(string: "http://cdwifi.cz/portal/")
        case .eurostar: URL(string: "https://register.onboard.eurostar.com/en/connecttoweb")
        case .metronom: URL(string: base + "/de/")
        case .railnet: URL(string: base + "/")
        case .icomera: URL(string: "https://www.ombord.info/")
        default: nil
        }
    }

    /// The page or API to read before submitting. SNCF only needs a POST.
    public var preparation: URL? {
        switch self {
        case .cd: loginPage?.appending(path: "api/vehicle/gateway/user")
        case .icomera: loginPage?.appending(path: "api/jsonp/user/")
        case .railnet, .eurostar, .metronom: loginPage
        default: nil
        }
    }

    public func loginRequest(page: Data, cookies: [String: String]) -> URLRequest? {
        guard let origin = loginPage else { return nil }
        var request = URLRequest(url: origin)
        var body: String?
        var type = "application/json"
        switch self {
        case .inoui, .normandie:
            request.url = origin.appending(path: "router/api/connection/activate/auto")
            body = "{}"
        case .cd, .icomera:
            guard let state = object(page)?["authenticated"], "\(state)" == "0" else { return nil }
            if self == .cd {
                let user = origin.appending(path: "api/vehicle/gateway/user")
                request.url = user.appending(path: "authenticate").appending(queryItems: [
                    URLQueryItem(name: "category", value: "internet"),
                    URLQueryItem(name: "url", value: user.appending(path: "success").absoluteString),
                    URLQueryItem(name: "onerror", value: user.appending(path: "error").absoluteString),
                ])
            } else {
                request.url = origin.appending(path: "hotspot/hotspot.cgi").appending(queryItems: [
                    URLQueryItem(name: "method", value: "login"),
                    URLQueryItem(name: "url", value: origin.absoluteString + "?success=true"),
                    URLQueryItem(name: "onerror", value: origin.absoluteString + "?error=true"),
                ])
            }
        case .eurostar:
            guard let token = cookies["XSRF-TOKEN"]?.removingPercentEncoding, !token.isEmpty,
                  token.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
            request.url = URL(string: "/api/v1/auth/process", relativeTo: origin)?.absoluteURL
            request.setValue(token, forHTTPHeaderField: "X-XSRF-TOKEN")
            body = #"{"limited":false}"#
        case .metronom:
            guard String(decoding: page, as: UTF8.self).contains("user-offline"),
                  let token = cookies["csrf"]?.addingPercentEncoding(withAllowedCharacters: .alphanumerics), !token.isEmpty else { return nil }
            type = "application/x-www-form-urlencoded"
            body = "login=true&CSRFToken=\(token)"
        case .railnet:
            let html = String(decoding: page, as: UTF8.self)
            var fields: [String: String] = [:]
            for tag in html.matches(of: /(?i)<input\b[^>]*>/) {
                guard let name = tag.0.firstMatch(of: /(?i)\sname\s*=\s*["']([^"']+)["']/)?.1,
                      name == "_token" || name == "_ceid",
                      let value = tag.0.firstMatch(of: /(?i)\svalue\s*=\s*["']([^"']+)["']/)?.1 else { continue }
                fields[String(name)] = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
            }
            guard let token = fields["_token"], let id = fields["_ceid"] else { return nil }
            request.url = origin.appending(path: "connecttoweb")
            type = "application/x-www-form-urlencoded"
            body = "_token=\(token)&_ceid=\(id)&checkit=on&form_type=registration"
        default: return nil
        }
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Referer")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = Data(body.utf8)
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.setValue("\(origin.scheme!)://\(origin.host()!)", forHTTPHeaderField: "Origin")
        }
        return request
    }
}
