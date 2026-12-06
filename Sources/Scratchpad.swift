// Scratchpad: one plain note for throwaway things (a number, a command, a half-thought).
// It clears itself a while after your last edit, so it never piles up.
// Stored in ~/Library/Application Support/Awake/scratchpad.json, shared by the app and `awake note`.
import Cocoa
import SwiftUI
import CoreImage

struct ScratchNote: Codable, Equatable {
    var text: String = ""
    var updated: Date = Date()
    var keepFor: Double = ScratchStore.defaultKeep   // seconds after the last edit; 0 = keep until you clear it
}

enum ScratchStore {
    static let defaultKeep: Double = 24 * 3600
    static let keepOptions: [(String, Double)] = [("1 hour", 3600), ("1 day", 24 * 3600), ("1 week", 7 * 24 * 3600), ("Never", 0)]
    static var url: URL { Awake.supportDir.appendingPathComponent("scratchpad.json") }

    /// The note, emptied (and the file wiped) if it has expired.
    static func load() -> ScratchNote {
        guard let data = try? Data(contentsOf: url), var n = try? Awake.decoder.decode(ScratchNote.self, from: data) else { return ScratchNote() }
        if !n.text.isEmpty, let at = expiresAt(n), at <= Date() {
            n.text = ""; n.updated = Date(); save(n)
        }
        return n
    }

    static func save(_ n: ScratchNote) {
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        if let data = try? Awake.encoder.encode(n) { try? data.write(to: url, options: .atomic) }
    }

    static func setText(_ text: String) { var n = load(); n.text = text; n.updated = Date(); save(n) }
    static func append(_ line: String) {
        var n = load()
        n.text = n.text.isEmpty ? line : (n.text.hasSuffix("\n") ? n.text : n.text + "\n") + line
        n.updated = Date(); save(n)
    }
    static func clear() { setText("") }

    /// "Leave me text to copy here" for CLAUDE.md / AGENTS.md.
    static func agentInstructions(command: String = Awake.cliCommand) -> String {
        """
        ## Scratchpad for me
        When you give me something to copy and use myself (a command to run, a message or reply to send, a snippet, \
        a link), also put it on my scratchpad, where I copy it with one click:
            \(command) note add "the text"
        For longer text, pipe it in: `printf '%s' "…" | \(command) note add -`. Put only the text itself there, \
        no explanation around it. Read what's on the scratchpad with `\(command) note`.
        \(Awake.sandboxNote)
        """
    }
    static func setKeep(_ seconds: Double) { var n = load(); n.keepFor = seconds; save(n) }

    static func expiresAt(_ n: ScratchNote) -> Date? { n.keepFor > 0 ? n.updated.addingTimeInterval(n.keepFor) : nil }

    /// "clears in 5 h", "kept until you clear it"
    static func expiryText(_ n: ScratchNote) -> String {
        guard let at = expiresAt(n) else { return "kept until you clear it" }
        let left = max(60, at.timeIntervalSinceNow)
        if left < 3600 { return "clears in \(Int((left / 60).rounded(.up))) min" }
        if left < 48 * 3600 { return "clears in \(Int((left / 3600).rounded())) h" }
        return "clears in \(Int((left / 86400).rounded())) days"
    }
}

final class ScratchModel: ObservableObject {
    @Published var text = ""
    @Published var keepFor = ScratchStore.defaultKeep
    @Published private(set) var updated = Date()
    /// A paper effect playing over a picture of the sheet (crumple on Clear, fold on close).
    @Published var effect: PaperEffect?
    /// Bumped to play the crumple-and-toss animation (Clear button, or the text being cleared from outside).
    @Published var tossRequest = 0
    private var saveWork: DispatchWorkItem?
    private var timer: Timer?
    private var lastSaved = ""

    @Published var doodle: NSImage?

    func start() {
        doodle = PaperAssets.randomDoodle(excluding: UserDefaults.standard.string(forKey: "lastDoodle"))
        reload()
        timer?.invalidate()
        // Picks up `awake note add` from the terminal while the window is open.
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.saveWork == nil else { return }
            self.reload()
        }
    }
    func stop() { timer?.invalidate(); timer = nil; flush() }

    func reload() {
        let n = ScratchStore.load()
        if n.text.isEmpty, !text.isEmpty, n.text != text { tossRequest += 1; lastSaved = ""; keepFor = n.keepFor; return }
        if n.text != text { text = n.text }
        lastSaved = n.text
        keepFor = n.keepFor; updated = n.updated
    }

    /// Saves shortly after you stop typing.
    func edited() {
        guard text != lastSaved else { return }
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    func flush() {
        saveWork?.cancel(); saveWork = nil
        guard text != lastSaved else { return }
        ScratchStore.setText(text); lastSaved = text; updated = Date()
    }
    func setKeep(_ s: Double) { flush(); ScratchStore.setKeep(s); keepFor = s }
    func clear() { text = ""; flush() }

    var note: ScratchNote { ScratchNote(text: text, updated: updated, keepFor: keepFor) }
}

enum PaperEffect: Equatable {
    case crumple(NSImage), fold(NSImage)
    static func == (a: PaperEffect, b: PaperEffect) -> Bool {
        switch (a, b) { case let (.crumple(x), .crumple(y)), let (.fold(x), .fold(y)): return x === y; default: return false }
    }
}

/// Images made for the paper look (in the app bundle; AWAKE_ASSETS can point at a folder while developing).
enum PaperAssets {
    static func image(_ name: String) -> NSImage? {
        if let u = Bundle.main.url(forResource: name, withExtension: "png"), let i = NSImage(contentsOf: u) { return i }
        if let dir = ProcessInfo.processInfo.environment["AWAKE_ASSETS"] { return NSImage(contentsOfFile: dir + "/\(name).png") }
        return nil
    }
    static let sheet = image("paper-sheet")
    static let ball = image("paper-ball")

    /// All doodles (doodle-<theme>-<n>.png): one is picked at random each time the scratchpad opens.
    static let doodles: [String] = {
        var names: [String] = []
        if let urls = Bundle.main.urls(forResourcesWithExtension: "png", subdirectory: nil) { names += urls.map { $0.deletingPathExtension().lastPathComponent } }
        if let dir = ProcessInfo.processInfo.environment["AWAKE_ASSETS"], let files = try? FileManager.default.contentsOfDirectory(atPath: dir) {
            names += files.filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) }
        }
        return Array(Set(names.filter { $0.hasPrefix("doodle-") })).sorted()
    }()
    static func randomDoodle(excluding last: String?) -> NSImage? {
        let pool = doodles.count > 1 ? doodles.filter { $0 != last } : doodles
        guard let name = pool.randomElement() else { return nil }
        UserDefaults.standard.set(name, forKey: "lastDoodle")
        return image(name)
    }
}

enum Paper {
    static let size = CGSize(width: 380, height: 520)
    static let margin: CGFloat = 60          // transparent room around the sheet for the shadow and the toss
    static let line: CGFloat = 26
    static let ink = NSColor(white: 0.13, alpha: 1)
    static let grey = Color(white: 0.45)
    static let paper = Color(red: 0.988, green: 0.984, blue: 0.972)
    static var font: NSFont {
        let base = NSFont.systemFont(ofSize: 16)
        return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 16) } ?? base
    }
    static func serif(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
}

struct ScratchPanel: View {
    @ObservedObject var model: ScratchModel
    var snapshot: () -> NSImage? = { nil }
    @State private var copied = false
    @State private var agentCopied = false
    @State private var fresh = false
    @State private var focusToken = 0

    var body: some View {
        ZStack {
            sheet
                .opacity(model.effect == nil ? (fresh ? 0 : 1) : 0)
                .offset(y: fresh ? -30 : 0)
            switch model.effect {
            case .crumple(let img)?: CrumpleView(image: img).frame(width: Paper.size.width, height: Paper.size.height)
            case .fold(let img)?: FoldView(image: img).frame(width: Paper.size.width, height: Paper.size.height)
            case nil: EmptyView()
            }
        }
        .padding(Paper.margin)
        .onChange(of: model.tossRequest) { _ in throwAway() }
    }

    private var sheet: some View {
        ZStack(alignment: .topLeading) {
            paperBackground

            // An ink doodle in the corner, different each time.
            if let d = model.doodle {
                Image(nsImage: d).resizable().scaledToFit()
                    .frame(maxWidth: 150, maxHeight: 165)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 20).padding(.bottom, 22)
                    .allowsHitTesting(false)
            }

            VStack(alignment: .leading, spacing: 0) {
                // Two punched holes, like a tear-off pad.
                HStack(spacing: 120) { Hole(); Hole() }.frame(maxWidth: .infinity).padding(.top, 11)

                ZStack {
                    Text(PanelText.weekday).font(Paper.serif(21).italic()).foregroundStyle(Color(nsColor: Paper.ink))
                    HStack {
                        Text("SCRATCH\nPAD").font(Paper.mono(9)).tracking(1).lineSpacing(1).foregroundStyle(Paper.grey)
                        Spacer()
                        Text(model.text.isEmpty ? "temp" : (model.keepFor == 0 ? "kept" : ScratchStore.expiryText(model.note).replacingOccurrences(of: "clears in ", with: "")))
                            .lineLimit(1).frame(maxWidth: 90, alignment: .trailing)
                            .font(Paper.mono(10)).foregroundStyle(Paper.grey)
                            .help(model.text.isEmpty ? "Clears itself after a while" : ScratchStore.expiryText(model.note))
                    }
                }
                .padding(.horizontal, 20).padding(.top, 8)

                ZStack(alignment: .topLeading) {
                    PaperTextView(text: $model.text, focusToken: focusToken) { model.edited() }
                    if model.text.isEmpty {
                        Text("Jot something down…").font(Paper.serif(16).italic()).foregroundStyle(Color.black.opacity(0.28))
                            .padding(.top, 3).allowsHitTesting(false)
                    }
                }
                .frame(height: Paper.size.height - 150)
                .padding(.horizontal, 22).padding(.top, 14)
                Spacer(minLength: 0)

                footer.padding(.leading, 22).padding(.bottom, 16).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Paper.size.width, height: Paper.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 12)
        .shadow(color: .black.opacity(0.10), radius: 1.5, x: 0, y: 1)
    }

    private var paperBackground: some View { PaperBackground() }

    private var footer: some View {
        HStack(spacing: 6) {
            // Tap to cycle how long the note is kept.
            Button {
                let opts = ScratchStore.keepOptions
                let i = opts.firstIndex { $0.1 == model.keepFor } ?? 1
                model.setKeep(opts[(i + 1) % opts.count].1)
            } label: {
                let name = ScratchStore.keepOptions.first { $0.1 == model.keepFor }?.0.lowercased() ?? "1 day"
                Text(name == "never" ? "keep forever" : "keep " + name)
            }
            .help("How long after your last edit the note clears itself. Click to change.")
            Text("·")
            Button(copied ? "copied" : "copy") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.text, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .disabled(model.text.isEmpty)
            Text("·")
            Button(agentCopied ? "copied" : "for agents") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ScratchStore.agentInstructions(), forType: .string)
                agentCopied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { agentCopied = false }
            }
            .foregroundStyle(Paper.grey)
            .help("Copies an instruction for your CLAUDE.md or AGENTS.md, so agents put text for you to copy here")
            Text("·")
            Button("throw away") { throwAway() }
                .disabled(model.text.isEmpty || model.effect != nil)
                .help("Crumple it up and throw it away")
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
        .font(Paper.mono(10.5))
        .foregroundStyle(Paper.grey.opacity(model.text.isEmpty ? 0.55 : 1))
        .fixedSize()
    }

    /// Clear: crumple the sheet into a ball and toss it, then tear off a fresh one.
    private func throwAway() {
        guard model.effect == nil, !model.text.isEmpty, let img = snapshot() else { if model.effect == nil { model.clear() }; return }
        model.effect = .crumple(img)
        model.clear()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { fresh = true; model.effect = nil }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { fresh = false }
            focusToken += 1
        }
    }
}

/// A plain-text editor that writes on the ruled lines.
struct PaperTextView: NSViewRepresentable {
    @Binding var text: String
    var focusToken: Int
    var onEdit: () -> Void

    final class RuledTextView: NSTextView {
        override func drawBackground(in rect: NSRect) {
            let line = Paper.line
            NSColor(white: 0, alpha: 0.075).setFill()
            var y = line - 4
            while y < rect.maxY + line {
                if y >= rect.minY - 2 { NSRect(x: rect.minX - 60, y: y, width: rect.width + 120, height: 0.8).fill() }
                y += line
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PaperTextView
        var lastFocus = -1
        init(_ p: PaperTextView) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string; parent.onEdit()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    static var attributes: [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle(); ps.minimumLineHeight = Paper.line; ps.maximumLineHeight = Paper.line
        // No .baselineOffset: TextKit 2 takes it off every line's height, so the text drifts up the ruled lines.
        // The rules are drawn 2 pt lower instead (drawBackground).
        return [.font: Paper.font, .foregroundColor: Paper.ink, .paragraphStyle: ps]
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = RuledTextView()
        tv.isRichText = false; tv.allowsUndo = true
        tv.drawsBackground = true; tv.backgroundColor = .clear
        tv.textContainerInset = .zero; tv.textContainer?.lineFragmentPadding = 0
        tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
        tv.insertionPointColor = Paper.ink
        tv.typingAttributes = Self.attributes
        tv.defaultParagraphStyle = Self.attributes[.paragraphStyle] as? NSParagraphStyle
        tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.attributes))
        tv.delegate = context.coordinator
        tv.isVerticallyResizable = true; tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        let sv = NSScrollView()
        sv.drawsBackground = false; sv.hasVerticalScroller = true; sv.autohidesScrollers = true; sv.scrollerStyle = .overlay
        sv.documentView = tv
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = sv.documentView as? NSTextView else { return }
        if tv.string != text {
            tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.attributes))
            tv.typingAttributes = Self.attributes
        }
        if context.coordinator.lastFocus != focusToken {
            context.coordinator.lastFocus = focusToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { tv.window?.makeFirstResponder(tv) }
        }
    }
}

// MARK: - Paper effects

/// Crumple: the sheet scrunches up, turns into a paper ball, and is tossed away in an arc.
struct CrumpleView: View {
    let image: NSImage
    /// Photos of one sheet being crumpled, flat to ball.
    private static let stages: [NSImage] = (1...10).compactMap { PaperAssets.image("crumple-\($0)") }
    /// The creases of photos 2 and 3 alone, to press into your own page.
    private static let wrinkles: [NSImage] = (1...2).compactMap { PaperAssets.image("wrinkle-\($0)") }

    @State private var frame = 0                // stop-motion frame on screen
    @State private var tossX: CGFloat = 0
    @State private var tossY: CGFloat = 0
    @State private var spin: Double = 0
    @State private var gone = false
    @State private var window: NSWindow?

    /// Each frame: which picture, how big (share of the sheet's height), and a little hand-held wobble.
    /// Stage 0 is your page, 1–2 your page with creases pressed in, 4–10 the photos (3 is skipped:
    /// it is the same sheet as 2, bent a little more).
    private static let frames: [(stage: Int, size: CGFloat, tilt: Double, dx: CGFloat, dy: CGFloat)] = [
        (0, 1.00, 0, 0, 0),          // the sheet as it is
        (1, 0.99, -1, 2, 1),         // first wrinkles
        (2, 0.97, 1.5, -2, 2),       // hard creases
        (4, 0.90, -3, 3, 4),         // the corners give
        (5, 0.86, 4, -3, 6),
        (6, 0.76, -2, 2, 9),         // folding in on itself
        (7, 0.63, 5, -2, 12),
        (8, 0.56, -4, 3, 14),
        (9, 0.47, 6, 0, 16),         // nearly a ball
        (10, 0.39, 9, 0, 18),        // a ball
    ]

    var body: some View {
        let f = Self.frames[min(frame, Self.frames.count - 1)]
        let H = Paper.size.height
        ZStack {
            if f.stage == 0 || Self.stages.count < 10 {
                Image(nsImage: image).resizable()
            } else if f.stage <= 2 {
                // Still a sheet: your page, with the photo's wrinkles pressed into it.
                Image(nsImage: image).resizable()
                    .overlay(Group { if let w = Self.wrinkles[safe: f.stage - 1] { Image(nsImage: w).resizable().blendMode(.multiply) } })
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .scaleEffect(x: f.stage == 2 ? 0.97 : 1, y: f.stage == 2 ? 0.98 : 1)
            } else {
                let img = Self.stages[f.stage - 1]
                Image(nsImage: img).resizable().scaledToFit()
                    .saturation(0.25).brightness(0.06)
                    .frame(height: H * f.size)
                    .shadow(color: .black.opacity(0.22), radius: 6, y: 4)
            }
        }
        .frame(width: Paper.size.width, height: H)
        .rotationEffect(.degrees(f.tilt + spin))
        .offset(x: f.dx + tossX, y: f.dy + tossY)
        .scaleEffect(frame >= Self.frames.count - 1 ? 1 - min(0.4, tossY / 600) : 1)
        .opacity(gone ? 0 : 1)
        .background(WindowReader { window = $0 })
        .onAppear(perform: run)
    }

    private func run() {
        // Stop motion: about 12 frames a second, like the paper is being crumpled by hand.
        for i in 1..<Self.frames.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.075) { frame = i }
        }
        let thrown = Double(Self.frames.count) * 0.075 + 0.1
        DispatchQueue.main.asyncAfter(deadline: .now() + thrown) {
            // Into the Trash in the Dock, if we can find it.
            if let w = window, let ball = Self.stages.last {
                let f = Self.frames[Self.frames.count - 1]
                let h = Paper.size.height * f.size
                let size = CGSize(width: h * ball.size.width / ball.size.height, height: h)
                let at = CGPoint(x: w.frame.midX + f.dx, y: w.frame.midY - f.dy)
                if TrashThrow.throwBall(Self.tinted(ball), from: at, size: size, tilt: f.tilt) {
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { gone = true }
                    return
                }
            }
            // An arc: sideways at a steady pace, up then down.
            withAnimation(.easeIn(duration: 0.5)) { tossX = 190 }
            withAnimation(.timingCurve(0.3, -0.9, 0.75, 1, duration: 0.5)) { tossY = 250 }
            withAnimation(.linear(duration: 0.5)) { spin = 380 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + thrown + 0.3) { if !gone { withAnimation(.easeIn(duration: 0.2)) { gone = true } } }
    }

    /// The ball photo in the same paper tone as on the sheet.
    private static func tinted(_ img: NSImage) -> NSImage {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let f = CIFilter(name: "CIColorControls") else { return img }
        f.setValue(CIImage(cgImage: cg), forKey: kCIInputImageKey)
        f.setValue(0.25, forKey: kCIInputSaturationKey); f.setValue(0.06, forKey: kCIInputBrightnessKey)
        guard let out = f.outputImage, let res = CIContext().createCGImage(out, from: out.extent) else { return img }
        return NSImage(cgImage: res, size: img.size)
    }
}

/// Fold: the sheet is folded in three like a letter, then put away.
struct FoldView: View {
    let image: NSImage
    @State private var bottom: Double = 0
    @State private var top: Double = 0
    @State private var away = false

    var body: some View {
        let h = Paper.size.height / 3, w = Paper.size.width
        let strips = (0..<3).map { crop(image, part: $0) }
        let back: NSImage? = nil
        ZStack(alignment: .top) {
            FoldStrip(progress: 0, front: strips[1], back: back, hingeAtTop: true)
                .frame(width: w, height: h).offset(y: h).zIndex(0)
            FoldStrip(progress: bottom, front: strips[2], back: back, hingeAtTop: true)
                .frame(width: w, height: h).offset(y: h * 2).zIndex(1)
            FoldStrip(progress: top, front: strips[0], back: back, hingeAtTop: false)
                .frame(width: w, height: h).zIndex(2)
        }
        .frame(width: w, height: Paper.size.height, alignment: .top)
        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
        .scaleEffect(away ? 0.8 : 1)
        .offset(y: away ? 40 : 0)
        .opacity(away ? 0 : 1)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.38)) { bottom = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { withAnimation(.easeInOut(duration: 0.38)) { top = 1 } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) { withAnimation(.easeIn(duration: 0.25)) { away = true } }
        }
    }

    /// One third of the sheet (0 = top).
    private func crop(_ img: NSImage, part: Int) -> NSImage {
        let size = NSSize(width: Paper.size.width, height: Paper.size.height / 3)
        let out = NSImage(size: size)
        out.lockFocus()
        img.draw(in: NSRect(x: 0, y: -CGFloat(2 - part) * size.height, width: size.width, height: Paper.size.height))
        out.unlockFocus()
        return out
    }
}

/// One strip of the folding sheet: swings 180° around its hinge, showing the paper's back after halfway.
struct FoldStrip: View, Animatable {
    var progress: Double
    let front: NSImage
    let back: NSImage?
    let hingeAtTop: Bool
    var animatableData: Double { get { progress } set { progress = newValue } }

    var body: some View {
        ZStack {
            if progress < 0.5 {
                Image(nsImage: front).resizable()
            } else {
                Group { if let back { Image(nsImage: back).resizable() } else { PaperBackground().frame(width: Paper.size.width, height: Paper.size.height).frame(height: Paper.size.height / 3).clipped() } }
                    .scaleEffect(x: 1, y: -1)
                    .brightness(-0.03)
            }
            // Light falls off as the strip turns.
            Color.black.opacity(sin(progress * .pi) * 0.3)
        }
        .rotation3DEffect(.degrees(progress * 180 * (hingeAtTop ? 1 : -1)), axis: (x: 1, y: 0, z: 0),
                          anchor: hingeAtTop ? .top : .bottom, perspective: 0.4)
    }
}

/// The scratchpad window.
final class ScratchWindow {
    let model = ScratchModel()
    private let window = CenterWindow()

    func toggle() {
        let opening = !window.isShown
        window.onClose = { [model] in model.stop(); model.effect = nil }
        window.beforeClose = { [weak self] done in
            guard let self, let img = self.sheetSnapshot() else { done(); return }
            self.model.effect = .fold(img)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: done)
        }
        if opening { model.effect = nil; model.start() }
        let size = NSSize(width: Paper.size.width + Paper.margin * 2, height: Paper.size.height + Paper.margin * 2)
        window.toggle(size: size, shadow: false) { [weak self] in
            AnyView(ScratchPanel(model: self!.model, snapshot: { self?.sheetSnapshot() }))
        }
    }

    /// A picture of just the sheet, for the fold and crumple effects.
    private func sheetSnapshot() -> NSImage? {
        guard let v = window.contentView else { return nil }
        let r = NSRect(x: Paper.margin, y: Paper.margin, width: Paper.size.width, height: Paper.size.height)
        guard let rep = v.bitmapImageRepForCachingDisplay(in: r) else { return nil }
        v.cacheDisplay(in: r, to: rep)
        let img = NSImage(size: r.size); img.addRepresentation(rep)
        return img
    }
}

/// A punched hole at the top of the sheet.
struct Hole: View {
    var body: some View {
        Circle().fill(Color(white: 0.8))
            .overlay(Circle().fill(LinearGradient(colors: [.black.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom)))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
            .frame(width: 11, height: 11)
    }
}

/// Off-white paper with a hint of real paper grain.
struct PaperBackground: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Paper.paper
            if let img = PaperAssets.sheet {
                Image(nsImage: img).resizable()
                    .frame(width: Paper.size.width, height: Paper.size.height * 1.08)
                    .saturation(0).opacity(0.22).blendMode(.multiply)
            }
        }
        .frame(width: Paper.size.width, height: Paper.size.height, alignment: .bottom)
        .clipped()
    }
}


extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Hands back the window a SwiftUI view is in.
struct WindowReader: NSViewRepresentable {
    var found: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { found(v.window) }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}
