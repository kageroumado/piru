import Foundation
import Observation
import Synchronization
import WidgetKit

/// The active skin and colour-scheme override, persisted to the app group.
///
/// `Theme`'s accessors read `current` on every access, so any view that touches
/// `Theme.accent` (or the card modifiers) inside its `body` is tracked by
/// Observation and re-renders when the skin changes — the ~1,000 existing
/// `Theme.*` call sites become skin-reactive without being edited.
@Observable
@MainActor
final class SkinStore {
    static let shared = SkinStore(defaults: UserDefaults(suiteName: SkinDefaults.suite) ?? .standard)

    /// The skin this person picked, persisted.
    private(set) var chosen: Skin {
        didSet { mirrorCurrent() }
    }

    /// A skin being looked at in the picker. It dresses the whole app exactly
    /// as a chosen one would, so a paid skin can be seen on the person's own
    /// screens before it is bought; it is never persisted, so the extensions
    /// and the next launch never see it.
    private(set) var tryingOn: Skin? {
        didSet { mirrorCurrent() }
    }

    /// The skin the app is wearing.
    var current: Skin {
        renderingAs ?? tryingOn ?? chosen
    }

    /// Set only for the length of one synchronous offscreen render — see
    /// ``rendering(as:_:)``. Unobserved: nothing on screen may react to it.
    @ObservationIgnored private var renderingAs: Skin?

    /// Runs `render` with every `Theme` and `Font.piru` call site resolving to
    /// `skin`, which is how a preview draws the app's real views in a skin the
    /// app is not wearing. `render` must do all of its view evaluation before
    /// it returns — an `ImageRenderer` does — because the ~1,000 call sites
    /// read this store directly and cannot be scoped any other way.
    func rendering<T>(as skin: Skin, _ render: () -> T) -> T {
        renderingAs = skin
        defer { renderingAs = nil }
        return render()
    }

    private(set) var colorScheme: SkinColorScheme
    /// Whether a decorated skin draws its glyphs and blinkies. Ignored by
    /// skins without decorations.
    private(set) var decorationsEnabled: Bool

    private let defaults: UserDefaults

    /// `current` outside an offscreen render, for a read off the main
    /// thread: SwiftUI builds some rows there, and they read the
    /// semantic-color shorthands too.
    private nonisolated static let mirror = Mutex<Skin>(.piru)

    private func mirrorCurrent() {
        let skin = current
        Self.mirror.withLock { $0 = skin }
    }

    /// Installs itself as `Skin.current`'s provider so `Shared/` code (the
    /// semantic-color shorthands) reads the observable choice, not a stale
    /// UserDefaults snapshot. On the main thread the read goes through the
    /// store, so a `body` that reads it is tracked; elsewhere it reads the
    /// mirror.
    static func activate() {
        shared.mirrorCurrent()
        Skin.provideCurrent {
            guard Thread.isMainThread else { return mirror.withLock { $0 } }
            return MainActor.assumeIsolated { shared.current }
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        chosen = SkinDefaults.storedSkin(in: defaults)
        colorScheme = defaults[.skinColorScheme]
        decorationsEnabled = defaults[.skinDecorations]
        #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            // `-piruSkin <id>` / `-piruScheme light|dark` wear a skin at launch,
            // ownership ignored, so a screenshot can be taken of any skin. The
            // app-group plist is not writable from outside a running simulator
            // — cfprefsd serves its own cached copy and flushes it back over
            // any external edit — so the launch argument is the only hook.
            if let i = args.firstIndex(of: "-piruSkin"), args.indices.contains(i + 1),
               let forced = Skin(rawValue: args[i + 1]) {
                chosen = forced
            }
            if let i = args.firstIndex(of: "-piruScheme"), args.indices.contains(i + 1),
               let forced = SkinColorScheme(rawValue: args[i + 1]) {
                colorScheme = forced
            }
            // `-piruNoDecor` launches with the decoration layer off, to tell a
            // backdrop problem from everything else on a device.
            if args.contains("-piruNoDecor") { decorationsEnabled = false }
        #endif
    }

    func setDecorationsEnabled(_ enabled: Bool) {
        defaults[.skinDecorations] = enabled
        if enabled != decorationsEnabled { decorationsEnabled = enabled }
    }

    /// Always writes, so the app-group key exists for the extensions even when
    /// the choice equals the default; only mutates `current` on a real change.
    /// A skin this person does not own is refused.
    func setSkin(_ skin: Skin) {
        guard SkinDefaults.usable(skin, in: defaults) else { return }
        defaults[.skin] = skin
        let isNewChoice = skin != chosen
        changingLook(to: skin) {
            if tryingOn != nil { tryingOn = nil }
            if isNewChoice { chosen = skin }
        }
        // Widgets read the persisted choice; they only re-render on reload.
        if isNewChoice { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Runs `change`, which leaves the app wearing `skin`. When that is another
    /// skin than the one it has on, the change is shown (``SkinTransition``).
    private func changingLook(to skin: Skin, _ change: () -> Void) {
        if skin == current {
            change()
        } else {
            SkinTransition.perform(change)
        }
    }

    /// Wears `skin` without choosing it. `nil`, or the chosen skin, ends the
    /// try-on.
    func tryOn(_ skin: Skin?) {
        let next = skin == chosen ? nil : skin
        guard next != tryingOn else { return }
        changingLook(to: next ?? chosen) { tryingOn = next }
    }

    /// Ends a try-on for good: a skin this person may wear becomes their choice,
    /// and one they do not own comes off.
    func settleTryOn() {
        guard let skin = tryingOn else { return }
        if SkinDefaults.usable(skin, in: defaults) { setSkin(skin) } else { tryingOn = nil }
    }

    /// Re-resolves `current` after `SkinShop` rewrites the owned set: a refunded
    /// skin falls back to the default, and a restored one comes back, because
    /// the stored choice outlives both.
    func ownershipChanged() {
        let resolved = SkinDefaults.storedSkin(in: defaults)
        guard resolved != chosen else { return }
        chosen = resolved
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Re-reads the skin, color scheme and decorations from the suite after an
    /// import rewrote them.
    func reloadFromDefaults() {
        ownershipChanged()
        let scheme = defaults[.skinColorScheme]
        if scheme != colorScheme { colorScheme = scheme }
        let decorations = defaults[.skinDecorations]
        if decorations != decorationsEnabled { decorationsEnabled = decorations }
    }

    func setColorScheme(_ scheme: SkinColorScheme) {
        defaults[.skinColorScheme] = scheme
        if scheme != colorScheme { colorScheme = scheme }
    }
}
