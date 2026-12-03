import CoreImage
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
            let data = try? Data(contentsOf: url)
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
    @concurrent
    static func link(in data: Data) async -> URL? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
              let detector = CIDetector(
                  ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh],
              )
        else { return nil }
        return detector.features(in: image).lazy
            .compactMap { ($0 as? CIQRCodeFeature)?.messageString.flatMap(URL.init(string:)) }
            .first { PairingCode(url: $0) != nil }
    }
}
