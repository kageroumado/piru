import SwiftUI

/// Rows that belong together, on one card.
struct OnboardingCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .themeCard()
    }
}

extension View {
    /// A row of an ``OnboardingCard``: the card's inset, a full touch target,
    /// and a rule above every row but the first.
    func onboardingRow(isFirst: Bool = false) -> some View {
        frame(maxWidth: .infinity, minHeight: IconSize.touchTarget, alignment: .leading)
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.md)
            .contentShape(.rect)
            .overlay(alignment: .top) {
                // Its own stack keeps the line horizontal inside a menu's label,
                // which lays out as a row.
                VStack(spacing: 0) { Divider() }
                    .padding(.leading, Spacing.xxl)
                    .opacity(isFirst ? 0 : 1)
            }
    }
}

/// What a row names: a color, a title, and a quieter line under it.
struct OnboardingRowLabel: View {
    let title: String
    var detail: String?
    var tint: P3Color?

    var body: some View {
        HStack(spacing: Spacing.xl) {
            if let tint {
                LegendDot(color: tint.color)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: title)
                    .foregroundStyle(.primary)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A row that opens the next screen.
struct OnboardingLinkRow: View {
    let title: String
    var detail: String?
    var tint: P3Color?
    var isFirst = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.md) {
                OnboardingRowLabel(title: title, detail: detail, tint: tint)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.platformTertiaryLabel)
                    .accessibilityHidden(true)
            }
            .onboardingRow(isFirst: isFirst)
        }
        .buttonStyle(PressableCardStyle(scale: 1))
    }
}

/// A row that opens a menu: its name, then what is chosen, which moves under
/// the name at a text size where the two don't fit on a line.
struct OnboardingMenuRow<Items: View>: View {
    let title: LocalizedStringResource
    let value: LocalizedStringResource
    var isFirst = false
    @ViewBuilder let items: Items

    var body: some View {
        Menu {
            items
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.md) {
                    Text(title)
                    Spacer(minLength: Spacing.md)
                    choice
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(title)
                    choice
                }
            }
            .foregroundStyle(.primary)
            .onboardingRow(isFirst: isFirst)
        }
        .buttonStyle(.plain)
    }

    private var choice: some View {
        HStack(spacing: Spacing.sm) {
            Text(value)
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.medium))
                .accessibilityHidden(true)
        }
        .foregroundStyle(Theme.accent)
    }
}

/// An "Add a Time" row: the accent's plus and what it adds.
struct OnboardingAddRow: View {
    let title: LocalizedStringResource
    var isFirst = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label { Text(title) } icon: { Image(systemName: "plus") }
                .fontWeight(.medium)
                .foregroundStyle(Theme.accent)
                .onboardingRow(isFirst: isFirst)
        }
        .buttonStyle(PressableCardStyle(scale: 1))
    }
}

/// A pressed card gives a little and dims, so a tap is felt before the next
/// screen arrives.
struct PressableCardStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}
