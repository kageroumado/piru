import SwiftUI

/// One selectable branded formulation with its authored duration-of-effect
/// envelope — "Concerta" (~11 h), "Adderall XR" (~11 h). Sourced from
/// `product_durations` via ``SubstanceLibrary/productDuration(for:)``; only
/// products that carry an envelope become options.
struct BrandedDurationOption: Identifiable {
    /// The product name, also the identity — a proper noun, not localized.
    let name: String
    let isExtendedRelease: Bool
    let duration: DurationProfile

    var id: String {
        name
    }

    /// The envelope's total-duration figure ("11–12h"), the formulation's headline.
    var totalText: String? {
        duration.total?.compactString
    }

    /// The onset figure ("30–60m"), shown as the envelope's lead-in.
    var onsetText: String? {
        duration.onset?.compactString
    }
}

/// Interactive **Brand Release Timelines** Gantt card on the substance detail screen.
///
/// Compares branded formulations on one shared clock axis (initial kick vs. extended tail),
/// showing the flagship 5 first with an expandable toggle for the rest. Tapping any brand
/// redraws the Dose & Duration curve above with that formulation's envelope; tapping again
/// returns to the base substance curve.
struct BrandedFormulationsSection: View {
    let options: [BrandedDurationOption]
    @Binding var selection: String?
    var accent: Color = Theme.accent
    var profiles: [FormulationTimelineProfile] = []
    var foodEffects: [FoodShiftInsight] = []

    @State private var showAllBrands = false

    private var timelineProfiles: [FormulationTimelineProfile] {
        if !profiles.isEmpty { return profiles }
        return options.map { option in
            let onsetMin = option.duration.onset?.min ?? 30
            let onsetMax = option.duration.onset?.max ?? onsetMin
            let totalMin = option.duration.total?.min ?? 240
            let totalMax = option.duration.total?.max ?? totalMin
            return FormulationTimelineProfile(
                name: option.name,
                normalizedName: option.name.lowercased(),
                isExtendedRelease: option.isExtendedRelease,
                onsetMin: onsetMin,
                onsetMax: onsetMax,
                totalMin: totalMin,
                totalMax: totalMax,
                irFraction: option.isExtendedRelease ? 0.25 : 1.0,
                strengthsMg: nil,
                measuredCourse: [],
            )
        }
    }

    private var maxHours: Double {
        let peak = timelineProfiles.map { $0.totalMax / 60.0 }.max() ?? 12
        return max(12, ceil(peak / 4.0) * 4.0)
    }

    private var visibleBrands: [FormulationTimelineProfile] {
        if showAllBrands {
            return timelineProfiles
        }
        var top = Array(timelineProfiles.prefix(5))
        if let selection,
           !top.contains(where: { $0.name == selection }),
           let active = timelineProfiles.first(where: { $0.name == selection }) {
            top.append(active)
        }
        return top.sorted { $0.totalMax < $1.totalMax }
    }

    var body: some View {
        let allBrands = timelineProfiles
        if !allBrands.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    headerRow
                    clockRuler
                    ForEach(visibleBrands) { form in
                        brandRow(form)
                    }
                    legendRow(totalCount: allBrands.count)

                    if let brandFood = foodEffects.first(where: { $0.product != nil }) {
                        FoodShiftInlineBadge(food: brandFood, accent: accent)
                    }
                }
            } footer: {
                Text(
                    "Dose ranges stay the same as the base substance. Only the duration curve changes.",
                    comment: "Branded formulations: clarifies the dose ladder is unaffected",
                )
            }
        }
    }

    private var headerRow: some View {
        HStack {
            Text("Brand Release Timelines")
                .sectionLabel()
            Spacer()
            Text(verbatim: String(localized: "\("0")–\(String(Int(maxHours)))h", comment: "Compact duration range in hours"))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.secondaryLabel)
        }
    }

    private var clockRuler: some View {
        HStack(spacing: Spacing.sm) {
            Text("Tap a brand")
                .scaledSystemFont(size: 10, weight: .medium, relativeTo: .caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .frame(width: 112, alignment: .leading)
            HStack {
                Text("\(0)h")
                Spacer()
                Text("\(Int(maxHours / 2))h")
                Spacer()
                Text("\(Int(maxHours))h")
            }
            .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryLabel)
            Text("Total")
                .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: 56, alignment: .trailing)
        }
        .accessibilityHidden(true)
    }

    private func brandRow(_ form: FormulationTimelineProfile) -> some View {
        let isSelected = selection == form.name
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                selection = isSelected ? nil : form.name
            }
        } label: {
            HStack(spacing: Spacing.sm) {
                Text(verbatim: form.name)
                    .font(.caption.weight(isSelected ? .bold : .semibold))
                    .foregroundStyle(isSelected ? Theme.accent : Color.primary)
                    .frame(width: 112, alignment: .leading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)

                GanttReleaseBar(
                    startFrac: min(0.45, (form.onsetMin / 60.0) / maxHours),
                    endFrac: min(1.0, (form.totalMax / 60.0) / maxHours),
                    irSplit: form.irFraction ?? (form.isExtendedRelease ? 0.25 : 1.0),
                    accent: isSelected ? Theme.accent : accent,
                )
                .frame(height: 12)

                Text(verbatim: form.durationHoursRangeText)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? Theme.accent : Theme.secondaryLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: 56, alignment: .trailing)
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(form.name), \(form.durationHoursRangeText)"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func legendRow(totalCount: Int) -> some View {
        HStack(spacing: Spacing.lg) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(accent)
                    .frame(width: 10, height: 6)
                    .accessibilityHidden(true)
                Text("Initial kick")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(accent.opacity(0.32))
                    .frame(width: 10, height: 6)
                    .accessibilityHidden(true)
                Text("Extended tail")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Spacer()
            if totalCount > 5 {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { showAllBrands.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        if showAllBrands {
                            Text("Show fewer")
                                .font(.caption2.weight(.semibold))
                        } else {
                            Text("All \(totalCount)")
                                .font(.caption2.weight(.semibold))
                        }
                        Image(systemName: showAllBrands ? "chevron.up" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct GanttReleaseBar: View {
    let startFrac: Double
    let endFrac: Double
    let irSplit: Double
    let accent: Color

    var body: some View {
        ZStack {
            Capsule()
                .fill(Color.primary.opacity(Theme.Opacity.tint))
                .padding(.vertical, 1)
            GanttSpanShape(startFrac: startFrac, endFrac: endFrac, irSplit: irSplit, segment: .initialKick)
                .fill(accent)
            if irSplit < 0.95 {
                GanttSpanShape(startFrac: startFrac, endFrac: endFrac, irSplit: irSplit, segment: .extendedTail)
                    .fill(accent.opacity(0.32))
            }
        }
    }
}

/// Pure `Shape` span bar so `BrandedFormulationsSection` draws without `Canvas` /
/// `GeometryReader` inside a `List`, avoiding mid-scroll remeasurement catches on Android.
private nonisolated struct GanttSpanShape: Shape {
    enum Segment {
        case initialKick
        case extendedTail
    }

    let startFrac: Double
    let endFrac: Double
    let irSplit: Double
    let segment: Segment

    func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        guard width > 0, height > 2 else { return Path() }

        let x0 = CGFloat(startFrac) * width
        let spanW = max(10, CGFloat(endFrac - startFrac) * width)
        let irW = max(6, spanW * CGFloat(irSplit))

        switch segment {
        case .initialKick:
            let irRect = CGRect(x: x0, y: 1, width: min(irW, max(0, width - x0)), height: height - 2)
            return Path(roundedRect: irRect, cornerRadius: 3)
        case .extendedTail:
            let tailX = x0 + irW + 1.5
            let tailW = max(4, spanW - irW - 1.5)
            guard tailX < width, height > 4 else { return Path() }
            let tailRect = CGRect(x: tailX, y: 2, width: min(tailW, width - tailX), height: height - 4)
            return Path(roundedRect: tailRect, cornerRadius: 3)
        }
    }
}

/// Compact inline food-shift pill shown on Dose & Duration or Brand Release Timelines.
struct FoodShiftInlineBadge: View {
    let food: FoodShiftInsight
    let accent: Color

    private var metricsLine: String {
        var parts: [String] = []
        if let delay = food.delayMinutes, abs(delay) >= 10 {
            let mins = Int(delay.rounded())
            parts.append(
                mins > 0
                    ? String(localized: "+\(mins)m slower peak", comment: "Food effect delay")
                    : String(localized: "\(mins)m faster peak", comment: "Food effect speed-up"),
            )
        }
        if let auc = food.aucRatio, abs(auc - 1.0) >= 0.08 {
            let pct = Int(((auc - 1.0) * 100).rounded())
            parts.append(
                pct > 0
                    ? String(localized: "+\(pct)% absorbed", comment: "Food effect increased absorption")
                    : String(localized: "\(pct)% absorbed", comment: "Food effect decreased absorption"),
            )
        } else if let cmax = food.cmaxRatio, abs(cmax - 1.0) >= 0.12 {
            let pct = Int(((cmax - 1.0) * 100).rounded())
            parts.append(
                pct > 0
                    ? String(localized: "+\(pct)% peak level", comment: "Food effect higher Cmax")
                    : String(localized: "\(pct)% peak level", comment: "Food effect lower Cmax"),
            )
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let metrics = metricsLine
        if !metrics.isEmpty {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "fork.knife")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
                if let product = food.formattedProductName {
                    Text("\(product) with food", comment: "Food shift label for a specific brand")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.primary)
                } else {
                    Text("With food", comment: "Food shift label for base substance")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.primary)
                }
                Text("·")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
                Text(verbatim: metrics)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 7)
            .background(
                Color.platformTertiarySystemFill.opacity(0.6),
                in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous),
            )
            .accessibilityElement(children: .combine)
        }
    }
}
