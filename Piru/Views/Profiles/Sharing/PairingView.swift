import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Your pairing code, and the ways to take the other person's: the camera on
/// a phone, a photo of their code, or their link. After that each can send
/// the other a session.
struct PairingView: View {
    /// The person just paired from their code, whom this code is shown back to
    /// (``PairingCode/shownTo``).
    var shownTo: UUID?
    @Environment(\.profileDirectory) private var directory
    @State private var code: PairingCode?
    @State private var error: String?
    @State private var renaming = false
    @State private var notFound: PairingImportMiss?
    #if os(iOS) || os(Android)
        @State private var scanning = false
        @State private var scanned: URL?
    #endif

    var body: some View {
        List {
            if ShareNameSection.isNeeded(directory.activeProfile) {
                ShareNameSection()
            } else if renaming {
                ShareNameSection(current: directory.activeProfile.name) { renaming = false }
            } else {
                codeSection
            }

            Section {
                #if os(iOS) || os(Android)
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan Their Code", systemImage: "qrcode.viewfinder")
                    }
                #endif
                PairingPhotoButton(onFound: take) { notFound = .image }
                #if os(iOS)
                    // The system's paste control reads the pasteboard without asking first.
                    PasteButton(payloadType: String.self) { @Sendable texts in
                        Task { @MainActor in paste(texts.first) }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                #else
                    Button {
                        paste(PlatformPasteboard.string)
                    } label: {
                        Label("Paste Link", systemImage: "doc.on.clipboard")
                    }
                #endif
            } footer: {
                Text("A photo of their code or their link works too. After pairing, compare check codes to be sure it's theirs.")
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Pair")
        .inlineNavigationTitle()
        .task(id: directory.activeProfile) { makeCode() }
        .alert(
            "No Pairing Code Found",
            isPresented: Binding(get: { notFound != nil }, set: { if !$0 { notFound = nil } }),
            presenting: notFound,
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { miss in
            Text(miss.message)
        }
        #if os(iOS) || os(Android)
        // The inbox presents once the scanner is gone, not over its exit.
        .sheet(isPresented: $scanning, onDismiss: {
            if let url = scanned {
                scanned = nil
                _ = ShareInbox.shared.handle(url, scanned: true)
            }
        }) {
            PairingScannerSheet { url in
                scanned = url
                scanning = false
            }
        }
        #endif
    }

    private var codeSection: some View {
        Section {
            VStack(spacing: Spacing.lg) {
                if let code {
                    PairingQRCode(text: code.appURL.absoluteString)
                        .frame(maxWidth: 240)
                        .accessibilityLabel(Text("Your pairing code"))
                } else if let error {
                    Text(verbatim: error)
                        .captionSecondary()
                } else {
                    ProgressView()
                }
                HStack(spacing: Spacing.md) {
                    ProfileAvatarView(directory.activeProfile, diameter: 28)
                    Text(verbatim: directory.activeProfile.name)
                        .font(.headline)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
            .listRowSeparator(.hidden, edges: .bottom)
            if let code {
                ShareLink(item: code.url) {
                    Label("Share Link", systemImage: "square.and.arrow.up")
                }
            }
            Button {
                renaming = true
            } label: {
                Label("Change Your Name", systemImage: "pencil")
            }
        } footer: {
            Text("They scan this code, and you scan theirs. After that you can send each other sessions. Nothing is sent until you choose to.")
        }
        .listRowBackground(CardBackground())
    }

    /// A code from a photo or a paste. Either could come from anyone, so the
    /// inbox treats it as a tapped link.
    private func take(_ link: URL) {
        _ = ShareInbox.shared.handle(link)
    }

    private func paste(_ text: String?) {
        if let link = text.flatMap(PairingCode.link(in:)) {
            take(link)
        } else {
            notFound = .text
        }
    }

    private func makeCode() {
        do {
            let identity = try ShareIdentityStore.shared.identity(for: directory.activeProfileID)
            code = PairingCode(identity: identity, profile: directory.activeProfile, shownTo: shownTo)
        } catch {
            self.error = String(localized: "Piru couldn't make a pairing code: the Keychain is locked or unavailable.")
        }
    }
}

/// What a photo or a paste of their code lacked.
enum PairingImportMiss: Identifiable {
    case image
    case text

    var id: Self {
        self
    }

    var message: LocalizedStringKey {
        switch self {
        case .image: "This picture has no Piru pairing code in it."
        case .text: "The copied text has no Piru pairing link in it."
        }
    }
}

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
/// the default name, before a code or a share carries it to someone else's
/// phone, and changed from the pairing screen at any time after.
struct ShareNameSection: View {
    @Environment(\.profileDirectory) private var directory
    @State private var name: String
    /// Set when changing a name already given: Cancel shows, and the section
    /// calls it after Save or Cancel.
    private let onDone: (() -> Void)?

    init(current: String = "", onDone: (() -> Void)? = nil) {
        _name = State(initialValue: current)
        self.onDone = onDone
    }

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
            if let onDone {
                Button("Cancel", role: .cancel, action: onDone)
            }
        } header: {
            Text("Your Name")
        } footer: {
            Text("The other person sees this name beside your sessions. A new name reaches them with the next session you send.")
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
        onDone?()
    }
}
