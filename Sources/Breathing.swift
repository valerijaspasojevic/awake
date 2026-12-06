// Box breathing: breathe in 4 s, hold 4 s, out 4 s, hold 4 s, for a few cycles. A calm full-screen view with a
// breathing orb, the phase and its countdown, step markers and the time left. Awake's own notifications wait until
// you're done. Esc or Done stops it.
import Cocoa
import CoreImage

final class BreathingSession {
    static let phaseLength: TimeInterval = 4
    static let phases = ["Breathe in", "Hold", "Breathe out", "Hold"]
    static let hints = ["Slowly, through your nose", "Keep your lungs full", "Slowly, through your mouth", "Stay empty, relaxed"]

    var isRunning: Bool { !windows.isEmpty }
    var onEnd: (() -> Void)?
    private var windows: [NSWindow] = []
    private var views: [BreathingView] = []
    private var ponds: [PondView] = []
    private static let pond = Pond()      // assets and light frames, shared by every screen
    private var timer: Timer?

    func start(cycles: Int) {
        guard !isRunning else { return }
        views = []; ponds = []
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
            let box = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            if Self.pond.isReady {
                let pv = PondView(pond: Self.pond, frame: box.bounds)
                pv.autoresizingMask = [.width, .height]
                box.addSubview(pv); ponds.append(pv)
                v.drawsBackground = false
            }
            v.frame = box.bounds; v.autoresizingMask = [.width, .height]
            box.addSubview(v); views.append(v)
            w.contentView = box
            w.onEscape = { [weak self] in self?.stop() }
            w.setFrame(screen.frame, display: false)
            w.orderFrontRegardless()
            if main { w.makeKey() }
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        views.first(where: { $0.showsExercise })?.window?.makeKey()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.8; windows.forEach { $0.animator().alphaValue = 1 } }
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            var finished = false
            for v in self.views { v.needsDisplay = true; finished = finished || v.isFinished }
            let breath = self.views.first?.currentBreath ?? 0
            for p in self.ponds { p.update(time: Date().timeIntervalSinceReferenceDate, breath: breath) }
            if finished { self.stop() }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        guard isRunning else { return }
        timer?.invalidate(); timer = nil
        let closing = windows; windows = []; views = []; ponds = []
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

    var drawsBackground = true
    var currentBreath: Double { breath(t) }

    /// How full the breath is right now, 0…1 (grows breathing in, shrinks breathing out).
    private func breath(_ now: TimeInterval) -> Double {
        guard now >= 0 else { return 0 }
        guard now < total else { return 0.35 }
        let phase = Int(now / BreathingSession.phaseLength) % 4
        let within = now.truncatingRemainder(dividingBy: BreathingSession.phaseLength) / BreathingSession.phaseLength
        let ease = 0.5 - cos(within * .pi) / 2
        switch phase { case 0: return ease; case 1: return 1; case 2: return 1 - ease; default: return 0 }
    }

    override func draw(_ dirty: NSRect) {
        let b = bounds, now = t
        if drawsBackground { drawBackground(b, now) }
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
        // A lily pad in sunlight: warm light at its heart, pale green at the rim.
        radial(at: c, from: r * 0.9, to: r * 2.1, Pal.cream.withAlphaComponent(0.22 + 0.12 * CGFloat(fill)))
        NSGradient(colors: [Pal.cream.withAlphaComponent(0.96), Pal.lily.withAlphaComponent(0.9)])!
            .draw(in: NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), relativeCenterPosition: NSPoint(x: -0.25, y: 0.3))

        // Countdown in the orb.
        let secs = running ? "\(Int(ceil(BreathingSession.phaseLength * (1 - within))))" : (now < 0 ? "" : "✓")
        draw(secs, size: 44, weight: .light, color: Pal.ink.withAlphaComponent(0.85), shadow: false, centeredAt: NSPoint(x: c.x, y: c.y))

        // Phase and hint.
        let title = now < 0 ? "Get comfortable" : running ? BreathingSession.phases[phase] : "Nicely done"
        let hint = now < 0 ? "Box breathing · 4 seconds each step" : running ? BreathingSession.hints[phase] : "Back to it when you're ready"
        let titleY = c.y - big - 70
        draw(title, size: 36, weight: .medium, color: Pal.cream, serif: true, centeredAt: NSPoint(x: c.x, y: titleY))
        draw(hint, size: 15, weight: .regular, color: Pal.cream.withAlphaComponent(0.75), centeredAt: NSPoint(x: c.x, y: titleY - 38))

        // Step markers: in · hold · out · hold, joined by short lines.
        let steps = ["arrow.up", "pause.fill", "arrow.down", "pause.fill"]
        let gap: CGFloat = 64, y = titleY - 92
        let x0 = c.x - gap * 1.5
        Pal.cream.withAlphaComponent(0.3).setFill()
        NSRect(x: x0, y: y - 1, width: gap * 3, height: 2).fill()
        for (i, s) in steps.enumerated() {
            let active = running && i == phase, past = running && i < phase
            let p = NSPoint(x: x0 + CGFloat(i) * gap, y: y), d: CGFloat = active ? 34 : 26
            (active ? Pal.koi : past ? Pal.lilyDeep : Pal.deep.withAlphaComponent(0.85)).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)).fill()
            if let img = NSImage(systemSymbolName: s, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: active ? 13 : 10, weight: .bold).applying(.init(paletteColors: [Pal.cream]))) {
                img.draw(in: NSRect(x: p.x - img.size.width / 2, y: p.y - img.size.height / 2, width: img.size.width, height: img.size.height))
            }
        }

        // Top: cycle and time left, in a pill.
        let left = max(0, total - max(0, now))
        let top = "Cycle \(cycle) of \(cycles)   ·   " + String(format: "%d:%02d", Int(ceil(left)) / 60, Int(ceil(left)) % 60)
        let topAttr = attributed(top, size: 14, weight: .medium, color: Pal.cream.withAlphaComponent(0.9), mono: true)
        let tw = topAttr.size().width + 32
        let pill = NSRect(x: b.midX - tw / 2, y: b.maxY - 96, width: tw, height: 34)
        Pal.deep.withAlphaComponent(0.45).setFill(); NSBezierPath(roundedRect: pill, xRadius: 17, yRadius: 17).fill()
        topAttr.draw(at: NSPoint(x: pill.minX + 16, y: pill.midY - topAttr.size().height / 2))

        // Overall progress, a thin line under the pill.
        let barW: CGFloat = 220, bar = NSRect(x: b.midX - barW / 2, y: pill.minY - 18, width: barW, height: 3)
        Pal.deep.withAlphaComponent(0.45).setFill(); NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        Pal.koi.setFill()
        NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: barW * CGFloat(max(0, min(1, now / total))), height: 3), xRadius: 1.5, yRadius: 1.5).fill()

        // Bottom: Done, and a note that notifications wait.
        let doneAttr = attributed("Done", size: 15, weight: .semibold, color: Pal.ink, shadow: false)
        doneRect = NSRect(x: b.midX - 70, y: min(b.minY + 92, y - 100), width: 140, height: 44)
        Pal.cream.withAlphaComponent(hoveringDone ? 1 : 0.9).setFill(); NSBezierPath(roundedRect: doneRect, xRadius: 22, yRadius: 22).fill()
        doneAttr.draw(at: NSPoint(x: doneRect.midX - doneAttr.size().width / 2, y: doneRect.midY - doneAttr.size().height / 2))
        draw("Notifications are paused · Esc to stop", size: 12, weight: .regular, color: Pal.cream.withAlphaComponent(0.6),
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

    private func attributed(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, mono: Bool = false,
                            serif: Bool = false, shadow: Bool = true) -> NSAttributedString {
        var font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        if serif, let d = font.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { font = f }
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if shadow {
            let sh = NSShadow(); sh.shadowColor = Pal.deep.withAlphaComponent(0.55); sh.shadowBlurRadius = 8; sh.shadowOffset = .zero
            attrs[.shadow] = sh
        }
        return NSAttributedString(string: s, attributes: attrs)
    }
    private func draw(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, serif: Bool = false, shadow: Bool = true, centeredAt p: NSPoint) {
        let a = attributed(s, size: size, weight: weight, color: color, serif: serif, shadow: shadow)
        a.draw(at: NSPoint(x: p.x - a.size().width / 2, y: p.y - a.size().height / 2))
    }
}

/// Colours taken from the pond: light on the water, lily pads, koi, and the deep water itself.
private enum Pal {
    static let cream = NSColor(red: 0.98, green: 0.95, blue: 0.86, alpha: 1)
    static let lily = NSColor(red: 0.72, green: 0.84, blue: 0.50, alpha: 1)
    static let lilyDeep = NSColor(red: 0.47, green: 0.64, blue: 0.33, alpha: 1)
    static let koi = NSColor(red: 0.95, green: 0.53, blue: 0.22, alpha: 1)
    static let ink = NSColor(red: 0.06, green: 0.24, blue: 0.24, alpha: 1)
    static let deep = NSColor(red: 0.02, green: 0.14, blue: 0.15, alpha: 1)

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

/// The breathing background: an illustrated pond, light rippling over it, and koi gliding about.
/// The light lines are contour lines of slowly moving fractal noise, drawn live, so they drift and
/// reshape like light on water; the water swells a little as you breathe in.
final class Pond {
    private let water: NSImage?
    private let koi: [NSImage]
    private let gw = 640, gh = 400                  // size of the light-line grid (scaled up smoothly)
    static let frameCount = 36, frameStep = 0.008, frameTime = 0.32
    /// The light, worked out ahead of time on a background thread, then played back and forth with cross-fades.
    private var frames: [CGImage] = []
    private let lock = NSLock()

    init() {
        func load(_ name: String, _ ext: String) -> NSImage? {
            if let u = Bundle.main.url(forResource: name, withExtension: ext) { return NSImage(contentsOf: u) }
            if let dir = ProcessInfo.processInfo.environment["AWAKE_ASSETS"] { return NSImage(contentsOfFile: "\(dir)/\(name).\(ext)") }
            return nil
        }
        water = load("pond", "jpg")
        koi = (1...4).compactMap { load("koi-\($0)", "png") }
        guard water != nil else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for i in 0..<Pond.frameCount {
                guard let self, let img = self.caustics(z: Double(i) * Pond.frameStep) else { return }
                self.lock.lock(); self.frames.append(img); self.lock.unlock()
            }
        }
    }

    var isReady: Bool { water != nil }

    /// Light frames worked out so far.
    var lightFrames: [CGImage] { lock.lock(); defer { lock.unlock() }; return frames }
    var waterImage: CGImage? { water?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    var koiImages: [CGImage] { koi.compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) } }

    /// A soft dark silhouette of a fish, for its shadow on the pond floor.
    static func shadow(of img: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: img)
        guard let black = CIFilter(name: "CIColorMatrix"), let blur = CIFilter(name: "CIGaussianBlur") else { return nil }
        black.setValue(ci, forKey: kCIInputImageKey)
        for k in ["inputRVector", "inputGVector", "inputBVector"] { black.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: k) }
        black.setValue(CIVector(x: 0, y: 0, z: 0, w: 0.4), forKey: "inputAVector")
        blur.setValue(black.outputImage, forKey: kCIInputImageKey); blur.setValue(9, forKey: kCIInputRadiusKey)
        let pad: CGFloat = 30
        return ciContext.createCGImage(blur.outputImage!, from: ci.extent.insetBy(dx: -pad, dy: -pad))
    }

    // MARK: light lines from fractal noise

    private func caustics(z: Double) -> CGImage? {
        var px = [UInt8](repeating: 0, count: gw * gh * 4)
        let thickness = 0.05
        for y in 0..<gh {
            for x in 0..<gw {
                let u = Double(x) / Double(gw) * 4.2, v = Double(y) / Double(gh) * 2.7
                // Domain-warped noise, so the lines curl like water.
                let wx = noise(u * 0.9 + 1.7, v * 0.9 + 9.2, z * 0.25), wy = noise(u * 0.9 + 8.3, v * 0.9 + 2.8, z * 0.25)
                let n = fbm(u + 1.8 * wx, v + 1.8 * wy, z)
                let band = abs((n * 5).truncatingRemainder(dividingBy: 1) - 0.5)   // 0 in the middle of a line
                let k = max(0, 1 - band / thickness)
                let a = k * k * (3 - 2 * k)
                let i = (y * gw + x) * 4
                let alpha = UInt8(min(255, a * 255))
                px[i] = UInt8(Double(alpha) * 0.96); px[i + 1] = UInt8(Double(alpha) * 0.94); px[i + 2] = UInt8(Double(alpha) * 0.84)
                px[i + 3] = alpha
            }
        }
        let raw = px.withUnsafeMutableBytes { buf -> CGImage? in
            guard let c = CGContext(data: buf.baseAddress, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return c.makeImage()
        }
        // A touch of blur so the lines read as soft light, not pixels.
        guard let raw, let blur = CIFilter(name: "CIGaussianBlur") else { return raw }
        let input = CIImage(cgImage: raw)
        blur.setValue(input, forKey: kCIInputImageKey); blur.setValue(0.6, forKey: kCIInputRadiusKey)
        guard let out = blur.outputImage?.cropped(to: input.extent) else { return raw }
        return Pond.ci.createCGImage(out, from: input.extent)
    }
    private static let ci = CIContext()
    static var ciContext: CIContext { ci }

    private func fbm(_ x: Double, _ y: Double, _ z: Double) -> Double {
        noise(x, y, z) * 0.7 + noise(x * 2.1, y * 2.1, z * 1.3) * 0.3
    }

    /// Smooth value noise in 3D, 0…1.
    private func noise(_ x: Double, _ y: Double, _ z: Double) -> Double {
        let xi = floor(x), yi = floor(y), zi = floor(z)
        let xf = x - xi, yf = y - yi, zf = z - zi
        let u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf), w = zf * zf * (3 - 2 * zf)
        func h(_ a: Double, _ b: Double, _ c: Double) -> Double {
            var n = Int64(a) &* 374761393 &+ Int64(b) &* 668265263 &+ Int64(c) &* 2147483647
            n = (n ^ (n >> 13)) &* 1274126177
            return Double((n ^ (n >> 16)) & 0xffff) / 65535
        }
        func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
        let c000 = h(xi, yi, zi), c100 = h(xi + 1, yi, zi), c010 = h(xi, yi + 1, zi), c110 = h(xi + 1, yi + 1, zi)
        let c001 = h(xi, yi, zi + 1), c101 = h(xi + 1, yi, zi + 1), c011 = h(xi, yi + 1, zi + 1), c111 = h(xi + 1, yi + 1, zi + 1)
        return lerp(lerp(lerp(c000, c100, u), lerp(c010, c110, u), v), lerp(lerp(c001, c101, u), lerp(c011, c111, u), v), w)
    }
}

/// The pond as Core Animation layers, so the GPU puts it together each frame: water, two light layers
/// cross-fading, and koi with their shadows.
final class PondView: NSView {
    private let pond: Pond
    private let water = CALayer(), lightA = CALayer(), lightB = CALayer()
    private var fish: [(body: CALayer, shadow: CALayer, aspect: CGFloat)] = []
    /// The koi's own clock: it runs while you breathe in or out and slows to a stop while you hold.
    private var swim: Double = 0, pace: Double = 0
    private var last: (t: TimeInterval, breath: Double)?
    private var lightShown: TimeInterval?

    init(pond: Pond, frame: NSRect) {
        self.pond = pond
        super.init(frame: frame)
        wantsLayer = true
        let root = layer!
        root.backgroundColor = NSColor(red: 0.05, green: 0.25, blue: 0.24, alpha: 1).cgColor
        water.contents = pond.waterImage; water.contentsGravity = .resizeAspectFill
        root.addSublayer(water)
        for l in [lightA, lightB] { l.contentsGravity = .resize; l.minificationFilter = .linear; l.magnificationFilter = .linear; l.opacity = 0; root.addSublayer(l) }
        for img in pond.koiImages {
            let sh = CALayer(); sh.contents = Pond.shadow(of: img)
            let b = CALayer(); b.contents = img
            root.addSublayer(sh); root.addSublayer(b)
            fish.append((b, sh, CGFloat(img.width) / CGFloat(img.height)))
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(time t: TimeInterval, breath: Double) {
        let b = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // Water, filling the screen, drifting a little and swelling as you breathe in.
        water.frame = b.insetBy(dx: -b.width * 0.03, dy: -b.height * 0.03)
        let s = 1 + 0.012 * breath
        water.setAffineTransform(CGAffineTransform(translationX: CGFloat(sin(swim * 0.05)) * 6, y: CGFloat(cos(swim * 0.04)) * 5).scaledBy(x: s, y: s))

        // One clock for the water: it runs while you breathe in or out and slows to a stop while you hold.
        if let last {
            let dt = min(0.1, max(0, t - last.t))
            let target = dt > 0 ? min(1, abs(breath - last.breath) / dt / 0.25) : pace
            pace += (target - pace) * min(1, dt / 0.35)          // ease into and out of stillness
            swim += dt * pace * 1.6
        }
        last = (t, breath)

        // Light drifts slowly on that clock, forward then back, and swells a little as you breathe in.
        // It waits until every frame is ready, so it never races to catch up.
        let fs = pond.lightFrames
        if fs.count == Pond.frameCount {
            if lightShown == nil { lightShown = t }
            let span = Double(fs.count - 1)
            let pos = (swim / 2.2).truncatingRemainder(dividingBy: span * 2)
            let f = pos <= span ? pos : span * 2 - pos
            let i = min(Int(f), fs.count - 2), mix = f - Double(i)
            let strength = (0.42 + 0.12 * breath) * min(1, (t - lightShown!) / 2)
            let swell = 1 + 0.025 * breath
            let lb = CGRect(x: b.midX - b.width * swell / 2, y: b.midY - b.height * swell / 2, width: b.width * swell, height: b.height * swell)
            lightA.frame = lb; lightB.frame = lb
            lightA.contents = fs[i]; lightB.contents = fs[i + 1]
            lightA.opacity = Float(strength * (1 - mix)); lightB.opacity = Float(strength * mix)
        }

        // Koi gliding in slow loops, on the same clock.
        let st = swim + 40          // start the fish somewhere along their loops
        let m = min(b.width, b.height)
        for (i, k) in fish.enumerated() {
            let dir: Double = i % 2 == 0 ? 1 : -1
            let a = st * (0.035 + Double(i) * 0.007) * dir + Double(i) * 1.7
            let cx = 0.5 + 0.08 * sin(Double(i) * 2.3), cy = 0.5 + 0.06 * cos(Double(i) * 1.1)
            let rx = 0.34 + 0.05 * Double(i % 2), ry = 0.30 - 0.04 * Double(i % 3)
            func pos(_ a: Double) -> CGPoint {
                CGPoint(x: b.minX + b.width * (cx + rx * cos(a)), y: b.minY + b.height * (cy + ry * sin(2 * a) / 1.6 + 0.05 * sin(a * 3)))
            }
            let p = pos(a), q = pos(a + 0.01 * dir)
            let angle = atan2(q.y - p.y, q.x - p.x) - .pi / 2 + CGFloat(sin(st * 5 + Double(i))) * 0.05 * CGFloat(pace)   // the image faces up; a gentle swish
            let len = m * (0.10 + 0.012 * Double(i % 2)), wid = len * k.aspect
            k.body.bounds = CGRect(x: 0, y: 0, width: wid, height: len)
            k.body.position = p
            k.body.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            let pad = 30 * len / 300 * 1.6
            k.shadow.bounds = CGRect(x: 0, y: 0, width: wid + pad * 2, height: len + pad * 2)
            k.shadow.position = CGPoint(x: p.x + 10, y: p.y - 14)
            k.shadow.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        }
        CATransaction.commit()
    }
}
