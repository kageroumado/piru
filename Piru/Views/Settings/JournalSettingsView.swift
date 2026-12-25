import SwiftUI

/// Day-grouping, timeline and adherence-calendar preferences.
struct JournalSettingsView: View {
    @AppStorage("stackRedoses", store: UserDefaults(suiteName: AppIdentity.appGroup)) private var stackRedoses = true
    @AppStorage(LaneModeDefaults.enabledKey, store: UserDefaults(suiteName: LaneModeDefaults.suite)) private var stackedLanesEnabled = LaneModeDefaults.enabledDefault
    @AppStorage(LaneModeDefaults.thresholdKey, store: UserDefaults(suiteName: LaneModeDefaults.suite)) private var laneModeThreshold = LaneModeDefaults.thresholdDefault
    @AppStorage(Calendar.dayBoundaryHourKey, store: UserDefaults(suiteName: AppIdentity.appGroup)) private var dayBoundaryHour = 4
    @AppStorage(AdherenceCalculator.splitsDayKey) private var adherenceSplitsDay = true
    @AppStorage(SessionGraphDefaults.enlargedKey, store: UserDefaults(suiteName: SessionGraphDefaults.suite)) private var sessionGraphEnlarged = SessionGraphDefaults.enlargedDefault
    @AppStorage(JournalVisibility.hidesSupplementsKey, store: UserDefaults(suiteName: JournalVisibility.suite)) private var hidesSupplements = false
    @AppStorage(JournalVisibility.hidesMedsKey, store: UserDefaults(suiteName: JournalVisibility.suite)) private var hidesMeds = false
    @AppStorage(TimelineVisibility.hiddenSubstancesKey, store: UserDefaults(suiteName: TimelineVisibility.suite)) private var hiddenTimelineRaw = ""

    var body: some View {
        List {
            Group {
                Section {
                    Stepper(value: $dayBoundaryHour, in: 0 ... 12) {
                        HStack {
                            CaptionedRowLabel(
                                title: "Day Starts At",
                                systemImage: "moon.stars",
                                caption: Text("Entries before this hour count toward the previous day. Set to midnight for standard calendar days."),
                            )
                            Spacer()
                            Text(boundaryHourLabel)
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                    }

                    NavigationLink {
                        EntryTimesSettingsView()
                    } label: {
                        CaptionedRowLabel(
                            title: "Entry Times",
                            systemImage: "clock",
                            caption: Text("Customize quick offsets and over-time durations in the log time menu."),
                        )
                    }
                }

                Section {
                    Toggle(isOn: $stackRedoses) {
                        CaptionedRowLabel(
                            title: "Combine Repeated Entries",
                            systemImage: "chart.line.uptrend.xyaxis",
                            caption: Text("Merges repeated doses of the same substance into one curve."),
                        )
                    }
                    .tint(Theme.accent)

                    Toggle(isOn: $stackedLanesEnabled) {
                        CaptionedRowLabel(
                            title: "Stack Busy Sessions",
                            systemImage: "square.stack.3d.up",
                            caption: Text("Places overlapping curves into one lane per substance."),
                        )
                    }
                    .tint(Theme.accent)

                    if stackedLanesEnabled {
                        Stepper(value: $laneModeThreshold, in: LaneModeDefaults.thresholdRange) {
                            HStack {
                                CaptionedRowLabel(
                                    title: "Split At",
                                    systemImage: "square.split.1x2",
                                    caption: Text("Minimum substances before curves split into lanes."),
                                )
                                Spacer()
                                Text(laneModeThreshold, format: .number)
                                    .foregroundStyle(Theme.secondaryLabel)
                            }
                        }
                    }

                    Toggle(isOn: $sessionGraphEnlarged) {
                        CaptionedRowLabel(
                            title: "Expand Session Graph",
                            systemImage: "arrow.up.backward.and.arrow.down.forward",
                            caption: Text("Opens session graphs at full height. When off, expand them from the graph menu."),
                        )
                    }
                    .tint(Theme.accent)

                    NavigationLink {
                        HiddenTimelineSubstancesView()
                    } label: {
                        HStack {
                            CaptionedRowLabel(
                                title: "Hide From Timelines",
                                systemImage: "eye.slash",
                                caption: Text("Keeps chosen substances off timeline curves while leaving their entries in the Journal."),
                            )
                            let hiddenCount = TimelineVisibility.decode(hiddenTimelineRaw).count
                            if hiddenCount > 0 {
                                Spacer()
                                Text(hiddenCount, format: .number)
                                    .foregroundStyle(Theme.secondaryLabel)
                            }
                        }
                    }
                } header: {
                    Text("Timeline")
                }

                Section {
                    Toggle(isOn: $hidesSupplements) {
                        CaptionedRowLabel(
                            title: "Hide Supplements",
                            systemImage: "pill",
                            caption: Text("Excludes supplements and Quiet Med doses from the Journal."),
                        )
                    }
                    .tint(Theme.accent)

                    Toggle(isOn: $hidesMeds) {
                        CaptionedRowLabel(
                            title: "Hide Meds & Other Classes",
                            systemImage: "cross.case",
                            caption: Text("Excludes Peptides, Mind & Cognition, Pharmaceuticals, and Miscellaneous entries from the Journal."),
                        )
                    }
                    .tint(Theme.accent)
                } header: {
                    Text("Hidden Classes")
                } footer: {
                    Text("Hidden entries stay recorded and still appear in Search, exports, and other Insights. Insights ▸ Usage never counts supplements, Quiet Med doses, or meds hidden here. Activity still charts them under their own class, and Quiet Med doses under Supplement.")
                }

                Section {
                    Toggle(isOn: $adherenceSplitsDay) {
                        CaptionedRowLabel(
                            title: "Split Days at Noon",
                            systemImage: "circle.lefthalf.filled",
                            caption: Text("Shows morning and evening doses as two halves of each day. When off, a dose logged at any time counts toward the whole day."),
                        )
                    }
                    .tint(Theme.accent)
                } header: {
                    Text("Adherence")
                }

                QuickLogInteractionSettingsSection()
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Journal")
        .inlineNavigationTitle()
    }

    private var boundaryHourLabel: String {
        var components = DateComponents()
        components.hour = dayBoundaryHour
        let date = Calendar.current.date(from: components) ?? .now
        return date.formatted(.dateTime.hour())
    }
}

private struct QuickLogInteractionSettingsSection: View {
    @AppStorage(TrayInteractionCheck.warnMilderActiveKey, store: UserDefaults(suiteName: TrayInteractionCheck.settingsSuite))
    private var warnMilderActiveInteractions = false

    var body: some View {
        Section {
            Toggle(isOn: $warnMilderActiveInteractions) {
                CaptionedRowLabel(
                    title: "Warn on Milder Active Interactions",
                    systemImage: "exclamationmark.triangle",
                    caption: Text("Also flags unsafe and caution interactions against active doses in the Quick Log tray."),
                )
            }
            .tint(Theme.accent)
        } header: {
            Text("Quick Log")
        }
    }
}
