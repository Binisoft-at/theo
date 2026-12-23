import AppIntents
import Foundation
import TheoCore

/// A system Focus that shows only some groups in Theo: Settings → Focus → the Focus (Work, say) →
/// Add Filter → Theo → Groups (on the Mac: System Settings → Focus). While that Focus is on,
/// Today, Plan, the menu bar panel, "What's Left Today" and the widgets show only those groups'
/// tasks, with their subgroups'; with "Only Their Reminders" (on by default) only their reminders
/// come through. Today says so under its card, with "Show All" to set it aside for the moment.
/// iPhone, iPad and Mac; it needs no entitlement, and the watch never builds it.
///
/// The system runs `perform()` when the Focus turns on, when its filter is edited and, with the
/// default values (no groups), when it turns off, also while Theo isn't running: it starts Theo
/// in the background for it. Theo only notes the groups (`FocusFilterState`); RootView asks the
/// system again whenever a window comes to the front (`reconcile(_:)`).
struct TheoFocusFilter: SetFocusFilterIntent {
    // In the answers' language, as the summary below is (App/Resources/Intents.xcstrings).
    static let title: LocalizedStringResource = LocalizedStringResource("Show Only Some Groups", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("During this Focus, Theo shows only these groups' tasks (with their subgroups) on Today, Plan and the widgets.", table: "Intents"))

    @Parameter(title: LocalizedStringResource("Groups", table: "Intents"))
    var groups: [GroupEntity]?

    @Parameter(title: LocalizedStringResource("Only Their Reminders", table: "Intents"), default: true)
    var filterReminders: Bool

    /// How Focus settings show the filter: "Work, Errands", with "Only their reminders" under it.
    /// Kept quick: it only reads the chosen groups' names.
    var displayRepresentation: DisplayRepresentation {
        let names = (groups ?? []).map { $0.name }
        // The words in the answers' language (App/Resources/Intents.xcstrings), as Settings is.
        guard !names.isEmpty else {
            return DisplayRepresentation(title: LocalizedStringResource("Every group", table: "Intents"))
        }
        let title = names.joined(separator: ", ")
        if filterReminders {
            return DisplayRepresentation(title: "\(title)", subtitle: LocalizedStringResource("Only their reminders", table: "Intents"))
        }
        return DisplayRepresentation(title: "\(title)")
    }

    /// Which of Theo's notifications come through during the Focus: with "Only Their Reminders",
    /// the reminders of the chosen groups and the groups inside them (each reminder names its
    /// group and the groups around it, `FocusGroups.criteria`) and whatever names no group (the
    /// morning summary, the focus timer); Quick Entry's reminders and other groups' stay quiet.
    /// Otherwise everything the Focus lets Theo send.
    var appContext: FocusFilterAppContext {
        let ids = (groups ?? []).map { $0.id }
        guard filterReminders, !ids.isEmpty else {
            return FocusFilterAppContext(notificationFilterPredicate: NSPredicate(value: true))
        }
        return FocusFilterAppContext(notificationFilterPredicate: Self.reminderRule(for: ids))
    }

    /// The notification rule `FocusGroups.letsThrough(_:chosen:)` describes.
    private static func reminderRule(for ids: [UUID]) -> NSPredicate {
        var rules = [NSPredicate(format: "SELF == nil"), NSPredicate(format: "SELF == %@", "")]
        rules += ids.map { NSPredicate(format: "SELF CONTAINS %@", $0.uuidString) }
        return NSCompoundPredicate(orPredicateWithSubpredicates: rules)
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        // Never the screenshot demo (its groups are other ones).
        guard !Persistence.isDemo else { return .result() }
        Self.take(groups)
        return .result()
    }
}

extension TheoFocusFilter {
    /// Asks the system which filter is on now and takes its groups: the Focus may have changed
    /// while Theo wasn't running, or its `perform()` found the groups before iCloud had brought
    /// them to this device. Kept as it is when the system can't say.
    @MainActor
    static func reconcile(_ app: AppModel) async {
        guard !app.isSandbox, !Persistence.isDemo else { return }
        guard let filter = try? await TheoFocusFilter.current else { return }
        take(filter.groups)
    }

    /// Notes the groups (on this device only), hands them to the pages and, when they changed,
    /// rebuilds the widgets at once.
    @MainActor
    private static func take(_ groups: [GroupEntity]?) {
        let changed = FocusFilterState.set((groups ?? []).map { $0.id })
        AppModel.shared?.applyFocusFilter(FocusFilterState.groupIDs)
        if changed {
            NotificationCenter.default.post(name: WidgetSnapshotWriter.refreshRequest, object: nil)
        }
    }
}
