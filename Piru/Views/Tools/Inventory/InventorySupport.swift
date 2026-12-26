import SwiftUI

// MARK: - Stock status

/// The health of an item's stock. Drives color, which — per the HIG rule the
/// spec adopts — carries meaning *only* for Low/Out; a healthy supply reads
/// neutral.
enum StockStatus: String, CaseIterable, Identifiable {
    case ok
    case low
    case out

    var id: String {
        rawValue
    }

    /// Facet label. "In Stock" rather than "OK" — the filter reads as a
    /// statement about the item, not a grade.
    var displayName: LocalizedStringResource {
        switch self {
        case .ok: "In Stock"
        case .low: "Low"
        case .out: "Out"
        }
    }

    /// Glyph used in the filter menu, standing in for the checkmark while a
    /// status is unselected.
    var icon: String {
        switch self {
        case .ok: "checkmark.circle"
        case .low: "exclamationmark.circle"
        case .out: "xmark.circle"
        }
    }

    /// Attention order (out → low → ok), so chips and rows agree on ranking.
    var sortIndex: Int {
        switch self {
        case .out: 0
        case .low: 1
        case .ok: 2
        }
    }

    /// Number / label color. Neutral (`primary`) when healthy so color is
    /// reserved for the states that need attention.
    @MainActor var numberColor: Color {
        switch self {
        case .ok: .primary
        case .low: .cautionText
        case .out: .dangerText
        }
    }

    /// Supply-bar fill. Healthy stays neutral so color is reserved for the
    /// states that need attention.
    ///
    /// **This is the only tint the supply bar takes.** Never tint it with the
    /// substance's own color: the bar's job is remaining supply, and identity
    /// already has the row's color dot, which is where an L3 color belongs.
    @MainActor var barTint: Color {
        switch self {
        case .ok: Color.primary.opacity(0.35)
        case .low: .cautionAccent
        case .out: .dangerAccent
        }
    }
}

extension InventoryItem {
    /// Healthy / low / out, derived from the cached quantity and threshold.
    var stockStatus: StockStatus {
        if currentQuantity <= 0 { return .out }
        if let threshold = lowStockThreshold, threshold > 0, currentQuantity <= threshold { return .low }
        return .ok
    }

    /// A baseline is "set" only when it's a positive number; `nil` or `0` mean
    /// the supply bar is disabled.
    var hasBaseline: Bool {
        (baselineQuantity ?? 0) > 0
    }

    /// Fraction of the baseline currently on hand, clamped to `0...1`. `nil` when
    /// no baseline is set (no bar).
    var fillFraction: Double? {
        guard let baseline = baselineQuantity, baseline > 0 else { return nil }
        return min(1, max(0, currentQuantity / baseline))
    }

    /// Human-readable per-unit strength or solution concentration
    /// (`"10 mg"` for pills, `"40 mg/mL"` for solutions, `"2 mg/pump"` for pumps),
    /// or `nil` when unset.
    var strengthLabel: String? {
        guard let strength = unitStrengthMG, strength > 0 else { return nil }
        if DoseQuantity.volumeUnit(unit) != nil {
            return "\(strength.doseFormatted) mg/mL"
        }
        if InventoryMath.isCountUnit(unit) {
            return "\(strength.doseFormatted) mg"
        }
        return "\(strength.doseFormatted) mg/\(unit.unitDisplay(for: 1))"
    }

    /// The substance or form title without salt or strength suffixes — used for
    /// brand/generic subtitle matching (`DoseTitle.localBrandSubtitle`).
    @MainActor
    var baseDisplayTitle: String {
        isPlain
            ? SubstanceLibrary.lookup(substance)?.displayTitle ?? substance
            : DoseTitle.resolve(
                substance: substance, productName: InventoryItem.facet(productName),
                namesForm: InventoryItem.facet(isomer) != nil, isomer: InventoryItem.facet(isomer),
                releaseForm: nil, saltForm: saltForm, snapshot: displayNameSnapshot,
            )
    }

    /// Substance with its salt and strength inline, so variants and distinct
    /// strengths (e.g. `"Adderall · 10 mg"` vs `"Adderall · 20 mg"`, or
    /// `"Estradiol Valerate · 40 mg/mL"`) are immediately distinguishable.
    @MainActor
    var displayTitle: String {
        // Batch projection — this property is hit per row in body, per keystroke
        // in the inventory search filter, and inside sort comparators; the heavy
        // per-substance resolve here cost ~21 SQL per uncached name.
        var title = baseDisplayTitle
        // DoseTitle folds an injectable ester into the name already.
        if let salt = saltForm, !salt.isEmpty, isPlain || !title.localizedCaseInsensitiveContains(salt) {
            title = "\(title) · \(salt)"
        }
        if let strength = strengthLabel {
            title = "\(title) · \(strength)"
        }
        return title
    }
}

// MARK: - Run-out formatting (shared by detail + substance card)

/// The one-line supply summary shown under the amount. Always surfaces the
/// doses-left estimate when one can be made (explicit or reference dose), and
/// appends the run-out duration when the rolling-average guard passes:
///   "~24 doses · ~3 weeks left" / "~24 doses left" / "~3 weeks left".
/// Returns `nil` only when nothing can be estimated (off-library, no history).
@MainActor
func inventorySupplyLine(for item: InventoryItem, runOut: InventoryMath.RunOut?) -> String? {
    let doses = InventoryMath.dosesLeft(for: item)
    if let runOut {
        let humanized = inventoryHumanizeDays(runOut.daysLeft)
        if let doses {
            return String(localized: "~\(doses) doses · \(humanized) left")
        }
        return String(localized: "\(humanized) left")
    }
    if let doses {
        return String(localized: "~\(doses) doses left")
    }
    return nil
}

/// Humanize a days-left figure: `< 14` → days, `< 60` → weeks, else months.
func inventoryHumanizeDays(_ days: Double) -> String {
    if days < 14 {
        return String(localized: "~\(days.roundedForDisplay) days")
    } else if days < 60 {
        return String(localized: "~\((days / 7).roundedForDisplay) weeks")
    }
    return String(localized: "~\((days / 30).roundedForDisplay) months")
}

// MARK: - Supply bar

/// A thin status-tinted supply bar. Shown only when an item has a baseline.
struct InventorySupplyBar: View {
    let fraction: Double
    let tint: Color
    var thickness: CGFloat = 6
    /// The status the tint encodes, so the bar can carry that meaning without
    /// color when asked to. Optional because some callers only have a fraction.
    var status: StockStatus?

    /// Color is the *only* thing distinguishing a healthy bar from a low or
    /// empty one, which fails for anyone who cannot separate those hues. Apple's
    /// guidance is to add a non-color signal when color carries meaning; this
    /// is that signal, gated on the setting so it costs nothing for everyone
    /// else.
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(Theme.Opacity.hairline))
                Capsule()
                    .fill(tint)
                    .frame(width: max(3, geo.size.width * fraction))
                if differentiateWithoutColor, let status, status != .ok {
                    // A hatched overlay on the filled portion: same information,
                    // carried by texture instead of hue.
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.55), lineWidth: 1)
                        .frame(width: max(3, geo.size.width * fraction))
                }
            }
        }
        .frame(height: thickness)
        .accessibilityHidden(true)
    }
}

// MARK: - Amount stepper

/// A "nice" step increment ≈10% of the current value, snapped to a 1 / 2.5 / 5 ×
/// 10ᵏ series — the same heuristic the quick-log dose stepper uses
/// (`DoseTray.niceStep`), so a 200,000 IU stock nudges by 25,000 while a 5 g bag
/// nudges by 0.5. Discrete count units (`pens`, `tabs`, `caps`, `drops`,
/// `pumps`, `packs`) always step by whole `1` increments.
enum InventoryStep {
    static func nice(for value: Double) -> Double {
        let basis = max(abs(value), 1)
        let raw = basis / 10
        let magnitude = pow(10, floor(log10(raw)))
        let normalized = raw / magnitude
        let snapped: Double = normalized < 1.75 ? 1 : normalized < 3.75 ? 2.5 : normalized < 7.5 ? 5 : 10
        return snapped * magnitude
    }

    static func step(
        for value: Double,
        unit: String,
        stepBasis: Double? = nil,
        fixedStep: Double? = nil,
    ) -> Double {
        if let fixedStep, fixedStep > 0 { return fixedStep }
        if InventoryMath.isWholeCountUnit(unit) { return 1 }
        if let stepBasis, stepBasis > 0 { return nice(for: stepBasis) }
        return nice(for: value)
    }
}

/// The amount widths of a group of labeled ``InventoryStepperRow``s, so the
/// group can size every amount to the widest one. Owned by the form that lays
/// the rows out, one per group.
@Observable
@MainActor
final class StepperColumn {
    private var widths: [String: CGFloat] = [:]

    /// The widest amount in the group; `0` until a row has been measured.
    var width: CGFloat {
        widths.values.max() ?? 0
    }

    func report(_ width: CGFloat, for row: String) {
        if widths[row] != width { widths[row] = width }
    }
}

/// The amount editor used across the inventory forms, styled to match the
/// quick-log dose stepper: two neutral circular step buttons flanking a centered
/// capsule field with a trailing unit. The value is a real text field, so people
/// can nudge with `±` or type an exact figure. When `unitChoices` is supplied the
/// unit becomes a trailing menu (the add form, where the unit isn't yet fixed);
/// otherwise it's plain text.
struct InventoryStepperRow: View {
    @Binding var value: Double
    let unit: String
    /// What quantity this stepper edits, used for the visible row label and
    /// the numeric field's VoiceOver label.
    let label: LocalizedStringResource
    /// A fixed dose-anchored increment basis (the substance's reference dose) so
    /// caffeine nudges in ~5 mg regardless of the current value; falls back to a
    /// value-relative step for off-library substances or a still-empty field.
    var stepBasis: Double?
    /// An exact step size overriding ``stepBasis`` and relative snapping (e.g.
    /// `1` when stepping pack counts).
    var fixedStep: Double?
    var unitChoices: [String]?
    var onUnitChange: ((String) -> Void)?
    /// Open with the keyboard up on the amount — for a form that arrived with
    /// everything but the number filled in.
    var focusOnAppear = false
    /// Print `label` at the leading edge with the stepper trailing, for a group
    /// of several steppers in one card. At sizes where the pair can't share a
    /// line, the label sits above the stepper.
    var showsLabel = false
    /// The group this labeled row belongs to: every row's amount takes the
    /// widest amount's width, so the − and + buttons stand in two columns.
    var column: StepperColumn?
    /// Stable prefix for child control accessibility identifiers (`<prefix>.decrease`,
    /// `<prefix>.field`, `<prefix>.unit`, `<prefix>.increase`).
    var accessibilityIDPrefix: String?

    @Environment(\.locale) private var locale
    @State private var stepTick = 0
    @State private var editText = ""
    @FocusState private var focused: Bool

    private var step: Double {
        InventoryStep.step(for: value, unit: unit, stepBasis: stepBasis, fixedStep: fixedStep)
    }

    private var idPrefix: String {
        if let accessibilityIDPrefix, !accessibilityIDPrefix.isEmpty {
            return accessibilityIDPrefix
        }
        let slug = label.key
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "stepper.\(slug.isEmpty ? "amount" : slug)"
    }

    var body: some View {
        content
            .phaseAnimator([1.0, 1.03], trigger: stepTick) { content, scale in
                content.scaleEffect(scale)
            } animation: { _ in
                .snappy(duration: 0.15)
            }
            .sensoryFeedback(.increase, trigger: stepTick)
            .padding(.vertical, Spacing.xs)
            .onAppear {
                editText = Self.editString(for: value, locale: locale)
                if focusOnAppear { focused = true }
            }
            .onChange(of: editText) { _, newText in
                if let parsed = Self.parseAmount(newText, locale: locale), abs(parsed - value) > 1e-12 {
                    value = parsed
                }
            }
            .onChange(of: value) { _, newValue in
                let parsed = Self.parseAmount(editText, locale: locale)
                if !focused || parsed == nil || abs((parsed ?? -1) - newValue) > 1e-9 {
                    editText = Self.editString(for: newValue, locale: locale)
                }
            }
            .onChange(of: focused) { _, _ in
                editText = Self.editString(for: value, locale: locale)
            }
    }

    @ViewBuilder
    private var content: some View {
        if showsLabel {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.md) {
                    labelText
                    Spacer(minLength: Spacing.md)
                    stepper(amountFills: false)
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    labelText
                    stepper(amountFills: true)
                }
            }
        } else {
            stepper(amountFills: true)
        }
    }

    private var labelText: some View {
        Text(label)
            .lineLimit(1)
            .fixedSize()
    }

    /// The two step buttons around the amount. `amountFills` spreads them to
    /// the row's edges; otherwise the cluster hugs the amount.
    private func stepper(amountFills: Bool) -> some View {
        HStack(spacing: amountFills ? Spacing.xl : Spacing.md) {
            stepButton(systemImage: "minus") {
                bump(to: max(0, value - step))
            }
            if amountFills {
                amountField(fills: true)
            } else {
                amountField(fills: false)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { column?.report($0, for: label.key) }
                    .frame(minWidth: column?.width)
            }
            stepButton(systemImage: "plus") {
                bump(to: value + step)
            }
        }
    }

    /// The number and its unit share a baseline so "50,000 mg" reads as one
    /// figure; the pair is centered between the step buttons.
    ///
    /// At rest, a visible `Text` renders the formatted figure in the skin's
    /// display face so `UITextField` never clips proportional faces (such as
    /// Fredoka) or drops the custom font when unfocused. The overlaid `TextField`
    /// keeps full opacity with clear foreground while unfocused so VoiceOver and
    /// UI automation always see and tap the real text field directly.
    private func amountField(fills: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            ZStack(alignment: .trailing) {
                Text(verbatim: amountDisplayText)
                    .font(.piru(.title2, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .opacity(focused ? 0 : 1)
                    .accessibilityHidden(true)
                if focused {
                    let sizing = amountSizingText(fills: fills)
                    Text(verbatim: sizing)
                        .font(.piru(.title2, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .hidden()
                        .accessibilityHidden(true)
                    Text(verbatim: sizing)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .hidden()
                        .accessibilityHidden(true)
                }
            }
            .frame(minWidth: 44, minHeight: 38, alignment: .trailing)
            .overlay(alignment: .trailing) {
                TextField(text: $editText, prompt: focused ? Text(verbatim: "0") : Text(verbatim: "")) {
                    Text(label)
                }
                .decimalKeyboard()
                .multilineTextAlignment(.trailing)
                .font(.piru(.title2, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(focused ? Color.primary : Color.clear)
                .tint(focused ? Theme.accent : Color.clear)
                .focused($focused)
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(verbatim: "\(amountDisplayText) \(displayUnit)"))
                .accessibilityIdentifier("\(idPrefix).field")
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            unitView
        }
        .frame(maxWidth: fills ? .infinity : nil)
        .frame(minHeight: 38)
    }

    private var amountDisplayText: String {
        value.formatted(.number.locale(locale))
    }

    /// Format `value` as an ungrouped editing string (`0` → `""` so typing
    /// replaces the `"0"` placeholder instead of prefixing a zero).
    static func editString(for value: Double, locale: Locale = .current) -> String {
        guard value.isFinite, value > 0 else { return "" }
        return value.formatted(
            .number
                .locale(locale)
                .grouping(.never)
                .precision(.fractionLength(0 ... 6)),
        )
    }

    /// Parse live numeric text while typing, accepting locale decimal/grouping
    /// separators and in-progress trailing decimal points (e.g. `"2."` → `2`)
    /// so `$value` updates immediately on every keystroke across iOS, macOS,
    /// and Android.
    static func parseAmount(_ raw: String, locale: Locale = .current) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        var cleaned = trimmed.filter { !$0.isWhitespace && $0 != "\u{00A0}" && $0 != "\u{202F}" && $0 != "_" }
        if cleaned == "." || cleaned == "," { return 0 }
        if cleaned.hasSuffix(".") || cleaned.hasSuffix(",") {
            cleaned.removeLast()
            if cleaned.isEmpty { return 0 }
        }
        let decimalSep = locale.decimalSeparator ?? "."
        let hasDot = cleaned.contains(".")
        let hasComma = cleaned.contains(",")
        let normalized: String
        if hasDot, hasComma {
            let lastDot = cleaned.lastIndex(of: ".")!
            let lastComma = cleaned.lastIndex(of: ",")!
            if lastComma > lastDot {
                normalized = cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                normalized = cleaned.replacingOccurrences(of: ",", with: "")
            }
        } else if hasComma {
            let parts = cleaned.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count == 2, decimalSep == "," || parts[1].count != 3 {
                normalized = cleaned.replacingOccurrences(of: ",", with: ".")
            } else {
                normalized = cleaned.replacingOccurrences(of: ",", with: "")
            }
        } else if hasDot {
            let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
            if parts.count == 2, decimalSep == "." || parts[1].count != 3 {
                normalized = cleaned
            } else {
                normalized = cleaned.replacingOccurrences(of: ".", with: "")
            }
        } else {
            normalized = cleaned
        }
        guard let parsed = Double(normalized), parsed.isFinite, parsed >= 0 else { return nil }
        return parsed
    }

    /// The widest string the amount field must hold while typing: the formatted
    /// amount plus one digit of slack before the binding updates (and at least
    /// four digits when the field spans a full row, so typing into an empty
    /// weight field never clips before commit).
    private func amountSizingText(fills: Bool) -> String {
        let longer = editText.count > amountDisplayText.count ? editText : amountDisplayText
        let base = longer + "0"
        if fills, base.count < 4 { return "0000" }
        return base
    }

    @ViewBuilder
    private var unitView: some View {
        if let unitChoices, let onUnitChange {
            Menu {
                ForEach(unitChoices, id: \.self) { choice in
                    Button {
                        onUnitChange(choice)
                    } label: {
                        if choice == unit {
                            Label(choice.unitChoiceLabel, systemImage: "checkmark")
                        } else {
                            Text(choice.unitChoiceLabel)
                        }
                    }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                    Text(displayUnit)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.horizontal, Spacing.xs)
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Unit"))
            .accessibilityValue(Text(verbatim: displayUnit))
            .accessibilityIdentifier("\(idPrefix).unit")
        } else {
            Text(displayUnit)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
        }
    }

    /// The unit beside the amount: "1 tab", "2 tabs". The menu's choices
    /// and the comparison against them keep the stored unit.
    private var displayUnit: String {
        unit.unitDisplay(for: value)
    }

    private func stepButton(systemImage: String, action: @escaping () -> Void) -> some View {
        let isDecrease = systemImage == "minus"
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 38, height: 38)
                .background(Color.platformSecondarySystemFill, in: Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isDecrease ? Text("Decrease") : Text("Increase"))
        .accessibilityIdentifier("\(idPrefix).\(isDecrease ? "decrease" : "increase")")
    }

    private func bump(to newValue: Double) {
        stepTick += 1
        // Snap to the step grid so repeated taps stay on round numbers.
        value = (newValue / step).rounded() * step
    }
}
