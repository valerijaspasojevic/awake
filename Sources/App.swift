// The menu bar app: holds the power assertion and decides when the Mac should stay awake.
import Cocoa
import IOKit.pwr_mgt
import ApplicationServices
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    enum Level { case none, system, display }
    struct Hold { var until: Date; var pid: pid_t? }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let d = UserDefaults.standard
    private let tracker = AgentTracker()
    private let keyboardLock = KeyboardLock()
    private let updater = Updater()
    private let breaks = BreakReminder()
    private let breathing = BreathingSession()
    private let todos = TodoPopover()
    private let scratch = ScratchWindow()
    private var scratchTimer: Timer?
    private var sessions: [AgentSession] = []
    private var usage: UsageSnapshot?          // the account used most recently: what the menu bar shows
    private var usages: [(account: ClaudeAccount, usage: UsageSnapshot)] = []
    private var codexUsage: UsageSnapshot?
    private var codexRefreshing = false
    private var codexTried: Date?
    /// What the menu bar's number is: "claude" (the account used last), "codex", or "all" (the highest).
    private var usageBarSource: String { get { d.string(forKey: "usageBarSource") ?? "claude" } set { d.set(newValue, forKey: "usageBarSource") } }
    private var assertionID: IOPMAssertionID = 0
    private var level: Level = .none
    private var holds: [String: Hold] = [:]
    private var agents: [AgentTracker.Agent] = []
    private var stats = AgentStats.load()
    private var autoSince: Date?
    private var paused: String?
    private var summary = ""
    private var detail: String?
    private var tickTimer: Timer?
    private var inboxTimer: Timer?
    private var hotKeys: HotKeys?
    private let mapWindow = MapWindow()
    private let shortcutsWindow = ShortcutsWindow()

    private func selector(_ a: ShortcutAction) -> Selector {
        switch a {
        case .keepAwake: #selector(toggleAwake)
        case .todo: #selector(showTodos)
        case .scratchpad: #selector(showScratchpad)
        case .agentMap: #selector(openAgentMap)
        case .jiggle: #selector(toggleJiggle)
        }
    }

    /// (Re)registers your shortcuts from any app.
    private func registerShortcuts() {
        hotKeys?.unregisterAll()
        for a in ShortcutAction.allCases {
            guard let s = Shortcuts.get(a) else { continue }
            let sel = selector(a)
            hotKeys?.register(s) { [weak self] in _ = self?.perform(sel) }
        }
    }

    @objc private func showShortcuts() { shortcutsWindow.show() }
    private var jiggleTimer: Timer?
    private var lastCommandID: String?
    private var hotSince: Date?             // when the Mac started running hot (thermal state serious or worse)
    private var hotNotified = false
    private var busySince: [pid_t: Date] = [:]   // agents using lots of CPU, and since when
    private var busyNotified: Set<pid_t> = []

    /// Hot for this long while keeping awake → notify, and pause agents and holds if the setting is on.
    static let hotLimit: TimeInterval = 10 * 60
    /// One agent using this many cores for `busyLimit` → notify (it may be stuck in a loop).
    static let busyCores = 2.0
    static let busyLimit: TimeInterval = 30 * 60

    // MARK: Settings

    private var manualOn: Bool { get { d.bool(forKey: "awake") } set { d.set(newValue, forKey: "awake") } }
    private var manualUntil: Date? { get { d.object(forKey: "until") as? Date } set { d.set(newValue, forKey: "until") } }
    private var agentMode: Bool { get { d.bool(forKey: "agentMode") } set { d.set(newValue, forKey: "agentMode") } }
    private var agentScreen: Bool { get { d.bool(forKey: "agentScreen") } set { d.set(newValue, forKey: "agentScreen") } }
    private var ignoreIdle: Bool { get { d.bool(forKey: "ignoreIdle") } set { d.set(newValue, forKey: "ignoreIdle") } }
    private var pluggedInOnly: Bool { get { d.bool(forKey: "pluggedInOnly") } set { d.set(newValue, forKey: "pluggedInOnly") } }
    private var maxHours: Int { get { d.integer(forKey: "maxHours") } set { d.set(newValue, forKey: "maxHours") } }
    private var lidMode: Bool { get { d.bool(forKey: "lidMode") } set { d.set(newValue, forKey: "lidMode") } }
    /// Whether we turned lid sleep off. Persisted, so a relaunch after a crash turns it back on.
    private var lidApplied: Bool { get { d.bool(forKey: "lidApplied") } set { d.set(newValue, forKey: "lidApplied") } }
    private var lidNote: String?
    private var usageInBar: Bool { get { d.bool(forKey: "usageInBar") } set { d.set(newValue, forKey: "usageInBar") } }
    private var pauseWhenHot: Bool { get { d.bool(forKey: "pauseWhenHot") } set { d.set(newValue, forKey: "pauseWhenHot") } }
    private var watched: [String] { get { d.stringArray(forKey: "watched") ?? Awake.defaultAgents } set { d.set(newValue, forKey: "watched") } }

    // MARK: Lifecycle

    /// Clicking Awake in the Dock (shown while one of its windows is open) brings its windows forward.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DockPresence.bringAllForward(); return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        d.register(defaults: ["agentMode": true, "ignoreIdle": true, "pluggedInOnly": true, "maxHours": 12, "agentScreen": false,
                              "pauseWhenHot": true, "autoUpdateCheck": true, "usageInBar": true])
        UNUserNotificationCenter.current().delegate = self
        // Wipe the scratchpad once it has expired, even if you never open it again.
        _ = ScratchStore.load()
        scratchTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in _ = ScratchStore.load() }
        let menu = NSMenu(); menu.delegate = self
        statusItem.menu = menu

        DistributedNotificationCenter.default().addObserver(self, selector: #selector(onCommand(_:)), name: Awake.commandNote,
                                                            object: nil, suspensionBehavior: .deliverImmediately)
        keyboardLock.onChange = { [weak self] in self?.refreshIcon() }
        if d.bool(forKey: "jiggle") { startJiggle(prompt: false) }
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.update() }
        updater.onFound = { r in Notifier.post("Awake \(r.version) is available", "Choose Install Update in the Awake menu.") }
        updater.start()
        breaks.start()
        Notifier.refresh()
        Usage.repairSetUps()   // a usage meter set up from a copy of Awake that has since moved
        breathing.onEnd = { [weak self] in self?.endBreathing() }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
        // ⌃⌥ + the menu's letters, from any app.
        hotKeys = HotKeys()
        registerShortcuts()
        shortcutsWindow.onChange = { [weak self] in self?.registerShortcuts() }
        shortcutsWindow.onRecording = { [weak self] recording in
            if recording { self?.hotKeys?.unregisterAll() } else { self?.registerShortcuts() }
        }
        // Changes that sandboxed agents left for the app (see Inbox).
        Inbox.drain()
        inboxTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in Inbox.drain() }
        tick()
    }

    // Show our notifications even though Awake is a menu bar app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    func applicationWillTerminate(_ notification: Notification) {
        keyboardLock.unlock()
        applyLid(false)
        setLevel(.none, reason: "")
        try? FileManager.default.removeItem(at: Awake.statusURL)
    }

    private func tick() {
        agents = agentMode ? tracker.scan(watched: watched, ignoreIdle: ignoreIdle) : []
        sessions = Sessions.list(agents: agents)
        let accountOf = Dictionary(sessions.map { ($0.pid, $0.account) }, uniquingKeysWith: { a, _ in a })
        if agentMode, stats.record(agents.map { ($0.pid, $0.name, AgentStats.label($0.name, account: accountOf[$0.pid] ?? nil)) }) { stats.save() }
        readUsage()
        refreshCodexUsage()
        watchCPU()
        watchUsage()
        update()
    }

    // MARK: Guards

    /// Warn once about an agent that has kept several cores busy for a long time: probably a runaway loop.
    private func watchCPU() {
        let now = Date()
        let alive = Set(agents.map(\.pid))
        busySince = busySince.filter { alive.contains($0.key) }
        busyNotified = busyNotified.filter { alive.contains($0) }
        for a in agents {
            guard a.cpuPercent >= Self.busyCores * 100 else { busySince[a.pid] = nil; continue }
            let since = busySince[a.pid] ?? now
            busySince[a.pid] = since
            if now.timeIntervalSince(since) >= Self.busyLimit, !busyNotified.contains(a.pid) {
                busyNotified.insert(a.pid)
                Notifier.post("\(a.name) has been very busy for \(formatDuration(now.timeIntervalSince(since)))",
                              "It's using \(Int(a.cpuPercent))% CPU (pid \(a.pid)). If that's unexpected, it may be stuck in a loop.")
            }
        }
    }

    private func readUsage() {
        usages = Usage.readAll()
        codexUsage = CodexUsage.read()
        let claude = usages.max { $0.usage.updated < $1.usage.updated }?.usage
        switch usageBarSource {
        case "codex": usage = codexUsage
        case "all": usage = ([claude, codexUsage].compactMap { $0 }).max { ($0.fiveHour?.usedPercent ?? -1) < ($1.fiveHour?.usedPercent ?? -1) }
        default: usage = claude
        }
    }

    /// Codex's limits come from asking Codex (see CodexUsage), every 5 minutes, off the main thread.
    private func refreshCodexUsage(ifOlderThan age: TimeInterval = 300) {
        guard !codexRefreshing, CodexUsage.isUsed else { return }
        if let u = codexUsage ?? CodexUsage.read(), Date().timeIntervalSince(u.updated) < age { return }
        if let t = codexTried, Date().timeIntervalSince(t) < max(age, 120) { return }   // failing: try again later, not every tick
        codexTried = Date()
        codexRefreshing = true
        DispatchQueue.global(qos: .utility).async {
            CodexUsage.refresh()
            DispatchQueue.main.async { self.codexRefreshing = false; self.readUsage(); self.watchUsage(); self.update() }
        }
    }

    /// Notify once per window when Claude usage passes 80% and 95%, for each account.
    private func watchUsage() {
        var told = Set(d.stringArray(forKey: "usageAlerted") ?? [])
        let several = usages.count > 1
        var meters: [(key: String, who: String, usage: UsageSnapshot)] =
            usages.map { (account, u) in (account.key, several ? "Claude (\(account.name))" : "Claude", u) }
        if let c = codexUsage { meters.append(("codex", "Codex", c)) }
        for (key, who, u) in meters {
            for (name, w) in [("5-hour", u.fiveHour), ("weekly", u.sevenDay), ("spend", u.spend)] {
                guard let w else { continue }
                for level in [95.0, 80.0] where w.usedPercent >= level {
                    let id = "\(key)\(name)-\(Int(level))-\(Int(w.resetsAt.timeIntervalSince1970))"
                    if !told.contains(id) {
                        told.insert(id)
                        Notifier.post("\(who): \(Int(w.usedPercent.rounded()))% of your \(name) limit used", "It resets at \(Usage.resetText(w.resetsAt)).")
                    }
                    break   // only the highest level reached
                }
            }
        }
        d.set(Array(told.sorted().suffix(60)), forKey: "usageAlerted")
    }

    /// Tracks how long the Mac has been running hot. Returns true once it has been hot for `hotLimit`.
    private func checkHeat(_ now: Date) -> Bool {
        let state = ProcessInfo.processInfo.thermalState
        if state == .serious || state == .critical { if hotSince == nil { hotSince = now } }
        else { hotSince = nil; hotNotified = false }
        return hotSince.map { now.timeIntervalSince($0) >= Self.hotLimit } ?? false
    }

    // MARK: Decide

    private func update() {
        let now = Date()
        if let u = manualUntil, u <= now { manualOn = false; manualUntil = nil }
        holds = holds.filter { _, h in h.until > now && (h.pid.map { kill($0, 0) == 0 || errno == EPERM } ?? true) }

        let working = agents.filter(\.working)
        let autoWanted = !working.isEmpty || !holds.isEmpty
        if !autoWanted { autoSince = nil } else if autoSince == nil { autoSince = now }

        let hot = checkHeat(now)
        paused = nil
        if autoWanted && !manualOn {
            if pluggedInOnly && Procs.onBattery() { paused = "Paused: on battery" }
            else if pauseWhenHot && hot { paused = "Paused: Mac running hot" }
            else if maxHours > 0, let s = autoSince, now.timeIntervalSince(s) > Double(maxHours) * 3600 { paused = "Stopped after the \(maxHours) h limit" }
        }
        let auto = autoWanted && paused == nil

        if hot && !hotNotified && (manualOn || autoWanted) {
            hotNotified = true
            let top = agents.max { $0.cpuPercent < $1.cpuPercent }.map { " \($0.name) is using \(Int($0.cpuPercent))% CPU." } ?? ""
            Notifier.post("Your Mac has been running hot for \(formatDuration(now.timeIntervalSince(hotSince!)))",
                          (manualOn ? "Keep Awake stays on because you turned it on." :
                           pauseWhenHot ? "Awake stopped keeping it awake, so it can sleep." : "Awake is still keeping it awake.") + top)
        }

        // What's keeping the Mac awake, in words.
        var reasons: [String] = []
        if !working.isEmpty {
            let names = Array(Set(working.map(\.name))).sorted().joined(separator: ", ")
            reasons.append(working.count == 1 ? "1 agent working (\(names))" : "\(working.count) agents working (\(names))")
        }
        if !holds.isEmpty { reasons.append(holds.count == 1 ? "1 task (\(holds.keys.first!))" : "\(holds.count) tasks") }

        if manualOn {
            summary = manualUntil.map { "Keeping awake until \(formatTime($0))" } ?? "Keeping awake"
            detail = reasons.isEmpty ? nil : reasons.joined(separator: " · ")
            setLevel(.display, reason: summary)
        } else if auto {
            summary = reasons.joined(separator: " · ")
            detail = agentScreen ? "Screen stays on" : "Screen can turn off, Mac stays awake"
            setLevel(agentScreen ? .display : .system, reason: summary)
        } else {
            summary = paused ?? "Off: Mac sleeps normally"
            detail = paused != nil ? reasons.joined(separator: " · ") : (agentMode ? "Watching for agents" : nil)
            setLevel(.none, reason: "")
        }
        updateLid()
        refreshIcon()
        writeStatus()
    }

    // MARK: Lid-closed mode

    /// Lid sleep is off only while Awake keeps the Mac awake, it isn't hot, and the battery isn't low.
    private func updateLid() {
        lidNote = nil
        var want = lidMode && level != .none
        if want {
            let thermal = ProcessInfo.processInfo.thermalState
            if thermal == .serious || thermal == .critical { want = false; lidNote = "Closing the lid sleeps the Mac (running hot)" }
            else if Procs.onBattery(), let pct = LidMode.batteryPercent(), pct < 20 { want = false; lidNote = "Closing the lid sleeps the Mac (battery below 20%)" }
            else { lidNote = "Safe to close the lid" }
        }
        applyLid(want)
    }

    private func applyLid(_ want: Bool) {
        guard want != lidApplied else { return }
        if LidMode.set(want) { lidApplied = want; return }
        if want {
            lidMode = false; lidNote = nil
            Notifier.post("Lid-closed mode is off", "Awake couldn't change the lid setting. Turn it on again from the Awake menu.")
        } else {
            lidApplied = false
            Notifier.post("Couldn't turn lid sleep back on", "Run this in Terminal: sudo pmset -a disablesleep 0")
        }
    }

    @objc private func toggleLidMode() {
        if lidMode { lidMode = false; update(); return }
        if !LidMode.permissionInstalled {
            let a = NSAlert()
            a.messageText = "Keep running with the lid closed?"
            a.informativeText = "A MacBook sleeps when you close the lid, whatever apps ask. With this on, Awake turns that off while it's "
                + "keeping your Mac awake, and back on as soon as it stops.\n\n"
                + "Awake asks for your password once, to allow itself one command: pmset disablesleep.\n\n"
                + "It pauses when the Mac runs hot or the battery is below 20%. Never put a running Mac in a bag."
            a.addButton(withTitle: "Continue"); a.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return }
            if let err = LidMode.installPermission() {
                if !err.isEmpty { show("Couldn't turn on lid-closed mode", err) }
                return
            }
        }
        lidMode = true; update()
    }

    private func setLevel(_ new: Level, reason: String) {
        if new == level, new == .none { return }
        if assertionID != 0 { IOPMAssertionRelease(assertionID); assertionID = 0 }
        level = new
        let type: String
        switch new {
        case .none: return
        case .system: type = kIOPMAssertionTypePreventUserIdleSystemSleep
        case .display: type = kIOPMAssertionTypePreventUserIdleDisplaySleep
        }
        IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Awake: \(reason)" as CFString, &assertionID)
    }

    // MARK: Commands from the `awake` CLI

    @objc private func onCommand(_ note: Notification) {
        guard let s = note.object as? String, let c = try? Awake.decoder.decode(Command.self, from: Data(s.utf8)) else { return }
        let now = Date()
        switch c.action {
        case "on":
            manualOn = true
            manualUntil = c.minutes.map { now.addingTimeInterval(Double($0) * 60) }
        case "off":
            manualOn = false; manualUntil = nil; holds.removeAll()
        case "hold":
            let minutes = c.minutes ?? (maxHours > 0 ? maxHours * 60 : 24 * 60)
            holds[c.name ?? "task"] = Hold(until: now.addingTimeInterval(Double(minutes) * 60), pid: c.pid)
        case "release":
            holds[c.name ?? "task"] = nil
        case "todo-open":
            showTodos()
        case "note-open":
            showScratchpad()
        case "map-open":
            openAgentMap()
        case "notify":
            Notifier.post(c.name ?? "Awake", c.values?.first ?? "")
        case "agent-mode":
            agentMode = c.flag ?? true
        case "agents-add":
            watched = Array(Set(watched + (c.values ?? []))).sorted()
        case "agents-remove":
            let drop = Set(c.values ?? []); watched = watched.filter { !drop.contains($0) }
        case "agents-reset":
            d.removeObject(forKey: "watched")
        default: break   // ping
        }
        lastCommandID = c.id
        if c.action.hasPrefix("agent") { tick() } else { update() }
    }

    private func writeStatus() {
        let s = Status(pid: getpid(), version: Awake.version, updated: Date(), lastCommandID: lastCommandID,
                       awake: level != .none, screenOn: level == .display, summary: summary, paused: paused,
                       manual: manualOn, manualUntil: manualUntil, agentMode: agentMode,
                       agents: agents.map { AgentInfo(name: $0.name, pid: $0.pid, working: $0.working, cpuPercent: $0.cpuPercent) },
                       holds: holds.map { HoldInfo(name: $0.key, until: $0.value.until, pid: $0.value.pid) }.sorted { $0.name < $1.name },
                       watched: watched, onlyWhenPluggedIn: pluggedInOnly, maxHours: maxHours,
                       keepScreenOnForAgents: agentScreen, ignoreIdleAgents: ignoreIdle,
                       lidMode: lidMode, lidCanClose: lidApplied)
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        try? Awake.encoder.encode(s).write(to: Awake.statusURL, options: .atomic)
    }

    // MARK: Menu

    private static var koiCache: [String: NSImage] = [:]
    private static func menuKoi(_ name: String) -> NSImage? {
        if let i = koiCache[name] { return i }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"), let img = NSImage(contentsOf: url),
              let rep = img.representations.first else { return nil }
        img.size = NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)   // drawn at 2x
        img.isTemplate = true
        img.accessibilityDescription = "Awake"
        koiCache[name] = img
        return img
    }

    private func refreshIcon() {
        // The koi: an outline when the Mac may sleep, spotted while keeping it awake, solid when the screen stays on too.
        let koi: String, symbol: String
        switch level {
        case .none: koi = "koi-menu-outline"; symbol = "cup.and.saucer"
        case .system: koi = "koi-menu-spots"; symbol = "cup.and.heat.waves.fill"
        case .display: koi = "koi-menu-filled"; symbol = "cup.and.saucer.fill"
        }
        let locked = keyboardLock.isLocked
        statusItem.button?.image = locked ? NSImage(systemSymbolName: "keyboard.badge.ellipsis", accessibilityDescription: "Awake")
            : (Self.menuKoi(koi) ?? NSImage(systemSymbolName: symbol, accessibilityDescription: "Awake"))
        statusItem.button?.toolTip = locked ? "Awake: keyboard locked for cleaning" : "Awake: " + summary
        if usageInBar, let w = usage?.fiveHour {
            statusItem.length = NSStatusItem.variableLength
            statusItem.button?.imagePosition = .imageLeading
            statusItem.button?.attributedTitle = NSAttributedString(string: " \(Int(w.usedPercent.rounded()))%",
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular)])
        } else {
            statusItem.button?.title = ""
            statusItem.length = NSStatusItem.squareLength
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        Notifier.refresh()      // for the next time the menu opens
        menu.removeAllItems()
        menu.addItem(label(summary, bold: true))
        if let detail, !detail.isEmpty { menu.addItem(label(detail)) }
        if let lidNote { menu.addItem(label(lidNote)) }
        menu.addItem(.separator())

        menu.addItem(item("Keep Awake", #selector(toggleAwake), on: manualOn && manualUntil == nil, shortcut: .keepAwake))
        let forMenu = NSMenu()
        for (title, mins) in [("30 minutes", 30), ("1 hour", 60), ("2 hours", 120), ("4 hours", 240), ("8 hours", 480)] {
            forMenu.addItem(item(title, #selector(awakeFor(_:)), tag: mins))
        }
        menu.addItem(submenu("Keep Awake For", forMenu, on: manualUntil != nil))
        if LidMode.hasLid || lidMode { menu.addItem(item("Keep Running With Lid Closed", #selector(toggleLidMode), on: lidMode)) }
        menu.addItem(.separator())

        menu.addItem(item("Stay Awake While Agents Work", #selector(toggleAgentMode), on: agentMode))
        let s = NSMenu()
        s.addItem(item("Keep Screen On", #selector(toggleAgentScreen), on: agentScreen))
        s.addItem(item("Ignore Idle Agents (10 min)", #selector(toggleIgnoreIdle), on: ignoreIdle))
        s.addItem(item("Only When Plugged In", #selector(togglePluggedIn), on: pluggedInOnly))
        s.addItem(item("Pause When Mac Runs Hot", #selector(togglePauseWhenHot), on: pauseWhenHot))
        let limit = NSMenu()
        for h in [4, 8, 12, 24, 0] { limit.addItem(item(h == 0 ? "No Limit" : "\(h) hours", #selector(setLimit(_:)), on: maxHours == h, tag: h)) }
        s.addItem(submenu("Stop After", limit))
        s.addItem(.separator())
        s.addItem(item("Watched Agents…", #selector(editWatched)))
        menu.addItem(submenu("Agent Settings", s))
        if let i = sessionsMenuItem() { menu.addItem(i) }
        menu.addItem(usageMenuItem())
        menu.addItem(statsMenuItem())
        menu.addItem(item("Agent Map", #selector(openAgentMap), shortcut: .agentMap))
        menu.addItem(.separator())

        // For you: to-dos (yours and your agents'), break reminder and box breathing.
        let openTodos = TodoStore.load().filter { !$0.done }.count
        menu.addItem(item(openTodos == 0 ? "To-Do" : "To-Do · \(openTodos) open", #selector(showTodos), shortcut: .todo))
        let note = ScratchStore.load()
        menu.addItem(item(note.text.isEmpty ? "Scratchpad" : "Scratchpad · \(ScratchStore.expiryText(note))", #selector(showScratchpad), shortcut: .scratchpad))
        let b = NSMenu()
        b.addItem(item("Off", #selector(setBreak(_:)), on: breaks.minutes == 0, tag: 0))
        for m in BreakReminder.choices { b.addItem(item("Every \(m) min of use", #selector(setBreak(_:)), on: breaks.minutes == m, tag: m)) }
        if let st = breaks.status { b.addItem(.separator()); b.addItem(label(st)) }
        b.addItem(.separator())
        if !Notifier.allowed {
            b.addItem(label("Notifications are off for Awake"))
            b.addItem(item("Turn On in System Settings…", #selector(openNotificationSettings)))
        }
        b.addItem(item("Send a Test Notification", #selector(testNotification)))
        menu.addItem(submenu("Break Reminder", b, on: breaks.minutes > 0))
        let br = NSMenu()
        for c in [4, 6, 8] {
            let secs = c * 16
            br.addItem(item("\(c) cycles · \(secs % 60 == 0 ? "\(secs / 60) min" : String(format: "%d:%02d", secs / 60, secs % 60))", #selector(startBreathing(_:)), tag: c))
        }
        br.addItem(.separator())
        br.addItem(item("Silence Other Apps Too…", #selector(explainFocus), on: FocusShortcuts.available))
        menu.addItem(submenu("Box Breathing", br))
        menu.addItem(.separator())

        menu.addItem(item("Jiggle Mouse", #selector(toggleJiggle), on: jiggleTimer != nil, shortcut: .jiggle))
        menu.addItem(keyboardLock.isLocked
            ? item("Stop Cleaning (\(KeyboardLock.format(keyboardLock.remaining)) left)", #selector(toggleKeyboardLock), on: true)
            : item("Clean Keyboard & Screen (2 min)", #selector(toggleKeyboardLock)))
        menu.addItem(.separator())
        menu.addItem(item("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        menu.addItem(item("Keyboard Shortcuts…", #selector(showShortcuts)))
        menu.addItem(item("Install Command Line Tool…", #selector(installCLI)))
        if let r = updater.available { menu.addItem(item("Install Update (Awake \(r.version))…", #selector(installUpdate))) }
        else { menu.addItem(item("Check for Updates…", #selector(checkForUpdates))) }
        menu.addItem(item("Awake on GitHub", #selector(openGitHub)))
        menu.addItem(NSMenuItem(title: "Quit Awake", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, on: Bool = false, tag: Int = 0, shortcut: ShortcutAction? = nil) -> NSMenuItem {
        let s = shortcut.flatMap(Shortcuts.get)
        let i = NSMenuItem(title: title, action: action, keyEquivalent: s?.key ?? "")
        i.target = self; i.tag = tag; i.state = on ? .on : .off
        if let s, !s.key.isEmpty { i.keyEquivalentModifierMask = s.flags }   // shows your shortcut (it works from any app)
        return i
    }
    private func submenu(_ title: String, _ sub: NSMenu, on: Bool = false) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = sub; i.state = on ? .on : .off; return i
    }
    private func label(_ text: String, bold: Bool = false) -> NSMenuItem {
        let i = NSMenuItem(title: text, action: nil, keyEquivalent: ""); i.isEnabled = false
        if bold { i.attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)]) }
        return i
    }

    // MARK: Actions

    @objc private func toggleAwake() { manualOn = !(manualOn && manualUntil == nil); manualUntil = nil; update() }
    @objc private func awakeFor(_ sender: NSMenuItem) { manualOn = true; manualUntil = Date().addingTimeInterval(Double(sender.tag) * 60); update() }
    @objc private func toggleAgentMode() { agentMode.toggle(); tick() }
    @objc private func toggleAgentScreen() { agentScreen.toggle(); update() }
    @objc private func toggleIgnoreIdle() { ignoreIdle.toggle(); tick() }
    @objc private func togglePluggedIn() { pluggedInOnly.toggle(); update() }
    @objc private func togglePauseWhenHot() { pauseWhenHot.toggle(); update() }
    /// A small capsule filled to `percent`: green, orange from 70%, red from 90%.
    /// "Agent Stats · 5 this week", with this week, the weekly average, all time and the last 12 weeks.
    private func statsMenuItem() -> NSMenuItem {
        let s = stats.summary()
        let sub = NSMenu()
        sub.addItem(label("This week  \(s.thisWeek)"))
        sub.addItem(label("Weekly average  " + (s.weeklyAverage < 10 ? String(format: "%.1f", s.weeklyAverage) : "\(Int(s.weeklyAverage.rounded()))")))
        sub.addItem(label("All time  \(s.total)" + (s.since.map { "  · since \(AgentStats.sinceText($0))" } ?? "")))
        if s.total > 0 {
            let chart = label("Last 12 weeks")
            chart.image = weeksChart(s.lastWeeks)
            sub.addItem(chart)
        }
        if s.byAgent.count > 1 {
            sub.addItem(.separator())
            for (name, n) in s.byAgent { sub.addItem(label("\(AgentStats.display(name))  \(n)")) }
        }
        sub.addItem(.separator())
        sub.addItem(label("Counted from your Claude Code and Codex history,"))
        sub.addItem(label("then each agent Awake sees start"))
        return submenu("Agent Stats · \(s.thisWeek) this week", sub)
    }

    /// Small bars, one per week, this week on the right.
    private func weeksChart(_ weeks: [Int]) -> NSImage {
        NSImage(size: NSSize(width: 96, height: 16), flipped: false) { r in
            let top = max(1, weeks.max() ?? 1), w = r.width / CGFloat(weeks.count)
            for (i, n) in weeks.enumerated() {
                (i == weeks.count - 1 ? NSColor.controlAccentColor : NSColor.secondaryLabelColor).setFill()
                let h = max(1.5, r.height * CGFloat(n) / CGFloat(top))
                NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * w + 1, y: 0, width: w - 2, height: h), xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
    }

    private func usageBar(_ percent: Double) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 8), flipped: false) { r in
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            let p = max(0, min(100, percent))
            (p >= 90 ? NSColor.systemRed : p >= 70 ? .systemOrange : .systemGreen).setFill()
            if p > 0 { NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(8, r.width * p / 100), height: r.height), xRadius: 4, yRadius: 4).fill() }
            return true
        }
    }

    /// "Sessions · 1 needs you, 2 working" with one row per agent; click a row to jump to its terminal.
    private func sessionsMenuItem() -> NSMenuItem? {
        sessions = Sessions.list(agents: agents)
        guard !sessions.isEmpty else { return nil }
        let sub = NSMenu()
        let severalAccounts = Set(sessions.compactMap { $0.account?.name }).count > 1
        for s in sessions {
            let state: String, dot: String, color: NSColor
            switch s.state {
            case .working: state = "working"; dot = "●"; color = .systemGreen
            case .needsYou: state = "needs you"; dot = "●"; color = .systemOrange
            case .idle: state = "idle"; dot = "○"; color = .secondaryLabelColor
            }
            let cpu = agents.first { $0.pid == s.pid }.map { " · \(Int($0.cpuPercent.rounded()))% CPU" } ?? ""
            let text = "\(s.folder) — \(state)" + (s.since.map { " · \(formatAgo($0))" } ?? "") + cpu
                + (severalAccounts ? (s.account.map { " · \($0.name)" } ?? "") : "")
            let i = item(text, #selector(revealSession(_:)), tag: Int(s.pid))
            // The dot is part of the text, so rows line up with the rest of the menu.
            let title = NSMutableAttributedString(string: dot + "  ", attributes: [.foregroundColor: color, .font: NSFont.menuFont(ofSize: 0)])
            title.append(NSAttributedString(string: text, attributes: [.font: NSFont.menuFont(ofSize: 0)]))
            i.attributedTitle = title
            sub.addItem(i)
        }
        let counts: [(AgentSession.State, String)] = [(.needsYou, "needs you"), (.working, "working"), (.idle, "idle")]
        let parts = counts.compactMap { st, word -> String? in
            let n = sessions.filter { $0.state == st }.count
            return n > 0 ? "\(n) \(word)" : nil
        }
        let row = submenu("Sessions · " + parts.joined(separator: ", "), sub)
        // "needs you" in orange (an icon would push the whole section's text sideways).
        let title = NSMutableAttributedString(string: "Sessions · ", attributes: [.font: NSFont.menuFont(ofSize: 0)])
        for (n, part) in parts.enumerated() {
            if n > 0 { title.append(NSAttributedString(string: ", ", attributes: [.font: NSFont.menuFont(ofSize: 0)])) }
            var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 0)]
            if part.hasSuffix("needs you") { attrs[.foregroundColor] = NSColor.systemOrange }
            title.append(NSAttributedString(string: part, attributes: attrs))
        }
        row.attributedTitle = title
        return row
    }

    /// "Agent Usage · 5h 42%": the limits of every Claude account and of Codex, a section each, in a submenu,
    /// with the setup for a Claude account that isn't set up yet. The limits belong to the account, so they include
    /// what the Claude and Codex apps used too.
    private func usageMenuItem() -> NSMenuItem {
        readUsage()
        refreshCodexUsage(ifOlderThan: 60)
        let accounts = Accounts.all(), sub = NSMenu()
        let codex = CodexUsage.isUsed
        let sections = accounts.count + (codex ? 1 : 0), several = sections > 1
        var title = "Agent Usage", short: [String] = []

        func show(_ u: UsageSnapshot, as name: String) {
            if let w = u.fiveHour ?? u.sevenDay ?? u.spend {
                let what = u.fiveHour != nil ? "5h" : u.sevenDay != nil ? "week" : "spend"
                short.append(several ? "\(name) \(Int(w.usedPercent.rounded()))%" : "\(what) \(Int(w.usedPercent.rounded()))%")
            }
            for (label, w) in [("5-hour", u.fiveHour), ("Weekly", u.sevenDay), ("Spend", u.spend)] {
                guard let w else { continue }
                let i = self.label("\(label)  \(Int(w.usedPercent.rounded()))%  · resets \(Usage.resetText(w.resetsAt))")
                i.image = usageBar(w.usedPercent)
                sub.addItem(i)
            }
            if u.isEmpty { sub.addItem(self.label("Nothing used yet")) }
            sub.addItem(self.label("Updated \(formatAgo(u.updated))\(formatAgo(u.updated) == "just now" ? "" : " ago")"))
        }

        for (n, account) in accounts.enumerated() {
            let u = usages.first { $0.account == account }?.usage
            if n > 0 { sub.addItem(.separator()) }
            sub.addItem(label(accounts.count > 1 ? "Claude · \(account.name)" : "Claude", bold: true))
            if let u { show(u, as: accounts.count > 1 ? account.name : "Claude") }
            else if Usage.isSetUp(account) {
                // Set up, no numbers: say why, from what the status line last saw.
                if let seen = Usage.seen(account), !seen.hadLimits {
                    sub.addItem(label("Claude Code runs Awake, but sends no limits"))
                    sub.addItem(label("They come with a Claude subscription login (not an API key)"))
                    sub.addItem(label("and a recent Claude Code: run `claude update`\(seen.claudeVersion.map { " (this one is \($0))" } ?? "")"))
                } else {
                    sub.addItem(label("Shows after Claude Code's next reply"))
                    sub.addItem(label("Claude Code sessions open before the setup need a restart"))
                }
            }
            else { sub.addItem(item(accounts.count > 1 ? "Set Up Usage Meter for \(account.name)…" : "Set Up Usage Meter…", #selector(setUpUsage(_:)), tag: n)) }
        }
        if codex {
            sub.addItem(.separator())
            let plan = codexUsage?.plan.map { " · \($0.capitalized)" } ?? ""
            sub.addItem(label("Codex\(plan)", bold: true))
            if let u = codexUsage { show(u, as: "Codex") }
            else if let e = CodexUsage.lastError { sub.addItem(label(String(e.prefix(70)))) }
            else { sub.addItem(label("Asking Codex…")) }
        }
        if !short.isEmpty { title += " · " + short.joined(separator: " · ") }
        if usages.contains(where: { _ in true }) || codexUsage != nil {
            sub.addItem(.separator())
            sub.addItem(label("Menu Bar Shows", bold: true))
            sub.addItem(item("Nothing", #selector(setUsageBarSource(_:)), on: !usageInBar))
            var choices: [(String, String)] = [("claude", accounts.count > 1 ? "Claude (the account used last)" : "Claude")]
            if codex { choices += [("codex", "Codex"), ("all", "Whichever Is Highest")] }
            for (key, name) in choices {
                let i = item(name, #selector(setUsageBarSource(_:)), on: usageInBar && usageBarSource == key)
                i.representedObject = key
                sub.addItem(i)
            }
        }
        sub.addItem(label("Limits are per account: they include the Claude and Codex apps"))
        return submenu(title, sub)
    }

    @objc private func setUsageBarSource(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String { usageBarSource = key; usageInBar = true } else { usageInBar = false }
        readUsage(); refreshIcon()
    }

    @objc private func toggleUsageInBar() { usageInBar.toggle(); refreshIcon() }
    @objc private func setBreak(_ sender: NSMenuItem) {
        breaks.minutes = sender.tag
        // A reminder is only useful if it can show: ask now, while you're looking, not 45 minutes later.
        if sender.tag > 0 { Notifier.ask { [weak self] ok in if !ok { self?.notificationsOffAlert() } } }
    }
    private func notificationsOffAlert() {
        let a = NSAlert()
        a.messageText = "Notifications are off for Awake"
        a.informativeText = "Turn on Allow Notifications for Awake in System Settings → Notifications, so break reminders can show."
        a.addButton(withTitle: "Open Settings"); a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { Notifier.openSettings() }
    }
    @objc private func openNotificationSettings() { Notifier.openSettings() }
    @objc private func testNotification() {
        Notifier.refresh { [weak self] in
            if Notifier.allowed {
                Notifier.post("Awake can notify you", "Break reminders and other notices will look like this.")
            } else {
                self?.notificationsOffAlert()
            }
        }
    }
    @objc private func startBreathing(_ sender: NSMenuItem) {
        guard !breathing.isRunning else { return }
        Notifier.paused = true
        FocusShortcuts.run(on: true)
        breathing.start(cycles: sender.tag)
    }

    private func endBreathing() {
        FocusShortcuts.run(on: false)
        Notifier.paused = false
    }

    @objc private func explainFocus() {
        let a = NSAlert()
        a.messageText = FocusShortcuts.available ? "Other apps are silenced too" : "Silence other apps while you breathe"
        a.informativeText = "Awake always holds its own notifications while you breathe. macOS doesn't let apps turn on Do Not Disturb, "
            + "but Shortcuts can, and Awake runs two shortcuts if you make them:\n\n"
            + "1. In the Shortcuts app, make a shortcut named \"\(FocusShortcuts.on)\" with the action Set Focus → Do Not Disturb → On.\n"
            + "2. Make another named \"\(FocusShortcuts.off)\" with Set Focus → Do Not Disturb → Off.\n\n"
            + (FocusShortcuts.available ? "Both are there, so breathing silences everything." : "Once both exist, breathing silences everything.")
        a.addButton(withTitle: "OK")
        if !FocusShortcuts.available { a.addButton(withTitle: "Open Shortcuts") }
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    @objc private func showScratchpad() {
        DispatchQueue.main.async { [weak self] in self?.scratch.toggle() }
    }

    @objc private func showTodos() {
        // Let the menu close first, then open the popover under the koi.
        DispatchQueue.main.async { [weak self] in
            guard let self, let button = self.statusItem.button else { return }
            self.todos.show(from: button) { [weak self] in self?.copyTodoInstructions() }
        }
    }

    /// Puts a short "add your to-dos for me here" instruction for CLAUDE.md / AGENTS.md on the clipboard.
    private func copyTodoInstructions() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(TodoStore.agentInstructions(), forType: .string)
    }

    @objc private func revealSession(_ sender: NSMenuItem) { Sessions.reveal(pid_t(sender.tag)) }

    /// Reads every session (a few seconds), writes the page and opens it in your browser.
    @objc private func openAgentMap() {
        mapWindow.onError = { [weak self] in self?.show("Couldn't build the Agent Map", $0) }
        mapWindow.show()
    }

    @objc private func setUpUsage(_ sender: NSMenuItem) {
        let accounts = Accounts.all()
        guard accounts.indices.contains(sender.tag) else { return }
        let account = accounts[sender.tag]
        let a = NSAlert()
        a.messageText = accounts.count > 1 ? "Show the usage limits of your \(account.name) Claude account?" : "Show your Claude usage limits?"
        a.informativeText = "Claude Code reports your plan's 5-hour and weekly limits to its status line. Awake becomes that status line "
            + "(in \(account.settingsShown), with a backup saved next to it) and shows the numbers in the Awake menu.\n\n"
            + "If you already have a status line, it keeps showing: Awake runs it for you.\n\n"
            + "Works with Claude subscriptions (Pro, Max, Team). Nothing leaves your Mac."
        a.addButton(withTitle: "Set Up"); a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        guard let exe = Usage.stableExecutable else {
            show("Move Awake to Applications first", "Awake is running from a temporary copy macOS made because it was opened straight from Downloads. Drag Awake into your Applications folder, open it from there, and set up the usage meter again.")
            return
        }
        if let err = Usage.setUp(account, executable: exe) { show("Couldn't set up the usage meter", err) }
        else { show("Usage meter is set up", "Your limits appear in the Awake menu after Claude's next reply. Claude Code sessions that were already open may need a restart.") }
    }
    @objc private func setLimit(_ sender: NSMenuItem) { maxHours = sender.tag; update() }
    @objc private func openGitHub() { NSWorkspace.shared.open(Awake.repoURL) }

    @objc private func editWatched() {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = watched.joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = "Watched Agents"
        alert.informativeText = "Process names that count as AI agents, separated by commas. Awake keeps the Mac awake while any of them is working."
        alert.accessoryView = field
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Reset to Defaults")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            watched = field.stringValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        case .alertThirdButtonReturn: d.removeObject(forKey: "watched")
        default: return
        }
        tick()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            show("Couldn't change Open at Login", "Add Awake under System Settings → General → Login Items instead.\n\n\(error.localizedDescription)")
        }
    }

    @objc private func installCLI() {
        guard let exe = Usage.stableExecutable, !exe.contains("'"), !exe.contains("\"") else {
            show("Move Awake to Applications first", "Awake is running from a temporary copy macOS made because it was opened straight from Downloads. Drag it into your Applications folder and open it from there.")
            return
        }
        let script = "do shell script \"mkdir -p /usr/local/bin && ln -sf '\(exe)' /usr/local/bin/awake\" with prompt \"Awake wants to install the awake command.\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err {
            if (err[NSAppleScript.errorNumber] as? Int) != -128 { show("Couldn't install the command", "\(err[NSAppleScript.errorMessage] ?? "")") }
        } else {
            show("Command installed", "Open Terminal and try:\n\nawake status\nawake run -- your-long-command\nawake help")
        }
    }

    // MARK: Updates

    @objc private func checkForUpdates() {
        updater.check { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.some): self.installUpdate()
            case .success(.none): self.showUpdateAlert("Awake is up to date", "You have the latest version, \(Awake.version).", buttons: ["OK"])
            case .failure(let e): self.showUpdateAlert("Couldn't check for updates", e.localizedDescription, buttons: ["OK"])
            }
        }
    }

    @objc private func installUpdate() {
        guard let r = updater.available else { return checkForUpdates() }
        let notes = r.notes.count > 600 ? String(r.notes.prefix(600)) + "…" : r.notes
        switch showUpdateAlert("Awake \(r.version) is available", "You have \(Awake.version).\n\n\(notes)",
                               buttons: ["Install and Relaunch", "Later", "Release Notes"]) {
        case .alertFirstButtonReturn:
            updater.install(r) { [weak self] error in
                guard let self else { return }
                if let error {
                    if self.showUpdateAlert("Couldn't install the update", "\(error.localizedDescription)\n\nYou can download it from GitHub instead.",
                                            buttons: ["Open Download Page", "Cancel"]) == .alertFirstButtonReturn { NSWorkspace.shared.open(r.pageURL) }
                } else { self.updater.relaunch() }
            }
        case .alertThirdButtonReturn: NSWorkspace.shared.open(r.pageURL)
        default: break
        }
    }

    /// An alert with a "check automatically" checkbox, so that setting lives where people look for it.
    @discardableResult
    private func showUpdateAlert(_ title: String, _ text: String, buttons: [String]) -> NSApplication.ModalResponse {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        a.showsSuppressionButton = true
        a.suppressionButton?.title = "Check for updates automatically (once a day)"
        a.suppressionButton?.state = updater.automatic ? .on : .off
        NSApp.activate(ignoringOtherApps: true)
        let response = a.runModal()
        updater.automatic = a.suppressionButton?.state == .on
        return response
    }

    private func show(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        NSApp.activate(ignoringOtherApps: true); a.runModal()
    }

    // MARK: Keyboard lock for cleaning (needs Accessibility permission)

    @objc private func toggleKeyboardLock() {
        if keyboardLock.isLocked { keyboardLock.unlock(); return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(opts) else {
            return show("Allow Accessibility", "To lock the keyboard for cleaning, enable Awake in System Settings → Privacy & Security → Accessibility, then try again.\n\nIf Awake is already on there, select it, remove it with −, and add it again (macOS forgets it after an update).")
        }
        if !keyboardLock.lock() {
            CGRequestListenEventAccess()
            show("Allow Input Monitoring", "To lock the keyboard, also enable Awake in System Settings → Privacy & Security → Input Monitoring, then try again.")
        }
    }

    // MARK: Mouse jiggle (keeps chat apps "Active"; needs Accessibility permission)

    @objc private func toggleJiggle() { jiggleTimer == nil ? startJiggle(prompt: true) : stopJiggle() }

    private func startJiggle(prompt: Bool) {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) {
            if prompt { show("Allow Accessibility", "To move the mouse, enable Awake in System Settings → Privacy & Security → Accessibility, then turn Jiggle Mouse on again.") }
            return
        }
        d.set(true, forKey: "jiggle")
        jiggleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            // Only nudge when you've been idle, so it never fights your real mouse.
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            guard idle > 25, let pos = CGEvent(source: nil)?.location else { return }
            for p in [CGPoint(x: pos.x + 1, y: pos.y), pos] {
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
        }
    }

    private func stopJiggle() { jiggleTimer?.invalidate(); jiggleTimer = nil; d.set(false, forKey: "jiggle") }
}
