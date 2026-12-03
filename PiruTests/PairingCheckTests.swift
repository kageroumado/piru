import CoreImage
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Piru

@Suite("Pairing check code")
struct PairingCheckTests {
    private let alice = Data(repeating: 0x01, count: 32)
    private let bob = Data(repeating: 0x02, count: 32)

    @Test
    func `Both phones show the same lines, whichever key is their own`() {
        #expect(PairingCheck.lines(alice, bob) == PairingCheck.lines(bob, alice))
    }

    @Test
    func `Each line is three groups of four digits`() {
        for line in PairingCheck.lines(alice, bob) {
            #expect(line.wholeMatch(of: /\d{4} \d{4} \d{4}/) != nil)
        }
    }

    @Test
    func `A swapped key changes its line and leaves the other`() {
        let mallory = Data(repeating: 0x03, count: 32)
        let real = PairingCheck.lines(alice, bob)
        let swapped = PairingCheck.lines(alice, mallory)
        #expect(real != swapped)
        #expect(swapped.contains(PairingCheck.fingerprint(alice)))
        #expect(!swapped.contains(PairingCheck.fingerprint(bob)))
    }

    @Test
    func `Real keys give distinct fingerprints`() {
        let keys = (0 ..< 50).map { _ in Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation }
        #expect(Set(keys.map(PairingCheck.fingerprint)).count == keys.count)
    }

    /// Pinned, from an independent Python reading of the derivation: a phone
    /// on another build or platform has to show the same code.
    @Test
    func `The fingerprint is stable`() {
        #expect(PairingCheck.fingerprint(alice) == "1371 1589 4992")
        #expect(PairingCheck.fingerprint(bob) == "5667 5153 2682")
        #expect(PairingCheck.lines(bob, alice) == ["1371 1589 4992", "5667 5153 2682"])
    }
}

@Suite("Pairing from a link or a photo")
struct PairingImportTests {
    private var code: PairingCode {
        PairingCode(
            personID: UUID(), publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation,
            name: "Bo", avatar: .monogram(for: "Bo"),
        )
    }

    @Test
    func `A pairing link is found inside a message`() {
        let url = code.url
        #expect(PairingCode.link(in: url.absoluteString) == url)
        #expect(PairingCode.link(in: "Here's mine:\n\(url.absoluteString) see you") == url)
        #expect(PairingCode.link(in: "<\(url.absoluteString)>") == url)
    }

    @Test
    func `Text without a pairing link finds nothing`() {
        #expect(PairingCode.link(in: "piru://session/123 and https://kagerou.glass/piru") == nil)
        #expect(PairingCode.link(in: "") == nil)
    }

    @Test
    func `A picture of a code reads as its link`() async throws {
        let url = code.url
        let data = try #require(Self.png(qr: url.absoluteString))
        #expect(await PairingImageReader.link(in: data) == url)
    }

    @Test
    func `A picture of another QR code reads as nothing`() async throws {
        let data = try #require(Self.png(qr: "https://kagerou.glass/piru"))
        #expect(await PairingImageReader.link(in: data) == nil)
    }

    /// A QR code for `text` drawn eight pixels a module with a white margin,
    /// as a screenshot of the pairing screen holds it.
    private static func png(qr text: String) -> Data? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let scaled = code.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let margin = scaled.extent.insetBy(dx: -64, dy: -64)
        let image = scaled.composited(over: CIImage(color: .white).cropped(to: margin))
        guard let cgImage = CIContext().createCGImage(image, from: margin) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
