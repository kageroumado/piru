import SwiftUI

/// The card's surface. Pinned over the timeline it floats on what scrolls
/// under it, so it is Liquid Glass like the dose bubbles and the dock, tinted
/// with the card's color so the copy on it keeps its contrast; a glazed skin
/// keeps its rim. As a row of the day list it is the app's card.
struct MyMedsSurface: ViewModifier {
    let floats: Bool

    func body(content: Content) -> some View {
        if floats {
            let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(Theme.cardCornerRadius)), isUniform: true)
            content
                .glassEffect(.regular.tint(Theme.cardBackground.opacity(Self.tint)), in: shape)
                .overlay {
                    if let glaze = SkinStore.shared.current.cardGlaze {
                        shape.stroke(LinearGradient(colors: glaze.rim, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                    }
                }
        } else {
            content.themeCard()
        }
    }

    private static let tint = 0.5
}

/// The card's tappable header: the title and today's taken count while any
/// slot is still pending. No due hint here: a pending row and its "due" chip
/// already say it. Value inputs only, so a row logging elsewhere in the card
/// doesn't re-evaluate the header.
struct MyMedsHeader: View {
    let takenCount: Int
    let activeTotal: Int
    let skippedCount: Int
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.headerFoldDetailOpacity) private var detailOpacity

    private var accessibilityProgressValue: String {
        if activeTotal == 0, skippedCount > 0 {
            return String(localized: "Skipped for today")
        }
        if skippedCount > 0 {
            return String(localized: "\(takenCount) of \(activeTotal) taken, \(skippedCount) skipped")
        }
        return String(localized: "\(takenCount) of \(activeTotal) taken")
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.lg) {
                // The count drops under the title at accessibility sizes,
                // where beside it both truncated.
                let titleLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
                    : AnyLayout(HStackLayout(spacing: Spacing.md))
                titleLayout {
                    Text("My Meds")
                        .cardTitle()
                    // Plain caption text: the progress is a fact about today,
                    // and a filled chip here read as a control. A finished day
                    // says it with its checks.
                    if activeTotal == 0, skippedCount > 0 {
                        Text("Skipped")
                            .captionSecondary()
                            .headerFoldDetail()
                    } else if takenCount < activeTotal {
                        Text("\(takenCount)/\(activeTotal)")
                            .monospacedDigit()
                            .captionSecondary()
                            .headerFoldDetail()
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .infoLineTrailingSlot()
                    .headerFoldDetail()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("My Meds")
        .accessibilityValue(accessibilityProgressValue)
        .accessibilityIdentifier("mymeds.card.header")
        .accessibilityHint("Opens your meds")
        .accessibilityHidden(detailOpacity < 0.5)
    }
}

// MARK: - Folded row

/// What the folded row shows of one slot.
struct MyMedsFoldedSlot: Equatable {
    let name: String
    let state: MyMedsCard.SlotState
    let due: Bool
}

/// The card folded into one row over the scrolled timeline: the title, the
/// meds still to take today, and a check per slot. A tap unfolds the card,
/// where each slot can be checked off.
struct MyMedsFoldedRow: View {
    let slots: [MyMedsFoldedSlot]
    let onTap: () -> Void

    @Environment(\.headerFoldDetailOpacity) private var detailOpacity

    /// Beyond this many slots the checks give way to the taken count.
    private static let maxChecks = 6

    private var pendingNames: [String] {
        var seen = Set<String>()
        return slots.filter { $0.state == .pending }.map(\.name).filter { seen.insert($0).inserted }
    }

    private var takenCount: Int {
        slots.count { $0.state == .taken }
    }

    private var skippedCount: Int {
        slots.count { $0.state == .skipped }
    }

    private var activeTotal: Int {
        slots.count - skippedCount
    }

    private var accessibilityProgressValue: String {
        if activeTotal == 0, skippedCount > 0 {
            return String(localized: "Skipped for today")
        }
        if skippedCount > 0 {
            return String(localized: "\(takenCount) of \(activeTotal) taken, \(skippedCount) skipped")
        }
        return String(localized: "\(takenCount) of \(activeTotal) taken")
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.md) {
                Text("My Meds")
                    .cardTitle()
                    .layoutPriority(1)
                Text(pendingNames.formatted(.list(type: .and)))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                    .headerFoldDetail()
                Spacer(minLength: 0)
                checks
                    .headerFoldDetail()
            }
            // The full card's header row is as tall as its chevron slot; at
            // the same height the two titles lie on one another, so the fold
            // shows one title throughout.
            .frame(minHeight: IconSize.iconCompact)
            .padding(.vertical, Spacing.lg)
            .padding(.horizontal, Spacing.xxl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("My Meds")
        .accessibilityValue(accessibilityProgressValue)
        .accessibilityIdentifier("mymeds.card.folded")
        .accessibilityHint("Shows today's meds")
        .accessibilityHidden(detailOpacity < 0.5)
    }

    @ViewBuilder
    private var checks: some View {
        if slots.count <= Self.maxChecks {
            HStack(spacing: Spacing.xs) {
                ForEach(slots.indices, id: \.self) { index in
                    MedSlotCheck(state: slots[index].state, due: slots[index].due)
                }
            }
            .fixedSize()
        } else if activeTotal == 0, skippedCount > 0 {
            Text("Skipped")
                .captionSecondary()
        } else {
            Text("\(takenCount)/\(activeTotal)")
                .monospacedDigit()
                .captionSecondary()
        }
    }
}
