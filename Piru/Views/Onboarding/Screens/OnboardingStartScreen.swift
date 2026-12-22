import SwiftData
import SwiftUI

/// The opening question, answered by a picture.
struct OnboardingStartScreen: View {
    @Environment(OnboardingFlow.self) private var flow

    var body: some View {
        OnboardingPage(Text("What do you usually log?")) {
            Label {
                Text("Free. No account. Local storage.")
            } icon: {
                Image(systemName: "lock.fill")
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .padding(.horizontal, Spacing.xs)
            .padding(.top, -Spacing.md)

            GlassTileGrid(tiles: LogKind.allCases.map { kind in
                GlassTile(id: kind.id, title: kind.title, artwork: kind.artwork) { flow.choose(kind) }
            })
            ICloudRestoreCard(arrival: flow.arrival)
        } footer: {
            GlassPillButton(title: "Import My Journal", prominence: .neutral) { flow.path.append(.sources) }
            OnboardingLinkButton(title: "Just Look Around") { flow.finish() }
        }
        .toolbar(.hidden, for: .automatic)
    }
}

/// The pictures behind Everything Else.
struct OnboardingFormsScreen: View {
    @Environment(OnboardingFlow.self) private var flow

    private var tiles: [GlassTile] {
        EverydayForm.allCases.map { form in
            GlassTile(id: form.id, title: form.pluralTitle, artwork: form.artwork) { flow.choose(form) }
        } + [
            GlassTile(id: "other", title: "Something Else", artwork: .somethingElse) {
                flow.path.append(.pick(.everythingElse))
            },
        ]
    }

    var body: some View {
        OnboardingPage(Text("Which of these?")) {
            GlassTileGrid(tiles: tiles)
        }
    }
}

/// The journal already in this Apple Account's iCloud, one tap away. Shown only
/// when there is one.
private struct ICloudRestoreCard: View {
    @Environment(\.modelContext) private var modelContext
    let arrival: JournalArrival

    var body: some View {
        Group {
            if arrival.hasICloudBackup {
                OnboardingCard {
                    HStack(spacing: Spacing.xl) {
                        GlassIcon(artwork: .journal, size: 44)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Your Piru backup is in iCloud")
                                .font(.subheadline.weight(.semibold))
                            if let message = arrival.errorMessage {
                                Text(verbatim: message)
                                    .font(.footnote)
                                    .foregroundStyle(Color.Semantic.Danger.text)
                            }
                        }
                        Spacer(minLength: 0)
                        if arrival.isWorking {
                            ProgressView()
                        } else {
                            Button("Restore") {
                                Task(name: "Restore the iCloud backup") {
                                    await arrival.restoreFromICloud(in: modelContext)
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.accent)
                        }
                    }
                    .onboardingRow(isFirst: true)
                }
            }
        }
        .task { await arrival.lookInICloud() }
    }
}
