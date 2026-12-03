// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
import os

@testable import Polycop

@MainActor
@Test func automaticCheckShowsQuietNoticeWithoutOpeningSheet() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)

    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease != nil }

    #expect(updater.showsAvailableNotice)
    #expect(!updater.isSheetPresented)
    #expect(updater.availableRelease?.version == "0.5.0")
}

@MainActor
@Test func secondLaunchOffersAutomaticCheckNoticeAndChecksWhenAllowed() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(1, forKey: UpdateSchedule.launchesKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)

    updater.checkOnLaunch()
    #expect(updater.asksToEnableAutomaticChecks)
    #expect(!updater.isSheetPresented)

    updater.allowAutomaticChecks(true)
    #expect(!updater.asksToEnableAutomaticChecks)
    #expect(defaults.bool(forKey: UpdateSchedule.automaticKey))

    try await waitUntil { updater.availableRelease != nil }
    #expect(updater.showsAvailableNotice)
    #expect(!updater.isSheetPresented)
}

@MainActor
@Test func checkForUpdatesOpensSheetAndHandlesUpToDateAndFailure() async throws {
    let currentRelease = try sampleRelease(version: "0.4.0")
    let defaults = MemoryDefaults()
    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { currentRelease }),
        isHostingTests: false)

    updater.checkForUpdates()
    #expect(updater.isSheetPresented)
    try await waitUntil {
        if case .upToDate = updater.phase { true } else { false }
    }
    #expect(updater.phase == .upToDate(version: "0.4.0"))

    let failingUpdater = Updater(
        defaults: MemoryDefaults(),
        environment: makeTestEnvironment(fetchLatest: { throw UpdateCheck.Failure.noRelease }),
        isHostingTests: false)
    failingUpdater.checkForUpdates()
    try await waitUntil {
        if case .failed = failingUpdater.phase { true } else { false }
    }
    #expect(
        failingUpdater.phase
            == .failed(UpdateCheck.Failure.noRelease.localizedDescription))
}

@MainActor
@Test func installRefusesDownloadWhenAttestationFails() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let downloaded = OSAllocatedUnfairLock(initialState: false)
    let env = makeTestEnvironment(
        fetchLatest: { release },
        checkAttestation: { _, _, _ in throw UpdateCheck.Failure.noAttestation },
        download: { _, _ in
            downloaded.withLock { $0 = true }
            return URL(filePath: "/tmp/unused.dmg")
        })
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(defaults: defaults, environment: env, isHostingTests: false)
    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease != nil }

    updater.openAvailableUpdate()
    updater.startInstall()
    try await waitUntil {
        if case .failed = updater.phase { true } else { false }
    }

    #expect(!downloaded.withLock { $0 })
    #expect(updater.phase == .failed(UpdateCheck.Failure.noAttestation.localizedDescription))
}

@MainActor
@Test func installCanBeCancelledDuringDownload() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let started = AsyncStream<Void>.makeStream()
    let env = makeTestEnvironment(
        fetchLatest: { release },
        download: { _, _ in
            started.continuation.yield()
            try await Task.sleep(for: .seconds(60))
            return URL(filePath: "/tmp/unused.dmg")
        })
    let updater = Updater(
        defaults: MemoryDefaults(), environment: env, isHostingTests: false)

    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    for await _ in started.stream { break }
    #expect(updater.isInstalling)

    updater.cancelInstall()
    #expect(!updater.isInstalling)
    #expect(updater.phase == .updateAvailable(release))
}

@MainActor
@Test func cannotReplaceRevealsInFinderWithoutTerminating() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
    let revealed = OSAllocatedUnfairLock(initialState: false)
    let terminated = OSAllocatedUnfairLock(initialState: false)
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.installability = { .cannotReplace(.readOnlyVolume) }
    env.reveal = { _ in revealed.withLock { $0 = true } }
    env.requestTerminate = { terminated.withLock { $0 = true } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    try await waitUntil {
        if case .stagedInFinder = updater.phase { true } else { false }
    }

    #expect(updater.phase == .stagedInFinder(staged, reason: .readOnlyVolume))
    #expect(revealed.withLock { $0 })
    #expect(!terminated.withLock { $0 })
}

@MainActor
@Test func cancellingTerminationPreservesStagedUpdateUntilConfirmedQuit() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
    let terminateCount = OSAllocatedUnfairLock(initialState: 0)
    let relaunches = OSAllocatedUnfairLock(initialState: [Bool]())
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.requestTerminate = { terminateCount.withLock { $0 += 1 } }
    env.launchSwap = { _, relaunch in relaunches.withLock { $0.append(relaunch) } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    try await waitUntil { terminateCount.withLock { $0 } == 1 }
    #expect(updater.phase == .readyToRestart(staged))

    updater.handleTerminationCancelled()
    #expect(updater.phase == .readyToRestart(staged))

    updater.startInstall()
    #expect(terminateCount.withLock { $0 } == 2)
    updater.launchPendingInstallIfNeeded()
    #expect(relaunches.withLock { $0 } == [true])
}

@MainActor
@Test func stagedUpdateInstallsOnNormalQuitWithoutRelaunching() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
    let relaunches = OSAllocatedUnfairLock(initialState: [Bool]())
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.launchSwap = { _, relaunch in relaunches.withLock { $0.append(relaunch) } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    try await waitUntil {
        if case .readyToRestart = updater.phase { true } else { false }
    }
    updater.handleTerminationCancelled()

    updater.launchPendingInstallIfNeeded()
    #expect(relaunches.withLock { $0 } == [false])
}

@MainActor
@Test func stagedUpdateIsReverifiedBeforeSwapAndRefusedIfDamaged() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-bad/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-bad"),
        version: "0.5.0")
    let swapped = OSAllocatedUnfairLock(initialState: false)
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.verifyStaged = { _, _ in throw UpdateError.invalidSignature }
    env.launchSwap = { _, _ in swapped.withLock { $0 = true } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    try await waitUntil {
        if case .readyToRestart = updater.phase { true } else { false }
    }

    updater.launchPendingInstallIfNeeded()
    #expect(!swapped.withLock { $0 })
    #expect(updater.phase == .idle)
}

@MainActor
@Test func quietUpdateAfterUpToDateOrFailedCheckOffersInstallInSheet() async throws {
    let currentRelease = try sampleRelease(version: "0.4.0")
    let newerRelease = try sampleRelease(version: "0.5.0")
    let nextRelease = OSAllocatedUnfairLock(initialState: currentRelease)
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { nextRelease.withLock { $0 } }),
        isHostingTests: false)

    updater.checkForUpdates()
    try await waitUntil { updater.phase == .upToDate(version: "0.4.0") }
    updater.isSheetPresented = false

    nextRelease.withLock { $0 = newerRelease }
    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    updater.checkOnLaunch()
    updater.checkIfDueOnActivate()
    try await waitUntil { updater.availableRelease == newerRelease }

    updater.openAvailableUpdate()
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .updateAvailable(newerRelease))

    let shouldFail = OSAllocatedUnfairLock(initialState: true)
    let afterFailureUpdater = Updater(
        defaults: MemoryDefaults(),
        environment: makeTestEnvironment(fetchLatest: {
            if shouldFail.withLock({ $0 }) { throw UpdateCheck.Failure.noRelease }
            return newerRelease
        }),
        isHostingTests: false)
    afterFailureUpdater.checkForUpdates()
    try await waitUntil {
        if case .failed = afterFailureUpdater.phase { true } else { false }
    }
    afterFailureUpdater.isSheetPresented = false
    shouldFail.withLock { $0 = false }
    afterFailureUpdater.allowAutomaticChecks(true)
    try await waitUntil { afterFailureUpdater.availableRelease == newerRelease }

    afterFailureUpdater.openAvailableUpdate()
    #expect(afterFailureUpdater.phase == .updateAvailable(newerRelease))
}

@MainActor
@Test func skippedVersionIsNotOfferedAgainQuietly() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)
    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease != nil }

    updater.skipAvailableUpdate()
    #expect(defaults.string(forKey: UpdateSchedule.skippedKey) == "0.5.0")
    #expect(!updater.showsAvailableNotice)

    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    let relaunched = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)
    relaunched.checkOnLaunch()
    try await Task.sleep(for: .milliseconds(50))
    #expect(relaunched.availableRelease == nil)
    #expect(!relaunched.showsAvailableNotice)
}

private func sampleRelease(version: String) throws -> UpdateCheck.Release {
    let tag = "v\(version)"
    let page = try #require(
        URL(string: "https://github.com/miravassor/polycop/releases/tag/\(tag)"))
    let download = try #require(
        URL(
            string:
                "https://github.com/miravassor/polycop/releases/download/\(tag)/Polycop-\(version).dmg"
        ))
    return UpdateCheck.Release(
        tag: tag,
        page: page,
        body: "### Added\n\n* In-app update.",
        asset: UpdateCheck.Asset(
            name: "Polycop-\(version).dmg",
            size: 1024,
            sha256: String(repeating: "a", count: 64),
            downloadURL: download,
            checksumURL: nil))
}

private func makeTestEnvironment(
    fetchLatest: @escaping @Sendable () async throws -> UpdateCheck.Release,
    checkAttestation: @escaping @Sendable (String, String, String) async throws -> Void = {
        _, _, _ in
    },
    download:
        @escaping @Sendable (
            UpdateInstaller.DownloadRequest, @escaping @Sendable (Double) -> Void
        ) async throws -> URL = { _, _ in URL(filePath: "/tmp/test.dmg") },
    staged: UpdateInstaller.StagedUpdate = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
) -> Updater.Environment {
    Updater.Environment(
        fetchLatest: fetchLatest,
        resolveDigest: { $0.sha256 ?? String(repeating: "a", count: 64) },
        checkAttestation: checkAttestation,
        download: download,
        stageAndVerify: { _, _, _ in staged },
        verifyStaged: { _, _ in },
        installability: { .canReplace },
        launchSwap: { _, _ in },
        reveal: { _ in },
        openURL: { _ in },
        requestTerminate: {},
        currentVersion: "0.4.0")
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<100 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("condition was not met before timeout")
}
