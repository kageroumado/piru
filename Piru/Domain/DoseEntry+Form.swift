import Foundation

/// The form facets a logged dose names, and what the app is willing to claim
/// about them. Lives in the app target (not `Shared/`) because it reads the
/// ``PSID`` facet vocabulary; the widgets render titles, never curves, so they
/// have no use for it.
extension DoseEntry {
    /// Whether this dose names a pharmaceutical form whose kinetics the app
    /// deliberately does not model — any release form other than the standard one.
    ///
    /// Extended-release, depot, and transdermal systems are either complicated
    /// (Concerta's OROS is zero-order ascending; Ritalin LA is bimodal beads;
    /// Jornay PM is delayed-onset overnight) or sensitive (opioid ER, depot
    /// antipsychotics), and no source we carry holds a duration for any of them.
    /// Authoring one would mean translating an FDA label's PK into our subjective
    /// phase ladder — our interpretation wearing the label's authority, on exactly
    /// the drugs where being wrong costs the most.
    ///
    /// So the app declines. It says *what* the dose was (``productName``) and
    /// *when* it was taken (a timestamp marker), and draws no curve — rather than
    /// answering with the base form's, which is what every fallback would
    /// otherwise do.
    ///
    /// **`IR` does not count.** Immediate release *is* the base form's kinetics —
    /// that is what "immediate release" means, and the base ladder every source
    /// publishes is measured on it. Treating it as unmodeled meant "Adderall IR"
    /// drew no curve while a bare "Adderall" drew one, for the same dose of the
    /// same drug; a tester reported exactly that. A bare "Adderall"/"Ritalin" is
    /// the unspecified form — the PSID `0` sentinel — and likewise keeps its curve.
    ///
    /// `nonisolated` so the off-main timeline derive can ask without hopping; it
    /// reads only the entry's own stored string.
    nonisolated var namesUnmodeledForm: Bool {
        Self.namesUnmodeledForm(releaseForm: releaseForm)
    }

    /// ``namesUnmodeledForm`` for a dose logged with `releaseForm`, for a caller holding a
    /// value snapshot of the dose.
    nonisolated static func namesUnmodeledForm(releaseForm: String?) -> Bool {
        !BaseReleaseForm.contains(releaseForm)
    }

    /// The authored duration-of-effect envelope this dose draws when it names an
    /// extended-release *product* we model per-product ("Concerta" → ~12 h,
    /// "Adderall XR" → ~11 h) — the `product_durations` table. `nil` for a plain
    /// dose, an unmodeled form with no authored envelope, or a product taken as
    /// immediate release (``isCrushedExtendedRelease``), which draws its base curve.
    /// Keyed by the product name, so it resolves the umbrella `XR` code to the
    /// specific formulation. Main-actor: it reads the ``SubstanceLibrary`` product index.
    @MainActor var productDuration: DurationProfile? {
        Self.productDuration(named: productName, releaseForm: releaseForm)
    }

    /// ``productDuration`` for a dose logged under `productName` with `releaseForm`,
    /// for a caller holding a value snapshot of the dose.
    @MainActor
    static func productDuration(named productName: String?, releaseForm: String?) -> DurationProfile? {
        guard let productName, !productName.isEmpty, !takenAsImmediateRelease(releaseForm) else { return nil }
        return SubstanceLibrary.productDuration(for: productName)
    }

    /// How the product this dose names releases it (`product_release`): the inputs
    /// every body-load figure of the dose sums. `nil` for a plain dose, a product with
    /// no authored release, or one taken as immediate release.
    @MainActor var productRelease: ProductRelease? {
        Self.productRelease(named: productName, releaseForm: releaseForm)
    }

    /// ``productRelease`` for a dose logged under `productName` with `releaseForm`, for
    /// a caller holding a value snapshot of the dose.
    @MainActor
    static func productRelease(named productName: String?, releaseForm: String?) -> ProductRelease? {
        guard let productName, !productName.isEmpty, !takenAsImmediateRelease(releaseForm) else { return nil }
        return SubstanceLibrary.productRelease(for: productName)
    }

    /// The measured time course of effect of the product this dose names
    /// (`product_effect_course`), the points its timeline curve passes. `nil` for a
    /// plain dose, a product with no authored course or no envelope to end it, or one
    /// taken as immediate release.
    @MainActor var productEffectCourse: [EffectCourse.Point]? {
        guard let productName, !productName.isEmpty, !Self.takenAsImmediateRelease(releaseForm),
              let points = SubstanceLibrary.productEffectCourse(for: productName),
              let envelope = productDuration
        else { return nil }
        // A meal before the dose moves the course later by the minutes it moves the
        // envelope's onset, so both curves of the product start late together.
        let delay = max((applyingMeal(to: envelope)?.onset?.min ?? 0) - (envelope.onset?.min ?? 0), 0)
        return points.map { EffectCourse.Point(minutes: $0.minutes + delay, effect: $0.effect) }
    }

    /// Whether the body-load model knows how this dose is released: the base form, or
    /// a named product with an authored release profile or effect envelope. A dose
    /// without one gets no body-load figure (a depot is decided separately).
    @MainActor var hasModeledRelease: Bool {
        Self.hasModeledRelease(productName: productName, releaseForm: releaseForm)
    }

    /// ``hasModeledRelease`` for a caller holding a value snapshot of the dose.
    @MainActor
    static func hasModeledRelease(productName: String?, releaseForm: String?) -> Bool {
        !namesUnmodeledForm(releaseForm: releaseForm)
            || productDuration(named: productName, releaseForm: releaseForm) != nil
            || productRelease(named: productName, releaseForm: releaseForm) != nil
    }

    /// Whether this dose is an extended-release product taken as immediate release —
    /// crushed, chewed or otherwise defeated, so the whole dose is available at once.
    /// It keeps the product's name, records release `IR`, and draws the base
    /// immediate-release curve.
    @MainActor var isCrushedExtendedRelease: Bool {
        Self.isCrushedExtendedRelease(productName: productName, releaseForm: releaseForm)
    }

    /// ``isCrushedExtendedRelease`` for a dose's plain fields.
    @MainActor
    static func isCrushedExtendedRelease(productName: String?, releaseForm: String?) -> Bool {
        guard takenAsImmediateRelease(releaseForm), let productName, !productName.isEmpty,
              let named = SubstanceLibrary.releaseForm(for: productName) else { return false }
        return !BaseReleaseForm.contains(named)
    }

    /// A dose recorded as immediate release follows the base form's kinetics whatever
    /// product it names: that is what the release code says.
    private nonisolated static func takenAsImmediateRelease(_ releaseForm: String?) -> Bool {
        releaseForm?.uppercased() == "IR"
    }

    /// The fields of this dose that decide its release.
    @MainActor var releaseFields: PKResolver.DoseForm {
        PKResolver.DoseForm(
            substance: substance, route: route, saltForm: saltForm, isomer: isomer,
            productName: productName, releaseForm: releaseForm, meal: meal,
            consumptionDurationMinutes: consumptionDurationMinutes ?? 0,
        )
    }

    /// How this dose enters and leaves the body, with the half-life it was resolved
    /// on — or `nil` when the body-load model has nothing honest to say: a supplement
    /// (``Substance/modelsBodyLoad``), a form whose release nobody authored
    /// (``hasModeledRelease``), or a substance with neither a half-life nor
    /// zero-order kinetics. A depot keeps its slow depot half-life. A substance
    /// cleared at a fixed rate (alcohol) has no half-life to report, so
    /// `halfLifeMinutes` is `nil` beside its ``DoseKinetics/zeroOrder`` kinetics.
    /// `substance` is the catalog's resolve of ``substance``.
    @MainActor
    func modeledKinetics(substance resolved: Substance?) -> (kinetics: DoseKinetics, halfLifeMinutes: Double?)? {
        if route.isLocalOnly { return nil }
        if resolved?.modelsBodyLoad == false { return nil }
        let isDepot = PKResolver.isDepot(entry: self)
        if !isDepot, !hasModeledRelease { return nil }
        if let halfLife = PKResolver.depotHalfLifeMinutes(entry: self, isDepot: isDepot)
            ?? PKResolver.halfLifeMinutes(substance: resolved) {
            let kinetics = PKResolver.kinetics(
                for: releaseFields, substance: resolved, halfLifeMinutes: halfLife, isDepot: isDepot,
            )
            return (kinetics, halfLife)
        }
        guard let resolved,
              let zeroOrder = SubstanceStore.shared.zeroOrderKinetics(
                  forSubstanceName: resolved.name, weightKg: UserProfileStore.shared.effectiveWeightKg,
              ),
              let doseMg = TimelineCurveModel.zeroOrderDoseMilligrams(amount: amount, unit: unit)
        else { return nil }
        return (.zeroOrder(zeroOrder, doseMg: doseMg, consumptionDurationMinutes: consumptionDurationMinutes ?? 0), nil)
    }

    /// Whether this dose draws no acute curve at all: it names a form the base
    /// ladder doesn't describe (``namesUnmodeledForm``) *and* has no per-product
    /// envelope to draw instead. A named ER product with an authored duration is
    /// modeled after all, so it draws its own curve rather than a bare marker.
    @MainActor var drawsNoAcuteCurve: Bool {
        namesUnmodeledForm && productDuration == nil
    }
}
