// A small to-do list that you and your agents share. Stored in ~/Library/Application Support/Awake/todos.json;
// the app and the `awake todo` command both read and write it (under a file lock, so neither loses the other's change).
import Foundation

struct Todo: Codable, Identifiable, Equatable {
    var id: Int
    var text: String
    var done: Bool = false
    var created: Date
    var doneAt: Date? = nil
    var source: String? = nil    // the agent that added it, e.g. "claude"; nil when you added it yourself
    var project: String? = nil   // the folder the agent was working in
}

enum TodoStore {
    static var url: URL { Awake.supportDir.appendingPathComponent("todos.json") }

    static func load() -> [Todo] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? Awake.decoder.decode([Todo].self, from: data)) ?? []
    }

    /// Read, change and save the list while holding a lock, so the app and the CLI never overwrite each other.
    @discardableResult
    static func modify<T>(_ change: (inout [Todo]) -> T) -> T {
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        let fd = open(Awake.supportDir.appendingPathComponent("todos.lock").path, O_CREAT | O_RDWR, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
        var items = load()
        let result = change(&items)
        if let data = try? Awake.encoder.encode(items) { try? data.write(to: url, options: .atomic) }
        return result
    }

    @discardableResult
    static func add(_ text: String, source: String? = nil, project: String? = nil) -> Todo {
        modify { items in
            let t = Todo(id: (items.map(\.id).max() ?? 0) + 1, text: text, created: Date(), source: source, project: project)
            items.append(t)
            return t
        }
    }

    static func setDone(_ id: Int, _ done: Bool) {
        modify { items in
            if let i = items.firstIndex(where: { $0.id == id }) { items[i].done = done; items[i].doneAt = done ? Date() : nil }
        }
    }

    static func remove(_ id: Int) { modify { $0.removeAll { $0.id == id } } }
    static func clearDone() { modify { $0.removeAll(where: \.done) } }

    /// "Add the agent's to-dos here" text for CLAUDE.md / AGENTS.md.
    static func agentInstructions(command: String = Awake.cliCommand) -> String {
        """
        ## To-dos for me
        When you leave something for me to do yourself (a review, a decision, a manual step, a follow-up), add it to my to-do list:
            \(command) todo add "Short, specific description"
        See the list with `\(command) todo list`, and mark items you finished with `\(command) todo done ID`.
        \(Awake.sandboxNote)
        """
    }
}

extension Awake {
    /// How agents should call Awake: `awake` when it's on the PATH, the app's own binary otherwise.
    static var cliCommand: String {
        let installed = ["/usr/local/bin/awake", "/opt/homebrew/bin/awake"].contains { FileManager.default.fileExists(atPath: $0) }
        return installed ? "awake" : "'\(Usage.stableExecutable ?? Bundle.main.executablePath ?? "awake")'"
    }

    static let sandboxNote = """
        These commands work from a sandbox too (Codex, for example): when the sandbox won't let them write Awake's files, \
        they hand the change to the Awake app, which makes it within a few seconds. Only if a command says it couldn't, \
        run it again with escalated permissions (outside the sandbox).
        """
}
