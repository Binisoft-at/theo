import Foundation

/// The focus timer's time left as VoiceOver says it: a duration ("48 minutes, 5 seconds left"),
/// not the dial's figures ("48:05"), which sound like a time of day.
public enum FocusSpoken {
    /// "48 minutes, 5 seconds left"; "1 minute left" when no seconds are over; "59 seconds left"
    /// under a minute.
    public static func timeLeft(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let minutes = total / 60
        let rest = total % 60
        guard minutes > 0 else { return Counted.text(rest, "second") + " left" }
        let spokenMinutes = Counted.text(minutes, "minute")
        if rest == 0 { return spokenMinutes + " left" }
        return spokenMinutes + ", " + Counted.text(rest, "second") + " left"
    }
}
