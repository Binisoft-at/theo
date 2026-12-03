import Foundation

/// What the focus ring measures: the whole phase, from its start, with the time before a pause
/// and every "+5 min" counted, so after Resume or +5 min the ring goes on from where it was
/// instead of starting empty. `FocusSession` keeps only the stretch since the last Resume
/// (`startedAt`, `duration`), so the timer's own controls note the phase's full length here as
/// they change it (this device only, like the session). A phase begun any other way (a new
/// timer, the break, the next round) is measured by its own length.
enum FocusPhaseClock {
    private static let key = "focusPhaseLength"

    /// A phase's full length, for the stretch that started at `startedAt`.
    private struct Record: Codable {
        var phase: String
        var rounds: Int
        var startedAt: Date
        var length: TimeInterval
    }

    /// The current phase's full length so far, every +5 min included.
    static func length(of session: FocusSession) -> TimeInterval {
        let own = max(session.duration, session.pausedRemaining ?? 0)
        guard let record = stored(), matches(record, session) else { return own }
        return max(record.length, own)
    }

    /// How far the phase has run, from 0 (just started) to 1 (over).
    static func progress(of session: FocusSession, at now: Date) -> Double {
        let total = length(of: session)
        guard total > 0 else { return 0 }
        let left = session.remaining(at: now)
        return min(max((total - left) / total, 0), 1)
    }

    /// After Pause, Resume or +5 min (`extra` seconds): the same phase keeps its full length,
    /// plus what was added, however `new` counts its stretch.
    static func carry(from old: FocusSession, to new: FocusSession?, adding extra: TimeInterval = 0) {
        guard let new, new.phase == old.phase, new.rounds == old.rounds else { return }
        let record = Record(phase: new.phase.rawValue, rounds: new.rounds, startedAt: new.startedAt, length: length(of: old) + extra)
        guard let data = try? JSONEncoder().encode(record) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func stored() -> Record? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    /// The record is about this very stretch of this phase.
    private static func matches(_ record: Record, _ session: FocusSession) -> Bool {
        record.phase == session.phase.rawValue && record.rounds == session.rounds
            && abs(record.startedAt.timeIntervalSince(session.startedAt)) < 0.5
    }
}
