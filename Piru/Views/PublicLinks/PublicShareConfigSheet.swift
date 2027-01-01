import SwiftData
import SwiftUI

/// Makes a session's public web link: what it shows, how long it lasts, and where it is
/// hosted. Lists every substance name the link will carry before anything is sent.
struct PublicShareConfigSheet: View {
    let session: Session

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.profileDirectory) private var directory
    @State private var draft = PublicShareDraft()
    @State private var showClub = false

    var body: some View {
        NavigationStack {
            List {
                // The decoy journal shows nothing here, not even where links would be hosted.
                if PublicShareService.isOffered(for: session.id, directory: directory) {
                    content
                }
            }
            .themedPage()
            .navigationTitle("Public Web Link")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { draft.appeared() }
            .task(id: draft.refreshKey) {
                guard PublicShareService.isOffered(for: session.id, directory: directory) else { return }
                await draft.refresh(session: session, in: modelContext)
            }
            .sheet(isPresented: $showClub) {
                ClubView(lead: .publicLink)
                #if os(macOS)
                    .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 720)
                #endif
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        PublicSharePreviewSection(preview: draft.preview, hasPreview: draft.hasPreview)
        PublicShareContentSection(draft: draft)
        PublicShareLifetimeSection(draft: draft)
        PublicShareCreateSection(
            draft: draft,
            openPro: { showClub = true },
        ) {
            Task(name: "Create public link") {
                if await draft.publish(session: session, in: modelContext) { dismiss() }
            }
        }
        if draft.offer.offersOfflineLink, let link = draft.offlineLink {
            PublicShareOfflineSection(link: link)
        }
        if draft.offer.pointsToSettings, SyncServerView.isOffered(directory: directory) {
            PublicShareSettingsSection(resolution: draft.resolution)
        }
    }
}

// MARK: - Sections

/// Every name the link will show, as it will show them, and how many doses and notes.
private struct PublicSharePreviewSection: View {
    let preview: PublicSharePreview?
    let hasPreview: Bool

    var body: some View {
        Section {
            if let preview {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text(preview.names.formatted(.list(type: .and)))
                    Text("^[\(preview.doseCount) dose](inflect: true) · ^[\(preview.noteCount) note](inflect: true)")
                        .captionSecondary()
                }
            } else if hasPreview {
                Text("With these choices, the link would show no doses.")
                    .foregroundStyle(Theme.secondaryLabel)
            } else {
                ProgressView().tint(Theme.accent).frame(maxWidth: .infinity)
            }
        } header: {
            Text("Names on the Link")
        } footer: {
            Text("Names appear as they do in your journal, renamed ones included. A renamed substance still shows its effect curve and dose times.")
        }
        .listRowBackground(CardBackground())
    }
}

private struct PublicShareContentSection: View {
    @Bindable var draft: PublicShareDraft

    var body: some View {
        Section {
            Picker("Times", selection: $draft.timeMode) {
                Text("Since First Dose").tag(PublishedShare.TimeMode.relative)
                Text("Clock Times").tag(PublishedShare.TimeMode.clock)
            }
            Toggle("Session Title", isOn: $draft.showsTitle)
            Toggle("Notes", isOn: $draft.includeNotes)
            Toggle("Heart Rate in Notes", isOn: $draft.includeHeartRate)
                .disabled(!draft.includeNotes)
            Toggle("Background Meds", isOn: $draft.includeBackgroundMeds)
            if draft.preview?.isLive == true {
                Toggle("Auto-Update While Active", isOn: $draft.autoUpdate)
            }
        } header: {
            Text("On the Link")
        } footer: {
            if draft.preview?.isLive == true {
                Text("While the session is active, the link follows your edits. It stops once the session ends.")
            }
        }
        .tint(Theme.accent)
        .listRowBackground(CardBackground())
    }
}

private struct PublicShareLifetimeSection: View {
    @Bindable var draft: PublicShareDraft

    var body: some View {
        Section {
            Picker("Link Lasts", selection: $draft.lifetime) {
                ForEach(PublicLinkLifetime.allCases) { lifetime in
                    Text(lifetime.label).tag(lifetime)
                }
            }
        } footer: {
            if draft.lifetime == .untilIdle {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Removed ^[\(PublicLinkExpiry.idleDays) day](inflect: true) after the last time someone opens it.")
                    Text("A link opened more often stays up until you delete it. Deleting Piru doesn't delete it.")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

private struct PublicShareCreateSection: View {
    let draft: PublicShareDraft
    let openPro: () -> Void
    let create: () -> Void

    private var requiresPro: Bool {
        draft.resolution.requiresPro(isClubOpen: PiruClub.isOpen)
    }

    var body: some View {
        Section {
            if draft.offer.canCreate {
                if requiresPro {
                    Button(action: openPro) {
                        HStack(spacing: Spacing.sm) {
                            Text("Create Public Link")
                                .fontWeight(.medium)
                            ClubMark(title: "Piru Pro")
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("publicShare.createLinkPro")
                } else {
                    Button(action: create) {
                        if draft.isPublishing {
                            Label { Text("Creating…") } icon: { ProgressView() }
                                .frame(maxWidth: .infinity)
                        } else {
                            Text("Create Link").frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(draft.isPublishing || draft.preview == nil || draft.preview?.tooLarge != nil)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if requiresPro {
                    Text("Hosted links require Piru Pro. Opening links is always free, and your own relay stays free.")
                } else if let problem = draft.problem ?? draft.preview?.tooLarge.map({ PublicLinkProblem(PublicShareFailure.tooLarge($0)) }) {
                    Text(problem.message).foregroundStyle(.red)
                } else if draft.resolution == .unnamed {
                    Text(PublicLinkProblem.noShareServer.message)
                } else if draft.resolution == .unknown {
                    Text(PublicLinkProblem.serverAddressUnknown.message)
                }
                if let server = draft.resolution.server {
                    Text("Encrypted on your device · hosted at \(server.name)")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The link that carries the session in its address, for when no server can.
private struct PublicShareOfflineSection: View {
    let link: URL

    @State private var copied = false

    var body: some View {
        Section {
            Button {
                PlatformPasteboard.copy(link.absoluteString)
                copied = true
            } label: {
                Label(copied ? LocalizedStringKey("Copied") : "Copy Offline Link", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            ShareLink(item: link) {
                Label("Share Offline Link", systemImage: "square.and.arrow.up")
            }
        } header: {
            Text("Offline Link")
        } footer: {
            Text("The whole session is in the link itself. Nothing is uploaded, and it can't be updated or deleted.")
        }
        .tint(Theme.accent)
        .listRowBackground(CardBackground())
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: UITiming.copiedFlash)
            copied = false
        }
    }
}

/// Opens Settings ▸ Server, where the share server for a relay of your own is named.
private struct PublicShareSettingsSection: View {
    let resolution: PublicShareHost.Resolution

    var body: some View {
        Section {
            NavigationLink {
                SyncServerView()
            } label: {
                Label("Server Settings", systemImage: "server.rack")
            }
        } footer: {
            if resolution == .unnamed {
                Text("Name a share server for your relay to make links that can be updated and deleted.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

extension PublicLinkLifetime {
    var label: LocalizedStringResource {
        switch self {
        case .untilIdle: "While Viewed"
        case .day: "1 Day"
        case .week: "7 Days"
        case .month: "30 Days"
        }
    }
}
