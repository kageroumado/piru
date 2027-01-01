import SwiftUI

// MARK: - In-dock search results

/// One in-dock search hit: a recent card, a library substance, a custom one,
/// or a combination product.
enum QuickLogSearchResult: Identifiable {
    case recent(SubstanceCard)
    /// A library hit, carrying the alias the query matched — so a search for
    /// "Concerta" can say so instead of silently resolving to "Methylphenidate".
    case library(SubstanceMatch)
    case custom(Substance)
    /// A combination product (co-codamol): its own case because picking it
    /// stages one dose per component, not a single substance.
    case combination(CustomSubstanceEntry)
    /// Something people name by what it is ("vape", "joint"), staged by the
    /// piece or by level.
    case everyday(EverydayDose, Substance)
    /// A drink people name by what it is ("coffee", "beer"), staged as that
    /// drink of the substance it holds.
    case drink(DrinkDose, Substance)

    var id: String {
        switch self {
        case let .recent(card): "recent|\(card.id)"
        case let .library(match): "library|\(match.substance.name.lowercased())"
        case let .custom(substance): "custom|\(substance.name.lowercased())"
        case let .combination(entry): "combination|\(entry.id.uuidString)"
        case let .everyday(dose, _): "everyday|\(dose.id)"
        case let .drink(drink, _): "drink|\(drink.id)"
        }
    }
}

/// Everything the tray needs to stage one hit — assembled by the row on tap.
struct QuickLogStagePayload {
    let substance: String
    let route: RouteOfAdministration
    let unit: String
    let amount: Double
    let tint: P3Color?
    let librarySubstance: Substance?
    /// The name the user actually named this dose by — the catalog alias their
    /// query matched ("Concerta", "Vyvanse"). `nil` when they searched the
    /// canonical name, so nothing is asserted that they didn't say.
    ///
    /// Never a lookup key: `substance` stays canonical and every resolve keeps
    /// going through it.
    var productName: String?
    /// The injectable ester the search matched ("Valerate"), for a dose staged from
    /// an ester alias ("Estradiol Valerate"). Stored on `saltForm`, not `productName`
    /// — the ester is a form facet, not a brand. `nil` everywhere else.
    var saltForm: String?
    /// By-volume drink metadata carried from a recent's chip, so a re-logged
    /// drink re-stages exactly (name, strength, volume — chip parity) instead
    /// of opening a blank drink draft. `nil` everywhere else.
    var volumeML: Double?
    var abv: Double?
    var drinkName: String?
    var emoji: String?
}

/// The list of search hits beneath the dock's pinned field. Pure
/// presentation: the parent computes the ranked `results` and supplies the
/// staging/create actions; this view owns the row layout.
///
/// Every row is one big Add button: a tap stages the dose with its recent /
/// reference defaults, then ends the search (the dock settles onto medium with
/// the new row's editor open — see ``DockMiddleContent/onDidStage``). Doses
/// that still need input (by-volume drinks, substances with no known dose)
/// stage as a draft, which opens the full editor in the tray. There is no
/// inline mini-editor: the staged card's editor is the one editing surface.
struct QuickLogSearchResults: View {
    let results: [QuickLogSearchResult]
    /// ``QuickLogContentModel/myMedIdentities``, for the "My Med" badge.
    let myMeds: Set<String>
    /// Stage a complete dose.
    let onAdd: (QuickLogStagePayload) -> Void
    /// Stage a draft that opens the full editor in the tray.
    let onAddDraft: (QuickLogStagePayload) -> Void
    /// `nil` hides the trailing "Create custom substance" row — the
    /// suggestions surfaces (recents, category browse) reuse these rows
    /// without the create CTA.
    let onCreateCustom: (() -> Void)?
    /// Stage every component of a combination product. Only the search
    /// surface lists combinations, so the suggestion surfaces leave it `nil`.
    var onAddCombination: ((CustomSubstanceEntry) -> Void)?

    @State private var customSubstanceStore = CustomSubstanceStore.shared
    @State private var tips = ContextualTipStore.shared

    /// One fixed height for every result row — content varies (a substance may
    /// lack a dose band), the rhythm must not. Scaled so two lines still fit
    /// at accessibility text sizes.
    @ScaledMetric(relativeTo: .body) private var resultRowHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var createRowHeight: CGFloat = 48

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                if index > 0 {
                    Divider().padding(.leading, Spacing.xxl)
                }
                row(result)
            }
            if let onCreateCustom {
                if results.isEmpty, tips.shouldShowCustomSubstances(customCount: 0, emptySearchQueryLength: 2) {
                    ContextualTipBanner(
                        tip: .customSubstances,
                        onDismiss: { tips.dismiss(.customSubstances) },
                    )
                    .padding(.horizontal, Spacing.xxl)
                    .padding(.vertical, Spacing.sm)
                    Divider().padding(.leading, Spacing.xxl)
                } else if !results.isEmpty {
                    Divider().padding(.leading, Spacing.xxl)
                }
                createCustomRow(onCreateCustom)
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ result: QuickLogSearchResult) -> some View {
        switch result {
        case let .recent(card):
            let title = card.title ?? customSubstanceStore.displayName(for: card.substanceName)
            resultRow(
                result: result,
                name: title,
                badge: medBadge(uid: card.substanceUID, name: card.substanceName),
                tint: card.tint?.color ?? .gray,
                detail: card.routes.first?.librarySubstance.flatMap { Self.substanceDetail($0, displayedTitle: title) }
                    ?? card.routes.first.map { String(localized: $0.route.localizedName) },
            )
        case let .library(match):
            resultRow(
                result: result,
                name: match.displayName,
                badge: medBadge(uid: match.substance.substanceUID, name: match.substance.name),
                tint: match.substance.category.color,
                detail: Self.libraryDetail(match),
            )
        case let .custom(substance):
            resultRow(
                result: result,
                name: substance.name,
                badge: medBadge(uid: nil, name: substance.name) ?? String(localized: "Custom"),
                tint: substance.category.color,
                detail: Self.substanceDetail(substance),
            )
        case let .combination(entry):
            resultRow(
                result: result,
                name: entry.resolvedDisplayName,
                badge: String(localized: "Combination"),
                tint: entry.category.color,
                detail: entry.componentsListing,
            )
        case let .everyday(dose, substance):
            resultRow(
                result: result,
                name: String(localized: dose.form.title),
                badge: nil,
                tint: substance.category.color,
                detail: substance.displayTitle,
            )
        case let .drink(drink, substance):
            resultRow(
                result: result,
                name: "\(drink.preset.kind.emoji) \(String(localized: drink.preset.name))",
                badge: nil,
                tint: substance.category.color,
                detail: Self.drinkDetail(drink.preset, of: substance),
            )
        }
    }

    /// "Caffeine · 96 mg" for a coffee, "Alcohol · 330 mL · 5%" for a beer:
    /// what the drink holds, the way each is usually counted.
    static func drinkDetail(_ preset: DrinkPreset, of substance: Substance) -> String {
        guard let capability = substance.byVolumeDosing else { return substance.displayTitle }
        let volumeML = preset.volume.converted(to: .milliliters).value
        if capability.isMassPerVolume {
            let amount = capability.canonicalAmount(volumeML: volumeML, strength: preset.defaultABV)
            return "\(substance.displayTitle) · \(amount.doseFormatted) \(capability.canonicalUnit)"
        }
        let volume = preset.volume.converted(to: ByVolumeDefaults.preferredVolumeUnit).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0 ... 1))),
        )
        return "\(substance.displayTitle) · \(volume) · \(ByVolumeDosing.formatTrimmed(preset.defaultABV))%"
    }

    /// "My Med" for a substance on the My Meds list. A catalog hit off the list
    /// carries no badge: only what is the user's own is marked.
    private func medBadge(uid: String?, name: String) -> String? {
        let isMyMed = uid.map(myMeds.contains) == true || myMeds.contains(name.lowercased())
        return isMyMed ? String(localized: "My Med") : nil
    }

    /// "Psychedelic · Common 75–150 µg" — class plus the default route's
    /// common-dose band, or "Depressant · By glass or g" for alcohol.
    ///
    /// When the query named an alias, the identity displaces the dose band: a row
    /// titled "Concerta" has to answer *what is that* before it answers *how much*,
    /// and a successful brand match currently looks identical to a failed one.
    static func substanceDetail(
        _ substance: Substance,
        matchedAlias: String? = nil,
        displayedTitle: String? = nil,
    ) -> String? {
        if let matchedAlias { return resolvedIdentity(substance, matchedAlias: matchedAlias) }
        let shownTitle = displayedTitle ?? substance.displayTitle
        let shownKey = Substance.aliasKey(shownTitle)
        var parts: [String] = []
        if substance.displayName != nil,
           shownKey != Substance.aliasKey(substance.name) {
            parts.append(substance.name)
        } else if let brandOrGeneric = DoseTitle.localBrandSubtitle(
            forSubstance: substance.name,
            displayedTitle: shownTitle,
        ), Substance.aliasKey(brandOrGeneric) != shownKey {
            parts.append(brandOrGeneric)
        }
        parts.append(String(localized: substance.category.displayName))
        if let capability = substance.byVolumeDosing,
           !capability.isMassPerVolume,
           capability.hasDrinkPresets,
           capability.offersVolumeInput(on: substance.defaultRoute) {
            parts.append(String(localized: "By glass or g"))
        } else if SubstanceLibrary.releaseForm(for: shownTitle) == nil,
                  let routeInfo = substance.routes.first(where: { $0.route == substance.defaultRoute }),
                  let common = routeInfo.doses.common {
            let low = common.lowerBound.doseFormatted
            let high = common.upperBound.doseFormatted
            parts.append(String(localized: "Common \(low)–\(high) \(routeInfo.unit)"))
        }
        return parts.joined(separator: " · ")
    }

    /// The line under a library hit. An alias that titles the row is answered
    /// with what it names; one that only matched ("coff" → "Coffein" under
    /// "Caffeine") leads the usual line, so the row says why it is there.
    static func libraryDetail(_ match: SubstanceMatch) -> String? {
        if let titleAlias = match.titleAlias {
            return substanceDetail(match.substance, matchedAlias: titleAlias, displayedTitle: match.displayName)
        }
        let detail = substanceDetail(match.substance, displayedTitle: match.displayName)
        guard let alias = match.matchedAlias,
              Substance.aliasKey(alias) != Substance.aliasKey(match.displayName) else { return detail }
        return [alias, detail].compactMap(\.self).joined(separator: " · ")
    }

    /// What the alias resolved to — "Methylphenidate XR" under a "Concerta" title,
    /// "Lisdexamfetamine" under "Vyvanse".
    ///
    /// The composed form title is right only when the alias actually names a form.
    /// For a plain brand the catalog's own title is better: `displayTitle` is
    /// region-resolved, which `substance_forms` deliberately is not, so a UK user
    /// searching a paracetamol brand should not be told it is "Acetaminophen".
    private static func resolvedIdentity(_ substance: Substance, matchedAlias: String) -> String {
        // An ester alias already titles the row "Estradiol Valerate" (matchedAlias);
        // the subtitle is the base molecule, so fall through to displayTitle for it.
        let namesAForm = SubstanceLibrary.releaseForm(for: matchedAlias) != nil
            || SubstanceLibrary.isomer(for: matchedAlias) != nil
        if namesAForm, let composed = SubstanceLibrary.formTitle(for: matchedAlias) {
            return composed
        }
        if substance.displayTitle.caseInsensitiveCompare(matchedAlias) == .orderedSame {
            return substance.genericDisplayTitle
        }
        return substance.displayTitle
    }

    /// Leading ⊕ tinted with the substance/category color — the whole row is
    /// the Add button.
    private func resultRow(
        result: QuickLogSearchResult,
        name: String,
        badge: String?,
        tint: Color,
        detail: String?,
    ) -> some View {
        Button {
            add(result)
        } label: {
            HStack(spacing: Spacing.lg) {
                // Decorative — the row itself is the Add button; without this
                // VoiceOver announces the symbol before the substance name.
                Image(systemName: "plus.circle.fill")
                    .font(.body)
                    .foregroundStyle(tint)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(spacing: Spacing.md) {
                        Text(name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let badge {
                            Text(badge)
                                .captionSecondary()
                        }
                    }
                    // The detail line always renders (a space when absent),
                    // so the title sits at the same height in every row.
                    Text(verbatim: detail ?? " ")
                        .captionSecondary()
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Spacing.xxl)
            .frame(height: resultRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Adds this entry")
    }

    /// A complete dose stages straight into the tray; one that still needs
    /// input (a by-volume drink with nothing recorded, or no known reference
    /// dose) stages as a draft, opening its full editor in the staged card.
    /// A recent with a recorded drink is already complete — it re-stages
    /// exactly, matching the recent-card chip path.
    private func add(_ result: QuickLogSearchResult) {
        if case let .combination(entry) = result {
            onAddCombination?(entry)
            return
        }
        guard let payload = payload(for: result) else { return }
        let hasRecordedDrink = payload.volumeML != nil && payload.abv != nil && payload.amount > 0
        let isLevel = EverydayForm(unit: payload.unit)?.measure == .level
        if (payload.librarySubstance?.byVolumeDosing != nil && !hasRecordedDrink) || (payload.amount <= 0 && !isLevel) {
            onAddDraft(payload)
        } else {
            onAdd(payload)
        }
    }

    /// The stage payload for one hit. Recents prefill from their most recent
    /// chip; library hits from the reference dose for the default route.
    private func payload(for result: QuickLogSearchResult) -> QuickLogStagePayload? {
        switch result {
        case let .recent(card):
            let group = card.routes.first
            let chip = group?.doses.first
            let productName = group?.stageProductName
            // The card's ester rides on saltForm — an "Estradiol Enanthate" card
            // re-stages Enanthate. A dose logged under a name that states the ester
            // ("Estradiol Enanthate" as its product or its substance, as imported
            // logs carry it) holds it only in the name, so read it off the name.
            let saltForm = group?.saltForm ?? card.saltForm
                ?? productName.flatMap { SubstanceLibrary.saltForm(for: $0) }
                ?? SubstanceLibrary.saltForm(for: card.substanceName)
            return QuickLogStagePayload(
                substance: card.substanceName,
                route: group?.route ?? .oral,
                unit: chip?.unit ?? "mg",
                amount: chip?.amount ?? 0,
                tint: card.tint,
                librarySubstance: group?.librarySubstance,
                productName: productName,
                saltForm: saltForm,
                volumeML: chip?.volumeML,
                abv: chip?.abv,
                drinkName: chip?.drinkName,
                emoji: chip?.emoji,
            )
        case let .library(match):
            // An ester alias ("Estradiol Valerate") rides on saltForm, not
            // productName — it's a form facet, not a brand.
            if let alias = match.matchedAlias, let ester = SubstanceLibrary.saltForm(for: alias) {
                return payload(for: match.substance, productName: nil, saltForm: ester)
            }
            return payload(for: match.substance, productName: match.titleAlias)
        case let .custom(substance):
            return payload(for: substance, productName: nil)
        case .combination:
            // A combination has no single substance to stage; `add` hands it to
            // `onAddCombination`, which stages one row per component.
            return nil
        case let .everyday(dose, substance):
            return payload(for: substance, as: dose.form)
        case let .drink(drink, substance):
            return payload(for: substance, drink: drink.preset)
        }
    }

    /// One drink, complete: its volume and strength from the preset, so it
    /// stages like a drink chip and the editor opens on it.
    private func payload(for substance: Substance, drink preset: DrinkPreset) -> QuickLogStagePayload? {
        guard let capability = substance.byVolumeDosing else { return nil }
        let volumeML = preset.volume.converted(to: .milliliters).value
        let route = capability.offersVolumeInput(on: substance.defaultRoute) ? substance.defaultRoute : .oral
        return QuickLogStagePayload(
            substance: substance.name,
            route: route,
            unit: capability.canonicalUnit,
            amount: capability.canonicalAmount(volumeML: volumeML, strength: preset.defaultABV),
            tint: nil,
            librarySubstance: substance,
            volumeML: volumeML,
            abv: preset.defaultABV,
            drinkName: String(localized: preset.name),
            emoji: preset.kind.emoji,
        )
    }

    private func payload(for substance: Substance, as form: EverydayForm) -> QuickLogStagePayload {
        QuickLogStagePayload(
            substance: substance.name,
            route: .inhalation,
            unit: form.unit,
            amount: form.measure == .count ? 1 : 0,
            tint: nil,
            librarySubstance: substance,
        )
    }

    private func payload(for substance: Substance, productName: String?, saltForm: String? = nil) -> QuickLogStagePayload {
        // An injectable ester ("Estradiol Valerate") stages on its declared route
        // (IM/SC from ester_pk), not the base substance's default (oral) — logging
        // a depot ester by mouth is meaningless.
        let named = NamedSubstance(substance: substance, productName: productName, saltForm: saltForm)
        let route = named.esterRoute ?? substance.defaultRoute
        // Something smoked opens on its usual form: one cigarette, one joint.
        if productName == nil, saltForm == nil, let form = EverydayForm.forms(of: substance.name, route: route).first {
            return payload(for: substance, as: form)
        }
        let unit = substance.unit(for: route, saltForm: saltForm, isomer: nil)
        return QuickLogStagePayload(
            // Canonical, always — `substance` is the lookup key every downstream
            // resolve depends on. The user's word rides alongside in `productName`
            // and never becomes a key.
            substance: substance.name,
            route: route,
            unit: unit,
            amount: substance.referenceDose(route: route, unit: unit, saltForm: saltForm) ?? 0,
            tint: nil,
            librarySubstance: substance,
            productName: productName,
            saltForm: saltForm,
        )
    }

    private func createCustomRow(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Spacing.lg) {
                Image(systemName: "plus")
                    .sectionLabel()
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text("Create custom substance")
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Spacing.xxl)
            .frame(height: createRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
