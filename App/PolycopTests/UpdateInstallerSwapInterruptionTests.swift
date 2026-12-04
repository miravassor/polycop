// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import Testing

@testable import Polycop

@Test(arguments: [1, 2, 3, 4])
func stoppingSwapHelperAtAnyStepLeavesUsablePolycopInPlace(step: Int) async throws {
    let fixture = try await SwapFixture.make()
    defer { fixture.cleanup() }
    let env = try fixture.makeMoveShimEnvironment(mode: "kill", targetStep: step)

    let pid = try UpdateInstaller.launchSwapHelper(
        plan: fixture.plan, environment: env)
    await waitForChildExit(pid)

    let apps = visiblePolycopBundles(in: fixture.appsDir)
    #expect(!apps.isEmpty, "stopped at step \(step) left no Polycop bundle in Applications")
    switch step {
    case 1, 2:
        #expect(apps.contains { $0.name == "Polycop.app" && $0.version == "0.4.0" })
    case 3:
        #expect(apps.contains { $0.name == "Polycop 0.4.0.app" && $0.version == "0.4.0" })
    case 4:
        #expect(apps.contains { $0.name == "Polycop.app" && $0.version == "0.5.0" })
    default:
        Issue.record("unexpected step \(step)")
    }
}

@Test(arguments: [1, 2, 3])
func failingMoveAtAnyStepRollsBackToOriginalPolycop(step: Int) async throws {
    let fixture = try await SwapFixture.make()
    defer { fixture.cleanup() }
    let env = try fixture.makeMoveShimEnvironment(mode: "fail", targetStep: step)

    let pid = try UpdateInstaller.launchSwapHelper(
        plan: fixture.plan, environment: env)
    await waitForChildExit(pid)

    let apps = visiblePolycopBundles(in: fixture.appsDir)
    #expect(apps.map(\.name) == ["Polycop.app"])
    #expect(apps.map(\.version) == ["0.4.0"])
    let allEntries = try FileManager.default.contentsOfDirectory(
        atPath: fixture.appsDir.path(percentEncoded: false))
    #expect(allEntries == ["Polycop.app"])
}

@Test func failingFirstMoveCleansUpPartialSiblingAndKeepsOriginalPolycop() async throws {
    let fixture = try await SwapFixture.make()
    defer { fixture.cleanup() }
    let env = try fixture.makeMoveShimEnvironment(mode: "partial-fail", targetStep: 1)

    let pid = try UpdateInstaller.launchSwapHelper(
        plan: fixture.plan, environment: env)
    await waitForChildExit(pid)

    let apps = visiblePolycopBundles(in: fixture.appsDir)
    #expect(apps.map(\.name) == ["Polycop.app"])
    #expect(apps.map(\.version) == ["0.4.0"])
    let allEntries = try FileManager.default.contentsOfDirectory(
        atPath: fixture.appsDir.path(percentEncoded: false))
    #expect(allEntries == ["Polycop.app"])
}

@Test func swapHelperIgnoresTermAndHupSignalsAndFinishesSwap() async throws {
    let fixture = try await SwapFixture.make()
    defer { fixture.cleanup() }
    let env = try fixture.makeMoveShimEnvironment(mode: "signal", targetStep: 4)

    let pid = try UpdateInstaller.launchSwapHelper(
        plan: fixture.plan, environment: env)
    await waitForChildExit(pid)

    let apps = visiblePolycopBundles(in: fixture.appsDir)
    #expect(apps.map(\.name) == ["Polycop.app"])
    #expect(apps.map(\.version) == ["0.5.0"])
    let trashed = try FileManager.default.contentsOfDirectory(
        atPath: fixture.trashDir.path(percentEncoded: false))
    #expect(trashed.count == 1)
    #expect(trashed[0].hasPrefix("Polycop 0.4.0.app-"))
    #expect(!FileManager.default.fileExists(atPath: fixture.stagingDir.path(percentEncoded: false)))
}

@Test func failingSwapStepLogsStepAndReasonToUnifiedLog() async throws {
    let token = "polycop-swap-log-\(UUID().uuidString)"
    let expectedSteps: [(step: Int, name: String)] = [
        (1, "stage-to-sibling"),
        (2, "target-to-backup"),
        (3, "sibling-to-target"),
    ]
    for entry in expectedSteps {
        let fixture = try await SwapFixture.make()
        defer { fixture.cleanup() }
        let env = try fixture.makeMoveShimEnvironment(
            mode: "fail-log", targetStep: entry.step, message: token)
        let pid = try UpdateInstaller.launchSwapHelper(plan: fixture.plan, environment: env)
        await waitForChildExit(pid)
    }

    let messages = try await readSwapHelperUnifiedLogMessages(
        containing: token, expectedCount: expectedSteps.count)
    #expect(messages.count == expectedSteps.count)
    for entry in expectedSteps {
        let matching = messages.filter { $0.contains(entry.name) }
        #expect(matching.count == 1)
        if let line = matching.first {
            #expect(line.hasPrefix("\(UpdateInstaller.swapHelperLogTag): "))
            #expect(line.contains("exit 1"))
            #expect(line.contains(token))
            #expect(line.contains("second line"))
            #expect(!line.contains("\n"))
        }
    }
}

private struct SwapFixture {
    let work: URL
    let appsDir: URL
    let stagingDir: URL
    let trashDir: URL
    let plan: UpdateInstaller.SwapPlan

    static func make() async throws -> Self {
        let work = URL.temporaryDirectory.appending(
            path: "polycop-swap-step-\(UUID().uuidString)")
        let appsDir = work.appending(path: "Applications")
        let stagingDir = work.appending(path: "Staging")
        let trashDir = work.appending(path: "Trash")
        let target = appsDir.appending(path: "Polycop.app")
        let stagedApp = stagingDir.appending(path: "Polycop.app")
        try makeMinimalBundle(at: target, version: "0.4.0")
        try makeMinimalBundle(at: stagedApp, version: "0.5.0")

        let deadPID = try await exitedChildPID()
        let staged = UpdateInstaller.StagedUpdate(
            appURL: stagedApp, stagingDirectory: stagingDir, version: "0.5.0")
        let plan = UpdateInstaller.SwapPlan(
            staged: staged,
            targetURL: target,
            currentVersion: "0.4.0",
            parentPID: deadPID,
            relaunch: false,
            trashDirectory: trashDir)
        return Self(
            work: work, appsDir: appsDir, stagingDir: stagingDir, trashDir: trashDir, plan: plan)
    }

    func makeMoveShimEnvironment(
        mode: String, targetStep: Int, message: String = ""
    ) throws -> [String: String] {
        let shimDir = work.appending(path: "bin")
        try FileManager.default.createDirectory(at: shimDir, withIntermediateDirectories: true)
        let counterFile = work.appending(path: "mv.count").path(percentEncoded: false)
        let shimURL = shimDir.appending(path: "mv")
        let script = """
            #!/bin/sh
            COUNT_FILE="\(counterFile)"
            n=0
            if [ -f "$COUNT_FILE" ]; then
                n="$(cat "$COUNT_FILE")"
            fi
            n=$((n + 1))
            echo "$n" > "$COUNT_FILE"
            if [ "$n" -eq \(targetStep) ]; then
                case "\(mode)" in
                    kill)
                        kill -KILL "$PPID"
                        sleep 0.5
                        exit 137
                        ;;
                    fail)
                        exit 1
                        ;;
                    fail-log)
                        printf 'simulated failure %s\\nsecond line\\n' "\(message)" >&2
                        exit 1
                        ;;
                    partial-fail)
                        mkdir -p "$2"
                        exit 1
                        ;;
                    signal)
                        kill -TERM "$PPID"
                        kill -HUP "$PPID"
                        sleep 0.05
                        ;;
                esac
            fi
            exec /bin/mv "$@"
            """
        try Data(script.utf8).write(to: shimURL)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: shimURL.path(percentEncoded: false))
        return [
            "PATH": "\(shimDir.path(percentEncoded: false)):/usr/bin:/bin",
            "TMPDIR": work.path(percentEncoded: false),
        ]
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: work)
    }
}

private func makeMinimalBundle(at appURL: URL, version: String) throws {
    let contents = appURL.appending(path: "Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist: [String: Any] = ["CFBundleShortVersionString": version]
    let data = try PropertyListSerialization.data(
        fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contents.appending(path: "Info.plist"))
}

private func visiblePolycopBundles(in folder: URL) -> [(name: String, version: String)] {
    guard
        let names = try? FileManager.default.contentsOfDirectory(
            atPath: folder.path(percentEncoded: false))
    else { return [] }
    return names.sorted().compactMap { name in
        guard !name.hasPrefix("."), name.hasSuffix(".app") else { return nil }
        let plistURL = folder.appending(path: name).appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
            let version = plist["CFBundleShortVersionString"] as? String
        else { return nil }
        return (name, version)
    }
}

private func exitedChildPID() async throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    process.terminationHandler = { _ in
        continuation.yield()
        continuation.finish()
    }
    try process.run()
    let pid = process.processIdentifier
    for await _ in stream {}
    return pid
}

private func waitForChildExit(_ pid: Int32) async {
    var status: Int32 = 0
    for _ in 0..<100 {
        let result = waitpid(pid, &status, WNOHANG)
        if result == pid || (result == -1 && errno == ECHILD) {
            if kill(pid, 0) != 0 { return }
        }
        try? await Task.sleep(for: .milliseconds(50))
    }
    Issue.record("swap helper \(pid) did not exit before timeout")
}

private func readSwapHelperUnifiedLogMessages(
    containing token: String, expectedCount: Int
) async throws -> [String] {
    var latest: [String] = []
    for attempt in 0..<5 {
        let output = try await runLogShow(containing: token)
        latest = parseEventMessages(fromNDJSON: output)
        if latest.count >= expectedCount { return latest }
        if attempt < 4 {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
    return latest
}

private func runLogShow(containing token: String) async throws -> String {
    let process = Process()
    let stdout = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    process.arguments = [
        "show", "--last", "30s", "--style", "ndjson",
        "--predicate", "process == \"logger\" AND eventMessage CONTAINS \"\(token)\"",
    ]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = stdout
    process.standardError = FileHandle.nullDevice
    let (stream, continuation) = AsyncStream<Int32>.makeStream()
    process.terminationHandler = { finished in
        continuation.yield(finished.terminationStatus)
        continuation.finish()
    }
    try process.run()
    try? stdout.fileHandleForWriting.close()
    let data = await DispatchQueue.global(qos: .utility).run {
        let result = stdout.fileHandleForReading.readDataToEndOfFile()
        try? stdout.fileHandleForReading.close()
        return result
    }
    var status: Int32 = -1
    for await code in stream { status = code }
    #expect(status == 0, "/usr/bin/log show exited \(status)")
    return String(decoding: data, as: UTF8.self)
}

private func parseEventMessages(fromNDJSON output: String) -> [String] {
    output.split(separator: "\n").compactMap { line in
        guard line.first == "{",
            let data = line.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = object["eventMessage"] as? String
        else { return nil }
        return message
    }
}
