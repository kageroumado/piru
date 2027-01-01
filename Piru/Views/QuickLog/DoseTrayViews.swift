import SwiftData
import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// The staged doses as a grouped-style card (matching the system inset-grouped
/// list): one row per dose, expanding inline into its editor — never a second
/// sheet. Every row — collapsed or expanded — swipes left to delete.
struct TrayStagedListCard: View {
    @Bindable var model: DoseTrayModel
    /// Rows withheld from rendering while the dock sheet grows to fit them —
    /// see `QuickLogDock.unrevealedItemIDs` for the sequencing rationale.
    var hiddenItemIDs: Set<UUID> = []

    /// Ties each collapsed row to its expanded editor so the name, amount,
    /// route, and chevron morph in place instead of cross-fading.
    @Namespace private var morphNamespace

    var body: some View {
        let products = productLayout()
        let lastVisibleID = model.staged.last(where: { !hiddenItemIDs.contains($0.id) && !products.folded.contains($0.id) })?.id
        VStack(spacing: 0) {
            ForEach($model.staged) { $item in
                if !hiddenItemIDs.contains(item.id), !products.folded.contains(item.id) {
                    TraySwipeRow(onDelete: {
                        withAnimation(.snappy) {
                            if let product = products.leads[item.id] {
                                model.removeCombination(product.name)
                            } else {
                                model.remove(item)
                            }
                        }
                    }) {
                        // The horizontal inset is applied OUTSIDE the swap, not
                        // inside each branch. Padding that changes across a
                        // matched-geometry morph moves the container's edges on
                        // a different curve from the frame-interpolated pairs
                        // inside it, which is what made the expansion read as a
                        // lurch. The editor's extra vertical breathing room is
                        // its own business and stays on its branch — that one
                        // doesn't fight the morph because no pair spans it.
                        Group {
                            if let product = products.leads[item.id] {
                                TrayProductCell(product: product, leadID: item.id, model: model, namespace: morphNamespace)
                            } else if model.expandedItemIDs.contains(item.id) {
                                StagedDoseEditor(
                                    item: $item,
                                    trayTime: model.time,
                                    recipientID: model.recipientID,
                                    namespace: morphNamespace,
                                    onCollapse: {
                                        withAnimation(.snappy) { _ = model.expandedItemIDs.remove(item.id) }
                                    },
                                )
                                .padding(.vertical, Spacing.md)
                            } else {
                                // Long-press only on the collapsed row: the open
                                // editor holds a text field whose own long-press
                                // (cursor, paste) a context menu would take over.
                                TrayRow(dose: item, model: model, namespace: morphNamespace)
                                    .contextMenuPreviewShape(Rectangle())
                                    .contextMenu {
                                        TrayRowContextMenu(model: model, item: item)
                                    }
                            }
                        }
                        .padding(.horizontal, Spacing.xxl)
                    }
                    if item.id != lastVisibleID {
                        Divider().padding(.leading, Spacing.xxl)
                    }
                }
            }
        }
        .background(
            Color.platformSecondarySystemGroupedBackground,
            in: RoundedRectangle(cornerRadius: DoseTrayMetrics.cardCornerRadius, style: .continuous),
        )
    }

    /// The combination products in the tray: each one's lead row (the first
    /// staged from it), which draws the whole product, and the rest of its
    /// rows, which the card folds under it. A row whose product is no longer
    /// defined stays a row of its own.
    private func productLayout() -> (leads: [UUID: CustomSubstanceEntry], folded: Set<UUID>) {
        var leads: [UUID: CustomSubstanceEntry] = [:]
        var folded: Set<UUID> = []
        var seen: Set<String> = []
        for row in model.staged {
            guard let name = row.combinationName,
                  let product = CustomSubstanceStore.shared.combination(named: name) else { continue }
            if seen.insert(name).inserted {
                leads[row.id] = product
            } else {
                folded.insert(row.id)
            }
        }
        return (leads, folded)
    }
}

// MARK: - Commit Bar

/// The tray's shared bottom bar — the warnings, the When/Tags/Location chips
/// and the Log button. Hosted in the dock's bottom `safeAreaBar`, so scroll
/// content can pass beneath it with the soft edge effect.
///
/// At accessibility text sizes the warnings and the chips leave the bar: the
/// pinned bar alone outgrew the compact detent and covered the staged doses,
/// then clipped the Log button — the flow's primary action. The dock renders
/// ``TrayWarningBanner`` and ``TrayMetaChips`` inside the scroll content
/// instead, and only the button stays pinned.
struct TrayCommitBar: View {
    @Bindable var model: DoseTrayModel
    /// Source of the chips' derived caches (tag suggestions, recent
    /// locations). A stable reference on purpose: handing the arrays down as
    /// values re-minted this view's inputs on every dock body pass, which
    /// defeated SwiftUI's view-value diff and re-ran the whole bar + chips
    /// each time (`_printChanges`: `@self changed` on nearly every pass).
    let content: QuickLogContentModel
    let onCommit: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        VStack(spacing: 0) {
            if !dynamicTypeSize.isAccessibilitySize {
                TrayWarningBanner(model: model, content: content)
                TrayMetaChips(model: model, content: content)
                commitButton
                    .padding(.top, 14)
            } else {
                commitButton
            }
        }
    }

    // MARK: Commit

    private var commitButton: some View {
        Button(action: onCommit) {
            Text(commitLabel)
                .cardTitle()
                .multilineTextAlignment(.center)
                .contentTransition(.numericText(value: Double(model.staged.count)))
                .frame(maxWidth: .infinity)
                .frame(minHeight: DoseTrayMetrics.controlHeight)
                .skinProminentFill(in: skinChipShape())
        }
        .buttonStyle(.plain)
        .disabled(!model.isCommittable)
        .opacity(model.isCommittable ? 1 : 0.5)
    }

    /// The CTA echoes a backdate ("Log 2 entries · 1h ago") so a stale time can't be
    /// committed blind, and names the person when the For chip picked someone
    /// other than the active profile.
    private var commitLabel: String {
        let base = model.commitTitle(for: model.recipientID.flatMap(directory.profile(id:))?.name)
        return model.time.isNow ? base : "\(base) · \(model.time.chipLabel)"
    }
}

// MARK: - Tray Interaction Grouping

/// One deduplicated interaction row for ``TrayWarningBanner``. Pairs that share
/// the same clinical summary (e.g. two stimulants each pairing with an opioid
/// under `"Stimulants mask overdose signs"`) fold under one headline with every
/// interacting substance pair named underneath.
struct TrayInteractionLine: Identifiable, Equatable {
    let id: String
    let severity: InteractionSeverity
    let mechanism: InteractionMechanism
    let headline: String
    let detail: String?

    var symbolName: String {
        severity == .dangerous ? mechanism.filledIconName : mechanism.iconName
    }
}

enum TrayInteractionBannerModel {
    /// Group interaction results by shared summary headline while preserving
    /// worst-first ordering, naming every interacting pair underneath so no two
    /// rows print identical anonymous warning copy.
    static func lines(from warnings: [InteractionResult], stagedCount: Int) -> [TrayInteractionLine] {
        struct Bucket {
            var severity: InteractionSeverity
            var mechanism: InteractionMechanism
            let headline: String
            var results: [InteractionResult]
            var seenPairs: Set<String>
        }

        var buckets: [Bucket] = []
        var indexByKey: [String: Int] = [:]

        for warning in warnings {
            let headline = warning.leadClause
            let groupKey = headline.lowercased()
            let pairKey = normalizedPairKey(for: warning)

            if let index = indexByKey[groupKey] {
                if warning.severity > buckets[index].severity {
                    buckets[index].severity = warning.severity
                    buckets[index].mechanism = warning.mechanism
                }
                if buckets[index].seenPairs.insert(pairKey).inserted {
                    buckets[index].results.append(warning)
                }
            } else {
                indexByKey[groupKey] = buckets.count
                buckets.append(Bucket(
                    severity: warning.severity,
                    mechanism: warning.mechanism,
                    headline: headline,
                    results: [warning],
                    seenPairs: [pairKey],
                ))
            }
        }

        return buckets.map { bucket in
            let detail = formattedDetail(for: bucket.results, stagedCount: stagedCount)
            return TrayInteractionLine(
                id: "\(bucket.severity.rawValue)|\(bucket.headline.lowercased())",
                severity: bucket.severity,
                mechanism: bucket.mechanism,
                headline: bucket.headline,
                detail: detail,
            )
        }
    }

    private static func normalizedPairKey(for warning: InteractionResult) -> String {
        if let counterpart = warning.counterpart {
            return "active|\(warning.substanceA.lowercased())|\(counterpart.entryID.uuidString)"
        }
        let pair = [warning.substanceA.lowercased(), warning.substanceB.lowercased()].sorted()
        return "staged|\(pair[0])|\(pair[1])"
    }

    private static func formattedDetail(for results: [InteractionResult], stagedCount: Int) -> String? {
        guard !results.isEmpty else { return nil }
        if results.count == 1, let only = results.first {
            if let counterpart = only.counterpart {
                return stagedCount > 1 ? "\(only.titleA) · \(counterpart.trayLine)" : counterpart.trayLine
            }
            return "\(only.titleA) + \(only.titleB)"
        }

        let hasActiveCounterpart = results.contains { $0.counterpart != nil }
        var lines: [String] = []
        var seenText: Set<String> = []
        for result in results {
            let text = if let counterpart = result.counterpart {
                "\(result.titleA) · \(counterpart.trayLine)"
            } else {
                "\(result.titleA) + \(result.titleB)"
            }
            if seenText.insert(text).inserted {
                lines.append(text)
            }
        }
        return lines.joined(separator: hasActiveCounterpart ? "\n" : ", ")
    }
}

// MARK: - Warnings

/// Interactions, a dose of the same thing already on record, the meal's onset delay
/// and the late-dose sleep clause share one element: all are consequences of what the Log button is about to record,
/// stated before it is pressed rather than discovered after.
struct TrayWarningBanner: View {
    let model: DoseTrayModel
    /// Holds the recent dose log the interaction check reads, so a staged dose
    /// is checked against what is already in the body.
    let content: QuickLogContentModel

    @AppStorage(.warnMilderActiveInteractions) private var warnMilderActiveInteractions

    @State private var interactions: [InteractionResult] = []
    @State private var redoseWarnings: [TrayRedoseWarning] = []
    @State private var recentLogs: [TrayRecentLog] = []
    @State private var sleepWarnings: [SleepWarning] = []

    /// A staged dose whose class holds sleep off and whose modeled effects run
    /// past the hours most people sleep, at the time it is about to be logged.
    struct SleepWarning: Identifiable, Equatable {
        let name: String
        let end: Date

        var id: String {
            name
        }
    }

    private struct StagedCheckInput: Equatable {
        let prospective: InteractionChecker.ProspectiveDose
        let saltForm: String?
        let isomer: String?
        let releaseForm: String?
        let productName: String?
    }

    private var stagedInputs: [StagedCheckInput] {
        model.staged.map {
            StagedCheckInput(
                prospective: InteractionChecker.ProspectiveDose(
                    substanceName: $0.substanceName,
                    amount: $0.isUnknownAmount ? nil : $0.totalAmount,
                    unit: $0.unit,
                    route: $0.route,
                ),
                saltForm: $0.saltForm,
                isomer: $0.isomer,
                releaseForm: $0.releaseForm,
                productName: $0.productName,
            )
        }
    }

    var body: some View {
        banner
            .onChange(of: stagedInputs) {
                recheckInteractions()
            }
            .onChange(of: model.staged.map(\.substanceName)) {
                recheckSleep()
            }
            .onChange(of: model.time) {
                recheckInteractions()
                recheckSleep()
            }
            .onChange(of: content.recentEntriesGeneration) { recheckInteractions() }
            .onChange(of: model.recipientID) { recheckInteractions() }
            .onChange(of: warnMilderActiveInteractions) { recheckInteractions() }
            .task {
                recheckInteractions()
                recheckSleep()
            }
    }

    /// The zero-height anchor keeps the view real while there is nothing to
    /// say: `.task` on a view that renders nothing never runs, and the first
    /// check would never fire.
    private var banner: some View {
        let shown = TrayInteractionBannerModel.lines(from: interactions, stagedCount: model.staged.count)
        let mealLines = TrayMealConsequence.lines(staged: model.staged, meal: model.meal)
        return VStack(spacing: 0) {
            Color.clear.frame(height: 0)
            if !shown.isEmpty || !redoseWarnings.isEmpty || !recentLogs.isEmpty || !sleepWarnings.isEmpty || !mealLines.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ForEach(shown.prefix(3)) { warning in
                        warningRow(
                            symbol: warning.symbolName,
                            color: warning.severity.labelColor,
                            detail: warning.detail,
                        ) {
                            Text(verbatim: warning.headline)
                        }
                    }
                    ForEach(redoseWarnings) { warning in
                        warningRow(
                            symbol: "exclamationmark.triangle.fill",
                            color: DoseLevel.heavy.labelColor,
                            detail: warning.detail,
                        ) {
                            Text(verbatim: warning.headline)
                        }
                    }
                    // The record, in the record's own color: a statement, never a caution.
                    ForEach(recentLogs) { log in
                        warningRow(symbol: "clock.arrow.circlepath", color: Theme.secondaryLabel) {
                            Text(verbatim: log.line())
                        }
                    }
                    ForEach(Array(mealLines.enumerated()), id: \.offset) { _, line in
                        TrayMealLineRow(line: line)
                    }
                    // One line however many run late, naming them all against the
                    // latest end, so a morning stack doesn't stack sleep notes.
                    if let latest = sleepWarnings.map(\.end).max() {
                        let names = sleepWarnings.map(\.name).formatted(.list(type: .and))
                        warningRow(symbol: DosePhaseGlyph.sleep, color: Color.Semantic.Caution.text) {
                            Text("\(names): modeled effects end ~\(Self.clock(latest))")
                        }
                    }
                }
                // The staged list card's inset and shape, so the warning reads
                // as part of the same stack as the rows above it: the larger
                // radius needs the row's wider inset to keep text off the curve.
                .padding(.horizontal, Spacing.xxl)
                .padding(.vertical, Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.platformSecondarySystemGroupedBackground,
                    in: RoundedRectangle(cornerRadius: DoseTrayMetrics.cardCornerRadius, style: .continuous),
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DoseTrayMetrics.cardCornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5),
                )
                .padding(.bottom, Spacing.md)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// `detail` is a second, quieter line under the warning — the logged dose
    /// an interaction is with, which the tray has no other way to show.
    private func warningRow(
        symbol: String,
        color: Color,
        detail: String? = nil,
        @ViewBuilder text: () -> Text,
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.caption)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                text()
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color)
                if let detail {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Staged doses against each other, against what is already in the body,
    /// and against single-substance heavy redose bounds at the When chip's
    /// time. Recomputed on staging, on the chip, on the setting toggle, and on
    /// a change to the dose log.
    /// Weighed against the history of whoever the doses are for: a dose
    /// logged for someone else meets their recent doses, never the active
    /// profile's.
    private func recheckInteractions() {
        let history = model.recipientID.map { DoseRecipient.recentDoses(of: $0) } ?? content.recentEntries
        let time = model.time.resolved
        interactions = TrayInteractionCheck.warnings(
            stagedDoses: stagedInputs.map(\.prospective),
            history: history,
            at: time,
            includeMilderActive: warnMilderActiveInteractions,
        )
        redoseWarnings = TrayInteractionCheck.heavyRedoseWarnings(
            staged: model.staged,
            history: history,
            at: time,
        )
        recentLogs = TrayInteractionCheck.recentLogs(staged: model.staged, history: history, at: time)
    }

    /// The staged doses whose effects the model runs into the night. Recomputed
    /// on staging and on the When chip, because the answer is a function of the
    /// clock the dose is being filed at, not of when the dock was opened.
    private func recheckSleep() {
        let span = model.time.resolvedSpan()
        let time = span.end ?? span.start
        sleepWarnings = model.staged.compactMap { dose in
            guard let end = MedTimeConsequence.nightEnd(
                substance: dose.librarySubstance,
                route: dose.route,
                productDuration: DoseEntry.productDuration(named: dose.productName, releaseForm: dose.releaseForm),
                at: time,
            ) else { return nil }
            return SleepWarning(name: dose.productName ?? dose.substanceName, end: end)
        }
    }
}

// MARK: - Tags Popover

/// The tags chip's anchored popover: the suggestion + selected tag chips as
/// toggles. Reads/writes the model directly; dismisses on outside taps like
/// any popover.
struct TrayTagsPopover: View {
    @Bindable var model: DoseTrayModel
    let tagSuggestions: [String]

    private var allTagChoices: [String] {
        tagSuggestions + model.tags.filter { !tagSuggestions.contains($0) }.sorted()
    }

    var body: some View {
        FlowLayout(spacing: Spacing.sm) {
            ForEach(allTagChoices, id: \.self) { tag in
                let on = model.tags.contains(tag)
                Button {
                    withAnimation(.snappy) {
                        if on { model.tags.remove(tag) } else { model.tags.insert(tag) }
                    }
                } label: {
                    Text(verbatim: "#\(TagExtractor.localizedDisplayName(for: tag))")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, Spacing.sm)
                        .background(
                            on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.platformSecondarySystemFill),
                            in: Capsule(),
                        )
                        .foregroundStyle(on ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 280)
        .padding(14)
    }
}

// MARK: - Row Context Menu

/// The long-press actions on a collapsed staged dose: open it, or remove it —
/// the same Remove the swipe reveals.
struct TrayRowContextMenu: View {
    let model: DoseTrayModel
    let item: StagedDose

    var body: some View {
        Button {
            withAnimation(.snappy) { model.openForEditing(item.id, focusesAmount: false) }
        } label: {
            Label("Edit", systemImage: "slider.horizontal.3")
        }
        Button(role: .destructive) {
            withAnimation(.snappy) { model.remove(item) }
        } label: {
            Label("Remove", systemImage: "trash")
        }
    }
}

// MARK: - Swipe Row

/// Swipe-to-delete container for one staged row — collapsed or expanded, the
/// same leftward swipe reveals the delete capsule (full swipe removes). The
/// content stays fully interactive at rest; while the delete strip is
/// revealed, the first tap anywhere on the row closes it again.
struct TraySwipeRow<Content: View>: View {
    let onDelete: () -> Void
    @ViewBuilder var content: Content

    @State private var offset: CGFloat = 0

    private static var revealWidth: CGFloat {
        64
    }
    private static var fullSwipeThreshold: CGFloat {
        180
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            deleteBackdrop
            content
                // The row's own surface slides with it, and it turns visible
                // (a gray rounded surface, like the row capsule Reminders
                // shows mid-swipe) so the *background* reads as moving — on
                // the white card a white surface sliding is invisible.
                .background {
                    RoundedRectangle(cornerRadius: DoseTrayMetrics.cardCornerRadius, style: .continuous)
                        .fill(Color.platformSecondarySystemFill)
                        .opacity(offset < -1 ? 1 : 0)
                }
                .offset(x: offset)
                .overlay {
                    if offset != 0 {
                        // Tap-catcher while revealed — swallows the tap that
                        // would otherwise expand/edit and closes the strip.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(.snappy) { offset = 0 }
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(Text("Dismiss"))
                    }
                }
                // The swipe gesture is invisible to assistive tech — expose
                // deletion as a rotor action on the row itself.
                .accessibilityAction(named: Text("Remove")) {
                    onDelete()
                }
        }
        .clipped()
        #if os(iOS)
            // A UIKit pan that begins only on a sideways drag: a SwiftUI
            // DragGesture claimed vertical drags too, so a tall staged stack
            // couldn't be scrolled from its rows.
            .gesture(HorizontalSwipePan(onChanged: swipeChanged, onEnded: swipeEnded))
        #else
            .gesture(swipeGesture)
        #endif
    }

    /// The revealed action: a compact red capsule pill, vertically centered,
    /// like the system swipe-action button (see Reminders).
    private var deleteBackdrop: some View {
        Button {
            onDelete()
        } label: {
            Capsule()
                .fill(.red)
                .overlay {
                    Image(systemName: "trash.fill")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
                .frame(width: Self.revealWidth - 8, height: 44)
        }
        .buttonStyle(.plain)
        .frame(maxHeight: .infinity, alignment: .center)
        .padding(.trailing, Spacing.md)
        .accessibilityLabel("Remove")
        .opacity(offset < -1 ? 1 : 0)
        // Hidden until the swipe reveals it — otherwise VoiceOver stops on an
        // invisible button behind every row.
        .accessibilityHidden(offset >= -1)
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                swipeChanged(value.translation.width)
            }
            .onEnded { value in
                swipeSettled(projected: value.predictedEndTranslation.width)
            }
    }

    private func swipeChanged(_ translation: CGFloat) {
        offset = min(0, translation)
    }

    /// `velocity` in points per second; a quarter second of it approximates
    /// SwiftUI's predicted end translation.
    private func swipeEnded(_ translation: CGFloat, _ velocity: CGFloat) {
        swipeSettled(projected: translation + velocity * 0.25)
    }

    private func swipeSettled(projected: CGFloat) {
        if offset < -Self.fullSwipeThreshold || projected < -Self.fullSwipeThreshold * 1.5 {
            onDelete()
        } else if offset < -Self.revealWidth / 2 {
            withAnimation(.snappy) { offset = -Self.revealWidth }
        } else {
            withAnimation(.snappy) { offset = 0 }
        }
    }
}

// MARK: - Tray Row

/// A staged dose as a compact row: a downward disclosure chevron (it expands
/// in place — never navigates) — tap expands the inline editor; the enclosing
/// ``TraySwipeRow`` owns swipe-to-delete.
struct TrayRow: View {
    let dose: StagedDose
    /// Stable reference, not parent closures: the row toggles its own
    /// expansion / removal through the model. With no closures and an
    /// `Equatable` `dose`, SwiftUI can compare `TrayRow` and skip the body of
    /// a collapsed row whose dose didn't change, so editing one staged
    /// amount doesn't re-evaluate every other row.
    let model: DoseTrayModel
    let namespace: Namespace.ID

    private func expand() {
        withAnimation(.snappy) { model.openForEditing(dose.id) }
    }

    var body: some View {
        // Session-row grammar: identity leading,
        // the *numbers* on the trailing edge — ROA as a pill, the amount bold
        // and large — with the disclosure chevron at the far trailing edge
        // where every system disclosure puts it.
        HStack(spacing: Spacing.xl) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dose.displayTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .trayMorph(id: "title-\(dose.id)", in: namespace)
                // Secondary context under the title: dose level (read via
                // color), component breakdown, inventory opt-out, note.
                HStack(spacing: 5) {
                    let hasLevel = dose.totalAmount > 0 && dose.doseLevel != nil
                    let hasBreakdown = dose.breakdownLabel != nil
                    let hasOptOut = dose.isExcludedFromInventory && !dose.isUnknownAmount
                    // No level for a zero amount — "0 g · sub-threshold" reads
                    // like a valid dose; the trailing warning marks it instead.
                    if dose.totalAmount > 0, let level = dose.doseLevel {
                        Text(level.displayName)
                            .textCase(.lowercase)
                            .foregroundStyle(level.labelColor)
                    }
                    if let breakdown = dose.breakdownLabel {
                        if hasLevel {
                            Middot().foregroundStyle(.tertiary)
                        }
                        Text(verbatim: breakdown)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    if hasOptOut {
                        if hasLevel || hasBreakdown {
                            Middot().foregroundStyle(.tertiary)
                        }
                        Text("Not from stock")
                            .textCase(.lowercase)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    if !dose.note.isEmpty {
                        if hasLevel || hasBreakdown || hasOptOut {
                            Middot().foregroundStyle(.tertiary)
                        }
                        Text(dose.note)
                            .foregroundStyle(Theme.secondaryLabel)
                            .lineLimit(1)
                    }
                }
                .font(.subheadline)
            }
            Spacer(minLength: 8)
            // A zero-amount dose blocks the Log button — flag it on the row,
            // otherwise the disabled button gives no clue which dose is why.
            if dose.totalAmount <= 0, !dose.isUnknownAmount {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.body)
                    .foregroundStyle(.cautionAccent)
                    .accessibilityLabel("Needs an amount")
            }
            ROAPill(route: dose.route)
                // Same squeeze as the amount text below: mid-morph the matched
                // siblings carry inflated frames that clip "sublingual" into
                // "subling…". Pin it to its intrinsic width for the animation.
                .fixedSize()
                .trayMorph(id: "route-\(dose.id)", in: namespace)
            Text(verbatim: dose.amountLabel)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityLabel(dose.isUnknownAmount ? Text("unknown amount") : Text(MeasurementLabel.spoken(
                    amount: dose.totalAmount, unit: dose.unit.unitDisplay(for: dose.totalAmount),
                    isApproximate: dose.isApproximate, deviation: dose.isApproximate ? dose.amountDeviation : nil,
                )))
                // During the collapse morph the matched siblings carry
                // inflated mid-flight frames, squeezing this text into a
                // momentary "37.…" ellipsis. Fixed-size keeps it at its
                // intrinsic width for the whole animation.
                .fixedSize()
                .trayMorph(id: "amount-\(dose.id)", in: namespace)
            // Points right collapsed, down expanded (the editor renders the
            // same glyph rotated 90°; the matched-geometry swap reads as a
            // rotation in place).
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryLabel)
                .frame(width: 16)
                .trayMorph(id: "chevron-\(dose.id)", in: namespace)
        }
        .padding(.vertical, Spacing.xl)
        .contentShape(Rectangle())
        .onTapGesture(perform: expand)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Expands the editor")
    }
}
