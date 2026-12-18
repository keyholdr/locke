import Foundation
import LockeCore

/// The endpoint is stored with the conversation. Credentials stay in Keychain.
public struct Gateway: Sendable {
    public let model: Model
    public let account: String

    public init(address: String, identifier: String) throws {
        let name = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.contains("\\"), !address.contains(where: \.isWhitespace),
              var url = URLComponents(string: address), let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, (1...65535).contains(url.port ?? 443),
              !url.path.contains(where: \.isWhitespace),
              !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw LockeError.invalid("Enter a base URL without credentials, a query or a fragment.")
        }
        let loopback = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        guard scheme == "https" || (scheme == "http" && loopback) else {
            throw LockeError.invalid("Use HTTPS for a remote gateway. HTTP is available on localhost.")
        }
        guard !name.isEmpty, !name.contains(where: \.isNewline) else {
            throw LockeError.invalid("Enter the model ID from your gateway.")
        }
        url.scheme = scheme
        url.host = host
        if (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80) { url.port = nil }
        var path = url.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/chat/completions") { path.removeLast("/chat/completions".count) }
        url.percentEncodedPath = path.isEmpty ? "/v1" : path
        guard let base = url.url?.absoluteString else { throw LockeError.invalid("Check your gateway URL.") }
        model = Model(.gateway, name, baseURL: base)
        account = "Gateway:" + base
    }

    init(_ model: Model) throws {
        try self.init(address: model.baseURL ?? "", identifier: model.identifier)
        guard model == self.model else { throw LockeError.invalid("Please save the gateway settings again.") }
    }
}
