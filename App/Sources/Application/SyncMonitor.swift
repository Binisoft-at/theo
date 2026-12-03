import Foundation
import CoreData
import CloudKit
import Observation

/// Watches the CloudKit mirroring events so Settings, the Mac's sidebar and a banner can show
/// whether sync works. Downloads and uploads are followed apart: a download that works says
/// nothing about changes made here reaching iCloud (iCloud storage full, say).
@MainActor
@Observable
final class SyncMonitor {
    /// The last time iCloud brought changes, and the last time this device's changes went up.
    var lastImport: Date?
    var lastExport: Date?
    var importError: String?
    var exportError: String?
    /// The upload problem passes by itself (no connection, iCloud busy): no banner for it.
    var exportErrorIsPassing = false
    var setupError: String?
    var activeEvents = 0
    /// Updated off the main thread: `ubiquityIdentityToken` can block for seconds.
    var hasICloudAccount = true
    var eventCount = 0

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// The last time anything synced.
    var lastSuccess: Date? { [lastImport, lastExport].compactMap { $0 }.max() }
    /// What's wrong, most serious first: changes not going up, then not coming in, then setup.
    var lastError: String? { exportError ?? importError ?? setupError }

    init() {
        setupError = Persistence.startupError
        refreshAccount()
        observers.append(NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return }
            let ended = event.endDate
            let succeeded = event.succeeded
            let type = event.type
            let message = event.error.map { SyncMonitor.describe($0) }
            let passing = event.error.map { SyncMonitor.isPassing($0) } ?? false
            MainActor.assumeIsolated {
                self?.handle(type: type, ended: ended, succeeded: succeeded, error: message)
                if type == .export, !succeeded, ended != nil { self?.exportErrorIsPassing = passing }
            }
        })
        // Signed out, or into another account: check again.
        observers.append(NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccount() }
        })
    }

    func refreshAccount() {
        guard !Persistence.isDemo else { return }
        Task { [weak self] in
            let signedIn = await Self.isSignedInToICloud()
            self?.hasICloudAccount = signedIn
        }
    }

    private nonisolated static func isSignedInToICloud() async -> Bool {
        await Task.detached(priority: .utility) {
            FileManager.default.ubiquityIdentityToken != nil
        }.value
    }

    private func handle(type: NSPersistentCloudKitContainer.EventType, ended: Date?, succeeded: Bool, error: String?) {
        eventCount += 1
        guard let ended else {
            activeEvents += 1
            return
        }
        activeEvents = max(0, activeEvents - 1)
        switch type {
        case .import:
            if succeeded { lastImport = ended; importError = nil } else if let error { importError = error }
        case .export:
            if succeeded { lastExport = ended; exportError = nil } else if let error { exportError = error }
        case .setup:
            if succeeded { setupError = nil } else if let error { setupError = error }
        @unknown default:
            break
        }
    }

    /// No connection or iCloud busy: it sorts itself out.
    nonisolated static func isPassing(_ error: Error) -> Bool {
        let ns = error as NSError
        guard ns.domain == CKError.errorDomain, let code = CKError.Code(rawValue: ns.code) else { return false }
        return [.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy].contains(code)
    }

    /// An error in plain words, for the common iCloud problems; Apple's text for the rest.
    nonisolated static func describe(_ error: Error) -> String {
        var ns = error as NSError
        if let partial = ns.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error], let first = partial.values.first {
            ns = first as NSError
        } else if let partial = ns.userInfo["CKPartialErrors"] as? [AnyHashable: Error], let first = partial.values.first {
            ns = first as NSError
        }
        if ns.domain == CKError.errorDomain, let code = CKError.Code(rawValue: ns.code) {
            switch code {
            case .quotaExceeded: return "iCloud storage is full, so changes made here can't be saved to iCloud. Free up space in iCloud settings."
            case .notAuthenticated: return "Not signed in to iCloud on this device."
            case .networkUnavailable, .networkFailure: return "No internet connection. Theo syncs once it's back."
            case .serviceUnavailable, .requestRateLimited, .zoneBusy: return "iCloud is busy right now. Theo tries again on its own."
            default: break
            }
        }
        return ns.localizedDescription
    }

    /// "Synced 2 minutes ago", worked out at `now` (views redraw it as time goes by).
    func statusText(at now: Date = Date()) -> String {
        if !hasICloudAccount { return "Not signed in to iCloud" }
        if activeEvents > 0 { return "Syncing…" }
        if exportError != nil { return "Changes here aren't syncing" }
        if importError != nil || setupError != nil { return "Sync problem" }
        if let lastSuccess {
            if now.timeIntervalSince(lastSuccess) < 60 { return "Synced just now" }
            return "Synced " + lastSuccess.formatted(.relative(presentation: .named, unitsStyle: .wide))
        }
        return "Waiting for iCloud"
    }

    var statusText: String { statusText() }
}
