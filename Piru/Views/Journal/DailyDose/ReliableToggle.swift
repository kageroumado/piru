import SwiftUI
#if canImport(UIKit) && !SKIP
    import UIKit
#endif

/// Native `Toggle` that recovers from iOS 27 Liquid Glass `UISwitch` dropping
/// rapid (<13 ms) taps before firing `UIControl.Event.valueChanged`.
///
/// Native human taps, switch dragging, haptics, and VoiceOver activation remain
/// untouched: the UIKit tap observer only toggles if a tap landed on this row's
/// switch and neither the binding setter nor `UISwitch.isOn` changed within the
/// grace window.
struct ReliableToggle<Label: View>: View {
    private let isOn: Binding<Bool>
    private let accessibilityID: String?
    private let label: Label

    #if canImport(UIKit) && !SKIP
        @Environment(\.isEnabled) private var isEnabled
        @State private var tracker = ReliableToggleTracker()
    #endif

    init(isOn: Binding<Bool>, accessibilityID: String? = nil, @ViewBuilder label: () -> Label) {
        self.isOn = isOn
        self.accessibilityID = accessibilityID
        self.label = label()
    }

    init(_ titleKey: LocalizedStringKey, isOn: Binding<Bool>, accessibilityID: String? = nil) where Label == Text {
        self.isOn = isOn
        self.accessibilityID = accessibilityID
        self.label = Text(titleKey)
    }

    var body: some View {
        #if canImport(UIKit) && !SKIP
            let tracked = Binding<Bool>(
                get: { isOn.wrappedValue },
                set: { newValue in
                    tracker.recordNativeWrite()
                    isOn.wrappedValue = newValue
                },
            )
            // Attach the accessibility identifier directly on the `Toggle` rather than
            // on the outer wrapper so SwiftUI does not duplicate the `AXUniqueId` onto
            // the background `UIViewRepresentable` fallback host.
            toggleControl(isOn: tracked)
                .background {
                    SwitchFastTapFallback(
                        tracker: tracker,
                        isEnabled: isEnabled,
                        currentValue: { isOn.wrappedValue },
                        setValue: { newValue in
                            withAnimation(.snappy(duration: 0.25)) {
                                isOn.wrappedValue = newValue
                            }
                        },
                    )
                    .accessibilityHidden(true)
                }
        #else
            toggleControl(isOn: isOn)
        #endif
    }

    @ViewBuilder
    private func toggleControl(isOn: Binding<Bool>) -> some View {
        if let accessibilityID {
            Toggle(isOn: isOn) { label }
                .accessibilityIdentifier(accessibilityID)
        } else {
            Toggle(isOn: isOn) { label }
        }
    }
}

#if canImport(UIKit) && !SKIP
    @MainActor
    private final class ReliableToggleTracker {
        private(set) var nativeWriteCount = 0
        var fallbackTask: Task<Void, Never>?

        func recordNativeWrite() {
            nativeWriteCount += 1
            fallbackTask?.cancel()
            fallbackTask = nil
        }

        func cancelPendingFallback() {
            fallbackTask?.cancel()
            fallbackTask = nil
        }
    }

    private struct SwitchFastTapFallback: UIViewRepresentable {
        let tracker: ReliableToggleTracker
        let isEnabled: Bool
        let currentValue: () -> Bool
        let setValue: (Bool) -> Void

        func makeCoordinator() -> Coordinator {
            Coordinator(tracker: tracker, isEnabled: isEnabled, currentValue: currentValue, setValue: setValue)
        }

        func makeUIView(context: Context) -> HostView {
            let view = HostView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            view.accessibilityElementsHidden = true
            view.coordinator = context.coordinator
            context.coordinator.hostView = view
            return view
        }

        func updateUIView(_ uiView: HostView, context: Context) {
            context.coordinator.hostView = uiView
            context.coordinator.tracker = tracker
            context.coordinator.isEnabled = isEnabled
            context.coordinator.currentValue = currentValue
            context.coordinator.setValue = setValue
        }

        static func dismantleUIView(_: HostView, coordinator: Coordinator) {
            coordinator.detach()
        }

        final class HostView: UIView {
            weak var coordinator: Coordinator?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if let window {
                    coordinator?.attach(to: window)
                } else {
                    coordinator?.detach()
                }
            }

            override func hitTest(_: CGPoint, with _: UIEvent?) -> UIView? {
                nil
            }
        }

        @MainActor
        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            private enum Metrics {
                static let switchZoneWidth: CGFloat = 84
                static let switchHitInset: CGFloat = -8
                static let nativeControlGraceMilliseconds = 80
            }

            weak var hostView: HostView?
            var tracker: ReliableToggleTracker
            var isEnabled: Bool
            var currentValue: () -> Bool
            var setValue: (Bool) -> Void

            private weak var window: UIWindow?
            private weak var recognizer: UITapGestureRecognizer?
            private weak var pendingSwitch: UISwitch?

            init(
                tracker: ReliableToggleTracker,
                isEnabled: Bool,
                currentValue: @escaping () -> Bool,
                setValue: @escaping (Bool) -> Void,
            ) {
                self.tracker = tracker
                self.isEnabled = isEnabled
                self.currentValue = currentValue
                self.setValue = setValue
            }

            func attach(to window: UIWindow) {
                if self.window === window, recognizer != nil { return }
                detach()
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false
                tap.delegate = self
                window.addGestureRecognizer(tap)
                self.window = window
                recognizer = tap
            }

            func detach() {
                tracker.cancelPendingFallback()
                pendingSwitch = nil
                if let recognizer {
                    window?.removeGestureRecognizer(recognizer)
                }
                recognizer = nil
                window = nil
            }

            @objc
            private func handleTap() {
                guard isEnabled, let hostView, Self.isEffectivelyVisible(hostView) else { return }
                let capturedSwitch = pendingSwitch
                let switchOnAtTap = capturedSwitch?.isOn
                let writeCountAtTap = tracker.nativeWriteCount
                let valueAtTap = currentValue()

                tracker.cancelPendingFallback()
                tracker.fallbackTask = Task(name: "Recover rapid switch tap") { [weak self, weak capturedSwitch] in
                    try? await Task.sleep(for: .milliseconds(Metrics.nativeControlGraceMilliseconds))
                    guard !Task.isCancelled, let self, self.isEnabled else { return }
                    guard self.tracker.nativeWriteCount == writeCountAtTap else { return }
                    if let capturedSwitch, let switchOnAtTap, capturedSwitch.isOn != switchOnAtTap {
                        return
                    }
                    guard self.currentValue() == valueAtTap else { return }
                    self.setValue(!valueAtTap)
                }
            }

            func gestureRecognizer(
                _: UIGestureRecognizer,
                shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer,
            ) -> Bool {
                true
            }

            func gestureRecognizer(
                _: UIGestureRecognizer,
                shouldReceive touch: UITouch,
            ) -> Bool {
                pendingSwitch = nil
                guard isEnabled, let hostView, Self.isEffectivelyVisible(hostView) else { return false }

                if let hitSwitch = Self.enclosingSwitch(of: touch.view) {
                    guard hitSwitch.isEnabled, hitSwitch.isUserInteractionEnabled else { return false }
                    let switchRect = hostView.convert(hitSwitch.bounds, from: hitSwitch)
                    guard hostView.bounds
                        .insetBy(dx: Metrics.switchHitInset, dy: Metrics.switchHitInset)
                        .intersects(switchRect) else { return false }
                    pendingSwitch = hitSwitch
                    return true
                }

                guard let hitView = touch.view,
                      !Self.isTextInput(hitView),
                      Self.owningViewController(of: hitView) === Self.owningViewController(of: hostView) else {
                    return false
                }
                let point = touch.location(in: hostView)
                guard hostView.bounds.contains(point) else { return false }
                let isRTL = hostView.effectiveUserInterfaceLayoutDirection == .rightToLeft
                return isRTL
                    ? point.x <= Metrics.switchZoneWidth
                    : point.x >= hostView.bounds.width - Metrics.switchZoneWidth
            }

            private static func enclosingSwitch(of view: UIView?) -> UISwitch? {
                var current = view
                while let candidate = current {
                    if let switchControl = candidate as? UISwitch { return switchControl }
                    current = candidate.superview
                }
                return nil
            }

            private static func isTextInput(_ view: UIView?) -> Bool {
                var current = view
                while let candidate = current {
                    if candidate is UITextField || candidate is UITextView { return true }
                    current = candidate.superview
                }
                return false
            }

            private static func isEffectivelyVisible(_ view: UIView) -> Bool {
                guard view.window != nil else { return false }
                var current: UIView? = view
                while let candidate = current {
                    if candidate.isHidden || candidate.alpha <= 0.01 { return false }
                    current = candidate.superview
                }
                return true
            }

            private static func owningViewController(of view: UIView?) -> UIViewController? {
                var responder: UIResponder? = view
                while let current = responder {
                    if let controller = current as? UIViewController { return controller }
                    responder = current.next
                }
                return nil
            }
        }
    }
#endif
