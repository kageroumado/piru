import SwiftUI

/// Six dots over a number pad. Collects a passcode and hands it to `submit`
/// when the sixth digit lands; a `false` answer shakes the dots and clears them.
struct PasscodePad: View {
    let title: Text
    /// Shown under the dots: why the last code was refused.
    var message: Text?
    /// The pad takes no digits while set.
    var isDisabled = false
    let submit: (String) async -> Bool

    @State private var digits = ""
    @State private var shake = 0
    @State private var isChecking = false

    private enum Metrics {
        static let dot: CGFloat = 13
        static let dotGap: CGFloat = 14
        static let key: CGFloat = 72
        static let keyGap: CGFloat = 18
        static let rowGap: CGFloat = 14
    }

    private static let rows: [[Int]] = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]

    var body: some View {
        VStack(spacing: Spacing.xxxl) {
            VStack(spacing: Spacing.xxl) {
                title
                    .font(.headline)
                    .multilineTextAlignment(.center)
                PasscodeDots(filled: digits.count)
                    .modifier(ShakeEffect(shakes: shake))
                    .animation(.linear(duration: 0.32), value: shake)
                (message ?? Text(verbatim: " "))
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .accessibilityHidden(message == nil)
            }
            Grid(horizontalSpacing: Metrics.keyGap, verticalSpacing: Metrics.rowGap) {
                ForEach(Self.rows, id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { digit in
                            PasscodeKey(digit: digit, size: Metrics.key) { append(digit) }
                        }
                    }
                }
                GridRow {
                    Color.clear.frame(width: Metrics.key, height: Metrics.key)
                    PasscodeKey(digit: 0, size: Metrics.key) { append(0) }
                    Button(action: deleteLast) {
                        Image(systemName: "delete.left")
                            .font(.title3)
                            .frame(width: Metrics.key, height: Metrics.key)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityLabel(Text("Delete"))
                    .disabled(digits.isEmpty)
                }
            }
            .disabled(isDisabled || isChecking)
            .opacity(isDisabled ? Theme.Opacity.muted : 1)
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
        HStack(spacing: 14) {
            ForEach(0 ..< PasscodeVault.codeLength, id: \.self) { index in
                Circle()
                    .strokeBorder(.primary, lineWidth: 1.5)
                    .background(Circle().fill(index < filled ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear)))
                    .frame(width: 13, height: 13)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Passcode"))
        .accessibilityValue(Text("\(filled) of \(PasscodeVault.codeLength) digits entered"))
    }
}

private struct PasscodeKey: View {
    let digit: Int
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(digit, format: .number)
                .font(.title.weight(.regular))
                .monospacedDigit()
                .frame(width: size, height: size)
                .background(Color.platformTertiarySystemFill, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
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
