import SwiftUI

#if os(iOS) || os(macOS)
// The cards Siri, Spotlight and the Shortcuts app show under an answer (while Siri speaks the
// short dialog). They're drawn outside the app's windows: no AppModel, accent or Theo's fonts,
// so they use the widgets' fixed colours (`WidgetTint`, `WidgetStyle`) and the rounded design,
// and they stay still (no timers, no animations, nothing to tap).

/// "What's Left Today": the widget's ring with the open count, the next three tasks on the
/// plan and the Power Hours left, built from the widgets' own pieces (Widgets/Sources/Views).
struct TodaySnippetView: View {
    let page: WidgetSnapshot.Page

    /// The open planned tasks in Today's order, at most three.
    private var planned: [WidgetSnapshot.Line] {
        Array(page.lines.filter { $0.isPlanned }.prefix(3))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            TodayCountRing(page: page, diameter: 52)
            VStack(alignment: .leading, spacing: 5) {
                if planned.isEmpty {
                    Text(WidgetStyle.emptyTitle(page))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                } else {
                    ForEach(planned) { line in
                        TodayTitleText(line: line, font: .subheadline.weight(.semibold), maxLines: 1)
                    }
                }
                TodayFootnote(page: page)
                    .padding(.top, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fontDesign(.rounded)
        .padding(16)
        .background(WidgetBackdrop())
    }
}

/// One fact about a task just added, as a small coloured capsule: "Tomorrow 17:00", "Today's
/// plan", "0,5 PH".
struct SnippetChip: Identifiable {
    let text: String
    let symbol: String
    let tint: Color

    var id: String { symbol + "|" + text }
}

/// "Add Task": the new task with its group's symbol and colour, its title (priority marks in
/// front) and what Theo read from the words (deadline, plan, repeat, Power Hours).
struct AddedTaskSnippet: View {
    let title: String
    /// 0 = none … 3 = "!!!".
    let priority: Int
    /// "Work › Clients", or "Quick Entry".
    let place: String
    /// The group's SF Symbol.
    let symbol: String
    /// The group's colour (grey for Quick Entry).
    let color: Color
    let chips: [SnippetChip]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 44, height: 44)
                .background(color.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Added to \(place)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if priority > 0 {
                        Text(WidgetStyle.marks(priority))
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(WidgetStyle.priorityColor(priority))
                    }
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .lineLimit(3)
                }
                if !chips.isEmpty {
                    // One row when it fits (iPad, Mac), else one chip under the other.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            chipViews
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            chipViews
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        .fontDesign(.rounded)
        .padding(16)
        .background(WidgetBackdrop())
    }

    private var chipViews: some View {
        ForEach(chips) { chip in
            SnippetChipView(chip: chip)
        }
    }
}

private struct SnippetChipView: View {
    let chip: SnippetChip

    var body: some View {
        Label(chip.text, systemImage: chip.symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(chip.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(chip.tint.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}
#endif
