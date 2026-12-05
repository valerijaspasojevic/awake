// Box breathing: breathe in 4 s, hold 4 s, out 4 s, hold 4 s, for a few cycles. A calm full-screen view with a
// breathing orb, the phase and its countdown, step markers and the time left. Awake's own notifications wait until
// you're done. Esc or Done stops it.
import Cocoa

final class BreathingSession {
    static let phaseLength: TimeInterval = 4
    static let phases = ["Breathe in", "Hold", "Breathe out", "Hold"]
    static let hints = ["Slowly, through your nose", "Keep your lungs full", "Slowly, through your mouth", "Stay empty, relaxed"]

    var isRunning: Bool { !windows.isEmpty }
    var onEnd: (() -> Void)?
    private var windows: [NSWindow] = []
    private var timer: Timer?

    func start(cycles: Int) {
        guard !isRunning else { return }
        let start = Date().addingTimeInterval(1.2)   // a moment to settle before the first breath
        let total = Double(cycles) * 4 * Self.phaseLength
        for screen in NSScreen.screens {
            let w = BreathingWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isReleasedWhenClosed = false
            w.backgroundColor = .black
            w.alphaValue = 0
            let main = screen == NSScreen.main
            let v = BreathingView(start: start, cycles: cycles, total: total, showsExercise: main)
            v.onDone = { [weak self] in self?.stop() }
            w.contentView = v
            w.onEscape = { [weak self] in self?.stop() }
            w.setFrame(screen.frame, display: false)
            w.orderFrontRegardless()
            if main { w.makeKey() }
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first(where: { ($0.contentView as? BreathingView)?.showsExercise == true })?.makeKey()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.8; windows.forEach { $0.animator().alphaValue = 1 } }
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            var finished = false
            for w in self.windows { if let v = w.contentView as? BreathingView { v.needsDisplay = true; finished = finished || v.isFinished } }
            if finished { self.stop() }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        guard isRunning else { return }
        timer?.invalidate(); timer = nil
        let closing = windows; windows = []
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.6; closing.forEach { $0.animator().alphaValue = 0 } },
                                             completionHandler: { closing.forEach { $0.orderOut(nil) } })
        onEnd?()
    }
}

private final class BreathingWindow: NSWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) } }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

final class BreathingView: NSView {
    let start: Date, cycles: Int, total: TimeInterval, showsExercise: Bool
    var onDone: (() -> Void)?
    private var doneRect = NSRect.zero
    private var hoveringDone = false

    init(start: Date, cycles: Int, total: TimeInterval, showsExercise: Bool) {
        self.start = start; self.cycles = cycles; self.total = total; self.showsExercise = showsExercise
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Seconds into the exercise (negative while settling in).
    private var t: TimeInterval { Date().timeIntervalSince(start) }
    /// Finished, plus a couple of seconds to read "Nicely done".
    var isFinished: Bool { t > total + 2.5 }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { hoveringDone = doneRect.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseDown(with event: NSEvent) { if doneRect.contains(convert(event.locationInWindow, from: nil)) { onDone?() } }
    override func resetCursorRects() { addCursorRect(doneRect, cursor: .pointingHand) }

    override func draw(_ dirty: NSRect) {
        let b = bounds, now = t
        drawBackground(b, now)
        guard showsExercise else { return }
        let big = min(150, b.height * 0.16), small = big * 0.47
        let c = NSPoint(x: b.midX, y: b.midY + b.height * 0.07)

        // Where we are: phase 0–3, progress through it, seconds left in it.
        let running = now >= 0 && now < total
        let pt = max(0, min(now, total - 0.001))
        let phase = Int(pt / BreathingSession.phaseLength) % 4
        let within = (pt.truncatingRemainder(dividingBy: BreathingSession.phaseLength)) / BreathingSession.phaseLength
        let cycle = min(cycles, Int(pt / (4 * BreathingSession.phaseLength)) + 1)

        // The orb: grows breathing in, stays full, shrinks breathing out, stays small.
        let ease = { (x: Double) in 0.5 - cos(x * .pi) / 2 }
        var fill: Double
        switch phase { case 0: fill = ease(within); case 1: fill = 1; case 2: fill = 1 - ease(within); default: fill = 0 }
        if now < 0 { fill = 0 }
        if now >= total { fill = 0.35 }
        let r = small + (big - small) * CGFloat(fill)

        // A soft glow that breathes with the orb, then the glowing core.
        radial(at: c, from: r * 0.9, to: r * 2.1, NSColor(red: 0.60, green: 0.92, blue: 0.86, alpha: 0.28 + 0.12 * CGFloat(fill)))
        NSGradient(colors: [NSColor(red: 0.93, green: 0.99, blue: 0.97, alpha: 0.95), NSColor(red: 0.55, green: 0.86, blue: 0.82, alpha: 0.85)])!
            .draw(in: NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), relativeCenterPosition: NSPoint(x: -0.25, y: 0.3))

        // Countdown in the orb.
        let secs = running ? "\(Int(ceil(BreathingSession.phaseLength * (1 - within))))" : (now < 0 ? "" : "✓")
        draw(secs, size: 44, weight: .light, color: NSColor(red: 0.10, green: 0.30, blue: 0.32, alpha: 0.85), centeredAt: NSPoint(x: c.x, y: c.y))

        // Phase and hint.
        let title = now < 0 ? "Get comfortable" : running ? BreathingSession.phases[phase] : "Nicely done"
        let hint = now < 0 ? "Box breathing · 4 seconds each step" : running ? BreathingSession.hints[phase] : "Back to it when you're ready"
        let titleY = c.y - big - 70
        draw(title, size: 34, weight: .semibold, color: .white, centeredAt: NSPoint(x: c.x, y: titleY))
        draw(hint, size: 15, weight: .regular, color: NSColor(white: 1, alpha: 0.6), centeredAt: NSPoint(x: c.x, y: titleY - 36))

        // Step markers: in · hold · out · hold, joined by short lines.
        let steps = ["arrow.up", "pause.fill", "arrow.down", "pause.fill"]
        let gap: CGFloat = 64, y = titleY - 92
        let x0 = c.x - gap * 1.5
        NSColor(white: 1, alpha: 0.18).setFill()
        NSRect(x: x0, y: y - 1, width: gap * 3, height: 2).fill()
        for (i, s) in steps.enumerated() {
            let active = running && i == phase, past = running && i < phase
            let p = NSPoint(x: x0 + CGFloat(i) * gap, y: y), d: CGFloat = active ? 34 : 26
            (active ? NSColor(red: 0.55, green: 0.86, blue: 0.82, alpha: 1) : NSColor(white: past ? 0.45 : 0.25, alpha: 1)).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)).fill()
            if let img = NSImage(systemSymbolName: s, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: active ? 13 : 10, weight: .bold).applying(.init(paletteColors: [active ? NSColor(red: 0.08, green: 0.22, blue: 0.25, alpha: 1) : .white]))) {
                img.draw(in: NSRect(x: p.x - img.size.width / 2, y: p.y - img.size.height / 2, width: img.size.width, height: img.size.height))
            }
        }

        // Top: cycle and time left, in a pill.
        let left = max(0, total - max(0, now))
        let top = "Cycle \(cycle) of \(cycles)   ·   " + String(format: "%d:%02d", Int(ceil(left)) / 60, Int(ceil(left)) % 60)
        let topAttr = attributed(top, size: 14, weight: .medium, color: NSColor(white: 1, alpha: 0.85), mono: true)
        let tw = topAttr.size().width + 32
        let pill = NSRect(x: b.midX - tw / 2, y: b.maxY - 96, width: tw, height: 34)
        NSColor(white: 1, alpha: 0.10).setFill(); NSBezierPath(roundedRect: pill, xRadius: 17, yRadius: 17).fill()
        topAttr.draw(at: NSPoint(x: pill.minX + 16, y: pill.midY - topAttr.size().height / 2))

        // Overall progress, a thin line under the pill.
        let barW: CGFloat = 220, bar = NSRect(x: b.midX - barW / 2, y: pill.minY - 18, width: barW, height: 3)
        NSColor(white: 1, alpha: 0.15).setFill(); NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        NSColor(white: 1, alpha: 0.7).setFill()
        NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: barW * CGFloat(max(0, min(1, now / total))), height: 3), xRadius: 1.5, yRadius: 1.5).fill()

        // Bottom: Done, and a note that notifications wait.
        let doneAttr = attributed("Done", size: 15, weight: .semibold, color: NSColor(red: 0.08, green: 0.22, blue: 0.25, alpha: 1))
        doneRect = NSRect(x: b.midX - 70, y: min(b.minY + 92, y - 100), width: 140, height: 44)
        NSColor(white: 1, alpha: hoveringDone ? 1 : 0.88).setFill(); NSBezierPath(roundedRect: doneRect, xRadius: 22, yRadius: 22).fill()
        doneAttr.draw(at: NSPoint(x: doneRect.midX - doneAttr.size().width / 2, y: doneRect.midY - doneAttr.size().height / 2))
        draw("Notifications are paused · Esc to stop", size: 12, weight: .regular, color: NSColor(white: 1, alpha: 0.45),
             centeredAt: NSPoint(x: b.midX, y: doneRect.minY - 26))
        window?.invalidateCursorRects(for: self)
    }

    /// Deep teal to night blue, with soft light blobs drifting slowly.
    private func drawBackground(_ b: NSRect, _ now: TimeInterval) {
        NSGradient(colors: [NSColor(red: 0.03, green: 0.10, blue: 0.14, alpha: 1), NSColor(red: 0.04, green: 0.20, blue: 0.24, alpha: 1),
                            NSColor(red: 0.05, green: 0.08, blue: 0.18, alpha: 1)])!.draw(in: b, angle: -70)
        let blobs: [(x: Double, y: Double, r: Double, speed: Double, color: NSColor)] = [
            (0.25, 0.70, 0.55, 0.050, NSColor(red: 0.20, green: 0.60, blue: 0.58, alpha: 0.35)),
            (0.78, 0.35, 0.60, 0.037, NSColor(red: 0.18, green: 0.35, blue: 0.62, alpha: 0.32)),
            (0.55, 0.15, 0.45, 0.061, NSColor(red: 0.30, green: 0.55, blue: 0.50, alpha: 0.22)),
        ]
        let m = Double(max(b.width, b.height))
        for (i, blob) in blobs.enumerated() {
            let a = now * blob.speed + Double(i) * 2.1
            let p = NSPoint(x: b.minX + b.width * (blob.x + 0.06 * sin(a)), y: b.minY + b.height * (blob.y + 0.05 * cos(a * 1.3)))
            radial(at: p, from: 0, to: m * blob.r * (1 + 0.04 * sin(a * 0.7)), blob.color)
        }
    }

    /// A radial fade from `color` at radius `r0` to fully transparent at `r1`: light without edges.
    private func radial(at p: NSPoint, from r0: CGFloat, to r1: CGFloat, _ color: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [color.cgColor, color.withAlphaComponent(color.alphaComponent * 0.35).cgColor, color.withAlphaComponent(0).cgColor] as CFArray,
                                 locations: [0, 0.45, 1]) else { return }
        ctx.drawRadialGradient(g, startCenter: p, startRadius: r0, endCenter: p, endRadius: r1, options: [.drawsBeforeStartLocation])
    }

    private func attributed(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, mono: Bool = false) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight),
                                                   .foregroundColor: color])
    }
    private func draw(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, centeredAt p: NSPoint) {
        let a = attributed(s, size: size, weight: weight, color: color)
        a.draw(at: NSPoint(x: p.x - a.size().width / 2, y: p.y - a.size().height / 2))
    }
}

/// Optional: the user's own "Awake Focus On/Off" shortcuts turn Do Not Disturb on and off (apps can't do it directly).
enum FocusShortcuts {
    static let on = "Awake Focus On", off = "Awake Focus Off"
    private static var cache: (when: Date, names: Set<String>)?

    static var available: Bool {
        if cache == nil || Date().timeIntervalSince(cache!.when) > 30 {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); p.arguments = ["list"]
            p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            var names = Set<String>()
            if (try? p.run()) != nil {
                let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                names = Set(out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
            }
            cache = (Date(), names)
        }
        return cache!.names.contains(on) && cache!.names.contains(off)
    }

    static func run(on turnOn: Bool) {
        guard available else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); p.arguments = ["run", turnOn ? on : off]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()   // runs in the background
    }
}
