#if os(iOS)
import SwiftUI
import TheoCore
import UIKit

/// Opens Test Notes as a sheet over whatever is on screen (another sheet or the tour included),
/// from the round button, Settings or ⇧⌘K on an iPad keyboard.
@MainActor
enum TestNotesPresenter {
    /// The window Theo's pages are in, not the round button's.
    static var mainWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let windows = scene?.windows.filter { !($0 is TestNotesBubbleWindow) && $0.rootViewController != nil } ?? []
        return windows.first { $0.isKeyWindow } ?? windows.first { $0.windowLevel == .normal } ?? windows.first
    }

    static func topController(in window: UIWindow?) -> UIViewController? {
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    /// Test Notes, with a new note holding a picture of the screen (or the screenshot given)
    /// unless `picture` is false.
    static func open(picture: Bool = true, screenshot: Data? = nil) {
        guard let window = mainWindow, let top = topController(in: window), !(top is TestNotesHost) else { return }
        let store = TestNotesStore.shared
        if picture || screenshot != nil {
            let shot = screenshot ?? ScreenGrab.capture(window)
            store.begin(screen: AppModel.shared?.testNoteScreen ?? "Theo", screenshot: shot)
        }
        top.present(TestNotesHost(store: store), animated: true)
    }

    /// The share sheet with the notes' file; `completion` hears whether it went somewhere.
    static func share(_ url: URL, completion: @escaping (Bool) -> Void) {
        guard let top = topController(in: mainWindow) else { return }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.completionWithItemsHandler = { _, completed, _, _ in completion(completed) }
        if let popover = activity.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(activity, animated: true)
    }
}

/// The sheet Test Notes is in, with Theo's accent, Light / Dark and text size.
final class TestNotesHost: UIHostingController<AnyView> {
    init(store: TestNotesStore) {
        let closer = SheetCloser()
        var content = AnyView(
            TestNotesView(store: store, onClose: { closer.close() })
                .modifier(TestNotesLook())
                .theoStoredTextSize()
        )
        if let app = AppModel.shared { content = AnyView(content.environment(app)) }
        super.init(rootView: content)
        closer.host = self
        modalPresentationStyle = .pageSheet
        sheetPresentationController?.prefersGrabberVisible = true
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}

private final class SheetCloser {
    weak var host: UIViewController?

    @MainActor func close() {
        host?.dismiss(animated: true)
    }
}

/// Theo's accent and Light / Dark setting for the sheet, which UIKit presents outside RootView.
private struct TestNotesLook: ViewModifier {
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.standard.rawValue
    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceChoice.system.rawValue

    func body(content: Content) -> some View {
        content
            .tint((AccentChoice(rawValue: accentRaw) ?? .standard).color)
            .preferredColorScheme((AppearanceChoice(rawValue: appearanceRaw) ?? .system).colorScheme)
    }
}

/// The small round button for test notes, at the edge of the screen above everything (sheets
/// too), in a window of its own so pictures of the screen leave it out. Tap: a new note with a
/// picture of the screen. Drag: anywhere along either side. Hold: New Note, All Notes, Hide
/// Button. A screenshot taken in Theo makes it glow for a few seconds; a tap then uses the
/// picture from that moment. Settings → Backups & Help → Test Notes turns it off.
@MainActor
final class TestNotesBubble {
    static let shared = TestNotesBubble()

    private var window: TestNotesBubbleWindow?
    private let state = BubbleState()
    private var started = false
    private var geometryWatch: NSKeyValueObservation?
    /// The picture taken as the owner took a screenshot, and when.
    private var screenshotPicture: (data: Data, at: Date)?

    private static let sideKey = "testNotes.bubble.right"
    private static let heightKey = "testNotes.bubble.height"
    static let size: CGFloat = 48
    private static let margin: CGFloat = 6

    var isOn: Bool { UserDefaults.standard.object(forKey: Prefs.testNotesButton) as? Bool ?? true }
    /// Never in screenshots (-TheoDemo), unless they're of test notes.
    private var isAllowed: Bool {
        !Persistence.isDemo || ProcessInfo.processInfo.arguments.contains("-TheoTestNotes")
    }

    /// Once, when Theo's window is up.
    func start() {
        guard !started else {
            update()
            return
        }
        started = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TestNotesBubble.shared.screenshotTaken() }
        }
        center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TestNotesBubble.shared.update() }
        }
        update()
        // The window may not be key yet the moment RootView appears.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            TestNotesBubble.shared.update()
        }
        // Screenshots: Test Notes open with a note begun on Today.
        if Persistence.isDemo && ProcessInfo.processInfo.arguments.contains("-TheoTestNotes") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                TestNotesPresenter.open()
                TestNotesStore.shared.draft.text = "The plus button is hard to reach with one hand. Could it sit lower?"
                try? await Task.sleep(for: .seconds(1.5))
                ShotLog.note("test notes up")
            }
        }
    }

    /// Shown or hidden as the setting says, in the scene in front.
    func update() {
        guard isOn, isAllowed, let main = TestNotesPresenter.mainWindow, let scene = main.windowScene else {
            window?.isHidden = true
            return
        }
        if window == nil || window?.windowScene !== scene {
            window?.isHidden = true
            let made = TestNotesBubbleWindow(windowScene: scene)
            made.windowLevel = .normal + 1
            made.backgroundColor = .clear
            made.rootViewController = BubbleController(state: state, bubble: self)
            window = made
            geometryWatch = scene.observe(\.effectiveGeometry, options: [.new]) { _, _ in
                Task { @MainActor in TestNotesBubble.shared.place() }
            }
        }
        place()
        window?.isHidden = false
    }

    /// The saved side and height, kept inside the screen's safe area.
    func place() {
        guard let window, let main = TestNotesPresenter.mainWindow else { return }
        let bounds = main.bounds
        let insets = main.safeAreaInsets
        let size = Self.size
        let defaults = UserDefaults.standard
        let right = defaults.object(forKey: Self.sideKey) as? Bool ?? true
        let fraction = defaults.object(forKey: Self.heightKey) as? Double ?? 0.58
        let top = insets.top + Self.margin
        let bottom = bounds.height - insets.bottom - size - Self.margin
        let y = top + (max(bottom - top, 0)) * CGFloat(min(max(fraction, 0), 1))
        let x = right ? bounds.width - insets.right - size - Self.margin : insets.left + Self.margin
        window.frame = CGRect(x: x, y: y, width: size, height: size)
    }

    /// A drag: the button follows the finger, then goes to the nearer side.
    func drag(to point: CGPoint, ended: Bool) {
        guard let window, let main = TestNotesPresenter.mainWindow else { return }
        let size = Self.size
        let bounds = main.bounds
        let insets = main.safeAreaInsets
        if !ended {
            window.frame = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
            return
        }
        let top = insets.top + Self.margin
        let bottom = bounds.height - insets.bottom - size - Self.margin
        let fraction = bottom > top ? (point.y - size / 2 - top) / (bottom - top) : 0.5
        UserDefaults.standard.set(point.x > bounds.midX, forKey: Self.sideKey)
        UserDefaults.standard.set(Double(min(max(fraction, 0), 1)), forKey: Self.heightKey)
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0) {
            self.place()
        }
    }

    func tapped() {
        if let picture = screenshotPicture, Date().timeIntervalSince(picture.at) < 10 {
            screenshotPicture = nil
            state.glows = false
            TestNotesPresenter.open(screenshot: picture.data)
        } else {
            TestNotesPresenter.open()
        }
    }

    func hide() {
        UserDefaults.standard.set(false, forKey: Prefs.testNotesButton)
        update()
    }

    /// A screenshot in Theo: the picture of that moment waits for a tap, and the button glows.
    private func screenshotTaken() {
        guard isOn, isAllowed, window?.isHidden == false, let main = TestNotesPresenter.mainWindow,
              let data = ScreenGrab.capture(main) else { return }
        let now = Date()
        screenshotPicture = (data, now)
        state.glows = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            if self.screenshotPicture?.at == now {
                self.screenshotPicture = nil
                self.state.glows = false
            }
        }
    }
}

/// The round button's window: as big as the button, so touches beside it reach Theo.
final class TestNotesBubbleWindow: UIWindow {}

@MainActor
@Observable
private final class BubbleState {
    var glows = false
}

/// The button: tap, drag and hold (a menu).
private final class BubbleController: UIViewController, UIContextMenuInteractionDelegate {
    private let state: BubbleState
    private weak var bubble: TestNotesBubble?

    init(state: BubbleState, bubble: TestNotesBubble) {
        self.state = state
        self.bubble = bubble
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let face = UIHostingController(rootView: BubbleFace(state: state, store: TestNotesStore.shared))
        face.view.backgroundColor = .clear
        addChild(face)
        face.view.frame = view.bounds
        face.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(face.view)
        face.didMove(toParent: self)

        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        view.addInteraction(UIContextMenuInteraction(delegate: self))
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Test Notes"
        view.accessibilityHint = "Starts a test note with a picture of the screen."
        view.accessibilityTraits = .button
    }

    @objc private func tap() {
        bubble?.tapped()
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        guard let main = TestNotesPresenter.mainWindow else { return }
        let point = gesture.location(in: main)
        switch gesture.state {
        case .changed:
            bubble?.drag(to: point, ended: false)
        case .ended, .cancelled, .failed:
            bubble?.drag(to: point, ended: true)
        default:
            break
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [
                UIAction(title: "New Note", image: UIImage(systemName: "square.and.pencil")) { _ in
                    TestNotesPresenter.open()
                },
                UIAction(title: "All Notes", image: UIImage(systemName: "list.bullet")) { _ in
                    TestNotesPresenter.open(picture: false)
                },
                UIAction(title: "Hide Button", image: UIImage(systemName: "eye.slash"),
                         attributes: []) { _ in
                    TestNotesBubble.shared.hide()
                },
            ])
        }
    }
}

/// The button's face: a glass circle with a speech bubble, the number of new notes, and a glow
/// after a screenshot.
private struct BubbleFace: View {
    let state: BubbleState
    let store: TestNotesStore

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: state.glows ? "camera.viewfinder" : "text.bubble.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(state.glows ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tint))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: TestNotesBubble.size - 4, height: TestNotesBubble.size - 4)
                .background {
                    if state.glows {
                        Circle().fill(.tint)
                    }
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .scaleEffect(state.glows ? 1.08 : 1)
                .animation(.spring(duration: 0.35), value: state.glows)
            if store.newCount > 0 {
                Text(verbatim: store.newCount > 9 ? "9+" : "\(store.newCount)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 17, minHeight: 17)
                    .background(Capsule().fill(Tint.todayInk))
            }
        }
        .frame(width: TestNotesBubble.size, height: TestNotesBubble.size)
        .modifier(BubbleTint())
    }
}

private struct BubbleTint: ViewModifier {
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.standard.rawValue
    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceChoice.system.rawValue

    func body(content: Content) -> some View {
        content
            .tint((AccentChoice(rawValue: accentRaw) ?? .standard).color)
            .preferredColorScheme((AppearanceChoice(rawValue: appearanceRaw) ?? .system).colorScheme)
    }
}
#endif
