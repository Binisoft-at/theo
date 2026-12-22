import Foundation
import Testing
@testable import TheoCore

/// Signals of a device that synced a minute ago and is fine; each test changes what it checks.
private func makeSyncSignals(
    store: SyncSignals.Store = .cloud,
    account: SyncSignals.Account = .available,
    isOnline: Bool = true,
    showsActivity: Bool = false,
    lastImport: Date? = Date(timeIntervalSince1970: 1_000),
    lastExport: Date? = Date(timeIntervalSince1970: 900),
    hasUnsentChanges: Bool = false,
    uploadFailure: String? = nil,
    downloadFailure: String? = nil,
    firstImportDone: Bool = true
) -> SyncSignals {
    SyncSignals(store: store, account: account, isOnline: isOnline, showsActivity: showsActivity,
                lastImport: lastImport, lastExport: lastExport, hasUnsentChanges: hasUnsentChanges,
                uploadFailure: uploadFailure, downloadFailure: downloadFailure, firstImportDone: firstImportDone)
}

@Suite("Sync status")
struct SyncStatusTests {
    private let importDate = Date(timeIntervalSince1970: 1_000)

    @Test func demoReadsAsSyncedWhateverElse() {
        let signals = makeSyncSignals(store: .demo, account: .noAccount, isOnline: false, uploadFailure: "Full")
        #expect(SyncState.resolve(signals) == .demo)
        #expect(SyncState.demo.isQuiet(at: Date()))
    }

    @Test func localAndMemoryStoresComeBeforeTheAccount() {
        #expect(SyncState.resolve(makeSyncSignals(store: .local, account: .noAccount)) == .deviceOnly)
        #expect(SyncState.resolve(makeSyncSignals(store: .memory, account: .noAccount)) == .notSaved)
    }

    @Test func noAccountComesBeforeAttentionAndConnection() {
        #expect(SyncState.resolve(makeSyncSignals(account: .noAccount, isOnline: false)) == .signedOut)
        #expect(SyncState.resolve(makeSyncSignals(account: .needsAttention, isOnline: false)) == .accountNeedsAttention)
    }

    @Test func anUnknownAccountRaisesNoAlarm() {
        #expect(SyncState.resolve(makeSyncSignals(account: .unknown)) == .synced(importDate))
    }

    @Test func offlineRemembersTheLastSyncAndPendingChanges() {
        let pending = makeSyncSignals(isOnline: false, hasUnsentChanges: true, uploadFailure: "No internet")
        #expect(SyncState.resolve(pending) == .offline(lastSynced: importDate, pending: true))
        let nothing = makeSyncSignals(isOnline: false, lastImport: nil, lastExport: nil)
        #expect(SyncState.resolve(nothing) == .offline(lastSynced: nil, pending: false))
    }

    @Test func uploadTroubleComesBeforeDownloadTroubleAndActivity() {
        let both = makeSyncSignals(showsActivity: true, uploadFailure: "Full", downloadFailure: "Zone")
        #expect(SyncState.resolve(both) == .uploadsFailing("Full"))
        let download = makeSyncSignals(showsActivity: true, downloadFailure: "Zone")
        #expect(SyncState.resolve(download) == .failing("Zone"))
    }

    @Test func activityBeforeTheFirstImportIsWaiting() {
        #expect(SyncState.resolve(makeSyncSignals(showsActivity: true)) == .syncing)
        #expect(SyncState.resolve(makeSyncSignals(showsActivity: true, firstImportDone: false)) == .waitingForFirstSync)
        #expect(SyncState.resolve(makeSyncSignals(firstImportDone: false)) == .waitingForFirstSync)
    }

    @Test func syncedShowsTheNewerOfBothDirections() {
        let later = Date(timeIntervalSince1970: 2_000)
        #expect(SyncState.resolve(makeSyncSignals(lastExport: later)) == .synced(later))
        #expect(SyncState.resolve(makeSyncSignals(lastImport: nil, lastExport: nil)) == .unknown)
    }

    @Test func quietOnlyWhileRecentlySynced() {
        let synced = SyncState.synced(importDate)
        #expect(synced.isQuiet(at: importDate.addingTimeInterval(9 * 60)))
        #expect(!synced.isQuiet(at: importDate.addingTimeInterval(11 * 60)))
        #expect(!SyncState.syncing.isQuiet(at: importDate))
        #expect(!SyncState.offline(lastSynced: importDate, pending: false).isQuiet(at: importDate))
    }

    @Test func symbolsAndAttention() {
        #expect(SyncState.synced(importDate).symbolName == "checkmark.icloud")
        #expect(SyncState.offline(lastSynced: nil, pending: true).symbolName == "icloud.slash")
        #expect(SyncState.uploadsFailing("Full").symbolName == "exclamationmark.icloud")
        #expect(SyncState.uploadsFailing("Full").needsAttention)
        #expect(!SyncState.offline(lastSynced: nil, pending: true).needsAttention)
    }

    @Test func anUploadAlreadyRunningAtTheSaveDoesNotCountForIt() {
        var ledger = UploadLedger()
        #expect(!ledger.hasUnsentChanges)
        ledger.saved(at: Date(timeIntervalSince1970: 100))
        #expect(ledger.hasUnsentChanges)
        ledger.uploaded(startedAt: Date(timeIntervalSince1970: 99))
        #expect(ledger.hasUnsentChanges)
        ledger.uploaded(startedAt: Date(timeIntervalSince1970: 101))
        #expect(!ledger.hasUnsentChanges)
        // An older upload finishing late doesn't undo what a newer one covered.
        ledger.uploaded(startedAt: Date(timeIntervalSince1970: 50))
        #expect(ledger.coveredUpTo == Date(timeIntervalSince1970: 101))
    }

    @Test func definitiveTroubleShowsAtOnce() {
        var trouble = SyncTrouble()
        trouble.failed("iCloud storage is full", passing: false, definitive: true)
        #expect(trouble.lasting == "iCloud storage is full")
        trouble.succeeded()
        #expect(trouble.lasting == nil)
        #expect(trouble.failuresInRow == 0)
    }

    @Test func otherTroubleShowsAfterTwoFailuresInARow() {
        var trouble = SyncTrouble()
        trouble.failed("Something odd", passing: false, definitive: false)
        #expect(trouble.lasting == nil)
        trouble.failed("Something odd", passing: false, definitive: false)
        #expect(trouble.lasting == "Something odd")
    }

    @Test func passingTroubleNeverShows() {
        var trouble = SyncTrouble()
        for _ in 0..<3 {
            trouble.failed("No internet connection", passing: true, definitive: true)
        }
        #expect(trouble.lasting == nil)
        #expect(trouble.failuresInRow == 0)
        #expect(trouble.message == "No internet connection")
    }

    @Test func eventLinesCarryNoTextAndKeepTheNewest() {
        let utc = TimeZone(identifier: "UTC") ?? .current
        let start = Date(timeIntervalSince1970: 0)
        let ok = SyncEventLog.line(type: "export", start: start, end: start.addingTimeInterval(0.84), succeeded: true, timeZone: utc)
        #expect(ok == "1970-01-01 00:00:00 export ok 0.8s")
        let failed = SyncEventLog.line(type: "import", start: start, end: start.addingTimeInterval(2), succeeded: false,
                                       errorDomain: "CKErrorDomain", errorCode: 3, timeZone: utc)
        #expect(failed == "1970-01-01 00:00:00 import failed CKErrorDomain 3 2.0s")
        let partial = SyncEventLog.line(type: "export", start: start, end: start, succeeded: false,
                                        errorDomain: "CKErrorDomain", errorCode: 2, innerCodes: [14, 22], timeZone: utc)
        #expect(partial == "1970-01-01 00:00:00 export failed CKErrorDomain 2 (14 22) 0.0s")
        var lines: [String] = []
        for index in 0..<(SyncEventLog.limit + 5) {
            lines = SyncEventLog.appending("line \(index)", to: lines)
        }
        #expect(lines.count == SyncEventLog.limit)
        #expect(lines.first == "line 5")
        #expect(lines.last == "line \(SyncEventLog.limit + 4)")
    }
}
