import SwiftUI

/// Displays the Borbély Two-Process **Sleep Horizon** estimate for a modeled session:
/// earliest likely sleep onset, its 80% inter-individual range, delay relative to habitual
/// bedtime, and the autonomic–hedonic dissociation tail when wakefulness outlasts Feeling.
struct SleepHorizonCard: View {
    let estimate: SleepHorizon.BandedEstimate
    let startDate: Date

    private static let tint = Oklch(l: 0.64, c: 0.13, h: 255).displayP3.color

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Text(onsetLabel)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Spacer()
                    delayPill
                }

                Text("Typical range \(rangeLabel)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)

                if estimate.median.dissociationTailHours >= 2.0 {
                    let tail = DosePK.shortDuration(minutes: estimate.median.dissociationTailHours * 60)
                    Text("Wakefulness stays active about \(tail) after Mood settles.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if estimate.median.depressantSafetyFlag {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.cautionAccent)
                            .accessibilityHidden(true)
                        Text("Modeled respiratory load is elevated across overlapping sedatives or opioids.")
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, Spacing.xxs)
                }
            }
            .padding(.vertical, Spacing.xs)
            .listRowBackground(CardBackground())
            .accessibilityElement(children: .combine)
            #if !os(Android)
                if !EffectInsightsEntitlement.isUnlocked(.personalCalibration) {
                    EffectPersonalizationUpsellRow()
                        .listRowBackground(CardBackground())
                }
            #endif
        } header: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(Self.tint)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text("Sleep Horizon")
                    .sectionLabel()
                    .foregroundStyle(.primary)
            }
            .textCase(nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Sleep Horizon"))
            .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var delayPill: some View {
        let delay = estimate.delayP50Hours
        if delay >= 0.25 {
            let formatted = DosePK.shortDuration(minutes: delay * 60)
            Text("+\(formatted) later")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(delay >= 3.0 ? .cautionAccent : Self.tint)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.xxs)
                .background(
                    (delay >= 3.0 ? Color.cautionAccent : Self.tint).opacity(0.14),
                    in: skinChipShape(),
                )
        } else {
            Text("Near usual bedtime")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
        }
    }

    private var onsetLabel: String {
        Self.clockText(continuousHour: estimate.onsetP50ContinuousHour, startDate: startDate)
    }

    private var rangeLabel: String {
        let lo = Self.clockText(continuousHour: estimate.onsetP10ContinuousHour, startDate: startDate)
        let hi = Self.clockText(continuousHour: estimate.onsetP90ContinuousHour, startDate: startDate)
        return "\(lo)–\(hi)"
    }

    /// Format a continuous clock hour (e.g. 25.5 = 01:30 next morning) in the user's locale time format,
    /// capping past sunrise (30.0 = 06:00 next day) so censored slow-metabolizer tails never show noon.
    static func clockText(continuousHour: Double, startDate: Date, calendar: Calendar = .current) -> String {
        if continuousHour >= 30.0 {
            let morning = calendar.startOfDay(for: startDate).addingTimeInterval(30.0 * 3_600)
            return "\(morning.formatted(date: .omitted, time: .shortened))+"
        }
        let date = calendar.startOfDay(for: startDate).addingTimeInterval(continuousHour * 3_600)
        return date.formatted(date: .omitted, time: .shortened)
    }
}
