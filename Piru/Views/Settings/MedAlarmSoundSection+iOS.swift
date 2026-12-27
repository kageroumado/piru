import AVFoundation
import SwiftData
import SwiftUI

/// The Notifications row that opens the med alarm's sound picker.
struct MedAlarmSoundSection: View {
    @AppStorage(MedAlarmSound.storageKey) private var soundID = MedAlarmSound.system.rawValue

    var body: some View {
        Section {
            NavigationLink {
                MedAlarmSoundPicker()
            } label: {
                CaptionedRowLabel(
                    title: "Alarm Sound",
                    systemImage: "alarm",
                    caption: Text("For meds with Alarm turned on."),
                    detail: Text((MedAlarmSound(rawValue: soundID) ?? .system).title),
                )
            }
            .accessibilityIdentifier("notifications.alarmSound")
        }
    }
}

/// One row per sound; a tap chooses it, plays it, and sets every med alarm
/// again so the next one rings with it.
private struct MedAlarmSoundPicker: View {
    @AppStorage(MedAlarmSound.storageKey) private var soundID = MedAlarmSound.system.rawValue
    @Environment(\.modelContext) private var modelContext
    @State private var preview = MedAlarmSoundPreview()

    var body: some View {
        List {
            Section {
                ForEach(MedAlarmSound.allCases) { sound in
                    MedAlarmSoundRow(sound: sound, isSelected: sound.rawValue == soundID) {
                        soundID = sound.rawValue
                        preview.play(sound)
                        DoseNotificationManager.syncMedReminders(in: modelContext)
                    }
                }
            } footer: {
                Text("Tap a sound to hear it. Default is the iPhone’s own alarm sound, which only plays when an alarm rings.")
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Alarm Sound")
        .inlineNavigationTitle()
        .onDisappear { preview.stop() }
    }
}

private struct MedAlarmSoundRow: View {
    let sound: MedAlarmSound
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack {
                Text(sound.title)
                    .foregroundStyle(Color.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("alarmSound.\(sound.rawValue)")
    }
}

/// Plays a bundled alarm sound once, over whatever else is playing and with
/// the ringer switch off, as the alarm itself would be heard.
@MainActor
private final class MedAlarmSoundPreview {
    private var player: AVAudioPlayer?

    func play(_ sound: MedAlarmSound) {
        stop()
        guard let fileName = sound.fileName,
              let url = Bundle.main.url(forResource: fileName, withExtension: nil)
        else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
