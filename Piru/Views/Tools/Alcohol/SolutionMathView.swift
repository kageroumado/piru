import SwiftUI

struct SolutionMathView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case solventNeeded = "Solvent Needed"
        case concentration = "Concentration"
        var id: String {
            rawValue
        }

        var displayName: LocalizedStringResource {
            switch self {
            case .solventNeeded: "Solvent Needed"
            case .concentration: "Concentration"
            }
        }
    }

    @State private var mode: Mode = .solventNeeded

    // Shared inputs (reused across modes)
    @State private var substanceAmount = ""
    @State private var solventVolume = ""
    @State private var concentrationValue = ""

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { m in
                        Text(m.displayName)
                            .tag(m)
                            // Stable per-segment identifier — a `.segmented` Picker otherwise exposes no
                            // addressable label for its options to UI automation.
                            .accessibilityIdentifier("volumetric-mode-\(m.rawValue)")
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("volumetric-mode-picker")

                inputCard
                resultCard
                safetyCard
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .skinBackdrop()
    }

    // MARK: - Inputs

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch mode {
            case .solventNeeded:
                numericField("Desired Concentration", value: $concentrationValue, unit: "mg/mL")
                numericField("Substance Amount", value: $substanceAmount, unit: "mg")
            case .concentration:
                numericField("Substance Amount", value: $substanceAmount, unit: "mg")
                numericField("Solvent Volume", value: $solventVolume, unit: "mL")
            }
        }
        .padding()
        .themeCard()
    }

    private func numericField(_ label: LocalizedStringResource, value: Binding<String>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(label)
                .captionSecondary()
            HStack(spacing: 0) {
                TextField("0", text: value)
                    .decimalKeyboard()
                    .padding(.horizontal, Spacing.xl)
                    .padding(.vertical, Spacing.lg)

                Text(unit)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.trailing, Spacing.xl)
            }
            .background(Theme.inputBackground, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.CornerRadius.inner)
                    .strokeBorder(Theme.secondaryLabel.opacity(0.22), lineWidth: 1),
            )
        }
    }

    // MARK: - Result

    private var result: Double? {
        switch mode {
        case .solventNeeded:
            guard let conc = Double(concentrationValue), conc > 0,
                  let amount = Double(substanceAmount), amount > 0 else { return nil }
            return amount / conc

        case .concentration:
            guard let amount = Double(substanceAmount), amount > 0,
                  let volume = Double(solventVolume), volume > 0 else { return nil }
            return amount / volume
        }
    }

    private var resultLabel: LocalizedStringResource {
        switch mode {
        case .solventNeeded: "Solvent Needed"
        case .concentration: "Concentration"
        }
    }

    private var resultUnit: String {
        switch mode {
        case .solventNeeded: "mL"
        case .concentration: "mg/mL"
        }
    }

    private var resultCard: some View {
        VStack(spacing: Spacing.md) {
            Text(resultLabel)
                .captionSecondary()

            if let result {
                let formatted = result.truncatingRemainder(dividingBy: 1) == 0
                    ? result.formatted(.number.precision(.fractionLength(0)).grouping(.never))
                    : result.formatted(.number.precision(.significantDigits(1 ... 4)).grouping(.never))

                Text("\(formatted) \(resultUnit)")
                    .font(.piru(.title, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .contentTransition(.numericText())
                    .animation(.default, value: result)

                Button {
                    PlatformPasteboard.copy(formatted)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
            } else {
                Text("—")
                    .font(.piru(.title, weight: .bold))
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .themeCard()
    }

    // MARK: - Safety

    private var safetyCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Label("Safety", systemImage: "exclamationmark.triangle")
                .sectionLabel()
                .foregroundStyle(.cautionText)

            VStack(alignment: .leading, spacing: Spacing.sm) {
                safetyPoint("Always label solutions with substance name and concentration.")
                safetyPoint("Check the arithmetic independently.")
                safetyPoint("Use a milligram scale and graduated cylinder for accuracy.")
                safetyPoint("Store solutions in clearly marked, child-proof containers.")
            }
        }
        .padding()
        .themeCard()
    }

    private func safetyPoint(_ text: LocalizedStringResource) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Circle()
                .fill(Theme.secondaryLabel)
                .frame(width: 4, height: 4)
                .padding(.top, Spacing.sm)
            Text(text)
                .captionSecondary()
        }
    }
}
