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

    /// Whether `profile`, the one an invite names (``ProfileDirectory/invitingProfile``), still
    /// has the name Piru gave it.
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
        var profile = directory.invitingProfile
        if profile.avatar.withPhoto(nil) == .monogram(for: profile.name) {
            profile.avatar = ProfileAvatar.monogram(for: trimmed).withPhoto(profile.avatar.photo)
        }
        profile.name = trimmed
        try? directory.update(profile)
    }
}

#if os(Android)
    /// Your Name on Android, where Settings has no Profiles screen to change it on: the name
    /// people see on your invite and on what you share.
    struct YourNameSection: View {
        @Environment(\.profileDirectory) private var directory
        @State private var name = ""
        @FocusState private var focused: Bool

        var body: some View {
            Section {
                LabeledContent {
                    TextField("Your name", text: $name)
                        .multilineTextAlignment(.trailing)
                        .wordsAutocapitalize()
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit(save)
                } label: {
                    Text("Your Name")
                }
            }
            .listRowBackground(CardBackground())
            .task(id: directory.activeProfile.name) { name = directory.activeProfile.name }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { save() }
            }
        }

        /// Saves a name that is not empty; an emptied field goes back to the saved one.
        private func save() {
            let cleaned = PairingCode.cleanName(name)
            var profile = directory.activeProfile
            guard !cleaned.isEmpty, cleaned != profile.name else {
                name = profile.name
                return
            }
            if profile.avatar.withPhoto(nil) == .monogram(for: profile.name) {
                profile.avatar = ProfileAvatar.monogram(for: cleaned).withPhoto(profile.avatar.photo)
            }
            profile.name = cleaned
            try? directory.update(profile)
        }
    }
#endif
