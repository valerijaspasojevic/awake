// Agent Map: a full-screen, zoomable map of what your agents did, as a page in your browser.
// It reads Claude Code's session files in every account (and Claude desktop's Cowork sessions), works out which
// project each piece of work was really about (from the files it edited and read, and the folders its commands
// ran in), and writes one self-contained page to ~/Library/Application Support/Awake/agent-map.html.
// Projects are cell bodies, sessions branch off them, each finished piece of work is a bead headed by the agent's
// own closing summary, and every step it took is a twig. Nothing leaves this Mac.
import Foundation

enum AgentMap {
    /// Runs `work` for 0..<count on a thread per core, each with a large stack: decoding a deeply nested line
    /// needs more than the 512 KB that Dispatch's worker threads get.
    static func parallel(_ count: Int, _ work: @escaping (Int) -> Void) {
        let lock = NSLock(), group = DispatchGroup()
        var next = 0
        for _ in 0..<max(1, min(count, ProcessInfo.processInfo.activeProcessorCount)) {
            group.enter()
            let t = Thread {
                while true {
                    let i: Int = lock.withLock { defer { next += 1 }; return next }
                    guard i < count else { break }
                    autoreleasepool { work(i) }
                }
                group.leave()
            }
            t.stackSize = 16 << 20
            t.start()
        }
        group.wait()
    }

    static var pageURL: URL { Awake.supportDir.appendingPathComponent("agent-map.html") }
    static let maxSessions = 400, maxStepsPerPrompt = 400

    struct Result { let sessions: Int; let steps: Int; let url: URL }

    /// Reads the sessions of the last `days` days (all, when nil) and writes the page. Takes a few seconds per GB of history.
    static func build(days: Double? = nil) throws -> Result {
        guard let template = Bundle.main.url(forResource: "agent-map", withExtension: "html").flatMap({ try? String(contentsOf: $0, encoding: .utf8) })
        else { throw NSError(domain: "Awake", code: 1, userInfo: [NSLocalizedDescriptionKey: "The map's page is missing from Awake.app."]) }
        let since = days.map { Date().addingTimeInterval(-$0 * 86400) } ?? .distantPast
        let fm = FileManager.default

        // Every session file, newest first: (file, account name, Cowork?)
        var files: [(url: URL, account: String, cowork: Bool, date: Date)] = []
        let mtime = { (u: URL) in (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        for a in Accounts.all() {
            let projects = a.dir.appendingPathComponent("projects")
            for p in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
                for f in (try? fm.contentsOfDirectory(at: p, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where f.pathExtension == "jsonl" {
                    files.append((f, a.name, false, mtime(f)))
                }
            }
        }
        let cowork = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/local-agent-mode-sessions")
        if let e = fm.enumerator(at: cowork, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let f as URL in e where f.lastPathComponent == "audit.jsonl" && f.deletingLastPathComponent().lastPathComponent.hasPrefix("local_") {
                files.append((f, "Cowork", true, mtime(f)))
            }
        }
        files = files.filter { $0.date >= since }.sorted { $0.date > $1.date }

        // Each session on its own core: they don't depend on each other.
        let todo = Array(files.prefix(maxSessions))
        var results = [[String: Any]?](repeating: nil, count: todo.count)
        let resultsLock = NSLock()
        parallel(todo.count) { i in
            let f = todo[i]
            var t = Transcript.parse(f.url, skipInlineSubagents: f.cowork)
            if f.cowork, let d = try? Data(contentsOf: f.url.deletingLastPathComponent().appendingPathExtension("json")),
               let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let title = o["title"] as? String { t.title = title }
            t.prompts.removeAll { $0.steps.isEmpty && $0.text == "(session start)" }
            guard !t.prompts.isEmpty else { return }
            if !f.cowork { t.attachSubagents(of: f.url) }
            let s = t.json(id: f.cowork ? f.url.deletingLastPathComponent().lastPathComponent : f.url.deletingPathExtension().lastPathComponent,
                           account: f.account, cowork: f.cowork)
            resultsLock.withLock { results[i] = s }
        }
        var sessions = results.compactMap { $0 }
        let total = sessions.reduce(0) { $0 + (($1["steps"] as? Int) ?? 0) }
        sessions.sort { ($0["start"] as? String ?? "") < ($1["start"] as? String ?? "") }
        let names: [String] = sessions.compactMap { $0["account"] as? String }
        let order: [String] = Accounts.all().map { $0.name } + ["Cowork"]
        let accounts: [String] = Set(names).sorted { a, b in (order.firstIndex(of: a) ?? 99, a) < (order.firstIndex(of: b) ?? 99, b) }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
        let data: [String: Any] = ["generated": f.string(from: Date()), "now": Date().timeIntervalSince1970 * 1000,
                                   "days": days ?? 100000, "sessions": sessions, "accounts": accounts]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: data, options: [.withoutEscapingSlashes]), as: UTF8.self)
            .replacingOccurrences(of: "</", with: "<\\/")
        try fm.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        try template.replacingOccurrences(of: "/*__DATA__*/null", with: json).write(to: pageURL, atomically: true, encoding: .utf8)
        return Result(sessions: sessions.count, steps: total, url: pageURL)
    }
}

// MARK: - One session's transcript

private struct Step {
    var tool: String, kind: String, label: String, detail: String, time: String
    var error: String? = nil
    var paths: [(String, Int)] = []      // what it pointed at, with how much that counts
    var cwd: String?
    var sub: [String: Any]? = nil
    var json: [String: Any] {
        var o: [String: Any] = ["tool": tool, "k": kind, "l": label, "d": detail, "t": time]
        if let error { o["err"] = 1; o["errText"] = error }
        if let sub { o["sub"] = sub }
        return o
    }
}

private struct Prompt {
    var time: String, text: String, reply = "", steps: [Step] = [], project: String? = nil, projectPath = ""
}

private struct Transcript {
    var title: String?, cwd: String?
    var prompts: [Prompt] = []
    var stepIndex: [String: (Int, Int)] = [:]   // tool_use id → (prompt, step)

    // Quick checks on the raw bytes, so the big lines (file contents, tool output) are not decoded for nothing.
    private static let needles = ["\"type\":\"user\"", "\"type\":\"assistant\"", "\"type\":\"ai-title\""].map { Array($0.utf8) }
    private static let toolResult = Array("\"tool_result\"".utf8), isError = Array("\"is_error\":true".utf8)

    static func parse(_ url: URL, skipInlineSubagents: Bool = false) -> Transcript {
        var t = Transcript()
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return t }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            let count = raw.count
            func has(_ needle: [UInt8], _ p: UnsafeRawPointer, _ n: Int) -> Bool {
                needle.withUnsafeBytes { memmem(p, n, $0.baseAddress, needle.count) != nil }
            }
            var start = 0
            while start < count {
                let p = base + start
                let n: Int
                if let nl = memchr(p, 0x0A, count - start) { n = p.distance(to: UnsafeRawPointer(nl)) } else { n = count - start }
                defer { start += n + 1 }
                guard n > 2, needles.contains(where: { has($0, p, n) }) else { continue }
                // A tool's output: only an error matters.
                if n > 4000, has(toolResult, p, n), !has(isError, p, n) { continue }
                let line = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: p), count: n, deallocator: .none)
                guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                t.take(d, skipInlineSubagents: skipInlineSubagents)
            }
        }
        return t
    }

    mutating func take(_ d: [String: Any], skipInlineSubagents: Bool) {
        let type = d["type"] as? String
        if type == "ai-title" { title = (d["aiTitle"] as? String) ?? title; return }
        guard type == "user" || type == "assistant" else { return }
        if skipInlineSubagents, d["parent_tool_use_id"] as? String != nil { return }
        if cwd == nil { cwd = d["cwd"] as? String }
        let here = (d["cwd"] as? String) ?? cwd
        let msg = d["message"] as? [String: Any] ?? [:]
        let ts = d["timestamp"] as? String ?? ""
        if type == "user" {
            if let blocks = msg["content"] as? [[String: Any]] {
                for b in blocks where b["type"] as? String == "tool_result" {
                    if b["is_error"] as? Bool == true, let id = b["tool_use_id"] as? String, let (p, s) = stepIndex[id] {
                        var text = b["content"] as? String ?? ""
                        if let parts = b["content"] as? [[String: Any]] { text = parts.compactMap { $0["text"] as? String }.joined(separator: " ") }
                        prompts[p].steps[s].error = Text.clip(text, 240)
                    }
                }
                if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return }
            }
            if d["isMeta"] as? Bool == true || d["isCompactSummary"] as? Bool == true { return }
            var raw = msg["content"] as? String ?? ""
            if let blocks = msg["content"] as? [[String: Any]] { raw = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n") }
            var text = Text.stripTags(raw)
            if let cmd = Text.first(#"<command-name>(.*?)</command-name>"#, in: raw) { text = cmd.trimmingCharacters(in: .whitespaces) }
            if text.isEmpty || text.hasPrefix("<task-notification") || text.hasPrefix("[Request interrupted") { return }
            if text.contains("This session is being continued from a previous conversation") { return }
            text = Text.replace(#"(?s)<pasted_content[^>]*>.*?</pasted_content[^>]*>"#, in: text, with: "[pasted text]")
            prompts.append(Prompt(time: ts, text: Text.clip(text, 600)))
        } else {
            if prompts.isEmpty { prompts.append(Prompt(time: ts, text: "(session start)")) }
            for b in msg["content"] as? [[String: Any]] ?? [] {
                if b["type"] as? String == "text", let s = b["text"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    prompts[prompts.count - 1].reply = Text.clipBlock(s, 3000)
                } else if b["type"] as? String == "tool_use", let name = b["name"] as? String, name != "ToolSearch", name != "SubagentHandback" {
                    let input = b["input"] as? [String: Any] ?? [:]
                    let (label, detail) = Describe.step(name, input)
                    var step = Step(tool: name, kind: Describe.kind(name), label: label, detail: detail, time: ts)
                    step.paths = Projects.paths(name, input, cwd: here); step.cwd = here
                    if prompts[prompts.count - 1].steps.count < AgentMap.maxStepsPerPrompt {
                        prompts[prompts.count - 1].steps.append(step)
                        if let id = b["id"] as? String { stepIndex[id] = (prompts.count - 1, prompts[prompts.count - 1].steps.count - 1) }
                    }
                }
            }
        }
    }

    /// Subagents live in <session>/subagents/agent-*.jsonl, each with a .meta.json naming the call that started it.
    mutating func attachSubagents(of session: URL) {
        let folder = session.deletingPathExtension().appendingPathComponent("subagents")
        for meta in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where meta.lastPathComponent.hasSuffix(".meta.json") {
            guard let d = try? Data(contentsOf: meta), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let id = m["toolUseId"] as? String, let (p, s) = stepIndex[id] else { continue }
            let file = folder.appendingPathComponent(meta.lastPathComponent.replacingOccurrences(of: ".meta.json", with: ".jsonl"))
            let sub = Transcript.parse(file)
            let steps = Array(sub.prompts.flatMap(\.steps).prefix(200))
            let reply = sub.prompts.last(where: { !$0.reply.isEmpty })?.reply ?? ""
            prompts[p].steps[s].paths += steps.flatMap { st in st.paths.map { ($0.0, $0.1) } }
            prompts[p].steps[s].sub = ["type": m["agentType"] as? String ?? "agent", "desc": m["description"] as? String ?? "",
                                       "steps": steps.map(\.json), "reply": reply, "head": Text.headline(reply)]
        }
    }

    /// Works out each piece of work's project, then gives the session as the page reads it.
    mutating func json(id: String, account: String, cowork: Bool) -> [String: Any] {
        var sessionVotes: [String: Int] = [:]
        var roots: [String?] = []
        for p in prompts {
            var votes: [String: Int] = [:]
            for st in p.steps { for (path, w) in st.paths { if let r = Projects.root(path, cwd: st.cwd ?? cwd) { votes[r, default: 0] += w } } }
            roots.append(votes.max { $0.value < $1.value }?.key)
            for (k, v) in votes { sessionVotes[k, default: 0] += v }
        }
        let fallback = sessionVotes.max { $0.value < $1.value }?.key ?? cwd.flatMap { Projects.root($0, cwd: $0) }
        var last: String?
        for i in prompts.indices {   // work with no paths of its own carries on the project of the work before it
            let r = roots[i] ?? last ?? fallback
            if !prompts[i].steps.isEmpty { last = r }
            prompts[i].project = r.map(Projects.name) ?? (cowork ? "Cowork" : ((cwd ?? "?") as NSString).lastPathComponent)
            prompts[i].projectPath = (r ?? cwd ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
        var kinds: [String: Int] = [:], steps = 0, projectCount: [String: Int] = [:]
        let ps: [[String: Any]] = prompts.map { p in
            for s in p.steps { kinds[s.kind, default: 0] += 1 }
            steps += p.steps.count
            if !p.steps.isEmpty { projectCount[p.project ?? "?", default: 0] += 1 }
            let head = Text.headline(p.reply)
            return ["t": p.time, "text": p.text, "reply": p.reply, "steps": p.steps.map(\.json),
                    "head": !head.isEmpty ? head : (p.steps.isEmpty ? Text.clip(p.text, 80) : "Worked on: " + Text.clip(p.text, 80)),
                    "work": p.steps.isEmpty ? 0 : 1, "proj": p.project ?? "?", "projPath": p.projectPath]
        }
        return ["id": id, "account": account, "title": title ?? Text.clip(prompts.first?.text ?? "", 48),
                "project": projectCount.max { $0.value < $1.value }?.key ?? prompts.first?.project ?? "?",
                "startedIn": (cwd ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~"),
                "start": prompts.first?.time ?? "", "end": prompts.map(\.time).max() ?? "",
                "steps": steps, "kinds": kinds, "prompts": ps]
    }
}

// MARK: - What each step was

private enum Describe {
    static func kind(_ name: String) -> String {
        let n = name.lowercased()
        if ["Read", "Grep", "Glob", "LS", "LSP"].contains(name) || n.hasSuffix("read_file") || n.contains("search_screens") { return "read" }
        if ["Edit", "Write", "NotebookEdit", "MultiEdit"].contains(name) { return "edit" }
        if name == "Bash" { return "run" }
        if ["WebSearch", "WebFetch"].contains(name) || n.contains("chrome") || n.contains("browser") { return "web" }
        if ["Agent", "Task", "SendMessage"].contains(name) { return "agent" }
        if name == "AskUserQuestion" { return "ask" }
        if name.hasPrefix("mcp__") { return "tool" }
        return "other"
    }

    /// (label, detail): a short line for the map and a longer one for the side panel.
    static func step(_ name: String, _ i: [String: Any]) -> (String, String) {
        let g = { (k: String) in (i[k] as? String) ?? (i[k].map { "\($0)" } ?? "") }
        let home = NSHomeDirectory(), clip = Text.clip
        switch name {
        case "Bash": return (clip(g("description").isEmpty ? g("command") : g("description"), 60), clip(g("command"), 400))
        case "Read", "Edit", "Write", "NotebookEdit", "MultiEdit":
            let verb = name == "Read" ? "Read" : name == "Write" ? "Wrote" : "Edited"
            let p = g("file_path").isEmpty ? g("notebook_path") : g("file_path")
            return ("\(verb) \((p as NSString).lastPathComponent)", p.replacingOccurrences(of: home, with: "~"))
        case "Grep", "Glob":
            let in_ = g("path").isEmpty ? (g("glob").isEmpty ? "." : g("glob")) : g("path")
            return (clip("Searched \(g("pattern"))", 60), clip("\(g("pattern")) in \(in_)".replacingOccurrences(of: home, with: "~"), 300))
        case "WebSearch": return (clip("Searched web: \(g("query"))", 60), clip(g("query"), 300))
        case "WebFetch":
            let host = URL(string: g("url"))?.host ?? g("url")
            return (clip("Read \(host)", 60), clip("\(g("url"))\n\(g("prompt"))", 400))
        case "Agent", "Task":
            return (clip("\(g("subagent_type").isEmpty ? "agent" : g("subagent_type")): \(g("description"))", 60), clip(g("prompt"), 500))
        case "Skill": return (clip("Skill \(g("skill"))", 60), clip(g("args"), 300))
        case "AskUserQuestion":
            let q = ((i["questions"] as? [[String: Any]])?.first?["question"] as? String) ?? ""
            return ("Asked you", clip(q, 300))
        case "TodoWrite": return ("Updated plan", "")
        default:
            if name.hasPrefix("mcp__") {
                let parts = name.components(separatedBy: "__")
                let server = parts.count > 1 ? parts[1].replacingOccurrences(of: "claude_ai_", with: "").replacingOccurrences(of: "plugin_", with: "") : "mcp"
                let hint = ["url", "query", "title", "action", "text"].map(g).first { !$0.isEmpty } ?? ""
                return (clip("\(server) · \(parts.last ?? name)", 60), clip(hint, 300))
            }
            let raw = (try? JSONSerialization.data(withJSONObject: i)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return (name, clip(String(raw.prefix(300)), 300))
        }
    }
}

// MARK: - Which project a piece of work was about

private enum Projects {
    static let markers = ["package.json", "Package.swift", "Cargo.toml", "pyproject.toml", "go.mod", "Gemfile", "platformio.ini",
                          "build.gradle", "pubspec.yaml", "composer.json", "requirements.txt", "build.sh", "Makefile", "CMakeLists.txt"]
    static let generic: Set<String> = ["app", "apps", "web", "src", "firmware", "server", "client", "backend", "frontend", "api", "ios", "android", "site", "docs", "work"]
    static let notProjects = ["/private/", "/tmp/", "/var/", "/Library/", "/.claude", "/.codex", "/node_modules/", "/Applications/", "/System/", "/opt/", "/usr/"]
    static let home = NSHomeDirectory()
    // Shared by the sessions being read at the same time, so behind a lock.
    static var rootCache: [String: String?] = [:], containerCache: [String: Bool] = [:]
    static let lock = NSLock()
    static let fm = FileManager.default

    static func exists(_ p: String) -> Bool { fm.fileExists(atPath: p) }
    static func isDir(_ p: String) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
    static func join(_ a: String, _ b: String) -> String { (a as NSString).appendingPathComponent(b) }
    static func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
    static func hasMarker(_ d: String) -> Bool { exists(join(d, ".git")) || markers.contains { exists(join(d, $0)) } }

    /// A folder that holds projects rather than being one (Desktop, Downloads, a folder of repositories): no git or
    /// project file of its own, and many subfolders, at least two of them projects (or very many).
    static func isContainer(_ d: String) -> Bool {
        if let c = lock.withLock({ containerCache[d] }) { return c }
        let stop: Set<String> = [home, join(home, "Desktop"), join(home, "Documents"), join(home, "Downloads"), "/", parent(home)]
        var ok = stop.contains(d)
        if !ok, !hasMarker(d) {
            let subs = ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { !$0.hasPrefix(".") && isDir(join(d, $0)) }
            let projects = subs.prefix(300).filter { hasMarker(join(d, $0)) }.count
            ok = (subs.count >= 6 && projects >= 2) || subs.count >= 15
        }
        lock.withLock { containerCache[d] = ok }
        return ok
    }

    /// Its git repository (a worktree counts as its main repository), else the top folder just below a folder of
    /// projects. Nil for system and temporary places, and for a folder of projects itself.
    static func root(_ path: String, cwd: String?) -> String? {
        guard path.hasPrefix(home + "/"), !path.contains("$"), !path.contains("*"), !path.contains("?"), !path.contains("{"),
              !notProjects.contains(where: { (path + "/").contains($0) }) else { return nil }
        if path.dropFirst(home.count + 1).hasPrefix(".") { return nil }
        let d = isDir(path) ? path : parent(path)
        if let r = lock.withLock({ rootCache[d] }) { return r }
        var git: String?, cur = d
        while cur.hasPrefix(home + "/") {
            if exists(join(cur, ".git")) { git = cur; break }
            cur = parent(cur)
        }
        if let g = git, !isDir(join(g, ".git")), let text = try? String(contentsOfFile: join(g, ".git"), encoding: .utf8),
           let main = Text.first(#"gitdir:\s*(.+?)/\.git/worktrees/"#, in: text) {
            git = ((main.hasPrefix("/") ? main : join(g, main)) as NSString).standardizingPath
        }
        var r = git
        if r == nil, !isContainer(d) {
            cur = d
            while !isContainer(parent(cur)), parent(cur).hasPrefix(home + "/") { cur = parent(cur) }
            r = cur
        }
        lock.withLock { rootCache[d] = r }
        return r
    }

    static func name(_ root: String) -> String {
        let b = (root as NSString).lastPathComponent
        return generic.contains(b.lowercased()) ? ((parent(root) as NSString).lastPathComponent + "/" + b) : b
    }

    /// (path, weight) for what a step pointed at: what it edited counts most, what it read or ran in less.
    static func paths(_ name: String, _ i: [String: Any], cwd: String?) -> [(String, Int)] {
        let base = cwd ?? home
        let fix = { (p: String) -> String in
            let s = (p.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) as NSString).expandingTildeInPath
            return ((s.hasPrefix("/") ? s : join(base, s)) as NSString).standardizingPath
        }
        var out: [(String, Int)] = []
        switch name {
        case "Edit", "Write", "NotebookEdit", "MultiEdit":
            if let p = (i["file_path"] as? String) ?? (i["notebook_path"] as? String) { out.append((fix(p), 3)) }
        case "Read": if let p = i["file_path"] as? String { out.append((fix(p), 1)) }
        case "Grep", "Glob": if let p = i["path"] as? String { out.append((fix(p), 1)) }
        case "Bash":
            let cmd = String(((i["command"] as? String) ?? "").prefix(3000))
            var here = base
            for t in Text.all(#"(?:^|&&|;)\s*cd\s+("[^"]+"|'[^']+'|[^\s;&|]+)"#, in: cmd) {
                let target = fix(t); out.append((target, 2)); if isDir(target) { here = target }
            }
            for t in Text.all(#"((?:~|/Users/[^/\s]+)/[^\s'"|;&<>()]+)"#, in: cmd) { out.append((fix(t), 1)) }
            // names of folders right here: `for r in app-one app-two`, `git -C app-one`
            if isDir(here) {
                for w in Set(Text.all(#"([\w.@-]+(?:/[\w.@-]+)*)"#, in: cmd)) {
                    let first = w.components(separatedBy: "/")[0]
                    if first.count > 2, first != "..", !first.hasPrefix("-"), isDir(join(here, first)) { out.append((join(here, first), 1)) }
                }
            }
            // a GitHub repository named in the command, when a folder of that name is on this Mac
            for repo in Text.all(#"(?:-R|--repo)\s+[\w.-]+/([\w.-]+)"#, in: cmd) + Text.all(#"github\.com[/:][\w.-]+/([\w.-]+?)(?:\.git)?(?:[\s/#?]|$)"#, in: cmd) {
                if let p = [here, parent(here), join(home, "Desktop")].map({ join($0, repo) }).first(where: isDir) { out.append((p, 2)) }
            }
        default: break
        }
        return out
    }
}

// MARK: - Text

private enum Text {
    static var regexes: [String: NSRegularExpression] = [:]
    static let lock = NSLock()
    static func re(_ p: String) -> NSRegularExpression {
        lock.withLock {
            if let r = regexes[p] { return r }
            let r = try! NSRegularExpression(pattern: p); regexes[p] = r; return r
        }
    }
    /// The first capture group of the first match.
    static func first(_ p: String, in s: String) -> String? {
        guard let m = re(p).firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }
    /// The first capture group of every match.
    static func all(_ p: String, in s: String) -> [String] {
        re(p).matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            (1..<m.numberOfRanges).lazy.compactMap { Range(m.range(at: $0), in: s) }.first.map { String(s[$0]) }
        }
    }
    static func replace(_ p: String, in s: String, with t: String) -> String {
        re(p).stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: NSRegularExpression.escapedTemplate(for: t))
    }
    static func clip(_ s: String, _ n: Int) -> String {
        let t = replace(#"\s+"#, in: s, with: " ").trimmingCharacters(in: .whitespaces)
        return t.count <= n ? t : String(t.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
    /// Like clip, but keeps line breaks (for the agent's summaries).
    static func clipBlock(_ s: String, _ n: Int) -> String {
        let t = replace(#"\n{3,}"#, in: replace(#"[ \t]+"#, in: s, with: " "), with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= n ? t : String(t.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
    static func stripTags(_ s: String) -> String {
        let a = replace(#"(?s)<system-reminder>.*?</system-reminder>"#, in: s, with: "")
        return replace(#"(?s)<(local-command-[a-z]+|command-message|command-args)>.*?</\1>"#, in: a, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The first sentence of a summary, without markdown: what the agent says it did.
    static func headline(_ text: String) -> String {
        let t = replace(#"(?s)```.*?```"#, in: text, with: " ")
        guard let line = t.components(separatedBy: "\n").lazy
            .map({ replace(#"[*_`#>]+"#, in: $0, with: "").trimmingCharacters(in: CharacterSet(charactersIn: " -:")) })
            .first(where: { $0.count > 3 }) else { return "" }
        if let s = first(#"^(.+?[.!?])(?:\s|$)"#, in: line), s.count > 20 { return clip(s, 110) }
        return clip(line, 110)
    }
}
