// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import os

/// Owns release check state, update staging, and swap-on-quit coordination.
@MainActor
@Observable
final class Updater {
    private enum Restart {
        case afterSheetCloses
        case quitting
    }

    private(set) var availableRelease: UpdateCheck.Release?
    private(set) var asksToEnableAutomaticChecks = false
    private var automaticChecks: Bool
    var isSheetPresented = false {
        didSet {
            guard !isSheetPresented, !isInstalling, !isStagedReady else { return }
            switch phase {
            case .upToDate, .failed:
                phase = availableRelease.map(Phase.updateAvailable) ?? .idle
            default:
                break
            }
        }
    }
    private(set) var phase: Phase = .idle
    private(set) var isNoticeDismissed = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private let isHostingTests: Bool
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var hasCheckedAtLaunch = false
    @ObservationIgnored private var restart: Restart?
    @ObservationIgnored private var activeJob = 0

    init(
        defaults: UserDefaults = .standard,
        environment: Environment = .live,
        isHostingTests: Bool = PolycopApp.isHostingTests
    ) {
        self.defaults = defaults
        self.environment = environment
        self.isHostingTests = isHostingTests
        self.automaticChecks = defaults.bool(forKey: UpdateSchedule.automaticKey)
    }

    var currentVersion: String { environment.currentVersion }

    var checksAutomatically: Bool {
        get { automaticChecks }
        set { allowAutomaticChecks(newValue) }
    }

    var showsAvailableNotice: Bool {
        guard !asksToEnableAutomaticChecks, !isNoticeDismissed else { return false }
        if case .readyToRestart = phase { return true }
        return availableRelease != nil
    }

    var isInstalling: Bool {
        switch phase {
        case .verifying, .downloading, .staging: true
        default: false
        }
    }

    func checkOnLaunch() {
        guard !isHostingTests, !hasCheckedAtLaunch else { return }
        hasCheckedAtLaunch = true
        runScheduledCheck(atLaunch: true)
    }

    func checkIfDueOnActivate() {
        guard !isHostingTests, hasCheckedAtLaunch else { return }
        runScheduledCheck(atLaunch: false)
    }

    func allowAutomaticChecks(_ allowed: Bool) {
        automaticChecks = allowed
        defaults.set(allowed, forKey: UpdateSchedule.automaticKey)
        asksToEnableAutomaticChecks = false
        guard allowed else { return }
        defaults.set(UpdateSchedule.nextCheck(after: .now), forKey: UpdateSchedule.nextCheckKey)
        runQuietCheck()
    }

    func dismissNotice() {
        isNoticeDismissed = true
    }

    func openAvailableUpdate() {
        guard restart == nil else { return }
        if let release = availableRelease {
            switch phase {
            case .idle, .upToDate, .updateAvailable:
                phase = .updateAvailable(release)
            default:
                break
            }
        }
        isSheetPresented = true
    }

    func checkForUpdates(openMainWindow: (() -> Void)? = nil) {
        guard restart == nil else { return }
        openMainWindow?()
        environment.activateApp()
        isSheetPresented = true
        if isInstalling || isStagedReady { return }
        startInteractiveCheck()
    }

    func skipAvailableUpdate() {
        guard let release = availableRelease else { return }
        defaults.set(release.version, forKey: UpdateSchedule.skippedKey)
        availableRelease = nil
        isNoticeDismissed = true
        clearStagedIfAny()
        phase = .idle
        isSheetPresented = false
    }

    func startInstall() {
        guard restart == nil else { return }
        if case .readyToRestart(let staged) = phase {
            requestRestart(staged)
            return
        }
        guard let release = availableRelease, !isInstalling else { return }
        guard let asset = release.asset else {
            phase = .failed(UpdateError.missingDiskImage.localizedDescription)
            return
        }
        activeTask?.cancel()
        activeJob += 1
        let job = activeJob
        phase = .verifying
        activeTask = Task {
            await performInstall(release: release, asset: asset, job: job)
        }
    }

    func cancelInstall() {
        guard isInstalling else { return }
        activeTask?.cancel()
        activeTask = nil
        activeJob += 1
        if let release = availableRelease {
            phase = .updateAvailable(release)
        } else {
            phase = .idle
        }
    }

    func revealStagedUpdate() {
        guard case .stagedInFinder(let staged, _) = phase else { return }
        environment.reveal(staged)
    }

    func openReleasePage() {
        guard let release = availableRelease else { return }
        environment.openURL(release.page)
    }

    /// Completes a restart deferred until SwiftUI finishes dismissing the
    /// update sheet, whose modal window otherwise blocks `terminate(_:)`.
    func sheetDidDismiss() {
        guard restart == .afterSheetCloses else { return }
        guard case .readyToRestart = phase else {
            restart = nil
            return
        }
        restart = .quitting
        requestTermination()
    }

    /// Starts the swap helper once termination is committed in
    /// `AppDelegate.applicationShouldTerminate(_:)`. Returns `false` only when
    /// an explicit restart fails, so Polycop stays open and shows the error
    /// while normal quits never block on a broken staged update.
    func commitPendingInstallForTermination() -> Bool {
        guard case .readyToRestart(let staged) = phase else { return true }
        let isRestart = restart != nil
        restart = nil
        switch environment.commitSwap(staged, relaunch: isRestart) {
        case .started:
            phase = .idle
            return true
        case .notStarted(let blocker):
            guard isRestart else {
                if case .cannotReplace = blocker {
                    try? FileManager.default.removeItem(at: staged.stagingDirectory)
                    Log.updates.error(
                        "the staged update could not replace the running app on quit")
                }
                phase = .idle
                return true
            }
            presentSwapBlocker(blocker, staged: staged)
            return false
        }
    }

    func handleTerminationCancelled() {
        restart = nil
        if case .readyToRestart = phase {
            isNoticeDismissed = false
        }
    }
}

extension Updater {
    private var isStagedReady: Bool {
        switch phase {
        case .readyToRestart, .stagedInFinder: true
        default: false
        }
    }

    private func runScheduledCheck(atLaunch: Bool) {
        if !atLaunch, isSheetPresented { return }
        switch UpdateSchedule.takeScheduledCheck(atLaunch: atLaunch, defaults: defaults) {
        case .wait:
            return
        case .ask:
            asksToEnableAutomaticChecks = true
        case .check:
            runQuietCheck()
        }
    }

    private func runQuietCheck() {
        guard activeTask == nil, !isInstalling, !isStagedReady, !isSheetPresented else { return }
        activeJob += 1
        let job = activeJob
        activeTask = Task {
            defer { if self.activeJob == job { self.activeTask = nil } }
            do {
                let release = try await environment.fetchLatest()
                guard self.activeJob == job,
                    !isInstalling, !isStagedReady, !isSheetPresented,
                    UpdateCheck.isNewer(release.version, than: currentVersion),
                    release.version != defaults.string(forKey: UpdateSchedule.skippedKey)
                else { return }
                availableRelease = release
                isNoticeDismissed = false
                phase = .updateAvailable(release)
            } catch UpdateCheck.Failure.unavailable(let code) where code == 403 || code == 429 {
                Log.updates.info(
                    "the automatic update check was refused (\(code, privacy: .public))")
                defaults.set(
                    UpdateSchedule.nextCheck(afterRefusalAt: .now),
                    forKey: UpdateSchedule.nextCheckKey)
            } catch {
                Log.updates.info("the automatic update check failed: \(error, privacy: .private)")
            }
        }
    }

    private func startInteractiveCheck() {
        activeTask?.cancel()
        activeJob += 1
        let job = activeJob
        phase = .checking
        activeTask = Task {
            defer { if self.activeJob == job { self.activeTask = nil } }
            do {
                let release = try await environment.fetchLatest()
                guard self.activeJob == job else { return }
                defaults.set(
                    UpdateSchedule.nextCheck(after: .now), forKey: UpdateSchedule.nextCheckKey)
                if UpdateCheck.isNewer(release.version, than: currentVersion) {
                    availableRelease = release
                    isNoticeDismissed = false
                    phase = .updateAvailable(release)
                } else {
                    availableRelease = nil
                    phase = .upToDate(version: currentVersion)
                }
            } catch is CancellationError {
            } catch {
                guard self.activeJob == job else { return }
                Log.updates.error("the update check failed: \(error, privacy: .private)")
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func performInstall(release: UpdateCheck.Release, asset: UpdateCheck.Asset, job: Int)
        async
    {
        defer { if self.activeJob == job { self.activeTask = nil } }
        do {
            let staged = try await environment.downloadAndStage(
                release: release, asset: asset
            ) { [weak self] progress in
                guard let self, self.activeJob == job else { return }
                switch progress {
                case .downloadStarted:
                    self.phase = .downloading(0)
                case .downloadProgress(let fraction):
                    if case .downloading = self.phase {
                        self.phase = .downloading(fraction)
                    }
                case .staging:
                    self.phase = .staging
                }
            }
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

    private func requestRestart(_ staged: UpdateInstaller.StagedUpdate) {
        switch environment.preflightRestart(staged) {
        case nil:
            if isSheetPresented {
                restart = .afterSheetCloses
                isSheetPresented = false
            } else {
                restart = .quitting
                requestTermination()
            }
        case let blocker?:
            presentSwapBlocker(blocker, staged: staged)
        }
    }

    private func presentSwapBlocker(_ blocker: SwapBlocker, staged: UpdateInstaller.StagedUpdate) {
        switch blocker {
        case .cannotReplace(let reason):
            phase = .stagedInFinder(staged, reason: reason)
            environment.reveal(staged)
        case .failed(let message):
            phase = .failed(message)
        }
        isSheetPresented = true
    }

    private func clearStagedIfAny() {
        switch phase {
        case .readyToRestart(let staged), .stagedInFinder(let staged, _):
            try? FileManager.default.removeItem(at: staged.stagingDirectory)
        default:
            break
        }
        restart = nil
    }

    private func requestTermination() {
        environment.requestTerminate { [weak self] in
            self?.handleTerminationCancelled()
        }
    }

    #if DEBUG
        func showOptInForPreview() {
            asksToEnableAutomaticChecks = true
        }

        func showAvailableForPreview() {
            let release = Self.previewRelease()
            asksToEnableAutomaticChecks = false
            isNoticeDismissed = false
            availableRelease = release
            phase = .updateAvailable(release)
        }
    #endif
}
