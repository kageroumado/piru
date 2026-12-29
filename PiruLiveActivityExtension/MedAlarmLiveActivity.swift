import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

/// A snoozed med alarm on the Lock Screen and in the Dynamic Island: what it
/// rings for, the time left, and Stop. AlarmKit starts and ends the activity
/// itself, and draws the ringing alert without this extension; it needs a
/// widget for the countdown, or it may drop the alarm.
struct MedAlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<MedAlarmMetadata>.self) { context in
            MedAlarmLockScreenView(attributes: context.attributes, state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "alarm.fill")
                        .font(.title2)
                        .foregroundStyle(context.attributes.tintColor)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    MedAlarmTitle(attributes: context.attributes)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    MedAlarmCountdown(state: context.state)
                        .font(.title2.weight(.semibold))
                        .frame(maxWidth: 76, alignment: .trailing)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    MedAlarmStopButton(alarmID: context.state.alarmID, tint: context.attributes.tintColor)
                }
            } compactLeading: {
                Image(systemName: "alarm.fill")
                    .foregroundStyle(context.attributes.tintColor)
            } compactTrailing: {
                MedAlarmCountdown(state: context.state)
                    .foregroundStyle(context.attributes.tintColor)
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "alarm.fill")
                    .foregroundStyle(context.attributes.tintColor)
            }
            .keylineTint(context.attributes.tintColor)
        }
    }
}

private struct MedAlarmLockScreenView: View {
    let attributes: AlarmAttributes<MedAlarmMetadata>
    let state: AlarmPresentationState

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                MedAlarmTitle(attributes: attributes)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "alarm.fill")
                        .foregroundStyle(attributes.tintColor)
                    MedAlarmCountdown(state: state)
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                    if case .countdown = state.mode {
                        Text("Snoozed")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
            Spacer(minLength: 0)
            MedAlarmStopButton(alarmID: state.alarmID, tint: attributes.tintColor)
                .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .activityBackgroundTint(.black)
        .activitySystemActionForegroundColor(.white)
    }
}

/// The alarm's title as it was written when the alarm was set, so it already
/// follows Hide Names and Hide Details.
private struct MedAlarmTitle: View {
    let attributes: AlarmAttributes<MedAlarmMetadata>

    var body: some View {
        Text(attributes.presentation.countdown?.title ?? attributes.presentation.alert.title)
            .font(.headline)
            .lineLimit(1)
    }
}

/// The time until the alarm rings again; nothing while it rings.
private struct MedAlarmCountdown: View {
    let state: AlarmPresentationState

    var body: some View {
        if case let .countdown(countdown) = state.mode {
            Text(timerInterval: min(.now, countdown.fireDate) ... countdown.fireDate, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct MedAlarmStopButton: View {
    let alarmID: Alarm.ID
    let tint: Color

    var body: some View {
        Button(intent: StopMedAlarmIntent(alarmID: alarmID.uuidString)) {
            Text("Stop Alarm")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 8)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(tint)
    }
}
