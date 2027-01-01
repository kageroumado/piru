import SwiftUI

typealias PlatformImage = UIImage
typealias PlatformView = AnyObject

extension Image {
    init(platformImage: PlatformImage) {
        self.init(uiImage: platformImage)
    }
}

extension ImageRenderer {
    /// Android renders no offscreen images (Android/SwiftUI/SwiftUI+Android.swift).
    var platformImage: PlatformImage? { nil }
}

enum PlatformPasteboard {
    static func copy(_ string: String) {
        UIPasteboard.general.string = string
    }

    static var string: String? {
        UIPasteboard.general.string
    }

    /// SkipFuseUI's pasteboard carries text only; an image or a file has no clipboard path here.
    static func copy(image _: UIImage) {}

    static func copy(data _: Data, type _: String) {}

    /// Copies a secret, marked sensitive so Android 13 and later show no preview of it, and
    /// clears it after two minutes when nothing was copied since (Skip/AndroidPrivacy.kt).
    static func copySecret(_ string: String) {
        AndroidPrivacy.copySecret(string)
    }
}

enum PlatformHaptics {
    static func success() {}
    static func impact() {}
    static func error() {}
}

func openPlatformSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
        Task { await UIApplication.shared.open(url) }
    }
}

func openNotificationSettings() {
    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
        Task { await UIApplication.shared.open(url) }
    }
}

/// SkipFuseUI bridges only the system background; the rest are UIKit's definitions written
/// out, translucent grays that read on light and dark alike.
extension Color {
    private static let fillGray = Color(red: 120 / 255, green: 120 / 255, blue: 128 / 255)
    private static let labelGray = Color(red: 60 / 255, green: 60 / 255, blue: 67 / 255)

    static var platformSystemBackground: Color { Color(.systemBackground) }
    static var platformSecondarySystemBackground: Color { fillGray.opacity(0.10) }
    static var platformSecondarySystemGroupedBackground: Color { fillGray.opacity(0.10) }
    static var platformSecondarySystemFill: Color { fillGray.opacity(0.16) }
    static var platformTertiarySystemFill: Color { fillGray.opacity(0.12) }
    static var platformQuaternaryLabel: Color { labelGray.opacity(0.18) }
    static var platformTertiaryLabel: Color { labelGray.opacity(0.3) }
}

extension View {
    func inlineNavigationTitle() -> some View {
        navigationBarTitleDisplayMode(.inline)
    }

    /// The screen keeps SkipFuseUI's default title, as the macOS build keeps AppKit's.
    func largeNavigationTitle() -> some View {
        self
    }

    func alwaysVisibleSearch(text: Binding<String>, prompt: Text) -> some View {
        searchable(text: text, prompt: prompt)
    }

    func insetGroupedListStyle() -> some View {
        listStyle(.automatic)
    }

    /// A section footer wraps on Android as it is.
    func wrappingFooter() -> some View {
        self
    }

    func wheelPickerStyle() -> some View {
        pickerStyle(.menu)
    }

    func decimalKeyboard() -> some View {
        keyboardType(.decimalPad)
    }

    func neverAutocapitalize() -> some View {
        textInputAutocapitalization(.never)
    }

    func wordsAutocapitalize() -> some View {
        textInputAutocapitalization(.words)
    }

    func permanentEditMode() -> some View {
        self
    }

    func presentedAppearance(_: ColorScheme?) -> some View {
        self
    }

    /// Android manages window background through the Activity theme rather than a UIWindow root view.
    func syncRootWindowBackground(_: Color, scheme _: ColorScheme?) -> some View {
        self
    }

    func compactListSectionSpacing() -> some View {
        self
    }

    func readableWidth() -> some View {
        self
    }

    func readableColumn(maxWidth: CGFloat, alignment: Alignment = .center) -> some View {
        AndroidReadableColumn(content: self, maxWidth: maxWidth, alignment: alignment)
    }

    func pagedTabViewStyle() -> some View {
        tabViewStyle(.page(indexDisplayMode: .never))
    }

    /// Compose draws no context-menu preview, so there is no shape to lift.
    func contextMenuPreviewShape(_: some Shape) -> some View {
        self
    }
}

/// Skip lays a numeric `maxWidth` out as a required width, so on a screen narrower than the
/// column the content runs off both sides. A compact window (under 600 dp) takes the full width.
struct AndroidReadableColumn<Content: View>: View {
    let content: Content
    let maxWidth: CGFloat
    let alignment: Alignment
    @Environment(\.horizontalSizeClass) var sizeClass

    var body: some View {
        content
            .frame(maxWidth: sizeClass == .regular ? maxWidth : .infinity, alignment: alignment)
            .frame(maxWidth: .infinity)
    }
}

extension ToolbarItemPlacement {
    static var platformTopBarTrailing: ToolbarItemPlacement { .topBarTrailing }
    static var platformTopBarLeading: ToolbarItemPlacement { .topBarLeading }
}
