import SwiftUI

/// The Library in Tools while it has no tab: the way in, and a strip of its classes that each
/// open their own list.
struct LibraryToolCard: View {
    @State private var classes: [LibraryClass] = []

    private enum Metrics {
        static let tileWidth: CGFloat = 148
        /// ``ClassLabel``'s height inside the tile's padding, held before the classes load.
        static let tileHeight: CGFloat = 106
        static let tileCornerRadius: CGFloat = 18
        static let tilePadding: CGFloat = 14
        static let moleculeSide: CGFloat = 104
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            RouteLink(.library) {
                GlanceCardHeader(icon: TabID.library.systemImage, title: Text("Library")) { GlanceCardChevron() }
                    .padding(.horizontal, Spacing.xxl)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Spacing.lg) {
                    ForEach(classes) { item in
                        RouteLink(item.route) { tile(item) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.xxl)
                .frame(minHeight: Metrics.tileHeight)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
        .skinFrameCorners()
        .task {
            // `browsable` reads the whole catalog, so it waits for the warmed cache.
            await SubstanceStore.shared.ensureAllLoaded()
            classes = LibraryFamily.browsable.flatMap(LibraryClass.all(in:))
        }
    }

    private func tile(_ item: LibraryClass) -> some View {
        FamilyGradientCard(color: item.color, cornerRadius: Metrics.tileCornerRadius, padding: Metrics.tilePadding) {
            if let molecule = item.molecule {
                MoleculeView(key: molecule)
                    .frame(width: Metrics.moleculeSide, height: Metrics.moleculeSide)
                    .opacity(Theme.Opacity.dimmed)
                    .offset(x: 14, y: -10)
            }
        } content: {
            ClassLabel(icon: item.icon, title: item.title)
                .minimumScaleFactor(0.75)
        }
        .frame(width: Metrics.tileWidth)
    }
}

/// One list the strip opens: a single family, or a class inside an umbrella family.
private struct LibraryClass: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let icon: String
    let color: Color
    var molecule: String?
    let route: PushRoute

    static func all(in family: LibraryFamily) -> [LibraryClass] {
        if let route = family.source?.route {
            return [LibraryClass(
                id: family.id, title: family.title, icon: family.icon, color: family.color,
                molecule: family.molecule, route: route,
            )]
        }
        return family.subclasses.map { sub in
            LibraryClass(
                id: "\(family.id).\(sub.id)", title: sub.title, icon: sub.category.icon,
                color: sub.category.color, route: sub.route,
            )
        }
    }
}
