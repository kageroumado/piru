import SwiftData
import SwiftUI

/// A screen of the first run after the opening question.
enum OnboardingRoute: Hashable {
    /// Disambiguates Medical vs Full catalog when the user selected both
    /// clinical categories and Everything Else.
    case libraryMode(Set<LogKind>)
    /// The pictures behind Everything Else.
    case forms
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

    private(set) var isFinished = false

    /// Presents the app's own sheets over the first run, which covers the ones
    /// ``AppNavigator/shared`` presents.
    let sheets: AppNavigator
    let arrival: JournalArrival
    @ObservationIgnored private let applyLibraryMode: (LibraryMode) -> Void

    init(applyLibraryMode: @escaping (LibraryMode) -> Void = { UserProfileStore.shared.setLibraryMode($0) }) {
        let sheets = AppNavigator(selectedTab: .journal)
        self.sheets = sheets
        arrival = JournalArrival(sheets: sheets)
        self.applyLibraryMode = applyLibraryMode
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
            applyLibraryMode(.full)
            advance(after: kinds)
        } else {
            applyLibraryMode(.medical)
            advance(after: kinds)
        }
    }

    func chooseLibraryMode(_ mode: LibraryMode, for kinds: Set<LogKind>) {
        applyLibraryMode(mode)
        advance(after: kinds)
    }

    private func advance(after kinds: Set<LogKind>) {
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

    // MARK: Ending

    /// What the app opens once the first run is off the screen.
    enum Landing: Equatable {
        case journal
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
        UserDefaults.standard.set(true, forKey: OnboardingState.completedKey)
        OnboardingTips.markOnboardingComplete()
        isFinished = true
    }

    private static var pendingLanding = Landing.journal

    static func openLanding(navigator: AppNavigator = .shared) {
        defer { pendingLanding = .journal }
        guard case let .quickLog(substance, productName, route, unit, amount) = pendingLanding else { return }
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
