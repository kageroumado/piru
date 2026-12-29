import SwiftUI

extension View {
    /// The skin's corner glyphs on a large card — ✧ hanging off the top-right
    /// edge, ♡ off the bottom-left — for a decorated skin with decorations on.
    /// Glance cards only: on a dense row the pair would collide with its text.
    func skinFrameCorners() -> some View {
        modifier(SkinFrameCorners())
    }

    /// The site's cursor trail: a glyph floats up and fades from every tap.
    /// Attached once at the root.
    func tapTrail() -> some View {
        modifier(TapTrail())
    }
}

private struct SkinFrameCorners: ViewModifier {
    @State private var skins = SkinStore.shared

    func body(content: Content) -> some View {
        if let corners = skins.current.decorations?.frameCorners, skins.decorationsEnabled {
            content
                .overlay(alignment: .topTrailing) { glyph(corners.0).offset(x: 6, y: -11) }
                .overlay(alignment: .bottomLeading) { glyph(corners.1).offset(x: -6, y: 9) }
        } else {
            content
        }
    }

    private func glyph(_ glyph: SkinGlyph) -> some View {
        Text(verbatim: glyph.symbol)
            .font(.system(size: 18))
            .foregroundStyle(glyph.color)
            .shadow(color: glyph.color.opacity(0.8), radius: 5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct TapTrail: ViewModifier {
    @State private var skins = SkinStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var puffs: [Puff] = []

    struct Puff: Identifiable {
        let id = UUID()
        let point: CGPoint
    }

    func body(content: Content) -> some View {
        #if canImport(UIKit)
            trail(content)
        #else
            content
        #endif
    }

    #if canImport(UIKit)
        /// One shape whatever the skin: the observer and the overlay are
        /// always attached, and a skin with no tap glyph simply reports to
        /// nobody. This sits at the root, so an `if`/`else` around `content`
        /// would swap the identity of the whole app when a try-on crossed from a
        /// plain skin to a decorated one — which tears the app's tree down under
        /// an open sheet, and the sheet loses its detent.
        private func trail(_ content: Content) -> some View {
            let glyph = reduceMotion || !skins.decorationsEnabled ? nil : skins.current.decorations?.tapGlyph
            return content
                // Not a SwiftUI gesture: a `simultaneousGesture` tap on an
                // ancestor cancels `List` row selection, so NavigationLinks
                // in the Library stopped opening. A window-level recognizer
                // that only *observes* (and always fails) never competes.
                .background {
                    TouchObserver { point in
                        SkinTransition.lastTouch = point
                        ArcadeCabinet.shared.touched(at: point, reduceMotion: reduceMotion)
                        guard glyph != nil, !ArcadeCabinet.shared.isPlaying else { return }
                        puffs.append(Puff(point: point))
                        if puffs.count > 12 { puffs.removeFirst() }
                    }
                }
                .overlay {
                    if let glyph {
                        ForEach(puffs) { puff in
                            TapPuff(glyph: glyph, at: puff.point) {
                                puffs.removeAll { $0.id == puff.id }
                            }
                        }
                        .allowsHitTesting(false)
                        // Touch points come in window coordinates.
                        .ignoresSafeArea()
                    }
                }
        }
    #endif
}

#if canImport(UIKit)
    /// Reports every touch-down in the window, in window coordinates, without
    /// taking part in gesture resolution: the recognizer fails as soon as a touch
    /// begins, and cancels nothing, so every control underneath sees the touch
    /// exactly as it would without it.
    private struct TouchObserver: UIViewRepresentable {
        let onTouch: (CGPoint) -> Void

        func makeUIView(context _: Context) -> HostView {
            let view = HostView()
            view.onTouch = onTouch
            return view
        }

        func updateUIView(_ uiView: HostView, context _: Context) {
            uiView.onTouch = onTouch
        }

        final class HostView: UIView {
            var onTouch: ((CGPoint) -> Void)?
            private let spy = TouchSpy()

            override func didMoveToWindow() {
                super.didMoveToWindow()
                spy.view?.removeGestureRecognizer(spy)
                guard let window else { return }
                spy.onTouch = { [weak self] point in self?.onTouch?(point) }
                window.addGestureRecognizer(spy)
            }

            override func hitTest(_: CGPoint, with _: UIEvent?) -> UIView? {
                nil
            }
        }

        final class TouchSpy: UIGestureRecognizer {
            var onTouch: ((CGPoint) -> Void)?

            init() {
                super.init(target: nil, action: nil)
                cancelsTouchesInView = false
                delaysTouchesBegan = false
                delaysTouchesEnded = false
            }

            override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
                if let touch = touches.first, let view {
                    onTouch?(touch.location(in: view))
                }
                state = .failed
            }
        }
    }
#endif

/// One glyph from a tap: rises, shrinks, turns and fades over 0.8 s — the
/// site's `@keyframes tr` — then removes itself.
private struct TapPuff: View {
    let glyph: SkinGlyph
    let point: CGPoint
    let finished: () -> Void
    @State private var flown = false

    init(glyph: SkinGlyph, at point: CGPoint, finished: @escaping () -> Void) {
        self.glyph = glyph
        self.point = point
        self.finished = finished
    }

    var body: some View {
        Text(verbatim: glyph.symbol)
            .font(.system(size: 22))
            .foregroundStyle(glyph.color)
            .shadow(color: .white.opacity(0.9), radius: 4)
            .scaleEffect(flown ? 0.2 : 1)
            .rotationEffect(.degrees(flown ? 40 : 0))
            .opacity(flown ? 0 : 1)
            .position(x: point.x, y: point.y - (flown ? 28 : 0))
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeOut(duration: 0.8)) { flown = true }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(850))
                finished()
            }
    }
}

// MARK: - Hero title

extension View {
    /// The skin's treated hero title on a SwiftUI-drawn title (the substance
    /// name): the fill and drop the navigation bar's large title gets from
    /// ``SkinNavigationTitles``, plus the outline an edged skin asks for.
    /// SwiftUI cannot stroke text, so the outline is a ring of copies of the
    /// title behind its fill — the site's own trick, and seam-free where
    /// UIKit's `strokeWidth` is not.
    func skinHeroTitle() -> some View {
        modifier(SkinHeroTitle())
    }
}

private struct SkinHeroTitle: ViewModifier {
    @State private var skins = SkinStore.shared
    @Environment(\.colorScheme) private var colorScheme

    /// The outline's width, and the eight directions its copies sit in.
    private static let edge: CGFloat = 2
    private static let ring: [CGSize] = [
        CGSize(width: -1, height: -1), CGSize(width: 0, height: -1), CGSize(width: 1, height: -1),
        CGSize(width: -1, height: 0), CGSize(width: 1, height: 0),
        CGSize(width: -1, height: 1), CGSize(width: 0, height: 1), CGSize(width: 1, height: 1),
    ]

    func body(content: Content) -> some View {
        if let foil = skins.current.titleFoil, colorScheme == .dark {
            content
                .foregroundStyle(LinearGradient(stops: foil.titleStops, startPoint: .top, endPoint: .bottom))
                .shadow(color: foil.ink.opacity(0.85), radius: 1, x: 0, y: 2)
        } else if let outline = skins.current.titleOutline {
            content
                .foregroundStyle(outline.fill.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                // One ring behind the fill, never a chain of `.shadow`s: each
                // shadow in a chain shadows the ones before it, so eight of
                // them spread a 2 pt edge to 6 and close the letters' counters.
                .background {
                    if let stroke = outline.stroke(in: colorScheme) {
                        ForEach(Self.ring.indices, id: \.self) { index in
                            content
                                .foregroundStyle(stroke)
                                .offset(x: Self.ring[index].width * Self.edge, y: Self.ring[index].height * Self.edge)
                        }
                        .accessibilityHidden(true)
                    }
                }
                .compositingGroup()
                .shadow(color: outline.shadow, radius: outline.shadowBlur, x: outline.shadowOffset.width, y: outline.shadowOffset.height)
        } else {
            content
        }
    }
}
