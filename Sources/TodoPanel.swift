// The to-do popover under the ☕: quick add, open items with who added them, and a collapsible Completed section.
import Cocoa
import SwiftUI

final class TodoModel: ObservableObject {
    @Published var items: [Todo] = []
    private var timer: Timer?

    var open: [Todo] { items.filter { !$0.done }.sorted { $0.created > $1.created } }
    var completed: [Todo] { items.filter(\.done).sorted { ($0.doneAt ?? $0.created) > ($1.doneAt ?? $1.created) } }

    /// Picks up items your agents add while the panel is open.
    func startWatching() {
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.reload() }
    }
    func stopWatching() { timer?.invalidate(); timer = nil }

    func reload() { let fresh = TodoStore.load(); if fresh != items { items = fresh } }
    func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        TodoStore.add(t); reload()
    }
    func toggle(_ t: Todo) { TodoStore.setDone(t.id, !t.done); reload() }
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

    var body: some View {
        VStack(spacing: 0) {
            header
            addField
            Divider().padding(.top, 10)
            if model.items.isEmpty { emptyState } else { list }
            Divider()
            footer
        }
        .frame(width: 360, height: 460)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true } }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("To-Do").font(.system(size: 17, weight: .semibold))
            Text(model.open.isEmpty ? "all done" : "\(model.open.count) open")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Spacer()
            Text("esc").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.4), lineWidth: 1))
                .help("Close")
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
    }

    private var addField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor).font(.system(size: 15))
            TextField("What needs to be done?", text: $draft)
                .textFieldStyle(.plain).font(.system(size: 13))
                .focused($fieldFocused)
                .onSubmit { model.add(draft); draft = "" }
            if !draft.isEmpty {
                Text("⏎").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        .padding(.horizontal, 12)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.open) { t in TodoRow(todo: t, model: model) }
                if !model.completed.isEmpty {
                    HStack {
                        Button { withAnimation(.easeOut(duration: 0.15)) { showCompleted.toggle() } } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                                    .rotationEffect(.degrees(showCompleted ? 90 : 0))
                                Text("Completed").font(.system(size: 12, weight: .semibold))
                                Text("\(model.completed.count)").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        if showCompleted {
                            Button("Clear") { model.clearDone() }.buttonStyle(.plain)
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                    if showCompleted { ForEach(model.completed) { t in TodoRow(todo: t, model: model) } }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "checklist").font(.system(size: 30, weight: .light)).foregroundStyle(.tertiary)
            Text("Nothing to do").font(.system(size: 13, weight: .semibold))
            Text("Add something above, or let your agents add\nwhat they need from you.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(.secondary)
            Text("Your agents can add here too").font(.system(size: 11)).foregroundColor(.secondary)
                .help("Agents run: awake todo add \"…\"")
            Spacer()
            Button(copied ? "Copied ✓" : "Copy agent instructions") {
                copyInstructions(); copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.accentColor)
            .help("Copies a short instruction for your CLAUDE.md or AGENTS.md, so agents know to add to-dos here")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}

struct TodoRow: View {
    let todo: Todo
    @ObservedObject var model: TodoModel
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.15)) { model.toggle(todo) } } label: {
                Image(systemName: todo.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(todo.done ? Color.accentColor : (hovering ? Color.primary.opacity(0.6) : Color.secondary.opacity(0.7)))
            }
            .buttonStyle(.plain).padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(todo.text)
                    .font(.system(size: 13))
                    .strikethrough(todo.done, color: .secondary)
                    .foregroundStyle(todo.done ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    if let source = todo.source {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkle").font(.system(size: 8, weight: .bold))
                            Text(source + (todo.project.map { " · \($0)" } ?? "")).lineLimit(1)
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        .foregroundStyle(Color.accentColor)
                    }
                    Text(Self.ago(todo.done ? (todo.doneAt ?? todo.created) : todo.created))
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            Button { withAnimation(.easeOut(duration: 0.15)) { model.delete(todo) } } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(hovering ? 1 : 0).help("Delete")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hovering ? 0.05 : 0)))
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
    }

    static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 60 { return "just now" }
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
}

/// Shows the to-do panel as a floating window in the middle of the screen (like Spotlight).
/// Esc, the close button or clicking anywhere else closes it.
final class TodoPopover: NSObject, NSWindowDelegate {
    let model = TodoModel()
    private var panel: NSPanel?

    func show(from button: NSStatusBarButton? = nil, copyInstructions: @escaping () -> Void) {
        if let p = panel { p.close(); return }
        let p = TodoWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 460),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.delegate = self
        p.onEscape = { [weak p] in p?.close() }
        p.contentView = NSHostingView(rootView: TodoPanel(model: model, copyInstructions: copyInstructions))
        p.setContentSize(NSSize(width: 360, height: 460))
        p.invalidateShadow()

        // Centre on the screen you're using, a little above the middle.
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.midY - p.frame.height / 2 + f.height * 0.08))
        }
        model.startWatching()
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        panel = p
        closeWhenAppDeactivates()
    }

    /// Clicking into another app closes the window (like Spotlight).
    private var resignObserver: NSObjectProtocol?
    private func closeWhenAppDeactivates() {
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.panel?.close()
        }
    }
    func windowWillClose(_ notification: Notification) {
        model.stopWatching(); panel = nil
        if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
    }
}

private final class TodoWindow: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
