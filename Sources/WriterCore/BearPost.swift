import Foundation

public enum BearStatus {
    case draft, published, page

    public var folder: String {
        switch self {
        case .draft: return "Drafts"
        case .published: return "Published"
        case .page: return "Pages"
        }
    }
}

public struct BearPost: Equatable {
    static let uidKey = "bear_uid"
    static let textKeys = ["alias", "canonical_url", "lang", "meta_description", "meta_image", "class_name"]
    static let headerKeys = ["title", "link", "alias", "canonical_url", "lang", "published_date", "is_page",
                             "meta_description", "meta_image", "tags", "discoverable", "class_name", uidKey]

    public var fields: [String: String]
    public var body: String

    public init(fields: [String: String] = [:], body: String = "") {
        self.fields = fields
        self.body = body
    }

    public init(text: String) {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = text.components(separatedBy: "\n")
        var fields: [String: String] = [:]
        if let end = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "___" }), end > 0,
           lines[..<end].allSatisfy({ $0.range(of: "^[a-z_]+:", options: .regularExpression) != nil }) {
            for line in lines[..<end] {
                let colon = line.firstIndex(of: ":")!
                fields[String(line[..<colon])] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
            lines = Array(lines[(end + 1)...].drop { $0.isEmpty })
        }
        self.init(fields: fields, body: lines.joined(separator: "\n"))
    }

    public var uid: String? { fields[Self.uidKey].flatMap { $0.isEmpty ? nil : $0 } }

    public var text: String {
        guard !fields.isEmpty else { return body }
        let known = Self.headerKeys.filter { fields[$0] != nil }
        let extra = fields.keys.filter { !Self.headerKeys.contains($0) }.sorted()
        return (known + extra).map { "\($0): \(fields[$0]!)\n" }.joined() + "___\n\n" + body
    }

    func payload(title: String, publish: Bool) -> [String: Any] {
        var payload: [String: Any] = ["title": title, "content": body, "publish": publish]
        for key in Self.textKeys { payload[key] = fields[key] }
        if let link = fields["link"], !link.isEmpty { payload["slug"] = link }
        if let date = fields["published_date"], !date.isEmpty { payload["published_date"] = BearDate.remote(date) }
        if let tags = fields["tags"] {
            payload["tags"] = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        for key in ["is_page", "discoverable"] {
            if let value = fields[key]?.lowercased(), !value.isEmpty { payload[key] = value == "true" }
        }
        return payload
    }
}

enum BearDate {
    static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    static func parse(_ local: String) -> Date? {
        ["yyyy-MM-dd HH:mm", "yyyy-MM-dd"].lazy.compactMap { formatter($0).date(from: local) }.first
    }

    static func remote(_ local: String) -> String {
        guard let date = parse(local) else { return local }
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        return iso.string(from: date)
    }

    static func local(_ remote: String) -> String {
        let trimmed = remote.replacingOccurrences(of: "\\.\\d+", with: "", options: .regularExpression)
            .replacingOccurrences(of: " ", with: "T")
        guard let date = ISO8601DateFormatter().date(from: trimmed) else { return remote }
        return formatter("yyyy-MM-dd HH:mm").string(from: date)
    }
}
