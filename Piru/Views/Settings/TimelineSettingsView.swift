import SwiftUI

/// Settings ▸ Timeline: how the Journal's timeline draws its days, then how
/// doses gather into curves. The Journal's view menu keeps the filters and two
/// quick toggles, and opens this page for the rest.
struct TimelineSettingsView: View {
    var body: some View {
        List {
            Group {
                TimelineDisplaySection()
                TimelineCurvesSection()
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Timeline")
        .inlineNavigationTitle()
    }
}

/// The strip's layout: zoom, what a curve shows and how wide it runs, the hour
/// axis, and how much each entry spells out. Zoom, the curves and the gap
/// compression shape the strip along its hours, so with the axis off (the
/// entries stacked as a list) they are left out.
private struct TimelineDisplaySection: View {
    private var prefs = TimelinePreferences()

    private var compactEntries: Binding<Bool> {
        Binding(
            get: { prefs.bubbleStyle == .compact },
            set: { prefs.$bubbleStyle.wrappedValue = $0 ? .compact : .full },
        )
    }

    var body: some View {
        Section {
            if prefs.showsAxis {
                zoomRow
                curvesRow
                if !prefs.pkCurves {
                    curveWidthRow
                }
            }

            Toggle(isOn: prefs.$showsAxis) {
                CaptionedRowLabel(
                    title: "Hour Axis",
                    systemImage: "ruler",
                    caption: Text("Places doses along the hours. When off, they stack as a list."),
                )
            }
            .tint(Theme.accent)

            Toggle(isOn: compactEntries) {
                CaptionedRowLabel(
                    title: "Compact Entries",
                    systemImage: "list.bullet",
                    caption: Text("One line per dose, without the route."),
                )
            }
            .tint(Theme.accent)

            if prefs.showsAxis {
                Toggle(isOn: prefs.$compressGaps) {
                    CaptionedRowLabel(
                        title: "Compress Empty Time",
                        systemImage: "arrow.down.right.and.arrow.up.left",
                        caption: Text("Shortens long stretches with no doses."),
                    )
                }
                .tint(Theme.accent)
            }
        } header: {
            Text("Display")
        }
    }

    private var zoomRow: some View {
        let zoom = prefs.zoom
        // The label leads the row's HStack, never sits inside the Stepper: a
        // Stepper's label loses the list's icon column and draws out of line.
        return HStack {
            CaptionedRowLabel(
                title: "Zoom",
                systemImage: "plus.magnifyingglass",
                caption: Text("How much room an hour takes."),
            )
            Spacer()
            Text(TimelineZoom.levelName(zoom))
                .foregroundStyle(Theme.secondaryLabel)
            Stepper("Zoom") {
                prefs.$zoom.wrappedValue = TimelineZoom.step(from: zoom, up: true)
            } onDecrement: {
                prefs.$zoom.wrappedValue = TimelineZoom.step(from: zoom, up: false)
            }
            .labelsHidden()
        }
    }

    private var curvesRow: some View {
        HStack {
            CaptionedRowLabel(
                title: "Curves Show",
                systemImage: "waveform.path",
                caption: Text("The shape beside each dose: how strongly it is felt, or how much is still in your body."),
            )
            Spacer()
            Picker("Curves Show", selection: prefs.$pkCurves) {
                Text("Effect").tag(false)
                Text("Amount in Body").tag(true)
            }
            .labelsHidden()
        }
    }

    private var curveWidthRow: some View {
        HStack {
            CaptionedRowLabel(
                title: "Full Width Means",
                systemImage: "arrow.left.and.right",
                caption: Text("A heavy dose of that substance, or the largest dose of it you logged in a period."),
            )
            Spacer()
            Picker("Full Width Means", selection: prefs.$curveScale) {
                ForEach(TimelineCurveScale.allCases, id: \.self) { scale in
                    Text(scale.title).tag(scale)
                }
            }
            .labelsHidden()
        }
    }
}

/// How doses gather into curves, on the timeline and in session graphs, and
/// which substances stay off them.
private struct TimelineCurvesSection: View {
    @AppStorage(.stackRedoses) private var stackRedoses
    @AppStorage(.sessionCurveHeight) private var curveHeight
    @AppStorage(.stackedLanesEnabled) private var stackedLanesEnabled
    @AppStorage(.laneModeThreshold) private var laneModeThreshold
    @AppStorage(.sessionGraphEnlarged) private var sessionGraphEnlarged
    @AppStorage(.timelineHiddenSubstances) private var hiddenTimelineRaw

    var body: some View {
        Section {
            Toggle(isOn: $stackRedoses) {
                CaptionedRowLabel(
                    title: "Combine Repeated Entries",
                    systemImage: "chart.line.uptrend.xyaxis",
                    caption: Text("Merges repeated doses of the same substance into one curve."),
                )
            }
            .tint(Theme.accent)

            HStack {
                CaptionedRowLabel(
                    title: "Session Curve Heights",
                    systemImage: "chart.bar.xaxis",
                    caption: Text(curveHeight.explanation),
                )
                Spacer()
                Picker("Session Curve Heights", selection: $curveHeight) {
                    ForEach(TimelineCurveHeight.allCases, id: \.self) { height in
                        Text(height.title).tag(height)
                    }
                }
                .labelsHidden()
            }

            Toggle(isOn: $stackedLanesEnabled) {
                CaptionedRowLabel(
                    title: "Stack Busy Sessions",
                    systemImage: "square.stack.3d.up",
                    caption: Text("Places overlapping curves into one lane per substance."),
                )
            }
            .tint(Theme.accent)

            if stackedLanesEnabled {
                HStack {
                    CaptionedRowLabel(
                        title: "Split At",
                        systemImage: "square.split.1x2",
                        caption: Text("Minimum substances before curves split into lanes."),
                    )
                    Spacer()
                    Text(laneModeThreshold, format: .number)
                        .foregroundStyle(Theme.secondaryLabel)
                    Stepper("Split At", value: $laneModeThreshold, in: LaneModeDefaults.thresholdRange)
                        .labelsHidden()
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
            Text("Curves")
        }
    }
}
