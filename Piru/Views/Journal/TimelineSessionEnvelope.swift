import SwiftUI

/// Decorative-only envelope surface used in the non-owning half of a split Now
/// slice so the frosted frame continues across the seam without emitting a
/// duplicate `Session` button in the accessibility tree.
struct SessionEnvelopeBackdrop: View {
    var isSelected = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SessionEnvelopeButton.surface(colorScheme: colorScheme)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: SessionEnvelopeButton.cornerRadius)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The tappable tray a session's bubbles sit in — a frosted material with a
/// hairline and the same top highlight the bubbles carry, one step quieter,
/// with a "Session ›" footer that opens the session. When the strip had no
/// room for every bubble, the footer also counts the doses it stands in for.
/// Material rather than glass: the bubbles are glass already, and glass
/// stacked on glass smears.
struct SessionEnvelopeButton: View {
    /// The session it opens; its footer marks who else was in it.
    var sessionID: UUID?
    var hiddenDoseCount = 0
    var isSelected = false
    var accessibilityIdentifier: String?
    let onTap: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    static let cornerRadius: CGFloat = 16

    /// The envelope is chrome, not graph: under glass it is the timeline's
    /// frosted frame; an edged skin draws it as one of its cards (solid,
    /// stroked, hard shadow).
    @ViewBuilder
    static func surface(colorScheme: ColorScheme) -> some View {
        switch SkinStore.shared.current.surface {
        case .glass:
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(0.015))
                }
                .overlay {
                    #if os(Android)
                        // Compose paints a gradient stroke on the GPU, and a mask
                        // there is two offscreen buffers the size of the envelope.
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                TimelineGlass.edgeHighlight(colorScheme: colorScheme, floor: Color.primary.opacity(0.06)),
                                lineWidth: 0.5,
                            )
                    #else
                        // The gradient as its own layer under a hairline mask, never
                        // as the stroke's paint: a gradient-painted shape is
                        // rasterized on the main thread across its whole bounding
                        // box, which for an envelope is ~25 ms the frame it scrolls in.
                        TimelineGlass.edgeHighlight(colorScheme: colorScheme, floor: Color.primary.opacity(0.06))
                            .mask {
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .strokeBorder(lineWidth: 0.5)
                            }
                    #endif
                }
            #if !os(Android)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.2 : 0.04), radius: 12, y: 4)
            #endif
        case .edged, .soft, .paper, .neon, .frosted:
            // An explicit shape, not the concentric card: concentric takes
            // the radius as a minimum and inherits the screen's corner here,
            // which is how the envelope stopped matching its bubbles.
            Color.clear.modifier(ThemedBackground(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                insetDash: true,
            ))
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Self.surface(colorScheme: colorScheme)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: Self.cornerRadius)
                            .strokeBorder(Theme.accent, lineWidth: 2)
                    }
                }
                .contentShape(.rect)
                .onTapGesture(perform: onTap)
                .accessibilityHidden(true)

            footerButton
        }
    }

    /// Scoped strictly to the bottom "Session ›" footer bar so accessibility
    /// center-point taps land on the visible footer instead of the bubbles
    /// stacked over the upper card area.
    @ViewBuilder
    private var footerButton: some View {
        let button = Button(action: onTap) {
            // Chevron styled and inset identically to the bubbles'
            // (bubble inset 6 + bubble padding 10), so the two columns
            // of chevrons align.
            HStack(spacing: Spacing.md) {
                if hiddenDoseCount > 0 {
                    Text("+\(hiddenDoseCount) more")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.secondaryLabel)
                }
                Spacer(minLength: 0)
                if let sessionID {
                    SharedSessionMark(sessionID: sessionID, diameter: 16)
                }
                Text("Session")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: TimelineDayLayout.envelopeFooterHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])

        if let accessibilityIdentifier {
            button.accessibilityIdentifier(accessibilityIdentifier)
        } else {
            button
        }
    }
}
