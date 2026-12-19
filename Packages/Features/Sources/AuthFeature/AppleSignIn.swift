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
