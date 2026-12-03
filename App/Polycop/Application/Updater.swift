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
    var isSheetPresented = false
    private(set) var phase: Phase = .idle
    private(set) var isNoticeDismissed = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private let isHostingTests: Bool
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var hasCheckedAtLaunch = false
    @ObservationIgnored private var relaunchOnQuit = false
    @ObservationIgnored private var activeJob = 0

    init(
        defaults: UserDefaults = .standard,
        environment: Environment = .live,
        isHostingTests: Bool = PolycopApp.isHostingTests
    ) {
        self.defaults = defaults
        self.environment = environment
        self.isHostingTests = isHostingTests
    }

    var currentVersion: String { environment.currentVersion }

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
        guard !isHostingTests else { return }
        hasCheckedAtLaunch = true
        runScheduledCheck(atLaunch: true)
    }

    func checkIfDueOnActivate() {
        guard !isHostingTests, hasCheckedAtLaunch else { return }
        runScheduledCheck(atLaunch: false)
    }

    func allowAutomaticChecks(_ allowed: Bool) {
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
        if case .idle = phase, let release = availableRelease {
            phase = .updateAvailable(release)
        }
        isSheetPresented = true
    }

    func checkForUpdates() {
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
        if case .readyToRestart = phase {
            relaunchOnQuit = true
            environment.requestTerminate()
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
        relaunchOnQuit = false
        phase = .idle
        do {
            try environment.verifyStaged(staged, currentVersion)
            try environment.launchSwap(staged, shouldRelaunch)
        } catch {
            try? FileManager.default.removeItem(at: staged.stagingDirectory)
            Log.updates.error("the update swap did not run: \(error, privacy: .private)")
        }
    }

    func handleTerminationCancelled() {
        relaunchOnQuit = false
        if case .readyToRestart = phase {
            isNoticeDismissed = false
        }
    }
}

extension Updater {
    struct Environment: Sendable {
        var fetchLatest: @Sendable () async throws -> UpdateCheck.Release
        var resolveDigest: @Sendable (UpdateCheck.Asset) async throws -> String
        var checkAttestation:
            @Sendable (_ digest: String, _ tag: String, _ assetName: String) async throws -> Void
        var download:
            @Sendable (
                _ request: UpdateInstaller.DownloadRequest,
                _ onProgress: @escaping @Sendable (Double) -> Void
            ) async throws -> URL
        var stageAndVerify:
            @Sendable (
                _ dmg: URL,
                _ expectedVersion: String,
                _ currentVersion: String
            ) async throws -> UpdateInstaller.StagedUpdate
        var verifyStaged:
            @Sendable (_ staged: UpdateInstaller.StagedUpdate, _ currentVersion: String) throws ->
                Void
        var installability: @Sendable () -> UpdateInstaller.Installability
        var launchSwap: @Sendable (UpdateInstaller.StagedUpdate, _ relaunch: Bool) throws -> Void
        var reveal: @MainActor @Sendable (UpdateInstaller.StagedUpdate) -> Void
        var openURL: @MainActor @Sendable (URL) -> Void
        var requestTerminate: @MainActor @Sendable () -> Void
        var currentVersion: String

        static let live = Environment(
            fetchLatest: { try await UpdateCheck.latest() },
            resolveDigest: { try await UpdateCheck.resolveDigest(for: $0) },
            checkAttestation: { digest, tag, name in
                try await UpdateCheck.checkAttestation(
                    forDigest: digest, tag: tag, assetName: name)
            },
            download: { request, progress in
                try await UpdateInstaller.download(request, onProgress: progress)
            },
            stageAndVerify: { dmg, expectedVersion, currentVersion in
                try await UpdateInstaller.stageAndVerify(
                    dmg: dmg,
                    expectation: UpdateInstaller.BundleExpectation(
                        currentVersion: currentVersion, expectedVersion: expectedVersion))
            },
            verifyStaged: { staged, currentVersion in
                try UpdateInstaller.verifyStaged(
                    staged,
                    expectation: UpdateInstaller.BundleExpectation(
                        currentVersion: currentVersion, expectedVersion: staged.version))
            },
            installability: { UpdateInstaller.installability() },
            launchSwap: { staged, relaunch in
                try UpdateInstaller.launchSwapHelper(
                    plan: UpdateInstaller.SwapPlan(staged: staged, relaunch: relaunch))
            },
            reveal: { UpdateInstaller.reveal($0) },
            openURL: { NSWorkspace.shared.open($0) },
            requestTerminate: { NSApplication.shared.terminate(nil) },
            currentVersion: Bundle.main.shortVersion ?? "0")
    }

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
                if case .idle = phase { phase = .updateAvailable(release) }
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
            if isSheetPresented {
                relaunchOnQuit = true
                environment.requestTerminate()
            }
        case .cannotReplace(let reason):
            phase = .stagedInFinder(staged, reason: reason)
            environment.reveal(staged)
        }
    }

    private func clearStagedIfAny() {
        switch phase {
        case .readyToRestart(let staged), .stagedInFinder(let staged, _):
            try? FileManager.default.removeItem(at: staged.stagingDirectory)
        default:
            break
        }
        relaunchOnQuit = false
    }

    static func previewAvailable() -> Updater {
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
        let updater = Updater(defaults: MemoryDefaults(), isHostingTests: false)
        updater.availableRelease = release
        updater.phase = .updateAvailable(release)
        return updater
    }
}
