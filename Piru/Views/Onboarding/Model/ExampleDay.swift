import Foundation

/// A made-up day, shown before anything is asked: what the Journal will hold
/// once this kind of thing is logged. Its amounts come from the same code that
/// logs them.
struct ExampleDay {
    struct Item: Identifiable {
        let id: Int
        let title: String
        let detail: String
        /// Minutes after midnight.
        let minutes: Int
        let tint: P3Color
    }

    struct Reminder {
        let title: String
        let message: String?
        let time: String
    }

    let title: LocalizedStringResource
    let items: [Item]
    /// What the phone would show for the first of them.
    var reminder: Reminder?
    /// Its rows are taken with a tap, as the Journal's My Meds are.
    var isChecklist = false

    @MainActor
    init(_ subject: OnboardingSubject, region: String?) {
        switch subject {
        case let .medication(choice, kind): self.init(medication: choice, kind: kind, region: region)
        case let .cup(family): self.init(cup: family, region: region)
        case let .form(form): self.init(form: form)
        }
    }

    @MainActor
    private init(medication choice: MedicationChoice, kind: LogKind, region: String?) {
        let picks = [choice] + Self.companions(of: choice, kind: kind, region: region)
        title = "A morning, one tap each"
        isChecklist = true
        if choice.rhythm != .asNeeded {
            let setup = MedicationSetup(choice: choice, kind: kind, region: region)
            if setup.amount == nil, let strength = setup.strengths.first { setup.pick(strength) }
            let words = setup.reminder(hidingName: false)
            reminder = Reminder(title: words.title, message: words.message, time: setup.firstTimeLabel)
        }
        items = picks.enumerated().map { index, pick in
            Item(
                id: index, title: pick.title, detail: pick.detail(for: kind) ?? "", minutes: MedicationChoice.Rhythm.morning + index * 5,
                tint: SubstanceColorStore.defaultTint(for: pick.substance),
            )
        }
    }

    /// Two others for the same morning. Medications each come from a class of
    /// their own: two of one class are rarely taken together, and a pair of
    /// them reads as a mistake.
    @MainActor
    private static func companions(of choice: MedicationChoice, kind: LogKind, region: String?) -> [MedicationChoice] {
        var classes = Set([SubstanceLibrary.lookup(choice.substance)?.category])
        return Array(
            StarterList.choices(for: kind == .hormones ? .supplements : kind, region: region)
                .filter { $0.substance != choice.substance && $0.rhythm == .daily(minutes: MedicationChoice.Rhythm.morning) }
                .filter { kind != .medication || classes.insert(SubstanceLibrary.lookup($0.substance)?.category).inserted }
                .prefix(2),
        )
    }

    @MainActor
    private init(cup family: CupFamily, region: String?) {
        let pours: [(CupType, Int)] = family == .hot
            ? [(.espresso, 8 * 60 + 10), (.filter, 10 * 60 + 40), (.blackTea, 15 * 60 + 30)]
            : [(.beer, 19 * 60 + 30), (.wine, 21 * 60)]
        title = family == .hot ? "A day, cup by cup" : "An evening, glass by glass"
        let tint = SubstanceColorStore.defaultTint(for: family.substance)
        let substance = SubstanceLibrary.lookup(family.substance)?.displayTitle ?? family.substance
        items = pours.enumerated().map { index, pour in
            let draft = CupDraft(family: family, region: region)
            draft.choose(pour.0)
            return Item(
                id: index, title: String(localized: pour.0.title), detail: "\(substance) · \(draft.amountLabel)",
                minutes: pour.1, tint: tint,
            )
        }
    }

    @MainActor
    private init(form: EverydayForm) {
        let hours: [Double] = switch form {
        case .cigarette: [7.75, 10.5, 13.25, 16.5, 21.5]
        case .vape: [9, 22]
        case .joint: [21.5]
        case .bowl: [20, 22]
        case .hookah: [21]
        }
        title = switch form {
        case .cigarette: "A day, cigarette by cigarette"
        case .vape: "A day, in two entries"
        case .joint, .bowl, .hookah: "An evening"
        }
        let dose = SpokenDose(form: form)
        let tint = SubstanceColorStore.defaultTint(for: dose.substance)
        items = hours.enumerated().map { index, hour in
            Item(id: index, title: dose.amountLabel, detail: dose.substanceTitle, minutes: Int(hour * 60), tint: tint)
        }
    }
}

extension String? {
    /// The country whose boxes, glasses and units the first run speaks in.
    static var firstRunRegion: String? {
        Locale.current.region?.identifier
    }
}
