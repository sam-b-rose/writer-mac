import CryptoKit
import Foundation

public struct BearChange: Equatable {
    public let old: URL?
    public let new: URL
}

public struct BearPullResult {
    public var changes: [BearChange] = []
    public var conflicts: [String] = []
    public var missing: [String] = []
}

public struct BearConflict: Error {}

@MainActor
public final class BearSync {
    struct Record: Codable {
        var lastModified: String?
        var digest: String
        var url: String?
    }

    let client: BearClient
    let root: URL
    let library: URL
    let flush: () -> Void
    let changed: (BearChange) -> Void

    public init(client: BearClient, root: URL, library: URL? = nil, flush: @escaping () -> Void = {}, changed: @escaping (BearChange) -> Void = { _ in }) {
        self.client = client
        self.root = root
        self.library = library ?? root
        self.flush = flush
        self.changed = changed
    }

    private var stateURL: URL { root.appendingPathComponent(".bearblog.json") }

    private var records: [String: Record] {
        get { (try? JSONDecoder().decode([String: Record].self, from: Data(contentsOf: stateURL))) ?? [:] }
        set { try? JSONEncoder().encode(newValue).write(to: stateURL, options: .atomic) }
    }

    private func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    private func localFiles() -> [String: URL] {
        var files: [String: URL] = [:]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let url = enumerator?.nextObject() as? URL {
            guard LibraryIndex.textExtensions.contains(url.pathExtension.lowercased()),
                  let uid = (try? read(url)).flatMap({ BearPost(text: $0).uid }) else { continue }
            files[uid] = url
        }
        return files
    }

    private func place(_ text: String, status: BearStatus, name: String, replacing old: URL?) throws -> URL {
        let manager = FileManager.default
        if let old, !old.standardizedFileURL.path.hasPrefix(library.standardizedFileURL.path + "/") {
            try text.write(to: old, atomically: true, encoding: .utf8)
            return old
        }
        let folder = root.appendingPathComponent(status.folder, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let pathExtension = old?.pathExtension ?? "md"
        var stem = name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
        stem = String(stem.drop { $0 == "." }.prefix(80))
        if stem.isEmpty { stem = "Untitled" }
        var target = folder.appendingPathComponent("\(stem).\(pathExtension)")
        var counter = 2
        while target.path != old?.path, manager.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(stem) \(counter).\(pathExtension)")
            counter += 1
        }
        try text.write(to: target, atomically: true, encoding: .utf8)
        if let old, old.path != target.path { try manager.removeItem(at: old) }
        return target
    }

    public func pull() async throws -> BearPullResult {
        var result = BearPullResult()
        try FileManager.default.createDirectory(at: root.appendingPathComponent(BearStatus.draft.folder), withIntermediateDirectories: true)
        let remote = try await client.list()
        for summary in remote {
            guard let uid = summary.uid else { continue }
            let known = records[uid]
            if let modified = summary.lastModified, known?.lastModified == modified, localFiles()[uid] != nil { continue }
            let full = try await client.post("GET", uid)
            flush()
            let local = localFiles()[uid]
            let post = full.post
            if let local {
                let current = try read(local)
                if current != post.text, digest(current) != records[uid]?.digest {
                    result.conflicts.append(local.deletingPathExtension().lastPathComponent)
                    continue
                }
            }
            let url = try place(post.text, status: full.status, name: local?.deletingPathExtension().lastPathComponent ?? post.fields["title"] ?? "", replacing: local)
            records[uid] = Record(lastModified: full.lastModified, digest: digest(post.text), url: address(full))
            let change = BearChange(old: local, new: url)
            changed(change)
            result.changes.append(change)
        }
        let present = Set(remote.compactMap(\.uid))
        result.missing = localFiles().filter { !present.contains($0.key) }.map { $0.value.deletingPathExtension().lastPathComponent }.sorted()
        return result
    }

    @discardableResult
    public func push(_ file: URL, publish: Bool, overwrite: Bool = false) async throws -> BearChange {
        flush()
        let sent = BearPost(text: try read(file))
        let name = file.deletingPathExtension().lastPathComponent
        var title = sent.fields["title"] ?? ""
        if title.isEmpty, !name.hasPrefix("Untitled") { title = name }
        guard !title.isEmpty else { throw BearError("Add a title to the post first") }
        if let uid = sent.uid, !overwrite {
            let current = try await client.post("GET", uid)
            if current.lastModified != records[uid]?.lastModified { throw BearConflict() }
        }
        let saved = try await client.post(sent.uid == nil ? "POST" : "PATCH", sent.uid, body: sent.payload(title: title, publish: publish))
        guard let uid = saved.uid ?? sent.uid else { throw BearError("Bear Blog did not return a post id") }
        flush()
        var current = BearPost(text: try read(file))
        let server = saved.post.fields
        for key in ["link", "published_date"] { current.fields[key] = server[key] ?? current.fields[key] }
        current.fields["title"] = current.fields["title"].flatMap { $0.isEmpty ? nil : $0 } ?? title
        current.fields[BearPost.uidKey] = uid
        var synced = current
        synced.body = sent.body
        let status: BearStatus = current.fields["is_page"] == "true" ? .page : publish ? .published : .draft
        let url = try place(current.text, status: status, name: name, replacing: file)
        records[uid] = Record(lastModified: saved.lastModified, digest: digest(synced.text), url: address(saved) ?? records[uid]?.url)
        let change = BearChange(old: file, new: url)
        changed(change)
        return change
    }

    public func delete(_ file: URL) async throws {
        guard let uid = BearPost(text: try read(file)).uid else { throw BearError("This post is not on your blog") }
        try await client.delete(uid)
        records[uid] = nil
    }

    private func address(_ post: BearRemotePost) -> String? {
        guard var url = post.url else { return nil }
        if !url.contains("://") { url = "https://" + url }
        if post.isDraft, let token = post.token { url += "?token=\(token)" }
        return url
    }

    public func address(of file: URL) -> URL? {
        guard let uid = (try? read(file)).flatMap({ BearPost(text: $0).uid }) else { return nil }
        return records[uid]?.url.flatMap(URL.init(string:))
    }
}
