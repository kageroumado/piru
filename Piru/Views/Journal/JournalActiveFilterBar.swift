import SwiftUI

/// One removable chip per active filter value (substances, categories, tags,
/// then routes) and a trailing Clear. Only rendered while a filter is active —
/// the funnel menu is where filters are *applied*; this strip is where the
/// current selection stays visible and individually dismissible.
struct JournalActiveFilterBar: View {
    let filters: JournalFilters

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.md) {
                ForEach(filters.substances.sorted(), id: \.self) { substance in
                    JournalFilterChip(title: Text(verbatim: substance)) {
                        filters.substances.remove(substance)
                    }
                }
                ForEach(filters.categories.sorted { $0.rawValue < $1.rawValue }, id: \.self) { category in
                    JournalFilterChip(title: Text(category.displayName)) {
                        filters.categories.remove(category)
                    }
                }
                ForEach(filters.tags.sorted(), id: \.self) { tag in
                    JournalFilterChip(title: Text(verbatim: "#\(TagExtractor.localizedDisplayName(for: tag))")) {
                        filters.tags.remove(tag)
                    }
                }
                ForEach(filters.routes.sorted { $0.rawValue < $1.rawValue }, id: \.self) { route in
                    JournalFilterChip(title: Text(route.localizedName)) {
                        filters.routes.remove(route)
                    }
                }

                Button {
                    withAnimation(.snappy) { filters.clear() }
                } label: {
                    Text("Clear")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.md)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.md)
        }
        .scrollIndicators(.hidden)
    }
}

/// One value of one facet, with the ✕ that drops it.
///
/// No `capsuleChip` here: this is a selected-state chip — a solid accent fill
/// under a white label, not the 10% tint of a categorical badge — and it wraps
/// a label plus a glyph rather than a bare `Text`.
private struct JournalFilterChip: View {
    let title: Text
    let remove: () -> Void

    var body: some View {
        Button {
            withAnimation(.snappy) { remove() }
        } label: {
            HStack(spacing: 5) {
                title
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .opacity(Theme.Opacity.strong)
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.md)
            .background(Theme.accent, in: skinChipShape())
            .foregroundStyle(Theme.onAccent)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Removes this filter."))
    }
}
