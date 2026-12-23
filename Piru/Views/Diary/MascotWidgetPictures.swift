import SwiftUI
import WidgetKit

/// Keeps the widget's pictures of Piru in step with what they wear.
@MainActor
enum MascotWidgetPictures {
    private static var pending: Task<Void, Never>?
    private static let pixels = 520
    /// Someone trying on hats changes clothes faster than a widget needs to know.
    private static let settle: Duration = .seconds(2)
    private static let stampKey = "mascotWidgetStamp"

    private static var store: UserDefaults {
        UserDefaults(suiteName: SkinDefaults.suite) ?? .standard
    }

    /// Draws the pictures again shortly after the last change.
    static func outfitChanged() {
        pending?.cancel()
        pending = Task(name: "Draw Piru for the widget") {
            try? await Task.sleep(for: settle)
            guard !Task.isCancelled else { return }
            await write(OutfitStore.shared.outfit)
        }
    }

    /// Draws them only when the files are missing or the outfit or scenery changed.
    static func refreshAtLaunch() {
        let outfit = OutfitStore.shared.outfit
        guard needsWrite(for: outfit) else { return }
        outfitChanged()
    }

    static func needsWrite(for outfit: Outfit, in defaults: UserDefaults = store) -> Bool {
        guard defaults.data(forKey: stampKey) == stamp(for: outfit) else { return true }
        for asleep in [false, true] {
            for dark in [false, true] {
                guard let url = MascotWidgetFiles.url(asleep: asleep, dark: dark),
                      FileManager.default.fileExists(atPath: url.path)
                else { return true }
            }
        }
        return false
    }

    static func stamp(for outfit: Outfit) -> Data {
        var shown = outfit
        shown.earned = []
        shown.saved = []
        shown.scenery = outfit.background.rawValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(shown)) ?? Data()
    }

    static func write(_ outfit: Outfit) async {
        let scenery = outfit.background
        var wroteAll = true
        for asleep in [false, true] {
            for dark in [false, true] {
                guard let url = MascotWidgetFiles.url(asleep: asleep, dark: dark) else { return }
                let onDark = scenery.isDark(hour: 12) ?? dark
                let request = MascotPictures.Request(outfit: outfit, dark: onDark, pixels: pixels, asleep: asleep)
                guard let piru = await MascotPictures.shared.picture(request) else {
                    wroteAll = false
                    continue
                }
                let picture = ZStack {
                    MascotSceneryView(scenery: scenery, isStill: true, date: Calendar.current.date(bySettingHour: asleep ? 1 : 11, minute: 0, second: 0, of: .now) ?? .now)
                    Image(decorative: piru, scale: 1).resizable().padding(CGFloat(pixels) * 0.04)
                }
                .frame(width: CGFloat(pixels), height: CGFloat(pixels))
                let renderer = ImageRenderer(content: picture)
                renderer.scale = 1
                guard let image = renderer.cgImage else {
                    wroteAll = false
                    continue
                }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if SharePiruCard.write(image, to: url) == nil {
                    wroteAll = false
                }
            }
        }
        if wroteAll {
            store.set(stamp(for: outfit), forKey: stampKey)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: MascotWidgetFiles.widgetKind)
    }
}
