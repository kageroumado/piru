#if DEBUG
    import SwiftData
    import SwiftUI
    #if canImport(UIKit)
        import UIKit
    #endif
    #if os(macOS)
        import AppKit
    #endif

    /// Walks the app through every screen worth a screenshot and has the host
    /// capture each one — the in-process half of `pipeline/screenshots.py`.
    ///
    /// The tour is enabled by `-piruScreenshots <dir>` (an absolute path on the
    /// host, which a simulator app can write to). For each screen it navigates
    /// through `AppNavigator`, waits for the screen to settle, and then writes
    /// `<dir>/.tour/request.json` naming the file it wants. The host takes the
    /// screenshot with `simctl io screenshot` — so the status-bar override and
    /// every real pixel are in the picture — and answers with `<dir>/.tour/ack`.
    /// `<dir>/.tour/done.json` closes the run.
    ///
    /// A sandboxed Mac app can write to no directory the host can read, so on
    /// macOS the host passes `-piruScreenshotHost <url>` instead: each request
    /// is POSTed to `<url>/request` and the response is the ack; the report goes
    /// to `<url>/done`. The window is sized to `-piruScreenshotWindow <w>x<h>`
    /// (default 1280x820) so every capture has one frame. Either way the tour
    /// runs on its own store (`StoreRecovery.activeStoreName`).
    ///
    /// Screens are captured in the `piru` skin first, then a subset again in
    /// every other skin the picker offers (`Skin.available`), so a skin added to
    /// the enum is in the next pass with no change here. The language is the
    /// process's own (`-AppleLanguages`), so one launch is one locale.
    ///
    /// Arguments, all optional after the first:
    /// - `-piruScreenshots <dir>` — output directory; enables the tour.
    /// - `-piruScreenshotScreens all|charts|charts-static|<name,…>` — which
    ///   screens (default all). `charts` is every chart screen that draws the
    ///   journal, to run once per persona; `charts-static` the chart screens
    ///   that draw only the substance catalog, to run once.
    /// - `-piruScreenshotSkins all|none|<skin,…>` — which skins beyond `piru`.
    /// - `-piruScreenshotSkinScreens all|<name,…>` — screens per skin.
    /// - `-piruScreenshotSettle <seconds>` — wait after navigating (default 1.2).
    /// - `-piruWallpapers` — the root shows only the skin backdrop (no chrome,
    ///   no status bar) and the tour captures one frame per skin, as
    ///   `<skin>.png`, so each skin's scene can be used as a wallpaper.
    @MainActor
    enum ScreenshotTour {
        // MARK: - Launch arguments

        static var isRequested: Bool {
            argument(after: "-piruScreenshots") != nil
        }

        static var wantsWallpapers: Bool {
            ProcessInfo.processInfo.arguments.contains("-piruWallpapers")
        }

        private static func argument(after flag: String) -> String? {
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
            return args[i + 1]
        }

        private static func list(after flag: String) -> [String]? {
            guard let raw = argument(after: flag) else { return nil }
            return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }

        // MARK: - Screens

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
            let stage: @MainActor (Stage) async -> Void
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
                Self.prepareMechanisticWait()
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
                Self.stagedInteraction = ["Alcohol", "Lorazepam"]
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
                Self.stagedDockSearch = "Concerta"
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
                Self.prepareMechanisticWait()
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
                    // One shelf open, with the colors and styles of a worn piece.
                    Screen(name: "wardrobe-colors") { stage in
                        WardrobeShelf.staged = .head
                        OutfitStore.shared.outfit = Outfit(pieces: ["cap", "shades", "stethoscope", "cattail"], choices: ["cap": .init(color: "Lilac")])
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
                        OutfitStore.shared.outfit = Outfit(pieces: ["glasses", "beret"])
                        OutfitStore.shared.outfit.scenery = MascotScenery.library.rawValue
                        await stage.push(.focus, in: .tools)
                    },
                    Screen(name: "share-piru") { stage in
                        OutfitStore.shared.outfit = Outfit(pieces: ["ribbon", "bunny", "fairy", "bowtie"])
                        OutfitStore.shared.outfit.scenery = MascotScenery.garden.rawValue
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
                        stage.present(.club)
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
                Self.stagedReceptorTarget = "5-HT2A"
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
                Self.stagedInteraction = ["Sertraline", "Tramadol"]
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
                Self.stagedOpenEffectEstimates = true
                Self.prepareMechanisticWait()
                await stage.push(.session(id: id), in: .journal)
                await stage.waitForMechanistic()
                try? await Task.sleep(for: .milliseconds(600))
            },
            // Travel Tool (Medication Abroad)
            Screen(name: "medication-abroad") { stage in
                Self.stagedTravelSubstance = "Methylphenidate"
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

        // MARK: - Seams

        /// Substances the interaction checker adds on its next appearance;
        /// `.tool(.interactions)` carries no payload, so the tour hands them
        /// over here. Read once by `takeStagedInteraction()`.
        private static var stagedInteraction: [String] = []

        static func takeStagedInteraction() -> [String] {
            defer { stagedInteraction = [] }
            return stagedInteraction
        }

        /// A search the quick-log dock runs on its next appearance, staging the
        /// recent it finds with the editor open; `.quickLog` carries no search
        /// text. Read once by `takeStagedDockSearch()`.
        private static var stagedDockSearch: String?

        static func takeStagedDockSearch() -> String? {
            defer { stagedDockSearch = nil }
            return stagedDockSearch
        }

        private static var stagedReceptorTarget: String?

        static func takeStagedReceptorTarget() -> String? {
            defer { stagedReceptorTarget = nil }
            return stagedReceptorTarget
        }

        private static var stagedTravelSubstance: String?

        static func takeStagedTravelSubstance() -> String? {
            defer { stagedTravelSubstance = nil }
            return stagedTravelSubstance
        }

        private static var stagedOpenEffectEstimates = false
        private static var mechanisticGeneration = 0

        static func takeStagedOpenEffectEstimates() -> Bool {
            defer { stagedOpenEffectEstimates = false }
            return stagedOpenEffectEstimates
        }

        static func prepareMechanisticWait() {
            mechanisticGeneration &+= 1
        }

        static func signalMechanisticFinished() {
            mechanisticGeneration &+= 1
        }

        /// Chart control state with no route to carry it, each read once by the
        /// view that owns the control (`takeStagedChart(_:)`).
        struct ChartStage {
            var usageRange: UsageTimeRange?
            var usageMetric: UsageRankMetric?
            var usageSubstances: Set<String>?
            var usageEditsSections: Bool?
            var toleranceMode: ToleranceDetailMode?
            var calculatorSubstance: String?
            var doseTier: Int?
        }

        /// A chart with a selectable point the tour can preselect.
        enum ChartSelection: Hashable {
            case usageTrends
            case modeledLevels
            case receptorLoad
            case tolerance
        }

        fileprivate static var stagedChart = ChartStage()
        fileprivate static var stagedSelections: [ChartSelection: Date] = [:]

        static func takeStagedChart<Value>(_ field: WritableKeyPath<ChartStage, Value?>) -> Value? {
            defer { stagedChart[keyPath: field] = nil }
            return stagedChart[keyPath: field]
        }

        static func takeStagedSelection(_ chart: ChartSelection) -> Date? {
            stagedSelections.removeValue(forKey: chart)
        }

        // MARK: - Run

        /// What the tour writes for one capture.
        private struct Request: Codable {
            let file: String
            let screen: String
            let state: String?
            let skin: String
            let index: Int
            let total: Int
        }

        private struct Report: Codable {
            var captured: [String] = []
            var skipped: [String] = []
            var failed: [String] = []
            var seconds: Double = 0
            /// What the persona seeded, as counts and dates.
            var data: [String: String] = [:]
        }

        private static var hasStarted = false

        /// Runs the whole tour. Call once the store is seeded and the substance
        /// batch cache is warm; returns when `done.json` is on disk.
        static func run(container: ModelContainer) async {
            // The launch hook re-runs when the root view reappears, as it does
            // after a full-screen presentation is dismissed; one tour per launch.
            guard let root = argument(after: "-piruScreenshots"), !hasStarted else { return }
            hasStarted = true
            let started = Date.now
            print("ScreenshotTour: now is \(DebugClock.now.formatted(date: .abbreviated, time: .shortened))\(DebugClock.override == nil ? " (wall clock)" : " (pinned)")")
            let settle = argument(after: "-piruScreenshotSettle").flatMap(Double.init) ?? 1.2
            // A wallpaper is the backdrop alone, so there is nothing to stage.
            let wallpaper = Screen(name: "wallpaper", stage: { _ in })
            let mainScreens = wantsWallpapers ? [wallpaper] : select(list(after: "-piruScreenshotScreens"), from: catalog)
            let skinScreens = wantsWallpapers ? [wallpaper] : select(list(after: "-piruScreenshotSkinScreens") ?? skinScreenNames, from: catalog)
            let skins = selectSkins(list(after: "-piruScreenshotSkins"))

            let host = argument(after: "-piruScreenshotHost").flatMap(URL.init(string:))
            let tourDirectory = URL(filePath: root).appending(path: ".tour")
            try? FileManager.default.createDirectory(at: tourDirectory, withIntermediateDirectories: true)

            // No onboarding cover, no launch sheet on top of a capture.
            Defaults[.hasCompletedOnboarding] = true
            if let host {
                print("ScreenshotTour: posting each request to \(host.absoluteString)")
            }
            try? await Task.sleep(for: .seconds(1.5))
            print("ScreenshotTour: waiting for the substance catalog")
            await SubstanceStore.shared.ensureAllLoaded()
            await waitForOwnership()

            // The stock bar in every capture, whatever this device's own layout.
            TabLayoutStore.shared.setEphemeral(.default)
            // Keep the owner profile's name in the running locale ("Me", not a
            // stale name persisted from an earlier locale's screenshot pass).
            if argument(after: "-piruPersona") != "sharedNight" {
                let localizedMe = String(localized: "Me")
                var owner = ProfileDirectory.shared.owner
                if owner.name != localizedMe {
                    owner.name = localizedMe
                    try? ProfileDirectory.shared.update(owner)
                }
            }
            #if os(macOS)
                sizeWindow()
            #endif
            let stage = Stage(context: container.mainContext)
            let originalGrouping = stage.currentGrouping
            let skinStore = SkinStore.shared
            let originalSkin = skinStore.chosen
            var report = Report()
            let total = mainScreens.count + skins.count * skinScreens.count
            var index = 0

            @MainActor
            func capture(_ screen: Screen, skin: Skin) async {
                index += 1
                let number = catalog.firstIndex { $0.name == screen.name }.map { $0 + 1 } ?? 0
                let stem = String(format: "%02d-%@", number, screen.name)
                let file = if wantsWallpapers {
                    "\(skin.rawValue).png"
                } else if skin == .piru {
                    "\(stem).png"
                } else {
                    "skins/\(skin.rawValue)/\(stem)-\(skin.rawValue).png"
                }
                if let needed = screen.persona, needed != argument(after: "-piruPersona") {
                    report.skipped.append(file)
                    print("ScreenshotTour: [\(index)/\(total)] \(file) skipped — needs -piruPersona \(needed)")
                    return
                }
                await stage.reset()
                await screen.stage(stage)
                try? await Task.sleep(for: .seconds(settle))
                let request = Request(file: file, screen: screen.name, state: screen.state, skin: skin.rawValue, index: index, total: total)
                print("ScreenshotTour: [\(index)/\(total)] \(file), waiting for the host's capture")
                switch await handshake(request, in: tourDirectory, host: host) {
                case .captured: report.captured.append(file)
                case .timedOut: report.failed.append(file)
                }
            }

            @MainActor
            func wear(_ skin: Skin) async {
                guard skinStore.chosen != skin else { return }
                skinStore.setSkin(skin)
                // The root re-creates itself on a skin change.
                try? await Task.sleep(for: .seconds(max(settle, 1.5)))
            }

            await wear(.piru)
            for screen in mainScreens {
                await capture(screen, skin: .piru)
            }
            for skin in skins {
                await wear(skin)
                guard skinStore.chosen == skin else {
                    report.skipped.append(contentsOf: skinScreens.map { "skins/\(skin.rawValue)/\($0.name)" })
                    print("ScreenshotTour: cannot wear \(skin.rawValue) — not owned; pass -piruOwnEverything")
                    continue
                }
                for screen in skinScreens {
                    await capture(screen, skin: skin)
                }
            }
            await wear(originalSkin)
            await stage.reset()
            report.data = stage.journalFacts()
            stage.restoreGrouping(originalGrouping)
            TabLayoutStore.shared.setEphemeral(nil)

            report.seconds = Date.now.timeIntervalSince(started)
            if let host {
                await post(report, to: host.appending(path: "done"))
            } else {
                write(report, to: tourDirectory.appending(path: "done.json"))
            }
            print("ScreenshotTour: done — \(report.captured.count) captured, \(report.failed.count) failed, \(report.skipped.count) skipped")
        }

        /// The screens a pass captures: the named ones (expanding any set names),
        /// or every default screen the running persona fills.
        private static func select(_ names: [String]?, from catalog: [Screen]) -> [Screen] {
            let persona = argument(after: "-piruPersona")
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

        private static func selectSkins(_ names: [String]?) -> [Skin] {
            let offered = Skin.available.filter { $0 != .piru }
            guard let names, names != ["all"] else { return offered }
            if names == ["none"] { return [] }
            let unknown = names.filter { name in !offered.contains { $0.rawValue == name } }
            if !unknown.isEmpty {
                print("ScreenshotTour: unknown skins \(unknown) — known: \(offered.map(\.rawValue).joined(separator: ", "))")
            }
            return offered.filter { names.contains($0.rawValue) }
        }

        /// `-piruOwnEverything` lands through `SkinShop.refreshOwned()`, which
        /// is async; a paid skin worn before it lands is refused.
        private static func waitForOwnership() async {
            guard ProcessInfo.processInfo.arguments.contains("-piruOwnEverything") else { return }
            print("ScreenshotTour: waiting for -piruOwnEverything")
            for _ in 0 ..< 100 where !SkinShop.shared.ownsEverything {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !SkinShop.shared.ownsEverything {
                print("ScreenshotTour: -piruOwnEverything did not land in 10 s; paid skins will be skipped")
            }
        }

        // MARK: - Hosted Overlays

        /// SwiftUI-hosted covers and sheets for screens outside `AppNavigator`
        /// (first-run onboarding and Settings sub-screens), sharing the root's
        /// skin, model container, and appearance on both iOS and macOS.
        @Observable
        @MainActor
        final class HostState {
            static let shared = HostState()

            struct OnboardingPresentation: Identifiable {
                let id = UUID()
                let flow: OnboardingFlow
            }

            enum SettingsDetail {
                case notifications
                case journal
                case privacy
                case tabs
                case yourBody
                case about
                case mutedInteractions
                case entryTimes
                case hiddenTimeline
                case decoyJournal
                case syncServer
                case yourDevices
                case substanceDatabase
                case customSubstanceNew
                case medFormNew
                case reconstitutionBPC157
            }

            struct SettingsPresentation: Identifiable {
                let id = UUID()
                let screen: SettingsDetail
            }

            var onboarding: OnboardingPresentation?
            var settings: SettingsPresentation?
        }

        /// Attached to `ContentView` in `PiruApp` (DEBUG only) so `Stage` can
        /// present onboarding and Settings sub-screens in the live environment.
        struct HostModifier: ViewModifier {
            @State private var host = HostState.shared

            func body(content: Content) -> some View {
                #if os(iOS)
                    content
                        .fullScreenCover(item: $host.onboarding) { presentation in
                            OnboardingView(stagedFlow: presentation.flow)
                        }
                        .sheet(item: $host.settings) { presentation in
                            settingsSheet(presentation.screen)
                        }
                #else
                    content
                        .sheet(item: $host.onboarding) { presentation in
                            OnboardingView(stagedFlow: presentation.flow)
                        }
                        .sheet(item: $host.settings) { presentation in
                            settingsSheet(presentation.screen)
                        }
                #endif
            }

            @ViewBuilder
            private func settingsSheet(_ screen: HostState.SettingsDetail) -> some View {
                switch screen {
                case .customSubstanceNew:
                    CustomSubstanceFormView()
                case .medFormNew:
                    MedFormView()
                case .reconstitutionBPC157:
                    ReconstitutionCalculatorSheet(
                        defaults: SubstanceLibrary.lookup("BPC-157").map {
                            ReconstitutionDefaults.forSubstance($0)
                        } ?? .standard,
                    )
                default:
                    NavigationStack {
                        switch screen {
                        case .notifications: NotificationSettingsView()
                        case .journal: JournalSettingsView()
                        case .privacy: PrivacySettingsView()
                        case .tabs: TabsSettingsView()
                        case .yourBody: YourBodyView()
                        case .about: AboutView()
                        case .mutedInteractions: MutedInteractionsSettingsView()
                        case .entryTimes: EntryTimesSettingsView()
                        case .hiddenTimeline: HiddenTimelineSubstancesView()
                        case .decoyJournal: DecoyJournalView()
                        case .syncServer: SyncServerView()
                        case .yourDevices: YourDevicesView()
                        case .substanceDatabase: SubstanceDatabaseView()
                        case .customSubstanceNew, .medFormNew, .reconstitutionBPC157: EmptyView()
                        }
                    }
                }
            }
        }

        // MARK: - Wallpaper

        /// The root under `-piruWallpapers`: the skin's backdrop and nothing
        /// else. Decorations are forced on by naming the skin, and the home
        /// indicator is hidden so the capture is the scene alone. The status
        /// bar is hidden by the app root, outside the view `SkinnedRoot`
        /// re-creates per skin: re-registering the preference on every skin
        /// change left the simulator's Dynamic Island painted black in one
        /// capture out of eight.
        struct WallpaperCanvas: View {
            @State private var skins = SkinStore.shared

            var body: some View {
                SkinBackdrop(skin: skins.current)
                    .ignoresSafeArea()
                    .persistentSystemOverlays(.hidden)
            }
        }

        // MARK: - Handshake

        private enum Outcome { case captured, timedOut }

        /// Asks the host for one capture and waits for its ack (30 s): over
        /// HTTP when the host serves one, else through `request.json`/`ack`.
        private static func handshake(_ request: Request, in directory: URL, host: URL?) async -> Outcome {
            if let host {
                return await post(request, to: host.appending(path: "request")) ? .captured : .timedOut
            }
            return await fileHandshake(request, in: directory)
        }

        /// Writes the request, waits for the host's ack (30 s), then clears both.
        private static func fileHandshake(_ request: Request, in directory: URL) async -> Outcome {
            let requestURL = directory.appending(path: "request.json")
            let ackURL = directory.appending(path: "ack")
            write(request, to: requestURL)
            defer {
                try? FileManager.default.removeItem(at: ackURL)
                try? FileManager.default.removeItem(at: requestURL)
            }
            for _ in 0 ..< 600 {
                if FileManager.default.fileExists(atPath: ackURL.path) { return .captured }
                try? await Task.sleep(for: .milliseconds(50))
            }
            print("ScreenshotTour: no ack for \(request.file) — is pipeline/screenshots.py running?")
            return .timedOut
        }

        /// POSTs `value` as JSON; the host answers once it has acted on it.
        @discardableResult
        private static func post(_ value: some Encodable, to url: URL) async -> Bool {
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(value)
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                return (response as? HTTPURLResponse)?.statusCode == 200
            } catch {
                print("ScreenshotTour: \(url.lastPathComponent) failed — \(error.localizedDescription)")
                return false
            }
        }

        #if os(macOS)
            /// One frame for every capture, whatever size the window was restored at.
            private static func sizeWindow() {
                let raw = argument(after: "-piruScreenshotWindow") ?? "1280x820"
                let parts = raw.split(separator: "x").compactMap { Double($0) }
                guard parts.count == 2, let window = NSApp.windows.first(where: { $0.isVisible }) else {
                    print("ScreenshotTour: no visible window to size to \(raw) (\(NSApp.windows.count) windows)")
                    return
                }
                window.setContentSize(NSSize(width: parts[0], height: parts[1]))
                window.center()
            }
        #endif

        private static func write(_ value: some Encodable, to url: URL) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(value) else { return }
            try? data.write(to: url, options: .atomic)
        }

        // MARK: - Stage

        /// The moves a screen is staged with.
        @MainActor
        struct Stage {
            let context: ModelContext
            private let navigator = AppNavigator.shared

            init(context: ModelContext) {
                self.context = context
            }

            /// Every sheet down, every stack popped to root, and the state a
            /// chart screen changed put back.
            func reset() async {
                var hadSheet = !navigator.sheetStack.isEmpty
                if HostState.shared.onboarding != nil {
                    HostState.shared.onboarding = nil
                    hadSheet = true
                }
                if HostState.shared.settings != nil {
                    HostState.shared.settings = nil
                    hadSheet = true
                }
                #if canImport(UIKit)
                    if let hosted = Self.hosted {
                        hosted.dismiss(animated: false)
                        Self.hosted = nil
                        hadSheet = true
                    }
                #endif
                navigator.dismissAll()
                navigator.resetAllPaths()
                ScreenshotTour.stagedChart = ChartStage()
                ScreenshotTour.stagedSelections = [:]
                ScreenshotTour.stagedReceptorTarget = nil
                ScreenshotTour.stagedTravelSubstance = nil
                ScreenshotTour.stagedOpenEffectEstimates = false
                restoreTouchedState()
                #if canImport(UIKit)
                    if hadSheet {
                        // A full-screen cover holding a nested dock sheet (Quick Log) or
                        // keyboard can take longer than 0.6 s to finish tearing down; wait
                        // until UIKit's presentation queue is empty so the next cover's
                        // nested sheet isn't dropped.
                        for _ in 0 ..< 60 where Self.hasPresentedController() {
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                        try? await Task.sleep(for: .seconds(0.3))
                    } else {
                        try? await Task.sleep(for: .seconds(0.2))
                    }
                #else
                    try? await Task.sleep(for: .seconds(hadSheet ? 0.6 : 0.2))
                #endif
            }

            // MARK: Chart state

            /// The defaults a screen changed, by name, each with the move that
            /// puts back the value it had before (or clears it when it was unset).
            private static var touchedDefaults: [String: () -> Void] = [:]
            private static var originalDisclosure: UserProfile?
            private static var originalLibraryMode: LibraryMode?
            private static var originalOwnerName: String?
            private static var originalOwnerAvatar: ProfileAvatar?

            func setOwnerName(_ name: String) {
                var owner = ProfileDirectory.shared.owner
                if Self.originalOwnerName == nil {
                    Self.originalOwnerName = owner.name
                    Self.originalOwnerAvatar = owner.avatar
                }
                owner.name = name
                owner.avatar = .monogram(for: name)
                try? ProfileDirectory.shared.update(owner)
            }

            func setShared<Value: DefaultsValue>(_ key: DefaultsKey<Value>, _ value: Value) {
                if Self.touchedDefaults[key.name] == nil {
                    let wasSet = Defaults.contains(key)
                    let original = Defaults[key]
                    Self.touchedDefaults[key.name] = {
                        if wasSet { Defaults[key] = original } else { Defaults.remove(key) }
                    }
                }
                Defaults[key] = value
            }

            func disclosure(_ tier: UserProfile) {
                if Self.originalDisclosure == nil {
                    Self.originalDisclosure = UserProfileStore.shared.disclosureTier
                }
                UserProfileStore.shared.setDisclosureTier(tier)
            }

            func libraryMode(_ mode: LibraryMode) {
                if Self.originalLibraryMode == nil {
                    Self.originalLibraryMode = UserProfileStore.shared.libraryMode
                }
                UserProfileStore.shared.setLibraryMode(mode)
            }

            func restoreTouchedState() {
                for restore in Self.touchedDefaults.values {
                    restore()
                }
                Self.touchedDefaults = [:]
                if let tier = Self.originalDisclosure {
                    UserProfileStore.shared.setDisclosureTier(tier)
                    Self.originalDisclosure = nil
                }
                if let mode = Self.originalLibraryMode {
                    UserProfileStore.shared.setLibraryMode(mode)
                    Self.originalLibraryMode = nil
                }
                if let name = Self.originalOwnerName {
                    var owner = ProfileDirectory.shared.owner
                    owner.name = name
                    if let avatar = Self.originalOwnerAvatar {
                        owner.avatar = avatar
                    }
                    try? ProfileDirectory.shared.update(owner)
                    Self.originalOwnerName = nil
                    Self.originalOwnerAvatar = nil
                }
            }

            /// Waits up to 15 s for `SessionDetailView`'s off-main mechanistic
            /// effect simulation to complete (Debug builds run unoptimized ODE
            /// ensembles that can take 2–5 s).
            func waitForMechanistic() async {
                let before = ScreenshotTour.mechanisticGeneration
                for _ in 0 ..< 150 {
                    if ScreenshotTour.mechanisticGeneration != before { return }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }

            func onboarding(path: [OnboardingRoute] = [], selected: Set<LogKind> = []) {
                HostState.shared.onboarding = .init(flow: .staged(path: path, selected: selected))
            }

            func settingsScreen(_ screen: HostState.SettingsDetail) {
                HostState.shared.settings = .init(screen: screen)
            }

            /// Opens Usage with its range, measure and substance filter set.
            func usage(
                range: UsageTimeRange, metric: UsageRankMetric = .commonDoses, substances: Set<String> = [],
                editsSections: Bool = false,
            ) async {
                ScreenshotTour.stagedChart.usageRange = range
                ScreenshotTour.stagedChart.usageMetric = metric
                ScreenshotTour.stagedChart.usageSubstances = substances
                ScreenshotTour.stagedChart.usageEditsSections = editsSections
                await push(.insight(.usage), in: .insights)
            }

            func select(_ chart: ChartSelection, at date: Date) {
                ScreenshotTour.stagedSelections[chart] = date
            }

            func toleranceMode(_ mode: ToleranceDetailMode) {
                ScreenshotTour.stagedChart.toleranceMode = mode
            }

            func calculator(_ substance: String) {
                ScreenshotTour.stagedChart.calculatorSubstance = substance
            }

            func doseTier(_ tier: Int) {
                ScreenshotTour.stagedChart.doseTier = tier
            }

            func busiestSession() -> Session? {
                let sessions = (try? context.fetch(FetchDescriptor<Session>())) ?? []
                return sessions.max { lhs, rhs in
                    let left = lhs.doses?.count ?? 0
                    let right = rhs.doses?.count ?? 0
                    return left == right ? lhs.startDate < rhs.startDate : left < right
                }
            }

            func newestEntry() -> DoseEntry? {
                var descriptor = FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            /// The `count` substances with the most entries in the last `days`
            /// days, each by its dose title: the name Usage's substance filter
            /// keys on ("Estradiol Valerate", "Concerta").
            func mostLoggedSubstances(_ count: Int, days: Int) -> [String] {
                let since = DebugClock.now.addingTimeInterval(-Double(days) * 86_400)
                let entries = (try? context.fetch(FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.timestamp >= since }))) ?? []
                let tally = Dictionary(grouping: entries) { DoseTitle.resolve(for: $0) }.mapValues(\.count)
                return tally.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                    .prefix(count).map(\.key)
            }

            /// What the journal holds, for the capture index.
            func journalFacts() -> [String: String] {
                let entries = (try? context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))) ?? []
                let calendar = Calendar.current
                var facts = [
                    "entries": "\(entries.count)",
                    "substances": "\(Set(entries.map(\.substance)).count)",
                    "sessions": "\((try? context.fetchCount(FetchDescriptor<Session>())) ?? 0)",
                    "myMeds": "\((try? context.fetchCount(FetchDescriptor<DailyDoseItem>())) ?? 0)",
                    "labs": "\((try? context.fetchCount(FetchDescriptor<LabMeasurement>())) ?? 0)",
                    "daysWithEntries": "\(Set(entries.map { calendar.startOfDay(for: $0.timestamp) }).count)",
                    "now": DebugClock.now.formatted(.iso8601),
                ]
                if let first = entries.first?.timestamp, let last = entries.last?.timestamp {
                    facts["first"] = first.formatted(.iso8601)
                    facts["last"] = last.formatted(.iso8601)
                    facts["spanDays"] = "\(Int((DebugClock.now.timeIntervalSince(first) / 86_400).rounded(.up)))"
                }
                return facts
            }

            /// Scrolls the frontmost screen's main scroll view down `pages`
            /// screens, one at a time so lazy content lays out on the way.
            func scroll(pages: Int) async {
                #if canImport(UIKit)
                    try? await Task.sleep(for: .seconds(1.2))
                    for _ in 0 ..< pages {
                        guard let scrollView = Self.mainScrollView() else {
                            print("ScreenshotTour: no scroll view on screen")
                            return
                        }
                        let inset = scrollView.adjustedContentInset
                        let step = (scrollView.bounds.height - inset.top - inset.bottom) * 0.85
                        let bottom = max(-inset.top, scrollView.contentSize.height - scrollView.bounds.height + inset.bottom)
                        let y = min(scrollView.contentOffset.y + step, bottom)
                        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
                        try? await Task.sleep(for: .seconds(0.5))
                    }
                #endif
            }

            /// Waits (up to 60 s) until the frontmost screen shows no spinning
            /// progress indicator, so a slow model is captured with its result.
            func waitWhileLoading() async {
                #if canImport(UIKit)
                    try? await Task.sleep(for: .seconds(0.8))
                    for _ in 0 ..< 120 {
                        guard let root = Self.topViewController()?.view, Self.hasSpinner(in: root) else { return }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    print("ScreenshotTour: still loading after 60 s")
                #endif
            }

            #if canImport(UIKit)
                private static func hasSpinner(in view: UIView) -> Bool {
                    guard !view.isHidden, view.alpha > 0.01, view.window != nil else { return false }
                    if let spinner = view as? UIActivityIndicatorView, spinner.isAnimating { return true }
                    return view.subviews.contains(where: hasSpinner(in:))
                }

                /// A screen with no route of its own, presented over the app.
                private static var hosted: UIViewController?

                /// The interaction timeline for a pair, as the checker opens it
                /// from a warning row.
                func hostInteractionTimeline(_ first: String, _ second: String) {
                    guard let warning = InteractionChecker.checkBatch([first, second], against: [], policy: .explore).first,
                          let top = Self.topViewController()
                    else {
                        print("ScreenshotTour: no interaction between \(first) and \(second)")
                        return
                    }
                    let root = NavigationStack {
                        InteractionTimelineView(
                            substanceA: warning.substanceA, substanceB: warning.substanceB,
                            severity: warning.severity, mechanism: warning.description,
                        )
                    }
                    .modelContainer(context.container)
                    let host = UIHostingController(rootView: root)
                    host.modalPresentationStyle = .overFullScreen
                    top.present(host, animated: false)
                    Self.hosted = host
                }

                /// Whether a navigation controller in the key window is mid-transition.
                private static func hasNavigationTransition() -> Bool {
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows).first(where: \.isKeyWindow)
                    func transitioning(_ controller: UIViewController) -> Bool {
                        if let navigation = controller as? UINavigationController, navigation.transitionCoordinator != nil {
                            return true
                        }
                        return controller.children.contains(where: transitioning)
                    }
                    return window?.rootViewController.map(transitioning) ?? false
                }

                private static func hasPresentedController() -> Bool {
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows).first(where: \.isKeyWindow)
                    return window?.rootViewController?.presentedViewController != nil
                }

                private static func topViewController() -> UIViewController? {
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows).first(where: \.isKeyWindow)
                    var top = window?.rootViewController
                    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
                        top = presented
                    }
                    return top
                }

                /// The largest vertically scrolling view on screen in the
                /// frontmost view controller.
                private static func mainScrollView() -> UIScrollView? {
                    guard let root = topViewController()?.view, let window = root.window else { return nil }
                    var best: UIScrollView?
                    var bestArea: CGFloat = 0
                    func visit(_ view: UIView) {
                        guard !view.isHidden, view.alpha > 0.01 else { return }
                        if let scroll = view as? UIScrollView,
                           scroll.contentSize.height > scroll.bounds.height + 20, scroll.bounds.height > 300 {
                            let frame = scroll.convert(scroll.bounds, to: window).intersection(window.bounds)
                            let area = frame.isNull ? 0 : frame.width * frame.height
                            if area > bestArea {
                                best = scroll
                                bestArea = area
                            }
                        }
                        view.subviews.forEach(visit)
                    }
                    visit(root)
                    return best
                }
            #else
                /// The Mac tour has no window of its own to present over.
                func hostInteractionTimeline(_ first: String, _ second: String) {
                    print("ScreenshotTour: the interaction timeline for \(first) and \(second) is hosted on iOS only")
                }
            #endif

            func tab(_ tab: TabID) {
                navigator.select(tab)
            }

            /// Opens `route` on `tab`'s root, once the tab shows and its stack
            /// has finished popping: a stack that goes straight from one pushed
            /// screen to another, or takes a push while a pop still animates,
            /// comes up without its navigation bar (no title, the content 52 pt
            /// higher).
            func push(_ route: PushRoute, in tab: TabID) async {
                navigator.select(tab)
                navigator.setPath([], in: tab)
                await settleNavigation()
                navigator.setPath([route], in: tab)
            }

            /// Waits until no navigation stack is animating a push or pop.
            private func settleNavigation() async {
                try? await Task.sleep(for: .milliseconds(150))
                #if canImport(UIKit)
                    for _ in 0 ..< 30 where Self.hasNavigationTransition() {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                #endif
            }

            /// The Library, in its own tab or pushed in Tools.
            func library() {
                navigator.setPath([], in: .tools)
                navigator.open(.library, home: .tools)
            }

            func present(_ sheet: SheetRoute) {
                navigator.present(sheet)
            }

            /// Waits out a sheet's presentation, so a push onto its stack
            /// lands on a settled sheet.
            func settleSheet() async {
                try? await Task.sleep(for: .seconds(0.8))
            }

            /// Pushes onto the top sheet's own stack.
            func pushInSheet(_ route: PushRoute) {
                navigator.push(route)
            }

            func med(product: String) -> DailyDoseItem? {
                var descriptor = FetchDescriptor<DailyDoseItem>(predicate: #Predicate { $0.productName == product })
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            func inventoryItem(of substance: String) -> InventoryItem? {
                var descriptor = FetchDescriptor<InventoryItem>(predicate: #Predicate { $0.substance == substance })
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            func grouping(_ grouping: JournalGrouping) {
                Defaults[.journalGrouping] = grouping
            }

            /// The grouping the device had before the tour, `nil` when it chose
            /// none, so the run can put it back: it lives in the App Group
            /// defaults the real app reads.
            var currentGrouping: JournalGrouping? {
                Defaults.contains(.journalGrouping) ? Defaults[.journalGrouping] : nil
            }

            func restoreGrouping(_ grouping: JournalGrouping?) {
                if let grouping { Defaults[.journalGrouping] = grouping } else { Defaults.remove(.journalGrouping) }
            }

            func sessionID(titled title: String) -> UUID? {
                session(titled: title)?.id
            }

            func session(titled title: String) -> Session? {
                var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.title == title })
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            func newestEntry(of substance: String) -> DoseEntry? {
                var descriptor = FetchDescriptor<DoseEntry>(
                    predicate: #Predicate { $0.substance == substance },
                    sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
                )
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            /// Focuses the Search tab's field and types `query` through UIKit:
            /// the field is a `UISearchTextField` under SwiftUI's `.searchable`,
            /// and its `editingChanged` action is what feeds the text binding.
            func search(_ query: String) async {
                #if canImport(UIKit)
                    try? await Task.sleep(for: .seconds(0.6))
                    guard let field = Self.searchField() else {
                        print("ScreenshotTour: no search field on screen")
                        return
                    }
                    field.becomeFirstResponder()
                    try? await Task.sleep(for: .seconds(0.4))
                    field.text = query
                    field.sendActions(for: .editingChanged)
                #endif
            }

            #if canImport(UIKit)
                private static func searchField() -> UISearchTextField? {
                    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                        for window in scene.windows {
                            if let field = searchField(in: window) { return field }
                        }
                    }
                    return nil
                }

                private static func searchField(in view: UIView) -> UISearchTextField? {
                    if let field = view as? UISearchTextField { return field }
                    for subview in view.subviews {
                        if let field = searchField(in: subview) { return field }
                    }
                    return nil
                }
            #endif
        }
    }
#endif
