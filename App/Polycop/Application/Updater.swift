// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import Observation
import os

/// Owns release check state, update staging, and swap-on-quit coordination.
@MainActor
@Observable
final class Updater {
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate(version: String)
        case updateAvailable(UpdateCheck.Release)
        case verifying
        case downloading(Double)
        case staging
        case readyToRestart(UpdateInstaller.StagedUpdate)
        case stagedInFinder(
            UpdateInstaller.StagedUpdate, reason: UpdateInstaller.CannotReplaceReason)
        case failed(String)
    }

    private(set) var availableRelease: UpdateCheck.Release?
    private(set) var asksToEnableAutomaticChecks = false
    private(set) var checksAutomatically: Bool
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
    @ObservationIgnored private var relaunchOnQuit = false
    @ObservationIgnored private var launchedSwapPID: Int32?
    @ObservationIgnored private var activeJob = 0

    init(
        defaults: UserDefaults = .standard,
        environment: Environment = .live,
        isHostingTests: Bool = PolycopApp.isHostingTests
    ) {
        self.defaults = defaults
        self.environment = environment
        self.isHostingTests = isHostingTests
        self.checksAutomatically = defaults.bool(forKey: UpdateSchedule.automaticKey)
    }

    var currentVersion: String { environment.currentVersion }

    var automaticChecksEnabled: Bool {
        get { checksAutomatically }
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
        checksAutomatically = allowed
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
        if !isInstalling, !isStagedReady, let release = availableRelease {
            phase = .updateAvailable(release)
        }
        isSheetPresented = true
    }

    func checkForUpdates(openMainWindow: (() -> Void)? = nil) {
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
        if case .readyToRestart(let staged) = phase {
            beginSwapAndTerminate(staged)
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

    func launchPendingInstallIfNeeded() {
        guard case .readyToRestart(let staged) = phase else { return }
        let shouldRelaunch = relaunchOnQuit
        let existingPID = launchedSwapPID
        launchedSwapPID = nil
        relaunchOnQuit = false
        phase = .idle
        if let existingPID, environment.isSwapRunning(existingPID) { return }
        do {
            try environment.verifyStaged(staged, currentVersion)
            _ = try environment.launchSwap(staged, shouldRelaunch)
        } catch {
            try? FileManager.default.removeItem(at: staged.stagingDirectory)
            Log.updates.error("the update swap did not run: \(error, privacy: .private)")
        }
    }

    func handleTerminationCancelled() {
        if let pid = launchedSwapPID {
            environment.cancelSwap(pid)
            launchedSwapPID = nil
        }
        relaunchOnQuit = false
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
        guard activeTask == nil, !isInstalling, !isStagedReady else { return }
        activeJob += 1
        let job = activeJob
        activeTask = Task {
            defer { if self.activeJob == job { self.activeTask = nil } }
            do {
                let release = try await environment.fetchLatest()
                guard self.activeJob == job,
                    UpdateCheck.isNewer(release.version, than: currentVersion),
                    release.version != defaults.string(forKey: UpdateSchedule.skippedKey)
                else { return }
                availableRelease = release
                isNoticeDismissed = false
                if !isInstalling, !isStagedReady, !isSheetPresented {
                    phase = .updateAvailable(release)
                }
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
        }
    }

    private func finishStaging(_ staged: UpdateInstaller.StagedUpdate) {
        switch environment.installability() {
        case .canReplace:
            phase = .readyToRestart(staged)
            isNoticeDismissed = false
            if isSheetPresented { beginSwapAndTerminate(staged) }
        case .cannotReplace(let reason):
            phase = .stagedInFinder(staged, reason: reason)
            environment.reveal(staged)
        }
    }

    private func beginSwapAndTerminate(_ staged: UpdateInstaller.StagedUpdate) {
        do {
            try environment.verifyStaged(staged, currentVersion)
        } catch {
            try? FileManager.default.removeItem(at: staged.stagingDirectory)
            Log.updates.error("the staged update failed verification: \(error, privacy: .private)")
            phase = .failed(error.localizedDescription)
            isSheetPresented = true
            return
        }
        do {
            launchedSwapPID = try environment.launchSwap(staged, true)
            relaunchOnQuit = true
            environment.requestTerminate()
        } catch {
            Log.updates.error("the update helper could not start: \(error, privacy: .private)")
            phase = .failed(error.localizedDescription)
            isSheetPresented = true
        }
    }

    private func clearStagedIfAny() {
        if let pid = launchedSwapPID {
            environment.cancelSwap(pid)
            launchedSwapPID = nil
        }
        switch phase {
        case .readyToRestart(let staged), .stagedInFinder(let staged, _):
            try? FileManager.default.removeItem(at: staged.stagingDirectory)
        default:
            break
        }
        relaunchOnQuit = false
    }

    #if DEBUG
        func showOptInForPreview() {
            asksToEnableAutomaticChecks = true
        }

        func showAvailableForPreview() {
            // A literal, so the URL is always valid.
            // swift-format-ignore: NeverForceUnwrap
            let page = URL(string: "https://github.com/miravassor/polycop/releases/tag/v0.5.0")!
            // A literal, so the URL is always valid.
            // swift-format-ignore: NeverForceUnwrap
            let dmg = URL(
                string:
                    "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg"
            )!
            let release = UpdateCheck.Release(
                tag: "v0.5.0",
                page: page,
                body: "### Added\n\n* Update Polycop from inside the app.",
                asset: UpdateCheck.Asset(
                    name: "Polycop-0.5.0.dmg", size: 12_000_000, sha256: nil, downloadURL: dmg,
                    checksumURL: nil))
            asksToEnableAutomaticChecks = false
            isNoticeDismissed = false
            availableRelease = release
            phase = .updateAvailable(release)
        }

        static func previewAvailable() -> Updater {
            let updater = Updater(defaults: MemoryDefaults(), isHostingTests: false)
            updater.showAvailableForPreview()
            return updater
        }
    #endif
}
