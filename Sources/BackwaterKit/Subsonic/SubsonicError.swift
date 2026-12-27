import Foundation

public enum SubsonicError: Error, Equatable, Sendable {
    case invalidServerURL
    case unreachable(String)
    case http(Int)
    case notSubsonic
    case wrongCredentials
    case notAuthorized
    case notFound
    case server(code: Int, message: String)

    init(code: Int, message: String) {
        switch code {
        case 40, 41, 44: self = .wrongCredentials
        case 50: self = .notAuthorized
        case 70: self = .notFound
        default: self = .server(code: code, message: message)
        }
    }

    public var isConnectivity: Bool {
        if case .unreachable = self { return true }
        return false
    }
}

extension SubsonicError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            String(localized: "The server address is not valid.")
        case .unreachable(let reason):
            String(localized: "The server cannot be reached. \(reason)")
        case .http(let status):
            String(localized: "The server answered with HTTP \(status).")
        case .notSubsonic:
            String(localized: "This address does not answer like a Navidrome server. If a sign-in page stands in front of it, add a proxy header.")
        case .wrongCredentials:
            String(localized: "Wrong username or password.")
        case .notAuthorized:
            String(localized: "This account is not allowed to do that.")
        case .notFound:
            String(localized: "The item no longer exists on the server.")
        case .server(_, let message):
            message
        }
    }
}
