import SwiftData
import SwiftUI

/// A session's public web link, on the Share Session sheet and behind the session screen's
/// link marker: Create Link when there is none; otherwise its status, its end, and what can be
/// done with it.
struct PublicLinkCard: View {
    let session: Session

    @Environment(\.modelContext) private var modelContext
    /// The session's link rows: a query, so a link made or deleted on another device shows too.
    @Query private var rows: [PublishedShare]
    @State private var configuring = false
    @State private var confirmingDelete = false
    @State private var working: Work?
    @State private var message: Message?
    @State private var copied = false

    private enum Work {
        case update
        case autoUpdate
        case delete
    }

    private enum Message: Equatable {
        case problem(PublicLinkProblem)
        /// The link left this device and the server has not confirmed it is gone.
        case deletePending

        var text: LocalizedStringResource {
            switch self {
            case let .problem(problem): problem.message
            case .deletePending: "The link is off this device. Piru asks the server to delete it again the next time it opens."
            }
        }
    }

    init(session: Session) {
        self.session = session
        let id = session.id
        _rows = Query(filter: #Predicate<PublishedShare> { $0.sessionID == id })
    }

    /// Whether a new link here is hosted by Piru and so needs Piru Pro.
    private var needsPro: Bool {
        PublicShareHost.resolve().requiresPro(isClubOpen: PiruClub.isOpen)
    }

    var body: some View {
        let link = PublicShareService.shownLink(among: rows)
        VStack(alignment: .leading, spacing: Spacing.xl) {
            header(link)
            if let link, link.hasEnded() {
                // The server has dropped it: nothing is left to copy, share or update.
                PublicLinkCardButton("Create Link…", icon: "link.badge.plus", prominent: true, needsPro: needsPro) { configuring = true }
            } else if let link, let url = link.link {
                published(link, url: url)
            } else {
                PublicLinkCardButton("Create Link…", icon: "link.badge.plus", prominent: true, needsPro: needsPro) { configuring = true }
            }
            if let message {
                Text(message.text)
                    .font(.footnote)
                    .foregroundStyle(message == .deletePending ? Theme.secondaryLabel : .red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background { ConcentricRectangle(corners: .concentric(minimum: 22), isUniform: true).fill(.thickMaterial) }
        .sheet(isPresented: $configuring) {
            PublicShareConfigSheet(session: session)
        }
        .confirmationDialog("Delete this link?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Link", role: .destructive) {
                if let link { delete(link) }
            }
        } message: {
            Text("Anyone who opens it sees that it's gone. A deleted link can't be brought back.")
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: UITiming.copiedFlash)
            copied = false
        }
    }

    private func header(_ link: PublishedShare?) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "link").font(.subheadline).foregroundStyle(Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Public Web Link").sectionLabel()
                if let link {
                    if !link.hasEnded() {
                        Text(link.autoUpdateWhileLive ? LocalizedStringKey("Live · auto-updating") : "Snapshot").captionSecondary()
                    }
                    PublicLinkExpiryText(expiry: .of(expiresAt: link.expiresAt, now: .now)).captionSecondary()
                } else {
                    Text("A page anyone with the link can open. Encrypted on your device.").captionSecondary()
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func published(_ link: PublishedShare, url: URL) -> some View {
        let busy = working != nil
        HStack(spacing: Spacing.md) {
            PublicLinkCardButton(copied ? "Copied" : "Copy Link", icon: copied ? "checkmark" : "doc.on.doc") {
                PlatformPasteboard.copy(url.absoluteString)
                copied = true
            }
            ShareLink(item: url) {
                Label("Share", systemImage: "square.and.arrow.up").publicLinkButtonLabel()
            }
            .publicLinkButtonStyle(prominent: true)
        }
        PublicLinkCardButton(working == .update ? "Updating…" : "Update Link", icon: "arrow.clockwise") {
            update(link, enablingAutoUpdate: false)
        }
        .disabled(busy)
        if link.autoUpdateWhileLive || SessionStateExport.isLive(session.orderedDoses, now: .now) {
            Toggle("Auto-Update While Active", isOn: Binding(
                get: { link.autoUpdateWhileLive },
                set: { on in
                    if on { update(link, enablingAutoUpdate: true) } else { stopAutoUpdate(link) }
                },
            ))
            .font(.subheadline)
            .tint(Theme.accent)
            // Switching off sends nothing, so it stays open while a request runs.
            .disabled(busy && !link.autoUpdateWhileLive)
        }
        Button(role: .destructive) {
            confirmingDelete = true
        } label: {
            Text(working == .delete ? LocalizedStringKey("Deleting…") : "Delete Link").publicLinkButtonLabel()
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 10))
        .tint(.red)
        .disabled(busy)
    }

    // MARK: Actions

    /// Uploads the session as it is now; with `enablingAutoUpdate`, the link follows the session
    /// from then on.
    private func update(_ link: PublishedShare, enablingAutoUpdate: Bool) {
        guard working == nil else { return }
        working = enablingAutoUpdate ? .autoUpdate : .update
        message = nil
        Task(name: "Update public link") {
            defer { working = nil }
            do {
                let service = PublicShareService.shared
                if enablingAutoUpdate {
                    try await service.startAutoUpdate(link, in: modelContext)
                } else {
                    try await service.update(link, in: modelContext)
                }
            } catch {
                message = PublicLinkProblem(error).map(Message.problem)
            }
        }
    }

    /// Stops the link following the session. Nothing is uploaded (``PublicShareService/stopAutoUpdate(_:in:)``).
    private func stopAutoUpdate(_ link: PublishedShare) {
        message = nil
        do {
            try PublicShareService.shared.stopAutoUpdate(link, in: modelContext)
        } catch {
            message = PublicLinkProblem(error).map(Message.problem)
        }
    }

    private func delete(_ link: PublishedShare) {
        guard working == nil else { return }
        working = .delete
        message = nil
        Task(name: "Delete public link") {
            defer { working = nil }
            let gone = await PublicShareService.shared.revoke(link, in: modelContext)
            if !gone { message = .deletePending }
        }
    }
}

/// The line under a link's status that says how long it has left.
struct PublicLinkExpiryText: View {
    let expiry: PublicLinkExpiry

    var body: some View {
        switch expiry {
        case .whileViewed:
            Text("Removed ^[\(PublicLinkExpiry.idleDays) day](inflect: true) after the last view")
        case let .days(days):
            Text("Expires in ^[\(days) day](inflect: true)")
        case let .hours(hours):
            Text("Expires in ^[\(hours) hour](inflect: true)")
        case .underAnHour:
            Text("Expires within the hour")
        case .ended:
            Text("Expired")
        }
    }
}

/// The card's bordered button, matching the Share Session sheet's own.
private struct PublicLinkCardButton: View {
    let title: LocalizedStringKey
    let icon: String
    var prominent = false
    var needsPro = false
    let action: () -> Void

    init(_ title: LocalizedStringKey, icon: String, prominent: Bool = false, needsPro: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.prominent = prominent
        self.needsPro = needsPro
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                Label(title, systemImage: icon).sectionLabel().lineLimit(1).minimumScaleFactor(0.8)
                if needsPro { ClubMark() }
            }
            .frame(maxWidth: .infinity)
        }
        .publicLinkButtonStyle(prominent: prominent)
    }
}

private extension View {
    func publicLinkButtonLabel() -> some View {
        sectionLabel()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
    }

    func publicLinkButtonStyle(prominent: Bool) -> some View {
        buttonStyle(.bordered)
            .buttonBorderShape(.roundedRectangle(radius: 10))
            .tint(prominent ? Theme.accent : Theme.secondaryLabel)
    }
}

/// The public link card on its own sheet, from the session screen's link marker.
struct PublicLinkSheet: View {
    let session: Session

    var body: some View {
        FittedShareSheet("Public Web Link", estimatedHeight: 300) {
            PublicLinkCard(session: session)
                .padding(.horizontal, Spacing.xxl)
                .padding(.bottom, Spacing.xxl)
        }
    }
}
