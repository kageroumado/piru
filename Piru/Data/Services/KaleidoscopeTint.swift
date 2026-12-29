import Foundation
import Observation
import SwiftUI
import Synchronization

/// The Kaleidoscope's two engines, as Reformer on ely.pink names them.
nonisolated enum KaleidoscopeEngine: String, Codable, CaseIterable, Sendable {
    /// Light in a folded space.
    case fractal
    /// An endless building, drawn in its edges only.
    case halls
}

/// What a person has set about the Kaleidoscope skin. Everything has the value
/// the skin comes with, so a stored copy from an older build reads as itself
/// plus those.
nonisolated struct KaleidoscopeSettings: Codable, Equatable, Sendable {
    /// The hue the colors stay at, in degrees. `nil` lets them travel round
    /// the wheel, which is how the skin comes.
    var fixedHue: Double?
    /// Which of the skin's two engines draws the scene.
    var engine = KaleidoscopeEngine.fractal
    /// The word the pattern grows from. See `KaleidoscopePattern`.
    var seed = KaleidoscopePattern.defaultSeed
    /// How many mirrors fold the picture: 0, 1, 4 or 6.
    var mirrors = 6
    /// How close the eye stands, 0 (wide) to 1 (close).
    var zoom = 0.5
    /// How fast the scene's clock runs against the wall's.
    var speed = 1.0
    /// How far the view runs before the mirrors fold it, 0 to 1.
    var melt = 0.0
    /// The halls: how many times the block is cut, 0 (twice) to 1 (five
    /// times), and how heavy its lines are drawn, 0 to 1.
    var detail = 2.0 / 3
    var line = 0.5
    /// How far the picture is blurred, 0 to 1. A matter of reading and not of
    /// the pattern: Reset Pattern leaves it.
    var blur = 0.0
    /// The scene's clock when the speed last changed, and the wall clock
    /// then, so a change of speed carries on from where the picture is and
    /// does not throw it somewhere else.
    var clockValue = 0.0
    var clockSetAt = 0.0
    /// The line the eye flies down for ``seed``, once it has been looked for.
    var flight: KaleidoscopeFlight?

    static let mirrorChoices = [0, 1, 4, 6]
    /// Slow enough at the top that a full-screen pattern never changes fast.
    static let speedRange = 0.25 ... 2.0

    init() {}

    init(fixedHue: Double?) {
        self.fixedHue = fixedHue
    }

    private enum CodingKeys: String, CodingKey {
        case fixedHue
        case engine
        case detail
        case line
        case blur
        case seed
        case mirrors
        case zoom
        case speed
        case melt
        case clockValue
        case clockSetAt
        case flight
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fixedHue = try values.decodeIfPresent(Double.self, forKey: .fixedHue)
        // A name this build does not know reads as the engine the skin comes
        // with.
        engine = try values.decodeIfPresent(String.self, forKey: .engine).flatMap(KaleidoscopeEngine.init) ?? engine
        detail = try min(max(values.decodeIfPresent(Double.self, forKey: .detail) ?? detail, 0), 1)
        line = try min(max(values.decodeIfPresent(Double.self, forKey: .line) ?? line, 0), 1)
        blur = try min(max(values.decodeIfPresent(Double.self, forKey: .blur) ?? blur, 0), 1)
        seed = try values.decodeIfPresent(String.self, forKey: .seed) ?? seed
        let stored = try values.decodeIfPresent(Int.self, forKey: .mirrors) ?? mirrors
        mirrors = Self.mirrorChoices.contains(stored) ? stored : mirrors
        zoom = try min(max(values.decodeIfPresent(Double.self, forKey: .zoom) ?? zoom, 0), 1)
        let pace = try values.decodeIfPresent(Double.self, forKey: .speed) ?? speed
        speed = min(max(pace, Self.speedRange.lowerBound), Self.speedRange.upperBound)
        melt = try min(max(values.decodeIfPresent(Double.self, forKey: .melt) ?? melt, 0), 1)
        clockValue = try values.decodeIfPresent(Double.self, forKey: .clockValue) ?? clockValue
        clockSetAt = try values.decodeIfPresent(Double.self, forKey: .clockSetAt) ?? clockSetAt
        // A flight planned for another arithmetic, or one that does not say
        // which, is dropped here and looked for again.
        let planned = try? values.decodeIfPresent(KaleidoscopeFlight.self, forKey: .flight)
        flight = planned?.arithmetic == KaleidoscopeFlight.arithmetic ? planned : nil
    }

    /// The scene's clock at wall-clock `time`.
    func clock(at time: Double) -> Double {
        clockValue + (time - clockSetAt) * speed
    }

    /// Everything the scene draws from.
    var scene: KaleidoscopeScene {
        let pattern = KaleidoscopePattern(seed: seed)
        let known = seed == KaleidoscopePattern.defaultSeed ? KaleidoscopeFlight.piru : flight
        return KaleidoscopeScene(
            pattern: pattern,
            // Until the search has run: the middle of the cell.
            flight: known ?? KaleidoscopeFlight(x: pattern.tile / 2, y: pattern.tile / 2, start: 0),
            mirrors: mirrors,
            view: 1.6 - 1.1 * zoom,
            melt: melt,
            fixedHue: fixedHue,
            engine: engine,
            cuts: 2 + (detail * 3).rounded(),
            lineWidth: 0.6 + 0.9 * line,
            blur: blur,
        )
    }

    static func stored(in defaults: UserDefaults) -> KaleidoscopeSettings {
        guard let data = defaults[.skinKaleidoscope],
              let settings = try? JSONDecoder().decode(KaleidoscopeSettings.self, from: data) else {
            return KaleidoscopeSettings()
        }
        return settings
    }

    func store(in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults[.skinKaleidoscope] = data
        }
    }
}

/// The Kaleidoscope skin's settings, the hue its app colors are at, and the
/// palette for that hue.
///
/// The scene's light moves continuously, a fifth of a degree a second. The
/// app's colors follow it in steps: each step re-renders every view that reads
/// a `Theme` color, which once every ``stepInterval`` seconds costs nothing and
/// once a frame would cost the app its frame rate. A step is ``stepDegrees``
/// of hue, below what the eye catches.
///
/// `Skin.palette` reads ``look`` through `Skin.kaleidoscopeLook`, so a view
/// body that touches a `Theme` color while the skin is worn is tracked by
/// Observation and follows the step.
@Observable
@MainActor
final class KaleidoscopeTint {
    static let shared = KaleidoscopeTint(defaults: UserDefaults(suiteName: SkinDefaults.suite) ?? .standard)

    nonisolated static let stepInterval: Duration = .seconds(20)
    nonisolated static let stepDegrees: Double = 4

    private(set) var settings: KaleidoscopeSettings
    /// What the backdrop draws: ``settings`` worked out once a change, not
    /// once a frame.
    private(set) var scene: KaleidoscopeScene
    /// The hue the app's colors are at now: the picked one, or the scene's own
    /// to the nearest step.
    private(set) var hue: Double
    private(set) var look: SkinKaleidoscopeLook {
        didSet {
            let look = look
            Self.mirror.withLock { $0 = look }
        }
    }

    /// ``look``, for a read off the main thread.
    private nonisolated static let mirror = Mutex<SkinKaleidoscopeLook>(KaleidoscopePalette.look(hue: KaleidoscopeMotion.hueRest))

    private let defaults: UserDefaults
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var planning: Task<Void, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        var settings = KaleidoscopeSettings.stored(in: defaults)
        #if DEBUG
            // `-piruKaleidoscopeHue <degrees>` holds the colors at a hue,
            // `-piruKaleidoscopeSeed <word>` grows another pattern and
            // `-piruKaleidoscopeEngine fractal|halls` picks the engine and
            // `-piruKaleidoscopeBlur <0 to 1>` blurs the picture, for this
            // launch, to look at one in the simulator or a screenshot.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-piruKaleidoscopeHue"), args.indices.contains(i + 1), let held = Double(args[i + 1]) {
                settings.fixedHue = held
            }
            if let i = args.firstIndex(of: "-piruKaleidoscopeEngine"), args.indices.contains(i + 1), let engine = KaleidoscopeEngine(rawValue: args[i + 1]) {
                settings.engine = engine
            }
            if let i = args.firstIndex(of: "-piruKaleidoscopeBlur"), args.indices.contains(i + 1), let blur = Double(args[i + 1]) {
                settings.blur = min(max(blur, 0), 1)
            }
            if let i = args.firstIndex(of: "-piruKaleidoscopeSeed"), args.indices.contains(i + 1) {
                settings.seed = args[i + 1]
                settings.flight = nil
            }
        #endif
        let hue = Self.hue(for: settings, at: Date.now.timeIntervalSinceReferenceDate, travels: Self.travels)
        self.settings = settings
        scene = settings.scene
        self.hue = hue
        look = KaleidoscopePalette.look(hue: hue)
    }

    /// Installs itself as the skin's source of colors and starts following
    /// the scene.
    static func activate() {
        let look = shared.look
        mirror.withLock { $0 = look }
        Skin.provideKaleidoscopeLook {
            guard Thread.isMainThread else { return mirror.withLock { $0 } }
            return MainActor.assumeIsolated { shared.look }
        }
        shared.follow()
        shared.planFlightIfNeeded()
    }

    // MARK: - Changes

    /// Holds the colors at `hue`, or lets them travel again with `nil`.
    func setFixedHue(_ hue: Double?) {
        change { $0.fixedHue = hue }
        refresh()
    }

    /// Grows the pattern from another word. The line the eye flies down is
    /// looked for off the main actor; until it is found the eye flies down
    /// the middle of the cell.
    func setSeed(_ seed: String) {
        guard seed != settings.seed else { return }
        change {
            $0.seed = seed
            $0.flight = nil
        }
        planFlightIfNeeded()
    }

    func setMirrors(_ mirrors: Int) {
        guard KaleidoscopeSettings.mirrorChoices.contains(mirrors) else { return }
        change { $0.mirrors = mirrors }
    }

    func setZoom(_ zoom: Double) {
        change { $0.zoom = min(max(zoom, 0), 1) }
    }

    func setMelt(_ melt: Double) {
        change { $0.melt = min(max(melt, 0), 1) }
    }

    func setBlur(_ blur: Double) {
        change { $0.blur = min(max(blur, 0), 1) }
    }

    func setEngine(_ engine: KaleidoscopeEngine) {
        change { $0.engine = engine }
    }

    func setDetail(_ detail: Double) {
        change { $0.detail = min(max(detail, 0), 1) }
    }

    func setLine(_ line: Double) {
        change { $0.line = min(max(line, 0), 1) }
    }

    /// The scene's clock carries on from where it is, at the new pace.
    func setSpeed(_ speed: Double) {
        let now = Date.now.timeIntervalSinceReferenceDate
        change {
            $0.clockValue = $0.clock(at: now)
            $0.clockSetAt = now
            $0.speed = min(max(speed, KaleidoscopeSettings.speedRange.lowerBound), KaleidoscopeSettings.speedRange.upperBound)
        }
    }

    /// The pattern as the skin comes. The colors are left as they are set.
    func resetPattern() {
        let kept = settings
        change {
            $0 = KaleidoscopeSettings(fixedHue: kept.fixedHue)
            $0.blur = kept.blur
        }
    }

    /// Whether the pattern is anything but the one the skin comes with.
    var patternIsChanged: Bool {
        var plain = KaleidoscopeSettings(fixedHue: settings.fixedHue)
        plain.clockValue = settings.clockValue
        plain.clockSetAt = settings.clockSetAt
        plain.flight = settings.flight
        plain.blur = settings.blur
        return plain != settings
    }

    private func change(_ edit: (inout KaleidoscopeSettings) -> Void) {
        var next = settings
        edit(&next)
        guard next != settings else { return }
        settings = next
        scene = next.scene
        next.store(in: defaults)
    }

    // MARK: - The eye's line

    /// A pause before the search starts, so a word being typed is searched
    /// for once, when the typing stops.
    private static let planDelay: Duration = .milliseconds(700)

    private func planFlightIfNeeded() {
        planning?.cancel()
        let seed = settings.seed
        guard seed != KaleidoscopePattern.defaultSeed, settings.flight == nil else { return }
        planning = Task(name: "Plan Kaleidoscope flight", priority: .utility) { [weak self] in
            try? await Task.sleep(for: Self.planDelay)
            guard !Task.isCancelled else { return }
            let flight = await Self.planFlight(seed: seed)
            guard !Task.isCancelled, let self, self.settings.seed == seed else { return }
            self.change { $0.flight = flight }
        }
    }

    /// The search, off the main actor. It stops early when its task is
    /// cancelled.
    @concurrent
    private nonisolated static func planFlight(seed: String) async -> KaleidoscopeFlight {
        KaleidoscopeFlight.plan(for: KaleidoscopePattern(seed: seed))
    }

    // MARK: - The app's colors

    /// Brings the colors to where the scene is now.
    func refresh() {
        let next = Self.hue(for: settings, at: Date.now.timeIntervalSinceReferenceDate, travels: Self.travels)
        guard next != hue else { return }
        hue = next
        look = KaleidoscopePalette.look(hue: next)
    }

    private func follow() {
        ticking?.cancel()
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.stepInterval)
                self?.refresh()
            }
        }
    }

    /// Whether the scene is moving at all. With Reduce Motion on, or the
    /// decorations off, it is held at its first frame and the colors rest
    /// with it.
    private static var travels: Bool {
        #if canImport(UIKit)
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
        #else
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
        return !reduceMotion && SkinStore.shared.decorationsEnabled
    }

    nonisolated static func hue(for settings: KaleidoscopeSettings, at time: Double, travels: Bool) -> Double {
        if let fixed = settings.fixedHue { return fixed }
        guard travels else { return KaleidoscopeMotion.hueRest }
        let exact = KaleidoscopeMotion.hue(at: time)
        return (exact / stepDegrees).rounded(.down) * stepDegrees
    }
}
