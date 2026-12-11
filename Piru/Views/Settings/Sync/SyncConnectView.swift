import SwiftData
import SwiftUI

/// Connect with a Code: one sheet for both devices. A device that holds a journal opens on its
/// own code, an empty one on taking the other device's, and either can switch while nothing has
/// started. A device whose journal already has other devices only shows its code.
struct SyncConnectView: View {
    private enum Face {
        case showing
        case taking
    }

    private let invite: SyncJoinInvite?
    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext
    @State private var face: Face?
    @State private var canTake = true

    /// With `invite`, from a link or a scan, the sheet opens on taking it.
    init(invite: SyncJoinInvite? = nil) {
        self.invite = invite
        _face = State(initialValue: invite == nil ? nil : .taking)
    }

    var body: some View {
        Group {
            switch face {
            case .showing:
                SyncAddDeviceView(switchFace: canTake ? { face = .taking } : nil, openSharing: openSharing)
            case .taking:
                SyncJoinView(invite: invite, switchFace: { face = .showing }, openSharing: openSharing)
            case nil:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .close) { navigator.dismiss() }
                        }
                    }
            }
        }
        .navigationTitle("Connect with a Code")
        .inlineNavigationTitle()
        .task {
            let model = SyncDevicesModel.shared
            await model.load()
            canTake = model.devices.count <= 1
            guard face == nil else { return }
            // A store that cannot be counted is treated as holding a journal.
            let holdsJournal = (try? SyncJoinLocalData.hasRecords(in: modelContext)) ?? true
            face = !canTake || holdsJournal ? .showing : .taking
        }
    }

    /// Someone who came here for another person: this sheet gives way to the one that adds them.
    private func openSharing() {
        navigator.present(.pairing(), replacingTop: true)
    }
}

/// "Is this someone else's device?", on both faces: the way to adding them as a person before a
/// code makes two people's journals one.
struct SyncWrongDoorSection: View {
    let detail: LocalizedStringKey
    let openSharing: () -> Void

    var body: some View {
        Section {
            Button(action: openSharing) {
                Label {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Is this someone else's device?")
                            .foregroundStyle(Color.primary)
                        Text(detail)
                            .captionSecondary()
                    }
                } icon: {
                    Image(systemName: "person.2")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}
