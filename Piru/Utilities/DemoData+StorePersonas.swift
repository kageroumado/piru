import Foundation
import SwiftData

#if DEBUG

    /// Clean, single-audience fixtures built for App Store product pages and
    /// Custom Product Pages (ADHD & Daily Rx, Biohackers / Supplements, HRT &
    /// Labs). None of these personas log controlled recreational compounds or
    /// nighttime benzodiazepines, so every screen and bottom live-session pill
    /// stays on-topic under App Review Guideline 1.4.3.
    extension DemoData {
        // MARK: - Helpers

        @MainActor
        private static func storeDose(
            _ name: String,
            _ amount: Double,
            _ unit: String,
            route: RouteOfAdministration = .oral,
            at timestamp: Date,
            notes: String? = nil,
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
                substanceUID: SubstanceLibrary.substanceUID(for: name),
                displayNameSnapshot: product == nil
                    ? nil : DoseTitle.snapshot(canonicalName: name, isomer: isomer, releaseForm: release),
                timestamp: timestamp,
                notes: notes,
                tags: tags,
                isBackgroundMed: background,
            )
            context.insert(entry)
            return entry
        }

        @MainActor
        private static func seedStoreDiary(
            context: ModelContext,
            now: Date,
            seed: UInt64,
            clinician: String,
            notes: [String],
            questions: [String],
            showFocusLift: Bool,
        ) {
            var rng = SeededRNG(seed: seed)
            let cal = Calendar.current
            let keys = Diary.recentKeys(28)
            for (index, key) in keys.enumerated() where Double.random(in: 0 ... 1, using: &rng) > 0.14 || index >= keys.count - 4 {
                let day = Diary.day(for: key) ?? now
                let page = DiaryPage(dayKey: key, writtenAt: day.addingTimeInterval(20 * 3_600))
                let recentWeek = index >= keys.count - 7
                if showFocusLift {
                    page.focus = recentWeek ? Int.random(in: 4 ... 5, using: &rng) : Int.random(in: 2 ... 3, using: &rng)
                    page.energy = recentWeek ? Int.random(in: 4 ... 5, using: &rng) : Int.random(in: 2 ... 3, using: &rng)
                } else {
                    page.focus = Int.random(in: 3 ... 5, using: &rng)
                    page.energy = Int.random(in: 3 ... 4, using: &rng)
                }
                page.mood = Int.random(in: 3 ... 5, using: &rng)
                page.routineReviewed = true
                if index.isMultiple(of: 4) {
                    page.note = notes[(index / 4) % notes.count]
                }
                context.insert(page)
            }
            context.insert(Appointment(
                date: cal.date(byAdding: .day, value: -21, to: now) ?? now,
                who: clinician,
            ))
            context.insert(Appointment(
                date: cal.date(byAdding: .day, value: 9, to: now) ?? now,
                who: clinician,
                questions: questions,
            ))
        }

        // MARK: - 1. ADHD & Daily Rx (`adhdStore`)

        /// Clean 28-day ADHD medication routine for the default App Store page
        /// and ADHD Custom Product Page:
        /// - Daily Concerta 36 mg + L-Theanine 200 mg + morning coffee, with
        ///   today's morning session active at 9:41 AM (`Concerta` in the live pill).
        /// - Realistic ~90% adherence with two natural weekend breaks.
        /// - 12 rated morning check-in notes (`worked`) so Felt Patterns ("Did It Work?")
        ///   is populated alongside Diary, What Changed? (visible upward Focus shift),
        ///   and Next Appointment (`Dr. Lin`).
        @MainActor
        static func seedAdhdStore(context: ModelContext, now: Date) {
            var rng = SeededRNG(seed: 20_261_225)
            let cal = Calendar.current
            let today = cal.startOfDay(for: now)
            func day(_ daysAgo: Int) -> Date {
                cal.date(byAdding: .day, value: -daysAgo, to: today) ?? today
            }
            func at(_ daysAgo: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                cal.date(bySettingHour: hour, minute: minute, second: 0, of: day(daysAgo)) ?? day(daysAgo)
            }
            func uid(_ name: String) -> String? {
                SubstanceLibrary.substanceUID(for: name)
            }

            let concerta = "Concerta"
            let mph = "Methylphenidate"
            let concertaMed = DailyDoseItem(
                substance: mph,
                amount: 36,
                unit: "mg",
                sortOrder: 0,
                substanceUID: uid(mph),
                isomer: SubstanceLibrary.isomer(for: concerta),
                releaseForm: SubstanceLibrary.releaseForm(for: concerta),
                productName: concerta,
                reminderTimesMinutes: [8 * 60],
            )
            let theanineMed = DailyDoseItem(
                substance: "L-Theanine",
                amount: 200,
                unit: "mg",
                sortOrder: 1,
                substanceUID: uid("L-Theanine"),
                reminderTimesMinutes: [8 * 60],
            )
            let magnesiumMed = DailyDoseItem(
                substance: "Magnesium",
                amount: 350,
                unit: "mg",
                sortOrder: 2,
                isBackgroundMed: true,
                substanceUID: uid("Magnesium"),
                reminderTimesMinutes: [22 * 60],
                isQuiet: true,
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
                    let startHour = isLate ? 10 : 8
                    let startMin = isLate ? 20 : Int.random(in: 0 ... 15, using: &rng)
                    let start = at(daysAgo, startHour, startMin)
                    let session = Session(startDate: start)
                    context.insert(session)

                    let med = storeDose(mph, 36, "mg", at: start, tags: ["meds"], product: concerta, in: context)
                    med.session = session
                    let theanine = storeDose("L-Theanine", 200, "mg", at: start.addingTimeInterval(5 * 60), tags: ["meds"], in: context)
                    theanine.session = session

                    let coffeeMg = isLate ? 180.0 : 90.0
                    let coffee = storeDose("Caffeine", coffeeMg, "mg", at: start.addingTimeInterval(10 * 60), tags: ["coffee"], in: context)
                    coffee.session = session

                    for (item, entry) in [(concertaMed, med), (theanineMed, theanine)] {
                        let occ = RoutineOccurrence(
                            substance: item.substance,
                            substanceUID: item.substanceUID,
                            route: item.route,
                            dueDay: day(daysAgo),
                            slotMinutes: 8 * 60,
                        )
                        occ.state = .logged
                        occ.satisfyingEntryID = entry.id
                        context.insert(occ)
                    }

                    // Populate Felt Patterns ("Did It Work?") on recent mornings.
                    if daysAgo <= 16, daysAgo.isMultiple(of: 1) {
                        let worked: Int = if isLate {
                            -1
                        } else if daysAgo <= 7 {
                            1
                        } else {
                            0
                        }
                        let noteText = switch worked {
                        case 1: "Steady focus through early afternoon with no mid-morning dip."
                        case -1: "Taken late with extra coffee — felt scattered after 2 PM."
                        default: "Normal focus through morning tasks."
                        }
                        SessionNoteService.add(
                            to: session,
                            timestamp: start.addingTimeInterval(180 * 60),
                            text: noteText,
                            mood: worked >= 0 ? 1 : 0,
                            energy: worked >= 0 ? 1 : -1,
                            worked: worked,
                            kind: .checkIn,
                        )
                    }
                    session.refreshDoseBounds()
                }

                if daysAgo.isMultiple(of: 2) {
                    _ = storeDose("Magnesium", 350, "mg", at: at(daysAgo, 22, 0), tags: ["supplement"], background: true, in: context)
                }
                if melatoninNights.contains(daysAgo) {
                    _ = storeDose("Melatonin", 1, "mg", route: .sublingual, at: at(daysAgo, 22, 30), tags: ["sleep"], in: context)
                }
            }

            // Today's active morning session (pinned from `now`).
            if now >= at(0, 8, 6) {
                let start = at(0, 8, 0)
                let morning = Session(startDate: start)
                context.insert(morning)
                let med = storeDose(mph, 36, "mg", at: start, tags: ["meds"], product: concerta, in: context)
                let theanine = storeDose("L-Theanine", 200, "mg", at: at(0, 8, 5), tags: ["meds"], in: context)
                let coffee = storeDose("Caffeine", 90, "mg", at: at(0, 8, 5), notes: "flat white", tags: ["coffee"], in: context)
                for entry in [med, theanine, coffee] {
                    entry.session = morning
                }
                morning.refreshDoseBounds()
            }

            // Inventory: lands cleanly at ~18 Concerta tabs left of a 30-tab fill.
            let fill = at(12, 9, 0)
            let stock: [(String, String?, String, Double?, Double, Double, Double, String)] = [
                (mph, concerta, "tabs", 36, 1, 30, 7, "Concerta · 30 tablets"),
                ("L-Theanine", nil, "mg", nil, 200, 60 * 200, 10 * 200, "new bottle"),
                ("Caffeine", nil, "mg", nil, 90, 45 * 90, 5 * 90, "coffee beans"),
                ("Magnesium", nil, "mg", nil, 350, 70 * 350, 10 * 350, "new bottle"),
            ]
            for (order, item) in stock.enumerated() {
                context.insert(InventoryItem(
                    substance: item.0,
                    productName: item.1,
                    unit: item.2,
                    trackingStart: fill,
                    lowStockThreshold: item.6,
                    baselineQuantity: item.5,
                    doseSize: item.4,
                    unitStrengthMG: item.3,
                    manualEvents: [ManualEvent(kind: .initial, amount: item.5, date: fill, note: item.7, setsBaseline: true)],
                    sortOrder: order,
                ))
            }

            for (order, name) in [mph, "Caffeine", "L-Theanine", "Sertraline"].enumerated() {
                context.insert(FavoriteSubstance(substance: name, sortOrder: order, substanceUID: uid(name)))
            }
            for name in ["methylphenidate", "l-theanine", "caffeine", "magnesium", "melatonin", "sertraline"] {
                insertClassColor(name, in: context)
            }
            QuickLogManager.record([
                .init(
                    substance: mph, route: .oral, amount: 36, unit: "mg", substanceUID: uid(mph),
                    isomer: SubstanceLibrary.isomer(for: concerta),
                    releaseForm: SubstanceLibrary.releaseForm(for: concerta), productName: concerta,
                ),
                .init(substance: "L-Theanine", route: .oral, amount: 200, unit: "mg", substanceUID: uid("L-Theanine")),
                .init(substance: "Caffeine", route: .oral, amount: 90, unit: "mg", substanceUID: uid("Caffeine")),
                .init(substance: "Magnesium", route: .oral, amount: 350, unit: "mg", substanceUID: uid("Magnesium")),
                .init(substance: "Melatonin", route: .sublingual, amount: 1, unit: "mg", substanceUID: uid("Melatonin")),
            ], fixedOrder: true, context: context, save: false)

            seedStoreDiary(
                context: context,
                now: now,
                seed: 20_261_226,
                clinician: "Dr. Lin",
                notes: [
                    "Starting deep work felt much easier before noon.",
                    "Steady focus through 4 PM when I skipped the second coffee.",
                    "Short sleep last night — mornings took longer to clear.",
                    "Smooth wear-off after dinner.",
                ],
                questions: [
                    "Focus holds until 4 PM on 36 mg now. Should we stay at this dose?",
                    "Can we send the next renewal ahead of travel?",
                ],
                showFocusLift: true,
            )
        }

        // MARK: - 2. Biohackers & Supplements (`biohackerStore`)

        /// Clean 30-day quantified-self / Withings-style biohacker fixture:
        /// - Vyvanse 30 mg + double espresso + L-Theanine + intranasal Semax
        ///   active at 9:41 AM (`Vyvanse` in the live pill).
        /// - Evening BPC-157 250 µg SC recovery protocol (5 on / 2 off) +
        ///   Magnesium + occasional low-dose Melatonin.
        /// - Zero recreational substances; lights up dark-mode Session HR/BP,
        ///   In Your Body (6 clean lanes), Modeled Tolerance (Stimulants + Adenosine),
        ///   Usage heatmaps, Patterns, and Felt Patterns.
        @MainActor
        static func seedBiohackerStore(context: ModelContext, now: Date) {
            var rng = SeededRNG(seed: 20_261_227)
            let cal = Calendar.current
            let today = cal.startOfDay(for: now)
            func day(_ daysAgo: Int) -> Date {
                cal.date(byAdding: .day, value: -daysAgo, to: today) ?? today
            }
            func at(_ daysAgo: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                cal.date(bySettingHour: hour, minute: minute, second: 0, of: day(daysAgo)) ?? day(daysAgo)
            }
            func uid(_ name: String) -> String? {
                SubstanceLibrary.substanceUID(for: name)
            }

            let vyvanse = "Vyvanse"
            let ldx = "Lisdexamfetamine"
            let vyvanseMed = DailyDoseItem(
                substance: ldx,
                amount: 30,
                unit: "mg",
                sortOrder: 0,
                substanceUID: uid(ldx),
                productName: vyvanse,
                reminderTimesMinutes: [7 * 60 + 30],
            )
            let theanineMed = DailyDoseItem(
                substance: "L-Theanine",
                amount: 200,
                unit: "mg",
                sortOrder: 1,
                substanceUID: uid("L-Theanine"),
                reminderTimesMinutes: [7 * 60 + 30],
            )
            let vitDMed = DailyDoseItem(
                substance: "Vitamin D3",
                amount: 4_000,
                unit: "IU",
                sortOrder: 2,
                isBackgroundMed: true,
                substanceUID: uid("Vitamin D3"),
                isQuiet: true,
            )
            let bpcMed = DailyDoseItem(
                substance: "BPC-157",
                amount: 250,
                unit: "µg",
                route: .subcutaneous,
                sortOrder: 3,
                frequency: .specificDays,
                frequencyDays: [2, 3, 4, 5, 6],
                substanceUID: uid("BPC-157"),
                reminderTimesMinutes: [21 * 60],
                isQuiet: true,
            )
            let magMed = DailyDoseItem(
                substance: "Magnesium",
                amount: 400,
                unit: "mg",
                sortOrder: 4,
                isBackgroundMed: true,
                substanceUID: uid("Magnesium"),
                reminderTimesMinutes: [22 * 60],
                isQuiet: true,
            )
            for item in [vyvanseMed, theanineMed, vitDMed, bpcMed, magMed] {
                context.insert(item)
            }

            for daysAgo in (1 ... 30).reversed() {
                let weekday = cal.component(.weekday, from: day(daysAgo))
                let isWeekend = weekday == 1 || weekday == 7
                let start = at(daysAgo, 7, Int.random(in: 20 ... 45, using: &rng))
                let session = Session(startDate: start)
                context.insert(session)

                if !isWeekend || daysAgo <= 3 {
                    let med = storeDose(ldx, 30, "mg", at: start, tags: ["meds"], product: vyvanse, in: context)
                    med.session = session
                    let occ = RoutineOccurrence(
                        substance: vyvanseMed.substance,
                        substanceUID: vyvanseMed.substanceUID,
                        route: vyvanseMed.route,
                        dueDay: day(daysAgo),
                        slotMinutes: 7 * 60 + 30,
                    )
                    occ.state = .logged
                    occ.satisfyingEntryID = med.id
                    context.insert(occ)
                }

                let theanine = storeDose("L-Theanine", 200, "mg", at: start.addingTimeInterval(10 * 60), tags: ["stack"], in: context)
                theanine.session = session
                let morningCoffee = storeDose("Caffeine", 120, "mg", at: start.addingTimeInterval(15 * 60), tags: ["coffee"], in: context)
                morningCoffee.session = session

                // Mon/Wed/Fri nootropic spray on deep-work mornings.
                if [2, 4, 6].contains(weekday) {
                    let semax = storeDose("Semax", 0.6, "mg", route: .insufflation, at: start.addingTimeInterval(30 * 60), tags: ["nootropic"], in: context)
                    semax.session = session
                }

                // Afternoon espresso on heavier days to populate caffeine timing correlation.
                let afternoonCoffee = daysAgo.isMultiple(of: 3)
                if afternoonCoffee {
                    let pm = storeDose("Caffeine", 80, "mg", at: at(daysAgo, 14, 15), notes: "afternoon espresso", tags: ["coffee"], in: context)
                    pm.session = session
                }

                if daysAgo <= 14, !isWeekend {
                    let worked = afternoonCoffee ? 0 : 1
                    SessionNoteService.add(
                        to: session,
                        timestamp: start.addingTimeInterval(210 * 60),
                        text: afternoonCoffee
                            ? "Extra afternoon espresso pushed sleep back slightly."
                            : "Clean cognitive lift with steady resting HR.",
                        mood: 1,
                        energy: afternoonCoffee ? 2 : 1,
                        worked: worked,
                        kind: .checkIn,
                    )
                }
                session.refreshDoseBounds()

                // Quiet supplements + BPC-157 peptide protocol (not last night so morning pill stays Vyvanse).
                _ = storeDose("Vitamin D3", 4_000, "IU", at: start.addingTimeInterval(10 * 60), tags: ["supplement"], background: true, in: context)
                if !isWeekend, daysAgo >= 2, daysAgo <= 21 {
                    _ = storeDose("BPC-157", 250, "µg", route: .subcutaneous, at: at(daysAgo, 21, 0), tags: ["peptide"], in: context)
                }
                if daysAgo.isMultiple(of: 2) {
                    _ = storeDose("Magnesium", 400, "mg", at: at(daysAgo, 22, 0), tags: ["supplement"], background: true, in: context)
                }
                if [3, 8, 14, 21].contains(daysAgo) {
                    _ = storeDose("Melatonin", 0.5, "mg", route: .sublingual, at: at(daysAgo, 22, 30), tags: ["sleep"], in: context)
                }
            }

            if now >= at(0, 8, 1) {
                let start = at(0, 7, 30)
                let morning = Session(startDate: start)
                context.insert(morning)
                let med = storeDose(ldx, 30, "mg", at: start, tags: ["meds"], product: vyvanse, in: context)
                let coffee = storeDose("Caffeine", 120, "mg", at: at(0, 7, 45), notes: "double espresso", tags: ["coffee"], in: context)
                let theanine = storeDose("L-Theanine", 200, "mg", at: at(0, 7, 45), tags: ["stack"], in: context)
                let semax = storeDose("Semax", 0.6, "mg", route: .insufflation, at: at(0, 8, 0), tags: ["nootropic"], in: context)
                for entry in [med, coffee, theanine, semax] {
                    entry.session = morning
                }
                morning.refreshDoseBounds()
                _ = storeDose("Vitamin D3", 4_000, "IU", at: at(0, 7, 45), tags: ["supplement"], background: true, in: context)
            }

            let fill = at(14, 9, 0)
            let stock: [(String, String?, String, Double?, Double, Double, Double, String)] = [
                (ldx, vyvanse, "caps", 30, 1, 30, 7, "Vyvanse · 30 capsules"),
                ("L-Theanine", nil, "mg", nil, 200, 60 * 200, 10 * 200, "new bottle"),
                ("BPC-157", nil, "µg", nil, 250, 5_000, 1_000, "5 mg reconstituted vial"),
                ("Magnesium", nil, "mg", nil, 400, 60 * 400, 10 * 400, "glycinate"),
                ("Melatonin", nil, "mg", nil, 0.5, 40 * 0.5, 5 * 0.5, "sublingual"),
            ]
            for (order, item) in stock.enumerated() {
                context.insert(InventoryItem(
                    substance: item.0,
                    productName: item.1,
                    unit: item.2,
                    trackingStart: fill,
                    lowStockThreshold: item.6,
                    baselineQuantity: item.5,
                    doseSize: item.4,
                    unitStrengthMG: item.3,
                    manualEvents: [ManualEvent(kind: .initial, amount: item.5, date: fill, note: item.7, setsBaseline: true)],
                    sortOrder: order,
                ))
            }

            for (order, name) in [ldx, "Caffeine", "L-Theanine", "Semax", "BPC-157"].enumerated() {
                context.insert(FavoriteSubstance(substance: name, sortOrder: order, substanceUID: uid(name)))
            }
            for name in ["lisdexamfetamine", "caffeine", "l-theanine", "semax", "bpc-157", "melatonin", "magnesium", "vitamin d3"] {
                insertClassColor(name, in: context)
            }
            QuickLogManager.record([
                .init(substance: ldx, route: .oral, amount: 30, unit: "mg", substanceUID: uid(ldx), productName: vyvanse),
                .init(substance: "Caffeine", route: .oral, amount: 120, unit: "mg", substanceUID: uid("Caffeine")),
                .init(substance: "L-Theanine", route: .oral, amount: 200, unit: "mg", substanceUID: uid("L-Theanine")),
                .init(substance: "Semax", route: .insufflation, amount: 0.6, unit: "mg", substanceUID: uid("Semax")),
                .init(substance: "BPC-157", route: .subcutaneous, amount: 250, unit: "µg", substanceUID: uid("BPC-157")),
            ], fixedOrder: true, context: context, save: false)

            seedStoreDiary(
                context: context,
                now: now,
                seed: 20_261_228,
                clinician: "Dr. Patel",
                notes: [
                    "Resting HR stayed flat after cutting caffeine after 1 PM.",
                    "Sleep latency improved noticeably on BPC-157 + Magnesium nights.",
                    "Clean 5-hour focus block with Semax + L-Theanine.",
                    "Zero afternoon crash today.",
                ],
                questions: [
                    "Compare fasting lipids and liver panel against last quarter's bloodwork.",
                    "Review HR recovery trends from Apple Health.",
                ],
                showFocusLift: true,
            )
        }

        // MARK: - 3. HRT & Lab Calibration (`hrtStore`)

        /// Clean 90-day HRT + blood-test calibration fixture for the HRT Custom
        /// Product Page:
        /// - Estradiol Valerate 4 mg IM every 5 days + daily evening Progesterone 100 mg.
        /// - 3 trough Estradiol labs calibrating & narrowing the PK confidence band
        ///   + 2 companion suppressed Testosterone labs.
        /// - Morning matcha (`Caffeine 90 mg`) so Timeline & Journal look active at 9:41 AM.
        /// - Populates Hormone Levels, Injection Levels, Adherence, Inventory, and
        ///   Endocrinology Appointment (`Dr. Alvarez`).
        @MainActor
        static func seedHrtStore(context: ModelContext, now: Date) {
            var rng = SeededRNG(seed: 20_261_229)
            let cal = Calendar.current
            let today = cal.startOfDay(for: now)
            func day(_ daysAgo: Int) -> Date {
                cal.date(byAdding: .day, value: -daysAgo, to: today) ?? today
            }
            func at(_ daysAgo: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                cal.date(bySettingHour: hour, minute: minute, second: 0, of: day(daysAgo)) ?? day(daysAgo)
            }
            func uid(_ name: String) -> String? {
                SubstanceLibrary.substanceUID(for: name)
            }

            let e2Med = DailyDoseItem(
                substance: "Estradiol",
                amount: 4,
                unit: "mg",
                route: .intramuscular,
                sortOrder: 0,
                frequency: .everyNDays,
                frequencyIntervalDays: 5,
                startDate: day(90),
                substanceUID: uid("Estradiol"),
                saltForm: "Valerate",
                reminderTimesMinutes: [8 * 60 + 30],
            )
            let progMed = DailyDoseItem(
                substance: "Progesterone",
                amount: 100,
                unit: "mg",
                route: .oral,
                sortOrder: 1,
                substanceUID: uid("Progesterone"),
                reminderTimesMinutes: [22 * 60],
            )
            let vitDMed = DailyDoseItem(
                substance: "Vitamin D3",
                amount: 2_000,
                unit: "IU",
                sortOrder: 2,
                isBackgroundMed: true,
                substanceUID: uid("Vitamin D3"),
                isQuiet: true,
            )
            for item in [e2Med, progMed, vitDMed] {
                context.insert(item)
            }

            // 90 days of Estradiol Valerate 4 mg IM every 5 days (including today at 8:30 AM).
            var daysAgo = 90
            while daysAgo >= 0 {
                let jitterMin = daysAgo == 0 ? 0 : Int.random(in: -20 ... 20, using: &rng)
                let ts = at(daysAgo, 8, 30).addingTimeInterval(Double(jitterMin) * 60)
                if ts <= now {
                    let entry = storeDose("Estradiol", 4, "mg", route: .intramuscular, at: ts, tags: ["hrt"], saltForm: "Valerate", in: context)
                    if daysAgo > 0 {
                        let occ = RoutineOccurrence(
                            substance: e2Med.substance,
                            substanceUID: e2Med.substanceUID,
                            route: e2Med.route,
                            dueDay: day(daysAgo),
                            slotMinutes: 8 * 60 + 30,
                        )
                        occ.state = .logged
                        occ.satisfyingEntryID = entry.id
                        context.insert(occ)
                    }
                }
                daysAgo -= 5
            }

            // 28 days of evening Progesterone + light morning matcha for active Timeline context.
            for d in (1 ... 28).reversed() {
                if d != 12 {
                    let prog = storeDose("Progesterone", 100, "mg", at: at(d, 22, 0), tags: ["hrt"], in: context)
                    let occ = RoutineOccurrence(
                        substance: progMed.substance,
                        substanceUID: progMed.substanceUID,
                        route: progMed.route,
                        dueDay: day(d),
                        slotMinutes: 22 * 60,
                    )
                    occ.state = .logged
                    occ.satisfyingEntryID = prog.id
                    context.insert(occ)
                }
                if d <= 14 {
                    _ = storeDose("Caffeine", 80, "mg", at: at(d, 8, 15), tags: ["tea"], in: context)
                }
            }
            if now >= at(0, 8, 16) {
                _ = storeDose("Caffeine", 80, "mg", at: at(0, 8, 15), notes: "matcha latte", tags: ["tea"], in: context)
                _ = storeDose("Vitamin D3", 2_000, "IU", at: at(0, 8, 30), tags: ["supplement"], background: true, in: context)
            }

            // Three trough Estradiol blood draws for personal calibration + two suppressed T draws.
            context.insert(LabMeasurement(
                date: at(65, 8, 0),
                analyteKey: "estradiol",
                value: 148,
                inputUnit: "pg/mL",
                esterID: "estradiol_valerate",
            ))
            context.insert(LabMeasurement(
                date: at(35, 8, 0),
                analyteKey: "estradiol",
                value: 172,
                inputUnit: "pg/mL",
                esterID: "estradiol_valerate",
            ))
            context.insert(LabMeasurement(
                date: at(10, 8, 0),
                analyteKey: "estradiol",
                value: 184,
                inputUnit: "pg/mL",
                esterID: "estradiol_valerate",
            ))
            context.insert(LabMeasurement(
                date: at(65, 8, 0),
                analyteKey: "testosterone",
                value: 24,
                inputUnit: "ng/dL",
                excludedFromCalibration: true,
            ))
            context.insert(LabMeasurement(
                date: at(10, 8, 0),
                analyteKey: "testosterone",
                value: 18,
                inputUnit: "ng/dL",
                excludedFromCalibration: true,
            ))

            let fill = at(25, 9, 0)
            context.insert(InventoryItem(
                substance: "Estradiol",
                unit: "mg",
                trackingStart: fill,
                lowStockThreshold: 16,
                baselineQuantity: 80,
                doseSize: 4,
                manualEvents: [ManualEvent(kind: .initial, amount: 80, date: fill, note: "Valerate vial (40 mg/mL)", setsBaseline: true)],
                sortOrder: 0,
            ))
            context.insert(InventoryItem(
                substance: "Progesterone",
                unit: "mg",
                trackingStart: at(12, 9, 0),
                lowStockThreshold: 700,
                baselineQuantity: 3_000,
                doseSize: 100,
                manualEvents: [ManualEvent(kind: .initial, amount: 3_000, date: at(12, 9, 0), note: "30 capsules", setsBaseline: true)],
                sortOrder: 1,
            ))

            for (order, name) in ["Estradiol", "Progesterone", "Caffeine", "Vitamin D3"].enumerated() {
                context.insert(FavoriteSubstance(substance: name, sortOrder: order, substanceUID: uid(name)))
            }
            for name in ["estradiol", "progesterone", "caffeine", "vitamin d3"] {
                insertClassColor(name, in: context)
            }
            QuickLogManager.record([
                .init(substance: "Estradiol", route: .intramuscular, amount: 4, unit: "mg", substanceUID: uid("Estradiol"), saltForm: "Valerate"),
                .init(substance: "Progesterone", route: .oral, amount: 100, unit: "mg", substanceUID: uid("Progesterone")),
                .init(substance: "Caffeine", route: .oral, amount: 80, unit: "mg", substanceUID: uid("Caffeine")),
            ], fixedOrder: true, context: context, save: false)

            seedStoreDiary(
                context: context,
                now: now,
                seed: 20_261_230,
                clinician: "Dr. Alvarez",
                notes: [
                    "Energy stayed even all five days between injections.",
                    "Trough lab came back right on target at 184 pg/mL.",
                    "Progesterone before bed keeps sleep steady.",
                    "Zero trough dip before injection morning.",
                ],
                questions: [
                    "Trough estradiol settled at 184 pg/mL with T at 18 ng/dL — keep 4 mg every 5 days?",
                    "Order next metabolic and hormone panel in 3 months?",
                ],
                showFocusLift: false,
            )
        }
    }

#endif
