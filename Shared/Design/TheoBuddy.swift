import SwiftUI

/// Theo, "Your Task Buddy" (Unison Buddy Design System 1.0): a blue notebook standing upright,
/// with strongly rounded corners, exactly three ivory rings on the left, a folded ivory corner
/// at the top right, a small dark face (two capsule eyes, a little smile) and a big mint check
/// held in front, on short soft feet. Never mirrored: the rings stay left, the corner right.
///
/// Drawn from shapes instead of image files, so it is sharp at every size and the same on the
/// iPhone, iPad, Mac, watch and in the widgets. The numbers are the design's 1000 × 1000
/// master; the view shows a square crop around the figure (`Detail`).
///
/// Decorative: VoiceOver skips it. What it means is always said in text beside it. It moves only
/// when asked (`nod`, `cheer`), once and briefly, and not at all with Reduce Motion. The check
/// it holds is part of the character, not a sign that anything was done.
struct TheoBuddy: View {
    /// The face. `happy` (soft bows, a wider smile) after something was really done; `resting`
    /// (closed bows) for a quiet evening; `uncertain` (a flat mouth) when something is missing.
    enum Mood: Equatable {
        case neutral, happy, resting, uncertain
    }

    /// How much of the figure is drawn. `full`: hands and feet too (empty pages, the tour, the
    /// day's end). `avatar`: the notebook, its face and the check (small spots, widgets).
    /// `mark`: just the notebook and its face (24 points and less).
    enum Detail {
        case full, avatar, mark
    }

    var mood: Mood = .neutral
    var detail: Detail = .full
    /// Change it once per confirmed check-off: a short nod (about half a second).
    var nod: Int = 0
    /// Change it once when a day's plan is all done: the check is raised once (under 0.9 s).
    var cheer: Int = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            figure(Master(detail: detail, side: side))
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        #if os(iOS)
        // Smart Invert leaves him blue, as it does photos (inverted, the notebook turns orange).
        .accessibilityIgnoresInvertColors()
        #endif
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // MARK: - Drawing

    private func figure(_ m: Master) -> some View {
        ZStack(alignment: .topLeading) {
            if detail == .full {
                Path(ellipseIn: m.oval(482, 738, 250, 24))
                    .fill(Color.black.opacity(0.16))
                    .blur(radius: m.l(10))
                feet(m)
            }
            notebook(m)
            face(m)
            if detail != .mark {
                held(m)
            }
        }
        .frame(width: m.side, height: m.side, alignment: .topLeading)
        // The plain counter is the trigger, and Reduce Motion only keeps him still: switching it
        // on or off never plays a gesture by itself.
        .phaseAnimator(NodPhase.allCases, trigger: nod) { content, phase in
            content
                .rotationEffect(.degrees(reduceMotion ? 0 : phase.angle), anchor: .bottom)
                .offset(y: reduceMotion ? 0 : phase.drop * m.side)
        } animation: { phase in
            phase.animation
        }
    }

    private func feet(_ m: Master) -> some View {
        let fill = LinearGradient(colors: [Self.bodyDeep, Self.shade],
                                  startPoint: m.unit(480, 648), endPoint: m.unit(480, 740))
        return ZStack(alignment: .topLeading) {
            Path(ellipseIn: m.oval(378, 694, 72, 46))
                .fill(fill.shadow(.inner(color: .black.opacity(0.2), radius: m.l(8), x: m.l(-4), y: m.l(-6))))
            Path(ellipseIn: m.oval(586, 694, 72, 46))
                .fill(fill.shadow(.inner(color: .black.opacity(0.2), radius: m.l(8), x: m.l(-4), y: m.l(-6))))
        }
    }

    /// The cover with its thickness, the folded corner and the three rings.
    private func notebook(_ m: Master) -> some View {
        let bodyFill = RadialGradient(
            stops: [
                .init(color: Self.rgb(0x86A9F4), location: 0),
                .init(color: Self.body, location: 0.3),
                .init(color: Self.bodyDeep, location: 0.72),
                .init(color: Self.shade, location: 1),
            ],
            center: m.unit(376, 265), startRadius: 0, endRadius: m.l(500)
        )
        let soft = detail != .mark
        return ZStack(alignment: .topLeading) {
            Self.cover(m, dx: 20, dy: 12).fill(Self.shade)
            Self.cover(m, dx: 10, dy: 6).fill(Self.ivoryShade)
            if soft {
                Self.cover(m, dx: 0, dy: 0)
                    .fill(bodyFill
                        .shadow(.inner(color: Self.shade.opacity(0.75), radius: m.l(20), x: m.l(-14), y: m.l(-18)))
                        .shadow(.inner(color: .white.opacity(0.18), radius: m.l(20), x: m.l(12), y: m.l(14))))
                Path(ellipseIn: m.oval(400, 250, 130, 60))
                    .fill(Color.white.opacity(0.10))
                    .blur(radius: m.l(10))
                Self.flap(m).offsetBy(dx: m.l(-6), dy: m.l(8))
                    .fill(Color.black.opacity(0.18))
                    .blur(radius: m.l(10))
            } else {
                Self.cover(m, dx: 0, dy: 0).fill(bodyFill)
            }
            Self.flap(m)
                .fill(LinearGradient(colors: [Self.ivory, Self.ivoryShade],
                                     startPoint: m.unit(600, 175), endPoint: m.unit(600, 303))
                    .shadow(.inner(color: .black.opacity(soft ? 0.22 : 0), radius: m.l(10), x: m.l(-4), y: m.l(-6))))
            ForEach(Self.ringCenters, id: \.self) { y in
                Path(ellipseIn: m.oval(Self.left + 50, y + 4, 15, 18))
                    .fill(Self.shade.opacity(0.65))
                Path(roundedRect: m.rect(Self.left - 78, y - 31, 136, 62), cornerRadius: m.l(31))
                    .fill(LinearGradient(colors: [Self.ivory, Self.ivoryShade],
                                         startPoint: m.unit(Self.left, y - 31), endPoint: m.unit(Self.left, y + 31))
                        .shadow(.inner(color: .black.opacity(soft ? 0.22 : 0), radius: m.l(10), x: m.l(-4), y: m.l(-6))))
            }
        }
    }

    private func face(_ m: Master) -> some View {
        // Small figures get slightly bolder lines, so the face still reads.
        let line = max(m.l(11), detail == .mark ? 1.4 : 1)
        let stroke = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
        return ZStack(alignment: .topLeading) {
            switch mood {
            case .neutral, .uncertain:
                ForEach(Self.eyeOffsets, id: \.self) { dx in
                    Path(roundedRect: m.rect(486 + dx - 14, 322 - 26, 28, 52), cornerRadius: m.l(14))
                        .fill(Self.faceColor)
                }
            case .happy:
                Path { path in
                    for dx in Self.eyeOffsets {
                        path.move(to: m.p(486 + dx - 17, 328))
                        path.addQuadCurve(to: m.p(486 + dx + 17, 328), control: m.p(486 + dx, 302))
                    }
                }
                .stroke(Self.faceColor, style: stroke)
            case .resting:
                Path { path in
                    for dx in Self.eyeOffsets {
                        path.move(to: m.p(486 + dx - 17, 320))
                        path.addQuadCurve(to: m.p(486 + dx + 17, 320), control: m.p(486 + dx, 340))
                    }
                }
                .stroke(Self.faceColor, style: stroke)
            }
            Path { path in
                switch mood {
                case .happy:
                    path.move(to: m.p(448, 384))
                    path.addQuadCurve(to: m.p(524, 384), control: m.p(486, 424))
                case .uncertain:
                    path.move(to: m.p(466, 396))
                    path.addQuadCurve(to: m.p(506, 394), control: m.p(486, 398))
                case .neutral, .resting:
                    path.move(to: m.p(452, 390))
                    path.addQuadCurve(to: m.p(520, 390), control: m.p(486, 418))
                }
            }
            .stroke(Self.faceColor, style: stroke)
        }
    }

    /// The mint check, and the hands holding it (full figure only). Raised once on `cheer`.
    private func held(_ m: Master) -> some View {
        let mint = LinearGradient(
            stops: [
                .init(color: Self.mintLight, location: 0),
                .init(color: Self.mint, location: 0.55),
                .init(color: Self.mintShade, location: 1),
            ],
            startPoint: m.unit(500, 380), endPoint: m.unit(500, 690)
        )
        let wide = StrokeStyle(lineWidth: m.l(92), lineCap: .round, lineJoin: .round)
        let hand = RadialGradient(
            stops: [
                .init(color: Self.light, location: 0),
                .init(color: Self.body, location: 0.45),
                .init(color: Self.shade, location: 1),
            ],
            center: m.unit(470, 440), startRadius: 0, endRadius: m.l(360)
        )
        return ZStack(alignment: .topLeading) {
            Self.check(m, dy: 12).stroke(Self.mintShade, style: wide)
            Self.check(m, dy: 0).stroke(mint, style: wide)
            Path { path in
                path.move(to: m.p(336, 516))
                path.addLine(to: m.p(444, 616))
                path.addLine(to: m.p(676, 394))
            }
            .stroke(Self.mintLight.opacity(0.75), style: StrokeStyle(lineWidth: m.l(18), lineCap: .round, lineJoin: .round))
            if detail == .full {
                Self.hand(m, x: 318, y: 590, degrees: -20)
                    .fill(hand.shadow(.inner(color: .black.opacity(0.22), radius: m.l(10), x: m.l(-4), y: m.l(-6))))
                Self.hand(m, x: 688, y: 496, degrees: 28)
                    .fill(hand.shadow(.inner(color: .black.opacity(0.22), radius: m.l(10), x: m.l(-4), y: m.l(-6))))
            }
        }
        .phaseAnimator(LiftPhase.allCases, trigger: cheer) { content, phase in
            content
                .scaleEffect(phase.raised && !reduceMotion ? 1.06 : 1, anchor: m.unit(513, 525))
                .offset(y: phase.raised && !reduceMotion ? -m.l(46) : 0)
        } animation: { phase in
            phase.animation
        }
    }

    // MARK: - Shapes (master coordinates)

    private static let left: CGFloat = 250
    private static let top: CGFloat = 175
    private static let right: CGFloat = 700
    private static let bottom: CGFloat = 675
    /// The cover's corner radius: strongly rounded.
    private static let corner: CGFloat = 96
    /// How far the folded corner reaches along each edge.
    private static let fold: CGFloat = 128
    private static let ringCenters: [CGFloat] = [318, 436, 554]
    /// The eyes' distance from the face's centre line (x 486).
    private static let eyeOffsets: [CGFloat] = [-54, 54]

    /// The cover: a rounded rectangle whose top right corner is folded away.
    private static func cover(_ m: Master, dx: CGFloat, dy: CGFloat) -> Path {
        let l = left + dx, t = top + dy, r = right + dx, b = bottom + dy
        let k: CGFloat = 16
        var path = Path()
        path.move(to: m.p(l + corner, t))
        path.addLine(to: m.p(r - fold - k, t))
        path.addQuadCurve(to: m.p(r - fold + k * 0.7, t + k * 0.7), control: m.p(r - fold, t))
        path.addLine(to: m.p(r - k * 0.7, t + fold - k * 0.7))
        path.addQuadCurve(to: m.p(r, t + fold + k), control: m.p(r, t + fold))
        path.addArc(tangent1End: m.p(r, b), tangent2End: m.p(l, b), radius: m.l(corner))
        path.addArc(tangent1End: m.p(l, b), tangent2End: m.p(l, t), radius: m.l(corner))
        path.addArc(tangent1End: m.p(l, t), tangent2End: m.p(r, t), radius: m.l(corner))
        path.closeSubpath()
        return path
    }

    /// The folded corner: the page's ivory back, turned over onto the cover.
    private static func flap(_ m: Master) -> Path {
        let ax = right - fold, ay = top
        let bx = right, by = top + fold
        let cx = right - fold + 6, cy = top + fold - 6
        let k: CGFloat = 18
        var path = Path()
        path.move(to: m.p(ax, ay + k))
        path.addQuadCurve(to: m.p(ax + k * 0.7, ay + k * 0.7), control: m.p(ax, ay))
        path.addLine(to: m.p(bx - k * 0.7, by - k * 0.7))
        path.addQuadCurve(to: m.p(bx - k, by), control: m.p(bx, by))
        path.addLine(to: m.p(cx + 26, cy))
        path.addQuadCurve(to: m.p(cx, cy - 26), control: m.p(cx, cy))
        path.closeSubpath()
        return path
    }

    private static func check(_ m: Master, dy: CGFloat) -> Path {
        var path = Path()
        path.move(to: m.p(338, 540 + dy))
        path.addLine(to: m.p(446, 642 + dy))
        path.addLine(to: m.p(688, 408 + dy))
        return path
    }

    /// A round mitten, turned a little towards the check.
    private static func hand(_ m: Master, x: CGFloat, y: CGFloat, degrees: CGFloat) -> Path {
        let center = m.p(x, y)
        let turn = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: degrees * .pi / 180)
            .translatedBy(x: -center.x, y: -center.y)
        return Path(ellipseIn: m.oval(x, y, 62, 54)).applying(turn)
    }

    // MARK: - Colours (the design's character colours; never used for text or buttons)

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }

    private static let body = rgb(0x5F8FEB)
    private static let light = rgb(0xA2BFFA)
    private static let bodyDeep = rgb(0x4A78DA)
    private static let shade = rgb(0x3564B7)
    private static let faceColor = rgb(0x17213B)
    private static let ivory = rgb(0xFFF8EE)
    private static let ivoryShade = rgb(0xDCC6A6)
    private static let mint = rgb(0x79E2C3)
    private static let mintLight = rgb(0xB4F3E0)
    private static let mintShade = rgb(0x3DB892)

    // MARK: - Moves (each plays once per change of its trigger, about half a second)

    /// A short nod: down and forward, a little back, upright again.
    private enum NodPhase: CaseIterable {
        case rest, down, back

        var angle: Double {
            switch self {
            case .rest: 0
            case .down: -5
            case .back: 2
            }
        }

        /// How far the figure dips, as a share of its size.
        var drop: CGFloat {
            self == .down ? 0.02 : 0
        }

        var animation: Animation {
            switch self {
            case .down: .easeOut(duration: 0.16)
            case .back: .easeInOut(duration: 0.18)
            case .rest: .easeInOut(duration: 0.18)
            }
        }
    }

    /// The check raised once and lowered again: 0.28 s up, a moment held, 0.36 s down.
    private enum LiftPhase: CaseIterable {
        case rest, up, held

        var raised: Bool {
            self != .rest
        }

        var animation: Animation {
            switch self {
            case .up: .snappy(duration: 0.28)
            case .held: .linear(duration: 0.22)
            case .rest: .smooth(duration: 0.36)
            }
        }
    }
}

/// Maps the 1000 × 1000 master onto the view: a square crop around the figure, scaled to `side`.
private struct Master {
    let side: CGFloat
    let originX: CGFloat
    let originY: CGFloat
    /// Points per master unit.
    let u: CGFloat

    init(detail: TheoBuddy.Detail, side: CGFloat) {
        // The crops: the whole figure with its shadow; without hands and feet; the notebook alone.
        let crop: (x: CGFloat, y: CGFloat, size: CGFloat)
        switch detail {
        case .full: crop = (156, 163, 610)
        case .avatar: crop = (163, 147, 580)
        case .mark: crop = (166, 151, 560)
        }
        self.side = side
        originX = crop.x
        originY = crop.y
        u = side / crop.size
    }

    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: (x - originX) * u, y: (y - originY) * u)
    }

    func l(_ length: CGFloat) -> CGFloat {
        length * u
    }

    func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(origin: p(x, y), size: CGSize(width: l(width), height: l(height)))
    }

    /// An ellipse around a centre, by its two radii.
    func oval(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGRect {
        rect(cx - rx, cy - ry, rx * 2, ry * 2)
    }

    /// A master point as a unit point of the view (for gradients and anchors).
    func unit(_ x: CGFloat, _ y: CGFloat) -> UnitPoint {
        guard side > 0 else { return .center }
        let point = p(x, y)
        return UnitPoint(x: point.x / side, y: point.y / side)
    }
}
