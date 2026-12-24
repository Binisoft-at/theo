import Foundation

/// Something that carries a time estimate in Power Hours.
public protocol Estimated {
    var estimate: Double { get }
}

/// Time estimates in Power Hours (PH): one PH is 50 minutes of focused work.
///
/// WITL ("work-induced tutoring lessons"): Power Hours of tasks done during tutoring, written
/// "0,5 WITL" instead of "0,5 PH". They count like any other Power Hours; totals also list
/// them on their own, and the rest are focus hours (`Split`).
public enum PowerHours {
    public static let minutesPerPH = 50.0
    /// Quick picks wherever an estimate is set (also the steps of the hold-and-slide picker).
    public static let presets: [Double] = [0.1, 0.25, 0.5, 0.75, 1, 2, 3, 4]

    /// One preset up (`delta` above 0) or down (below 0) from `value`, for the Mac's More / Fewer
    /// Power Hours keys: 0,25 → 0,5, 1,5 → 2 or 1. Up from the largest stays there (more than
    /// that stays as it is); down from the smallest is none (0).
    public static func step(_ value: Double, by delta: Int) -> Double {
        if delta > 0 {
            return presets.first(where: { $0 > value + 0.001 }) ?? max(value, presets.last ?? value)
        }
        if delta < 0 {
            return presets.last(where: { $0 < value - 0.001 }) ?? 0
        }
        return value
    }

    /// "0,25" (in the user's locale) without the unit.
    public static func number(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// "0,25 PH".
    public static func format(_ value: Double, locale: Locale = .current) -> String {
        number(value, locale: locale) + " PH"
    }

    /// Power Hours as Siri says them, instead of the letters "P H": "1 Power Hour",
    /// "0,75 Power Hours". German keeps the English unit, as the Siri answers do.
    public static func spokenAmount(_ value: Double, locale: Locale = .current) -> String {
        let text = number(value, locale: locale)
        return text == "1" ? "1 Power Hour" : text + " Power Hours"
    }

    /// A usual day as it is shown: to the nearest quarter (a very small one as it is), "~1 PH".
    public static func usualDay(_ hours: Double, locale: Locale = .current) -> String {
        let quarter = (hours * 4).rounded() / 4
        return "~" + format(quarter > 0 ? quarter : hours, locale: locale)
    }

    /// "0,5 WITL".
    public static func formatWITL(_ value: Double, locale: Locale = .current) -> String {
        number(value, locale: locale) + " WITL"
    }

    /// "0,5 PH" or, for tutoring hours, "0,5 WITL".
    public static func format(_ value: Double, witl: Bool, locale: Locale = .current) -> String {
        witl ? formatWITL(value, locale: locale) : format(value, locale: locale)
    }

    /// "0,25 PH" with a no-break space, for a figure inside running text on screen: a line
    /// never breaks between the number and its unit ("· 5" with "PH" alone under it). Copy
    /// text and everything else keep `format`'s plain space.
    public static func formatUnbroken(_ value: Double, witl: Bool = false, locale: Locale = .current) -> String {
        number(value, locale: locale) + (witl ? "\u{00A0}WITL" : "\u{00A0}PH")
    }

    /// Figures as VoiceOver should say them, instead of spelling out letters and symbols:
    /// "5 PH left · 1,25 done (0,5 WITL)" reads "5 Power Hours left, 1,25 done (0,5 Power Hours
    /// during tutoring)", "~1 PH" reads "about 1 Power Hour", "Σ 1,5 PH" "In all 1,5 Power Hours".
    /// Only the whole words PH and WITL are units: "PHP" or "PHYSIK" stay as they are.
    public static func spoken(_ text: String) -> String {
        // A plain or a no-break space before the unit (`formatUnbroken`).
        var result = text.replacingOccurrences(of: #"(?<![\d.,])1[ \x{00A0}]WITL\b"#, with: "1 Power Hour during tutoring", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\bWITL\b"#, with: "Power Hours during tutoring", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?<![\d.,])1[ \x{00A0}]PH\b"#, with: "1 Power Hour", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\bPH\b"#, with: "Power Hours", options: .regularExpression)
        return result.replacingOccurrences(of: "Σ ", with: "In all ")
            .replacingOccurrences(of: " · ", with: ", ")
            .replacingOccurrences(of: "~", with: "about ")
    }

    /// Finds an estimate like "(0,25PH)", "0.5ph" or "2 PH" in text, with its range for removal.
    /// "0,5 witl" ("(1WITL)") is one too, for Power Hours done during tutoring (`isWITL`).
    public static func find(in text: String) -> (value: Double, range: Range<String.Index>, isWITL: Bool)? {
        guard let range = text.range(of: #"\(?\s*\d+(?:[.,]\d+)?\s*(?:ph|witl)\b\s*\)?"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let match = text[range]
        guard let numberRange = match.range(of: #"\d+(?:[.,]\d+)?"#, options: .regularExpression),
              let value = Double(match[numberRange].replacingOccurrences(of: ",", with: ".")),
              value > 0 else { return nil }
        let isWITL = match.range(of: "witl", options: .caseInsensitive) != nil
        return (value, range, isWITL)
    }

    /// Whether text holds an estimate a line edit should pick up ("2ph", "0,5 WITL").
    public static func mentionsEstimate(_ text: String) -> Bool {
        text.range(of: #"\d\s*(?:ph|witl)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Parses what someone typed as a custom estimate ("1,5", "1.5", "1,5 PH", "1,5 WITL").
    public static func parse(_ text: String) -> Double? {
        let cleaned = text.lowercased().replacingOccurrences(of: "witl", with: "").replacingOccurrences(of: "ph", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value > 0, value < 1000 else { return nil }
        return value
    }

    /// Total estimate of one section's lines. A line's own estimate counts only when none of its
    /// subtasks has one; otherwise the subtasks are the plan, so totals written on parent lines
    /// aren't counted twice.
    public static func total<Item: ChecklistItem & Estimated>(_ items: [Item], where include: (Item) -> Bool = { _ in true }) -> Double {
        let sorted = items.inManualOrder()
        let counts = countsOwnEstimate(sorted)
        var sum = 0.0
        for index in sorted.indices where counts[index] && include(sorted[index]) {
            sum += sorted[index].estimate
        }
        return sum
    }

    /// What a line shows beside it (Today's row, the menu bar, the widgets): a parent's open
    /// block total, else its own Power Hours unless a step's set them aside.
    public static func lineHours(blockOpen: Double, ownSetAside: Bool, own: Double) -> Double {
        if blockOpen > 0 { return blockOpen }
        return ownSetAside ? 0 : own
    }

    /// Focus hours and tutoring hours (WITL) of a total: together they are the Power Hours.
    public struct Split: Equatable, Sendable {
        public var focus: Double
        public var witl: Double

        public init(focus: Double = 0, witl: Double = 0) {
            self.focus = focus
            self.witl = witl
        }

        public var total: Double { focus + witl }

        public static func + (lhs: Split, rhs: Split) -> Split {
            Split(focus: lhs.focus + rhs.focus, witl: lhs.witl + rhs.witl)
        }

        /// "3 focus · 1 WITL"; nil while there are no tutoring hours (then it's all focus and
        /// the total says it).
        public func detail(locale: Locale = .current) -> String? {
            guard witl > 0.0001 else { return nil }
            return PowerHours.number(focus, locale: locale) + " focus · " + PowerHours.formatWITL(witl, locale: locale)
        }
    }

    /// `total`, told apart into focus hours and tutoring hours by each counted line's own mark.
    public static func split<Item: ChecklistItem & Estimated>(
        _ items: [Item],
        isWITL: (Item) -> Bool,
        where include: (Item) -> Bool = { _ in true }
    ) -> Split {
        let sorted = items.inManualOrder()
        let counts = countsOwnEstimate(sorted)
        var result = Split()
        for index in sorted.indices where counts[index] && include(sorted[index]) {
            if isWITL(sorted[index]) {
                result.witl += sorted[index].estimate
            } else {
                result.focus += sorted[index].estimate
            }
        }
        return result
    }

    /// For each line of a whole group (in manual order, finished lines too): whether its own
    /// estimate is set aside because a subtask under it, open or finished on any day, has one.
    /// Then the subtasks are the plan, also in a total over only some of the group's lines (the
    /// open ones, one day's finished ones): a task whose steps are done doesn't count its own
    /// number again.
    public static func ownEstimateSetAside<Item: ChecklistItem & Estimated>(_ sorted: [Item]) -> [Bool] {
        let depths = Checklist.depths(of: sorted)
        return sorted.indices.map { index in
            guard sorted[index].estimate > 0 else { return false }
            let end = Checklist.blockEnd(after: index, depths: depths)
            return (index + 1 ..< end).contains { sorted[$0].estimate > 0 }
        }
    }

    /// For each line of `sorted` (one section, in manual order): whether its own estimate counts
    /// towards a total, by the rule of `total` (it has one, and none of its subtasks has one).
    public static func countsOwnEstimate<Item: ChecklistItem & Estimated>(_ sorted: [Item]) -> [Bool] {
        let depths = Checklist.depths(of: sorted)
        return sorted.indices.map { index in
            guard sorted[index].estimate > 0 else { return false }
            let end = Checklist.blockEnd(after: index, depths: depths)
            return !(index + 1 ..< end).contains { sorted[$0].estimate > 0 }
        }
    }
}
