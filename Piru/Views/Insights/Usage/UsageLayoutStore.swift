import Foundation
import Observation

/// The user's arrangement of the Usage screen (Usage ▸ Edit Sections):
/// the order of its sections within each group and the ones hidden. Persisted
/// as two arrays of section raw values, and backed up.
@Observable @MainActor
final class UsageLayoutStore {
    static let shared = UsageLayoutStore()

    nonisolated static let orderKey = "usageSectionOrder"
    nonisolated static let hiddenKey = "usageSectionsHidden"

    @ObservationIgnored
    private let defaults: UserDefaults

    private(set) var layout: UsageLayout {
        didSet {
            guard layout != oldValue else { return }
            if layout == .default {
                defaults.removeObject(forKey: Self.orderKey)
                defaults.removeObject(forKey: Self.hiddenKey)
            } else {
                defaults.set(layout.order.map(\.rawValue), forKey: Self.orderKey)
                defaults.set(layout.hidden.map(\.rawValue).sorted(), forKey: Self.hiddenKey)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = Self.load(from: defaults)
    }

    private static func load(from defaults: UserDefaults) -> UsageLayout {
        guard let order = defaults.stringArray(forKey: orderKey) else { return .default }
        return UsageLayout(order: order, hidden: defaults.stringArray(forKey: hiddenKey) ?? [])
    }

    /// Re-reads the layout after an import rewrote it.
    func reloadFromDefaults() {
        let stored = Self.load(from: defaults)
        if stored != layout { layout = stored }
    }

    var isDefault: Bool {
        layout == .default
    }

    func setHidden(_ section: UsageSectionID, _ hidden: Bool) {
        if hidden {
            layout.hidden.insert(section)
        } else {
            layout.hidden.remove(section)
        }
    }

    func move(in group: UsageSectionGroup, fromOffsets source: IndexSet, toOffset destination: Int) {
        layout.move(in: group, fromOffsets: source, toOffset: destination)
    }

    func apply(_ preset: UsagePreset) {
        layout.hidden = preset.hidden
    }

    func reset() {
        layout = .default
    }
}
