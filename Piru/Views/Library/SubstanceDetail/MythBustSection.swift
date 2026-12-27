import SwiftUI

/// The misconceptions block — evidence-checked corrections to popular claims,
/// each with per-claim citation chips. A refuting paper reads as an accent chip;
/// the *retracted source* of a myth is marked and, when it links, points at the
/// retraction notice rather than the discredited paper. Rendered inside
/// ``CommonMythsDetailSection``; the caller gates on empty data. See ``MythBust``.
struct MythBustList: View {
    let misconceptions: [MythBust]
    var accent: Color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(misconceptions.enumerated()), id: \.offset) { index, myth in
                if index > 0 {
                    Divider().padding(.vertical, Spacing.md)
                }
                MythBustRow(myth: myth, accent: accent)
            }
        }
    }
}

/// One myth, collapsed to just its claim row. Tapping expands it to reveal the
/// correction, an optional pull-quote, and the citation chips — one at a time, so
/// the whole section stays a half-screen rather than an essay. Collapsed by
/// default at every tier.
private struct MythBustRow: View {
    let myth: MythBust
    let accent: Color

    @State private var isExpanded = false

    // A borderless Button toggles, never a DisclosureGroup, and the citation
    // links are borderless too: the whole Safety block is one List row, and a row
    // hands a tap anywhere inside it to the first row-activated control, so an
    // expand tap would open a citation link.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                claimRow
            }
            .buttonStyle(.borderless)
            .accessibilityValue(Text(isExpanded ? "Expanded" : "Collapsed"))

            if isExpanded {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text(correction)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)

                    if let quote = myth.pullQuote {
                        PullQuoteView(quote: quote)
                    }

                    if !myth.citations.isEmpty {
                        FlowLayout(spacing: Spacing.sm) {
                            ForEach(Array(myth.citations.enumerated()), id: \.offset) { _, citation in
                                MythCitationChip(citation: citation, accent: accent)
                            }
                        }
                    }
                }
                .padding(.top, Spacing.sm)
                .padding(.leading, Self.markerWidth)
                .transition(.opacity)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    private var claimRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: "questionmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(Color.infoText)
                .frame(width: Self.markerWidth - 8, alignment: .leading)
                .accessibilityHidden(true)
            Text(verbatim: SafetyProse.localized(myth.claim))
                .sectionLabel()
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                // Prefix so VoiceOver never reads the claim as an endorsed
                // fact before reaching the correction (the ✕ is silent).
                .accessibilityLabel(Text("Myth: \(SafetyProse.localized(myth.claim))"))
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }

    /// Indent that aligns the expanded correction under the claim text, past the
    /// neutral marker glyph.
    private static let markerWidth: CGFloat = 28

    /// The correction with its Markdown emphasis (`**bold**`) rendered.
    private var correction: AttributedString {
        AttributedString(markdownOrPlain: SafetyProse.localized(myth.correction))
    }
}

/// A short attributed quotation, set apart with a leading rule.
private struct PullQuoteView: View {
    let quote: PullQuote

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("“\(SafetyProse.localized(quote.text))”")
                .font(.callout.italic())
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(SafetyProse.localized(quote.attribution))")
                .captionSecondary()
        }
        .padding(.leading, Spacing.lg)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(Theme.secondaryLabel.opacity(0.3))
                .frame(width: 2)
        }
    }
}

/// A single citation chip. Tappable (opens the reference) when the citation
/// resolves to a URL; styled by role — a refuting source in the accent color, a
/// retracted source struck in red with a "no" glyph, a dataset in a neutral gray.
private struct MythCitationChip: View {
    let citation: MythCitation
    let accent: Color

    var body: some View {
        if let url = citation.citation.resolvedURL {
            Link(destination: url) { chip(linked: true) }
                .buttonStyle(.borderless)
        } else {
            chip(linked: false)
        }
    }

    private var label: String {
        citation.note.map(SafetyProse.localized) ?? citation.citation.label
    }

    private func chip(linked: Bool) -> some View {
        HStack(spacing: 3) {
            if citation.role == .retractedSource {
                Image(systemName: "nosign")
                    .font(.caption2)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(.caption2.weight(.medium))
                .strikethrough(citation.role == .retractedSource)
            if linked {
                Image(systemName: "arrow.up.right")
                    .scaledSystemFont(size: 8, weight: .semibold, relativeTo: .caption2)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.xs)
        .background(background, in: skinChipShape())
        .accessibilityLabel(accessibilityLabel)
    }

    private var foreground: Color {
        switch citation.role {
        case .retractedSource: .dangerText
        case .refutes: accent
        case .dataset: Theme.secondaryLabel
        }
    }

    /// The fill is its foreground's mark color at ``Theme/Opacity/tint``: a
    /// label drawn on a heavier tint of its own color tops out below WCAG AA.
    private var background: Color {
        switch citation.role {
        case .retractedSource: Color.dangerAccent.opacity(Theme.Opacity.tint)
        case .refutes: accent.opacity(Theme.Opacity.tint)
        case .dataset: Theme.secondaryLabel.opacity(Theme.Opacity.tint)
        }
    }

    private var accessibilityLabel: String {
        switch citation.role {
        case .retractedSource: String(localized: "Retracted source: \(label)")
        case .refutes, .dataset: label
        }
    }
}
