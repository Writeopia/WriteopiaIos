import Foundation

public enum APIConfig {
    static let defaultBaseURL = URL(string: "https://writeopia.io")!

    /// Override with the `WRITEOPIA_BASE_URL` environment variable (e.g. a local gateway).
    public static var baseURL: URL {
        baseURL(override: ProcessInfo.processInfo.environment["WRITEOPIA_BASE_URL"])
    }

    /// The backend at `override`, or the default one when it is missing or unreadable. The paths
    /// of the API start with `api/`, so an address ending in `/api` (the gateway's own address, as
    /// other tools take it) loses that ending: `https://writeopia.io/api` is `https://writeopia.io`.
    static func baseURL(override: String?) -> URL {
        guard var text = override?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return defaultBaseURL
        }
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased().hasSuffix("/api") { text.removeLast(4) }

        guard let url = URL(string: text), url.scheme != nil, url.host() != nil else { return defaultBaseURL }
        return url
    }
}
