import Foundation
import SwiftData

/// Fills the demo journal: weeks of one kind of person's log, ending today, so
/// every screen the tour opens has something on it. One fixture per
/// ``OnboardingAudienceProfile/Persona``.
///
/// Every fixture is medication, supplements, hormones, coffee, tea or drinks:
/// the tour runs before anyone has said what else they log, and App Review sees
/// it on the first launch.
@MainActor
enum DemoJournalSeeder {
    /// Seeds `persona` into an empty `context`, then runs what a launch runs
    /// over a journal (inventory replay, session assignment, today's routine)
    /// and saves.
    static func seed(_ persona: OnboardingAudienceProfile.Persona, in context: ModelContext, now: Date) {
        switch persona {
        case .dailyMeds: seedDailyMeds(context: context, now: now)
        case .biohacker: seedBiohacker(context: context, now: now)
        case .hrt: seedHRT(context: context, now: now)
        case .drinks: seedDrinks(context: context, now: now)
        case .explorer: seedExplorer(context: context, now: now)
        }
        InventoryService.recomputeAll(in: context, notify: false)
        try? context.save()
        SessionService.assignUnassignedDoses(in: context)
        RoutineOccurrenceService.reconcile(in: context)
        try? context.save()
    }

    // MARK: - Daily meds

    /// 28 days of a methylphenidate morning (Concerta 36 mg) with L-theanine
    /// and coffee, about 90% taken, rated check-ins, a diary whose last week
    /// reads more focused, and this morning's doses still active.
    private static func seedDailyMeds(context: ModelContext, now: Date) {
        var rng = SeededRNG(seed: 20_261_225)
        let clock = DemoClock(now: now)
        let concerta = "Concerta"
        let mph = "Methylphenidate"
        let concertaMed = DailyDoseItem(
            substance: mph, amount: 36, unit: "mg", sortOrder: 0, substanceUID: uid(mph),
            isomer: SubstanceLibrary.isomer(for: concerta), releaseForm: SubstanceLibrary.releaseForm(for: concerta),
            productName: concerta, reminderTimesMinutes: [8 * 60],
        )
        let theanineMed = DailyDoseItem(
            substance: "L-Theanine", amount: 200, unit: "mg", sortOrder: 1, substanceUID: uid("L-Theanine"),
            reminderTimesMinutes: [8 * 60],
        )
        let magnesiumMed = DailyDoseItem(
            substance: "Magnesium", amount: 350, unit: "mg", sortOrder: 2, isBackgroundMed: true,
            substanceUID: uid("Magnesium"), reminderTimesMinutes: [22 * 60], isQuiet: true,
        )
        for item in [concertaMed, theanineMed, magnesiumMed] {
            context.insert(item)
        }

        let skippedDays: Set = [6, 13, 20]
        let lateDays: Set = [4, 11, 18]
        let melatoninNights: Set = [4, 9, 15, 22]
        for daysAgo in (1 ... 28).reversed() {
            if !skippedDays.contains(daysAgo) {
                let isLate = lateDays.contains(daysAgo)
                let start = clock.at(daysAgo, isLate ? 10 : 8, isLate ? 20 : Int.random(in: 0 ... 15, using: &rng))
                let session = Session(startDate: start)
                context.insert(session)
                let med = dose(mph, 36, "mg", at: start, tags: ["meds"], product: concerta, in: context)
                let theanine = dose("L-Theanine", 200, "mg", at: start.addingTimeInterval(5 * 60), tags: ["meds"], in: context)
                let coffee = dose("Caffeine", isLate ? 180 : 90, "mg", at: start.addingTimeInterval(10 * 60), tags: ["coffee"], in: context)
                for entry in [med, theanine, coffee] {
                    entry.session = session
                }
                for (item, entry) in [(concertaMed, med), (theanineMed, theanine)] {
                    logged(item, by: entry, on: clock.day(daysAgo), slot: 8 * 60, in: context)
                }
                if daysAgo <= 16 {
                    let worked = isLate ? -1 : daysAgo <= 7 ? 1 : 0
                    SessionNoteService.add(
                        to: session,
                        timestamp: start.addingTimeInterval(180 * 60),
                        text: worked < 0
                            ? String(localized: "Took it late with extra coffee. Scattered after 2 PM.")
                            : String(localized: "Steady focus through early afternoon."),
                        mood: worked >= 0 ? 1 : 0,
                        energy: worked >= 0 ? 1 : -1,
                        worked: worked,
                        kind: .checkIn,
                    )
                }
                session.refreshDoseBounds()
            }
            if daysAgo.isMultiple(of: 2) {
                _ = dose("Magnesium", 350, "mg", at: clock.at(daysAgo, 22), tags: ["supplement"], background: true, in: context)
            }
            if melatoninNights.contains(daysAgo) {
                _ = dose("Melatonin", 1, "mg", route: .sublingual, at: clock.at(daysAgo, 22, 30), tags: ["sleep"], in: context)
            }
        }

        if now >= clock.at(0, 8, 6) {
            let morning = Session(startDate: clock.at(0, 8))
            context.insert(morning)
            let doses = [
                dose(mph, 36, "mg", at: clock.at(0, 8), tags: ["meds"], product: concerta, in: context),
                dose("L-Theanine", 200, "mg", at: clock.at(0, 8, 5), tags: ["meds"], in: context),
                dose("Caffeine", 90, "mg", at: clock.at(0, 8, 5), tags: ["coffee"], in: context),
            ]
            for entry in doses {
                entry.session = morning
            }
            morning.refreshDoseBounds()
        }

        stock([
            Stock(mph, product: concerta, unit: "tabs", strengthMG: 36, doseSize: 1, baseline: 30, lowAt: 7),
            Stock("L-Theanine", unit: "mg", doseSize: 200, baseline: 60 * 200, lowAt: 10 * 200),
            Stock("Magnesium", unit: "mg", doseSize: 350, baseline: 70 * 350, lowAt: 10 * 350),
        ], filled: clock.at(12, 9), in: context)
        favorites([mph, "Caffeine", "L-Theanine"], in: context)
        colors(["methylphenidate", "l-theanine", "caffeine", "magnesium", "melatonin"], in: context)
        QuickLogManager.record([
            .init(
                substance: mph, route: .oral, amount: 36, unit: "mg", substanceUID: uid(mph),
                isomer: SubstanceLibrary.isomer(for: concerta), releaseForm: SubstanceLibrary.releaseForm(for: concerta),
                productName: concerta,
            ),
            .init(substance: "L-Theanine", route: .oral, amount: 200, unit: "mg", substanceUID: uid("L-Theanine")),
            .init(substance: "Caffeine", route: .oral, amount: 90, unit: "mg", substanceUID: uid("Caffeine")),
            .init(substance: "Magnesium", route: .oral, amount: 350, unit: "mg", substanceUID: uid("Magnesium")),
            .init(substance: "Melatonin", route: .sublingual, amount: 1, unit: "mg", substanceUID: uid("Melatonin")),
        ], fixedOrder: true, context: context, save: false)
        diary(
            seed: 20_261_226, clinician: "Dr. Lin",
            notes: [
                String(localized: "Starting deep work was easier before noon."),
                String(localized: "Short sleep. The morning took longer to clear."),
            ],
            question: String(localized: "Focus holds until 4 PM on 36 mg. Should we stay at this dose?"),
            focusLifts: true, now: now, in: context,
        )
    }

    // MARK: - Biohacker

    /// 30 days of lisdexamfetamine (Vyvanse 30 mg) on weekdays with espresso,
    /// L-theanine and intranasal Semax on deep-work mornings, an evening
    /// BPC-157 protocol, magnesium and vitamin D, and this morning's stack active.
    private static func seedBiohacker(context: ModelContext, now: Date) {
        var rng = SeededRNG(seed: 20_261_227)
        let clock = DemoClock(now: now)
        let vyvanse = "Vyvanse"
        let ldx = "Lisdexamfetamine"
        let vyvanseMed = DailyDoseItem(
            substance: ldx, amount: 30, unit: "mg", sortOrder: 0, substanceUID: uid(ldx), productName: vyvanse,
            reminderTimesMinutes: [7 * 60 + 30],
        )
        let items = [
            vyvanseMed,
            DailyDoseItem(
                substance: "L-Theanine", amount: 200, unit: "mg", sortOrder: 1, substanceUID: uid("L-Theanine"),
                reminderTimesMinutes: [7 * 60 + 30],
            ),
            DailyDoseItem(
                substance: "Vitamin D3", amount: 4_000, unit: "IU", sortOrder: 2, isBackgroundMed: true,
                substanceUID: uid("Vitamin D3"), isQuiet: true,
            ),
            DailyDoseItem(
                substance: "BPC-157", amount: 250, unit: "µg", route: .subcutaneous, sortOrder: 3,
                frequency: .specificDays, frequencyDays: [2, 3, 4, 5, 6], substanceUID: uid("BPC-157"),
                reminderTimesMinutes: [21 * 60], isQuiet: true,
            ),
            DailyDoseItem(
                substance: "Magnesium", amount: 400, unit: "mg", sortOrder: 4, isBackgroundMed: true,
                substanceUID: uid("Magnesium"), reminderTimesMinutes: [22 * 60], isQuiet: true,
            ),
        ]
        for item in items {
            context.insert(item)
        }

        for daysAgo in (1 ... 30).reversed() {
            let weekday = clock.calendar.component(.weekday, from: clock.day(daysAgo))
            let isWeekend = weekday == 1 || weekday == 7
            let start = clock.at(daysAgo, 7, Int.random(in: 20 ... 45, using: &rng))
            let session = Session(startDate: start)
            context.insert(session)
            if !isWeekend || daysAgo <= 3 {
                let med = dose(ldx, 30, "mg", at: start, tags: ["meds"], product: vyvanse, in: context)
                med.session = session
                logged(vyvanseMed, by: med, on: clock.day(daysAgo), slot: 7 * 60 + 30, in: context)
            }
            dose("L-Theanine", 200, "mg", at: start.addingTimeInterval(10 * 60), tags: ["stack"], in: context).session = session
            dose("Caffeine", 120, "mg", at: start.addingTimeInterval(15 * 60), tags: ["coffee"], in: context).session = session
            if [2, 4, 6].contains(weekday) {
                dose("Semax", 0.6, "mg", route: .insufflation, at: start.addingTimeInterval(30 * 60), tags: ["nootropic"], in: context)
                    .session = session
            }
            let afternoonCoffee = daysAgo.isMultiple(of: 3)
            if afternoonCoffee {
                dose("Caffeine", 80, "mg", at: clock.at(daysAgo, 14, 15), tags: ["coffee"], in: context).session = session
            }
            if daysAgo <= 14, !isWeekend {
                SessionNoteService.add(
                    to: session,
                    timestamp: start.addingTimeInterval(210 * 60),
                    text: afternoonCoffee
                        ? String(localized: "The afternoon espresso pushed sleep back a little.")
                        : String(localized: "Clear head all morning, resting heart rate steady."),
                    mood: 1,
                    energy: afternoonCoffee ? 2 : 1,
                    worked: afternoonCoffee ? 0 : 1,
                    kind: .checkIn,
                )
            }
            session.refreshDoseBounds()
            _ = dose("Vitamin D3", 4_000, "IU", at: start.addingTimeInterval(10 * 60), tags: ["supplement"], background: true, in: context)
            if !isWeekend, daysAgo >= 2, daysAgo <= 21 {
                _ = dose("BPC-157", 250, "µg", route: .subcutaneous, at: clock.at(daysAgo, 21), tags: ["peptide"], in: context)
            }
            if daysAgo.isMultiple(of: 2) {
                _ = dose("Magnesium", 400, "mg", at: clock.at(daysAgo, 22), tags: ["supplement"], background: true, in: context)
            }
            if [3, 8, 14, 21].contains(daysAgo) {
                _ = dose("Melatonin", 0.5, "mg", route: .sublingual, at: clock.at(daysAgo, 22, 30), tags: ["sleep"], in: context)
            }
        }

        if now >= clock.at(0, 8, 1) {
            let morning = Session(startDate: clock.at(0, 7, 30))
            context.insert(morning)
            let doses = [
                dose(ldx, 30, "mg", at: clock.at(0, 7, 30), tags: ["meds"], product: vyvanse, in: context),
                dose("Caffeine", 120, "mg", at: clock.at(0, 7, 45), tags: ["coffee"], in: context),
                dose("L-Theanine", 200, "mg", at: clock.at(0, 7, 45), tags: ["stack"], in: context),
                dose("Semax", 0.6, "mg", route: .insufflation, at: clock.at(0, 8), tags: ["nootropic"], in: context),
            ]
            for entry in doses {
                entry.session = morning
            }
            morning.refreshDoseBounds()
            _ = dose("Vitamin D3", 4_000, "IU", at: clock.at(0, 7, 45), tags: ["supplement"], background: true, in: context)
        }

        stock([
            Stock(ldx, product: vyvanse, unit: "caps", strengthMG: 30, doseSize: 1, baseline: 30, lowAt: 7),
            Stock("L-Theanine", unit: "mg", doseSize: 200, baseline: 60 * 200, lowAt: 10 * 200),
            Stock("BPC-157", unit: "µg", doseSize: 250, baseline: 5_000, lowAt: 1_000),
            Stock("Magnesium", unit: "mg", doseSize: 400, baseline: 60 * 400, lowAt: 10 * 400),
        ], filled: clock.at(14, 9), in: context)
        favorites([ldx, "Caffeine", "L-Theanine", "Semax", "BPC-157"], in: context)
        colors(["lisdexamfetamine", "caffeine", "l-theanine", "semax", "bpc-157", "melatonin", "magnesium", "vitamin d3"], in: context)
        QuickLogManager.record([
            .init(substance: ldx, route: .oral, amount: 30, unit: "mg", substanceUID: uid(ldx), productName: vyvanse),
            .init(substance: "Caffeine", route: .oral, amount: 120, unit: "mg", substanceUID: uid("Caffeine")),
            .init(substance: "L-Theanine", route: .oral, amount: 200, unit: "mg", substanceUID: uid("L-Theanine")),
            .init(substance: "Semax", route: .insufflation, amount: 0.6, unit: "mg", substanceUID: uid("Semax")),
            .init(substance: "BPC-157", route: .subcutaneous, amount: 250, unit: "µg", substanceUID: uid("BPC-157")),
        ], fixedOrder: true, context: context, save: false)
        diary(
            seed: 20_261_228, clinician: "Dr. Patel",
            notes: [
                String(localized: "No caffeine after 1 PM and resting heart rate stayed flat."),
                String(localized: "A five-hour focus block with no afternoon crash."),
            ],
            question: String(localized: "Compare this quarter's bloodwork with the last one."),
            focusLifts: true, now: now, in: context,
        )
    }

    // MARK: - HRT

    /// 90 days of estradiol valerate 4 mg IM every five days with evening
    /// progesterone, three trough estradiol labs and two testosterone labs, and
    /// a morning matcha.
    private static func seedHRT(context: ModelContext, now: Date) {
        var rng = SeededRNG(seed: 20_261_229)
        let clock = DemoClock(now: now)
        let e2Med = DailyDoseItem(
            substance: "Estradiol", amount: 4, unit: "mg", route: .intramuscular, sortOrder: 0,
            frequency: .everyNDays, frequencyIntervalDays: 5, startDate: clock.day(90), substanceUID: uid("Estradiol"),
            saltForm: "Valerate", reminderTimesMinutes: [8 * 60 + 30],
        )
        let progMed = DailyDoseItem(
            substance: "Progesterone", amount: 100, unit: "mg", route: .oral, sortOrder: 1,
            substanceUID: uid("Progesterone"), reminderTimesMinutes: [22 * 60],
        )
        let vitDMed = DailyDoseItem(
            substance: "Vitamin D3", amount: 2_000, unit: "IU", sortOrder: 2, isBackgroundMed: true,
            substanceUID: uid("Vitamin D3"), isQuiet: true,
        )
        for item in [e2Med, progMed, vitDMed] {
            context.insert(item)
        }

        var daysAgo = 90
        while daysAgo >= 0 {
            let jitter = daysAgo == 0 ? 0 : Int.random(in: -20 ... 20, using: &rng)
            let time = clock.at(daysAgo, 8, 30).addingTimeInterval(Double(jitter) * 60)
            if time <= now {
                let entry = dose("Estradiol", 4, "mg", route: .intramuscular, at: time, tags: ["hrt"], saltForm: "Valerate", in: context)
                if daysAgo > 0 {
                    logged(e2Med, by: entry, on: clock.day(daysAgo), slot: 8 * 60 + 30, in: context)
                }
            }
            daysAgo -= 5
        }
        for day in (1 ... 28).reversed() {
            if day != 12 {
                let entry = dose("Progesterone", 100, "mg", at: clock.at(day, 22), tags: ["hrt"], in: context)
                logged(progMed, by: entry, on: clock.day(day), slot: 22 * 60, in: context)
            }
            if day <= 14 {
                _ = dose("Caffeine", 80, "mg", at: clock.at(day, 8, 15), tags: ["tea"], in: context)
            }
        }
        if now >= clock.at(0, 8, 16) {
            _ = dose("Caffeine", 80, "mg", at: clock.at(0, 8, 15), tags: ["tea"], in: context)
            _ = dose("Vitamin D3", 2_000, "IU", at: clock.at(0, 8, 30), tags: ["supplement"], background: true, in: context)
        }

        for (daysAgo, value) in [(65, 148.0), (35, 172.0), (10, 184.0)] {
            context.insert(LabMeasurement(
                date: clock.at(daysAgo, 8), analyteKey: "estradiol", value: value, inputUnit: "pg/mL",
                esterID: "estradiol_valerate",
            ))
        }
        for (daysAgo, value) in [(65, 24.0), (10, 18.0)] {
            context.insert(LabMeasurement(
                date: clock.at(daysAgo, 8), analyteKey: "testosterone", value: value, inputUnit: "ng/dL",
                excludedFromCalibration: true,
            ))
        }

        stock([Stock("Estradiol", unit: "mg", doseSize: 4, baseline: 80, lowAt: 16)], filled: clock.at(25, 9), in: context)
        stock([Stock("Progesterone", unit: "mg", doseSize: 100, baseline: 3_000, lowAt: 700, order: 1)], filled: clock.at(12, 9), in: context)
        favorites(["Estradiol", "Progesterone", "Caffeine", "Vitamin D3"], in: context)
        colors(["estradiol", "progesterone", "caffeine", "vitamin d3"], in: context)
        QuickLogManager.record([
            .init(
                substance: "Estradiol", route: .intramuscular, amount: 4, unit: "mg", substanceUID: uid("Estradiol"),
                saltForm: "Valerate",
            ),
            .init(substance: "Progesterone", route: .oral, amount: 100, unit: "mg", substanceUID: uid("Progesterone")),
            .init(substance: "Caffeine", route: .oral, amount: 80, unit: "mg", substanceUID: uid("Caffeine")),
        ], fixedOrder: true, context: context, save: false)
        diary(
            seed: 20_261_230, clinician: "Dr. Alvarez",
            notes: [
                String(localized: "Energy stayed even all five days between injections."),
                String(localized: "Progesterone before bed keeps sleep steady."),
            ],
            question: String(localized: "Trough estradiol is 184 pg/mL. Keep 4 mg every 5 days?"),
            focusLifts: false, now: now, in: context,
        )
    }

    // MARK: - Drinks

    /// 14 days of morning coffee and an afternoon tea, with wine one weekend
    /// evening and beer the next.
    private static func seedDrinks(context: ModelContext, now: Date) {
        var rng = SeededRNG(seed: 20_261_231)
        let clock = DemoClock(now: now)
        for daysAgo in (1 ... 14).reversed() {
            let morning = clock.at(daysAgo, 8, Int.random(in: 0 ... 40, using: &rng))
            _ = dose("Caffeine", Double([80, 95, 120].randomElement(using: &rng) ?? 95), "mg", at: morning, tags: ["coffee"], in: context)
            if !daysAgo.isMultiple(of: 3) {
                _ = dose("Caffeine", 40, "mg", at: clock.at(daysAgo, 15, 30), tags: ["tea"], in: context)
            }
        }
        let alcohol = ByVolumeCatalog.capability(forAnyOf: ["Alcohol"])
        if let alcohol {
            CustomDrinkPreset.seedIfNeeded(for: "Alcohol", capability: alcohol, context: context)
        }
        let presets = (try? context.fetch(FetchDescriptor<CustomDrinkPreset>(
            predicate: #Predicate { $0.substanceName == "alcohol" },
            sortBy: [SortDescriptor(\.sortOrder)],
        ))) ?? []
        func drink(_ preset: CustomDrinkPreset?, fallback: (ml: Double, abv: Double), at time: Date) -> DoseEntry {
            let volume = preset?.volumeML ?? fallback.ml
            let abv = preset?.strengthABV ?? fallback.abv
            let grams = alcohol?.canonicalAmount(volumeML: volume, strength: abv) ?? ByVolumeDosing.grams(volumeML: volume, abv: abv)
            let entry = dose("Alcohol", grams, alcohol?.canonicalUnit ?? "g", at: time, tags: ["drinks"], in: context)
            entry.volumeML = volume
            entry.abv = abv
            entry.drinkName = preset?.name
            return entry
        }
        let wine = presets.first { $0.strengthABV >= 10 }
        let beer = presets.first { $0.strengthABV < 10 }
        let weekend = (1 ... 14).filter { clock.calendar.component(.weekday, from: clock.day($0)) == 7 }
        for (index, daysAgo) in weekend.prefix(2).enumerated() {
            let evening = Session(startDate: clock.at(daysAgo, 19, 30))
            context.insert(evening)
            let rounds = index == 0 ? [(19, 45), (20, 50)] : [(19, 30), (20, 30), (21, 40)]
            for (hour, minute) in rounds {
                let entry = index == 0
                    ? drink(wine, fallback: (150, 12.5), at: clock.at(daysAgo, hour, minute))
                    : drink(beer, fallback: (330, 5), at: clock.at(daysAgo, hour, minute))
                entry.session = evening
            }
            evening.refreshDoseBounds()
        }
        if now >= clock.at(0, 8, 20) {
            _ = dose("Caffeine", 95, "mg", at: clock.at(0, 8, 10), tags: ["coffee"], in: context)
        }
        favorites(["Caffeine", "Alcohol"], in: context)
        colors(["caffeine", "alcohol"], in: context)
        QuickLogManager.record([
            .init(substance: "Caffeine", route: .oral, amount: 95, unit: "mg", substanceUID: uid("Caffeine")),
        ], fixedOrder: false, context: context, save: false)
    }

    // MARK: - Explorer

    /// 14 days of a mixed everyday log: coffee, an ibuprofen after a run,
    /// melatonin on short nights, magnesium, and one evening of drinks.
    private static func seedExplorer(context: ModelContext, now: Date) {
        var rng = SeededRNG(seed: 20_261_232)
        let clock = DemoClock(now: now)
        for daysAgo in (1 ... 14).reversed() {
            _ = dose("Caffeine", 120, "mg", at: clock.at(daysAgo, 9, Int.random(in: 0 ... 30, using: &rng)), tags: ["coffee"], in: context)
            if daysAgo.isMultiple(of: 2) {
                _ = dose("Magnesium", 300, "mg", at: clock.at(daysAgo, 22), tags: ["supplement"], background: true, in: context)
            }
            if [3, 7, 12].contains(daysAgo) {
                _ = dose("Ibuprofen", 400, "mg", at: clock.at(daysAgo, 19, 15), tags: ["run"], in: context)
            }
            if [2, 6, 10].contains(daysAgo) {
                _ = dose("Melatonin", 1, "mg", route: .sublingual, at: clock.at(daysAgo, 23), tags: ["sleep"], in: context)
            }
        }
        let alcohol = ByVolumeCatalog.capability(forAnyOf: ["Alcohol"])
        let evening = Session(startDate: clock.at(5, 20))
        context.insert(evening)
        for (hour, minute) in [(20, 0), (21, 10)] {
            let grams = alcohol?.canonicalAmount(volumeML: 330, strength: 5) ?? ByVolumeDosing.grams(volumeML: 330, abv: 5)
            let entry = dose("Alcohol", grams, alcohol?.canonicalUnit ?? "g", at: clock.at(5, hour, minute), tags: ["drinks"], in: context)
            entry.volumeML = 330
            entry.abv = 5
            entry.session = evening
        }
        evening.refreshDoseBounds()
        if now >= clock.at(0, 9, 10) {
            _ = dose("Caffeine", 120, "mg", at: clock.at(0, 9), tags: ["coffee"], in: context)
        }
        favorites(["Caffeine", "Ibuprofen", "Melatonin"], in: context)
        colors(["caffeine", "ibuprofen", "melatonin", "magnesium", "alcohol"], in: context)
        QuickLogManager.record([
            .init(substance: "Caffeine", route: .oral, amount: 120, unit: "mg", substanceUID: uid("Caffeine")),
            .init(substance: "Ibuprofen", route: .oral, amount: 400, unit: "mg", substanceUID: uid("Ibuprofen")),
            .init(substance: "Melatonin", route: .sublingual, amount: 1, unit: "mg", substanceUID: uid("Melatonin")),
        ], fixedOrder: false, context: context, save: false)
    }

    // MARK: - Pieces

    /// Days and times counted back from `now`.
    private struct DemoClock {
        let now: Date
        let calendar = Calendar.current

        func day(_ daysAgo: Int) -> Date {
            let today = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        }

        func at(_ daysAgo: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day(daysAgo)) ?? day(daysAgo)
        }
    }

    private static func uid(_ name: String) -> String? {
        SubstanceLibrary.substanceUID(for: name)
    }

    @discardableResult
    private static func dose(
        _ name: String,
        _ amount: Double,
        _ unit: String,
        route: RouteOfAdministration = .oral,
        at timestamp: Date,
        tags: [String] = [],
        background: Bool = false,
        product: String? = nil,
        saltForm: String? = nil,
        in context: ModelContext,
    ) -> DoseEntry {
        let isomer = product.flatMap(SubstanceLibrary.isomer(for:))
        let release = product.flatMap(SubstanceLibrary.releaseForm(for:))
        let entry = DoseEntry(
            substance: name,
            amount: amount,
            unit: unit,
            route: route,
            saltForm: saltForm,
            isomer: isomer,
            releaseForm: release,
            productName: product,
            substanceUID: uid(name),
            displayNameSnapshot: product == nil ? nil : DoseTitle.snapshot(canonicalName: name, isomer: isomer, releaseForm: release),
            timestamp: timestamp,
            tags: tags,
            isBackgroundMed: background,
        )
        context.insert(entry)
        return entry
    }

    /// Marks `item`'s slot on `day` as taken by `entry`.
    private static func logged(_ item: DailyDoseItem, by entry: DoseEntry, on day: Date, slot: Int, in context: ModelContext) {
        let occurrence = RoutineOccurrence(
            substance: item.substance, substanceUID: item.substanceUID, route: item.route, dueDay: day, slotMinutes: slot,
        )
        occurrence.state = .logged
        occurrence.satisfyingEntryID = entry.id
        context.insert(occurrence)
    }

    private struct Stock {
        let substance: String
        let product: String?
        let unit: String
        let strengthMG: Double?
        let doseSize: Double
        let baseline: Double
        let lowAt: Double
        let order: Int

        init(
            _ substance: String, product: String? = nil, unit: String, strengthMG: Double? = nil,
            doseSize: Double, baseline: Double, lowAt: Double, order: Int = 0,
        ) {
            self.substance = substance
            self.product = product
            self.unit = unit
            self.strengthMG = strengthMG
            self.doseSize = doseSize
            self.baseline = baseline
            self.lowAt = lowAt
            self.order = order
        }
    }

    private static func stock(_ items: [Stock], filled: Date, in context: ModelContext) {
        for (index, item) in items.enumerated() {
            context.insert(InventoryItem(
                substance: item.substance,
                productName: item.product,
                unit: item.unit,
                trackingStart: filled,
                lowStockThreshold: item.lowAt,
                baselineQuantity: item.baseline,
                doseSize: item.doseSize,
                unitStrengthMG: item.strengthMG,
                manualEvents: [ManualEvent(kind: .initial, amount: item.baseline, date: filled, setsBaseline: true)],
                sortOrder: item.order + index,
            ))
        }
    }

    private static func favorites(_ names: [String], in context: ModelContext) {
        for (order, name) in names.enumerated() {
            context.insert(FavoriteSubstance(substance: name, sortOrder: order, substanceUID: uid(name)))
        }
    }

    /// The color rows logging these would have minted.
    private static func colors(_ names: [String], in context: ModelContext) {
        for name in names {
            context.insert(SubstanceColor(substance: name, tint: SubstanceColorStore.defaultTint(for: name), usesDefault: true))
        }
    }

    /// Four weeks of diary pages with a note here and there, the last week
    /// more focused when `focusLifts`, an appointment three weeks back and one
    /// in nine days carrying `question`.
    private static func diary(
        seed: UInt64, clinician: String, notes: [String], question: String, focusLifts: Bool, now: Date,
        in context: ModelContext,
    ) {
        var rng = SeededRNG(seed: seed)
        let keys = Diary.recentKeys(28, now: now)
        for (index, key) in keys.enumerated() where Double.random(in: 0 ... 1, using: &rng) > 0.14 || index >= keys.count - 4 {
            let day = Diary.day(for: key) ?? now
            let page = DiaryPage(dayKey: key, writtenAt: day.addingTimeInterval(20 * 3_600))
            let recentWeek = index >= keys.count - 7
            if focusLifts {
                page.focus = recentWeek ? Int.random(in: 4 ... 5, using: &rng) : Int.random(in: 2 ... 3, using: &rng)
                page.energy = recentWeek ? Int.random(in: 4 ... 5, using: &rng) : Int.random(in: 2 ... 3, using: &rng)
            } else {
                page.focus = Int.random(in: 3 ... 5, using: &rng)
                page.energy = Int.random(in: 3 ... 4, using: &rng)
            }
            page.mood = Int.random(in: 3 ... 5, using: &rng)
            page.routineReviewed = true
            if index.isMultiple(of: 6) {
                page.note = notes[(index / 6) % notes.count]
            }
            context.insert(page)
        }
        let calendar = Calendar.current
        context.insert(Appointment(date: calendar.date(byAdding: .day, value: -21, to: now) ?? now, who: clinician))
        context.insert(Appointment(date: calendar.date(byAdding: .day, value: 9, to: now) ?? now, who: clinician, questions: [question]))
    }
}
