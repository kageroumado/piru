import SwiftUI

/// The feature tour: a paged carousel of five faux-app "screenshots" rendered entirely in
/// SwiftUI (so they localize, theme, and never go stale), each captioned with what the tab does.
/// The Journal and Library mocks reuse the *real* app components (`TimelineGraphView`,
/// `FamilyGradientCard`, `MoleculeView`) so the preview matches the app exactly. A single
/// "Continue" advances the whole flow — the pages are browsable, not a gate.
struct OnboardingFeatureTour: View {
    @Environment(\.onboardingNav) private var nav
    @State private var page = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let pages = FeatureTourPage.all

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, item in
                    tourPage(item).tag(index)
                }
            }
            .pagedTabViewStyle()
            .animation(.smooth, value: page)

            HStack(spacing: 7) {
                ForEach(0 ..< pages.count, id: \.self) { index in
                    Circle()
                        .fill(index == page ? Theme.accent : Theme.accent.opacity(0.2))
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.top, Spacing.xs)
            .padding(.bottom, 20)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Page \(page + 1) of \(pages.count)"))

            GlassPillButton(title: "Continue", action: nav.advance)
                .padding(.horizontal, Spacing.xxxl)
                .padding(.bottom, Spacing.xl)
        }
    }

    @ViewBuilder
    private func tourPage(_ item: FeatureTourPage) -> some View {
        // At accessibility sizes the caption under the fixed-size mock can
        // outgrow the page, so the page scrolls, caption first.
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    TourCaption(item: item)
                    PhoneMock { item.mock }
                }
                .padding(.top, Spacing.xl)
            }
        } else {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                PhoneMock { item.mock }
                Spacer(minLength: 0)
                TourCaption(item: item)
            }
        }
    }
}

/// A tour page's title and caption.
private struct TourCaption: View {
    let item: FeatureTourPage

    var body: some View {
        VStack(spacing: Spacing.md) {
            Text(item.title)
                .font(.piru(.title2, weight: .bold))
                .multilineTextAlignment(.center)
            Text(item.caption)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, Spacing.md)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Page model

struct FeatureTourPage: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let caption: LocalizedStringResource
    let mock: AnyView

    static let all: [FeatureTourPage] = [
        FeatureTourPage(
            id: "journal",
            title: "Log it in seconds",
            caption: "Each entry appears on the timeline, showing overlaps and when the model estimates the effects will fade.",
            mock: AnyView(JournalMock()),
        ),
        FeatureTourPage(
            id: "library",
            title: "1,500+ substances",
            caption: "Browse by family: dosing, duration, effects, and interactions, sourced and cited.",
            mock: AnyView(LibraryMock()),
        ),
        FeatureTourPage(
            id: "tools",
            title: "Tools for the details",
            caption: "Look up interactions, explore a tolerance model, track your stock, and work out a solution's concentration.",
            mock: AnyView(ToolsMock()),
        ),
        FeatureTourPage(
            id: "inventory",
            title: "Stock that counts itself",
            caption: "Add what you have on hand, or scan the box. Every dose you log comes off it, with days left and a heads-up before you run out.",
            mock: AnyView(InventoryMock()),
        ),
        FeatureTourPage(
            id: "insights",
            title: "See your patterns",
            caption: "Your recorded amounts, timing, and self-reported effects, at a glance.",
            mock: AnyView(InsightsMock()),
        ),
    ]
}

// MARK: - Phone frame

/// A device-ish frame that makes the mock read as an app screenshot: rounded bezel, soft shadow,
/// a faux status bar, and a fixed iPhone-like aspect ratio (taller than it is wide) so every tour
/// card is the same shape rather than a squat square.
struct PhoneMock<Content: View>: View {
    @ViewBuilder var content: Content

    private static var mockWidth: CGFloat {
        244
    }
    private static var mockHeight: CGFloat {
        460
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            content
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.xs)
            Spacer(minLength: 0)
        }
        .frame(width: Self.mockWidth, height: Self.mockHeight)
        .skinBackdrop()
        .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .strokeBorder(Color.primary.opacity(Theme.Opacity.hairline), lineWidth: 1),
        )
        .shadow(color: .black.opacity(Theme.Opacity.tintActive), radius: 24, y: 12)
        .accessibilityHidden(true)
    }

    private var statusBar: some View {
        HStack {
            Text(verbatim: "9:41")
                .font(.system(size: 11, weight: .semibold))
            Spacer()
            HStack(spacing: 3) {
                Image(systemName: "cellularbars")
                Image(systemName: "wifi")
                Image(systemName: "battery.75")
            }
            .accessibilityHidden(true)
            .font(.chartAnnotation)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 18)
        .padding(.top, Spacing.xl)
        .padding(.bottom, Spacing.md)
    }
}

// MARK: - Mock palette

private enum MockPalette {
    static let pink = Color(red: 0.94, green: 0.35, blue: 0.55)
    static let blue = Color(red: 0.30, green: 0.55, blue: 0.95)
    static let green = Color(red: 0.30, green: 0.72, blue: 0.52)
    static let orange = Color(red: 0.96, green: 0.62, blue: 0.26)
    static let purple = Color(red: 0.60, green: 0.45, blue: 0.90)
    static let teal = Color(red: 0.18, green: 0.66, blue: 0.66)
    static let yellow = Color(red: 0.96, green: 0.80, blue: 0.25)
}

private struct MockTitle: View {
    let text: LocalizedStringResource
    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .bold))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Journal mock (real timeline graph)

private struct JournalMock: View {
    @State private var now = Date()

    private var states: [ActiveSubstanceState] {
        [
            ActiveSubstanceState(
                substanceName: "Ibuprofen", tint: P3Color(red: 0.359, green: 0.543, blue: 0.921),
                doseTimestamp: now.addingTimeInterval(-160 * 60),
                amount: 400, unit: "mg", route: "oral",
                onsetEndMinutes: 30, comeupEndMinutes: 75, peakEndMinutes: 120,
                offsetEndMinutes: 360, afterglowEndMinutes: 420, totalMinutes: 420,
                doseIntensity: 0.55,
            ),
            ActiveSubstanceState(
                substanceName: "Caffeine", tint: P3Color(red: 0.873, green: 0.389, blue: 0.548),
                doseTimestamp: now.addingTimeInterval(-80 * 60),
                amount: 80, unit: "mg", route: "oral",
                onsetEndMinutes: 15, comeupEndMinutes: 45, peakEndMinutes: 80,
                offsetEndMinutes: 240, afterglowEndMinutes: 300, totalMinutes: 300,
                doseIntensity: 0.8,
            ),
            ActiveSubstanceState(
                substanceName: "Alcohol", tint: P3Color(red: 0.912, green: 0.635, blue: 0.332),
                doseTimestamp: now.addingTimeInterval(-15 * 60),
                amount: 2, unit: "drinks", route: "oral",
                onsetEndMinutes: 10, comeupEndMinutes: 30, peakEndMinutes: 55,
                offsetEndMinutes: 150, afterglowEndMinutes: 210, totalMinutes: 210,
                doseIntensity: 0.7, tachyphylaxis: 0.3,
            ),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            MockTitle(text: "Journal")
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text(verbatim: "Today")
                    .font(.system(size: 15, weight: .semibold))
                HStack(spacing: Spacing.sm) {
                    LegendDot(color: MockPalette.pink)
                    LegendDot(color: MockPalette.orange)
                    LegendDot(color: MockPalette.blue)
                    Text(verbatim: "Caffeine · Alcohol · Ibuprofen")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                TimelineGraphView(
                    substances: states,
                    currentTime: now,
                    compact: false,
                    showNowIndicator: true,
                    dayBounded: true,
                    synchronous: true,
                )
                .frame(height: 180)
                .allowsHitTesting(false)
            }
            .padding(Spacing.xl)
            .themeCard(cornerRadius: Theme.CornerRadius.container)
        }
    }
}

// MARK: - Library mock (real gradient family cards + molecules)

private struct LibraryMock: View {
    private struct Family {
        let color: Color
        let molecule: String
        let icon: String
        let title: LocalizedStringResource
        let samples: String
        let count: String
    }

    private let families: [Family] = [
        Family(
            color: Color(red: 0.28, green: 0.46, blue: 0.74),
            molecule: "caffeine",
            icon: "flame.fill",
            title: LocalizedStringResource("Common substances", defaultValue: "Common"),
            samples: "Caffeine · Alcohol · Nicotine",
            count: "20",
        ),
        Family(
            color: .orange,
            molecule: "amphetamine",
            icon: "bolt.fill",
            title: "Stimulants",
            samples: "Amphetamine · Methylphenidate · Modafinil",
            count: "237",
        ),
        Family(
            color: .pink,
            molecule: "mdma",
            icon: "heart.fill",
            title: "Empathogens",
            samples: "MDMA · Mephedrone · 3-MMC",
            count: "68",
        ),
        Family(
            color: .green,
            molecule: "thc",
            icon: "leaf.fill",
            title: "Cannabinoids",
            samples: "Cannabis · HHC · Delta-8",
            count: "34",
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            MockTitle(text: "Library")
            ForEach(Array(families.enumerated()), id: \.offset) { _, family in
                card(family)
            }
        }
    }

    private func card(_ family: Family) -> some View {
        FamilyGradientCard(color: family.color, cornerRadius: 18, padding: 12) {
            MoleculeView(key: family.molecule)
                .frame(width: 108, height: 108)
                .opacity(Theme.Opacity.dimmed)
                .offset(x: 20, y: -6)
        } content: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Image(systemName: family.icon)
                        .font(.system(size: 14, weight: .bold))
                    Spacer()
                    HStack(spacing: Spacing.xxs) {
                        Text(verbatim: family.count).font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                Text(family.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text(verbatim: family.samples)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.legibleOpacity(0.85))
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Tools mock

private struct ToolsMock: View {
    private let tools: [(String, LocalizedStringResource, Color)] = [
        ("arrow.triangle.branch", "Interactions", MockPalette.pink),
        ("chart.line.downtrend.xyaxis", "Tolerance", MockPalette.blue),
        ("archivebox.fill", "Inventory", MockPalette.purple),
        ("timer", "Half-Life", MockPalette.green),
        ("eyedropper.halffull", "Solutions", MockPalette.orange),
        ("cross.case.fill", "Recovery", MockPalette.teal),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            MockTitle(text: "Tools")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.lg), GridItem(.flexible(), spacing: Spacing.lg)], spacing: Spacing.lg) {
                ForEach(tools, id: \.1.key) { tool in
                    VStack(spacing: Spacing.md) {
                        Image(systemName: tool.0)
                            .font(.system(size: 20))
                            .foregroundStyle(tool.2)
                            .accessibilityHidden(true)
                        Text(tool.1)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xxxl)
                    .themeCard(cornerRadius: Theme.CornerRadius.container)
                }
            }
        }
    }
}

// MARK: - Insights mock (usage bar chart)

private struct InsightsMock: View {
    private struct Bar: Identifiable {
        let id = UUID()
        let label: LocalizedStringResource
        let count: Int
        let color: Color
    }

    private let bars: [Bar] = [
        Bar(label: "Morning", count: 66, color: MockPalette.orange),
        Bar(label: "Afternoon", count: 27, color: MockPalette.yellow),
        Bar(label: "Evening", count: 69, color: MockPalette.purple),
        Bar(label: "Night", count: 6, color: MockPalette.blue),
    ]

    private var maxCount: Int {
        bars.map(\.count).max() ?? 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            MockTitle(text: "Insights")
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Time of Day")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                chart
            }
            .padding(14)
            .themeCard(cornerRadius: Theme.CornerRadius.container)

            HStack(spacing: Spacing.md) {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accent)
                Text(verbatim: "440 entries · 4.9/day")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
            }
            .padding(14)
            .themeCard(cornerRadius: Theme.CornerRadius.container)
        }
    }

    private var chart: some View {
        HStack(alignment: .bottom, spacing: Spacing.xl) {
            ForEach(bars) { bar in
                VStack(spacing: Spacing.sm) {
                    Text(verbatim: "\(bar.count)")
                        .font(.chartLabel)
                        .foregroundStyle(Theme.secondaryLabel)
                    RoundedRectangle(cornerRadius: 5)
                        .fill(bar.color)
                        .frame(height: max(6, 150 * CGFloat(bar.count) / CGFloat(maxCount)))
                    Text(bar.label)
                        .font(.system(size: 8.5))
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 184, alignment: .bottom)
    }
}

// MARK: - Inventory mock

private struct InventoryMock: View {
    private struct Item: Identifiable {
        let id: String
        let name: String
        let tabs: Int
        let days: Int
        let supply: Double
        let color: Color
        var isLow = false
    }

    private let items: [Item] = [
        Item(id: "mph", name: "Methylphenidate 36 mg", tabs: 23, days: 23, supply: 0.77, color: MockPalette.orange),
        Item(id: "ser", name: "Sertraline 50 mg", tabs: 41, days: 41, supply: 0.68, color: MockPalette.blue),
        Item(id: "mel", name: "Melatonin 3 mg", tabs: 4, days: 4, supply: 0.13, color: MockPalette.purple, isLow: true),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            MockTitle(text: "Inventory")
            deduction
            ForEach(items) { item in
                row(item)
            }
        }
    }

    /// The dose just logged, taken off the stock it came from.
    private var deduction: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("Dose logged · 1 tab taken off")
                .font(.system(size: 11.5, weight: .medium))
            Spacer(minLength: 0)
        }
        .padding(Spacing.xl)
        .themeCard(cornerRadius: Theme.CornerRadius.container)
    }

    private func row(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Text(verbatim: item.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if item.isLow {
                    Text("Low")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MockPalette.orange)
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(MockPalette.orange.opacity(0.16)))
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(item.color.opacity(0.18))
                    Capsule().fill(item.color).frame(width: proxy.size.width * item.supply)
                }
            }
            .frame(height: 6)
            Text("\(item.tabs) tabs · about \(item.days) days left")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.secondaryLabel)
        }
        .padding(Spacing.xl)
        .themeCard(cornerRadius: Theme.CornerRadius.container)
    }
}

#Preview {
    OnboardingFeatureTour()
        .background(Theme.background)
}
