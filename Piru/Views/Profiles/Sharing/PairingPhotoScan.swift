import CoreImage
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The pairing screen's Scan from Photo: a photo or screenshot of their code,
/// chosen from Photos on a phone and from files on a Mac. A code found goes to
/// `onFound`, the same way as a camera scan; a picture without one calls
/// `onMiss`.
struct PairingPhotoButton: View {
    let onFound: (URL) -> Void
    let onMiss: () -> Void

    @State private var picking = false
    #if os(iOS)
        @State private var item: PhotosPickerItem?
    #endif
    @State private var reading = false

    var body: some View {
        Button {
            picking = true
        } label: {
            HStack {
                Label("Scan from Photo", systemImage: "photo")
                Spacer()
                if reading { ProgressView() }
            }
        }
        .disabled(reading)
        #if os(iOS)
            .photosPicker(isPresented: $picking, selection: $item, matching: .images, preferredItemEncoding: .compatible)
            .task(id: item) { await load(item) }
        #else
            .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
                guard case let .success(url) = result else { return }
                Task(name: "Read pairing code from image") { await read(url) }
            }
        #endif
    }

    #if os(iOS)
        private func load(_ item: PhotosPickerItem?) async {
            guard let item else { return }
            reading = true
            defer {
                reading = false
                self.item = nil
            }
            let picture = try? await item.loadTransferable(type: PairingPicture.self)
            found(picture?.link)
        }
    #else
        private func read(_ url: URL) async {
            reading = true
            defer { reading = false }
            let scoped = url.startAccessingSecurityScopedResource()
            let link = await PairingImageReader.link(at: url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            found(link)
        }
    #endif

    private func found(_ link: URL?) {
        if let link {
            onFound(link)
        } else {
            onMiss()
        }
    }
}

#if os(iOS)
    /// A photo from the picker, read where Photos puts its file, so a large
    /// photo is never loaded whole.
    nonisolated struct PairingPicture: Transferable {
        let link: URL?

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { received in
                await PairingPicture(link: PairingImageReader.link(at: received.file))
            }
        }
    }
#endif

/// Reads the QR codes in a picture and keeps the first that is a pairing link.
/// Core Image's detector, which also runs in the simulator, where Vision's
/// barcode request fails to create its detector.
nonisolated enum PairingImageReader {
    /// The largest file read at all: above a ProRAW photo (~100 MB).
    static let maxBytes = 256 * 1024 * 1024
    /// The largest picture read at all, in pixels: above any phone camera
    /// (200 MP on the largest).
    static let maxPixelCount = 250_000_000
    /// The picture is read at this many pixels a side at most, enough for a
    /// screenshot or photo of a code.
    private static let maxPixels = 2048

    /// The pairing link in the picture at `url`. The file is read in place,
    /// and only as far as a 2048-pixel copy needs; a picture of more than
    /// `pixelLimit` pixels is not read.
    @concurrent
    static func link(at url: URL, pixelLimit: Int = maxPixelCount) async -> URL? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max
        guard size <= maxBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width <= pixelLimit, height <= pixelLimit, width * height <= pixelLimit,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary),
              let detector = CIDetector(
                  ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh],
              )
        else { return nil }
        return detector.features(in: CIImage(cgImage: image)).lazy
            .compactMap { ($0 as? CIQRCodeFeature)?.messageString.flatMap(URL.init(string:)) }
            .first { PairingCode(url: $0) != nil }
    }
}
