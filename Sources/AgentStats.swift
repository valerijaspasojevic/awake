// How many agent sessions you've run: all time, this week, and on average per week.
// On first use it counts what's already in your agents' history (Claude Code's ~/.claude/projects and
// Codex's ~/.codex/sessions); from then on the app counts every agent it sees start.
// Stored in ~/Library/Application Support/Awake/agent-stats.json.
import Foundation

struct AgentStats: Codable {
    /// Runs per day ("2026-12-06") per agent name.
    var days: [String: [String: Int]] = [:]
    /// Agents running at the last scan, so one that keeps running across a restart counts once.
    var live: [String] = []
    /// False right after importing history: agents already running are in that history, so the first scan only notes them.
    var primed: Bool?

    static var url: URL { Awake.supportDir.appendingPathComponent("agent-stats.json") }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()

    static func load() -> AgentStats {
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(AgentStats.self, from: d) { return s }
        var s = AgentStats()
        s.importHistory()
        s.primed = false
        s.save()
        return s
    }

    func save() {
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.url, options: .atomic) }
    }

    /// Call after every scan: counts agents that weren't running last time.
    mutating func record(_ agents: [(pid: Int32, name: String)]) -> Bool {
        let now = agents.map { "\($0.pid):\($0.name.lowercased())" }
        if primed == false { live = now; primed = true; return true }
        let before = Set(live)
        var changed = false
        for (key, a) in zip(now, agents) where !before.contains(key) {
            add(a.name.lowercased(), on: Date()); changed = true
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
        // Claude Code: one .jsonl per session in each project folder (subagents live deeper and aren't counted).
        let projects = home.appendingPathComponent(".claude/projects")
        for p in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
            for f in (try? fm.contentsOfDirectory(at: p, includingPropertiesForKeys: [.creationDateKey])) ?? [] where f.pathExtension == "jsonl" {
                if let d = (try? f.resourceValues(forKeys: [.creationDateKey]))?.creationDate { add("claude", on: d) }
            }
        }
        // Codex: sessions/YYYY/MM/DD/rollout-….jsonl(.zst)
        let codex = home.appendingPathComponent(".codex/sessions")
        if let e = fm.enumerator(at: codex, includingPropertiesForKeys: nil) {
            for case let f as URL in e where f.lastPathComponent.hasPrefix("rollout-") {
                let parts = f.deletingLastPathComponent().pathComponents.suffix(3).joined(separator: "-")
                if let d = Self.dayFormat.date(from: parts) { add("codex", on: d) }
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
