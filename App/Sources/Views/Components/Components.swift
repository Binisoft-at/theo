import Foundation
import SwiftUI
import TheoCore

/// The round checkbox, Notes-style: a hollow ring when open (with a faint wash of its colour
/// for a priority); checked, the fill blooms out from the centre, the check draws itself in one
/// stroke and a small burst of sparks goes off around it. It gives way under the finger like a
/// real button.
struct CheckCircle: View {
    let done: Bool
    let priority: Priority
    var size: CGFloat = 22
    let action: () -> Void

    /// Goes up each time the circle gets checked, for the burst.
    @State private var bursts = 0
    /// On a selected Mac line (and wherever the system draws a strong highlight behind it) the
    /// circle turns white, as the line's text does: a red ring or an accent disc would vanish
    /// into the highlight.
    @Environment(\.backgroundProminence) private var prominence
    /// Increase Contrast: the open ring in full grey and a little thicker, so it stands out
    /// from the card (the faint one is under 2:1).
    @Environment(\.colorSchemeContrast) private var contrast
    /// The pointer is over it (the Mac's, the iPad's): a faint check shows what a click does.
    @State private var hovering = false

    private var onHighlight: Bool { prominence == .increased }

    private var ringColor: Color {
        if onHighlight { return Color.white.opacity(0.9) }
        guard priority == .normal else { return priority.color }
        return contrast == .increased ? Color.secondary : Color.secondary.opacity(0.5)
    }

    private var ringWidth: CGFloat {
        if contrast == .increased { return 2.2 }
        return priority == .normal ? 1.6 : 1.9
    }

    private var washColor: Color {
        guard priority != .normal else { return .clear }
        return onHighlight ? Color.white.opacity(0.15) : priority.color.opacity(0.1)
    }

    private var fillStyle: AnyShapeStyle {
        onHighlight ? AnyShapeStyle(Color.white) : AnyShapeStyle(TintShapeStyle.tint)
    }

    private var checkStyle: AnyShapeStyle {
        onHighlight ? AnyShapeStyle(TintShapeStyle.tint) : AnyShapeStyle(Color.white)
    }

    private var checkStroke: StrokeStyle {
        StrokeStyle(lineWidth: max(1.8, size * 0.1), lineCap: .round, lineJoin: .round)
    }

    /// The invisible margin around the circle that still takes the tap. On iPhone and iPad it
    /// makes a target of at least 44 points (Apple's minimum for a finger); the circle takes no
    /// more room for it (see `body`). The Mac's pointer needs only the small margin it always had.
    private var hitMargin: CGFloat {
        #if os(iOS)
        max(Self.layoutMargin, (44 - size) / 2)
        #else
        Self.layoutMargin
        #endif
    }

    /// The room the circle takes around itself in a layout (on each side), as it always has.
    static let layoutMargin: CGFloat = 4

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(washColor)
                    .opacity(done ? 0 : 1)
                Circle()
                    .strokeBorder(ringColor, lineWidth: ringWidth)
                    .opacity(done ? 0 : 1)
                CheckmarkShape()
                    .stroke(ringColor.opacity(0.55), style: StrokeStyle(lineWidth: max(1.6, size * 0.09), lineCap: .round, lineJoin: .round))
                    .frame(width: size * 0.46, height: size * 0.36)
                    .offset(y: size * 0.01)
                    .opacity(hovering && !done ? 1 : 0)
                Circle()
                    .fill(fillStyle)
                    .scaleEffect(done ? 1 : 0.3)
                    .opacity(done ? 1 : 0)
                CheckmarkShape()
                    .trim(from: 0, to: done ? 1 : 0)
                    .stroke(checkStyle, style: checkStroke)
                    .frame(width: size * 0.46, height: size * 0.36)
                    .offset(y: size * 0.01)
                    .animation(Motion.resolved(.easeOut(duration: 0.28).delay(done ? 0.08 : 0)), value: done)
            }
            .frame(width: size, height: size)
            .overlay { CompletionBurst(trigger: bursts, color: onHighlight ? Color.white : nil) }
            .animation(Motion.resolved(Motion.celebrate), value: done)
            .padding(hitMargin)
            .contentShape(Rectangle())
        }
        // Borderless inside list rows: a custom button style there can make the whole row act
        // as the button. The fill's spring is the feedback.
        .buttonStyle(.borderless)
        // The wider target overlaps what's around it instead of pushing it away.
        .padding(Self.layoutMargin - hitMargin)
        .accessibilityLabel(done ? "Mark as not done" : "Mark as done")
        .sensoryFeedback(.success, trigger: done) { old, new in new && !old }
        .onChange(of: done) { old, new in
            if new && !old { bursts += 1 }
        }
        // Only a pointer hovers (on iPad a trackpad, a mouse or Apple Pencil): a finger never.
        .onHover { inside in
            Motion.animate(Motion.hover) { hovering = inside }
        }
        #if os(macOS)
        .help(done ? "Mark as Not Done" : "Mark as Done (Space)")
        #endif
    }
}

/// A check mark drawn as one stroke (short leg, then the long one), so it can draw itself in.
struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

/// Priority in one control: tap steps through none → ! → !! → !!!, touch and hold (or the menu
/// arrow on Mac) picks a level directly.
struct PriorityButton: View {
    let priority: Priority
    let onChange: (Priority) -> Void

    var body: some View {
        Menu {
            ForEach(Priority.allCases.reversed()) { level in
                Button {
                    onChange(level)
                } label: {
                    if level == priority {
                        Label(level.title, systemImage: "checkmark")
                    } else {
                        Label(level.title, systemImage: level.symbol)
                    }
                }
            }
        } label: {
            if priority == .normal {
                Image(systemName: "exclamationmark")
            } else {
                Text(priority.marks)
                    .fontWeight(.heavy)
                    .foregroundStyle(priority.color)
            }
        } primaryAction: {
            onChange(priority.next)
        }
        .accessibilityLabel("Priority")
        .accessibilityValue(priority.title)
        .accessibilityHint("Tap to raise, touch and hold to choose")
    }
}

/// A progress ring (the Today header, the day review, the focus timer): a soft track and an arc
/// in the tint with round ends that grows smoothly to its new value. At nothing done it is the
/// track alone (a round end at 12 o'clock looked like a start).
struct ProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.0001, min(progress, 1)))
                .stroke(.tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(progress > 0 ? 1 : 0)
                .animation(Motion.resolved(Motion.layout), value: progress)
        }
    }
}

/// The day's Power Hours as one bar: what's done in the tint, what's still planned in a lighter
/// tint, and a usual day as a small mark. A plan clearly bigger than a usual day shows its
/// open part in Today's orange.
struct PowerMeter: View {
    let done: Double
    let open: Double
    var usual: Double = 0
    var warns = false

    var body: some View {
        GeometryReader { geometry in
            let scale = max(done + open, usual * 1.08, 0.0001)
            let width = geometry.size.width
            let height = geometry.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule()
                    .fill(warns ? AnyShapeStyle(Tint.today.opacity(0.45)) : AnyShapeStyle(TintShapeStyle.tint.opacity(0.32)))
                    .frame(width: width * (done + open) / scale)
                Capsule()
                    .fill(.tint)
                    .frame(width: width * done / scale)
                if usual > 0 {
                    Capsule()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: 2, height: height + 6)
                        .offset(x: min(width - 2, max(0, width * usual / scale - 1)))
                }
            }
            .frame(height: height)
        }
        .frame(height: 7)
        .animation(Motion.resolved(Motion.layout), value: done)
        .animation(Motion.resolved(Motion.layout), value: open)
        .accessibilityElement()
        .accessibilityLabel("Power Hours")
        .accessibilityValue(PowerHours.spoken("\(PowerHours.format(done)) done, \(PowerHours.format(open)) left"))
    }
}

/// A small ring that fills clockwise with how much of something is done: a line's subtasks, a
/// project's tasks. Drawn inside its frame, so it lines up with the text beside it.
struct MiniRing: View {
    let fraction: Double
    /// nil = the accent chosen in Settings.
    var tint: Color? = nil
    var lineWidth: CGFloat = 2

    private var arcStyle: AnyShapeStyle {
        tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(TintShapeStyle.tint)
    }

    var body: some View {
        let shown = min(max(fraction, 0), 1)
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(arcStyle, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .animation(Motion.resolved(Motion.celebrate), value: shown)
        .accessibilityHidden(true)
    }
}

/// A tag. On a task line (`compact`) it stays as calm as the rest of the line; on its own it
/// shows its colour.
struct TagChip: View {
    let tag: String
    var compact = true

    private var style: AnyShapeStyle {
        compact ? AnyShapeStyle(HierarchicalShapeStyle.secondary) : AnyShapeStyle(TheoColor.forTag(tag).color)
    }

    var body: some View {
        Text("#" + tag)
            .theoFont(compact ? .caption : .subheadline, weight: .medium)
            .foregroundStyle(style)
    }
}

/// Selectable capsule used for filters and quick picks.
struct ChipButton: View {
    let title: String
    var symbol: String?
    var color: Color = .accentColor
    let isOn: Bool
    /// false: on, the chip is still quiet (text-coloured words on a grey capsule), for a default
    /// such as Today's "All", so colour only shows once a real choice is made.
    var emphasized = true
    let action: () -> Void

    @Environment(\.self) private var environment
    // The app's own defaults, also inside the tour (its practice page has a store of its own).
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    init(title: String, symbol: String? = nil, color: Color = .accentColor, isOn: Bool, emphasized: Bool = true,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.isOn = isOn
        self.emphasized = emphasized
        self.action = action
    }

    /// The chosen accent itself when the chip uses the accent, so the text colour can be
    /// picked for the colour that's really shown.
    private var fill: Color {
        color == .accentColor ? (AccentChoice(rawValue: accentRaw) ?? .standard).color : color
    }

    /// Off, a chip steps back: grey words on a faint capsule, only its icon in its colour, so a
    /// row of them reads as quiet choices and the one that's on stands out.
    /// On but not emphasized, a chip reads as selected through its words alone (the text colour
    /// on a slightly deeper grey), without a fill of colour.
    var body: some View {
        let lit = isOn && emphasized
        let onInk = fill.onFillForeground(in: environment)
        let words: AnyShapeStyle = lit
            ? AnyShapeStyle(onInk)
            : (isOn ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
        let capsule: AnyShapeStyle = lit
            ? AnyShapeStyle(fill.gradient)
            : AnyShapeStyle(Color.secondary.opacity(isOn ? 0.16 : 0.09))
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .imageScale(.small)
                        .foregroundStyle(lit ? AnyShapeStyle(onInk) : AnyShapeStyle(fill))
                }
                Text(title)
                    .foregroundStyle(words)
            }
            .theoFont(.subheadline, weight: .medium)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                Capsule(style: .continuous)
                    .fill(capsule)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .animation(Motion.resolved(Motion.tap), value: isOn)
    }
}

extension Color {
    /// Text on a fill of this colour: near-black on bright fills (Notes Yellow, yellow), white
    /// on the others. White on Notes Yellow has about 2:1 contrast, too faint for small text.
    /// Uses the WCAG relative luminance of the colour as it's shown here (light or dark mode,
    /// and the page behind a see-through fill).
    func onFillForeground(in environment: EnvironmentValues) -> Color {
        let resolved = resolve(in: environment)
        let alpha = min(max(Double(resolved.opacity), 0), 1)
        let page: Double = environment.colorScheme == .dark ? 0 : 1
        func linear(_ component: Float) -> Double {
            let shown = min(max(Double(component) * alpha + page * (1 - alpha), 0), 1)
            return shown <= 0.04045 ? shown / 12.92 : pow((shown + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(resolved.red) + 0.7152 * linear(resolved.green) + 0.0722 * linear(resolved.blue)
        return luminance > 0.45 ? Color.black.opacity(0.85) : Color.white
    }
}

/// Floating toast with optional Undo, in Liquid Glass.
struct ToastView: View {
    let toast: Toast
    let dismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(toast.isWarning ? AnyShapeStyle(Color.red) : AnyShapeStyle(TintShapeStyle.tint))
                .symbolEffect(.bounce, value: toast.id)
            Text(toast.message)
                .theoFont(.subheadline, weight: .medium)
                // Large text: a second line rather than "Planned for Tom…".
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            if let undo = toast.undo {
                Button("Undo") {
                    // What comes back (a deleted line, a plan, a move) glides into place.
                    Motion.animate(Motion.list) { undo() }
                    dismiss()
                }
                .theoFont(.subheadline, weight: .semibold)
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular.interactive(), in: .capsule)
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

/// Empty-state block used inside lists: a symbol (or Theo the buddy), a title and one line.
struct EmptyHint: View {
    let symbol: String
    let title: String
    let message: String
    /// Theo in the symbol's place, with this face, while the figure is shown (Settings). The
    /// title and the line say what the page means; he's decoration.
    var buddy: TheoBuddy.Mood? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Prefs.buddyPresence, store: UserDefaults.standard) private var presenceRaw = BuddyPresence.standard.rawValue
    @State private var appeared = false

    var body: some View {
        VStack(spacing: Space.m) {
            figure
                .padding(.bottom, Space.s)
            Text(title)
                .theoFont(.title3, weight: .bold, design: .rounded)
                .multilineTextAlignment(.center)
            Text(message)
                .theoFont(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .onAppear {
            guard !appeared else { return }
            if reduceMotion { appeared = true } else { Motion.animate(Motion.layout) { appeared = true } }
        }
    }

    /// Theo (smaller at the largest text sizes), or the symbol on its disc.
    @ViewBuilder
    private var figure: some View {
        let presence = BuddyPresence(rawValue: presenceRaw) ?? .standard
        if let buddy, presence.showsFigure {
            let side: CGFloat = typeSize.isAccessibilitySize ? 64 : presence.emptyPageSize
            TheoBuddy(mood: buddy, detail: .full)
                .frame(width: side, height: side)
        } else {
            ZStack {
                Circle()
                    .fill(.tint.opacity(0.1))
                Circle()
                    .strokeBorder(.tint.opacity(0.16), lineWidth: 1)
                    .padding(-10)
                    .opacity(appeared ? 1 : 0)
                    .scaleEffect(appeared ? 1 : 0.85)
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .symbolEffect(.bounce, value: appeared)
            }
            .frame(width: 84, height: 84)
        }
    }
}

extension Text {
    /// German text in the English app (the Thalia parts): marked as German, so VoiceOver reads
    /// it with a German voice.
    init(german text: String) {
        var attributed = AttributedString(text)
        attributed.languageIdentifier = "de"
        self.init(attributed)
    }
}

/// A form section's heading: a small symbol in the colour of what the section is about, and its
/// name in bold, in sentence case, the way Apple's Fitness and Health title their sections.
struct SectionHeading<Trailing: View>: View {
    private let title: String
    private let symbol: String
    private let color: Color
    private let trailing: Trailing

    init(_ title: String, symbol: String, color: Color = .secondary, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .imageScale(.medium)
                .frame(minWidth: 18)
            Text(title)
                .foregroundStyle(.primary)
            trailing
        }
        .theoFont(.subheadline, weight: .semibold, design: .rounded)
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension SectionHeading where Trailing == EmptyView {
    init(_ title: String, symbol: String, color: Color = .secondary) {
        self.init(title, symbol: symbol, color: color) { EmptyView() }
    }
}

/// On iPhone and iPad a sheet covers or dims the page's toast: the Undo of a change made in the
/// sheet (an appointment answered, traits applied, a stand noted) and messages like "Saved"
/// show inside the sheet too, as in Details, where they can be tapped.
struct SheetToast: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        #if os(iOS)
        content.overlay(alignment: .bottom) {
            if let toast = app.toast {
                ToastView(toast: toast) {
                    Motion.animate(Motion.layout) { app.toast = nil }
                }
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        #else
        content
        #endif
    }
}

extension View {
    /// See `SheetToast`.
    func sheetToast() -> some View {
        modifier(SheetToast())
    }
}

extension View {
    /// A half-height sheet over a busy page: frosted thickly enough that the page's coloured
    /// buttons don't show through behind the sheet's own ("Bring Over" behind "Done").
    @ViewBuilder
    func theoSheetBackground() -> some View {
        #if os(iOS)
        presentationBackground(.thickMaterial)
        #else
        self
        #endif
    }
}
