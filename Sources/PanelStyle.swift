// Shared look for the To-Do and Scratchpad windows: soft colour wash, cards, chips.
import SwiftUI

/// Rounded window surface with a soft colour wash fading down from the top.
struct PanelChrome: ViewModifier {
    var wash: [Color]
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(
                ZStack(alignment: .top) {
                    Color(nsColor: .windowBackgroundColor)
                    LinearGradient(colors: wash, startPoint: .topLeading, endPoint: .topTrailing)
                        .opacity(scheme == .dark ? 0.16 : 0.32)
                        .frame(height: 200)
                        .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), lineWidth: 1))
    }
}

/// A soft card: white in light mode, a lifted grey in dark mode, with a hairline and a small shadow.
struct CardStyle: ViewModifier {
    var raised = false
    var fill: Color? = nil
    var stripe: Color? = nil
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return content
            .background(
                ZStack(alignment: .leading) {
                    shape.fill(fill ?? (scheme == .dark ? Color.white.opacity(raised ? 0.085 : 0.06) : Color.white))
                    if let stripe { stripe.frame(width: 3) }
                }
                .clipShape(shape)
            )
            .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? (raised ? 0.14 : 0.08) : (raised ? 0.12 : 0.07)), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.25 : (raised ? 0.09 : 0.045)), radius: raised ? 7 : 3, y: raised ? 3 : 1)
    }
}

extension View {
    func panelChrome(_ wash: [Color]) -> some View { modifier(PanelChrome(wash: wash)) }
    func card(raised: Bool = false, fill: Color? = nil, stripe: Color? = nil) -> some View {
        modifier(CardStyle(raised: raised, fill: fill, stripe: stripe))
    }
}

/// Small capsule button used in footers.
struct ChipButtonStyle: ButtonStyle {
    var tint: Color = .accentColor
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(configuration.isPressed ? 0.22 : 0.12)))
            .contentShape(Capsule())
    }
}

enum PanelText {
    /// "SUN\n6 DEC"
    static var shortDate: String {
        let d = DateFormatter(); d.setLocalizedDateFormatFromTemplate("EEE")
        let m = DateFormatter(); m.setLocalizedDateFormatFromTemplate("dMMM")
        return d.string(from: Date()).uppercased() + "\n" + m.string(from: Date()).uppercased().replacingOccurrences(of: ".", with: "")
    }
    /// "Saturday"
    static var weekday: String { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEE"); return f.string(from: Date()) }
    /// "SATURDAY, 6 DECEMBER"
    static var today: String {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return f.string(from: Date()).uppercased()
    }
}

/// Each agent gets its own colour, so you can tell at a glance who asked.
func agentColor(_ name: String) -> Color {
    switch name.lowercased() {
    case "claude": return Color(red: 0.85, green: 0.47, blue: 0.34)
    case "codex": return Color(red: 0.16, green: 0.63, blue: 0.48)
    case "gemini": return Color(red: 0.26, green: 0.52, blue: 0.96)
    case "cursor", "cursor-agent": return Color(red: 0.45, green: 0.42, blue: 0.95)
    default:
        let palette: [Color] = [.purple, .teal, .pink, .indigo, .mint]
        return palette[abs(name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % palette.count]
    }
}

/// A few crease lines for crumpled paper.
struct Creases: Shape {
    func path(in r: CGRect) -> Path {
        let lines: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (0, 0.3, 1, 0.55), (0.22, 0, 0.45, 1), (0.62, 0, 0.32, 1), (0, 0.82, 0.72, 0.18),
            (0.86, 0, 1, 0.62), (0.08, 1, 0.92, 0.74), (0.4, 0, 0, 0.5), (1, 0.3, 0.55, 1),
        ]
        var p = Path()
        for (a, b, c, d) in lines {
            p.move(to: CGPoint(x: r.minX + a * r.width, y: r.minY + b * r.height))
            p.addLine(to: CGPoint(x: r.minX + c * r.width, y: r.minY + d * r.height))
        }
        return p
    }
}
