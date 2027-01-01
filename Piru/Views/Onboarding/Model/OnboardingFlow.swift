import SwiftData
import SwiftUI

/// A screen of the first run after the opening question.
enum OnboardingRoute: Hashable {
    /// Disambiguates Medical vs Full catalog when the user selected both
    /// clinical categories and Everything Else.
    case libraryMode(Set<LogKind>)
    /// The pictures behind Everything Else.
    case forms
    /// Sharing and the look, then the demo journal.
    case customize
    case pick(LogKind)
    case setup(MedicationChoice, LogKind)
    case sources
    case steps(ImportSource)
    case sync
    case arrived
}

/// Where the first run is and how it ends. The screens report what was tapped;
/// every "what comes next" is decided here.
@Observable
@MainActor
final class OnboardingFlow {
    var path: [OnboardingRoute] = []
    var selectedKinds: Set<LogKind> = []
    /// The customize screen's answers.
    var sharesSessions = false
    /// Preview Piru was tapped and the demo journal is being seeded.
    private(set) var isPreparingDemo = false
    var look = OnboardingAudienceProfile.Look.classic
    private(set) var libraryMode = LibraryMode.medical
    /// Whether this flow is My Meds setup after the first run
    /// (``FirstRunHandoff``): its way out reads Later, and it ends with no
    /// landing of its own.
    let isFollowUp: Bool

    private(set) var isFinished = false

    /// Presents the app's own sheets over the first run, which covers the ones
    /// ``AppNavigator/shared`` presents.
    let sheets: AppNavigator
    let arrival: JournalArrival
    /// Whether the customize screen and the demo journal come before setup.
    private let offersTour: Bool
    @ObservationIgnored private let applyLibraryMode: (LibraryMode) -> Void

    init(
        followingUp kinds: Set<LogKind>? = nil,
        offersTour: Bool = GuidedTour.isAvailable,
        applyLibraryMode: @escaping (LibraryMode) -> Void = { UserProfileStore.shared.setLibraryMode($0) },
    ) {
        self.offersTour = offersTour
        let sheets = AppNavigator(selectedTab: .journal)
        self.sheets = sheets
        arrival = JournalArrival(sheets: sheets)
        self.applyLibraryMode = applyLibraryMode
        isFollowUp = kinds != nil
        selectedKinds = kinds ?? []
    }

    /// Who the answers so far describe.
    var audience: OnboardingAudienceProfile {
        OnboardingAudienceProfile(kinds: selectedKinds, libraryMode: libraryMode, sharesSessions: sharesSessions, look: look)
    }

    #if DEBUG
        /// Seeds a flow on a specific route for `ScreenshotTour`.
        static func staged(path: [OnboardingRoute] = [], selected: Set<LogKind> = []) -> OnboardingFlow {
            let flow = OnboardingFlow()
            flow.path = path
            flow.selectedKinds = selected
            return flow
        }
    #endif

    // MARK: Forward

    func toggle(_ kind: LogKind) {
        if selectedKinds.contains(kind) {
            selectedKinds.remove(kind)
        } else {
            selectedKinds.insert(kind)
        }
    }

    /// Continue from the multi-select start screen. Pure clinical/everyday
    /// selections switch to Medical mode; pure Everything Else (with or without
    /// everyday drinks) switches to Full mode; mixing clinical categories with
    /// Everything Else asks which catalog framing the user prefers.
    func continueFromStart() {
        continueWith(selectedKinds)
    }

    func continueWith(_ kinds: Set<LogKind>) {
        guard !kinds.isEmpty else { return }
        selectedKinds = kinds
        let clinicalKinds: Set<LogKind> = [.medication, .supplements, .hormones]
        let hasClinical = !kinds.isDisjoint(with: clinicalKinds)
        let hasEverythingElse = kinds.contains(.everythingElse)

        if hasClinical, hasEverythingElse {
            path.append(.libraryMode(kinds))
        } else if hasEverythingElse {
            setLibraryMode(.full)
            advance(after: kinds)
        } else {
            setLibraryMode(.medical)
            advance(after: kinds)
        }
    }

    func chooseLibraryMode(_ mode: LibraryMode, for kinds: Set<LogKind>) {
        setLibraryMode(mode)
        advance(after: kinds)
    }

    private func setLibraryMode(_ mode: LibraryMode) {
        libraryMode = mode
        applyLibraryMode(mode)
    }

    /// Where a phone goes once it knows what is logged: the customize screen,
    /// then the demo journal. Elsewhere, straight to setup.
    private func advance(after kinds: Set<LogKind>) {
        if offersTour {
            path.append(.customize)
        } else {
            setUp(after: kinds)
        }
    }

    /// My Meds setup for the first scheduled kind, or the quick log for one
    /// that is logged as it comes.
    private func setUp(after kinds: Set<LogKind>) {
        // Scheduled categories benefit most from My Meds setup; pick the highest
        // priority one first (Medication → Hormones → Supplements).
        for scheduled in [LogKind.medication, .hormones, .supplements] where kinds.contains(scheduled) {
            path.append(.pick(scheduled))
            return
        }
        if kinds == [.hotDrinks] {
            finish(landing: .quickLog(substance: "Caffeine"))
        } else if kinds == [.drinks] {
            finish(landing: .quickLog(substance: "Alcohol"))
        } else if kinds == [.everythingElse] {
            path.append(.forms)
        } else {
            finish()
        }
    }

    func choose(_ form: EverydayForm) {
        finish(landing: .quickLog(substance: form.substances[0], route: .inhalation, unit: form.unit))
    }

    /// A substance from Everything Else or an as-needed medication opens the
    /// normal quick log pre-filled; scheduled medications, supplements, and
    /// hormones open schedule setup for My Meds.
    func choose(_ medication: MedicationChoice, kind: LogKind) {
        if kind == .everythingElse || medication.rhythm == .asNeeded {
            finish(landing: .quickLog(
                substance: medication.substance,
                productName: medication.productName,
                route: medication.route == .oral ? nil : medication.route,
                unit: medication.unit,
                amount: medication.scannedAmount,
            ))
        } else {
            path.append(.setup(medication, kind))
        }
    }

    // MARK: Customize

    /// Wears `look` while the customize screen shows it.
    func tryOn(_ look: OnboardingAudienceProfile.Look) {
        self.look = look
        SkinStore.shared.tryOn(look.skin)
    }

    /// Preview Piru: the first run's cover closes on the demo journal, and the
    /// first run ends when the demo does (``DemoJournal/leave(directory:navigator:)``).
    func previewDemo() {
        guard !isPreparingDemo else { return }
        let audience = audience
        keepChoices(of: audience)
        isPreparingDemo = true
        // Seeded behind the cover, so the journal under it changes as it closes.
        Task(name: "Prepare the demo journal") {
            await DemoJournal.shared.prepare(audience)
            Self.pendingLanding = .demo(audience)
            DemoJournal.shared.request(audience, firstRun: true)
            isFinished = true
        }
    }

    /// Skip to Empty Journal: the first run ends now, and My Meds setup
    /// follows for a scheduled kind.
    func skipPreview() {
        let audience = audience
        keepChoices(of: audience)
        finish(landing: .setup(audience))
    }

    /// The look becomes the person's, the dock opens on what they log, and
    /// the answers stay for Replay Tour.
    private func keepChoices(of audience: OnboardingAudienceProfile) {
        SkinStore.shared.settleTryOn()
        SkinStore.shared.setColorScheme(audience.look.colorScheme)
        if !audience.usesInventory {
            DockPreferences.shared.shortcuts = [.interactions]
        }
        OnboardingAudienceProfile.remember(audience)
    }

    // MARK: Ending

    /// What the app opens once the first run is off the screen.
    enum Landing: Equatable {
        case journal
        /// The demo journal and its tour.
        case demo(OnboardingAudienceProfile)
        /// My Meds setup, when the journal has no meds yet.
        case setup(OnboardingAudienceProfile)
        /// The normal quick log with this substance staged.
        case quickLog(
            substance: String,
            productName: String? = nil,
            route: RouteOfAdministration? = nil,
            unit: String? = nil,
            amount: Double? = nil,
        )
    }

    /// Ends the first run. The root view dismisses the cover on ``isFinished``;
    /// what `landing` asks for is presented once it is gone
    /// (``openLanding(navigator:)``), since a sheet can't come up under a
    /// closing cover.
    func finish(landing: Landing = .journal) {
        Self.pendingLanding = landing
        // Choosing a skin re-creates the app's root, which would restart the
        // first run if it were still open.
        SkinStore.shared.settleTryOn()
        Defaults[.hasCompletedOnboarding] = true
        isFinished = true
    }

    private static var pendingLanding = Landing.journal

    static func openLanding(navigator: AppNavigator = .shared, directory: ProfileDirectory = .shared) {
        defer { pendingLanding = .journal }
        switch pendingLanding {
        case .journal, .quickLog:
            break
        case .demo:
            Task(name: "Open the demo journal") { await DemoJournal.shared.open() }
            return
        case let .setup(audience):
            if let own = directory.journalContainer {
                FirstRunHandoff.shared.offerSetup(for: audience, in: own)
            }
            return
        }
        guard case let .quickLog(substance, productName, route, unit, amount) = pendingLanding else {
            #if !os(Android)
                if FirstRunHandoff.shared.consumePendingProOffer(),
                   PiruClub.standing == .visitor,
                   !Defaults[.proDemoOfferShown] {
                    Defaults[.proDemoOfferShown] = true
                    navigator.present(.club)
                }
            #endif
            return
        }
        let dose: DosePrefill? = if productName != nil || unit != nil || amount != nil {
            DosePrefill(amount: amount, unit: unit, productName: productName)
        } else {
            nil
        }
        navigator.present(.quickLog(
            routine: nil,
            prefillSubstance: substance,
            prefillDose: dose,
            prefillRoute: route,
        ))
    }
}
