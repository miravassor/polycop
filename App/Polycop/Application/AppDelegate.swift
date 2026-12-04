// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Releases the engine before the process exits. A loaded context alive at
/// termination aborts inside the framework's static Metal teardown, which is a
/// crash a user would see on quitting after a transcription.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    var updater: Updater?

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

    func applicationDidBecomeActive(_ notification: Notification) {
        updater?.checkIfDueOnActivate()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Typing not handed over yet reaches the model before it is saved.
        TypingBuffer.flush()
        guard let model else {
            return updater?.commitPendingInstallForTermination() == false
                ? .terminateCancel : .terminateNow
        }
        model.rememberPlace(in: model.pane)
        guard !model.isShuttingDown else { return .terminateLater }
        // Recordings that only wait lose nothing by quitting: they stay queued.
        if model.running != nil || model.stage.isBusy, !confirmStoppingWork(model) {
            updater?.handleTerminationCancelled()
            return .terminateCancel
        }
        // Returning .terminateLater spins a nested modal run loop inside
        // NSApplication.terminate(_:) until reply(toApplicationShouldTerminate:)
        // runs. Because MainActor executes on the serial main dispatch queue,
        // terminate(nil) must not be called from a main queue block or a main
        // actor Task while this delegate answers .terminateLater, or that queue
        // stays held and deadlocks this Task before it can reply.
        Task { await finishTermination(of: model) }
        return .terminateLater
    }

    private func finishTermination(of model: AppModel) async {
        await model.shutDown()
        if await !model.retrySavingHistory(), !confirmLosingUnsavedHistory() {
            model.cancelTermination()
            updater?.handleTerminationCancelled()
            NSApp.reply(toApplicationShouldTerminate: false)
            return
        }
        if updater?.commitPendingInstallForTermination() == false {
            model.cancelTermination()
            NSApp.reply(toApplicationShouldTerminate: false)
            return
        }
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    private func confirmStoppingWork(_ model: AppModel) -> Bool {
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
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func confirmLosingUnsavedHistory() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Some changes could not be saved")
        alert.informativeText = String(
            localized:
                "Keep the app open to retry saving your history. Quitting now loses the changes that exist only in memory."
        )
        alert.addButton(withTitle: String(localized: "Keep App Open"))
        alert.addButton(withTitle: String(localized: "Quit Without Saving"))
        return alert.runModal() == .alertSecondButtonReturn
    }
}
