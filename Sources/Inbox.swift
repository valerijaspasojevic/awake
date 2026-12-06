// For agents in a sandbox. Codex (and other sandboxed agents) may only write in the project and in the temp
// folders, not in ~/Library/Application Support/Awake. When `awake todo …` or `awake note add` can't write
// there, it leaves the request in /tmp/awake-<uid>/inbox instead, a folder only this user can use, and the
// running app carries it out within a few seconds.
import Foundation

struct InboxItem: Codable {
    var action: String            // "todo-add", "todo-done", "todo-undo", "todo-rm", "note-add"
    var text: String? = nil
    var id: Int? = nil
    var source: String? = nil
    var project: String? = nil
}

enum Inbox {
    static var dir: URL { URL(fileURLWithPath: "/private/tmp/awake-\(getuid())/inbox") }

    /// Can this process write Awake's own files? False inside a sandbox that keeps it out of ~/Library.
    static var canWriteStore: Bool {
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        let probe = Awake.supportDir.appendingPathComponent(".write-test-\(getpid())")
        guard FileManager.default.createFile(atPath: probe.path, contents: Data()) else { return false }
        try? FileManager.default.removeItem(at: probe)
        return true
    }

    /// Leaves a request for the app. False if even that isn't possible.
    static func drop(_ item: InboxItem) -> Bool {
        let parent = dir.deletingLastPathComponent()
        // Only folders of our own, closed to everyone else.
        for d in [parent, dir] {
            mkdir(d.path, 0o700)
            var st = stat()
            guard lstat(d.path, &st) == 0, st.st_uid == getuid(), (st.st_mode & S_IFMT) == S_IFDIR else { return false }
        }
        guard let data = try? Awake.encoder.encode(item) else { return false }
        let name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(getpid())-\(UUID().uuidString.prefix(6)).json"
        let tmp = dir.appendingPathComponent("." + name), final = dir.appendingPathComponent(name)
        guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        return rename(tmp.path, final.path) == 0
    }

    /// Run by the app: carries out waiting requests, oldest first. True if any.
    @discardableResult
    static func drain() -> Bool {
        var st = stat()
        guard lstat(dir.path, &st) == 0, st.st_uid == getuid() else { return false }
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.sorted()
        for name in files {
            let url = dir.appendingPathComponent(name)
            defer { try? FileManager.default.removeItem(at: url) }
            var fst = stat()
            guard lstat(url.path, &fst) == 0, fst.st_uid == getuid(), (fst.st_mode & S_IFMT) == S_IFREG,
                  let data = try? Data(contentsOf: url), let item = try? Awake.decoder.decode(InboxItem.self, from: data) else { continue }
            switch item.action {
            case "todo-add": if let t = item.text, !t.isEmpty { TodoStore.add(t, source: item.source, project: item.project) }
            case "todo-done": if let id = item.id { TodoStore.setDone(id, true) }
            case "todo-undo": if let id = item.id { TodoStore.setDone(id, false) }
            case "todo-rm": if let id = item.id { TodoStore.remove(id) }
            case "note-add": if let t = item.text, !t.isEmpty { ScratchStore.append(t) }
            default: break
            }
        }
        return !files.isEmpty
    }
}
