import SwiftUI
import WatchKit

/// The alcohol-by-drink flow — the originating "log a drink as you order it" use case. Pick a
/// preset (Beer/Wine/Shot/Pint), then adjust its volume on the Crown and log. The watch shows a
/// live estimate in grams and standard drinks (UK units in the UK); the phone recomputes the canonical stored grams.
struct DrinkLogView: View {
    let item: QuickLogManifestItem

    @Environment(WatchSyncCoordinator.self) private var sync

    var body: some View {
        List {
            if offersTablet {
                NavigationLink {
                    AmountLogView(item: item.withoutDrink)
                } label: {
                    HStack(spacing: 10) {
                        Text(verbatim: "💊")
                        Text("Tablet").font(.headline)
                    }
                }
            }
            ForEach(presets) { preset in
                NavigationLink {
                    DrinkVolumeView(item: item, preset: preset)
                } label: {
                    HStack(spacing: 10) {
                        Text(preset.emoji)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.name).font(.headline)
                            Text(presetDetail(preset))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(item.displayName ?? item.substance)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if presets.isEmpty {
                ContentUnavailableView("No Drink Presets", systemImage: "wineglass")
            }
        }
    }

    /// Caffeine is as often a tablet as a cup; alcohol has no such form.
    private var offersTablet: Bool {
        presets.contains { $0.isMassPerVolume == true }
    }

    private var presets: [ManifestDrinkPreset] {
        sync.manifest?.presets(forSubstance: item.substance) ?? []
    }

    private func presetDetail(_ preset: ManifestDrinkPreset) -> String {
        let vol = "\(WatchDoseFormat.amount(preset.volumeML)) mL"
        if preset.isMassPerVolume == true {
            let unit = preset.canonicalUnit ?? item.unit
            return "\(vol) · \(ByVolumeDosing.formatTrimmed(preset.defaultABV)) \(unit)/mL"
        }
        return "\(vol) · \(WatchDoseFormat.amount(preset.defaultABV))%"
    }
}

/// Volume + ABV adjust for one preset, with a live readout, then log.
struct DrinkVolumeView: View {
    let item: QuickLogManifestItem
    let preset: ManifestDrinkPreset

    @Environment(WatchSyncCoordinator.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var volumeML: Double = 0
    @State private var volumeCrown: Double = 0
    @State private var abv: Double = 0
    @FocusState private var volumeFocused: Bool
    /// Shows the "Logged" confirmation, then returns to the grid.
    @State private var confirming = false

    /// Volume nudge, matching the dock's 10 mL increment.
    private static let volumeStepML = 10.0

    var body: some View {
        VStack(spacing: 4) {
            Text("\(preset.emoji) \(preset.name)")
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)

            Text("\(WatchDoseFormat.amount(volumeML)) mL")
                .font(.system(.title, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .animation(.snappy, value: volumeML)
                // VoiceOver takes the Crown, so the volume steps by swipe as
                // well, by the same 10 mL the Crown uses.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Volume")
                .accessibilityValue("\(WatchDoseFormat.amount(volumeML)) mL")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: stepVolume(by: 1)
                    case .decrement: stepVolume(by: -1)
                    @unknown default: break
                    }
                }

            abvStepper

            if isMassPerVolume {
                Text("≈ \(WatchDoseFormat.amount(canonicalAmount)) \(canonicalUnit)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                alcoholEstimate
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button(action: log) {
                Label("Log", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            // 5.2:1 under the white label; the default gray fill is 3.95:1.
            .tint(.logButton)
            .padding(.top, 2)
        }
        .focusable()
        .digitalCrownRotation(
            $volumeCrown,
            // Anchor the detent grid to the preset's residue so its haptic clicks
            // land exactly on the 10 mL snap steps (355 / 365 / 345, not offset
            // 350 / 360). `.high` sensitivity keeps a normal turn moving through
            // steps — over this wide range `.low` barely moved and stuck at 355.
            from: preset.volumeML.truncatingRemainder(dividingBy: Self.volumeStepML),
            through: 2_000,
            by: Self.volumeStepML,
            sensitivity: .high,
            isContinuous: false,
            isHapticFeedbackEnabled: true,
        )
        .focused($volumeFocused)
        .defaultFocus($volumeFocused, true)
        .onChange(of: volumeCrown) { _, raw in
            // Snap to 10 mL steps anchored to the preset volume.
            let steps = ((raw - preset.volumeML) / Self.volumeStepML).rounded()
            volumeML = max(0, preset.volumeML + steps * Self.volumeStepML)
        }
        .onAppear {
            volumeML = preset.volumeML
            abv = preset.defaultABV
            volumeCrown = preset.volumeML
        }
        .overlay { if confirming { LoggedOverlay().transition(.opacity) } }
        .animation(.snappy, value: confirming)
        .task(id: confirming) {
            guard confirming else { return }
            try? await Task.sleep(for: .seconds(0.85))
            dismiss()
        }
        .navigationTitle("Volume")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var isMassPerVolume: Bool {
        preset.isMassPerVolume == true
    }

    private var canonicalUnit: String {
        preset.canonicalUnit ?? item.unit
    }

    private var abvStepper: some View {
        let step = isMassPerVolume ? 0.1 : 0.5
        let minValue = isMassPerVolume ? 0.05 : 0.5
        let maxValue = isMassPerVolume ? 10.0 : 80.0
        return HStack(spacing: 8) {
            // Tapping a stepper moves focus to it; hand focus back so the Crown keeps
            // driving the volume.
            Button {
                abv = max(minValue, ((abv - step) * 100).rounded() / 100)
                volumeFocused = true
            } label: { Image(systemName: "minus") }
                .accessibilityLabel(isMassPerVolume ? "Decrease concentration" : "Decrease ABV")
            if isMassPerVolume {
                Text("\(ByVolumeDosing.formatTrimmed(abv)) \(canonicalUnit)/mL")
                    .font(.caption)
                    .monospacedDigit()
            } else {
                Text("\(WatchDoseFormat.amount(abv))% ABV")
                    .font(.caption)
                    .monospacedDigit()
            }
            Button {
                abv = min(maxValue, ((abv + step) * 100).rounded() / 100)
                volumeFocused = true
            } label: { Image(systemName: "plus") }
                .accessibilityLabel(isMassPerVolume ? "Increase concentration" : "Increase ABV")
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }

    private var canonicalAmount: Double {
        if isMassPerVolume {
            return ByVolumeDosing.mass(volumeML: volumeML, concentrationPerML: abv)
        }
        return ByVolumeDosing.grams(volumeML: volumeML, abv: abv)
    }

    private var alcoholEstimate: Text {
        let measure = AlcoholMeasure.current
        let count = measure.count(ethanolGrams: canonicalAmount)
        return switch measure {
        case .usStandardDrink:
            Text("≈ \(WatchDoseFormat.amount(canonicalAmount)) g · ≈ \(WatchDoseFormat.amount(count)) drinks")
        case .ukUnit:
            // Always one decimal: a 25 mL single at 40% is exactly one, and "1 units" misreads.
            Text(
                "≈ \(WatchDoseFormat.amount(canonicalAmount)) g · ≈ \(count, format: .number.precision(.fractionLength(1))) units",
                comment: "Grams of ethanol, then UK units of alcohol, 10 mL of ethanol each",
            )
        }
    }

    /// Moves the volume one Crown step and the Crown with it, so a later turn
    /// continues from the new value.
    private func stepVolume(by steps: Double) {
        volumeML = max(0, volumeML + steps * Self.volumeStepML)
        volumeCrown = volumeML
    }

    private func log() {
        let payload = item.makePayload(
            id: UUID(),
            amount: canonicalAmount,
            timestamp: Date(),
            volumeML: volumeML,
            abv: abv,
            drinkName: preset.name,
            emoji: preset.emoji,
        )
        guard sync.log(payload) else { dismiss(); return }
        WKInterfaceDevice.current().play(.success)
        confirming = true
    }
}
