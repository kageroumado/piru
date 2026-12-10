import SwiftUI
import Vision
import VisionKit

/// The camera, reading QR codes until one is a link `accepts` takes: a Piru pairing link unless
/// the caller says otherwise. The title says whose code: a person's invite by default.
struct PairingScannerSheet: View {
    var title: LocalizedStringKey = "Scan Their Invite"
    var accepts: (URL) -> Bool = { PairingCode(url: $0) != nil }
    let onScan: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                    PairingScanner(accepts: accepts, onScan: onScan)
                        .ignoresSafeArea()
                } else {
                    ContentUnavailableView(
                        "Scanner Unavailable",
                        systemImage: "camera",
                        description: Text("Point the Camera app at their invite instead. It opens in Piru."),
                    )
                }
            }
            .navigationTitle(title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }
}

private struct PairingScanner: UIViewControllerRepresentable {
    let accepts: (URL) -> Bool
    let onScan: (URL) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true,
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_: DataScannerViewController, context _: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(accepts: accepts, onScan: onScan)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let accepts: (URL) -> Bool
        let onScan: (URL) -> Void
        private var done = false

        init(accepts: @escaping (URL) -> Bool, onScan: @escaping (URL) -> Void) {
            self.accepts = accepts
            self.onScan = onScan
        }

        func dataScanner(_: DataScannerViewController, didAdd items: [RecognizedItem], allItems _: [RecognizedItem]) {
            guard !done else { return }
            for case let .barcode(barcode) in items {
                guard let text = barcode.payloadStringValue, let url = URL(string: text),
                      accepts(url) else { continue }
                done = true
                onScan(url)
                return
            }
        }
    }
}
