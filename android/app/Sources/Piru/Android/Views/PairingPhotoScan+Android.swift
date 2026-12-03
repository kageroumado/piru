// PairingView's Scan from Photo on Android, standing in for
// Piru/Views/Profiles/Sharing/PairingPhotoScan.swift: the same `PairingPhotoButton(onFound:onMiss:)`.
// The photo comes through the document picker (`.fileImporter`, Android/Platform/Documents+Android.swift)
// as a copy in the cache, and ZXing reads it in Skip/AndroidQRScanner.kt, where iOS uses
// PhotosPicker and Core Image.

import SkipFuse
import SwiftUI

/// Calls into Skip/AndroidQRScanner.kt.
enum AndroidQRImage {
    private static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidCamera")
    }

    /// The text of every QR code ZXing finds in the image at `path`.
    static func texts(at path: String) -> [String] {
        guard let joined = try? kotlin?.decodeImage(path) as String? else { return [] }
        return joined.split(separator: "\n").map(String.init)
    }
}

struct PairingPhotoButton: View {
    let onFound: (URL) -> Void
    let onMiss: () -> Void

    @State private var picking = false

    var body: some View {
        Button {
            picking = true
        } label: {
            Label("Scan from Photo", systemImage: "photo")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
            guard case let .success(url) = result else { return }
            let link = AndroidQRImage.texts(at: url.path).lazy
                .compactMap { URL(string: $0) }
                .first { PairingCode(url: $0) != nil }
            try? FileManager.default.removeItem(at: url)
            if let link { onFound(link) } else { onMiss() }
        }
    }
}
