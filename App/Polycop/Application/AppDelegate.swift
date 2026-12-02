// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Releases the engine before the process exits. A loaded context alive at
/// termination aborts inside the framework's static Metal teardown, which is a
/// crash a user would see on quitting after a transcription.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if PolycopApp.isSecondCopy { handOver() }
    }

    /// Brings the copy that has the library forward and quits, as the system
    /// does when an app already open is launched again. Nothing is said: the
    /// open copy coming forward is the answer.
    private func handOver() {
        let current = NSRunningApplication.current
        if let open = PolycopApp.otherCopies.first {
            // Cooperative activation: this copy gives way, then asks for the
            // open one to come forward.
            NSApp.yieldActivation(to: open)
            open.activate(from: current, options: [])
        }
        NSApp.terminate(nil)
    }

    /// Whether the check after launch has run, before which coming forward
    /// checks nothing.
    private var hasCheckedAtLaunch = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Late enough that the window is on screen before any question.
        Task {
            try? await Task.sleep(for: .seconds(5))
            UpdatePrompt.checkAutomaticallyIfDue(atLaunch: true)
            hasCheckedAtLaunch = true
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard hasCheckedAtLaunch else { return }
        UpdatePrompt.checkAutomaticallyIfDue(atLaunch: false)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Typing not handed over yet reaches the model before it is saved.
        TypingBuffer.flush()
        guard let model else { return .terminateNow }
        model.rememberPlace(in: model.pane)
        guard !model.isShuttingDown else { return .terminateLater }
        // Recordings that only wait lose nothing by quitting: they stay queued.
        if model.running != nil || model.stage.isBusy {
            let alert = NSAlert()
            alert.messageText = String(localized: "Stop the work in progress?")
            alert.informativeText =
                model.downloadingModel != nil
                ? String(
                    localized:
                        "Quitting stops the model download, which continues where it stopped at the next Download. Recordings waiting stay in the queue for the next Start."
                )
                : String(
                    localized:
                        "Quitting stops the recording being transcribed, which stays in the list to transcribe again. Recordings waiting stay in the queue for the next Start."
                )
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.addButton(withTitle: String(localized: "Quit Anyway"))
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        Task {
            await model.shutDown()
            if await !model.retrySavingHistory() {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = String(localized: "Some changes could not be saved")
                alert.informativeText = String(
                    localized:
                        "Keep the app open to retry saving your history. Quitting now loses the changes that exist only in memory."
                )
                alert.addButton(withTitle: String(localized: "Keep App Open"))
                alert.addButton(withTitle: String(localized: "Quit Without Saving"))
                guard alert.runModal() == .alertSecondButtonReturn else {
                    model.cancelTermination()
                    NSApp.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
