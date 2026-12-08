import CoreGraphics
import Foundation
import simd
import Testing
@testable import Piru

/// Under a ring of mirrors the scene is drawn for one wedge and the picture
/// filled from it. A wedge that stops short of a corner, or does not fit the
/// layer it is drawn into, leaves a hole in the picture.
@Suite("Kaleidoscope wedge")
nonisolated struct KaleidoscopeWedgeTests {
    private nonisolated static let middle = SIMD2<Float>(0.5, 0.5)
    private nonisolated static let layers = [CGSize(width: 131, height: 284), CGSize(width: 155, height: 226), CGSize(width: 223, height: 317), CGSize(width: 340, height: 250)]

    @Test(arguments: [4, 6], layers)
    func `A wedge reaches past the farthest corner and fits the layer`(mirrors: Int, layer: CGSize) throws {
        let wedge = try #require(KaleidoscopeWedge(mirrors: mirrors, melt: 0, center: Self.middle, in: layer))
        let corner = hypot(layer.width, layer.height) / 2
        let along = wedge.tall ? wedge.size.height : wedge.size.width
        let across = wedge.tall ? wedge.size.width : wedge.size.height
        #expect(along >= corner + KaleidoscopeWedge.margin)
        #expect(across >= corner * sin(.pi / Double(mirrors)) + KaleidoscopeWedge.margin)
        #expect(wedge.size.width <= layer.width && wedge.size.height <= layer.height)
        #expect(wedge.tall == (layer.height >= layer.width))
        #expect(abs(wedge.span - Double(max(layer.width, layer.height)) / 2) < 1e-9)
    }

    @Test
    func `Six mirrors are drawn in well under half the layer`() throws {
        let layer = CGSize(width: 131, height: 284)
        let wedge = try #require(KaleidoscopeWedge(mirrors: 6, melt: 0, center: Self.middle, in: layer))
        // The rectangle is under two fifths of the layer, and the wedge is
        // half of its rectangle: the scene runs for about a sixth of the pixels.
        #expect(wedge.size.width * wedge.size.height < layer.width * layer.height * 0.4)
        #expect(abs(wedge.halfAngle - .pi / 6) < 1e-12)
    }

    @Test(arguments: [0, 1])
    func `Without a ring of mirrors there is no wedge`(mirrors: Int) {
        #expect(KaleidoscopeWedge(mirrors: mirrors, melt: 0, center: Self.middle, in: CGSize(width: 131, height: 284)) == nil)
    }

    @Test
    func `Melting widens the wedge, and one too wide for the layer is not used`() throws {
        let phone = CGSize(width: 131, height: 284)
        let still = try #require(KaleidoscopeWedge(mirrors: 6, melt: 0, center: Self.middle, in: phone))
        let melting = try #require(KaleidoscopeWedge(mirrors: 6, melt: 1, center: Self.middle, in: phone))
        #expect(melting.size.height > still.size.height)
        // On a square layer the corners are far and the long side short.
        #expect(KaleidoscopeWedge(mirrors: 6, melt: 1, center: Self.middle, in: CGSize(width: 300, height: 300)) == nil)
    }
}
