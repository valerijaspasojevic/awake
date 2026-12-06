// The `awake` command-line tool. Same binary as the app; talks to the running app via
// distributed notifications and reads its status file. `awake run` works even without the app.
import AppKit
import IOKit.pwr_mgt

enum CLI {
    static let commands: Set<String> = ["help", "--help", "-h", "version", "--version", "status", "on", "off", "run", "wait", "hold", "release", "hook", "agents", "usage", "statusline", "todo", "note", "stats", "map"]

    static let usage = """
    awake: keep your Mac awake while you (or your AI agents) work.

    Usage:
      awake status [--json]           What's keeping the Mac awake right now
      awake on [DURATION]             Keep awake (screen on), e.g. `awake on`, `awake on 2h`, `awake on 90m`
      awake off                       Stop keeping awake (clears `on` and all holds)
      awake run [--screen] [--notify] -- CMD...
                                      Keep awake exactly while CMD runs, then exit with its code
                                      (--notify: show a notification when it finishes)
      awake wait [--timeout DURATION] [--quiet]
                                      Block until no agent is working and no task is holding the Mac awake
                                      (exit 0), or until the timeout (exit 2)
      awake hold NAME [DURATION]      Keep awake until `awake release NAME` (default: the app's time limit)
      awake release NAME
      awake agents                    List watched agent names and running agents
      awake agents add|remove NAME... Change which process names count as agents
      awake agents reset              Back to the default list
      awake agents on|off             Turn agent mode on or off
      awake todo [list] [--all] [--json]  Your to-do list (shared with the Awake menu)
      awake todo add TEXT...          Add a to-do (agents: this shows who added it, and in which project)
      awake todo done|undo|rm ID...   Tick off, reopen or delete to-dos
      awake todo clear                Remove completed to-dos
      awake todo open                 Open the to-do window
      awake note [add TEXT | -]       Show the scratchpad, or add a line to it (- reads stdin)
      awake note clear|open           Empty the scratchpad, or open its window
      awake stats [--json]            How many agent sessions you've run: this week, weekly average, all time
      awake usage --check           Why usage doesn't show: checks each step
      awake map [DAYS] [--browser|--no-open]    Open the Agent Map: what your agents did, by project, in your browser
      awake usage [--json]            Claude usage limits (5-hour and weekly), as last reported by Claude Code
      awake hook start|end            For Claude Code hooks (reads the hook's JSON on stdin)
      awake statusline                For Claude Code's status line (set up from the Awake menu)
      awake version

    The screen may turn off while agents, holds and `run` keep the Mac awake (use --screen to keep it on).
    """

    static func main(_ args: [String]) -> Int32 {
        var args = args
        let cmd = args.isEmpty ? "status" : args.removeFirst()
        switch cmd {
        case "help", "--help", "-h": print(usage); return 0
        case "version", "--version": print("awake \(Awake.version)"); return 0
        case "status": return status(json: args.contains("--json"))

        case "on":
            var c = Command(action: "on")
            if let a = args.first { guard let m = minutes(a) else { return fail("Can't read duration '\(a)'. Try 30m, 2h or 1h30m.") }; c.minutes = m }
            return report(send(c))
        case "off":
            guard Status.read() != nil else { print("Awake isn't running, so nothing is keeping the Mac awake."); return 0 }
            return report(send(Command(action: "off")))

        case "hold":
            guard let name = args.first else { return fail("Usage: awake hold NAME [DURATION]") }
            var c = Command(action: "hold", name: name)
            if args.count > 1 { guard let m = minutes(args[1]) else { return fail("Can't read duration '\(args[1])'.") }; c.minutes = m }
            return report(send(c))
        case "release":
            guard let name = args.first else { return fail("Usage: awake release NAME") }
            guard Status.read() != nil else { return 0 }
            return report(send(Command(action: "release", name: name)))

        case "run": return run(args)
        case "wait": return wait(args)
        case "hook": Accounts.rememberCurrent(); hook(args.first ?? ""); return 0   // never fail a hook
        case "statusline": return Usage.statusline()
        case "usage": return args.contains("--check") ? usageCheck() : usage(json: args.contains("--json"))
        case "todo": return todo(args)
        case "note": return note(args)
        case "map":
            let days = args.first.flatMap(Double.init)
            // Plain `awake map`: the app's window (it builds the map itself).
            if days == nil, !args.contains("--no-open"), !args.contains("--browser"), send(Command(action: "map-open")) != nil {
                print("Opening the Agent Map in Awake…"); return 0
            }
            do {
                let r = try AgentMap.build(days: days)
                print("Agent Map: \(r.sessions) sessions, \(r.steps) steps\(days.map { " from the last \(Int($0)) days" } ?? "").")
                print(r.url.path)
                if !args.contains("--no-open") { NSWorkspace.shared.open(r.url) }
                return 0
            } catch { return fail(error.localizedDescription) }
        case "stats":
            let s = AgentStats.load().summary()
            if args.contains("--json") {
                let o: [String: Any] = ["thisWeek": s.thisWeek, "weeklyAverage": (s.weeklyAverage * 10).rounded() / 10, "total": s.total,
                                        "byAgent": Dictionary(uniqueKeysWithValues: s.byAgent), "last12Weeks": s.lastWeeks]
                print(String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
            } else {
                print("This week       \(s.thisWeek)")
                print("Weekly average  " + String(format: "%.1f", s.weeklyAverage))
                print("All time        \(s.total)" + (s.since.map { "  (since \(AgentStats.sinceText($0)))" } ?? ""))
                for (name, n) in s.byAgent { print("  \(AgentStats.display(name))  \(n)") }
                print("Last 12 weeks   " + s.lastWeeks.map(String.init).joined(separator: " "))
            }
            return 0

        case "agents":
            switch args.first {
            case nil: return agents()
            case "add", "remove":
                let names = Array(args.dropFirst())
                guard !names.isEmpty else { return fail("Usage: awake agents \(args[0]) NAME...") }
                guard send(Command(action: "agents-\(args[0])", values: names)) != nil else { return fail(noApp) }
                return agents()
            case "reset":
                guard send(Command(action: "agents-reset")) != nil else { return fail(noApp) }
                return agents()
            case "on", "off":
                return report(send(Command(action: "agent-mode", flag: args[0] == "on")))
            default: return fail("Usage: awake agents [add|remove NAME...|reset|on|off]")
            }
        default:
            return fail("Unknown command '\(cmd)'.\n\n\(usage)")
        }
    }

    // MARK: Commands

    private static func status(json: Bool) -> Int32 {
        guard let s = Status.read() else {
            if json { print(#"{"running": false}"#) } else { print("Awake isn't running. Open it, or use `awake run -- CMD`.") }
            return json ? 0 : 1
        }
        if json { print(String(decoding: try! Awake.encoder.encode(s), as: UTF8.self)); return 0 }
        print("\(s.awake ? "🐟 Awake" : "💤 Not keeping awake"): \(s.summary)")
        if s.awake { print("   Screen: \(s.screenOn ? "stays on" : "can turn off")") }
        if s.lidMode == true { print("   Lid: \(s.lidCanClose == true ? "can be closed, the Mac keeps running" : "closing it sleeps the Mac")") }
        if s.manual { print("   Keep Awake: on\(s.manualUntil.map { " until \(formatTime($0))" } ?? "")") }
        for h in s.holds { print("   Hold: \(h.name) (until \(formatTime(h.until)))") }
        print("   Agent mode: \(s.agentMode ? "on" : "off")\(s.agentMode ? agentSettings(s) : "")")
        for a in s.agents { print("   • \(a.name) (pid \(a.pid)): \(a.working ? "working" : "idle"), \(a.cpuPercent)% CPU") }
        return 0
    }

    private static func todo(_ args: [String]) -> Int32 {
        var args = args
        let sub = args.first.map { $0.hasPrefix("-") ? "list" : args.removeFirst() } ?? "list"
        switch sub {
        case "list", "ls":
            let items = TodoStore.load()
            if args.contains("--json") { print(String(decoding: try! Awake.encoder.encode(items), as: UTF8.self)); return 0 }
            let open = items.filter { !$0.done }, done = items.filter(\.done)
            print(open.isEmpty ? "Nothing to do." : "To-do (\(open.count) open):")
            for t in open { print(todoLine(t)) }
            if args.contains("--all") { if !done.isEmpty { print("Completed:") }; for t in done { print(todoLine(t)) } }
            else if !done.isEmpty { print("(\(done.count) completed: awake todo list --all)") }
            return 0
        case "add":
            var source: String?
            if let i = args.firstIndex(of: "--from"), i + 1 < args.count { source = args[i + 1]; args.removeSubrange(i...(i + 1)) }
            let text = args.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return fail("Usage: awake todo add TEXT...") }
            // Run by an agent? Then show which one, and the project it's working in.
            if source == nil { source = callingAgent() }
            let project = source == nil ? nil : (FileManager.default.currentDirectoryPath as NSString).lastPathComponent
            if !Inbox.canWriteStore { return viaInbox(InboxItem(action: "todo-add", text: text, source: source, project: project), "Added") }
            let t = TodoStore.add(text, source: source, project: project)
            print("Added #\(t.id): \(t.text)")
            return 0
        case "done", "undo", "rm", "remove", "delete":
            let ids = args.compactMap { Int($0.hasPrefix("#") ? String($0.dropFirst()) : $0) }
            guard !ids.isEmpty else { return fail("Usage: awake todo \(sub) ID...") }
            let known = Set(TodoStore.load().map(\.id))
            let direct = Inbox.canWriteStore
            for id in ids {
                if !direct, known.contains(id) {
                    _ = viaInbox(InboxItem(action: sub == "done" ? "todo-done" : sub == "undo" ? "todo-undo" : "todo-rm", id: id), "#\(id)")
                    continue
                }
                guard known.contains(id) else { _ = fail("No to-do #\(id)."); continue }
                if sub == "done" || sub == "undo" { TodoStore.setDone(id, sub == "done") } else { TodoStore.remove(id) }
            }
            return ids.allSatisfy(known.contains) ? 0 : 1
        case "clear":
            TodoStore.clearDone(); return 0
        case "open":
            return send(Command(action: "todo-open")) != nil ? 0 : fail(noApp)
        default:
            return fail("Usage: awake todo [list|add TEXT|done ID|undo ID|rm ID|clear]")
        }
    }

    private static func note(_ args: [String]) -> Int32 {
        var args = args
        let sub = args.isEmpty ? "show" : args.removeFirst()
        switch sub {
        case "show", "cat":
            let n = ScratchStore.load()
            if n.text.isEmpty { print("The scratchpad is empty."); return 0 }
            print(n.text)
            FileHandle.standardError.write(Data("(\(ScratchStore.expiryText(n)))\n".utf8))
            return 0
        case "add":
            var text = args.joined(separator: " ")
            if text.isEmpty || text == "-" {
                guard isatty(0) == 0 else { return fail("Usage: awake note add TEXT   (or pipe text in: … | awake note add -)") }
                text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .newlines)
            }
            guard !text.isEmpty else { return fail("Nothing to add.") }
            if !Inbox.canWriteStore { return viaInbox(InboxItem(action: "note-add", text: text), "Added to the scratchpad") }
            ScratchStore.append(text)
            print("Added to the scratchpad (\(ScratchStore.expiryText(ScratchStore.load()))).")
            return 0
        case "clear":
            ScratchStore.clear(); return 0
        case "open":
            return send(Command(action: "note-open")) != nil ? 0 : fail(noApp)
        default:
            return fail("Usage: awake note [add TEXT | add - | clear | open]")
        }
    }

    /// `awake usage --check`: each step from Claude Code and Codex to the menu, to see where it stops.
    private static func usageCheck() -> Int32 {
        func ok(_ b: Bool) -> String { b ? "✓" : "✗" }
        let ago: (Date) -> String = { d in let m = Int(-d.timeIntervalSinceNow / 60); return m < 1 ? "just now" : m < 120 ? "\(m) min ago" : "\(m / 60) h ago" }
        let here = Bundle.main.executablePath ?? "?"
        print("Awake \(Awake.version) at \(here.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
        if here.contains("/AppTranslocation/") { print("  ✗ running from a temporary copy (opened from Downloads): move Awake to Applications") }
        for a in Accounts.all() {
            print("\nClaude · \(a.name)  (\(a.dir.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")))")
            guard let cmd = Usage.configuredCommand(a) else { print("  ✗ usage meter not set up: Awake menu → Agent Usage → Set Up Usage Meter"); continue }
            let path = String(cmd.dropLast(" statusline".count)).trimmingCharacters(in: CharacterSet(charactersIn: "' "))
            let exists = FileManager.default.isExecutableFile(atPath: path)
            print("  \(ok(exists)) status line runs \(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))\(exists ? "" : " (missing: open Awake once to repair)")")
            if let s = Usage.seen(a) {
                print("  ✓ Claude Code last ran it \(ago(s.at))\(s.claudeVersion.map { " (Claude Code \($0))" } ?? "")")
                print("  \(ok(s.hadLimits)) \(s.hadLimits ? "it sent your limits" : "it sent no limits: needs a subscription login (not an API key) and a recent Claude Code (claude update)")")
            } else if Usage.read(a)?.isEmpty != false {
                print("  ✗ Claude Code hasn't run it yet: start a new Claude Code session and send a message")
            }
            if let u = Usage.read(a), !u.isEmpty { print("  ✓ \(Usage.summary(u)), updated \(ago(u.updated))") }
        }
        print("\nCodex")
        if !CodexUsage.isUsed { print("  – not used on this Mac (no ~/.codex)"); return 0 }
        guard let exe = CodexUsage.executable() else { print("  ✗ Codex CLI not found: brew install codex (or npm i -g @openai/codex)"); return 0 }
        print("  ✓ CLI at \(exe.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
        if let u = CodexUsage.refresh() { print("  ✓ \(Usage.summary(u))\(u.isEmpty ? "nothing used yet" : "")\(u.plan.map { " · \($0) plan" } ?? "")") }
        else { print("  ✗ \(CodexUsage.lastError ?? "no answer")") }
        return 0
    }

    /// In a sandbox that can't write Awake's files: leave the change for the app to make.
    private static func viaInbox(_ item: InboxItem, _ what: String) -> Int32 {
        guard Inbox.drop(item) else {
            return fail("Can't write to Awake's files from here (a sandbox?). Run this command outside the sandbox, or with escalated permissions.")
        }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").isEmpty
        print(running ? "\(what) (sent to the Awake app: this sandbox can't write its files directly)."
                      : "\(what) (queued: it appears when the Awake app is next running).")
        return 0
    }

    private static func todoLine(_ t: Todo) -> String {
        var meta: [String] = []
        if let s = t.source { meta.append(s + (t.project.map { " · \($0)" } ?? "")) }
        let ago = Date().timeIntervalSince(t.created)
        meta.append(ago < 60 ? "just now" : formatDuration(ago) + " ago")
        return "  \(t.done ? "✓" : "○") #\(t.id)  \(t.text)  (\(meta.joined(separator: ", ")))"
    }

    /// The watched agent this command runs under (e.g. "claude"), if any.
    private static func callingAgent() -> String? {
        let watched = Set((Status.read()?.watched ?? Awake.defaultAgents).map { $0.lowercased() })
        var pid = getppid(), hops = 0
        while pid > 1, hops < 32 {
            if let n = Procs.names(pid, comm: "").first(where: { watched.contains($0.lowercased()) }) { return n.lowercased() }
            guard let p = Procs.parent(of: pid) else { break }
            pid = p; hops += 1
        }
        return nil
    }

    private static func usage(json: Bool) -> Int32 {
        let all = Usage.readAll()
        guard !all.isEmpty else {
            if json { print("{}"); return 0 }
            print("No Claude usage yet. Choose Claude Usage → Set Up Usage Meter… in the Awake menu; it shows after Claude's next reply.")
            return 1
        }
        if json {
            // One account: its numbers, as before. Several: an object per account name.
            if all.count == 1 { print(String(decoding: try! Awake.encoder.encode(all[0].usage), as: UTF8.self)); return 0 }
            var obj: [String: UsageSnapshot] = [:]
            for (a, u) in all { obj[a.name] = u }
            print(String(decoding: try! Awake.encoder.encode(obj), as: UTF8.self)); return 0
        }
        for (n, (a, u)) in all.enumerated() {
            if all.count > 1 { print((n > 0 ? "\n" : "") + a.name) }
            for (name, w) in [("5-hour", u.fiveHour), ("Weekly", u.sevenDay), ("Spend", u.spend)] {
                guard let w else { continue }
                print(name.padding(toLength: 7, withPad: " ", startingAt: 0) + Usage.bar(w.usedPercent)
                      + String(format: " %3d%%", Int(w.usedPercent.rounded())) + "  resets " + Usage.resetText(w.resetsAt))
            }
            print("(as of \(formatTime(u.updated)))")
        }
        return 0
    }

    private static func agentSettings(_ s: Status) -> String {
        var parts: [String] = []
        if s.onlyWhenPluggedIn { parts.append("plugged in only") }
        parts.append(s.maxHours > 0 ? "stops after \(s.maxHours) h" : "no time limit")
        if s.ignoreIdleAgents { parts.append("ignores idle agents") }
        return " (" + parts.joined(separator: ", ") + ")"
    }

    private static func agents() -> Int32 {
        guard let s = Status.read() else { return fail(noApp) }
        print("Agent mode: \(s.agentMode ? "on" : "off")")
        print("Watching: \(s.watched.joined(separator: ", "))")
        if s.agents.isEmpty { print("No agents running.") }
        for a in s.agents { print("• \(a.name) (pid \(a.pid)): \(a.working ? "working" : "idle"), \(a.cpuPercent)% CPU") }
        return 0
    }

    /// Hold a power assertion of our own while a child command runs. Works without the app.
    private static func run(_ args: [String]) -> Int32 {
        var args = args
        var screen = false, notify = false
        while let f = args.first, f.hasPrefix("-") {
            args.removeFirst()
            if f == "--" { break }
            if f == "--screen" { screen = true } else if f == "--notify" { notify = true } else { return fail("Unknown option \(f)") }
        }
        guard !args.isEmpty else { return fail("Usage: awake run [--screen] [--notify] -- CMD [ARGS...]") }
        let started = Date()

        var assertion = IOPMAssertionID(0)
        let type = screen ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "awake run: \(args[0])" as CFString, &assertion)
        defer { IOPMAssertionRelease(assertion) }
        let holdName = "run \((args[0] as NSString).lastPathComponent) (\(getpid()))"
        if Status.read() != nil { post(Command(action: "hold", name: holdName, minutes: 7 * 24 * 60, pid: getpid())) }  // show it in the menu
        defer { if Status.read() != nil { post(Command(action: "release", name: holdName)) } }

        // Spawn the command with default signal handling; Ctrl-C reaches it directly through the terminal.
        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr)
        var sigs = sigset_t(); sigemptyset(&sigs)
        for s in [SIGINT, SIGQUIT, SIGTERM, SIGHUP] { sigaddset(&sigs, s) }
        posix_spawnattr_setsigdefault(&attr, &sigs)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGDEF))
        signal(SIGINT, SIG_IGN); signal(SIGQUIT, SIG_IGN)

        let cargs = args.map { strdup($0) } + [nil]
        defer { cargs.forEach { free($0) }; posix_spawnattr_destroy(&attr) }
        var child: pid_t = 0
        let err = posix_spawnp(&child, args[0], nil, &attr, cargs, environ)
        guard err == 0 else { return fail("Can't run '\(args[0])': \(String(cString: strerror(err)))", code: 127) }

        var st: Int32 = 0
        while waitpid(child, &st, 0) == -1 && errno == EINTR {}
        let code: Int32 = st & 0x7f == 0 ? (st >> 8) & 0xff   // exited normally
                                         : 128 + (st & 0x7f)  // killed by a signal
        if notify {
            let took = formatDuration(Date().timeIntervalSince(started))
            let cmd = args.joined(separator: " ")
            notifyUser(code == 0 ? "✅ Finished" : "❌ Failed", code == 0 ? "\(cmd)\nTook \(took)." : "\(cmd)\nExit code \(code) after \(took).")
        }
        return code
    }

    /// Ask the app to show a notification; fall back to AppleScript if the app can't be reached.
    private static func notifyUser(_ title: String, _ body: String) {
        let title = String(title.prefix(120)), body = String(body.prefix(400))
        if send(Command(action: "notify", name: title, values: [body])) != nil { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "on run argv", "-e", "display notification (item 2 of argv) with title (item 1 of argv)", "-e", "end run", title, body]
        try? p.run(); p.waitUntilExit()
    }

    /// Block until nothing (agents, holds, `awake run`) is keeping the Mac awake.
    /// Ignores the agent or `awake run` this command itself runs under, so it can't wait for itself.
    private static func wait(_ args: [String]) -> Int32 {
        var timeout: Int?, quiet = false, i = 0
        while i < args.count {
            switch args[i] {
            case "--quiet", "-q": quiet = true
            case "--timeout":
                guard i + 1 < args.count, let m = minutes(args[i + 1]) else { return fail("Usage: awake wait [--timeout DURATION] [--quiet]") }
                timeout = m; i += 1
            default: return fail("Unknown option \(args[i])")
            }
            i += 1
        }
        guard Status.read() != nil || launchApp() else { return fail(noApp) }

        var mine = Set<pid_t>(), pid = getpid()
        while pid > 1, mine.count < 64, let p = Procs.parent(of: pid) { mine.insert(pid); pid = p }
        let deadline = timeout.map { Date().addingTimeInterval(Double($0) * 60) }
        var last = ""
        while true {
            guard let s = Status.read() else { return fail("The Awake app quit.") }
            let busy = s.agents.filter { $0.working && !mine.contains($0.pid) }.map { "\($0.name) (pid \($0.pid))" }
                     + s.holds.filter { h in !(h.pid.map { mine.contains($0) } ?? false) }.map(\.name)
            if busy.isEmpty {
                if !quiet { print("Nothing is working.") }
                return 0
            }
            let line = "Waiting for: " + busy.joined(separator: ", ")
            if !quiet && line != last { print(line); fflush(stdout); last = line }
            if let deadline, Date() >= deadline {
                if !quiet { FileHandle.standardError.write(Data("Timed out.\n".utf8)) }
                return 2
            }
            sleep(5)
        }
    }

    /// Claude Code hooks: UserPromptSubmit → start, Stop/SessionEnd → end.
    private static func hook(_ phase: String) {
        var session = "session"
        if isatty(0) == 0,
           let obj = try? JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as? [String: Any],
           let id = obj["session_id"] as? String { session = String(id.prefix(8)) }
        let name = "claude \(session)"
        switch phase {
        case "start":
            // Tie the hold to the agent process, so it ends even if the agent crashes.
            let watched = Set((Status.read()?.watched ?? Awake.defaultAgents).map { $0.lowercased() })
            var pid = getppid(), agentPID: pid_t? = nil, hops = 0
            while pid > 1, hops < 32 {
                if Procs.names(pid, comm: "").contains(where: { watched.contains($0.lowercased()) }) { agentPID = pid; break }
                guard let p = Procs.parent(of: pid) else { break }
                pid = p; hops += 1
            }
            if Status.read() != nil { post(Command(action: "hold", name: name, pid: agentPID)) }
            else { _ = send(Command(action: "hold", name: name, pid: agentPID)) }   // starts the app
        case "end":
            if Status.read() != nil { post(Command(action: "release", name: name)) }
        default: break
        }
    }

    // MARK: Talking to the app

    private static let noApp = "Couldn't reach the Awake app. Is it installed in Applications?"

    private static func post(_ c: Command) {
        DistributedNotificationCenter.default().postNotificationName(
            Awake.commandNote, object: String(decoding: try! Awake.encoder.encode(c), as: UTF8.self), userInfo: nil, deliverImmediately: true)
    }

    /// Send a command and wait for the app to confirm it. Starts the app if needed.
    private static func send(_ c: Command) -> Status? {
        if Status.read() == nil {
            guard launchApp() else { return nil }
        }
        post(c)
        for _ in 0..<40 {
            if let s = Status.read(), s.lastCommandID == c.id { return s }
            usleep(100_000)
        }
        return nil
    }

    private static func launchApp() -> Bool {
        // The CLI is usually a symlink into Awake.app/Contents/MacOS; find the bundle from the real path.
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        var size = UInt32(path.count)
        _NSGetExecutablePath(&path, &size)
        let exe = URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
        let bundle = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = bundle.pathExtension == "app" ? ["-g", bundle.path] : ["-g", "-b", Awake.bundleID]
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        for _ in 0..<50 { if Status.read() != nil { return true }; usleep(100_000) }
        return false
    }

    private static func report(_ s: Status?) -> Int32 {
        guard let s else { return fail(noApp) }
        print("\(s.awake ? "🐟" : "💤") \(s.summary)")
        return 0
    }

    private static func minutes(_ text: String) -> Int? {
        if let n = Int(text) { return n > 0 ? n : nil }   // plain number = minutes
        var total = 0, num = ""
        for ch in text.lowercased() {
            if ch.isNumber { num.append(ch) }
            else if let n = Int(num), ch == "h" || ch == "m" { total += ch == "h" ? n * 60 : n; num = "" }
            else { return nil }
        }
        return num.isEmpty && total > 0 ? total : nil
    }

    private static func fail(_ msg: String, code: Int32 = 1) -> Int32 {
        FileHandle.standardError.write(Data((msg + "\n").utf8)); return code
    }
}
