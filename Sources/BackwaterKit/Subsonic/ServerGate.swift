import Foundation
import Synchronization

/// A header that a gate in front of the server asks for, for example the service token of Cloudflare Access.
public struct ServerHeader: Codable, Hashable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// Gives every request to a server the headers of its gate. They go to the address they were given for and to no other.
public enum ServerGate {
    private static let known = Mutex<[String: [ServerHeader]]>([:])

    public static func set(_ headers: [ServerHeader], for url: URL?) {
        guard let place = place(of: url) else { return }
        known.withLock { $0[place] = headers.isEmpty ? nil : headers }
    }

    public static func headers(for url: URL?) -> [ServerHeader] {
        guard let place = place(of: url) else { return [] }
        return known.withLock { $0[place] ?? [] }
    }

    public static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        for header in headers(for: url) { request.setValue(header.value, forHTTPHeaderField: header.name) }
        return request
    }

    /// The system repeats every header at the new address, so those of the gate are taken away unless it is the same server.
    public static func redirected(_ request: URLRequest, from old: URL?) -> URLRequest {
        guard let old, let new = request.url, !isSameServer(old, new) else { return request }
        var request = request
        for header in headers(for: old) { request.setValue(nil, forHTTPHeaderField: header.name) }
        for header in headers(for: new) { request.setValue(header.value, forHTTPHeaderField: header.name) }
        return request
    }

    /// Many servers send plain addresses on to the secure ones.
    private static func isSameServer(_ old: URL, _ new: URL) -> Bool {
        place(of: old) == place(of: new)
            || old.host()?.lowercased() == new.host()?.lowercased() && old.scheme == "http" && new.scheme == "https" && port(of: old) == 80 && port(of: new) == 443
    }

    private static func port(of url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }

    private static func place(of url: URL?) -> String? {
        guard let url, let host = url.host() else { return nil }
        return "\(host.lowercased()):\(port(of: url))"
    }
}

/// Follows redirects for a session without taking the headers of the gate along.
/// The system does not ask in background sessions, which only fetch from an address that has just answered.
public final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? {
        ServerGate.redirected(request, from: response.url)
    }
}

extension URLSession {
    /// For short questions to the server.
    public static let server = URLSession(configuration: .default, delegate: RedirectGuard(), delegateQueue: nil)
}
