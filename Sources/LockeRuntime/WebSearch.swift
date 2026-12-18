import Foundation
import LockeCore

public struct WebSearch: Sendable {
    private struct Query: Encodable {
        let query: String
        let numResults = 5
        let contents = ["text": ["maxCharacters": 700]]
    }
    private struct Results: Decodable {
        struct Item: Decodable { let title: String?; let url: String; let text: String? }
        let results: [Item]
    }

    public init() {}

    public func search(_ text: String, key: String) async throws -> String {
        guard !key.isEmpty else { throw LockeError.invalid("Add an Exa key to search the web.") }
        var request = URLRequest(url: URL(string: "https://api.exa.ai/search")!, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.httpBody = try JSONEncoder().encode(Query(query: text))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw LockeError.invalid("Exa could not run that search. Check your key and account balance.")
        }
        return try Self.excerpts(data)
    }

    static func excerpts(_ data: Data) throws -> String {
        let result = try JSONDecoder().decode(Results.self, from: data)
        let sources = result.results.prefix(5).compactMap { item -> String? in
            guard let url = URL(string: item.url), ["https","http"].contains(url.scheme), url.host != nil,
                  item.url.count <= 400 else { return nil }
            return "\(item.title?.prefix(90) ?? "Source")\n\(item.url)\n\(item.text?.prefix(620) ?? "")"
        }
        guard !sources.isEmpty else { throw LockeError.invalid("No usable sources found. Try different search terms.") }
        return sources.joined(separator: "\n\n")
    }
}
