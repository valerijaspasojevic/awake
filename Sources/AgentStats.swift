// How many agent sessions you've run: all time, this week, and on average per week.
// On first use it counts what's already in your agents' history (Claude Code's projects folder in every account,
// and Codex's ~/.codex/sessions); from then on the app counts every agent it sees start. Claude sessions of an
// account other than ~/.claude are counted as "claude@<folder>" (claude@work for ~/.claude-work) and shown with
// the account's name: "claude (Acme)".
// Stored in ~/Library/Application Support/Awake/agent-stats.json.
import Foundation

struct AgentStats: Codable {
    /// Runs per day ("2026-12-06") per agent name.
    var days: [String: [String: Int]] = [:]
    /// Agents running at the last scan, so one that keeps running across a restart counts once.
    var live: [String] = []
    /// False right after importing history: agents already running are in that history, so the first scan only notes them.
    var primed: Bool?
    /// When counting started; history from before it is imported, later sessions were counted as they ran.
    var startedAt: Date?
    /// Account folders whose history has been imported.
    var importedAccounts: [String]?

    static var url: URL { Awake.supportDir.appendingPathComponent("agent-stats.json") }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()

    static func load() -> AgentStats {
        if let d = try? Data(contentsOf: url), var s = try? JSONDecoder().decode(AgentStats.self, from: d) {
            // Files from before accounts were supported imported ~/.claude only, when the file was made.
            if s.startedAt == nil {
                s.startedAt = (try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date) ?? Date()
                s.importedAccounts = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").resolvingSymlinksInPath().standardizedFileURL.path]
            }
            // The first version counted "claude (Work)": move those to "claude@work".
            var changed = false
            for (day, counts) in s.days {
                for (k, v) in counts where k.hasSuffix(")") {
                    guard let open = k.firstIndex(of: "(") else { continue }
                    let agent = k[..<open].trimmingCharacters(in: .whitespaces)
                    let folder = k[k.index(after: open)..<k.index(before: k.endIndex)].lowercased().replacingOccurrences(of: " ", with: "-")
                    s.days[day]?[k] = nil; s.days[day]?["\(agent)@\(folder)", default: 0] += v; changed = true
                }
            }
            // An account seen for the first time: add its sessions from before counting started.
            for a in Accounts.all() where !(s.importedAccounts ?? []).contains(a.dir.path) {
                s.importClaude(a, before: s.startedAt); s.importedAccounts = (s.importedAccounts ?? []) + [a.dir.path]; changed = true
            }
            if changed { s.save() }
            return s
        }
        var s = AgentStats()
        s.startedAt = Date()
        s.importHistory()
        s.primed = false
        s.save()
        return s
    }

    /// The name runs are counted under: "claude" in ~/.claude, "claude@work" in ~/.claude-work. Stays the same when
    /// the account's name changes.
    static func label(_ agent: String, account: ClaudeAccount?) -> String {
        guard let account, !account.isMain else { return agent.lowercased() }
        return "\(agent.lowercased())@\(account.key)"
    }

    /// "claude@work" as the menu shows it: "claude (Acme)".
    static func display(_ label: String) -> String {
        guard let at = label.firstIndex(of: "@") else {
            // with several accounts, say which one ~/.claude is too
            let all = Accounts.all()
            return label == "claude" && all.count > 1 ? "claude (\(all.first { $0.isMain }?.name ?? "Main"))" : label
        }
        let key = String(label[label.index(after: at)...])
        let name = Accounts.all().first { $0.key == key }?.name ?? key
        return "\(label[..<at]) (\(name))"
    }

    func save() {
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.url, options: .atomic) }
    }

    /// Call after every scan: counts agents that weren't running last time, under their label (see `label`).
    mutating func record(_ agents: [(pid: Int32, name: String, label: String)]) -> Bool {
        let now = agents.map { "\($0.pid):\($0.name.lowercased())" }
        if primed == false { live = now; primed = true; return true }
        let before = Set(live)
        var changed = false
        for (key, a) in zip(now, agents) where !before.contains(key) {
            add(a.label, on: Date()); changed = true
        }
        if Set(now) != before { live = now; changed = true }
        return changed
    }

    private mutating func add(_ agent: String, on date: Date, count: Int = 1) {
        days[Self.dayFormat.string(from: date), default: [:]][agent, default: 0] += count
    }

    /// Counts the sessions your agents have already logged.
    private mutating func importHistory() {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        for a in Accounts.all() { importClaude(a, before: nil) }
        importedAccounts = Accounts.all().map(\.dir.path)
        // Codex: sessions/YYYY/MM/DD/rollout-….jsonl(.zst)
        let codex = home.appendingPathComponent(".codex/sessions")
        if let e = fm.enumerator(at: codex, includingPropertiesForKeys: nil) {
            for case let f as URL in e where f.lastPathComponent.hasPrefix("rollout-") {
                let parts = f.deletingLastPathComponent().pathComponents.suffix(3).joined(separator: "-")
                if let d = Self.dayFormat.date(from: parts) { add("codex", on: d) }
            }
        }
    }

    /// Claude Code: one .jsonl per session in each project folder (subagents live deeper and aren't counted).
    private mutating func importClaude(_ account: ClaudeAccount, before cutoff: Date?) {
        let fm = FileManager.default, projects = account.dir.appendingPathComponent("projects")
        for p in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
            for f in (try? fm.contentsOfDirectory(at: p, includingPropertiesForKeys: [.creationDateKey])) ?? [] where f.pathExtension == "jsonl" {
                guard let d = (try? f.resourceValues(forKeys: [.creationDateKey]))?.creationDate, cutoff.map({ d < $0 }) ?? true else { continue }
                add(Self.label("claude", account: account), on: d)
            }
        }
    }

    // MARK: numbers

    struct Summary { var total = 0, thisWeek = 0, weeklyAverage = 0.0, since: Date?, byAgent: [(String, Int)] = [], lastWeeks: [Int] = [] }

    func summary(now: Date = Date()) -> Summary {
        var cal = Calendar(identifier: .iso8601); cal.timeZone = .current
        let weekStart = { (d: Date) in cal.dateInterval(of: .weekOfYear, for: d)!.start }
        let thisWeek = weekStart(now)
        var s = Summary(), agents: [String: Int] = [:], perWeek: [Date: Int] = [:]
        for (day, counts) in days {
            guard let d = Self.dayFormat.date(from: day) else { continue }
            let n = counts.values.reduce(0, +)
            s.total += n
            if d >= thisWeek { s.thisWeek += n }
            perWeek[weekStart(d), default: 0] += n
            for (a, c) in counts { agents[a, default: 0] += c }
            if s.since == nil || d < s.since! { s.since = d }
        }
        if let since = s.since {
            let weeks = max(1, (cal.dateComponents([.weekOfYear], from: weekStart(since), to: thisWeek).weekOfYear ?? 0) + 1)
            s.weeklyAverage = Double(s.total) / Double(weeks)
        }
        s.byAgent = agents.sorted { $0.value > $1.value }
        s.lastWeeks = (0..<12).reversed().map { k in perWeek[cal.date(byAdding: .weekOfYear, value: -k, to: thisWeek)!] ?? 0 }
        return s
    }

    static func sinceText(_ d: Date?) -> String {
        guard let d else { return "" }
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate(Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "d MMM" : "d MMM yyyy")
        return f.string(from: d)
    }
}
