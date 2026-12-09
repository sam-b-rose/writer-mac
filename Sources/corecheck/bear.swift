import Foundation
import WriterCore

final class FakeBlog {
    var posts: [String: [String: Any]] = [:]
    var version = 0

    func store(_ uid: String, _ fields: [String: Any]) {
        version += 1
        var post = posts[uid] ?? ["uid": uid, "url": "https://me.bearblog.dev/\(uid)/"]
        post.merge(fields) { $1 }
        post["last_modified"] = "v\(version)"
        posts[uid] = post
    }

    func transport(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let parts = request.url!.path.split(separator: "/")
        let uid = parts.last == "post" ? nil : String(parts.last!)
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var json: [String: Any] = [:]
        switch request.httpMethod! {
        case "POST":
            store("new\(version)", body)
            json = posts["new\(version - 1)"]!
        case "PATCH":
            store(uid!, body)
            json = posts[uid!]!
        case "DELETE":
            posts[uid!] = nil
        default:
            json = uid.map { posts[$0]! } ?? ["posts": Array(posts.values), "next_page": NSNull()]
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (try JSONSerialization.data(withJSONObject: json), response)
    }
}

@MainActor
func checkBear() async throws {
    let parsed = BearPost(text: "title: Hi: there\ntags: a, b\n___\n\nBody\n")
    check(parsed.fields["title"] == "Hi: there" && parsed.body == "Body\n", "bear header \(parsed)")
    check(BearPost(text: parsed.text) == parsed, "bear header round trip")
    check(BearPost(text: "Intro\n___\n").fields.isEmpty, "rule is not a header")
    check(MarkdownRenderer.html("title: Hi\n___\n\nBody\n") == "<p>Body</p>\n", "render hides bear header")

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let blog = FakeBlog()
    blog.store("abc", ["title": "Remote", "content": "one", "publish": true, "tags": ["x"]])
    let sync = BearSync(client: BearClient(subdomain: "me", key: "k", transport: blog.transport), root: root)

    let first = try await sync.pull()
    let file = root.appendingPathComponent("Published/Remote.md")
    check(first.changes.map(\.new.path) == [file.path], "pull writes \(first.changes)")
    let again = try await sync.pull()
    check(again.changes.isEmpty && again.conflicts.isEmpty, "pull is idempotent")

    let edited = try String(contentsOf: file, encoding: .utf8) + " local"
    try edited.write(to: file, atomically: true, encoding: .utf8)
    blog.store("abc", ["content": "two"])
    let conflicted = try await sync.pull()
    let kept = try String(contentsOf: file, encoding: .utf8)
    check(conflicted.conflicts == ["Remote"] && kept == edited, "pull keeps local edits")
    do {
        _ = try await sync.push(file, publish: true)
        check(false, "push detects remote change")
    } catch is BearConflict {}
    _ = try await sync.push(file, publish: true, overwrite: true)
    check(blog.posts["abc"]?["content"] as? String == "one local", "push overwrites \(blog.posts)")

    let draft = root.appendingPathComponent("New idea.md")
    try "Words".write(to: draft, atomically: true, encoding: .utf8)
    let created = try await sync.push(draft, publish: false)
    check(created.new.path == root.appendingPathComponent("Drafts/New idea.md").path, "draft moves \(created.new.path)")
    let uid = BearPost(text: try String(contentsOf: created.new, encoding: .utf8)).uid
    check(uid != nil && blog.posts[uid!]?["title"] as? String == "New idea", "create sends title")
    let settled = try await sync.pull()
    check(settled.conflicts.isEmpty, "no conflict after push \(settled.conflicts)")
    try await sync.delete(created.new)
    check(blog.posts[uid!] == nil, "delete removes remote")

    let dated = root.appendingPathComponent("sorting")
    try FileManager.default.createDirectory(at: dated, withIntermediateDirectories: true)
    for (name, date) in [("a", "2026-02-01"), ("b", "2026-01-01 10:00"), ("c", "2026-03-01")] {
        try "published_date: \(date)\n___\n".write(to: dated.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
    }
    let order = { (sort: LibrarySort, reversed: Bool) in LibraryIndex().scan(dated, sort: sort, reversed: reversed).children.map(\.title) }
    check(order(.modified, false) == ["c", "a", "b"], "newest first \(order(.modified, false))")
    check(order(.name, true) == ["c", "b", "a"], "name descending \(order(.name, true))")
}
