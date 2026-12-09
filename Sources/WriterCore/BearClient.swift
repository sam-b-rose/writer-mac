import Foundation

public struct BearError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct BearRemotePost {
    public let json: [String: Any]

    public var uid: String? { string("uid") }
    var lastModified: String? { string("last_modified") }
    var url: String? { string("url") }
    var token: String? { string("token") }
    var isDraft: Bool { (json["publish"] as? Bool).map { !$0 } ?? (token != nil) }
    var status: BearStatus { json["is_page"] as? Bool == true ? .page : isDraft ? .draft : .published }

    func string(_ key: String) -> String? {
        if let text = json[key] as? String { return text }
        return (json[key] as? Int).map(String.init)
    }

    var post: BearPost {
        var fields: [String: String] = [:]
        for key in ["title"] + BearPost.textKeys {
            if let value = string(key), !value.isEmpty { fields[key] = value }
        }
        fields[BearPost.uidKey] = uid
        if let slug = string("slug"), !slug.isEmpty { fields["link"] = slug }
        if let date = string("published_date"), !date.isEmpty { fields["published_date"] = BearDate.local(date) }
        let tags = (json["tags"] as? [String])?.joined(separator: ", ") ?? string("tags") ?? ""
        if !tags.isEmpty, tags != "[]" { fields["tags"] = tags }
        for key in ["is_page", "discoverable"] {
            if let value = json[key] as? Bool { fields[key] = value ? "true" : "false" }
        }
        return BearPost(fields: fields, body: (string("content") ?? "").replacingOccurrences(of: "\r\n", with: "\n"))
    }
}

public struct BearClient {
    public typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)

    let base: URL
    let key: String
    let transport: Transport

    public init(subdomain: String, key: String, transport: @escaping Transport = BearClient.network) {
        base = URL(string: "https://bearblog.dev/\(subdomain)/api/v1/")!
        self.key = key
        self.transport = transport
    }

    public static func network(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw BearError("No response from Bear Blog") }
        return (data, response)
    }

    func send(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: path, relativeTo: base)!)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("BearWriter/0.1", forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        for attempt in 1... {
            let (data, response) = try await transport(request)
            if response.statusCode == 429, attempt < 4 {
                let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 30
                try await Task.sleep(nanoseconds: UInt64(min(max(wait, 0), 120) * 1_000_000_000))
                continue
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            guard (200..<300).contains(response.statusCode) else {
                throw BearError(json["error"] as? String ?? "Bear Blog returned status \(response.statusCode)")
            }
            return json
        }
        throw BearError("Bear Blog is rate limiting requests")
    }

    public func list() async throws -> [BearRemotePost] {
        var posts: [BearRemotePost] = []
        var page: Int? = 1
        while let current = page {
            let json = try await send("GET", "post/?page=\(current)")
            guard let items = json["posts"] as? [[String: Any]] else { throw BearError("Unexpected response from Bear Blog") }
            posts += items.map(BearRemotePost.init)
            page = json["next_page"] is NSNull || json["next_page"] == nil || items.isEmpty ? nil : current + 1
        }
        return posts
    }

    func post(_ method: String, _ uid: String?, body: [String: Any]? = nil) async throws -> BearRemotePost {
        let json = try await send(method, uid.map { "post/\($0)/" } ?? "post/", body: body)
        return BearRemotePost(json: json["post"] as? [String: Any] ?? json)
    }

    func delete(_ uid: String) async throws {
        _ = try await send("DELETE", "post/\(uid)/")
    }
}
