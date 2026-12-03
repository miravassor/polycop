// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
import os

@testable import Polycop

@MainActor
@Test func restartToUpdateShowsFailureWithoutQuittingWhenStagedBundleIsDamaged() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-damaged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-damaged"),
        version: "0.5.0")
    let shouldFailVerification = OSAllocatedUnfairLock(initialState: false)
    let terminated = OSAllocatedUnfairLock(initialState: false)
    let launched = OSAllocatedUnfairLock(initialState: false)

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.verifyStaged = { _, _ in
        if shouldFailVerification.withLock({ $0 }) {
            throw UpdateError.invalidSignature
        }
    }
    env.launchSwap = { _, _ in
        launched.withLock { $0 = true }
    }
    env.requestTerminate = { _ in terminated.withLock { $0 = true } }

    let updater = try await stagedReadyUpdater(env: env, staged: staged)

    shouldFailVerification.withLock { $0 = true }
    updater.startInstall()

    #expect(!terminated.withLock { $0 })
    #expect(!launched.withLock { $0 })
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .failed(UpdateError.invalidSignature.localizedDescription))

    updater.isSheetPresented = false
    #expect(updater.phase == .updateAvailable(release))
}

@MainActor
@Test func restartToUpdateShowsFailureWithoutQuittingWhenHelperCannotStart() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-helper-fail/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-helper-fail"),
        version: "0.5.0")
    let terminateCount = OSAllocatedUnfairLock(initialState: 0)

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.launchSwap = { _, _ in throw UpdateError.swapHelperFailed }
    env.requestTerminate = { _ in terminateCount.withLock { $0 += 1 } }

    let updater = try await stagedReadyUpdater(env: env, staged: staged)

    updater.startInstall()
    #expect(terminateCount.withLock { $0 } == 1)
    #expect(!updater.commitPendingInstallForTermination())
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .failed(UpdateError.swapHelperFailed.localizedDescription))
}

@MainActor
@Test func doubleClickingRestartToUpdateStartsAtMostOneHelper() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-double/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-double"),
        version: "0.5.0")
    let terminateCount = OSAllocatedUnfairLock(initialState: 0)
    let relaunches = OSAllocatedUnfairLock(initialState: [Bool]())

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.requestTerminate = { _ in terminateCount.withLock { $0 += 1 } }
    env.launchSwap = { _, relaunch in relaunches.withLock { $0.append(relaunch) } }

    let updater = try await stagedReadyUpdater(env: env, staged: staged)

    // Open sheet, click Restart to Update twice before sheet finishes dismissing.
    updater.openAvailableUpdate()
    #expect(updater.isSheetPresented)
    updater.startInstall()
    updater.startInstall()
    #expect(!updater.isSheetPresented)
    #expect(terminateCount.withLock { $0 } == 0)

    updater.sheetDidDismiss()
    updater.sheetDidDismiss()
    #expect(terminateCount.withLock { $0 } == 1)

    // Cancel and retry with rapid double click from banner/capsule (sheet closed).
    updater.handleTerminationCancelled()
    updater.startInstall()
    updater.startInstall()
    #expect(terminateCount.withLock { $0 } == 2)

    #expect(updater.commitPendingInstallForTermination())
    #expect(updater.commitPendingInstallForTermination())
    #expect(relaunches.withLock { $0 } == [true])
}

@MainActor
@Test func cancelledRestartLeavesNoRelaunchPendingOnLaterNormalQuit() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-cancel-relaunch/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-cancel-relaunch"),
        version: "0.5.0")
    let relaunches = OSAllocatedUnfairLock(initialState: [Bool]())

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.launchSwap = { _, relaunch in relaunches.withLock { $0.append(relaunch) } }

    let updater = try await stagedReadyUpdater(env: env, staged: staged)

    updater.startInstall()
    updater.handleTerminationCancelled()
    #expect(relaunches.withLock { $0 }.isEmpty)

    #expect(updater.commitPendingInstallForTermination())
    #expect(relaunches.withLock { $0 } == [false])
}

@MainActor
@Test func unreplaceableLocationOnRestartRevealsWithoutQuittingAndDoesNotBlockNormalQuit()
    async throws
{
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-readonly/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-readonly"),
        version: "0.5.0")
    let canReplace = OSAllocatedUnfairLock(initialState: true)
    let revealed = OSAllocatedUnfairLock(initialState: 0)
    let launched = OSAllocatedUnfairLock(initialState: 0)
    let terminateCount = OSAllocatedUnfairLock(initialState: 0)

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.installability = {
        canReplace.withLock { $0 } ? .canReplace : .cannotReplace(.noWritePermission)
    }
    env.reveal = { _ in revealed.withLock { $0 += 1 } }
    env.launchSwap = { _, _ in launched.withLock { $0 += 1 } }
    env.requestTerminate = { _ in terminateCount.withLock { $0 += 1 } }

    let preflight = try await stagedReadyUpdater(env: env, staged: staged)
    canReplace.withLock { $0 = false }
    preflight.startInstall()
    #expect(terminateCount.withLock { $0 } == 0)
    #expect(preflight.isSheetPresented)
    #expect(preflight.phase == .stagedInFinder(staged, reason: .noWritePermission))
    #expect(revealed.withLock { $0 } == 1)

    canReplace.withLock { $0 = true }
    let onCommit = try await stagedReadyUpdater(env: env, staged: staged)
    onCommit.startInstall()
    #expect(terminateCount.withLock { $0 } == 1)
    canReplace.withLock { $0 = false }
    #expect(!onCommit.commitPendingInstallForTermination())
    #expect(onCommit.isSheetPresented)
    #expect(onCommit.phase == .stagedInFinder(staged, reason: .noWritePermission))
    #expect(revealed.withLock { $0 } == 2)

    canReplace.withLock { $0 = true }
    let normalQuit = try await stagedReadyUpdater(env: env, staged: staged)
    canReplace.withLock { $0 = false }
    #expect(normalQuit.commitPendingInstallForTermination())
    #expect(normalQuit.phase == .idle)
    #expect(launched.withLock { $0 } == 0)
}

@MainActor
private func stagedReadyUpdater(
    env: Updater.Environment, staged: UpdateInstaller.StagedUpdate
) async throws -> Updater {
    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }
    updater.isSheetPresented = false
    updater.startInstall()
    try await waitUntil { updater.phase == .readyToRestart(staged) }
    return updater
}

@MainActor
@Test func checkForUpdatesOpensAndActivatesMainWindowEvenWhileStaged() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-open/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-open"),
        version: "0.5.0")
    let events = OSAllocatedUnfairLock(initialState: [String]())

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.activateApp = { events.withLock { $0.append("activate") } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates { events.withLock { $0.append("open") } }
    #expect(events.withLock { $0 } == ["open", "activate"])
    #expect(updater.isSheetPresented)
    try await waitUntil { updater.availableRelease == release }

    updater.isSheetPresented = false
    updater.startInstall()
    try await waitUntil { updater.phase == .readyToRestart(staged) }

    updater.checkForUpdates { events.withLock { $0.append("open") } }
    #expect(events.withLock { $0 } == ["open", "activate", "open", "activate"])
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .readyToRestart(staged))
}

@MainActor
@Test func quietCheckDoesNotOverwriteFailureShownInOpenSheet() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let newer = try sampleRelease(version: "0.6.0")
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)
    let fetchCount = OSAllocatedUnfairLock(initialState: 0)
    let secondStarted = AsyncStream<Void>.makeStream()
    let finishSecond = AsyncStream<Void>.makeStream()

    let env = makeTestEnvironment(
        fetchLatest: {
            let count = fetchCount.withLock {
                $0 += 1
                return $0
            }
            if count == 1 { return release }
            secondStarted.continuation.yield()
            for await _ in finishSecond.stream { break }
            return newer
        },
        checkAttestation: { _, _, _ in throw UpdateCheck.Failure.noAttestation }
    )
    let updater = Updater(defaults: defaults, environment: env, isHostingTests: false)

    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease == release }

    // Start an in-flight quiet check, then open the sheet before it finishes.
    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    updater.checkIfDueOnActivate()
    for await _ in secondStarted.stream { break }

    updater.openAvailableUpdate()
    finishSecond.continuation.yield()
    await turns(2)
    #expect(updater.availableRelease == release)

    updater.startInstall()
    let expectedFailure = Updater.Phase.failed(
        UpdateCheck.Failure.noAttestation.localizedDescription)
    try await waitUntil { updater.phase == expectedFailure }
    #expect(updater.isSheetPresented)

    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    updater.checkIfDueOnActivate()
    await turns(2)
    #expect(fetchCount.withLock { $0 } == 2)
    #expect(updater.phase == expectedFailure)
    #expect(updater.availableRelease == release)

    updater.isSheetPresented = false
    #expect(updater.phase == .updateAvailable(release))
}

@MainActor
@Test func installFailureAfterHidingSheetReopensSheetWithError() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let started = AsyncStream<Void>.makeStream()
    let failDownload = AsyncStream<Void>.makeStream()
    let env = makeTestEnvironment(
        fetchLatest: { release },
        download: { _, _ in
            started.continuation.yield()
            for await _ in failDownload.stream { break }
            throw UpdateError.checksumMismatch
        })
    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)

    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease == release }
    updater.startInstall()
    for await _ in started.stream { break }

    updater.isSheetPresented = false
    failDownload.continuation.yield()
    let expectedFailure = Updater.Phase.failed(UpdateError.checksumMismatch.localizedDescription)
    try await waitUntil { updater.phase == expectedFailure }

    #expect(updater.isSheetPresented)
    updater.openAvailableUpdate()
    #expect(updater.phase == expectedFailure)
}

@MainActor
@Test func openAvailableUpdateDoesNotOverwriteInteractiveCheckInProgress() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let secondStarted = AsyncStream<Void>.makeStream()
    let finishSecond = AsyncStream<Void>.makeStream()

    let env = makeTestEnvironment(fetchLatest: {
        let count = calls.withLock {
            $0 += 1
            return $0
        }
        if count == 1 { return release }
        secondStarted.continuation.yield()
        for await _ in finishSecond.stream { break }
        return release
    })
    let updater = Updater(defaults: defaults, environment: env, isHostingTests: false)

    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease == release }

    updater.checkForUpdates()
    for await _ in secondStarted.stream { break }
    updater.isSheetPresented = false

    updater.openAvailableUpdate()
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .checking)

    finishSecond.continuation.yield()
    try await waitUntil { updater.phase == .updateAvailable(release) }
}

@MainActor
@Test func quietCheckDoesNotMutateAvailableReleaseWhileOpenSheetShowsUpToDateOrFailure()
    async throws
{
    let current = try sampleRelease(version: "0.4.0")
    let newer = try sampleRelease(version: "0.5.0")
    let nextResponse = OSAllocatedUnfairLock<Result<UpdateCheck.Release, any Error>>(
        initialState: .success(current))
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)
    defaults.set(UpdateSchedule.nextCheck(after: .now), forKey: UpdateSchedule.nextCheckKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: {
            try nextResponse.withLock { try $0.get() }
        }),
        isHostingTests: false)
    updater.checkOnLaunch()

    // Open sheet on .upToDate with availableRelease == nil.
    updater.checkForUpdates()
    try await waitUntil { updater.phase == .upToDate(version: "0.4.0") }
    #expect(updater.availableRelease == nil)

    nextResponse.withLock { $0 = .success(newer) }
    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    updater.checkIfDueOnActivate()
    await turns(2)
    #expect(updater.availableRelease == nil)
    #expect(updater.phase == .upToDate(version: "0.4.0"))

    // Open sheet on .failed with availableRelease == nil.
    nextResponse.withLock { $0 = .failure(UpdateCheck.Failure.noRelease) }
    updater.checkForUpdates()
    let expectedFailure = Updater.Phase.failed(UpdateCheck.Failure.noRelease.localizedDescription)
    try await waitUntil { updater.phase == expectedFailure }
    #expect(updater.availableRelease == nil)

    nextResponse.withLock { $0 = .success(newer) }
    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    updater.checkIfDueOnActivate()
    await turns(2)
    #expect(updater.availableRelease == nil)
    #expect(updater.phase == expectedFailure)

    // Once the sheet closes, the due activation check runs normally.
    updater.isSheetPresented = false
    updater.checkIfDueOnActivate()
    try await waitUntil { updater.availableRelease == newer }
    #expect(updater.phase == .updateAvailable(newer))
}
