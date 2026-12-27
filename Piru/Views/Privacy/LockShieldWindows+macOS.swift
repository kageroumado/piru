import AppKit
import SwiftUI

/// Draws the Mac's lock screen in a panel of its own over each Piru window,
/// above everything that hangs off the window.
///
/// A sheet, alert, confirmation dialog, file panel or popover that a view
/// presents itself is a window of its own attached to the journal window, so
/// the lock screen drawn in the window's content (``View/privacyShield()``)
/// sits under it, and the navigator's `dismissAll()` cannot reach it. While
/// Piru is locked each of those windows is also made invisible and deaf to the
/// pointer, the panel holds the keyboard, and the panel is the only part of
/// Piru's windows left in the accessibility tree. Their SwiftUI state is left
/// alone: ending an AppKit sheet behind SwiftUI's back leaves its binding set,
/// so a sheet open at the lock is there again, unchanged, at the unlock.
@MainActor
final class LockShieldWindows {
    static let shared = LockShieldWindows(lock: .shared)

    private let lock: AppLockStore
    private let windows: @MainActor () -> [NSWindow]
    private var shields: [ObjectIdentifier: ShieldPanel] = [:]
    private var saved: [ObjectIdentifier: SavedWindow] = [:]
    private var observers: [any NSObjectProtocol] = []

    /// - Parameter windows: The windows to cover and hide; every window of the
    ///   app unless a test names its own.
    init(lock: AppLockStore, windows: @escaping @MainActor () -> [NSWindow] = { NSApp.windows }) {
        self.lock = lock
        self.windows = windows
        lock.listen { [weak self] event in
            if event != .enabledChanged { self?.refresh() }
        }
    }

    /// Follow windows as they open, take the keyboard, present a sheet or a
    /// popover, and come back from the Dock. Call once, on an instance that
    /// lives as long as the app: the observers hold it.
    func install() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let changes: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didResizeNotification,
            NSApplication.didBecomeActiveNotification,
            NSPopover.didShowNotification,
        ]
        observers = changes.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let isShield = note.object is ShieldPanel
                MainActor.assumeIsolated {
                    if !isShield { self.refresh() }
                }
            }
        }
        // The sheet is not attached yet when this arrives; it is the turn after.
        observers.append(center.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { _ in
            Task(name: "Hide a sheet presented while locked") { @MainActor in self.refresh() }
        })
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = (note.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                if let closing, let shield = self.shields.removeValue(forKey: closing) { shield.detach() }
            }
        })
    }

    /// Cover every Piru window and hide what hangs off it while Piru is locked;
    /// give it all back once it is not.
    func refresh() {
        guard lock.isLocked else {
            uncover()
            return
        }
        let all = windows()
        let roots = all.filter { Self.isPiruWindow($0) && $0.isVisible }
        let live = Set(roots.map(ObjectIdentifier.init))
        for (id, shield) in shields where !live.contains(id) {
            shield.detach()
            shields[id] = nil
        }
        for root in roots {
            cover(root)
            // The whole frame, so the toolbar goes with the content: it is
            // drawn in the title bar, outside the view the in-content shield
            // hides from accessibility.
            save(root, hiding: root.contentView?.superview ?? root.contentView)
        }
        for window in all where !(window is ShieldPanel) && window.isAttached {
            guard Self.isPiruWindow(window.root) else { continue }
            hide(window)
        }
        takeKeyboard()
    }

    // MARK: - Covering

    private func cover(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        let shield = shields[id] ?? ShieldPanel()
        shields[id] = shield
        if shield.frame != window.frame {
            shield.setFrame(window.frame, display: false)
        }
        let siblings = (window.childWindows ?? []).contains { $0 !== shield } || !window.sheets.isEmpty
        if shield.parent !== window || siblings {
            // Added last, it is ordered above the sheets and popovers already there.
            window.removeChildWindow(shield)
            window.addChildWindow(shield, ordered: .above)
        }
        if NSApp.isActive {
            shield.orderFront(nil)
        }
    }

    private func hide(_ window: NSWindow) {
        save(window, hiding: window.contentView)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
    }

    /// Takes `window` out of the accessibility tree, keeping what it had so the
    /// unlock puts back exactly that. A hidden view leaves the tree with
    /// everything under it; `accessibilityHidden` is set as well for clients
    /// that read the attribute. `setAccessibilityElement(false)` would not do:
    /// an ignored element hands its children up to its parent.
    private func save(_ window: NSWindow, hiding view: NSView?) {
        let id = ObjectIdentifier(window)
        // A record whose window is gone may share the identifier of a new one.
        if saved[id]?.window !== window {
            saved[id] = SavedWindow(window: window, view: view)
        }
        window.setAccessibilityHidden(true)
        view?.setAccessibilityHidden(true)
        view?.isHidden = true
    }

    /// The keys go to the shield over the window that had them. The menu bar's
    /// own panel keeps them: it shows nothing of the journal while locked, and
    /// it closes when it loses them.
    private func takeKeyboard() {
        guard NSApp.isActive else { return }
        let owner: NSWindow? = if let key = NSApp.keyWindow {
            key is ShieldPanel ? nil : key.root
        } else {
            NSApp.mainWindow?.root ?? shields.values.first?.parent
        }
        guard let owner, let shield = shields[ObjectIdentifier(owner)] else { return }
        shield.makeKey()
    }

    private func uncover() {
        guard !shields.isEmpty || !saved.isEmpty else { return }
        for record in saved.values {
            record.restore()
        }
        saved = [:]
        let keyOwner = shields.values.first(where: \.isKeyWindow)?.parent
        for shield in shields.values {
            shield.detach()
        }
        shields = [:]
        // The sheet on top had the keys before the lock and gets them back.
        if let keyOwner {
            var top = keyOwner
            while let sheet = top.attachedSheet {
                top = sheet
            }
            top.makeKey()
        }
    }

    /// A window of the journal or Settings: titled, standing on its own, and
    /// neither a panel nor a shield. The menu bar item's window is a panel.
    private static func isPiruWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled) && !window.isAttached
    }
}

/// What a window and its hidden view were before the lock.
private struct SavedWindow {
    weak var window: NSWindow?
    weak var view: NSView?
    let alpha: CGFloat
    let ignoredMouse: Bool
    let accessibilityHidden: Bool
    let viewHidden: Bool
    let viewAccessibilityHidden: Bool

    init(window: NSWindow, view: NSView?) {
        self.window = window
        self.view = view
        alpha = window.alphaValue
        ignoredMouse = window.ignoresMouseEvents
        accessibilityHidden = window.isAccessibilityHidden()
        viewHidden = view?.isHidden ?? false
        viewAccessibilityHidden = view?.isAccessibilityHidden() ?? false
    }

    func restore() {
        if let window {
            window.alphaValue = alpha
            window.ignoresMouseEvents = ignoredMouse
            window.setAccessibilityHidden(accessibilityHidden)
        }
        if let view {
            view.isHidden = viewHidden
            view.setAccessibilityHidden(viewAccessibilityHidden)
        }
    }
}

private extension NSWindow {
    /// A sheet, or a child window such as a popover's.
    var isAttached: Bool {
        sheetParent != nil || parent != nil
    }

    /// The window this one hangs off, through any nesting of sheets and children.
    var root: NSWindow {
        var window = self
        while let up = window.sheetParent ?? window.parent {
            window = up
        }
        return window
    }
}

/// The borderless panel the lock screen is drawn in. It takes the keyboard
/// even while its window has a sheet open, and closes for nothing: Escape and
/// ⌘W do nothing, and it leaves only with the lock.
private final class ShieldPanel: NSPanel {
    @Observable
    final class Activity {
        var isActive = false
    }

    private let activity = Activity()

    convenience init() {
        self.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        worksWhenModal = true
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        contentView = NSHostingView(rootView: ShieldRoot(activity: activity))
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    override func becomeKey() {
        super.becomeKey()
        activity.isActive = true
    }

    override func resignKey() {
        super.resignKey()
        activity.isActive = false
    }

    override func cancelOperation(_: Any?) {}

    override func performClose(_: Any?) {
        NSSound.beep()
    }

    func detach() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }

    private struct ShieldRoot: View {
        let activity: Activity
        @State private var skins = SkinStore.shared

        var body: some View {
            // The shield that holds the keys starts Touch ID, so two windows
            // never ask at once.
            AppLockScreen(isActive: activity.isActive)
                .tint(Theme.accent)
                .fontDesign(skins.current.fontDesign)
        }
    }
}
