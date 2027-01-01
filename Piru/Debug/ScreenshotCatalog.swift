#if DEBUG
    import SwiftUI

    /// Every screen the screenshot tour can capture, each with the moves that
    /// stage it, and the selection of a pass from launch-argument names.
    @MainActor
    enum ScreenshotCatalog {
        private typealias Stage = ScreenshotTour.Stage

        /// One screen the tour can capture. Its file is numbered by its place
        /// in ``catalog``, so a name is stable when only a subset is captured.
        struct Screen {
            let name: String
            /// The persona whose seed this screen shows; `nil` for a screen every
            /// persona fills. A pass under another persona leaves it out.
            var persona: String?
            /// The named set this screen belongs to, selectable as a whole.
            var set: ScreenSet?
            /// The control state the screen is staged in, in words: the range,
            /// filter or mode selected and how far it is scrolled.
            var state: String?
            let stage: @MainActor (ScreenshotTour.Stage) async -> Void
        }

        /// Screens selectable by one name in `-piruScreenshotScreens`.
        enum ScreenSet: String {
            /// Chart screens whose content comes from the journal: one pass per persona.
            case charts
            /// Chart screens drawn from the substance catalog alone: one pass.
            case chartsStatic = "charts-static"
            /// First-run onboarding screens; also included in the default `all` pass.
            case onboarding

            /// Whether screens in this set are captured by `-piruScreenshotScreens all`.
            var inDefaultAll: Bool {
                self == .onboarding
            }
        }

        /// Every screen, in capture order. Names are the file names.
        static let catalog: [Screen] = screens + diaryScreens + moreScreens + onboardingScreens + chartScreens + storeScreens + recentScreens

        private static let screens: [Screen] = [
            Screen(name: "journal") { stage in
                stage.grouping(.timeline)
                stage.tab(.journal)
            },
            Screen(name: "journal-days") { stage in
                stage.grouping(.byDay)
                stage.tab(.journal)
            },
            Screen(name: "timeline") { stage in
                stage.grouping(.timeline)
                await stage.push(.timeline, in: .journal)
            },
            Screen(name: "session") { stage in
                guard let id = stage.sessionID(titled: "Lake evening") else { return }
                stage.prepareMechanisticWait()
                await stage.push(.session(id: id), in: .journal)
                await stage.waitForMechanistic()
            },
            Screen(name: "entry") { stage in
                guard let entry = stage.newestEntry(of: "Methylphenidate")
                    ?? stage.newestEntry(of: "Lisdexamfetamine")
                    ?? stage.newestEntry(of: "Estradiol")
                else { return }
                stage.tab(.journal)
                stage.present(.entryDetail(timestamp: entry.timestamp, id: entry.id))
            },
            Screen(name: "quicklog") { stage in
                stage.tab(.journal)
                stage.present(.quickLog(routine: MedTimeGroup.morning.slug))
            },
            Screen(name: "quicklog-substance") { stage in
                stage.tab(.journal)
                stage.present(.quickLog(routine: nil, prefillSubstance: "Caffeine"))
            },
            Screen(name: "library") { stage in
                stage.library()
            },
            Screen(name: "search") { stage in
                stage.tab(.search)
            },
            Screen(name: "search-results") { stage in
                // Entering Search from Journal seeds the Journal scope; from
                // Tools it searches the catalog.
                stage.tab(.tools)
                stage.tab(.search)
                await stage.search("ket")
            },
            Screen(name: "substance-mdma") { stage in
                await stage.push(.substance(name: "MDMA"), in: .tools)
            },
            Screen(name: "substance-mdma-pharmacology") { stage in
                await stage.push(.substanceData(name: "MDMA", section: .pharmacology), in: .tools)
            },
            Screen(name: "substance-ketamine") { stage in
                await stage.push(.substance(name: "Ketamine"), in: .tools)
            },
            Screen(name: "substance-ketamine-chemistry") { stage in
                await stage.push(.substanceData(name: "Ketamine", section: .chemistry), in: .tools)
            },
            Screen(name: "substance-methylphenidate") { stage in
                await stage.push(.substance(name: "Methylphenidate"), in: .tools)
            },
            Screen(name: "tools") { stage in
                stage.tab(.tools)
            },
            Screen(name: "my-meds") { stage in
                await stage.push(.myMeds, in: .tools)
            },
            Screen(name: "inventory") { stage in
                await stage.push(.tool(.inventory), in: .tools)
            },
            Screen(name: "interactions") { stage in
                stage.interaction(["Alcohol", "Lorazepam"])
                await stage.push(.tool(.interactions), in: .tools)
            },
            Screen(name: "half-life") { stage in
                stage.calculator("Caffeine")
                await stage.push(.tool(.calculator), in: .tools)
            },
            Screen(name: "insights") { stage in
                stage.tab(.insights)
            },
            Screen(name: "stats") { stage in
                await stage.push(.insight(.usage), in: .insights)
            },
            Screen(name: "adherence") { stage in
                await stage.push(.insight(.adherence), in: .insights)
            },
            Screen(name: "modeled-levels") { stage in
                await stage.push(.insightGroup(.inYourBody), in: .insights)
            },
            Screen(name: "tolerance") { stage in
                await stage.push(.insight(.tolerance), in: .insights)
            },
            Screen(name: "receptor-load") { stage in
                await stage.push(.insight(.receptorLoad), in: .insights)
            },
            Screen(name: "skins") { stage in
                stage.tab(.journal)
                stage.present(.skins)
            },
            Screen(name: "skins-studio") { stage in
                SkinsStudioShot.wanted = true
                stage.tab(.journal)
                stage.present(.skins)
            },
            Screen(name: "settings") { stage in
                stage.tab(.journal)
                stage.present(.settings)
            },
            // New screens go last: a file's number is its place in this list,
            // so an insertion renumbers every capture after it.
            Screen(name: "quicklog-concerta") { stage in
                stage.dockSearch("Concerta")
                stage.tab(.journal)
                stage.present(.quickLog(routine: nil))
            },
            // The sheet forms of My Meds, a med, and a stocked item: on iPad
            // each is a portrait panel, where the pushed screens fill a
            // landscape-wide canvas.
            Screen(name: "my-meds-sheet") { stage in
                stage.tab(.tools)
                stage.present(.dailyDoseSettings)
            },
            Screen(name: "med-concerta") { stage in
                guard let med = stage.med(product: "Concerta") else { return }
                stage.tab(.tools)
                stage.present(.dailyDoseSettings)
                await stage.settleSheet()
                stage.pushInSheet(.medDetail(identityKey: med.identityKey, sortOrder: med.sortOrder))
            },
            Screen(name: "inventory-concerta") { stage in
                guard let item = stage.inventoryItem(of: "Methylphenidate") else { return }
                stage.tab(.tools)
                stage.present(.inventoryItemEdit(id: item.id))
            },
            // Empty under the default `week` persona; capture it with
            // `pipeline/screenshots.py --persona transfemHRT` to see the curves.
            Screen(name: "hormone-levels") { stage in
                await stage.push(.insight(.hormoneLevels), in: .insights)
            },
            Screen(name: "profiles") { stage in
                stage.tab(.journal)
                stage.present(.profiles)
            },
            // `sharedNight` seeds Alice and Bob and the night the three of them
            // shared: `pipeline/screenshots.py --persona sharedNight`.
            Screen(name: "shared-session", persona: "sharedNight") { stage in
                guard let id = stage.sessionID(titled: "Kitchen disco") else { return }
                await stage.push(.session(id: id), in: .journal)
            },
            Screen(name: "shared-peek", persona: "sharedNight") { stage in
                guard let session = stage.session(titled: "Kitchen disco"),
                      let experience = session.sharedExperienceID,
                      let other = ProfileDirectory.shared.profiles.first(where: { !$0.isOwner })
                else { return }
                await stage.push(.session(id: session.id), in: .journal)
                stage.present(.sharedSessionPeek(experienceID: experience, profileID: other.id))
            },
            Screen(name: "add-people", persona: "sharedNight") { stage in
                guard let id = stage.sessionID(titled: "Kitchen disco") else { return }
                await stage.push(.session(id: id), in: .journal)
                stage.present(.addPeople(sessionID: id))
            },
            Screen(name: "dose-sources-mdma") { stage in
                await stage.push(.substance(name: "MDMA"), in: .tools)
                stage.present(.doseSources(substance: "MDMA", route: .oral))
            },
            // The session the newest stimulant dose belongs to: a morning of meds,
            // coffee and a supplement, the store listing's session view.
            Screen(name: "session-morning") { stage in
                guard let id = (stage.newestEntry(of: "Methylphenidate")
                    ?? stage.newestEntry(of: "Lisdexamfetamine")
                    ?? stage.newestEntry(of: "Caffeine"))?.session?.id
                else { return }
                stage.prepareMechanisticWait()
                await stage.push(.session(id: id), in: .journal)
                await stage.waitForMechanistic()
            },
            // Tools ▸ Identify a Box with the Concerta fixture resolved: the
            // store listing's box-scan image.
            Screen(name: "identify-box") { stage in
                ScanFixtures.tourFixture = "concerta"
                await stage.push(.tool(.identify), in: .tools)
            },
            // The shared night with Show Everyone on Graph on: Alice's and Bob's
            // curves beside the owner's, and the chips that switch each person.
            // `pipeline/screenshots.py --persona sharedNight`.
            Screen(name: "shared-everyone", persona: "sharedNight") { stage in
                guard let id = stage.sessionID(titled: "Kitchen disco") else { return }
                stage.setShared(.sessionGraphEveryone, true)
                await stage.push(.session(id: id), in: .journal)
            },
        ]

        private static let diaryScreens: [Screen] = {
            #if os(Android)
                []
            #else
                [
                    Screen(name: "wardrobe") { stage in
                        WardrobeShelf.staged = nil
                        OutfitStore.shared.outfit = .first
                        await stage.push(.wardrobe, in: .tools)
                    },
                    // One shelf open, with the colors and styles of a worn piece. The pictures
                    // show the earned track and Pro's collections: what 1.20 offers everyone.
                    Screen(name: "wardrobe-colors") { stage in
                        WardrobeShelf.staged = .head
                        OutfitStore.shared.outfit = Outfit(pieces: ["cap", "heartglasses", "stethoscope", "cattail"], choices: ["cap": .init(color: "Lilac")])
                        await stage.push(.wardrobe, in: .tools)
                    },
                    Screen(name: "diary") { stage in
                        OutfitStore.shared.outfit = Outfit(pieces: ["ribbon", "catears", "cattail"])
                        await stage.push(.diary, in: .tools)
                    },
                    Screen(name: "diary-review") { stage in
                        await stage.push(.diaryReview, in: .insights)
                    },
                    Screen(name: "appointment") { stage in
                        await stage.push(.appointment, in: .insights)
                    },
                    Screen(name: "focus") { stage in
                        OutfitStore.shared.outfit = Outfit(pieces: ["glasses", "nightcap"])
                        OutfitStore.shared.outfit.scenery = MascotScenery.library.rawValue
                        await stage.push(.focus, in: .tools)
                    },
                    Screen(name: "share-piru") { stage in
                        OutfitStore.shared.outfit = Outfit(pieces: ["ribbon", "sparkles", "angel", "bowtie"])
                        OutfitStore.shared.outfit.scenery = MascotScenery.rain.rawValue
                        stage.tab(.journal)
                        stage.present(.sharePiru)
                    },
                    Screen(name: "app-icons") { stage in
                        stage.tab(.journal)
                        stage.present(.appIcons)
                    },
                    Screen(name: "club") { stage in
                        OutfitStore.shared.outfit = Outfit(pieces: ["crown", "cape", "pearls"])
                        OutfitStore.shared.outfit.scenery = MascotScenery.stars.rawValue
                        stage.tab(.journal)
                        stage.present(.club())
                    },
                ]
            #endif
        }()

        /// Tools, Insights, Library, Settings sub-screens, and utility sheets
        /// beyond the initial store-listing catalog.
        private static let moreScreens: [Screen] = [
            // Tools
            Screen(name: "steady-state") { stage in
                stage.calculator("Sertraline")
                await stage.push(.tool(.steadyState), in: .tools)
            },
            Screen(name: "injection-levels") { stage in
                await stage.push(.tool(.injectionLevels), in: .tools)
            },
            Screen(name: "solution-math") { stage in
                await stage.push(.tool(.volumetric), in: .tools)
            },
            Screen(name: "recovery-guide") { stage in
                await stage.push(.tool(.recovery), in: .tools)
            },
            Screen(name: "pharma-search") { stage in
                await stage.push(.tool(.pharma), in: .tools)
            },
            Screen(name: "receptor-search") { stage in
                stage.receptorTarget("5-HT2A")
                await stage.push(.tool(.receptorSearch), in: .tools)
            },
            Screen(name: "ceiling-effect") { stage in
                await stage.push(.tool(.ceiling), in: .tools)
            },
            Screen(name: "benzo-equivalence") { stage in
                await stage.push(.tool(.benzoEquivalence), in: .tools)
            },
            Screen(name: "opioid-equivalence") { stage in
                await stage.push(.tool(.opioidEquivalence), in: .tools)
            },
            Screen(name: "tolerance-info") { stage in
                await stage.push(.tool(.toleranceInfo), in: .tools)
            },
            Screen(name: "drug-classes") { stage in
                await stage.push(.tool(.drugClasses), in: .tools)
            },
            Screen(name: "drug-class-detail") { stage in
                await stage.push(.drugClass(slug: "amphetamine-monoamine-releasers"), in: .tools)
            },
            Screen(name: "effect-glossary") { stage in
                await stage.push(.tool(.effects), in: .tools)
            },
            Screen(name: "data-storage") { stage in
                await stage.push(.dataStorage, in: .tools)
            },
            // Insights
            Screen(name: "patterns") { stage in
                await stage.push(.insight(.patterns), in: .insights)
            },
            Screen(name: "felt-patterns") { stage in
                await stage.push(.insight(.feltPatterns), in: .insights)
            },
            Screen(name: "reports") { stage in
                await stage.push(.insight(.reports), in: .insights)
            },
            Screen(name: "tolerance-receptors") { stage in
                await stage.push(.insightGroup(.toleranceReceptors), in: .insights)
            },
            // Library & substance detail
            Screen(name: "library-medical") { stage in
                stage.libraryMode(.medical)
                stage.library()
            },
            Screen(name: "library-category") { stage in
                await stage.push(.libraryCategory(.stimulant), in: .tools)
            },
            Screen(name: "substance-mdma-sources") { stage in
                await stage.push(.substanceData(name: "MDMA", section: .sources), in: .tools)
            },
            Screen(name: "library-custom") { stage in
                await stage.push(.libraryCustom, in: .tools)
            },
            Screen(name: "library-units") { stage in
                await stage.push(.libraryUnits, in: .tools)
            },
            Screen(name: "library-colors") { stage in
                await stage.push(.libraryColors, in: .tools)
            },
            // Inventory, session & utility sheets
            Screen(name: "inventory-detail") { stage in
                guard let item = stage.inventoryItem(of: "Methylphenidate")
                    ?? stage.inventoryItem(of: "Lisdexamfetamine")
                    ?? stage.inventoryItem(of: "Estradiol")
                else { return }
                await stage.push(.inventoryItem(id: item.id), in: .tools)
            },
            Screen(name: "help") { stage in
                stage.tab(.journal)
                stage.present(.help)
            },
            Screen(name: "source-priority") { stage in
                stage.tab(.journal)
                stage.present(.sourcePriority)
            },
            Screen(name: "personalize-substance") { stage in
                await stage.push(.substance(name: "Methylphenidate"), in: .tools)
                await stage.settleSheet()
                stage.present(.personalizeSubstance(name: "Methylphenidate"))
            },
            Screen(name: "session-note-editor") { stage in
                guard let id = stage.sessionID(titled: "Lake evening") else { return }
                await stage.push(.session(id: id), in: .journal)
                stage.present(.sessionNoteEditor(sessionID: id))
            },
            Screen(name: "share-session") { stage in
                guard let id = stage.sessionID(titled: "Lake evening") else { return }
                await stage.push(.session(id: id), in: .journal)
                stage.present(.shareSession(sessionID: id))
            },
            Screen(name: "pairing") { stage in
                stage.setOwnerName("Alex")
                stage.tab(.journal)
                stage.present(.pairing())
            },
            Screen(name: "sync-connect") { stage in
                stage.tab(.journal)
                stage.present(.syncAddDevice)
            },
            // Settings sub-screens
            Screen(name: "settings-notifications") { stage in
                stage.settingsScreen(.notifications)
            },
            Screen(name: "settings-journal") { stage in
                stage.settingsScreen(.journal)
            },
            Screen(name: "settings-privacy") { stage in
                stage.settingsScreen(.privacy)
            },
            Screen(name: "settings-tabs") { stage in
                stage.settingsScreen(.tabs)
            },
            Screen(name: "settings-your-body") { stage in
                stage.settingsScreen(.yourBody)
            },
            Screen(name: "settings-about") { stage in
                stage.settingsScreen(.about)
            },
        ]

        /// First-run onboarding screens and the pre-filled Quick Log landings
        /// they open into.
        private static let onboardingScreens: [Screen] = {
            let concerta = MedicationChoice(substance: "Methylphenidate", productName: "Concerta")
            var concertaReady = concerta
            concertaReady.scannedAmount = 36
            return [
                Screen(name: "onboarding-start", set: .onboarding) { stage in
                    stage.onboarding()
                },
                Screen(name: "onboarding-start-selected", set: .onboarding) { stage in
                    stage.onboarding(selected: [.medication, .everythingElse])
                },
                Screen(name: "onboarding-library-mode", set: .onboarding) { stage in
                    stage.onboarding(path: [.libraryMode([.medication, .everythingElse])])
                },
                Screen(name: "onboarding-forms", set: .onboarding) { stage in
                    stage.onboarding(path: [.forms])
                },
                Screen(name: "onboarding-pick-medication", set: .onboarding) { stage in
                    stage.onboarding(path: [.pick(.medication)])
                },
                Screen(name: "onboarding-pick-supplements", set: .onboarding) { stage in
                    stage.onboarding(path: [.pick(.supplements)])
                },
                Screen(name: "onboarding-pick-hormones", set: .onboarding) { stage in
                    stage.onboarding(path: [.pick(.hormones)])
                },
                Screen(name: "onboarding-setup", set: .onboarding) { stage in
                    stage.onboarding(path: [.pick(.medication), .setup(concerta, .medication)])
                },
                Screen(name: "onboarding-setup-ready", set: .onboarding) { stage in
                    stage.onboarding(path: [.pick(.medication), .setup(concertaReady, .medication)])
                },
                Screen(name: "onboarding-quicklog-caffeine", set: .onboarding) { stage in
                    stage.tab(.journal)
                    stage.present(.quickLog(routine: nil, prefillSubstance: "Caffeine"))
                    await stage.settleSheet()
                },
                Screen(name: "onboarding-quicklog-alcohol", set: .onboarding) { stage in
                    stage.tab(.journal)
                    stage.present(.quickLog(routine: nil, prefillSubstance: "Alcohol"))
                    await stage.settleSheet()
                },
                Screen(name: "onboarding-quicklog-cigarette", set: .onboarding) { stage in
                    stage.tab(.journal)
                    stage.present(.quickLog(
                        routine: nil,
                        prefillSubstance: "Nicotine",
                        prefillDose: DosePrefill(unit: "cigarettes"),
                        prefillRoute: .inhalation,
                    ))
                    await stage.settleSheet()
                },
                Screen(name: "onboarding-quicklog-vape", set: .onboarding) { stage in
                    stage.tab(.journal)
                    stage.present(.quickLog(
                        routine: nil,
                        prefillSubstance: "Nicotine",
                        prefillDose: DosePrefill(unit: "vape"),
                        prefillRoute: .inhalation,
                    ))
                    await stage.settleSheet()
                },
                Screen(name: "onboarding-sources", set: .onboarding) { stage in
                    stage.onboarding(path: [.sources])
                },
                Screen(name: "onboarding-steps", set: .onboarding) { stage in
                    stage.onboarding(path: [.sources, .steps(.psychonautWiki)])
                },
                Screen(name: "onboarding-sync", set: .onboarding) { stage in
                    stage.onboarding(path: [.sources, .sync])
                },
                Screen(name: "onboarding-arrived", set: .onboarding) { stage in
                    stage.onboarding(path: [.sources, .arrived])
                    await stage.waitWhileLoading()
                },
            ]
        }()

        /// Every chart surface, in each state a reviewer must see: each range,
        /// filter and mode, the parts below the fold (`-pN` is N − 1 screens
        /// down), and a selected point where the chart offers one.
        private static let chartScreens: [Screen] = [
            chart("chart-journal-timeline", state: "Journal, Timeline grouping, curves off") { stage in
                stage.grouping(.timeline)
                stage.tab(.journal)
            },
            chart("chart-journal-timeline-curves", state: "Journal, Timeline grouping, Show Curves on") { stage in
                stage.grouping(.timeline)
                stage.setShared(.timelinePKCurves, true)
                stage.tab(.journal)
            },
            chart("chart-journal-days", state: "Journal, Days grouping (Active Now graph when a dose is active)") { stage in
                stage.grouping(.byDay)
                stage.tab(.journal)
            },
            chart("chart-session", pages: 4, state: "the session with the most doses") { stage in
                guard let id = stage.busiestSession()?.id else { return }
                await stage.push(.session(id: id), in: .journal)
            },
            chart("chart-entry", pages: 2, state: "the newest entry's detail sheet") { stage in
                guard let entry = stage.newestEntry() else { return }
                stage.tab(.journal)
                stage.present(.entryDetail(timestamp: entry.timestamp, id: entry.id))
            },
            chart("chart-insights", pages: 3, state: "Insights tab") { stage in
                stage.tab(.insights)
            },
            chart("chart-stats-7d", state: "Usage, range 7D, Common doses, all substances") { stage in
                await stage.usage(range: .sevenDays)
            },
            chart("chart-stats-30d", pages: 12, state: "Usage, range 30D, Common doses, all substances") { stage in
                await stage.usage(range: .thirtyDays)
            },
            chart("chart-stats-90d", state: "Usage, range 90D, Common doses, all substances") { stage in
                await stage.usage(range: .ninetyDays)
            },
            chart("chart-stats-1y", state: "Usage, range 1Y, Common doses, all substances") { stage in
                await stage.usage(range: .oneYear)
            },
            chart("chart-stats-all", pages: 14, state: "Usage, range All, Common doses, all substances") { stage in
                await stage.usage(range: .all)
            },
            chart("chart-stats-sections", state: "Usage, range 30D, Edit Sections open") { stage in
                await stage.usage(range: .thirtyDays, editsSections: true)
            },
            chart("chart-stats-entries", pages: 3, state: "Usage, range 30D, Measure Entries, all substances") { stage in
                await stage.usage(range: .thirtyDays, metric: .entries)
            },
            chart(
                "chart-stats-filtered", pages: 3,
                state: "Usage, range 30D, Common doses, substance filter set to the two most-logged substances of the last 30 days",
            ) { stage in
                await stage.usage(range: .thirtyDays, substances: Set(stage.mostLoggedSubstances(2, days: 30)))
            },
            chart("chart-stats-trend-selected", pages: 2, state: "Usage, range 30D, the day ten days ago selected on Substance trends") { stage in
                stage.select(.usageTrends, at: Calendar.current.startOfDay(for: DebugClock.now.addingTimeInterval(-10 * 86_400)))
                await stage.usage(range: .thirtyDays)
            },
            chart("chart-modeled-levels", pages: 4, state: "In Your Body, range 30D, all substances") { stage in
                await stage.push(.insightGroup(.inYourBody), in: .insights)
            },
            chart("chart-modeled-levels-selected", state: "In Your Body, range 30D, the point one day ago selected") { stage in
                stage.select(.modeledLevels, at: DebugClock.now.addingTimeInterval(-86_400))
                await stage.push(.insightGroup(.inYourBody), in: .insights)
            },
            chart("chart-tolerance", pages: 4, state: "Modeled Tolerance, Show By mechanism, Detail Level Curious") { stage in
                await stage.push(.insight(.tolerance), in: .insights)
            },
            chart("chart-tolerance-substance", pages: 3, state: "Modeled Tolerance, Show By substance, Detail Level Curious") { stage in
                stage.toleranceMode(.perSubstance)
                await stage.push(.insight(.tolerance), in: .insights)
            },
            chart("chart-tolerance-casual", pages: 3, state: "Modeled Tolerance, Show By mechanism, Detail Level Casual") { stage in
                stage.disclosure(.casual)
                await stage.push(.insight(.tolerance), in: .insights)
            },
            chart("chart-receptor-load", pages: 2, state: "Receptor Load, range 7D") { stage in
                await stage.push(.insight(.receptorLoad), in: .insights)
            },
            chart("chart-receptor-load-selected", state: "Receptor Load, range 7D, the point one day ago selected") { stage in
                stage.select(.receptorLoad, at: DebugClock.now.addingTimeInterval(-86_400))
                await stage.push(.insight(.receptorLoad), in: .insights)
            },
            chart("chart-hormone-levels", pages: 3, state: "Hormone Levels, its default range") { stage in
                await stage.push(.insight(.hormoneLevels), in: .insights)
            },
            chart("chart-patterns", pages: 3, state: "Patterns, range 90D") { stage in
                await stage.push(.insight(.patterns), in: .insights)
            },
            chart("chart-adherence", pages: 2, state: "Adherence, this month") { stage in
                await stage.push(.insight(.adherence), in: .insights)
            },
            chart("chart-substance-estradiol", persona: "transfemHRT", pages: 3, state: "Estradiol page: History and Depot levels") { stage in
                await stage.push(.substance(name: "Estradiol"), in: .tools)
            },
            chart("chart-half-life", .chartsStatic, pages: 2, state: "Half-life calculator, Caffeine, its default dose and route, taken now") { stage in
                stage.calculator("Caffeine")
                await stage.push(.tool(.calculator), in: .tools)
            },
            chart("chart-steady-state", .chartsStatic, pages: 2, state: "Steady State, Sertraline, its default dose every 24 h") { stage in
                stage.calculator("Sertraline")
                await stage.push(.tool(.steadyState), in: .tools)
            },
            chart("chart-injection-levels", .chartsStatic, pages: 3, state: "Injection Levels, its default hormone, ester and source") { stage in
                await stage.push(.tool(.injectionLevels), in: .tools)
            },
            chart("chart-ceiling", .chartsStatic, pages: 4, state: "Ceiling Effect tool") { stage in
                await stage.push(.tool(.ceiling), in: .tools)
            },
            chart("chart-interaction-timeline", .chartsStatic, pages: 2, state: "Interaction timeline, Alcohol + Lorazepam, both at their default times") { stage in
                stage.hostInteractionTimeline("Alcohol", "Lorazepam")
            },
            chart("chart-interaction-timeline-codeine", .chartsStatic, pages: 2, state: "Interaction timeline, Codeine + Diazepam, both at their default times") { stage in
                stage.hostInteractionTimeline("Codeine", "Diazepam")
            },
            chart("chart-substance-mdma", .chartsStatic, pages: 3, state: "MDMA page, its default route and tier") { stage in
                await stage.push(.substance(name: "MDMA"), in: .tools)
            },
            chart("chart-substance-mdma-tier", .chartsStatic, pages: 2, state: "MDMA page, the fourth dose tier tapped") { stage in
                stage.doseTier(3)
                await stage.push(.substance(name: "MDMA"), in: .tools)
            },
            chart("chart-substance-codeine", .chartsStatic, pages: 5, state: "Codeine page (its Also active section charts metabolizer variation)") { stage in
                await stage.push(.substance(name: "Codeine"), in: .tools)
            },
            chart("chart-pharmacology-mdma", .chartsStatic, pages: 3, state: "MDMA Pharmacology section") { stage in
                await stage.push(.substanceData(name: "MDMA", section: .pharmacology), in: .tools)
            },
            chart("chart-pharmacology-ketamine", .chartsStatic, pages: 2, state: "Ketamine Pharmacology section") { stage in
                await stage.push(.substanceData(name: "Ketamine", section: .pharmacology), in: .tools)
            },
            chart("chart-tolerance-substance-casual", pages: 3, state: "Modeled Tolerance, Show By substance, Detail Level Casual") { stage in
                stage.disclosure(.casual)
                stage.toleranceMode(.perSubstance)
                await stage.push(.insight(.tolerance), in: .insights)
            },
            chart("chart-tolerance-selected", state: "Modeled Tolerance, the point two days ahead selected") { stage in
                stage.select(.tolerance, at: DebugClock.now.addingTimeInterval(2 * 86_400))
                await stage.push(.insight(.tolerance), in: .insights)
            },
            chart("chart-timeline", pages: 6, state: "the vertical timeline pushed from the Journal, opened at Now") { stage in
                await stage.push(.timeline, in: .journal)
            },
        ].flatMap(\.self)

        /// Store-listing screens appended last so existing catalog indices stay
        /// stable across runs.
        private static let storeScreens: [Screen] = [
            Screen(name: "store-peptide-bpc157") { stage in
                await stage.push(.substance(name: "BPC-157"), in: .tools)
            },
            Screen(name: "store-substance-vyvanse") { stage in
                await stage.push(.substance(name: "Lisdexamfetamine"), in: .tools)
            },
            Screen(name: "store-interactions-rx") { stage in
                stage.interaction(["Sertraline", "Tramadol"])
                await stage.push(.tool(.interactions), in: .tools)
            },
        ]

        /// Current and recently added screens appended after ``storeScreens`` so
        /// earlier file numbers (including `store-*` shots) never shift.
        private static let recentScreens: [Screen] = [
            // Effect Engine v3.2 (7-Day Effects insight + per-session Effect Estimates & Sleep Horizon)
            Screen(name: "effect-insights") { stage in
                await stage.push(.insight(.effectInsights), in: .insights)
                await stage.waitWhileLoading()
            },
            Screen(name: "effect-estimates") { stage in
                guard let id = (stage.newestEntry(of: "Methylphenidate")
                    ?? stage.newestEntry(of: "Lisdexamfetamine")
                    ?? stage.newestEntry(of: "Caffeine"))?.session?.id
                    ?? stage.sessionID(titled: "Lake evening")
                else { return }
                stage.openEffectEstimates()
                stage.prepareMechanisticWait()
                await stage.push(.session(id: id), in: .journal)
                await stage.waitForMechanistic()
                try? await Task.sleep(for: .milliseconds(600))
            },
            // Travel Tool (Medication Abroad)
            Screen(name: "medication-abroad") { stage in
                stage.travelSubstance("Methylphenidate")
                await stage.push(.tool(.medicationAbroad), in: .tools)
            },
            // Substance pages showcasing Caffeine Bedtime, GLP-1/Peptide, Prodrug Conversion, Nervewing
            Screen(name: "substance-caffeine") { stage in
                await stage.push(.substance(name: "Caffeine"), in: .tools)
            },
            Screen(name: "substance-semaglutide") { stage in
                await stage.push(.substance(name: "Semaglutide"), in: .tools)
            },
            Screen(name: "substance-codeine-prodrug") { stage in
                await stage.push(.substance(name: "Codeine"), in: .tools)
                await stage.waitWhileLoading()
                await stage.scroll(pages: 1)
            },
            Screen(name: "substance-nervewing") { stage in
                await stage.push(.substance(name: "1cP-LSD"), in: .tools)
            },
            // Reconstitution calculator, Custom Substance form (multi-route + interaction classes),
            // Med form (daily windows + shifting intervals + topical), and multi-strength Inventory add
            Screen(name: "reconstitution-calculator") { stage in
                stage.settingsScreen(.reconstitutionBPC157)
            },
            Screen(name: "custom-substance-form") { stage in
                stage.settingsScreen(.customSubstanceNew)
            },
            Screen(name: "med-form") { stage in
                stage.settingsScreen(.medFormNew)
            },
            Screen(name: "inventory-add") { stage in
                stage.tab(.tools)
                stage.present(.inventoryItemForm(id: nil, prefillSubstance: "Methylphenidate"))
            },
            // Library & Session coverage
            Screen(name: "library-medical-category") { stage in
                stage.libraryMode(.medical)
                await stage.push(.libraryMedicalCategory("ADHD & CNS Stimulant"), in: .tools)
            },
            Screen(name: "library-favorites") { stage in
                await stage.push(.libraryFavorites, in: .tools)
            },
            Screen(name: "checkin-schedule") { stage in
                guard let id = stage.sessionID(titled: "Lake evening")
                    ?? stage.busiestSession()?.id
                else { return }
                await stage.push(.session(id: id), in: .journal)
                await stage.settleSheet()
                stage.present(.checkInSchedule(sessionID: id))
            },
            // Deep Settings sub-screens
            Screen(name: "settings-muted-interactions") { stage in
                stage.settingsScreen(.mutedInteractions)
            },
            Screen(name: "settings-entry-times") { stage in
                stage.settingsScreen(.entryTimes)
            },
            Screen(name: "settings-hidden-timeline") { stage in
                stage.settingsScreen(.hiddenTimeline)
            },
            Screen(name: "settings-decoy") { stage in
                stage.settingsScreen(.decoyJournal)
            },
            Screen(name: "settings-sync-server") { stage in
                stage.settingsScreen(.syncServer)
            },
            Screen(name: "settings-your-devices") { stage in
                stage.settingsScreen(.yourDevices)
            },
            Screen(name: "settings-substance-db") { stage in
                stage.settingsScreen(.substanceDatabase)
            },
        ]

        /// One chart screen, plus a screen per page below the fold.
        private static func chart(
            _ name: String, _ set: ScreenSet = .charts, persona: String? = nil, pages: Int = 1, state: String,
            stage: @escaping @MainActor (Stage) async -> Void,
        ) -> [Screen] {
            (0 ..< pages).map { page in
                Screen(
                    name: page == 0 ? name : "\(name)-p\(page + 1)", persona: persona, set: set,
                    state: page == 0 ? state : "\(state); scrolled \(page) screen\(page == 1 ? "" : "s") down",
                ) { screen in
                    await stage(screen)
                    await screen.waitWhileLoading()
                    if page > 0 { await screen.scroll(pages: page) }
                }
            }
        }

        /// The screens captured again in every skin: the ones where a skin
        /// shows — the strip, the sheets, the cards.
        static let skinScreenNames = [
            "journal", "timeline", "quicklog", "library", "substance-mdma", "tools", "insights", "stats",
        ]

        /// The screens a pass captures: the named ones (expanding any set names),
        /// or every default screen the running persona fills.
        static func select(_ names: [String]?, persona: String?) -> [Screen] {
            guard let names, names != ["all"] else {
                return catalog.filter { ($0.set?.inDefaultAll ?? true) && ($0.persona == nil || $0.persona == persona) }
            }
            var selectedSets = Set<ScreenSet>()
            var selectedNames = Set<String>()
            var unknown: [String] = []
            for name in names {
                if let set = ScreenSet(rawValue: name) {
                    selectedSets.insert(set)
                } else if catalog.contains(where: { $0.name == name }) {
                    selectedNames.insert(name)
                } else {
                    unknown.append(name)
                }
            }
            if !unknown.isEmpty {
                print("ScreenshotTour: unknown screens \(unknown) — known: \(catalog.map(\.name).joined(separator: ", "))")
            }
            return catalog.filter { screen in
                if selectedNames.contains(screen.name) { return true }
                if let set = screen.set, selectedSets.contains(set) {
                    return screen.persona == nil || screen.persona == persona
                }
                return false
            }
        }
    }
#endif
