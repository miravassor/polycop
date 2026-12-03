// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

extension Updater {
    /// Completes a restart deferred until SwiftUI finishes dismissing the
    /// update sheet, whose modal window otherwise blocks `terminate(_:)`.
    func sheetDidDismiss() {
        guard pendingTerminationAfterDismiss else { return }
        pendingTerminationAfterDismiss = false
        guard case .readyToRestart = phase else {
            isAwaitingTermination = false
            relaunchOnQuit = false
            return
        }
        requestTermination()
    }

    /// Starts the swap helper once termination is committed in
    /// `AppDelegate.applicationShouldTerminate(_:)`. Returns `false` only when
    /// an explicit restart fails, so Polycop stays open and shows the error
    /// while normal quits never block on a broken staged update.
    func commitPendingInstallForTermination() -> Bool {
        guard case .readyToRestart(let staged) = phase else { return true }
        let shouldRelaunch = relaunchOnQuit
        relaunchOnQuit = false
        isAwaitingTermination = false
        pendingTerminationAfterDismiss = false
        switch validateStagedForSwap(staged) {
        case .ready:
            do {
                try environment.launchSwap(staged, shouldRelaunch)
                phase = .idle
                return true
            } catch {
                return finishCommitFailure(
                    error, staged: staged, shouldRelaunch: shouldRelaunch,
                    logMessage: "the update swap did not run")
            }
        case .cannotReplace(let reason):
            return finishCannotReplaceOnQuit(staged, reason: reason, shouldRelaunch: shouldRelaunch)
        case .invalid(let error):
            return finishCommitFailure(
                error, staged: staged, shouldRelaunch: shouldRelaunch,
                logMessage: "the staged update failed verification")
        }
    }

    func handleTerminationCancelled() {
        isAwaitingTermination = false
        pendingTerminationAfterDismiss = false
        relaunchOnQuit = false
        if case .readyToRestart = phase {
            isNoticeDismissed = false
        }
    }

    func performInstall(release: UpdateCheck.Release, asset: UpdateCheck.Asset, job: Int) async {
        defer { if self.activeJob == job { self.activeTask = nil } }
        do {
            let digest = try await environment.resolveDigest(asset)
            try await environment.checkAttestation(digest, release.tag, asset.name)
            guard self.activeJob == job else { return }

            phase = .downloading(0)
            let request = UpdateInstaller.DownloadRequest(
                url: asset.downloadURL, expectedSize: asset.size, expectedSHA256: digest)
            let dmg = try await environment.download(request) { [weak self] progress in
                Task { @MainActor in
                    guard let self, self.activeJob == job, case .downloading = self.phase else {
                        return
                    }
                    self.phase = .downloading(progress)
                }
            }
            guard self.activeJob == job else {
                try? FileManager.default.removeItem(at: dmg)
                return
            }

            phase = .staging
            let staged = try await environment.stageAndVerify(dmg, release.version, currentVersion)
            guard self.activeJob == job else {
                try? FileManager.default.removeItem(at: staged.stagingDirectory)
                return
            }
            finishStaging(staged)
        } catch is CancellationError {
        } catch {
            guard self.activeJob == job else { return }
            Log.updates.error("the update installation failed: \(error, privacy: .private)")
            phase = .failed(error.localizedDescription)
            isSheetPresented = true
        }
    }

    func requestRestart(_ staged: UpdateInstaller.StagedUpdate) {
        switch validateStagedForSwap(staged) {
        case .ready:
            relaunchOnQuit = true
            isAwaitingTermination = true
            if isSheetPresented {
                pendingTerminationAfterDismiss = true
                isSheetPresented = false
            } else {
                requestTermination()
            }
        case .cannotReplace(let reason):
            phase = .stagedInFinder(staged, reason: reason)
            environment.reveal(staged)
            isSheetPresented = true
        case .invalid(let error):
            _ = finishCommitFailure(
                error, staged: staged, shouldRelaunch: true,
                logMessage: "the staged update failed verification")
        }
    }

    func clearStagedIfAny() {
        switch phase {
        case .readyToRestart(let staged), .stagedInFinder(let staged, _):
            try? FileManager.default.removeItem(at: staged.stagingDirectory)
        default:
            break
        }
        relaunchOnQuit = false
        isAwaitingTermination = false
        pendingTerminationAfterDismiss = false
    }

    private enum SwapReadiness {
        case ready
        case cannotReplace(UpdateInstaller.CannotReplaceReason)
        case invalid(any Error)
    }

    private func finishStaging(_ staged: UpdateInstaller.StagedUpdate) {
        switch environment.installability() {
        case .canReplace:
            phase = .readyToRestart(staged)
            isNoticeDismissed = false
            if isSheetPresented { requestRestart(staged) }
        case .cannotReplace(let reason):
            phase = .stagedInFinder(staged, reason: reason)
            environment.reveal(staged)
        }
    }

    private func validateStagedForSwap(_ staged: UpdateInstaller.StagedUpdate) -> SwapReadiness {
        do {
            try environment.verifyStaged(staged, currentVersion)
        } catch {
            return .invalid(error)
        }
        if case .cannotReplace(let reason) = environment.installability() {
            return .cannotReplace(reason)
        }
        return .ready
    }

    private func requestTermination() {
        environment.requestTerminate { [weak self] in
            self?.handleTerminationCancelled()
        }
    }

    private func finishCannotReplaceOnQuit(
        _ staged: UpdateInstaller.StagedUpdate,
        reason: UpdateInstaller.CannotReplaceReason,
        shouldRelaunch: Bool
    ) -> Bool {
        if shouldRelaunch {
            phase = .stagedInFinder(staged, reason: reason)
            environment.reveal(staged)
            isSheetPresented = true
            return false
        }
        try? FileManager.default.removeItem(at: staged.stagingDirectory)
        Log.updates.error("the staged update could not replace the running app on quit")
        phase = .idle
        return true
    }

    private func finishCommitFailure(
        _ error: any Error,
        staged: UpdateInstaller.StagedUpdate,
        shouldRelaunch: Bool,
        logMessage: String
    ) -> Bool {
        try? FileManager.default.removeItem(at: staged.stagingDirectory)
        Log.updates.error("\(logMessage, privacy: .public): \(error, privacy: .private)")
        if shouldRelaunch {
            phase = .failed(error.localizedDescription)
            isSheetPresented = true
            return false
        }
        phase = .idle
        return true
    }
}
