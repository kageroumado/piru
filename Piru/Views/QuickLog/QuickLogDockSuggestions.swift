import SwiftUI

// MARK: - Pre-typing suggestions

/// The pre-typing search surface: effect-family pills, expanding into a
/// selected family's most known substances, over a short list of recents.
///
/// Recents show only here, and only until a family is picked or a query is
/// typed. Elsewhere the main screen's substance cards are the recents
/// surface and repeating them one layer down is clutter,
/// but focusing the field jumps the dock to
/// `.large` and covers those cards, so search would otherwise open on an
/// empty page.
///
/// The browse selection (`selectedFamilyID`, `browseResults`) is owned by
/// ``QuickLogDock`` — its handlers reset it when search exits — so it arrives
/// as bindings the pills edit in place.
struct DockSuggestions: View {
    let families: [LibraryFamily]
    @Binding var selectedFamilyID: String?
    @Binding var browseResults: [Substance]
    /// Recently-logged substances, already resolved by the caller.
    let recents: [Substance]
    /// ``QuickLogContentModel/myMedIdentities``, passed on to the rows.
    let myMeds: Set<String>
    let onStage: (QuickLogStagePayload) -> Void
    let onStageDraft: (QuickLogStagePayload) -> Void

    var body: some View {
        if !families.isEmpty {
            familyPills
        }
        if let family = families.first(where: { $0.id == selectedFamilyID }) {
            DockGroupedCard {
                QuickLogSearchResults(
                    // Browsing a family names no product — there's no query to
                    // have matched an alias with, so these rows title canonically.
                    results: browseResults.map { .library(SubstanceMatch(substance: $0, matchedAlias: nil)) },
                    myMeds: myMeds,
                    onAdd: onStage,
                    onAddDraft: onStageDraft,
                    onCreateCustom: nil,
                )
            }
            .id(family.id)
        } else if !recents.isEmpty {
            DockGroupedCard {
                QuickLogSearchResults(
                    results: recents.map { .library(SubstanceMatch(substance: $0, matchedAlias: nil)) },
                    myMeds: myMeds,
                    onAdd: onStage,
                    onAddDraft: onStageDraft,
                    onCreateCustom: nil,
                )
            }
        }
    }

    /// Horizontally scrolling effect-family filter pills (Library taxonomy).
    private var familyPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.md) {
                ForEach(families) { family in
                    DockFamilyPill(family: family, isSelected: selectedFamilyID == family.id) {
                        withAnimation(.snappy) {
                            if selectedFamilyID == family.id {
                                selectedFamilyID = nil
                                browseResults = []
                            } else {
                                selectedFamilyID = family.id
                                browseResults = Self.substances(for: family)
                            }
                        }
                    }
                }
            }
            // Bleed to the sheet edges so the row scrolls edge-to-edge while
            // resting pills align with the cards.
            .padding(.horizontal, Spacing.xxl)
        }
        .padding(.horizontal, -16)
    }

    /// The most recognizable substances of one family, by curated popularity —
    /// umbrellas union their sub-classes.
    static func substances(for family: LibraryFamily) -> [Substance] {
        func list(for source: LibraryFamily.Source) -> [Substance] {
            switch source {
            case let .category(category): SubstanceLibrary.substances(in: category)
            case let .medicalCategory(name): SubstanceStore.shared.substances(inMedicalCategory: name)
            case let .tag(tag): SubstanceLibrary.substances(taggedWith: tag)
            }
        }
        let list: [Substance] = if let source = family.source {
            list(for: source)
        } else {
            family.subclasses.flatMap { list(for: $0.source) }
        }
        return Array(
            list
                .sorted {
                    $0.popularity != $1.popularity
                        ? $0.popularity > $1.popularity
                        : $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending
                }
                .prefix(20),
        )
    }
}

/// One effect-family filter pill. Takes its selected state as a plain `Bool`
/// so only the pills whose selection actually flips re-render.
struct DockFamilyPill: View {
    let family: LibraryFamily
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Image(systemName: family.icon)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(family.title)
            }
            .sectionLabel()
            .padding(.horizontal, 14)
            .padding(.vertical, Spacing.lg)
            .background(
                isSelected ? AnyShapeStyle(family.color) : AnyShapeStyle(family.color.opacity(Theme.Opacity.tint)),
                in: Capsule(),
            )
            .foregroundStyle(isSelected ? AnyShapeStyle(Color.white) : AnyShapeStyle(family.color))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
