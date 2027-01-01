import SwiftUI

/// A settings row's label: the title with one caption line under it saying what
/// the row does, and the row's symbol when it has one. The caption sits under
/// the title text, not under the symbol, so a captioned row reads like a system
/// Settings row.
///
/// A row whose value is a control (toggle, picker, stepper) puts the label in an
/// `HStack` with a `Spacer` and the control trailing. Never `LabeledContent`:
/// once the label wraps to a second line it stacks the value under the caption
/// instead of keeping it trailing, and whether it wraps depends on the locale.
struct CaptionedRowLabel<CustomIcon: View>: View {
    let title: LocalizedStringKey
    var systemImage: String?
    let caption: Text
    /// The row's current state, under the caption in the title column — for a
    /// pushed row whose value is a summary too long to sit trailing.
    var detail: Text?
    private let customIcon: CustomIcon?

    init(
        title: LocalizedStringKey,
        caption: Text,
        detail: Text? = nil,
        @ViewBuilder icon: () -> CustomIcon,
    ) {
        self.title = title
        self.systemImage = nil
        self.caption = caption
        self.detail = detail
        self.customIcon = icon()
    }

    var body: some View {
        if let customIcon {
            Label {
                titleStack
            } icon: {
                customIcon
                    .foregroundStyle(Theme.accent)
            }
        } else if let systemImage {
            Label {
                titleStack
            } icon: {
                // A catalog symbol in a Label draws nothing until it has a scale.
                Image(symbol: systemImage)
                    .imageScale(.medium)
                    .foregroundStyle(Theme.accent)
            }
        } else {
            titleStack
        }
    }

    private var titleStack: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
            caption
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                detail
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }
}

extension CaptionedRowLabel where CustomIcon == EmptyView {
    init(
        title: LocalizedStringKey,
        systemImage: String? = nil,
        caption: Text,
        detail: Text? = nil,
    ) {
        self.title = title
        self.systemImage = systemImage
        self.caption = caption
        self.detail = detail
        self.customIcon = nil
    }
}
