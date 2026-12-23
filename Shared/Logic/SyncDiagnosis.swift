import Foundation
import CoreData
import CloudKit

/// What an iCloud error means for the user, in plain words: whether it passes by itself (no
/// connection, iCloud busy, an edit on two devices at once), whether it's worth showing at once
/// (iCloud full, signed out), and its codes for the sync report. Shared by the iPhone, iPad and
/// Mac app's `SyncMonitor` and the watch's `WatchSyncState`, so all of them read errors alike.
enum SyncDiagnosis {
    /// One error, read.
    struct Result: Sendable {
        let message: String
        let passing: Bool
        let definitive: Bool
        let domain: String
        let code: Int
        let innerCodes: [Int]
    }

    #if os(macOS)
    static let accountAttentionMessage = "Your Apple Account needs attention. Open System Settings and click your name to sign in again."
    #elseif os(watchOS)
    static let accountAttentionMessage = "Your Apple Account needs attention. Open Settings on your iPhone and tap your name to sign in again."
    #else
    static let accountAttentionMessage = "Your Apple Account needs attention. Open Settings and tap your name to sign in again."
    #endif

    static func diagnose(_ error: Error) -> Result {
        let ns = unwrap(error)
        let inner = innerErrors(of: ns)
        return Result(
            message: describe(error),
            passing: isPassing(error),
            definitive: isDefinitive(error),
            domain: ns.domain,
            code: ns.code,
            innerCodes: inner.map(\.code).sorted()
        )
    }

    /// The error iCloud really gave: Core Data wraps CloudKit's errors in its own.
    static func unwrap(_ error: Error) -> NSError {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            return underlying
        }
        return ns
    }

    /// The errors of the single records inside a partial failure.
    static func innerErrors(of ns: NSError) -> [NSError] {
        let partial = (ns.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error])
            ?? (ns.userInfo["CKPartialErrors"] as? [AnyHashable: Error])
            ?? [:]
        return partial.values.map { $0 as NSError }
    }

    /// Core Data's own code for an error (or the one it wraps), if it's one of Core Data's.
    private static func cocoaCode(_ error: Error) -> Int? {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain { return ns.code }
        return nil
    }

    /// The record error that says most: the first inner one that doesn't pass by itself.
    private static func telling(_ ns: NSError) -> NSError {
        let inner = innerErrors(of: ns)
        guard !inner.isEmpty else { return ns }
        return inner.first { !isPassingCode($0) } ?? inner[0]
    }

    /// Codes iCloud retries on its own: no connection, busy, an edit on two devices at once.
    private static func isPassingCode(_ ns: NSError) -> Bool {
        if ns.domain == NSURLErrorDomain { return true }
        guard ns.domain == CKError.errorDomain, let code = CKError.Code(rawValue: ns.code) else { return false }
        let passing: [CKError.Code] = [
            .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy,
            .serverRecordChanged, .batchRequestFailed, .limitExceeded, .operationCancelled,
        ]
        return passing.contains(code)
    }

    /// No connection, iCloud busy, or only records that clashed with an edit from another
    /// device: it sorts itself out.
    static func isPassing(_ error: Error) -> Bool {
        let ns = unwrap(error)
        if ns.domain == CKError.errorDomain, ns.code == CKError.Code.partialFailure.rawValue {
            let inner = innerErrors(of: ns)
            return !inner.isEmpty && inner.allSatisfy { isPassingCode($0) }
        }
        return isPassingCode(ns)
    }

    /// Problems that won't pass without the user (iCloud full, signed out): shown at once.
    static func isDefinitive(_ error: Error) -> Bool {
        if cocoaCode(error) == 134400 { return true }
        let ns = telling(unwrap(error))
        guard ns.domain == CKError.errorDomain, let code = CKError.Code(rawValue: ns.code) else { return false }
        return [.quotaExceeded, .notAuthenticated, .accountTemporarilyUnavailable].contains(code)
    }

    /// An error in plain words, for the common iCloud problems; Apple's text for the rest.
    static func describe(_ error: Error) -> String {
        switch cocoaCode(error) {
        case 134400?: return "Not signed in to iCloud on this device."
        case 134419?: return "iCloud sync couldn't start. Quit and reopen Theo."
        default: break
        }
        let ns = telling(unwrap(error))
        if ns.domain == NSURLErrorDomain {
            return "No internet connection. Theo syncs once it's back."
        }
        if ns.domain == CKError.errorDomain, let code = CKError.Code(rawValue: ns.code) {
            switch code {
            case .quotaExceeded:
                return "iCloud storage is full, so changes made here can't be saved to iCloud. Free up space in iCloud settings."
            case .notAuthenticated:
                return "Not signed in to iCloud on this device."
            case .accountTemporarilyUnavailable:
                return accountAttentionMessage
            case .userDeletedZone, .zoneNotFound:
                return "Theo's iCloud data was deleted on another device or in Settings. If tasks are missing, restore a backup (Settings → Backups & Help)."
            case .networkUnavailable, .networkFailure:
                return "No internet connection. Theo syncs once it's back."
            case .serviceUnavailable, .requestRateLimited, .zoneBusy, .limitExceeded, .operationCancelled:
                return "iCloud is busy right now. Theo tries again on its own."
            case .serverRecordChanged, .batchRequestFailed:
                return "The same task was changed on two devices at once. iCloud sorts it out on its own."
            default:
                break
            }
        }
        return ns.localizedDescription
    }
}
