import Foundation

extension EverydayForm {
    var title: LocalizedStringResource {
        switch self {
        case .cigarette: "Cigarette"
        case .vape: "Vape"
        case .joint: "Joint"
        case .bowl: "Bowl or Bong"
        case .hookah: "Hookah"
        }
    }
}

/// One everyday form of one substance, as search lists it: "Vape" holds
/// nicotine for one person and cannabis for another, so it is two rows.
struct EverydayDose: Identifiable, Hashable {
    let form: EverydayForm
    let substance: String

    var id: String {
        "\(form.rawValue)|\(substance.lowercased())"
    }

    /// The forms whose name starts a word with `query`, in the app language or
    /// in English. Two letters at least, so one keystroke lists no smoking.
    static func matching(_ query: String) -> [Self] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 2 else { return [] }
        return EverydayForm.allCases
            .filter { form in
                [String(localized: form.title), form.rawValue]
                    .flatMap { $0.lowercased().split(separator: " ") }
                    .contains { $0.hasPrefix(needle) || needle == "\($0)s" }
            }
            .flatMap { form in form.substances.map { Self(form: form, substance: $0) } }
    }
}
