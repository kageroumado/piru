import Foundation
import SwiftData

/* SKIP @bridge */ public final class AndroidDrinkWidget: Sendable {
    /* SKIP @bridge */ public static let shared = AndroidDrinkWidget()

    private struct Serving: Codable, Equatable {
        let name: String
        let emoji: String
        let volume: Double
        let abv: Double

        var grams: Double { ByVolumeDosing.grams(volumeML: volume, abv: abv) }
    }

    private struct Snapshot: Codable {
        let journal: String
        let epoch: Int
        let servings: [Serving]
        let colors: [String: Int]
    }

    @MainActor
    private func skinColors() -> [String: Int] {
        let skin = Skin.current
        let colors = [
            "background": skin.background,
            "tile": skin.cardBackground,
            "ink": skin.palette.titleFill,
            "accent": skin.accent,
            "muted": skin.secondaryLabel,
        ]
        return colors.compactMapValues { color in
            guard let c = color.androidComponents else { return nil }
            func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
            return (255 << 24) | (byte(c.red) << 16) | (byte(c.green) << 8) | byte(c.blue)
        }
    }

    @MainActor
    private func current() throws -> Snapshot? {
        guard !PrivacySettings.hidesDetails(), !PrivacySettings.appLockEnabled(),
              PrivacySettings.lens() == .real
        else { return nil }

        let context = PiruAndroidLaunch.activeContainer.mainContext
        let descriptor = FetchDescriptor<CustomDrinkPreset>(
            predicate: #Predicate { $0.substanceName == "alcohol" },
            sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt), SortDescriptor(\.name)],
        )
        let servings = try context.fetch(descriptor).compactMap { preset -> Serving? in
            guard let volume = preset.volumeML, preset.strengthABV <= 100 else { return nil }
            let serving = Serving(name: preset.name, emoji: preset.emoji, volume: volume, abv: preset.strengthABV)
            return serving.grams.isFinite && serving.grams > 0 ? serving : nil
        }
        return Snapshot(
            journal: ProfileRegistry.activeProfileID().uuidString,
            epoch: JournalResetGeneration.current(),
            servings: Array(servings.prefix(3)),
            colors: skinColors(),
        )
    }

    /* SKIP @bridge */ public func snapshot() -> String {
        MainActor.assumeIsolated {
            guard let snapshot = try? current(), let data = try? JSONEncoder().encode(snapshot)
            else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /* SKIP @bridge */ public func log(_ displayed: String, _ index: Int) -> Bool {
        MainActor.assumeIsolated {
            guard let previous = try? JSONDecoder().decode(Snapshot.self, from: Data(displayed.utf8)),
                  previous.servings.indices.contains(index),
                  let live = try? current(),
                  live.journal == previous.journal,
                  live.epoch == previous.epoch,
                  live.servings.contains(previous.servings[index])
            else { return false }

            let serving = previous.servings[index]
            let context = PiruAndroidLaunch.activeContainer.mainContext
            let entry = DoseEntry(
                substance: "Alcohol",
                amount: serving.grams,
                unit: "g",
                route: .oral,
                volumeML: serving.volume,
                abv: serving.abv,
                drinkName: serving.name,
            )
            context.insert(entry)
            SessionService.assignSession(for: entry, in: context)
            do {
                try context.save()
                DoseLogService.shared.changed()
                return true
            } catch {
                context.rollback()
                return false
            }
        }
    }
}
