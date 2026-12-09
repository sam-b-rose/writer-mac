import AppKit
import Security
import WriterCore

enum BlogKey {
    private static func query(_ subdomain: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.github.sam-b-rose.bearwriter", kSecAttrAccount: subdomain]
    }

    static func read(_ subdomain: String) -> String? {
        var query = query(subdomain)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String, for subdomain: String) -> Bool {
        SecItemDelete(query(subdomain) as CFDictionary)
        var item = query(subdomain)
        item[kSecValueData] = Data(key.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ subdomain: String) {
        SecItemDelete(query(subdomain) as CFDictionary)
    }
}

enum Blogs {
    static func folder(_ subdomain: String) -> URL {
        Settings.shared.libraryURL.appendingPathComponent(subdomain, isDirectory: true)
    }

    static func containing(_ url: URL) -> String? {
        let path = url.standardizedFileURL.path + "/"
        return Settings.shared.blogs.first { path.hasPrefix(folder($0).standardizedFileURL.path + "/") }
    }

    static func migrateSingleBlog() {
        let settings = Settings.shared
        guard settings.blogs.isEmpty, let name = settings.store.string(forKey: "blogSubdomain"), !name.isEmpty else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: folder(name), withIntermediateDirectories: true)
        for item in [BearStatus.draft.folder, BearStatus.published.folder, BearStatus.page.folder, ".bearblog.json"] {
            try? manager.moveItem(at: settings.libraryURL.appendingPathComponent(item), to: folder(name).appendingPathComponent(item))
        }
        settings.blogs = [name]
        settings.store.removeObject(forKey: "blogSubdomain")
    }
}

extension WindowController {
    private static var blogBusy = false

    private var flushAll: () -> Void {
        { (NSApp.delegate as? AppDelegate)?.controllers.forEach { $0.saveIfNeeded() } }
    }

    private func blogAlert(_ message: String, _ detail: String = "") {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    private func confirm(_ message: String, _ detail: String, button: String, accessory: NSView? = nil) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.accessoryView = accessory
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func chooseBlog(_ message: String, _ detail: String = "", button: String) -> String? {
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        popup.addItems(withTitles: Settings.shared.blogs)
        guard confirm(message, detail, button: button, accessory: popup) else { return nil }
        return popup.titleOfSelectedItem
    }

    private func blog(for url: URL) -> String? {
        if let name = Blogs.containing(url) { return name }
        let blogs = Settings.shared.blogs
        if blogs.isEmpty { addBlog(nil) }
        return blogs.count > 1 ? chooseBlog("Which blog is this post for?", button: "Choose") : blogs.first
    }

    private func sync(_ subdomain: String) throws -> BearSync {
        guard let key = BlogKey.read(subdomain) else { throw BearError("No API key saved for \(subdomain). Add the blog again.") }
        return BearSync(
            client: BearClient(subdomain: subdomain, key: key), root: Blogs.folder(subdomain), library: Settings.shared.libraryURL,
            flush: flushAll, changed: { self.apply($0) })
    }

    private func runBlogTask(_ action: @escaping @MainActor () async throws -> Void) {
        guard !Self.blogBusy else {
            NSSound.beep()
            return
        }
        Self.blogBusy = true
        Task { @MainActor [self] in
            defer { Self.blogBusy = false }
            do {
                try await action()
            } catch {
                blogAlert("Couldn’t reach your blog", error.localizedDescription)
            }
        }
    }

    private func withBlog(for url: URL, _ action: @escaping @MainActor (BearSync) async throws -> Void) {
        guard let name = blog(for: url) else { return }
        runBlogTask { [self] in try await action(sync(name)) }
    }

    private func apply(_ change: BearChange) {
        library.reload()
        for controller in (NSApp.delegate as? AppDelegate)?.controllers ?? [] {
            guard change.old?.standardizedFileURL.path == controller.documentURL?.standardizedFileURL.path else { continue }
            let selection = controller.editor.textView.selectedRange()
            controller.open(change.new)
            let length = controller.editor.storage.length
            controller.editor.textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        }
    }

    @objc func addBlog(_ sender: Any?) {
        let subdomain = NSTextField(string: "")
        subdomain.placeholderString = "Subdomain (yourname.bearblog.dev)"
        let key = NSSecureTextField(string: "")
        key.placeholderString = "API key (Dashboard → Settings → API)"
        let stack = NSStackView(views: [subdomain, key])
        stack.orientation = .vertical
        stack.frame = NSRect(x: 0, y: 0, width: 300, height: 56)
        for field in [subdomain, key] { field.widthAnchor.constraint(equalToConstant: 300).isActive = true }
        guard confirm("Add a Bear Blog", "API access needs an upgraded blog.", button: "Add", accessory: stack) else { return }
        let name = subdomain.stringValue.lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "^https?://|\\.bearblog\\.dev/?$", with: "", options: .regularExpression)
        let secret = key.stringValue.trimmingCharacters(in: .whitespaces)
        guard name.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil, !secret.isEmpty, BlogKey.save(secret, for: name) else {
            blogAlert("Enter your blog’s subdomain and API key")
            return
        }
        if !Settings.shared.blogs.contains(name) { Settings.shared.blogs.append(name) }
        pull([name])
    }

    @objc func removeBlog(_ sender: Any?) {
        guard !Settings.shared.blogs.isEmpty,
              let name = chooseBlog("Remove a blog", "Its API key is forgotten. Files stay on this Mac and nothing changes on the blog.", button: "Remove") else { return }
        BlogKey.delete(name)
        Settings.shared.blogs.removeAll { $0 == name }
    }

    @objc func syncBlog(_ sender: Any?) {
        if Settings.shared.blogs.isEmpty { addBlog(nil) } else { pull(Settings.shared.blogs) }
    }

    private func pull(_ names: [String]) {
        runBlogTask { [self] in
            var count = 0
            var detail: [String] = []
            for name in names {
                do {
                    let result = try await sync(name).pull()
                    count += result.changes.count
                    if !result.conflicts.isEmpty { detail.append("\(name): changed here and on the blog, so left alone: \(result.conflicts.joined(separator: ", "))") }
                    if !result.missing.isEmpty { detail.append("\(name): no longer on the blog: \(result.missing.joined(separator: ", "))") }
                } catch {
                    detail.append("\(name): \(error.localizedDescription)")
                }
            }
            library.reload()
            blogAlert("Synced \(count) from \(names.count == 1 ? names[0] : "your blogs")", detail.joined(separator: "\n\n"))
        }
    }

    @objc func publishPost(_ sender: Any?) {
        guard let url = documentURL, let name = blog(for: url),
              confirm("Publish “\(url.deletingPathExtension().lastPathComponent)” to \(name)?", "It will be visible on your blog.", button: "Publish") else { return }
        push(url, to: name, publish: true)
    }

    @objc func saveDraft(_ sender: Any?) {
        if let url = documentURL, let name = blog(for: url) { push(url, to: name, publish: false) }
    }

    private func push(_ url: URL, to name: String, publish: Bool) {
        runBlogTask { [self] in
            let sync = try sync(name)
            do {
                try await sync.push(url, publish: publish)
            } catch is BearConflict {
                guard confirm("This post changed on your blog", "Overwrite it with the version here?", button: "Overwrite") else { return }
                try await sync.push(url, publish: publish, overwrite: true)
            }
            blogAlert(publish ? "Published to \(name)" : "Saved to \(name) as a draft")
        }
    }

    @objc func openPostInBrowser(_ sender: Any?) {
        guard let url = documentURL else { return }
        withBlog(for: url) { sync in
            guard let address = sync.address(of: url), ["http", "https"].contains(address.scheme ?? "") else {
                throw BearError("Publish or sync this post first")
            }
            NSWorkspace.shared.open(address)
        }
    }

    @objc func deletePost(_ sender: Any?) {
        guard let url = documentURL, let name = blog(for: url),
              confirm("Delete “\(url.deletingPathExtension().lastPathComponent)” from \(name)?",
                      "This is permanent on the blog. The local file moves to the Trash.", button: "Delete") else { return }
        runBlogTask { [self] in
            saveIfNeeded()
            try await sync(name).delete(url)
            library.trash(url)
        }
    }
}
