import Foundation
import SwiftData

#if DEBUG

    extension DemoData {
        /// One realistic week ending today. Fixed hours and doses so
        /// screenshots reproduce; every substance resolves in the bundled DB
        /// and draws a timeline curve, except the quiet magnesium supplement,
        /// which stays off the graphs by design. Goes through the same
        /// services the UI uses (session notes, quick-log recents, drink
        /// presets) so relationships come out the way a logged week would.
        ///
        /// `now` is injectable so a test can pin the time of day: today's
        /// morning doses exist only once 08:05 has passed, so the morning
        /// tail is "Active Now" and nothing is ever seeded in the future.
        static func seedWeek(context: ModelContext, now: Date = .now) {
            WeekSeed(context: context, now: now).run()
        }
    }

    /// The default seed's week, written in the order a week of logging
    /// would be: the meds, the mornings, the nights, three sessions, the
    /// stock they draw on, and the favorites and recents the logging left.
    private struct WeekSeed {
        private let context: ModelContext
        private let now: Date
        private let cal = Calendar.current
        private let today: Date

        // The med the week is built around, identified the way the med form
        // and the quick log identify a brand the user picked: the canonical
        // substance, plus the product word and the release form and isomer
        // that word names in the catalog.
        private let concerta = "Concerta"
        private let concertaSubstance = "Methylphenidate"
        private let concertaIsomer: String?
        private let concertaRelease: String?

        /// The beer the Friday drinks were logged from, as the quick-log
        /// recents record it.
        private struct Beer {
            let grams: Double
            let unit: String
            let volumeML: Double
            let abv: Double
            let name: String
            let emoji: String
        }

        init(context: ModelContext, now: Date) {
            self.context = context
            self.now = now
            today = cal.startOfDay(for: now)
            concertaIsomer = SubstanceLibrary.isomer(for: concerta)
            concertaRelease = SubstanceLibrary.releaseForm(for: concerta)
        }

        func run() {
            let (concertaMed, theanine) = seedMeds()
            seedMornings(concertaMed: concertaMed, theanine: theanine)
            seedNights()
            seedLakeEvening()
            let beer = seedFridayDrinks()
            seedForestWalk()
            seedInventory()
            seedFavoritesAndColors()
            recordRecents(beer: beer)
        }

        // MARK: Steps

        private func seedMeds() -> (concerta: DailyDoseItem, theanine: DailyDoseItem) {
            let concertaMed = DailyDoseItem(
                substance: concertaSubstance, amount: 36, unit: "mg", sortOrder: 0,
                substanceUID: uid(concertaSubstance), isomer: concertaIsomer, releaseForm: concertaRelease,
                productName: concerta, reminderTimesMinutes: [8 * 60],
            )
            let theanine = DailyDoseItem(
                substance: "L-Theanine", amount: 200, unit: "mg", sortOrder: 1,
                substanceUID: uid("L-Theanine"), reminderTimesMinutes: [8 * 60],
            )
            let magnesium = DailyDoseItem(
                substance: "Magnesium", amount: 350, unit: "mg", sortOrder: 2,
                isBackgroundMed: true, substanceUID: uid("Magnesium"), isQuiet: true, isAsNeeded: true,
            )
            for item in [concertaMed, theanine, magnesium] {
                context.insert(item)
            }
            return (concertaMed, theanine)
        }

        /// The two scheduled meds plus a coffee each morning. Past days also
        /// get their routine occurrence rows, satisfied by the dose that was
        /// logged, so adherence reads six of seven with today pending until 08:00.
        private func seedMornings(concertaMed: DailyDoseItem, theanine: DailyDoseItem) {
            for daysAgo in 1 ... 6 {
                morning(daysAgo, concertaMed: concertaMed, theanine: theanine)
            }
            if now >= at(0, 8, 6) {
                morning(0, concertaMed: concertaMed, theanine: theanine)
            }
        }

        /// Each benzo night is its own session: the clustering heuristic would
        /// otherwise chain a 23:30 dose into the next morning's meds.
        private func seedNights() {
            for (daysAgo, hour, minute, amount) in [(1, 23, 10, 1.0), (3, 23, 30, 0.5)] {
                let night = titledSession(nil, start: at(daysAgo, hour, minute))
                dose("Lorazepam", amount, "mg", at: night.startDate, notes: "sleep", tags: ["sleep"]).session = night
                night.refreshDoseBounds()
            }
            dose("Magnesium", 350, "mg", at: at(6, 22, 0), tags: ["supplement"], background: true)
        }

        /// Lake evening (−2): psilocybin, notes end to end.
        private func seedLakeEvening() {
            let lake = titledSession("Lake evening", start: at(2, 19, 30), checkIns: true)
            dose("Psilocybin mushrooms", 2.5, "g", at: lake.startDate, tags: ["trip"]).session = lake
            note(
                lake,
                plus: 40,
                "warm stomach, yawning. music sounds wider.",
                shulgin: 1,
                mood: 1,
                energy: 0,
                ["warmth", "body load"],
            )
            note(
                lake,
                plus: 80,
                "patterns in the wood grain, everything a bit funny. lake is very still.",
                shulgin: 2,
                mood: 2,
                energy: 0,
                worked: 1,
                ["geometric imagery", "euphoria"],
                heartRate: 82,
                kind: .checkIn,
            )
            note(
                lake,
                plus: 150,
                "peak. the water is breathing and I lost twenty minutes just looking at it. very happy, want to walk.",
                shulgin: 3,
                mood: 2,
                energy: 1,
                ["geometric imagery", "euphoria", "time distortion"],
                heartRate: 88,
            )
            note(
                lake,
                plus: 300,
                "mostly back. tired in the good way. tea, then bed.",
                shulgin: 1,
                mood: 1,
                energy: -1,
                ["fatigue"],
                heartRate: 70,
                kind: .checkIn,
            )
            SessionNoteService.setSummary("gentle the whole way. same dose next time, earlier start.", for: lake)
            lake.refreshDoseBounds()
        }

        /// Friday drinks (−4): an espresso and three beers from the preset.
        private func seedFridayDrinks() -> Beer {
            let alcohol = ByVolumeCatalog.capability(forAnyOf: ["Alcohol"])
            if let alcohol {
                CustomDrinkPreset.seedIfNeeded(for: "Alcohol", capability: alcohol, context: context)
            }
            let beer = (try? context.fetch(FetchDescriptor<CustomDrinkPreset>(
                predicate: #Predicate { $0.substanceName == "alcohol" },
                sortBy: [SortDescriptor(\.sortOrder)],
            )))?.first
            let beerML = beer?.volumeML ?? 330
            let beerABV = beer?.strengthABV ?? 5
            let beerGrams = alcohol?.canonicalAmount(volumeML: beerML, strength: beerABV)
                ?? ByVolumeDosing.grams(volumeML: beerML, abv: beerABV)
            let beerName = beer?.name ?? "Beer"
            let beerUnit = alcohol?.canonicalUnit ?? "g"
            let drinks = titledSession("Friday drinks", start: at(4, 19, 0))
            dose("Caffeine", 60, "mg", at: drinks.startDate, notes: "espresso before heading out", tags: ["coffee"]).session = drinks
            for (hour, minute) in [(20, 0), (21, 15), (22, 30)] {
                dose(
                    "Alcohol",
                    beerGrams,
                    beerUnit,
                    at: at(4, hour, minute),
                    tags: ["drinks"],
                    volumeML: beerML,
                    abv: beerABV,
                    drinkName: beerName,
                ).session = drinks
            }
            drinks.refreshDoseBounds()
            return Beer(
                grams: beerGrams, unit: beerUnit, volumeML: beerML, abv: beerABV,
                name: beerName, emoji: beer?.emoji ?? "🍺",
            )
        }

        /// Forest walk (−5): LSD, three notes.
        private func seedForestWalk() {
            let forest = titledSession("Forest walk", start: at(5, 14, 0), checkIns: true)
            dose("LSD", 100, "µg", route: .sublingual, at: forest.startDate, tags: ["trip"]).session = forest
            note(
                forest,
                plus: 50,
                "tab under the tongue for twenty minutes, now walking. slight jitter, colors a notch up.",
                shulgin: 1,
                mood: 1,
                energy: 1,
                worked: 0,
                ["color saturation enhancement", "restlessness"],
            )
            note(
                forest,
                plus: 120,
                "trees doing the thing. moss looks like it's breathing. laughed a full minute at a squirrel.",
                shulgin: 3,
                mood: 3,
                energy: 1,
                ["drifting", "euphoria", "pattern recognition enhancement"],
                heartRate: 90,
                kind: .checkIn,
            )
            note(
                forest,
                plus: 270,
                "sat on a log for an hour. thinking about work in a way that felt kind for once.",
                shulgin: 2,
                mood: 2,
                energy: -1,
                ["introspection enhancement", "time dilation"],
            )
            SessionNoteService.setSummary("long, clear, mostly kind. 100 µg is the right amount for a walk.", for: forest)
            forest.refreshDoseBounds()
        }

        /// Stock is a replay over doses newer than `trackingStart`, so the
        /// fill sizes are chosen to land on round counts after the week's
        /// consumption: 21 Concerta tablets left of a 28-tablet box, 60
        /// theanine caps, 8 lorazepam tablets, 40 caffeine tablets, 90
        /// magnesium caps. Concerta is counted in tablets at its 36 mg
        /// strength, the way a scanned box adds it.
        private func seedInventory() {
            let fill = at(7, 9, 0)
            // The Concerta box is its own item, named by its product, so it
            // counts only Concerta doses and reads "Concerta" in every list.
            let stock: [(name: String, product: String?, unit: String, strength: Double?, doseSize: Double, initial: Double, threshold: Double, note: String)] = [
                (concertaSubstance, concerta, "tabs", 36, 1, 28, 7, "\(concerta) · 28 tablets"),
                ("L-Theanine", nil, "mg", nil, 200, 67 * 200, 10 * 200, "new bottle"),
                ("Lorazepam", nil, "mg", nil, 1, 9.5, 2, "pharmacy refill"),
                ("Caffeine", nil, "mg", nil, 90, 47 * 90 + 60, 5 * 90, "new bottle"),
                ("Magnesium", nil, "mg", nil, 350, 91 * 350, 10 * 350, "new bottle"),
            ]
            for (order, item) in stock.enumerated() {
                context.insert(InventoryItem(
                    substance: item.name, productName: item.product, unit: item.unit, trackingStart: fill,
                    lowStockThreshold: item.threshold, baselineQuantity: item.initial, doseSize: item.doseSize,
                    unitStrengthMG: item.strength,
                    manualEvents: [ManualEvent(kind: .initial, amount: item.initial, date: fill, note: item.note, setsBaseline: true)],
                    sortOrder: order,
                ))
            }
        }

        private func seedFavoritesAndColors() {
            for (order, name) in ["Psilocybin mushrooms", "LSD", "Caffeine", "Lorazepam"].enumerated() {
                context.insert(FavoriteSubstance(substance: name, sortOrder: order, substanceUID: uid(name)))
            }
            let colored = [
                "methylphenidate", "l-theanine", "caffeine", "lorazepam",
                "psilocybin mushrooms", "lsd", "alcohol", "magnesium",
            ]
            for name in colored {
                DemoData.insertClassColor(name, in: context)
            }
        }

        /// Chips are normally minted at log time; seeded entries bypass that
        /// path, so record the week's doses the way a log would.
        private func recordRecents(beer: Beer) {
            QuickLogManager.record([
                recent(concertaSubstance, 36, "mg", product: concerta),
                recent("L-Theanine", 200, "mg"),
                recent("Caffeine", 90, "mg"),
                recent("Lorazepam", 1, "mg"),
                recent("Psilocybin mushrooms", 2.5, "g"),
                recent("LSD", 100, "µg", route: .sublingual),
                recent(
                    "Alcohol",
                    beer.grams,
                    beer.unit,
                    volumeML: beer.volumeML,
                    abv: beer.abv,
                    drinkName: beer.name,
                    emoji: beer.emoji,
                ),
                recent("Magnesium", 350, "mg"),
            ], fixedOrder: true, context: context, save: false)
        }

        // MARK: Helpers

        private func day(_ daysAgo: Int) -> Date {
            cal.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        }

        private func at(_ daysAgo: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: day(daysAgo)) ?? day(daysAgo)
        }

        private func uid(_ name: String) -> String? {
            SubstanceLibrary.substanceUID(for: name)
        }

        @discardableResult
        private func dose(
            _ name: String, _ amount: Double, _ unit: String, route: RouteOfAdministration = .oral,
            at timestamp: Date, notes: String? = nil, tags: [String] = [], background: Bool = false,
            volumeML: Double? = nil, abv: Double? = nil, drinkName: String? = nil, product: String? = nil,
        ) -> DoseEntry {
            let isomer = product.flatMap(SubstanceLibrary.isomer(for:))
            let release = product.flatMap(SubstanceLibrary.releaseForm(for:))
            let entry = DoseEntry(
                substance: name, amount: amount, unit: unit, route: route,
                isomer: isomer, releaseForm: release, productName: product, substanceUID: uid(name),
                displayNameSnapshot: product == nil
                    ? nil : DoseTitle.snapshot(canonicalName: name, isomer: isomer, releaseForm: release),
                timestamp: timestamp, notes: notes, tags: tags, isBackgroundMed: background,
                volumeML: volumeML, abv: abv, drinkName: drinkName,
            )
            context.insert(entry)
            return entry
        }

        /// A descriptor resolved by its vocabulary name at seed time, so the
        /// fixture never carries a concept id the bundled vocabulary might
        /// not know. An unmatched name is dropped and reported.
        private func descriptor(_ name: String) -> String? {
            let want = SubjectiveEffectOntology.normalize(name)
            guard let hit = SubjectiveEffectOntology.shared.search(name, limit: 1).first,
                  SubjectiveEffectOntology.normalize(hit.concept.name) == want
            else {
                print("DemoData: no subjective-effect concept named '\(name)'")
                return nil
            }
            return hit.concept.id
        }

        private func note(
            _ session: Session, plus minutes: Double, _ text: String,
            shulgin: Int? = nil, mood: Int? = nil, energy: Int? = nil, worked: Int? = nil,
            _ descriptors: [String] = [], heartRate: Double? = nil, kind: SessionNote.Kind = .observation,
        ) {
            SessionNoteService.add(
                to: session, timestamp: session.startDate.addingTimeInterval(minutes * 60), text: text,
                shulgin: shulgin, mood: mood, energy: energy, worked: worked,
                descriptors: descriptors.compactMap(descriptor), heartRate: heartRate, kind: kind,
            )
        }

        private func titledSession(_ title: String?, start: Date, checkIns: Bool = false) -> Session {
            let session = Session(startDate: start, title: title)
            if checkIns {
                session.checkInIntervalMinutes = CheckInScheduler.Cadence.everyHour.storedMinutes
                session.checkInOffered = true
            }
            context.insert(session)
            return session
        }

        private func recent(
            _ name: String, _ amount: Double, _ unit: String, route: RouteOfAdministration = .oral,
            volumeML: Double? = nil, abv: Double? = nil, drinkName: String? = nil, emoji: String? = nil,
            product: String? = nil,
        ) -> QuickLogManager.LoggedDose {
            QuickLogManager.LoggedDose(
                substance: name, route: route, amount: amount, unit: unit,
                volumeML: volumeML, abv: abv, drinkName: drinkName, emoji: emoji, substanceUID: uid(name),
                isomer: product.flatMap(SubstanceLibrary.isomer(for:)),
                releaseForm: product.flatMap(SubstanceLibrary.releaseForm(for:)), productName: product,
            )
        }

        private func morning(_ daysAgo: Int, concertaMed: DailyDoseItem, theanine: DailyDoseItem) {
            let med = dose(concertaSubstance, 36, "mg", at: at(daysAgo, 8, 0), tags: ["meds"], product: concerta)
            let supplement = dose("L-Theanine", 200, "mg", at: at(daysAgo, 8, 5), tags: ["meds"])
            dose("Caffeine", 90, "mg", at: at(daysAgo, 8, 5), notes: daysAgo == 0 ? "flat white" : nil, tags: ["coffee"])
            guard daysAgo > 0 else { return }
            for (item, entry) in [(concertaMed, med), (theanine, supplement)] {
                let occurrence = RoutineOccurrence(
                    substance: item.substance, substanceUID: item.substanceUID,
                    route: item.route, dueDay: day(daysAgo), slotMinutes: 8 * 60,
                )
                occurrence.state = .logged
                occurrence.satisfyingEntryID = entry.id
                context.insert(occurrence)
            }
        }
    }

#endif
