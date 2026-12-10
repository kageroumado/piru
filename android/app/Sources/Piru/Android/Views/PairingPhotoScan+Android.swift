// The add screen's photo of an invite on Android, standing in for
// Piru/Views/Profiles/Sharing/PairingPhotoScan.swift: the same `PairingPhotoButton(title:accepts:onFound:onMiss:)`.
// The photo comes through the document picker (`.fileImporter`, Android/Platform/Documents+Android.swift)
// as a copy in the cache, and ZXing reads it in Skip/AndroidQRScanner.kt, where iOS uses
// PhotosPicker and Core Image.

import SkipFuse
import SwiftUI

/// Calls into Skip/AndroidQRScanner.kt.
nonisolated enum AndroidQRImage {
    private static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidCamera")
    }

    /// The text of every QR code ZXing finds in the image at `path`. A slow
    /// read: call it off the main thread.
    static func texts(at path: String) -> [String] {
        guard let joined = try? kotlin?.decodeImage(path) as String? else { return [] }
        return joined.split(separator: "\n").map(String.init)
    }
}

struct PairingPhotoButton: View {
    var title: LocalizedStringKey = "Scan from Photo"
    var accepts: (URL) -> Bool = { PairingCode(url: $0) != nil }
    let onFound: (URL) -> Void
    let onMiss: () -> Void

    @State private var picking = false
    @State private var reading = false

    var body: some View {
        Button {
            picking = true
        } label: {
            HStack {
                Label(title, systemImage: "photo")
                Spacer()
                if reading { ProgressView() }
            }
        }
        .disabled(reading)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
            guard case let .success(url) = result else { return }
            reading = true
            Task(name: "Read pairing code from image") {
                // ZXing's thorough read of a large picture takes long enough to stall a frame.
                let texts = await Task.detached(name: "Decode pairing image") {
                    defer { try? FileManager.default.removeItem(at: url) }
                    return AndroidQRImage.texts(at: url.path)
                }.value
                reading = false
                let link = texts.lazy.compactMap { URL(string: $0) }.first(where: accepts)
                if let link { onFound(link) } else { onMiss() }
            }
        }
    }
}
