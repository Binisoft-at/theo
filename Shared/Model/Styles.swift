import SwiftUI
import TheoCore

extension Priority {
    var color: Color {
        switch self {
        case .normal: .secondary
        case .low: .blue
        case .medium: .orange
        case .high: .red
        }
    }

    /// The level's words on its own pale wash (the Details pill): the same hue as `color`, deep
    /// enough to read in light mode. The colour itself in dark mode.
    var ink: Color {
        switch self {
        case .normal: .secondary
        case .low: Tint.deadlineInk
        case .medium: Tint.pillInk
        case .high: Color(light: Color(red: 0.74, green: 0.10, blue: 0.10), dark: .red)
        }
    }
}

enum TheoColor: String, CaseIterable, Identifiable {
    case red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown, graphite

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .mint: .mint
        case .teal: .teal
        case .cyan: .cyan
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        case .graphite: .gray
        }
    }

    var title: String { rawValue.capitalized }

    /// Stable color for a tag name so the same tag always looks the same on every device.
    static func forTag(_ tag: String) -> TheoColor {
        let palette: [TheoColor] = [.blue, .purple, .pink, .orange, .green, .teal, .indigo, .red, .mint, .brown, .cyan]
        var hash: UInt64 = 5381
        for byte in tag.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return palette[Int(hash % UInt64(palette.count))]
    }
}

/// Accent colors offered in Settings. Theo Blue (the Unison design's action colour) is the
/// standard; Notes Yellow is the Apple Notes look Theo started with.
enum AccentChoice: String, CaseIterable, Identifiable {
    case theo, notes, orange, blue, indigo, green, pink, graphite

    /// What Theo uses until another accent is picked (an earlier pick stays).
    static let standard: AccentChoice = .theo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .theo: "Theo Blue"
        case .notes: "Notes Yellow"
        case .orange: "Orange"
        case .blue: "Blue"
        case .indigo: "Indigo"
        case .green: "Green"
        case .pink: "Pink"
        case .graphite: "Graphite"
        }
    }

    var color: Color {
        switch self {
        // Royal blue on a light page; the light blue of the design's dark mode on a dark one
        // (text on it turns dark there: `onFillForeground`).
        case .theo: Color(light: Color(red: 0x2D / 255, green: 0x6C / 255, blue: 0xD3 / 255),
                          dark: Color(red: 0xA8 / 255, green: 0xC8 / 255, blue: 0xFF / 255))
        case .notes: Color(red: 0.89, green: 0.68, blue: 0.13)
        case .orange: .orange
        case .blue: .blue
        case .indigo: .indigo
        case .green: .green
        case .pink: .pink
        case .graphite: .gray
        }
    }

    /// The accent for words and thin glyphs (a date line, a link, a chevron). `color` stays for
    /// fills, rings and washes; as text on a light page most accents are too pale (Notes Yellow
    /// is about 2:1 on white), so light mode gets a deeper shade of the same hue that reads at
    /// 4.5:1 or better, also on the accent's own faint wash. Dark mode keeps the accent itself.
    var ink: Color {
        switch self {
        // 6.7:1 on white (the design's accessible action colour).
        case .theo: Color(light: Color(red: 0x24 / 255, green: 0x59 / 255, blue: 0xAE / 255), dark: color)
        case .notes: Color(light: Color(red: 0.56, green: 0.39, blue: 0.0), dark: color)
        case .orange: Color(light: Color(red: 0.70, green: 0.31, blue: 0.0), dark: color)
        case .blue: Color(light: Color(red: 0.0, green: 0.38, blue: 0.82), dark: color)
        case .indigo: color
        case .green: Color(light: Color(red: 0.10, green: 0.47, blue: 0.20), dark: color)
        case .pink: Color(light: Color(red: 0.78, green: 0.05, blue: 0.30), dark: color)
        case .graphite: Color(light: Color(red: 0.42, green: 0.42, blue: 0.44), dark: color)
        }
    }
}

extension Tint {
    /// Today's orange (also a passed deadline's) for words on a light page, as on a pale orange
    /// capsule: the same deeper shade as the orange accent's ink. Orange itself in dark mode.
    static let todayInk: Color = AccentChoice.orange.ink
    /// Done's green for words on a light page ("Done later", "+0.33 PH vs. a usual day"): the
    /// green accent's deeper shade, 4.5:1 or better where system green is about 2:1. Green in
    /// dark mode.
    static let doneInk: Color = AccentChoice.green.ink
    /// The words on a Today or overdue pill (`MetaPill`): deep enough to read at 4.5:1 on the
    /// pill's own pale orange wash, where system orange is under 2:1. Orange in dark mode.
    static let pillInk = Color(light: Color(red: 0.64, green: 0.28, blue: 0), dark: .orange)
    /// A deadline's words on a task's line: the blue accent's deeper shade (5.4:1 on the
    /// canvas). Blue in dark mode.
    static let deadlineInk: Color = AccentChoice.blue.ink
    /// "Ongoing · yesterday": a deeper teal for words on a light page. Teal in dark mode.
    static let ongoingInk = Color(light: Color(red: 0, green: 0.46, blue: 0.5), dark: .teal)
    /// WITL's pink for words on a light page, as on a pale pink capsule (the Details' Power
    /// Hours pill): the pink accent's deeper shade. Pink in dark mode.
    static let witlInk: Color = AccentChoice.pink.ink
    /// "Suggested" (a group's other values): a deeper purple for words on a light page.
    /// Purple in dark mode.
    static let priorityInk = Color(light: Color(red: 0.50, green: 0.16, blue: 0.66), dark: .purple)
    /// Mail's cyan for words on a light page (a group chip, "Checking 2 accounts…"): a deep
    /// sea blue, as system cyan is under 2:1 on white. Cyan in dark mode.
    static let mailInk = Color(light: Color(red: 0, green: 0.42, blue: 0.56), dark: .cyan)
    /// "Why important: …": the indigo accent's deeper shade. Indigo in dark mode.
    static let mailImportantInk: Color = AccentChoice.indigo.ink
    /// A suggested task's words: a deep green-teal, as mint is far too pale on white. Mint in
    /// dark mode.
    static let mailSuggestionInk = Color(light: Color(red: 0, green: 0.45, blue: 0.38), dark: .mint)
    /// The Buddy page's headings: the green accent's deeper shade. Green in dark mode.
    static let buddyInk: Color = AccentChoice.green.ink
}

/// How present Theo's buddy (the notebook with the mint check) is, on every device of the
/// account like the accent colour (Settings → Appearance; `SyncedSettings`). Full: bigger figures on empty pages and in the tour. Compact (standard): small
/// figures where a page is empty or a day is done. Quiet: no figure anywhere and no little
/// gestures; everything it would say still stands in text.
enum BuddyPresence: String, CaseIterable, Identifiable {
    case full, compact, quiet

    static let standard: BuddyPresence = .compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .full: "Full"
        case .compact: "Compact"
        case .quiet: "Quiet"
        }
    }

    /// Whether the figure is drawn at all.
    var showsFigure: Bool { self != .quiet }

    /// The figure's height on an empty page or the plan prompt, in points.
    var emptyPageSize: CGFloat { self == .full ? 120 : 84 }

    /// The setting as stored on this device (the standard when never changed).
    static var current: BuddyPresence {
        UserDefaults.standard.string(forKey: Prefs.buddyPresence).flatMap(BuddyPresence.init(rawValue:)) ?? .standard
    }
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum CompletedMode: String, CaseIterable, Identifiable {
    case bottom, hide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottom: "Move to Bottom"
        case .hide: "Hide"
        }
    }
}

enum NewTaskPlacement: String, CaseIterable, Identifiable {
    case bottom, top

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottom: "Bottom of Section"
        case .top: "Top of Section"
        }
    }
}

enum TodayGrouping: String, CaseIterable, Identifiable {
    case ranked, topGroups, groups, priority, deadline, tags, size

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ranked: "Ranked"
        case .topGroups: "Groups"
        case .groups: "Groups & Subgroups"
        case .priority: "Priority"
        case .deadline: "Deadline"
        case .tags: "Tags"
        case .size: "Size (Power Hours)"
        }
    }

    var symbol: String {
        switch self {
        case .ranked: "list.number"
        case .topGroups: "rectangle.grid.1x2"
        case .groups: "list.bullet.indent"
        case .priority: "exclamationmark.3"
        case .deadline: "calendar"
        case .tags: "number"
        case .size: "timer"
        }
    }

    /// Lines can be dragged into place (the other groupings are computed).
    var allowsReorder: Bool { self == .ranked || self == .groups }
}

/// UserDefaults keys shared between views.
enum Prefs {
    static let appearance = "appearance"
    static let accent = "accent"
    /// `BuddyPresence`, synced through iCloud like the accent (the watch follows it too).
    static let buddyPresence = "buddyPresence"
    static let dayStartHour = "dayStartHour"
    static let showAge = "showAge"
    static let completedMode = "completedMode"
    static let newTaskPlacement = "newTaskPlacement"
    static let quickEntryCollapsed = "quickEntryCollapsed"
    static let todayGrouping = "todayGrouping"
    static let showNotesPreview = "showNotesPreview"
    /// Tour version last completed or skipped (0 = never).
    static let tourSeenVersion = "tourSeenVersion"
    /// Parents whose subtasks are folded away (UUID strings, this device only).
    static let collapsedTasks = "collapsedTasks"
    /// Focus timer lengths in minutes (one Power Hour of focus, then a break, by default).
    static let focusMinutes = "focusMinutes"
    static let breakMinutes = "breakMinutes"
    /// Mac: the break covers every screen (`BreakScreen`), on unless turned off. This Mac only.
    static let breakScreen = "breakScreen"
    /// Mac: minutes Keep Working adds on the break screen (`HoldToKeepWorking.choices`).
    static let keepWorkingMinutes = "keepWorkingMinutes"
    /// iPhone: a break (this iPhone's or another device's) opens Maria's Ultra-Rest. This
    /// iPhone only, on unless turned off.
    static let breakInMaria = "breakInMaria"
    /// iPhone: rings when another device's focus timer (the Mac's) gives a break. This iPhone
    /// only, on unless turned off.
    static let breaksFromOtherDevices = "breaksFromOtherDevices"
    /// iPhone and iPad: the round Test Notes button at the edge of the screen (on unless off).
    static let testNotesButton = "testNotesButton"
    /// Power Hours every new task starts with (0 = none).
    static let defaultEstimate = "defaultEstimate"
    /// Theo's text size (`TextSizeChoice`).
    static let textSize = "textSize"
    /// All Tasks' current filters, grouping and order (`TaskQuery.raw`).
    static let allTasksQuery = "allTasks.query"
    /// What the day review shows.
    static let reviewPowerHours = "review.powerHours"
    static let reviewBreakdown = "review.breakdown"
    static let reviewComparison = "review.comparison"
    static let reviewShare = "review.share"
    static let reviewTasks = "review.tasks"
    /// How many days before the reviewed one it's compared with.
    static let reviewCompareDays = "review.compareDays"
}

extension PowerHours {
    /// What a new task gets when nothing says otherwise: 0,25 PH unless changed in Settings.
    static var defaultForNewTasks: Double {
        UserDefaults.standard.object(forKey: Prefs.defaultEstimate) as? Double ?? 0.25
    }
}

extension Matrix {
    /// Heat of a score: grey when it can wait, the accent's red end when it matters now.
    static func color(forScore score: Double) -> Color {
        Color(hue: 0.03 + 0.55 * (1 - clamp(score)), saturation: 0.25 + 0.6 * clamp(score), brightness: 0.85)
    }
}

/// Curated SF Symbols for groups.
enum GroupSymbols {
    static let all: [String] = [
        "list.bullet", "tray.full", "briefcase", "house", "cart", "person", "person.2",
        "heart", "star", "flag", "bolt", "lightbulb", "hammer", "wrench.and.screwdriver",
        "laptopcomputer", "iphone", "book", "graduationcap", "pencil", "doc.text",
        "folder", "calendar", "clock", "phone", "envelope", "paperplane", "airplane",
        "car", "figure.run", "dumbbell", "fork.knife", "cup.and.saucer", "leaf", "pawprint",
        "gift", "creditcard", "banknote", "chart.line.uptrend.xyaxis", "music.note", "camera",
        "paintbrush", "gamecontroller", "sparkles", "target", "checklist", "shippingbox"
    ]
}
