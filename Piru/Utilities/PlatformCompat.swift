import SwiftUI

#if canImport(UIKit)
    import UIKit

    typealias PlatformImage = UIImage
    typealias PlatformView = UIView
#elseif canImport(AppKit)
    import AppKit

    typealias PlatformImage = NSImage
    typealias PlatformView = NSView

    extension NSImage {
        nonisolated func pngData() -> Data? {
            guard let tiffData = tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiffData)
            else { return nil }
            return rep.representation(using: .png, properties: [:])
        }
    }
#endif

extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
            self.init(uiImage: platformImage)
        #elseif canImport(AppKit)
            self.init(nsImage: platformImage)
        #endif
    }
}

extension ImageRenderer {
    var platformImage: PlatformImage? {
        #if canImport(UIKit)
            uiImage
        #elseif canImport(AppKit)
            nsImage
        #endif
    }
}

enum PlatformPasteboard {
    static func copy(_ string: String) {
        #if canImport(UIKit)
            UIPasteboard.general.string = string
        #elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(string, forType: .string)
        #endif
    }

    #if os(macOS)
        /// The text on the pasteboard. iOS asks before an app reads text another
        /// app copied, so iOS reads it through SwiftUI's `PasteButton` instead.
        static var string: String? {
            NSPasteboard.general.string(forType: .string)
        }
    #endif

    /// Copy a secret: it leaves the pasteboard after two minutes. On iOS it
    /// also stays on this device; a Mac shares its pasteboard with the
    /// user's other devices whatever an item asks.
    static func copySecret(_ string: String) {
        #if canImport(UIKit)
            UIPasteboard.general.setItems(
                [["public.utf8-plain-text": string]],
                options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)],
            )
        #elseif canImport(AppKit)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(string, forType: .string)
            // Clipboard managers keep an item marked this way out of their history.
            pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            let copied = pasteboard.changeCount
            Task(name: "Clear copied secret") {
                try? await Task.sleep(for: .seconds(120))
                // Still the secret: nothing was copied since.
                if NSPasteboard.general.changeCount == copied { NSPasteboard.general.clearContents() }
            }
        #endif
    }

    #if canImport(UIKit)
        static func copy(image: UIImage) {
            UIPasteboard.general.image = image
        }

        static func copy(data: Data, type: String) {
            UIPasteboard.general.setData(data, forPasteboardType: type)
        }
    #elseif canImport(AppKit)
        static func copy(image: NSImage) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
        }

        static func copy(data: Data, type: String) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(data, forType: NSPasteboard.PasteboardType(type))
        }
    #endif
}

enum PlatformHaptics {
    static func success() {
        #if canImport(UIKit)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    static func impact() {
        #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    static func error() {
        #if canImport(UIKit)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }
}

#if canImport(UIKit)
    func openPlatformSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
#elseif canImport(AppKit)
    func openPlatformSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:")!)
    }

    func openNotificationSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!,
        )
    }
#endif

// MARK: - System Color Shims

extension Color {
    static var platformSystemBackground: Color {
        #if canImport(UIKit)
            Color(.systemBackground)
        #else
            Color(nsColor: .windowBackgroundColor)
        #endif
    }

    static var platformSecondarySystemBackground: Color {
        #if canImport(UIKit)
            Color(.secondarySystemBackground)
        #else
            Color(nsColor: .controlBackgroundColor)
        #endif
    }

    static var platformSecondarySystemGroupedBackground: Color {
        #if canImport(UIKit)
            Color(.secondarySystemGroupedBackground)
        #else
            Color(nsColor: .controlBackgroundColor)
        #endif
    }

    static var platformSecondarySystemFill: Color {
        #if canImport(UIKit)
            Color(.secondarySystemFill)
        #else
            Color(nsColor: .quaternaryLabelColor)
        #endif
    }

    static var platformTertiarySystemFill: Color {
        #if canImport(UIKit)
            Color(.tertiarySystemFill)
        #else
            Color(nsColor: .separatorColor)
        #endif
    }

    static var platformQuaternaryLabel: Color {
        #if canImport(UIKit)
            Color(.quaternaryLabel)
        #else
            Color(nsColor: .quaternaryLabelColor)
        #endif
    }

    static var platformTertiaryLabel: Color {
        #if canImport(UIKit)
            Color(.tertiaryLabel)
        #else
            Color(nsColor: .tertiaryLabelColor)
        #endif
    }
}

// MARK: - View Modifier Shims

extension View {
    func inlineNavigationTitle() -> some View {
        #if canImport(UIKit)
            self.navigationBarTitleDisplayMode(.inline)
        #else
            self
        #endif
    }

    func largeNavigationTitle() -> some View {
        #if canImport(UIKit)
            self.navigationBarTitleDisplayMode(.large)
        #else
            self
        #endif
    }

    /// A search field that stays in view. The automatic placement hides it
    /// until the list is pulled down, which reads as "there is no search here".
    func alwaysVisibleSearch(text: Binding<String>, prompt: Text) -> some View {
        #if os(iOS)
            searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        #else
            searchable(text: text, placement: .automatic, prompt: prompt)
        #endif
    }

    func insetGroupedListStyle() -> some View {
        #if os(iOS)
            self.listStyle(.insetGrouped)
        #else
            self.listStyle(.inset)
        #endif
    }

    /// A section footer that wraps to as many lines as it needs. A macOS
    /// inset list draws a footer on one line and cuts the rest off.
    func wrappingFooter() -> some View {
        #if os(macOS)
            modifier(WrappingFooter())
        #else
            fixedSize(horizontal: false, vertical: true)
        #endif
    }

    /// A spinning wheel where one exists, the platform default elsewhere:
    /// `.wheel` is unavailable on macOS, where a pop-up menu is the idiom for
    /// the same short, bounded list.
    func wheelPickerStyle() -> some View {
        #if os(iOS)
            self.pickerStyle(.wheel)
        #else
            self.pickerStyle(.menu)
        #endif
    }

    /// Swipeable pages with no index dots (the caller draws its own): `.page`
    /// is unavailable on macOS, where the tab view keeps its default style.
    func pagedTabViewStyle() -> some View {
        #if os(iOS)
            self.tabViewStyle(.page(indexDisplayMode: .never))
        #else
            self
        #endif
    }

    /// The shape a long-press lifts into the context-menu preview. macOS
    /// draws no preview, so the API does not exist there.
    func contextMenuPreviewShape(_ shape: some Shape) -> some View {
        #if canImport(UIKit)
            self.contentShape(.contextMenuPreview, shape)
        #else
            self
        #endif
    }

    func decimalKeyboard() -> some View {
        #if canImport(UIKit)
            self.keyboardType(.decimalPad)
        #else
            self
        #endif
    }

    func neverAutocapitalize() -> some View {
        #if canImport(UIKit)
            self.textInputAutocapitalization(.never)
        #else
            self
        #endif
    }

    func wordsAutocapitalize() -> some View {
        #if canImport(UIKit)
            self.textInputAutocapitalization(.words)
        #else
            self
        #endif
    }

    func permanentEditMode() -> some View {
        #if canImport(UIKit)
            self.environment(\.editMode, .constant(.active))
        #else
            self
        #endif
    }

    func compactListSectionSpacing() -> some View {
        #if canImport(UIKit)
            self.listSectionSpacing(16)
        #else
            self
        #endif
    }

    func readableWidth() -> some View {
        #if os(macOS)
            self.frame(maxWidth: 720)
        #else
            self
        #endif
    }

    /// A column no wider than `maxWidth`, centered in the space around it.
    func readableColumn(maxWidth: CGFloat, alignment: Alignment = .center) -> some View {
        frame(maxWidth: maxWidth, alignment: alignment)
            .frame(maxWidth: .infinity)
    }
}

#if os(macOS)
    /// A macOS inset list limits a footer to one line and sizes its row from
    /// the footer's height at no proposed width, where any text is one line
    /// long. The footer keeps the width it was last laid out at and wraps to
    /// it under that measurement too, so the row is as tall as the text.
    private struct WrappingFooter: ViewModifier {
        @State private var width: CGFloat?

        func body(content: Content) -> some View {
            content
                .lineLimit(nil)
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        }
    }
#endif

// MARK: - Appearance of presented sheets

extension View {
    /// Carries a change of the app's light or dark into whatever is presented
    /// over it. `preferredColorScheme` at the root reaches a sheet once: as it
    /// is presented, SwiftUI writes the scheme into the sheet's hosting
    /// controller and into its presentation controller's trait overrides, and
    /// never writes to either again. Change the scheme while a sheet is up
    /// (the Skins sheet's own Light and Dark) and the app behind turns while
    /// the sheet keeps the old one until it is opened again. The same
    /// modifier inside the sheet turns it for Light and Dark and leaves it
    /// stuck on the way back to Follow System, which has no scheme to state.
    /// So both overrides are rewritten where SwiftUI left them; one alone
    /// leaves the other holding the sheet.
    func presentedAppearance(_ scheme: ColorScheme?) -> some View {
        #if os(iOS)
            onChange(of: scheme, initial: true) { _, scheme in
                let style = Self.interfaceStyle(for: scheme)
                for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                    for window in scene.windows {
                        var presented = window.rootViewController?.presentedViewController
                        while let controller = presented {
                            controller.overrideUserInterfaceStyle = style
                            if style == .unspecified {
                                controller.presentationController?.traitOverrides.remove(UITraitUserInterfaceStyle.self)
                            } else {
                                controller.presentationController?.traitOverrides.userInterfaceStyle = style
                            }
                            presented = controller.presentedViewController
                        }
                    }
                }
            }
        #else
            self
        #endif
    }

    /// Keeps the hosting `UIWindow` and its root view synchronized with the
    /// active skin's background color and forced appearance from frame 0, so
    /// iOS app-switcher snapshots never capture a light `.systemBackground`
    /// behind a dark skin or appearance override.
    func syncRootWindowBackground(_ background: Color, scheme: ColorScheme?) -> some View {
        #if os(iOS)
            self.background {
                RootWindowAppearanceSync(background: background, style: Self.interfaceStyle(for: scheme))
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        #else
            self
        #endif
    }

    #if os(iOS)
        static func interfaceStyle(for scheme: ColorScheme?) -> UIUserInterfaceStyle {
            switch scheme {
            case .light: .light
            case .dark: .dark
            default: .unspecified
            }
        }
    #endif
}

#if os(iOS)
    /// Synchronizes the enclosing `UIWindow` (never sibling overlay windows such
    /// as `PrivacyShieldWindows`) with the root skin background and appearance.
    private struct RootWindowAppearanceSync: UIViewRepresentable {
        let background: Color
        let style: UIUserInterfaceStyle

        func makeUIView(context _: Context) -> HostView {
            let view = HostView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            view.apply(background: UIColor(background), style: style)
            return view
        }

        func updateUIView(_ uiView: HostView, context _: Context) {
            uiView.apply(background: UIColor(background), style: style)
        }

        final class HostView: UIView {
            private var pendingBackground: UIColor?
            private var pendingStyle: UIUserInterfaceStyle = .unspecified

            func apply(background: UIColor, style: UIUserInterfaceStyle) {
                pendingBackground = background
                pendingStyle = style
                syncWindow()
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                syncWindow()
            }

            private func syncWindow() {
                guard let window, let background = pendingBackground else { return }
                window.overrideUserInterfaceStyle = window.windowScene.flatMap(SwitcherAppearance.held) ?? pendingStyle
                window.backgroundColor = background
                window.rootViewController?.view.backgroundColor = background
            }
        }
    }
#endif

// MARK: - Toolbar Placement Shims

extension ToolbarItemPlacement {
    static var platformTopBarTrailing: ToolbarItemPlacement {
        #if os(iOS)
            .topBarTrailing
        #else
            .automatic
        #endif
    }

    static var platformTopBarLeading: ToolbarItemPlacement {
        #if os(iOS)
            .topBarLeading
        #else
            .automatic
        #endif
    }
}
