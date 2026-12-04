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
            let data = try? await item.loadTransferable(type: Data.self)
            await found(in: data)
        }
    #else
        private func read(_ url: URL) async {
            reading = true
            defer { reading = false }
            let scoped = url.startAccessingSecurityScopedResource()
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max
            let data = size <= PairingImageReader.maxBytes ? try? Data(contentsOf: url) : nil
            if scoped { url.stopAccessingSecurityScopedResource() }
            await found(in: data)
        }
    #endif

    private func found(in data: Data?) async {
        if let data, let link = await PairingImageReader.link(in: data) {
            onFound(link)
        } else {
            onMiss()
        }
    }
}

/// Reads the QR codes in a picture and keeps the first that is a pairing link.
/// Core Image's detector, which also runs in the simulator, where Vision's
/// barcode request fails to create its detector.
nonisolated enum PairingImageReader {
    /// The largest file read at all: far above any photo or screenshot.
    static let maxBytes = 64 * 1024 * 1024
    /// The picture is read at this many pixels a side at most, enough for a
    /// screenshot or photo of a code.
    private static let maxPixels = 2048

    @concurrent
    static func link(in data: Data) async -> URL? {
        guard data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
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
