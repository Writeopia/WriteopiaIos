import AuthenticationServices
import CryptoKit
import Foundation
import Security

/// The nonce of one Sign in with Apple request: its SHA-256 goes to Apple in the request, which
/// puts it in the identity token; the raw value goes to the backend, which checks the two match,
/// so a token can't be replayed from another sign-in.
struct AppleSignInNonce: Equatable {
    let raw: String

    init(raw: String = Self.randomString()) {
        self.raw = raw
    }

    /// Lowercase hex of SHA-256(raw), as the backend compares it.
    var hashed: String {
        SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 32 random bytes, base64url encoded.
    static func randomString() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// What the backend needs of an `ASAuthorizationAppleIDCredential`.
struct AppleCredential: Equatable {
    let identityToken: String
    let authorizationCode: String
    /// "Ana Silva": Apple shares the name only on the first authorization of the app.
    let name: String?

    init(identityToken: String, authorizationCode: String, name: String?) {
        self.identityToken = identityToken
        self.authorizationCode = authorizationCode
        self.name = name
    }

    /// Nil when Apple left out the token or the code, which it never should.
    init?(_ credential: ASAuthorizationAppleIDCredential) {
        guard let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
              let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) })
        else { return nil }

        self.init(identityToken: token, authorizationCode: code, name: Self.displayName(credential.fullName))
    }

    static func displayName(_ components: PersonNameComponents?) -> String? {
        guard let components else { return nil }
        let name = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

/// Sign in with Apple through the browser, for the Mac app published outside the App Store:
/// Apple gives no Developer ID provisioning profile to an app with the Sign in with Apple
/// capability, so that build has no `ASAuthorizationController`. It uses Apple's web flow like
/// the Compose apps (Writeopia's `AppleOAuthConfig`): the Services ID of the apps, whose only
/// Return URL is the auth service's relay. Apple posts its answer there, and the relay sends it on
/// to `io.writeopia.auth:/apple`, which `ASWebAuthenticationSession` catches without registering
/// it in the Info.plist. The backend accepts the Services ID's tokens on `/api/auth/login/apple`.
enum AppleWebSignInConfig {
    static let servicesID = "io.writeopia.apps"
    static let redirectURI = "https://writeopia.io/api/auth/login/apple/callback"
    static let authorizeURL = URL(string: "https://appleid.apple.com/auth/authorize")!
    static let callbackScheme = "io.writeopia.auth"
    /// What Apple sends when the user closes its page.
    static let userCancelled = "user_cancelled_authorize"
}

enum AppleWebSignInError: Error, Equatable {
    /// The user closed Apple's page; nothing to report.
    case cancelled
    case failed(String)
}

/// One attempt of Apple's web flow: the page to open, and the reading of the relay's answer. The
/// state is `a.<random>`: `a` names the `io.writeopia.auth:/apple` link to the relay, which reads
/// nothing else. The nonce stays here and only its SHA-256 goes to Apple.
struct AppleWebAuthorization {
    let nonce: AppleSignInNonce
    let state: String

    init(nonce: AppleSignInNonce = AppleSignInNonce(), random: String = AppleSignInNonce.randomString()) {
        self.nonce = nonce
        self.state = "a.\(random)"
    }

    var url: URL {
        var components = URLComponents(url: AppleWebSignInConfig.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: AppleWebSignInConfig.servicesID),
            URLQueryItem(name: "redirect_uri", value: AppleWebSignInConfig.redirectURI),
            URLQueryItem(name: "response_type", value: "code id_token"),
            URLQueryItem(name: "response_mode", value: "form_post"),
            URLQueryItem(name: "scope", value: "name email"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce.hashed),
        ]
        return components.url!
    }

    /// Apple's answer in the relay's redirect: `state`, then `error`, or `code`, `id_token` and,
    /// on the first authorization only, `name`.
    func credential(from callback: URL) throws -> AppleCredential {
        let values = Self.query(of: callback)

        guard values["state"] == state else { throw AppleWebSignInError.failed("Apple's answer is for another sign-in") }
        if let error = values["error"] {
            throw error == AppleWebSignInConfig.userCancelled ? AppleWebSignInError.cancelled : AppleWebSignInError.failed(error)
        }
        guard let code = values["code"], !code.isEmpty, let token = values["id_token"], !token.isEmpty else {
            throw AppleWebSignInError.failed("Apple's answer has no code or identity token")
        }
        let name = values["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AppleCredential(identityToken: token, authorizationCode: code, name: name?.isEmpty == false ? name : nil)
    }

    /// The query as the relay writes it, a form encoding: `+` is a space. `URLComponents` would
    /// keep the `+`, so a name like "Ana Silva" is decoded by hand.
    static func query(of url: URL) -> [String: String] {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery else { return [:] }
        var values: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func decode(_ text: Substring) -> String? {
                text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            }
            guard let key = parts.first.flatMap(decode) else { continue }
            values[key] = parts.count > 1 ? decode(parts[1]) ?? "" : ""
        }
        return values
    }
}
