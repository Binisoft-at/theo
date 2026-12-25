import SwiftUI
import TheoCore

/// A mail's key as a sheet's item: `sheet(item:)` needs something Identifiable, and a plain
/// String isn't.
struct MailSheetKey: Identifiable, Hashable {
    let id: String

    init(_ id: String) {
        self.id = id
    }
}

/// A Settings group to open, and the section to scroll to there (`AppModel.settingsRequest`).
struct SettingsRequest: Equatable {
    let pane: SettingsPane
    var section: String?
}

extension AppModel {
    /// Settings → Connections at the Mail or Claude section, for the Mail and Buddy pages'
    /// "Connect…" cards. iPhone and iPad: the Settings sheet comes up here; on the Mac the
    /// caller opens the Settings window (only a view has that action).
    func requestConnections(section: String) {
        settingsRequest = SettingsRequest(pane: .connections, section: section)
        #if os(iOS)
        showSettings = true
        #endif
    }

    /// One of the Mail page's sheets is up (the tour and links from outside wait for it).
    var mailSheetOpen: Bool {
        mailDetailKey != nil || mailSuggestionKey != nil || showMailGroups || showMailRules || showMailInstructions
    }

    /// A mail sheet that holds typed work until Save: a suggested task being edited, the groups
    /// or "What matters to me".
    var mailWorkSheetOpen: Bool {
        mailSuggestionKey != nil || showMailGroups || showMailInstructions
    }

    /// Closes the Mail page's sheets (part of `closeSheets()`).
    func closeMailSheets() {
        mailDetailKey = nil
        mailSuggestionKey = nil
        showMailGroups = false
        mailGroupsAddress = nil
        showMailRules = false
        showMailInstructions = false
    }

    /// The mail's details.
    func openMailDetail(_ key: String) {
        mailDetailKey = MailSheetKey(key)
    }

    /// The groups editor, with `address` (one of the owner's) offered on top and picked for a
    /// new group. From the details sheet it opens once that sheet is down: on iPhone and iPad a
    /// sheet can't go up over another.
    func openMailGroups(adding address: String?) {
        mailGroupsAddress = address
        guard mailDetailKey != nil else {
            showMailGroups = true
            return
        }
        mailDetailKey = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            self?.showMailGroups = true
        }
    }

    /// The task added from a mail, shown where it lives; from the details sheet once that is
    /// down (on iPhone and iPad the task's sheet can't go up over it).
    func revealMailTask(_ key: String) {
        // The page's decision, which can be the one made on another account's copy of the mail
        // (`MailMessage.decisionsWithTwins`): its task carries that copy's key.
        let decision = mail.entry(key: key)?.decision ?? mail.decisions[key]
        let byID = decision?.taskID.flatMap(UUID.init(uuidString:)).flatMap { store.task(id: $0) }
        let live = byID?.deletedAt == nil ? byID : nil
        let byKey = store.task(withMailKey: MailKey.hash(key)) ?? decision.flatMap { store.task(withMailKey: MailKey.hash($0.key)) }
        guard let task = live ?? byKey else {
            show("That task was deleted.", symbol: "exclamationmark.triangle.fill")
            return
        }
        guard mailDetailKey != nil else {
            reveal(task)
            return
        }
        mailDetailKey = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            self?.reveal(task)
        }
    }

    /// The suggested task of a mail, to change before it's added. From the details sheet it
    /// opens once that sheet is down: on iPhone and iPad a sheet can't go up over another.
    func editMailSuggestion(_ key: String) {
        guard mailDetailKey != nil else {
            mailSuggestionKey = MailSheetKey(key)
            return
        }
        mailDetailKey = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            self?.mailSuggestionKey = MailSheetKey(key)
        }
    }
}
