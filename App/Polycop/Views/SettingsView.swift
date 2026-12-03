// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Preferences that are not part of a recording's settings: they apply at once
/// rather than with the recordings added next.
struct SettingsView: View {
    @Bindable var model: AppModel
    let updater: Updater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section("Polycop") {
                LabeledContent("Version") {
                    Text(Bundle.main.shortVersion ?? "Unknown")
                        .textSelection(.enabled)
                }
                LabeledContent("Build") {
                    Text(
                        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
                            ?? "Unknown"
                    )
                    .textSelection(.enabled)
                }
            }
            Section("Playback") {
                PlaybackSettings()
            }
            Section("Word Export") {
                WordExportSettings()
            }
            Section("Updates") {
                UpdateSettings(updater: updater)
            }
            Section("Keyboard") {
                Button("Keyboard Shortcuts…") { openWindow(id: "shortcuts") }
            }
            Toggle(isOn: $model.keepAwake) {
                Text("Keep the Mac awake while working")
                Text(
                    "Prevents idle sleep while a transcription runs. Closing the lid still puts your Mac to sleep."
                )
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}

/// The automatic update check, off until the user allows it.
private struct UpdateSettings: View {
    @Bindable var updater: Updater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Toggle(isOn: $updater.automaticChecksEnabled) {
            Text("Check for updates automatically")
            Text("Asks GitHub once a day whether a newer version is out.")
        }
        Button("Check Now") { updater.checkForUpdates { openWindow(id: "main") } }
    }
}

/// The font of Word exports, for a course that asks for one.
private struct WordExportSettings: View {
    @AppStorage(WordDocument.fontKey) private var font = WordDocument.defaultFont
    @AppStorage(WordDocument.sizeKey) private var size = WordDocument.defaultSize

    var body: some View {
        Picker("Font", selection: $font) {
            ForEach(WordDocument.fonts, id: \.self) { Text($0).tag($0) }
        }
        Picker("Size", selection: $size) {
            ForEach(WordDocument.sizes, id: \.self) { Text("\($0.formatted()) pt").tag($0) }
        }
    }
}

#Preview {
    Form { WordExportSettings() }.formStyle(.grouped).frame(width: 420)
}

/// How playback helps correcting: a step back on resume, a pause while typing
/// and a resume once typing stops. Following is chosen in the Text and
/// Playback menus.
private struct PlaybackSettings: View {
    @AppStorage(Player.resumeRewindKey) private var resumeRewind = Player.defaultResumeRewind
    @AppStorage(Player.pausesWhileTypingKey) private var pausesWhileTyping = true
    @AppStorage(Player.resumeAfterTypingKey) private var resumeAfterTyping =
        Player.defaultResumeAfterTyping

    var body: some View {
        Picker("Step back on resume", selection: $resumeRewind) {
            Text("None").tag(0.0)
            ForEach([0.5, 1, 1.5, 2, 3, 5], id: \.self) { seconds in
                Text("\(seconds.formatted()) s").tag(seconds)
            }
        }
        Toggle(isOn: $pausesWhileTyping) {
            Text("Pause while typing a correction")
            Text("Playback stops at the first key pressed in the transcript.")
        }
        Picker("Resume after typing stops", selection: $resumeAfterTyping) {
            Text("Never").tag(0.0)
            ForEach([1, 1.5, 2, 3, 5], id: \.self) { seconds in
                Text("\(seconds.formatted()) s").tag(seconds)
            }
        }
        .disabled(!pausesWhileTyping)
    }
}
