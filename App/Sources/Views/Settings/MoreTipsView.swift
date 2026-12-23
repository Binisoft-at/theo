import SwiftUI
import TheoCore

/// Settings → Backups & Help → More Tips: every step of the tour, by topic. A tip opens to its
/// words in place; the ones you can do get Try It, which shows that step alone on the practice
/// page. The first tour only covers the basics, so this is where the rest can be found again.
struct MoreTipsView: View {
    /// Shows one step on the practice page (Settings steps aside first).
    let onTry: (TutorialStep) -> Void

    /// One tip open at a time, so the list stays easy to scan.
    @State private var openTipID: String? = nil

    init(onTry: @escaping (TutorialStep) -> Void) {
        self.onTry = onTry
    }

    var body: some View {
        Form {
            ForEach(TutorialCatalog.tipChapters) { part in
                Section {
                    ForEach(part.steps) { step in
                        TipRow(step: step, isOpen: isOpen(step.id)) {
                            onTry(step)
                        }
                    }
                } header: {
                    Label(part.chapter.title, systemImage: part.chapter.symbol)
                }
                .theoRows()
            }
        }
        .formStyle(.grouped)
        .theoGroupedBackground()
        .navigationTitle("More Tips")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func isOpen(_ id: String) -> Binding<Bool> {
        Binding(
            get: { openTipID == id },
            set: { open in openTipID = open ? id : nil }
        )
    }
}

/// One tip: its symbol and title, folded open to its instructions (the Mac's own words on the
/// Mac) and, for a step the practice page can check, Try It.
private struct TipRow: View {
    let step: TutorialStep
    @Binding var isOpen: Bool
    let onTry: () -> Void

    private var instructions: String {
        #if os(macOS)
        step.macBody
        #else
        step.body
        #endif
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen.animation(Motion.resolved(Motion.list))) {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: instructions)
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if step.goal != .none {
                    Button(action: onTry) {
                        Label("Try It on the Practice Page", systemImage: "hand.tap")
                            .theoFont(.subheadline, weight: .semibold)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint("Shows this step on a practice page. Nothing there touches your tasks.")
                }
            }
            .padding(.vertical, 4)
        } label: {
            Label {
                Text(verbatim: step.title)
            } icon: {
                Image(systemName: step.symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
            }
        }
    }
}
