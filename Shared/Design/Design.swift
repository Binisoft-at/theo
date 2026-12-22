import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#elseif os(watchOS)
import WatchKit
#endif

/// Theo's motion: a small set of springs, so everything that moves moves alike. Lines that
/// come and go, sections that open, chips that light up and panels that grow all use one of
/// these instead of a curve of their own.
enum Motion {
    /// Taps and toggles: a check, a chip, a fold chevron, a selected segment.
    static let tap: Animation = .snappy(duration: 0.24)
    /// A button or tile giving way under the finger, and coming back.
    static let press: Animation = .snappy(duration: 0.18)
    /// Lines that come, go or move in a list, and sections that open or close.
    static let list: Animation = .smooth(duration: 0.36)
    /// Panels, cards and banners that appear or change size.
    static let layout: Animation = .smooth(duration: 0.42)
    /// A small moment of joy: a task checked off, a day's goal reached.
    static let celebrate: Animation = .bouncy(duration: 0.42, extraBounce: 0.1)
    /// Hover and highlight on the Mac.
    static let hover: Animation = .easeOut(duration: 0.12)
    /// What stands in for movement when Reduce Motion is on: a short cross-fade.
    static let reduced: Animation = .easeInOut(duration: 0.18)

    /// Reduce Motion (Settings → Accessibility → Motion).
    @MainActor static var reduceMotion: Bool {
        #if os(iOS)
        UIAccessibility.isReduceMotionEnabled
        #elseif os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #elseif os(watchOS)
        WKAccessibilityIsReduceMotionEnabled()
        #else
        false
        #endif
    }

    /// `animation`, or the short cross-fade when Reduce Motion is on.
    @MainActor static func resolved(_ animation: Animation) -> Animation {
        reduceMotion ? reduced : animation
    }

    /// `withAnimation`, respecting Reduce Motion.
    @MainActor @discardableResult
    static func animate<Result>(_ animation: Animation = list, _ body: () throws -> Result) rethrows -> Result {
        try withAnimation(resolved(animation), body)
    }
}

/// Theo's colours for what things mean. The same meaning always gets the same colour, on every
/// page and device: Today is orange, Tomorrow and anything planned indigo, deadlines blue, Power
/// Hours teal (the ones done during tutoring, WITL, pink), done green, deleting red, Off Plan grey.
enum Tint {
    static let today: Color = .orange
    static let tomorrow: Color = .indigo
    static let planned: Color = .indigo
    static let offPlan: Color = .gray
    static let deadline: Color = .blue
    /// A deadline that has passed. Calm, not alarming: it's ranked at the top anyway.
    static let overdue: Color = .orange
    static let powerHours: Color = .teal
    /// Power Hours done during tutoring (WITL).
    static let witl: Color = .pink
    static let done: Color = .green
    static let delete: Color = .red
    static let move: Color = .brown
    static let priority: Color = .purple
    static let ongoing: Color = .teal
}

/// A tile, chip or card that gives way a little under the finger and springs back, like
/// Apple's own. Use it for custom tappable surfaces outside lists: never inside a `List` or
/// `Form` row, where a custom button style can make the whole row act as the button (use
/// `.plain` or `.borderless` there). Standard buttons keep their own styles.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    /// See `PressableStyle`.
    static var pressable: PressableStyle { PressableStyle() }
}

/// Small numbers that change (counts, Power Hours, percentages) roll to their new value instead
/// of jumping.
struct RollingNumber: ViewModifier {
    let value: Double

    func body(content: Content) -> some View {
        content
            .monospacedDigit()
            .contentTransition(.numericText(value: value))
            .animation(Motion.tap, value: value)
    }
}

extension View {
    /// See `RollingNumber`.
    func rollingNumber(_ value: Double) -> some View {
        modifier(RollingNumber(value: value))
    }

    /// See `RollingNumber`.
    func rollingNumber(_ value: Int) -> some View {
        modifier(RollingNumber(value: Double(value)))
    }
}

// MARK: - Layout

/// Spacing on a 4-point grid: every gap in Theo is one of these, so pages share one rhythm.
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

/// Corner radii, always drawn continuous (Apple's squircle), from the smallest chip to a panel.
/// Cards 24 and buttons and small surfaces 16, as in the Unison design.
enum Radius {
    static let chip: CGFloat = 8
    static let control: CGFloat = 16
    static let card: CGFloat = 24
    static let panel: CGFloat = 30
}

// MARK: - Surfaces

extension Color {
    /// One colour in light mode, another in dark mode (the watch is always dark).
    init(light: Color, dark: Color) {
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
        #elseif os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #else
        self = dark
        #endif
    }
}

/// The few neutral colours Theo's surfaces are made of (the Unison design's: warm paper in
/// light mode, deep navy in dark mode). Meaning gets its colour from `Tint`.
enum Palette {
    /// A card lying on the page: white in light mode, a lifted navy in dark mode (#1B2438). The
    /// Mac keeps its lifted grey there, as its windows and sidebar stay the system's own.
    #if os(macOS)
    static let card = Color(light: .white, dark: Color(white: 0.135))
    #else
    static let card = Color(light: .white, dark: Color(red: 0x1B / 255, green: 0x24 / 255, blue: 0x38 / 255))
    #endif
    /// The page under cards: warm paper (#F8F7F4), so white cards stand out without lines; deep
    /// navy (#111727) in dark mode.
    static let canvas = Color(light: Color(red: 0xF8 / 255, green: 0xF7 / 255, blue: 0xF4 / 255),
                              dark: Color(red: 0x11 / 255, green: 0x17 / 255, blue: 0x27 / 255))
    /// A raised surface on a card (a field, a chip's well): #EFEEE9, or #25314A in dark mode.
    static let raised = Color(light: Color(red: 0xEF / 255, green: 0xEE / 255, blue: 0xE9 / 255),
                              dark: Color(red: 0x25 / 255, green: 0x31 / 255, blue: 0x4A / 255))
    /// The thin edge around a card.
    static let hairline = Color(light: .black.opacity(0.06), dark: .white.opacity(0.07))
    /// A card's soft shadow (none in dark mode, where the card's own lighter grey lifts it).
    static let shadow = Color(light: .black.opacity(0.07), dark: .clear)
    /// The empty part of a ring, a meter or a bar.
    static let track = Color.secondary.opacity(0.16)
}

/// A card: content on a rounded, continuous-cornered surface with a hairline edge and a soft
/// shadow, the way Apple's Health and Fitness summaries sit on their page. `tint` washes it
/// faintly in a colour (the Today summary in the accent).
struct CardSurface: ViewModifier {
    var radius: CGFloat = Radius.card
    var padding: CGFloat = Space.l
    var tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(Palette.card)
                    if let tint {
                        shape.fill(LinearGradient(
                            colors: [tint.opacity(0.16), tint.opacity(0.05)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                    }
                }
                .shadow(color: Palette.shadow, radius: 16, y: 6)
            }
            .overlay { shape.strokeBorder(tint.map { $0.opacity(0.18) } ?? Palette.hairline, lineWidth: 1) }
    }
}

extension View {
    /// See `CardSurface`.
    func theoCard(radius: CGFloat = Radius.card, padding: CGFloat = Space.l, tint: Color? = nil) -> some View {
        modifier(CardSurface(radius: radius, padding: padding, tint: tint))
    }
}

// MARK: - Moments

/// The little burst when a task is checked off: a ring that swells and fades around the check,
/// and eight sparks that fly out in its colour. Runs once each time `trigger` changes; nothing
/// with Reduce Motion. At rest it draws nothing at all: every task line carries one, so the
/// ring and sparks exist only while they play.
struct CompletionBurst: View {
    let trigger: Int
    /// nil: the tint (the accent chosen in Settings).
    var color: Color? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Phase: CaseIterable {
        case rest, spark, fade
    }

    var body: some View {
        if !reduceMotion { sparks }
    }

    private var sparks: some View {
        Color.clear
            .phaseAnimator(Phase.allCases, trigger: trigger) { _, phase in
                // Rest → spark puts the burst in at once, spark → fade plays it, fade → rest
                // takes it away again.
                if phase != .rest {
                    burst(progress: phase == .fade ? 1 : 0)
                }
            } animation: { phase in
                phase == .fade ? .easeOut(duration: 0.55) : nil
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var style: AnyShapeStyle {
        color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(TintShapeStyle.tint)
    }

    private func burst(progress: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(style, lineWidth: 2)
                .scaleEffect(0.9 + progress * 0.9)
                .opacity(0.7 * (1 - progress))
            ForEach(0..<8, id: \.self) { index in
                Capsule()
                    .fill(style)
                    .opacity(index.isMultiple(of: 2) ? 1 : 0.6)
                    .frame(width: 2.5, height: index.isMultiple(of: 2) ? 6 : 4)
                    .offset(y: -(9 + progress * 13))
                    .rotationEffect(.degrees(Double(index) * 45 + 22.5))
                    .opacity(1 - progress)
                    .scaleEffect(1 - progress * 0.4)
            }
        }
    }
}

/// Confetti for a day whose plan is all done: a short, light shower from the top of the view,
/// in Theo's colours. Drawn on a canvas (cheap), gone after two seconds; nothing with Reduce
/// Motion.
struct ConfettiBurst: View {
    let trigger: Int
    var colors: [Color] = [.orange, .pink, .teal, .indigo, .yellow, .green, .purple]

    @State private var started: Date?

    private struct Piece {
        let x: Double, speed: Double, angle: Double, spin: Double, size: Double, color: Int, delay: Double
    }

    /// The same 70 pieces every time (a fixed pseudo-random sequence), so it never stutters.
    private static let pieces: [Piece] = {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(UInt64(1) << 53)
        }
        return (0..<70).map { index in
            Piece(x: next(), speed: 320 + next() * 380, angle: -.pi / 2 + (next() - 0.5) * 1.6,
                  spin: (next() - 0.5) * 14, size: 5 + next() * 5, color: index, delay: next() * 0.12)
        }
    }()

    var body: some View {
        TimelineView(.animation(paused: started == nil)) { context in
            Canvas { canvas, size in
                guard let started else { return }
                let elapsed = context.date.timeIntervalSince(started)
                for piece in Self.pieces {
                    let t = elapsed - piece.delay
                    guard t > 0 else { continue }
                    let origin = CGPoint(x: size.width * (0.2 + piece.x * 0.6), y: size.height * 0.35)
                    let x = origin.x + cos(piece.angle) * piece.speed * t * 0.55
                    let y = origin.y + sin(piece.angle) * piece.speed * t + 520 * t * t
                    let fade = max(0, min(1, (2.0 - elapsed) / 0.6))
                    guard fade > 0 else { continue }
                    var piecePath = canvas
                    piecePath.translateBy(x: x, y: y)
                    piecePath.rotate(by: .radians(piece.spin * t))
                    piecePath.opacity = fade
                    let rect = CGRect(x: -piece.size / 2, y: -piece.size / 4, width: piece.size, height: piece.size / 2)
                    piecePath.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(colors[piece.color % colors.count]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) {
            guard !Motion.reduceMotion else { return }
            started = .now
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.1))
                started = nil
            }
        }
    }
}
