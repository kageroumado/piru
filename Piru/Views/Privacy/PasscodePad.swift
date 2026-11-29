import SwiftUI

/// Six dots over a number pad, laid out as the iPhone Lock Screen lays out its
/// own: round glass keys with their letters, low on the screen, and two text
/// actions under the outer columns. Collects a passcode and hands it to
/// `submit` when the sixth digit lands; a `false` answer shakes the dots and
/// clears them.
struct PasscodePad: View {
    /// A text action under the pad's left column, where the Lock Screen keeps
    /// Emergency.
    struct Action {
        let label: Text
        let accessibilityLabel: Text
        var isEnabled = true
        let perform: () -> Void
    }

    let title: Text
    /// Shown under the dots: why the last code was refused.
    var message: Text?
    /// The pad takes no digits while set.
    var isDisabled = false
    var leadingAction: Action?
    let submit: (String) async -> Bool

    @State private var digits = ""
    @State private var shake = 0
    @State private var isChecking = false

    /// The Lock Screen's keypad keeps one size at every text size, and so does
    /// this one: the keys are sized to fit three across the narrowest iPhone.
    fileprivate enum Metrics {
        static let key: CGFloat = 78
        static let columnGap: CGFloat = 26
        static let rowGap: CGFloat = 16
        static let dot: CGFloat = 13
        static let dotGap: CGFloat = 22
        /// The height of the text actions' row: the minimum tap target.
        static let actionHeight: CGFloat = 44
    }

    private static let rows: [[Int]] = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Spacing.xxxl)
            header
            Spacer(minLength: Spacing.xxxl)
            keys
            Spacer(minLength: Spacing.xxxl)
            actions
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(characters: .decimalDigits) { press in
            guard let digit = Int(press.characters) else { return .ignored }
            append(digit)
            return .handled
        }
        .onKeyPress(.delete) {
            deleteLast()
            return .handled
        }
    }

    private var header: some View {
        VStack(spacing: Spacing.xxl) {
            title
                .font(.title3)
                .multilineTextAlignment(.center)
            PasscodeDots(filled: digits.count)
                .modifier(ShakeEffect(shakes: shake))
                .animation(.linear(duration: 0.32), value: shake)
            (message ?? Text(verbatim: " "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityHidden(message == nil)
        }
    }

    private var keys: some View {
        // Spacing 0: the keys never melt into one another.
        GlassEffectContainer(spacing: 0) {
            Grid(horizontalSpacing: Metrics.columnGap, verticalSpacing: Metrics.rowGap) {
                ForEach(Self.rows, id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { digit in
                            PasscodeKey(digit: digit) { append(digit) }
                        }
                    }
                }
                GridRow {
                    Color.clear.frame(width: Metrics.key, height: Metrics.key)
                    PasscodeKey(digit: 0) { append(0) }
                    Color.clear.frame(width: Metrics.key, height: Metrics.key)
                }
            }
        }
        .disabled(isDisabled || isChecking)
        .opacity(isDisabled ? Theme.Opacity.muted : 1)
    }

    private var actions: some View {
        HStack(spacing: Metrics.columnGap) {
            Group {
                if let leadingAction {
                    Button(action: leadingAction.perform) {
                        leadingAction.label
                    }
                    .disabled(!leadingAction.isEnabled)
                    .accessibilityLabel(leadingAction.accessibilityLabel)
                } else {
                    Color.clear
                }
            }
            .frame(width: Metrics.key, height: Metrics.actionHeight)
            Color.clear.frame(width: Metrics.key, height: Metrics.actionHeight)
            Button("Delete", action: deleteLast)
                .frame(width: Metrics.key, height: Metrics.actionHeight)
                .opacity(digits.isEmpty ? 0 : 1)
                .disabled(digits.isEmpty || isChecking)
                .accessibilityHidden(digits.isEmpty)
        }
        .buttonStyle(.plain)
        .font(.body)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func append(_ digit: Int) {
        guard !isDisabled, !isChecking, digits.count < PasscodeVault.codeLength else { return }
        digits.append(String(digit))
        guard digits.count == PasscodeVault.codeLength else { return }
        let code = digits
        isChecking = true
        Task(name: "Check passcode") {
            let accepted = await submit(code)
            if !accepted {
                shake += 1
                PlatformHaptics.error()
            }
            digits = ""
            isChecking = false
        }
    }

    private func deleteLast() {
        guard !isChecking, !digits.isEmpty else { return }
        digits.removeLast()
    }
}

/// The six entry dots.
private struct PasscodeDots: View {
    let filled: Int

    var body: some View {
        HStack(spacing: PasscodePad.Metrics.dotGap) {
            ForEach(0 ..< PasscodeVault.codeLength, id: \.self) { index in
                Circle()
                    .strokeBorder(.primary, lineWidth: 1.5)
                    .background(Circle().fill(index < filled ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear)))
                    .frame(width: PasscodePad.Metrics.dot, height: PasscodePad.Metrics.dot)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Passcode"))
        .accessibilityValue(Text("\(filled) of \(PasscodeVault.codeLength) digits entered"))
    }
}

/// One round glass key: the digit, and under it the letters a phone keypad
/// prints there. The letter line is kept on 1 and 0 too, so every digit sits
/// at the same height.
private struct PasscodeKey: View {
    let digit: Int
    let action: () -> Void

    private static let letters: [Int: String] = [
        2: "ABC", 3: "DEF", 4: "GHI", 5: "JKL", 6: "MNO", 7: "PQRS", 8: "TUV", 9: "WXYZ",
    ]

    var body: some View {
        Button(action: action) {
            VStack(spacing: -1) {
                Text(digit, format: .number)
                    .font(.system(size: 36, weight: .regular))
                    .monospacedDigit()
                Text(verbatim: Self.letters[digit] ?? " ")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(2)
                    .accessibilityHidden(true)
            }
            .frame(width: PasscodePad.Metrics.key, height: PasscodePad.Metrics.key)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(Text(digit, format: .number))
    }
}

/// A short side-to-side shake, one per increment of `shakes`.
private struct ShakeEffect: GeometryEffect {
    var shakes: Int
    var animatableData: CGFloat

    init(shakes: Int) {
        self.shakes = shakes
        animatableData = CGFloat(shakes)
    }

    func effectValue(size _: CGSize) -> ProjectionTransform {
        let offset = sin(animatableData * .pi * 4) * 8
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}
