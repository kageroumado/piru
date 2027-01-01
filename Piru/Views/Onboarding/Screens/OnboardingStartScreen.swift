import SwiftData
import SwiftUI

/// The opening question, answered by selecting one or more tiles.
struct OnboardingStartScreen: View {
    @Environment(OnboardingFlow.self) private var flow

    var body: some View {
        OnboardingPage(
            Text("What do you want to log?"),
            subtitle: Text("Select one or more. Your journal stays on this device with no account."),
        ) {
            GlassTileGrid(tiles: LogKind.allCases.map { kind in
                GlassTile(
                    id: kind.id,
                    title: kind.title,
                    artwork: kind.artwork,
                    isSelected: flow.selectedKinds.contains(kind),
                ) {
                    withAnimation(.snappy(duration: 0.2)) {
                        flow.toggle(kind)
                    }
                }
            })
            if flow.selectedKinds.contains(.drinks) {
                StartAlcoholFlushCard()
            }
            ICloudRestoreCard(arrival: flow.arrival)
        } footer: {
            // Continue is the one main button and waits for a choice. Bringing a journal
            // from elsewhere and skipping are the two ways around it, side by side.
            GlassPillButton(title: "Continue") { flow.continueFromStart() }
                .disabled(flow.selectedKinds.isEmpty)
                .accessibilityIdentifier("onboarding.start.continue")
            HStack(spacing: 0) {
                OnboardingLinkButton(title: "Import Journal") { flow.path.append(.sources) }
                    .accessibilityIdentifier("onboarding.start.import")
                OnboardingLinkButton(title: "Skip") { flow.finish() }
                    .accessibilityIdentifier("onboarding.start.skip")
            }
        }
        .animation(.snappy(duration: 0.2), value: flow.selectedKinds.isEmpty)
        .toolbar(.hidden, for: .automatic)
    }
}

/// Shown only when the user selected both clinical categories (Medication,
/// Supplements, Hormones) and Everything Else, so the app asks rather than
/// guessing whether they want Medical or Full catalog mode.
struct OnboardingLibraryModeScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    let selectedKinds: Set<LogKind>

    var body: some View {
        OnboardingPage(
            Text("Choose a library"),
            subtitle: Text("Switch anytime in Library or Settings."),
        ) {
            VStack(spacing: Spacing.xl) {
                CatalogModeCard(
                    title: "Medical",
                    detail: "Approved medicines and supplements, local brand names first. Hides recreational and research compounds from browsing and search.",
                    icon: "cross.case.fill",
                ) {
                    flow.chooseLibraryMode(.medical, for: selectedKinds)
                }
                CatalogModeCard(
                    title: "Full",
                    detail: "Every substance grouped by class, using generic names. Includes medicines, supplements, and all other substances.",
                    icon: "books.vertical.fill",
                ) {
                    flow.chooseLibraryMode(.full, for: selectedKinds)
                }
            }
        }
    }
}

private struct CatalogModeCard: View {
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Spacing.xl) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 40, height: 40)
                    .background(Theme.accent.opacity(0.12), in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.top, Spacing.sm)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themeCard()
            .contentShape(.rect)
        }
        .buttonStyle(PressableCardStyle(scale: 0.98))
    }
}

/// The pictures behind Everything Else.
struct OnboardingFormsScreen: View {
    @Environment(OnboardingFlow.self) private var flow

    private var tiles: [GlassTile] {
        EverydayForm.allCases.map { form in
            GlassTile(id: form.id, title: form.title, artwork: form.artwork) { flow.choose(form) }
        } + [
            GlassTile(id: "other", title: "Something Else", artwork: .somethingElse) {
                flow.path.append(.pick(.everythingElse))
            },
        ]
    }

    var body: some View {
        OnboardingPage(Text("Any of these?")) {
            GlassTileGrid(tiles: tiles)
        }
    }
}

/// Lightweight ALDH2 alcohol-flush opt-in shown on the start screen only while
/// Drinks is selected, so drinks-only users can enable acetaldehyde tracking
/// before jumping straight into Quick Log.
private struct StartAlcoholFlushCard: View {
    @State private var profile = UserProfileStore.shared

    var body: some View {
        OnboardingCard {
            Toggle(isOn: Binding(
                get: { profile.aldh2Deficient },
                set: { profile.setALDH2Deficient($0) },
            )) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("I get the alcohol flush")
                    Text("Shows acetaldehyde buildup on alcohol entries.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.accent)
            .onboardingRow(isFirst: true)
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
                            Text("iCloud Backup Found")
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
