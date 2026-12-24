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
    /// Mail: its page, its sidebar line and its tab.
    static let mail: Color = .cyan
    /// A mail Theo sorted as important: a calm indigo, so it never reads as overdue.
    static let mailImportant: Color = .indigo
    /// A task Theo suggests from a mail, before it's added.
    static let mailSuggestion: Color = .mint
    /// Theo's take on the tasks (the Buddy page).
    static let buddy: Color = .green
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

    /// Increase Contrast: a clear edge, where the hairline all but vanishes (a white card on
    /// the warm canvas is barely lighter than the page).
    @Environment(\.colorSchemeContrast) private var contrast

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
            .overlay {
                shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.35) : (tint.map { $0.opacity(0.18) } ?? Palette.hairline),
                                   lineWidth: 1)
            }
    }
}

extension View {
    /// See `CardSurface`.
    func theoCard(radius: CGFloat = Radius.card, padding: CGFloat = Space.l, tint: Color? = nil) -> some View {
        modifier(CardSurface(radius: radius, padding: padding, tint: tint))
    }

    /// iPhone and iPad: the page's list lies on Theo's canvas (warm paper, deep navy in dark
    /// mode) instead of the system's plain white or black, up behind the title and the bars.
    /// Its rows show the canvas too (`onTheoCanvas`). The Mac keeps its own window background.
    /// `isOn` false: the view as it is.
    @ViewBuilder
    func theoPageBackground(_ isOn: Bool = true) -> some View {
        #if os(iOS)
        if isOn {
            self
                .scrollContentBackground(.hidden)
                .background {
                    Palette.canvas.ignoresSafeArea()
                }
                .environment(\.onTheoCanvas, true)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

extension View {
    /// iPhone and iPad: a grouped list or form (History, a past day, Today So Far, Stand,
    /// Appointments) on Theo's canvas like the other pages, instead of the system's cool grey
    /// (or plain black in dark mode). Its sections lie on cards with `theoRows()`. The Mac keeps
    /// its own window background.
    @ViewBuilder
    func theoGroupedBackground() -> some View {
        #if os(iOS)
        self
            .scrollContentBackground(.hidden)
            .background {
                Palette.canvas.ignoresSafeArea()
            }
        #else
        self
        #endif
    }

    /// A grouped section's rows on Theo's card (white, or the deep blue-grey in dark mode) on the
    /// canvas of `theoGroupedBackground()`. Put it on a `Section` whose rows have no background
    /// of their own. The Mac: as it is.
    @ViewBuilder
    func theoRows() -> some View {
        #if os(iOS)
        listRowBackground(Palette.card)
        #else
        self
        #endif
    }
}

private struct OnTheoCanvasKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The page lies on Theo's canvas (`theoPageBackground`): a list's rows show it as well.
    var onTheoCanvas: Bool {
        get { self[OnTheoCanvasKey.self] }
        set { self[OnTheoCanvasKey.self] = newValue }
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
