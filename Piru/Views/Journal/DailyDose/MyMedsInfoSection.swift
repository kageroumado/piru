import SwiftUI

/// The two-at-most facts under the card's rows: a restock warning, the next
/// due time, or yesterday's missed slots. Its own invalidation boundary, so a
/// supply refresh or a dismissed notice re-renders these lines and not the rows.
struct MyMedsInfoSection: View {
    let slots: [MyMedsCard.MedSlot]
    let items: [DailyDoseItem]
    /// Yesterday's slots that ended the day unlogged.
    let yesterdayMissed: [RoutineOccurrence]
    let yesterdayStart: Date
    let info: MyMedsInfoModel

    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList

    var body: some View {
        let lines = lines
        if !lines.isEmpty {
            VStack(spacing: 0) {
                ForEach(lines, id: \.self) { line in
                    infoLine(line)
                }
            }
            .headerFoldDetail()
        }
    }

    /// Chosen by ``MyMedsInfo/select``.
    private var lines: [MyMedsInfoLine] {
        // On the journal-day clock, like `MyMedsCard.MedSlot.nowMinutes`.
        let nowMinutes = MyMedsCard.MedSlot.nowMinutes
        let summaries = slots.map { slot -> MyMedsInfo.SlotSummary in
            if slot.hasDailyWindow {
                if slot.state == .pending, let phase = slot.windowPhase(at: nowMinutes) {
                    switch phase {
                    case let .upcoming(opensAt):
                        return MyMedsInfo.SlotSummary(
                            name: slot.med.displayName,
                            minutes: Calendar.journalMinutes(ofSlot: opensAt),
                            pending: true,
                        )
                    case .open:
                        return MyMedsInfo.SlotSummary(name: slot.med.displayName, minutes: nil, pending: true)
                    case .missed:
                        return MyMedsInfo.SlotSummary(name: slot.med.displayName, minutes: nil, pending: false)
                    }
                }
                return MyMedsInfo.SlotSummary(name: slot.med.displayName, minutes: nil, pending: false)
            }
            return MyMedsInfo.SlotSummary(
                name: slot.med.displayName,
                minutes: slot.time.map { Calendar.journalMinutes(ofSlot: $0) },
                pending: slot.state == .pending,
            )
        }
        let missed = yesterdayMissed.map { occurrence in
            let item = items.first { $0.substance.lowercased() == occurrence.substance.lowercased() }
            let name = item.map(Self.displayName(for:)) ?? CustomSubstanceStore.shared.displayName(for: occurrence.substance)
            return (name: name, slotMinutes: occurrence.slotMinutes)
        }
        let missedLine = MyMedsInfo.missedYesterday(missed: missed, yesterday: yesterdayStart)
        let missedDismissed: Bool = if case let .missedYesterday(notice)? = missedLine {
            info.isDismissed(notice.dayKey)
        } else {
            false
        }
        return MyMedsInfo.select(
            restock: info.restock,
            nextDue: MyMedsInfo.nextDue(slots: summaries, nowMinutes: MyMedsCard.MedSlot.nowMinutes),
            missed: missedLine,
            missedDismissed: missedDismissed,
        )
    }

    @ViewBuilder
    private func infoLine(_ line: MyMedsInfoLine) -> some View {
        switch line {
        case let .restock(name, daysLeft, itemID):
            RestockInfoLine(name: name, daysLeft: daysLeft) {
                navigator.present(.inventoryItemForm(id: itemID))
            }
        case let .nextDue(name, minutes):
            NextDueInfoLine(name: name, timeText: ClockTime.text(minutes % 1_440)) {
                navigator.openRecord(.myMeds, besideList: opensRecordsBesideList)
            }
        case let .missedYesterday(notice):
            MissedYesterdayInfoLine(
                notice: notice,
                onTap: { navigator.openAdherence(on: yesterdayStart) },
                onDismiss: { withAnimation(.snappy) { info.dismiss(notice.dayKey) } },
            )
        }
    }

    /// The med's product name, else its substance's display name.
    private static func displayName(for item: DailyDoseItem) -> String {
        item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
    }
}
