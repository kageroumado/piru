import SwiftData
import SwiftUI

/// A screen of the first run after the opening question.
enum OnboardingRoute: Hashable {
    /// The pictures behind Everything Else.
    case forms
    case pick(LogKind)
    case example(OnboardingSubject)
    case setup(MedicationChoice, LogKind)
    case cup(CupFamily)
    case say(EverydayForm)
    case logged
    case sources
    case steps(ImportSource)
    case sync
    case arrived
}

/// What an example shows and what the button under it goes on to log.
enum OnboardingSubject: Hashable {
    case medication(MedicationChoice, LogKind)
    case cup(CupFamily)
    case form(EverydayForm)
}

/// Where the first run is, what it has logged, and how it ends. The screens
/// report what was tapped; every "what comes next" is decided here.
@Observable
@MainActor
final class OnboardingFlow {
    var path: [OnboardingRoute] = []

    /// The doses logged so far, oldest first, for the screen that lists them.
    private(set) var logged: [LoggedLine] = []

    private(set) var isFinished = false

    /// Presents the app's own sheets over the first run, which covers the ones
    /// ``AppNavigator/shared`` presents.
    let sheets: AppNavigator
    let arrival: JournalArrival

    init() {
        let sheets = AppNavigator(selectedTab: .journal)
        self.sheets = sheets
        arrival = JournalArrival(sheets: sheets)
    }

    // MARK: Forward

    func choose(_ kind: LogKind) {
        switch kind {
        case .medication, .supplements, .hormones: path.append(.pick(kind))
        case .hotDrinks: path.append(.example(.cup(.hot)))
        case .drinks: path.append(.example(.cup(.alcohol)))
        case .everythingElse: path.append(.forms)
        }
    }

    func choose(_ form: EverydayForm) {
        path.append(.example(.form(form)))
    }

    /// A substance from the search behind Something Else opens the quick log,
    /// which has a field for everything there is to say about it.
    func choose(_ medication: MedicationChoice, kind: LogKind) {
        if kind == .everythingElse {
            finish(landing: .quickLog(substance: medication.substance, productName: medication.productName))
        } else {
            path.append(.example(.medication(medication, kind)))
        }
    }

    /// From an example to logging, or setting up, what it showed.
    func start(_ subject: OnboardingSubject) {
        switch subject {
        case let .medication(choice, kind): path.append(.setup(choice, kind))
        case let .cup(family): path.append(.cup(family))
        case let .form(form): path.append(.say(form))
        }
    }

    func didLog(_ line: LoggedLine) {
        logged.append(line)
        // The form just used is spent: Back from the list must not offer to log
        // the same dose again.
        path.removeLast()
        path.append(.logged)
    }

    /// Back to the screen that logs, for another of the same.
    func logAnother() {
        path.removeLast()
        if case let .example(subject)? = path.last { start(subject) }
    }

    // MARK: Ending

    /// What the app opens once the first run is off the screen.
    enum Landing: Equatable {
        case journal
        /// The quick log with this substance staged.
        case quickLog(substance: String, productName: String?)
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
        guard case let .quickLog(substance, productName) = pendingLanding else { return }
        navigator.present(.quickLog(
            routine: nil, prefillSubstance: substance,
            prefillDose: productName.map { DosePrefill(productName: $0) },
        ))
    }
}
