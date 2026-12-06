// The to-do window, on notepad paper: quick add, items in ink (yours) or typewritten (your agents'), a collapsible Completed section, and a holographic seal when everything is done.
import Cocoa
import SwiftUI

final class TodoModel: ObservableObject {
    @Published var items: [Todo] = []
    /// Just ticked off: shown done (✓, struck through) where they are for a moment, then they move to Completed.
    @Published var justDone: Set<Int> = []
    /// Added by an agent while the window is open: typed in letter by letter.
    @Published var typing: Set<Int> = []
    /// Bumped when you tick off the last open item: the DONE sticker lands.
    @Published var celebrate = 0
    private var known: Set<Int> = []
    private var loaded = false
    private var timer: Timer?

    var open: [Todo] { items.filter { !$0.done || justDone.contains($0.id) }.sorted { $0.created > $1.created } }
    var completed: [Todo] { items.filter { $0.done && !justDone.contains($0.id) }.sorted { ($0.doneAt ?? $0.created) > ($1.doneAt ?? $1.created) } }
    var openCount: Int { items.filter { !$0.done }.count }

    /// Picks up items your agents add while the panel is open.
    func startWatching() {
        loaded = false
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.reload() }
    }
    func stopWatching() { timer?.invalidate(); timer = nil }

    func reload() {
        let fresh = TodoStore.load()
        if loaded {
            for t in fresh where t.source != nil && !known.contains(t.id) { typing.insert(t.id) }
        }
        known = Set(fresh.map(\.id)); loaded = true
        if fresh != items { items = fresh }
    }
    func typed(_ id: Int) { typing.remove(id) }
    func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        TodoStore.add(t); reload()
    }
    func toggle(_ t: Todo) {
        let done = !t.done
        TodoStore.setDone(t.id, done)
        if done {
            justDone.insert(t.id)
            if items.filter({ !$0.done && $0.id != t.id }).isEmpty { celebrate += 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
                withAnimation(.easeInOut(duration: 0.25)) { _ = self?.justDone.remove(t.id) }
            }
        } else { justDone.remove(t.id) }
        reload()
    }
    func delete(_ t: Todo) { TodoStore.remove(t.id); reload() }
    func clearDone() { TodoStore.clearDone(); reload() }
}

struct TodoPanel: View {
    @ObservedObject var model: TodoModel
    var copyInstructions: () -> Void
    @State private var draft = ""
    @State private var showCompleted = false
    @State private var copied = false
    @FocusState private var fieldFocused: Bool

    private var allDone: Bool { !model.items.isEmpty && model.openCount == 0 && model.justDone.isEmpty }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PaperBackground()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 120) { Hole(); Hole() }.frame(maxWidth: .infinity).padding(.top, 11)
                header.padding(.horizontal, 20).padding(.top, 8)
                addField.padding(.horizontal, 22).padding(.top, 16)
                if model.items.isEmpty { emptyState } else { list }
                footer.padding(.horizontal, 22).padding(.bottom, 16).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Paper.size.width, height: Paper.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 12)
        .shadow(color: .black.opacity(0.10), radius: 1.5, x: 0, y: 1)
        .padding(Paper.margin)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true } }
    }

    private var header: some View {
        ZStack {
            Text("To-Do").font(Paper.serif(21).italic()).foregroundStyle(Color(nsColor: Paper.ink))
            HStack {
                Text(PanelText.shortDate).font(Paper.mono(9)).tracking(1).lineSpacing(1).foregroundStyle(Paper.grey)
                Spacer()
                if !model.items.isEmpty {
                    Text("\(model.items.filter(\.done).count) / \(model.items.count)")
                        .font(Paper.mono(10)).foregroundStyle(Paper.grey)
                        .help("\(model.openCount) still to do")
                }
            }
        }
    }

    private var addField: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    if draft.isEmpty {
                        Text("Write a to-do…").font(Paper.serif(16).italic()).foregroundStyle(Color.black.opacity(0.3))
                    }
                    TextField("", text: $draft)
                        .textFieldStyle(.plain).font(Paper.serif(16)).foregroundStyle(Color(nsColor: Paper.ink))
                        .focused($fieldFocused)
                        .onSubmit(submit)
                }
                Text("↵").font(Paper.mono(11)).foregroundStyle(Paper.grey).opacity(draft.isEmpty ? 0 : 1)
            }
            Rectangle().fill(Color.black.opacity(fieldFocused ? 0.28 : 0.14)).frame(height: 1)
        }
    }

    private func submit() { model.add(draft); draft = "" }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.open) { t in TodoRow(todo: t, model: model).transition(rowTransition) }
                if allDone {
                    HoloSeal().frame(maxWidth: .infinity).padding(.vertical, 18)
                        .transition(.asymmetric(insertion: .scale(scale: 1.7).combined(with: .opacity), removal: .opacity))
                }
                if !model.completed.isEmpty {
                    HStack(spacing: 6) {
                        Button { withAnimation(.easeOut(duration: 0.25)) { showCompleted.toggle() } } label: {
                            HStack(spacing: 5) {
                                Text("COMPLETED · \(model.completed.count)")
                                Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold))
                                    .rotationEffect(.degrees(showCompleted ? 90 : 0))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        Button("clear") { withAnimation(.easeInOut(duration: 0.22)) { model.clearDone() } }
                            .opacity(showCompleted ? 1 : 0).disabled(!showCompleted)
                    }
                    .buttonStyle(.plain).font(Paper.mono(9.5)).tracking(0.8).foregroundStyle(Paper.grey)
                    .padding(.top, 14).padding(.bottom, 4)
                    if showCompleted {
                        ForEach(model.completed) { t in TodoRow(todo: t, model: model).transition(.opacity) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 10)
            .animation(.easeInOut(duration: 0.25), value: model.items)
            .animation(.spring(response: 0.45, dampingFraction: 0.62), value: allDone)
        }
    }

    private var rowTransition: AnyTransition { .opacity }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Text("Nothing to do.").font(Paper.serif(19).italic()).foregroundStyle(Color(nsColor: Paper.ink).opacity(0.7))
            Text("write one above, or let your\nagents add what they need from you")
                .font(Paper.mono(9.5)).foregroundStyle(Paper.grey).multilineTextAlignment(.center).lineSpacing(2)
            Spacer(); Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("agents can write here too").help("Agents run: awake todo add \"…\"")
            Text("·")
            Button(copied ? "copied" : "copy instructions") {
                copyInstructions(); copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .help("Copies a short instruction for your CLAUDE.md or AGENTS.md, so agents know to add to-dos here")
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain).font(Paper.mono(10)).foregroundStyle(Paper.grey)
    }
}

struct ProgressRing: View {
    var progress: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 3.5)
            Circle().trim(from: 0, to: progress)
                .stroke(Color.green, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if progress >= 1 {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color.green)
            }
        }
        .frame(width: 26, height: 26)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: progress)
    }
}

struct TodoRow: View {
    let todo: Todo
    @ObservedObject var model: TodoModel
    @State private var hovering = false
    @State private var ink: CGFloat = 0         // pen line across the text, 0…1
    @State private var tick: CGFloat = 0        // pen tick in the circle, 0…1
    @State private var scribble: CGFloat = 0    // delete: pen scribble over the text, 0…1
    @State private var leaving = false
    @State private var shown: Int? = nil        // typewriter: letters shown so far (nil = all)
    @State private var caretOn = true

    /// Your own items are written in ink (serif); your agents' are typed (typewriter).
    private var typed: Bool { todo.source != nil }
    private var textFont: Font { typed ? .custom("American Typewriter", size: 14.5) : Paper.serif(16) }

    var body: some View {
        let tint = todo.source.map(agentColor)
        let typingNow = shown != nil
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Button { model.toggle(todo) } label: {
                    ZStack {
                        InkCircle().stroke(Color(nsColor: Paper.ink).opacity(hovering || todo.done ? 0.75 : 0.45), lineWidth: 1.3)
                        HandTick().trim(from: 0, to: tick)
                            .stroke(Color(nsColor: Paper.ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                            .padding(3).offset(x: 1, y: -1)
                    }
                    .frame(width: 15, height: 15)
                    .padding(.top, typed ? 3 : 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(todo.done ? "Mark as not done" : "Mark as done")

                VStack(alignment: .leading, spacing: 4) {
                    (Text(shown.map { String(todo.text.prefix($0)) } ?? todo.text)
                     + Text(typingNow ? "▍" : "").foregroundColor(caretOn ? (tint ?? .accentColor) : .clear))
                        .font(textFont)
                        .foregroundStyle(Color(nsColor: Paper.ink).opacity(todo.done ? 0.45 : 1))
                        .fixedSize(horizontal: false, vertical: true)
                        .overlay(Scribble().trim(from: 0, to: scribble)
                            .stroke(Color(nsColor: Paper.ink).opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)))
                        .overlay(GeometryReader { g in
                            InkStrike(lines: max(1, Int((g.size.height / 19).rounded())))
                                .trim(from: 0, to: ink)
                                .stroke(Color(nsColor: Paper.ink).opacity(0.7), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        })
                    HStack(spacing: 0) {
                        if let source = todo.source, let tint {
                            Text(source + (todo.project.map { " · \($0)" } ?? "")).foregroundStyle(tint.opacity(0.9))
                                .opacity(typingNow ? 0 : 1)
                                .animation(.easeOut(duration: 0.3), value: typingNow)
                            Text("  —  ")
                        }
                        Text(todo.done ? "done " + Self.ago(todo.doneAt ?? todo.created) : Self.ago(todo.created))
                    }
                    .font(Paper.mono(9.5)).foregroundStyle(Paper.grey.opacity(0.85))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: throwAway) {
                    Text("×").font(Paper.mono(14)).foregroundStyle(Paper.grey)
                        .frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain).opacity(hovering && !leaving ? 1 : 0).allowsHitTesting(hovering).help("Delete")
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .padding(.vertical, 10)
            Rectangle().fill(Color.black.opacity(0.075)).frame(height: 1)
        }
        .opacity(leaving ? 0 : 1)
        .offset(x: leaving ? 14 : 0)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .onDisappear { hovering = false }
        .onAppear {
            ink = todo.done ? 1 : 0; tick = todo.done ? 1 : 0
            if model.typing.contains(todo.id) { typeIn() }
        }
        .onChange(of: todo.done) { done in
            if done {
                withAnimation(.easeOut(duration: 0.22).delay(0.02)) { tick = 1 }
                withAnimation(.easeInOut(duration: 0.4).delay(0.16)) { ink = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.18)) { ink = 0; tick = 0 }
            }
        }
    }

    /// Delete: scribble it out with the pen, then the line slips away.
    private func throwAway() {
        guard !leaving, scribble == 0 else { return }
        withAnimation(.easeInOut(duration: 0.32)) { scribble = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { withAnimation(.easeIn(duration: 0.18)) { leaving = true } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.58) { withAnimation(.easeInOut(duration: 0.25)) { model.delete(todo) } }
    }

    /// An agent's item is typed onto the paper, letter by letter.
    private func typeIn() {
        let chars = todo.text.count
        let step = min(0.045, 1.5 / Double(max(chars, 1)))
        shown = 0
        for i in 1...max(chars, 1) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15 + Double(i) * step) { shown = min(i, chars) }
        }
        let doneAt = 0.15 + Double(chars) * step
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { t in
            caretOn.toggle()
            if shown == nil { t.invalidate() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + doneAt + 0.35) { shown = nil; model.typed(todo.id) }
    }

    static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 60 { return "just now" }
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
}

/// Awake is a menu bar app, but while one of its windows is open it shows in the Dock and ⌘Tab, so a window
/// that went behind others can be found again. Each open window holds a claim; the last to close hides the icon.
enum DockPresence {
    private static var claims = Set<ObjectIdentifier>()
    static func claim(_ owner: AnyObject) {
        claims.insert(ObjectIdentifier(owner))
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }
    static func release(_ owner: AnyObject) {
        claims.remove(ObjectIdentifier(owner))
        if claims.isEmpty { DispatchQueue.main.async { if claims.isEmpty { NSApp.setActivationPolicy(.accessory) } } }
    }
    /// Clicking the Dock icon: bring every open window forward.
    static func bringAllForward() {
        NSApp.activate(ignoringOtherApps: true)
        for w in NSApp.windows where w.isVisible && w.canBecomeKey { w.orderFront(nil) }
    }
}

/// A window of notepad paper in the middle of the screen, used by To-Do and Scratchpad. Clicking elsewhere lets
/// it go behind other windows, like any window; Esc, ⌘W or the shortcut while it's in front closes it.
final class CenterWindow: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    var onClose: (() -> Void)?
    var isShown: Bool { panel != nil }

    func toggle(size: NSSize, shadow: Bool = true, content: () -> AnyView) {
        if let p = panel {
            // In front: close it. Behind other windows: bring it forward.
            if p.isVisible && p.alphaValue > 0.5 {
                if p.isKeyWindow && NSApp.isActive { close() } else { NSApp.activate(ignoringOtherApps: true); p.makeKeyAndOrderFront(nil) }
                return
            }
            p.delegate = nil; p.orderOut(nil); p.close(); cleanup()
        }
        let p = FloatingPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = shadow
        p.isMovableByWindowBackground = true
        p.level = .normal
        p.collectionBehavior = [.fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false   // panels hide when the app loses focus by default; we close explicitly instead
        p.delegate = self
        p.onEscape = { [weak self] in self?.close() }
        p.contentView = NSHostingView(rootView: content())
        p.setContentSize(size)
        p.invalidateShadow()
        // Centre on the screen you're using, a little above the middle.
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.midY - p.frame.height / 2 + f.height * 0.08))
        }
        NSApp.activate(ignoringOtherApps: true)
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.14; c.timingFunction = .init(name: .easeOut); p.animator().alphaValue = 1 }
        panel = p
        DockPresence.claim(self)
    }

    /// Fades out, then closes.
    func close() {
        guard let p = panel, !closing else { return }
        closing = true
        let fade = { [weak self] in
            NSAnimationContext.runAnimationGroup({ c in c.duration = 0.12; c.timingFunction = .init(name: .easeIn); p.animator().alphaValue = 0 },
                                                 completionHandler: { p.close(); self?.closing = false })
        }
        // Lets the content play its own goodbye first (the scratchpad folds its paper).
        if let beforeClose { beforeClose(fade) } else { fade() }
    }
    var beforeClose: ((@escaping () -> Void) -> Void)?
    private var closing = false

    func windowWillClose(_ notification: Notification) { cleanup() }
    var contentView: NSView? { panel?.contentView }

    private func cleanup() {
        panel = nil; closing = false
        DockPresence.release(self)
        onClose?()
    }
}

private final class FloatingPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    /// Awake has no Edit menu (it's a menu bar app), so ⌘X/C/V/A/Z would do nothing in text fields.
    /// Send them to the text field directly.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods == .command || mods == [.command, .shift] else { return super.performKeyEquivalent(with: event) }
        let action: Selector?
        switch (event.charactersIgnoringModifiers?.lowercased(), mods.contains(.shift)) {
        case ("x", false): action = #selector(NSText.cut(_:))
        case ("c", false): action = #selector(NSText.copy(_:))
        case ("v", false): action = #selector(NSText.paste(_:))
        case ("a", false): action = #selector(NSText.selectAll(_:))
        case ("z", false): action = Selector(("undo:"))
        case ("z", true):  action = Selector(("redo:"))
        case ("w", false): onEscape?(); return true
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The to-do window.
final class TodoPopover {
    let model = TodoModel()
    private let window = CenterWindow()

    func show(from button: NSStatusBarButton? = nil, copyInstructions: @escaping () -> Void) {
        let opening = !window.isShown
        window.onClose = { [model] in model.stopWatching() }
        window.toggle(size: NSSize(width: Paper.size.width + Paper.margin * 2, height: Paper.size.height + Paper.margin * 2), shadow: false) { AnyView(TodoPanel(model: model, copyInstructions: copyInstructions)) }
        if opening { model.startWatching() }
    }
}

/// A pen line through each line of text, slightly wobbly, drawn left to right.
struct InkStrike: Shape {
    var lines: Int
    func path(in r: CGRect) -> Path {
        var p = Path()
        let lh = r.height / CGFloat(lines)
        for i in 0..<lines {
            let y = r.minY + lh * (CGFloat(i) + 0.56)
            let x0 = r.minX - 2, x1 = r.maxX + 2
            p.move(to: CGPoint(x: x0, y: y + 0.8))
            let steps = 24
            for k in 1...steps {
                let t = CGFloat(k) / CGFloat(steps)
                let wobble = sin(t * 9 + CGFloat(i) * 2) * 0.7 + sin(t * 23) * 0.35
                p.addLine(to: CGPoint(x: x0 + (x1 - x0) * t, y: y + 0.8 - t * 1.6 + wobble))
            }
        }
        return p
    }
}

/// A hand-drawn tick.
struct HandTick: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.55))
        p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.38, y: r.maxY - r.height * 0.05),
                       control: CGPoint(x: r.minX + r.width * 0.2, y: r.minY + r.height * 0.8))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.02),
                       control: CGPoint(x: r.minX + r.width * 0.6, y: r.minY + r.height * 0.35))
        return p
    }
}

/// A quick pen scribble back and forth across the text, to cross it out.
struct Scribble: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = max(6, Int(r.width / 9))
        p.move(to: CGPoint(x: r.minX - 2, y: r.midY))
        for k in 0...n {
            let x = r.minX + r.width * CGFloat(k) / CGFloat(n)
            let up = k % 2 == 0
            let jitter = CGFloat(sin(Double(k) * 2.7)) * 2
            p.addLine(to: CGPoint(x: x + jitter, y: up ? r.minY + r.height * 0.2 : r.maxY - r.height * 0.2))
        }
        return p
    }
}

/// A hand-drawn circle (checkbox), slightly uneven like ink.
struct InkCircle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), rad = min(r.width, r.height) / 2
        for k in 0...64 {
            let t = CGFloat(k) / 64 * 2 * .pi * 1.06 - 0.4
            let wobble = 1 + 0.045 * sin(t * 3 + 1) + 0.02 * sin(t * 7)
            let pt = CGPoint(x: c.x + cos(t) * rad * wobble, y: c.y + sin(t) * rad * wobble * 0.97)
            k == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

/// "All done": a holographic foil seal. It tilts toward the pointer, and the foil's colours and highlight move with it.
struct HoloSeal: View {
    @State private var pointer: CGPoint?        // -1…1 in each direction, nil when the pointer is away
    private let size: CGFloat = 170
    private static let foil = PaperAssets.image("holo-foil")

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            // With no pointer, the foil drifts slowly on its own.
            let p = pointer ?? CGPoint(x: sin(t * 0.7) * 0.55, y: cos(t * 0.5) * 0.45)
            seal(p)
        }
        .frame(width: size + 20, height: size + 20)
        .onContinuousHover { phase in
            switch phase {
            case .active(let loc):
                withAnimation(.easeOut(duration: 0.12)) {
                    pointer = CGPoint(x: (loc.x / (size + 20)) * 2 - 1, y: (loc.y / (size + 20)) * 2 - 1)
                }
            case .ended:
                withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { pointer = nil }
            }
        }
        .help("All done")
    }

    private func seal(_ p: CGPoint) -> some View {
        let shape = Scallop(bumps: 20, depth: 0.07)
        return ZStack {
            // The foil: a real foil photo, shifted and hue-turned by the viewing angle…
            Group {
                if let f = Self.foil { Image(nsImage: f).resizable().scaledToFill() }
                else { AngularGradient(colors: [.pink, .orange, .yellow, .mint, .cyan, .purple, .pink], center: .center) }
            }
            .frame(width: size * 1.5, height: size * 1.5)
            .offset(x: p.x * 28, y: p.y * 28)
            .hueRotation(.degrees(p.x * 18 + p.y * 12))
            .saturation(0.85)
            .overlay(Color.white.opacity(0.12))     // a little silver, like real foil
            // …a thin-film sheen sweeping across…
            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear, .white.opacity(0.3), .clear],
                           startPoint: UnitPoint(x: 0.5 + p.x * 0.6 - 0.5, y: 0), endPoint: UnitPoint(x: 0.5 + p.x * 0.6 + 0.5, y: 1))
                .blendMode(.overlay)
            // …and a bright highlight where the light hits.
            RadialGradient(colors: [.white.opacity(0.75), .white.opacity(0)], center: UnitPoint(x: 0.5 + p.x * 0.45, y: 0.5 + p.y * 0.45),
                           startRadius: 0, endRadius: size * 0.55)
                .blendMode(.softLight)

            // Printed on the foil.
            Circle().stroke(Color.black.opacity(0.55), lineWidth: 0.8).frame(width: size * 0.64, height: size * 0.64)
            RingText(text: "NOTHING LEFT TO DO  ✦  NOTHING LEFT TO DO  ✦  ", radius: size * 0.375)
                .font(Paper.mono(7.5)).foregroundStyle(Color.black.opacity(0.6))
            VStack(spacing: 2) {
                Image(systemName: "sparkle").font(.system(size: 14, weight: .semibold))
                Text("DONE").font(.system(size: 30, weight: .heavy, design: .serif)).tracking(1)
                Text("ALL CLEAR").font(Paper.mono(7.5)).tracking(2)
            }
            .foregroundStyle(Color.black.opacity(0.82))
            .blendMode(.multiply)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.stroke(Color.white.opacity(0.95), lineWidth: 3))
        .shadow(color: .black.opacity(0.08), radius: 3, x: -p.x * 2, y: 2 - p.y * 1.5)
        .rotation3DEffect(.degrees(Double(-p.y) * 16), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .rotation3DEffect(.degrees(Double(p.x) * 16), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
    }
}

/// A scalloped seal outline.
struct Scallop: Shape {
    var bumps: Int, depth: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), R = min(r.width, r.height) / 2
        for k in 0...720 {
            let t = CGFloat(k) / 720 * 2 * .pi
            let rad = R * (1 - depth * (0.5 - 0.5 * cos(CGFloat(bumps) * t)))
            let pt = CGPoint(x: c.x + cos(t) * rad, y: c.y + sin(t) * rad)
            k == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }
}

/// Text set around a circle.
struct RingText: View {
    let text: String, radius: CGFloat
    var body: some View {
        let chars = Array(text)
        ZStack {
            ForEach(chars.indices, id: \.self) { i in
                Text(String(chars[i]))
                    .offset(y: -radius)
                    .rotationEffect(.degrees(Double(i) / Double(chars.count) * 360))
            }
        }
    }
}
