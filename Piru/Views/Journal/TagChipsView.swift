import SwiftUI

// MARK: - Read-Only Tag Display

struct TagChipsView: View {
    let tags: [String]
    var compact: Bool = false

    var body: some View {
        if !tags.isEmpty {
            // Quiet inline treatment: one tag glyph + the tags joined,
            // kept low-key since they're secondary information, not chips competing
            // with the dose.
            let displayTags = tags.map(TagExtractor.localizedDisplayName(for:))
            HStack(spacing: Spacing.sm) {
                Image(systemName: "tag")
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(Theme.tertiaryLabel)
                Text(displayTags.joined(separator: " · "))
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Tags: \(displayTags.joined(separator: ", "))"))
        }
    }
}

// MARK: - Editable Tag Editor

struct TagEditorView: View {
    @Binding var tags: [String]
    @State private var newTag = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if !tags.isEmpty {
                FlowLayout(spacing: Spacing.sm) {
                    ForEach(tags, id: \.self) { tag in
                        let display = TagExtractor.localizedDisplayName(for: tag)
                        HStack(spacing: 3) {
                            Text(verbatim: "#\(display)")
                                .font(.caption)
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    tags.removeAll { $0 == tag }
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .minimumHitTarget()
                            }
                            .accessibilityLabel(Text("Remove \(display)"))
                        }
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.xs)
                        .background(Theme.accent.opacity(Theme.Opacity.tint))
                        .foregroundStyle(Theme.accent)
                        .clipShape(skinChipShape())
                    }
                }
            }

            HStack {
                TextField("Add tag…", text: $newTag)
                    .accessibilityLabel(Text("New tag"))
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .neverAutocapitalize()
                    .onSubmit { addTag() }
                if !newTag.isEmpty {
                    Button("Add") { addTag() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(availableSuggestions, id: \.self) { suggestion in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                tags.append(suggestion)
                            }
                        } label: {
                            Text(verbatim: "#\(TagExtractor.localizedDisplayName(for: suggestion))")
                                .font(.caption)
                                .padding(.horizontal, Spacing.md)
                                .padding(.vertical, Spacing.xs)
                                .background(Color.platformSecondarySystemFill)
                                .foregroundStyle(Theme.secondaryLabel)
                                .clipShape(skinChipShape())
                        }
                    }
                }
            }
        }
    }

    private var availableSuggestions: [String] {
        TagExtractor.suggestions.filter { !tags.contains($0) }
    }

    private func addTag() {
        let cleaned = newTag
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
            .replacingOccurrences(of: "#", with: "")
        guard !cleaned.isEmpty, !tags.contains(cleaned) else {
            newTag = ""
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            tags.append(cleaned)
        }
        newTag = ""
    }
}
