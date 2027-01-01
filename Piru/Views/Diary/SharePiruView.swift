import ImageIO
import SwiftUI

/// A picture of Piru as they are dressed, to send to someone.
///
/// Nothing from the journal is on it: an outfit, a place, and where to find Piru.
struct SharePiruView: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.colorScheme) private var colorScheme
    @State private var store = OutfitStore.shared
    @State private var file: URL?
    @State private var card: CGImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.xxl) {
                ZStack {
                    if let card {
                        Image(decorative: card, scale: 3).resizable().scaledToFit()
                    } else {
                        Color.platformTertiarySystemFill
                    }
                }
                .aspectRatio(SharePiruCard.size.width / SharePiruCard.size.height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                .accessibilityLabel(Text("A picture of Piru"))
                HStack(spacing: Spacing.xl) {
                    SceneryMenu()
                        .buttonStyle(.bordered)
                    if let file {
                        ShareLink(item: file) { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.large)
                Text("Only Piru appears in the image. No journal data is included.")
                    .captionSecondary()
            }
            .padding(Spacing.xxl)
            .themedPage()
            .navigationTitle("Share Piru")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { navigator.dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                        .accessibilityLabel(Text("Close"))
                }
            }
        }
        .task(id: store.drawn) { await make() }
    }

    private func make() async {
        let outfit = store.drawn, scenery = outfit.background
        let isDark = scenery.isDark(hour: 12) ?? (colorScheme == .dark)
        let request = MascotPictures.Request(outfit: outfit, dark: isDark, pixels: 1_200)
        guard let piru = await MascotPictures.shared.picture(request) else { return }
        let renderer = ImageRenderer(content: SharePiruCard(piru: piru, scenery: scenery, isDark: isDark))
        renderer.scale = 3
        guard let image = renderer.cgImage else { return }
        card = image
        file = SharePiruCard.write(image)
    }
}

/// The picture: four by five, the shape a feed shows whole.
struct SharePiruCard: View {
    let piru: CGImage
    let scenery: MascotScenery
    let isDark: Bool

    static let size = CGSize(width: 360, height: 450)
    private static let footer: CGFloat = 48
    private static let site = "piruapp.com"

    var body: some View {
        ZStack(alignment: .bottom) {
            if scenery == .plain {
                LinearGradient(
                    colors: isDark ? [Color(red: 0.13, green: 0.09, blue: 0.19), Color(red: 0.24, green: 0.15, blue: 0.28)]
                        : [Color(red: 1, green: 0.95, blue: 0.97), Color(red: 1, green: 0.85, blue: 0.91)],
                    startPoint: .top, endPoint: .bottom,
                )
            } else {
                MascotSceneryView(scenery: scenery, isStill: true)
            }
            Image(decorative: piru, scale: 3)
                .resizable()
                .frame(width: 350, height: 350)
                .padding(.bottom, Self.footer)
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "piru").font(.system(size: 20, weight: .bold, design: .rounded))
                Spacer()
                Text(verbatim: Self.site).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(isDark ? .white : Color(red: 0.45, green: 0.18, blue: 0.32))
            .padding(.horizontal, 20)
            .frame(height: Self.footer)
            // A band of its own, so the words read over flowers and books alike.
            .background(isDark ? Color(red: 0.13, green: 0.09, blue: 0.19) : Color(red: 1, green: 0.96, blue: 0.98))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }

    @discardableResult
    static func write(_ image: CGImage, to url: URL = FileManager.default.temporaryDirectory.appending(path: "Piru.png")) -> URL? {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? url : nil
    }
}
