import SwiftUI

// Consequences at pick-time.
//
// A time picker that says only "morning" makes the user do the pharmacology in
// their head: they choose 4 PM without any way to see that this particular med
// is still working at midnight. Piru already models onset, peak and offset for
// every dose it draws — the same numbers behind the journal curve — so the form
// can simply *state* them against the clock the user is setting.
//
// Reference, not instruction: it says what the model says the med does, and
// never that a time is wrong or that a different one would be better.

/// When a scheduled dose starts working, starts easing off, and — for the
/// classes that hold sleep off — when it is out of the way of it.
///
/// Minutes are relative to the scheduled time. All three come from the profile
/// the timeline itself draws (``Substance/timelineDuration(for:)``, phase-filled
/// exactly as the curve is), so the form and the graph can never disagree about
/// the same med.
struct MedTimeConsequence: Equatable {
    /// End of the onset phase — the modeled moment effects begin.
    let onsetMinutes: Double
    /// End of the peak plateau — where the offset limb starts.
    let wearOffMinutes: Double
    /// End of acute effects, the same value the entry rail calls "effects ended".
    let effectsEndMinutes: Double
    /// Whether this med's class is one that holds sleep off, making the
    /// effects-end time worth stating against bedtime rather than left implicit.
    let affectsSleep: Bool

    /// Local hours the sleep clause treats as "most people's night". Used only
    /// to decide whether the effects-end time is worth flagging — never to
    /// prescribe a bedtime, which Piru does not know and does not ask for.
    static let nightStartHour = 22
    static let nightEndHour = 6

    /// `nil` — say nothing — whenever the model has no acute answer: a custom
    /// substance, or a chronic med (SSRIs, thyroid, GLP-1s) whose
    /// ``Substance/timelineDuration(for:)`` is deliberately absent because an
    /// onset→peak→offset shape is the wrong model for it. A med that steadies a
    /// level over weeks does not "kick in" at 9:35, and inventing a time for it
    /// would be worse than the silence this replaces.
    /// `productDuration` is the envelope of an extended-release product the dose names
    /// (``DoseEntry/productDuration(named:releaseForm:)``): the curve is drawn on it, so
    /// the clock times are read from it too and never from the base form's.
    static func resolve(
        substance: Substance?, route: RouteOfAdministration, productDuration: DurationProfile? = nil,
    ) -> MedTimeConsequence? {
        guard let substance, let raw = productDuration ?? substance.timelineDuration(for: route) else { return nil }
        // Same phase fill the curve is drawn with, so endpoint-only source data
        // (a `total` with no come-up/peak) still yields a peak boundary instead
        // of collapsing onto the onset.
        let profile = raw.fillingMissingPhases(for: substance.category)
        let bounds = profile.phaseBoundaries
        let end = profile.estimatedTotalMinutes
        let onset = max(0, bounds.onsetEnd)
        guard end > onset else { return nil }
        return MedTimeConsequence(
            onsetMinutes: onset,
            wearOffMinutes: min(max(bounds.peakEnd, onset), end),
            effectsEndMinutes: end,
            affectsSleep: SubstanceCategory.wakePromoting.contains(substance.category),
        )
    }

    /// Whether the easing-off moment is far enough from the end to be worth its
    /// own clause. A profile with no offset phase puts both at the same minute,
    /// where printing them twice reads as a rendering bug.
    var statesWearOff: Bool {
        effectsEndMinutes - wearOffMinutes >= 1 && wearOffMinutes - onsetMinutes >= 1
    }

    /// The three moments as absolute dates, anchored to `minutesOfDay` on
    /// `reference`'s day. Crossing midnight is ordinary here (a 4 PM stimulant
    /// routinely clears the next morning), so the dates simply run forward.
    func clockTimes(
        minutesOfDay: Int,
        on reference: Date = .now,
        calendar: Calendar = .current,
    ) -> (onset: Date, wearOff: Date, effectsEnd: Date) {
        let base = calendar.date(
            bySettingHour: minutesOfDay / 60, minute: minutesOfDay % 60, second: 0, of: reference,
        ) ?? reference
        return (
            base.addingTimeInterval(onsetMinutes * 60),
            base.addingTimeInterval(wearOffMinutes * 60),
            base.addingTimeInterval(effectsEndMinutes * 60),
        )
    }

    /// Whether effects run into the hours most people are asleep. A population
    /// statement, and the only kind available: Piru holds no bedtime for anyone.
    func landsInNight(minutesOfDay: Int, on reference: Date = .now, calendar: Calendar = .current) -> Bool {
        Self.isNight(clockTimes(minutesOfDay: minutesOfDay, on: reference, calendar: calendar).effectsEnd, calendar: calendar)
    }

    /// Whether a moment falls in the hours most people are asleep.
    static func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= nightStartHour || hour < nightEndHour
    }
}

extension MedTimeConsequence {
    /// When a dose logged at `time` is one whose effects the model runs past
    /// the hours most people sleep — and the hour they end. `nil` for anything
    /// else: a dose that clears before the night, a class the app may not talk
    /// about bedtime for, or a substance with no acute curve.
    ///
    /// The quick-log dock states this beside the interaction warnings. By the
    /// time a 6 PM stimulant is being logged, the useful fact is not that it
    /// will work — it is the hour it stops.
    static func nightEnd(
        substance: Substance?,
        route: RouteOfAdministration,
        productDuration: DurationProfile? = nil,
        at time: Date,
        calendar: Calendar = .current,
    ) -> Date? {
        guard let consequence = resolve(substance: substance, route: route, productDuration: productDuration),
              consequence.affectsSleep else { return nil }
        let minutesOfDay = calendar.component(.hour, from: time) * 60 + calendar.component(.minute, from: time)
        guard consequence.landsInNight(minutesOfDay: minutesOfDay, on: time, calendar: calendar) else { return nil }
        return consequence.clockTimes(minutesOfDay: minutesOfDay, on: time, calendar: calendar).effectsEnd
    }
}

/// "Modeled effects end ~6:35 AM" beside a dose that is still running.
///
/// The one fact a stimulant logged at 1 AM raises and the curve does not answer
/// on its own: the graph's own window usually ends before the tail does, and the
/// hour the effects run out is the hour that decides the night. Draws only for a
/// class the app may talk about bedtime for, and only when the end actually
/// lands in the night — a morning dose says nothing here.
struct DoseSleepClause: View {
    let effectsEnd: Date
    let affectsSleep: Bool

    var body: some View {
        if affectsSleep, MedTimeConsequence.isNight(effectsEnd) {
            Label {
                Text("Modeled effects end ~\(effectsEnd.formatted(date: .omitted, time: .shortened))")
            } icon: {
                Image(systemName: DosePhaseGlyph.sleep)
                    .accessibilityHidden(true)
            }
            .captionSecondary()
        }
    }
}

/// The line under one time row: what that time does.
///
/// Its own `View` so a keystroke in the amount field doesn't re-evaluate it, and
/// so the (pure) formatting stays testable apart from the form's draft state.
struct MedTimeConsequenceLine: View {
    let consequence: MedTimeConsequence
    let minutesOfDay: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Label {
                effectText
            } icon: {
                Image(systemName: "clock")
                    .accessibilityHidden(true)
            }
            if consequence.affectsSleep {
                Label {
                    sleepText
                } icon: {
                    Image(systemName: DosePhaseGlyph.sleep)
                        .foregroundStyle(landsInNight ? .orange : Theme.secondaryLabel)
                        .accessibilityHidden(true)
                }
            }
        }
        .captionSecondary()
        .padding(.top, Spacing.xxs)
    }

    private var times: (onset: Date, wearOff: Date, effectsEnd: Date) {
        consequence.clockTimes(minutesOfDay: minutesOfDay)
    }

    private var landsInNight: Bool {
        consequence.landsInNight(minutesOfDay: minutesOfDay)
    }

    @ViewBuilder
    private var effectText: some View {
        let moments = times
        if consequence.statesWearOff {
            Text("Estimated onset ~\(Self.clock(moments.onset)) · offset ~\(Self.clock(moments.wearOff))")
        } else {
            Text("Estimated onset ~\(Self.clock(moments.onset))")
        }
    }

    @ViewBuilder
    private var sleepText: some View {
        let end = Self.clock(times.effectsEnd)
        if landsInNight {
            Text("Modeled effects end ~\(end), after most bedtimes.")
        } else {
            Text("Modeled effects end ~\(end)")
        }
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
