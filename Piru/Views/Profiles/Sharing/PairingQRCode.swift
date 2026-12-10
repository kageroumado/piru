import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// A QR code for `text`, black on white with a quiet zone, so it scans in dark
/// mode too.
struct PairingQRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(Spacing.lg)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Your name as the other person sees it. Asked for while the owner still has
/// the default name, before an invite or a share carries it to someone else's
/// phone.
struct ShareNameSection: View {
    @Environment(\.profileDirectory) private var directory
    @State private var name = ""

    /// Whether the active profile still has the name Piru gave it.
    static func isNeeded(_ profile: PiruProfile) -> Bool {
        profile.isOwner && profile.name == ProfileRegistry.defaultOwnerName
    }

    var body: some View {
        Section {
            TextField("Your name", text: $name)
                .wordsAutocapitalize()
                .submitLabel(.done)
                .onSubmit(save)
            Button("Save Name", action: save)
                .disabled(trimmed.isEmpty)
        } header: {
            Text("Your Name")
        }
        .listRowBackground(CardBackground())
    }

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        var profile = directory.activeProfile
        if profile.avatar.withPhoto(nil) == .monogram(for: profile.name) {
            profile.avatar = ProfileAvatar.monogram(for: trimmed).withPhoto(profile.avatar.photo)
        }
        profile.name = trimmed
        try? directory.update(profile)
    }
}
