// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation
import Testing

@testable import Polycop

@Suite(.serialized)
struct UpdateInstallerSwapTests {
    @Test func stageAndVerifyRejectsTamperedExecutableAndUnsignedResource() async throws {
        let work = try makeWorkFolder()
        defer { try? FileManager.default.removeItem(at: work) }

        let target = try await buildSyntheticApp(
            in: work.appending(path: "dest"), bundleID: "io.github.miravassor.Polycop",
            version: "0.4.0"
        )

        let tampered = try await buildSyntheticApp(
            in: work.appending(path: "tampered"),
            bundleID: "io.github.miravassor.Polycop",
            version: "0.5.0")
        let exeURL = tampered.appending(path: "Contents/MacOS/PolycopStub")
        var exeData = try Data(contentsOf: exeURL)
        exeData[exeData.count / 2] ^= 0xFF
        try exeData.write(to: exeURL)
        let tamperedDMG = try await packDiskImage(app: tampered, in: work.appending(path: "dmg1"))

        await #expect(throws: UpdateError.invalidSignature) {
            _ = try await UpdateInstaller.stageAndVerify(
                dmg: tamperedDMG,
                expectation: UpdateInstaller.BundleExpectation(
                    currentVersion: "0.4.0", expectedVersion: "0.5.0", replacingAppURL: target))
        }

        let extraFileApp = try await buildSyntheticApp(
            in: work.appending(path: "extra"),
            bundleID: "io.github.miravassor.Polycop",
            version: "0.5.0")
        try Data("rogue".utf8).write(
            to: extraFileApp.appending(path: "Contents/Resources/unsigned.txt"))
        let extraDMG = try await packDiskImage(app: extraFileApp, in: work.appending(path: "dmg2"))

        await #expect(throws: UpdateError.invalidSignature) {
            _ = try await UpdateInstaller.stageAndVerify(
                dmg: extraDMG,
                expectation: UpdateInstaller.BundleExpectation(
                    currentVersion: "0.4.0", expectedVersion: "0.5.0", replacingAppURL: target))
        }
    }

    @Test func stageAndVerifyRejectsWrongBundleIdentifierAndNonNewerVersion() async throws {
        let work = try makeWorkFolder()
        defer { try? FileManager.default.removeItem(at: work) }

        let target = try await buildSyntheticApp(
            in: work.appending(path: "dest"), bundleID: "io.github.miravassor.Polycop",
            version: "0.5.0"
        )

        let otherApp = try await buildSyntheticApp(
            in: work.appending(path: "other"), bundleID: "com.example.OtherApp", version: "0.6.0")
        let otherDMG = try await packDiskImage(app: otherApp, in: work.appending(path: "dmg1"))

        await #expect(throws: UpdateError.unexpectedBundleIdentifier) {
            _ = try await UpdateInstaller.stageAndVerify(
                dmg: otherDMG,
                expectation: UpdateInstaller.BundleExpectation(
                    currentVersion: "0.5.0", expectedVersion: "0.6.0", replacingAppURL: target))
        }

        let olderApp = try await buildSyntheticApp(
            in: work.appending(path: "older"), bundleID: "io.github.miravassor.Polycop",
            version: "0.4.0")
        let olderDMG = try await packDiskImage(app: olderApp, in: work.appending(path: "dmg2"))

        await #expect(throws: UpdateError.notNewerVersion) {
            _ = try await UpdateInstaller.stageAndVerify(
                dmg: olderDMG,
                expectation: UpdateInstaller.BundleExpectation(
                    currentVersion: "0.5.0", expectedVersion: "0.4.0", replacingAppURL: target))
        }

        let sameApp = try await buildSyntheticApp(
            in: work.appending(path: "same"), bundleID: "io.github.miravassor.Polycop",
            version: "0.5.0"
        )
        let sameDMG = try await packDiskImage(app: sameApp, in: work.appending(path: "dmg3"))

        await #expect(throws: UpdateError.notNewerVersion) {
            _ = try await UpdateInstaller.stageAndVerify(
                dmg: sameDMG,
                expectation: UpdateInstaller.BundleExpectation(
                    currentVersion: "0.5.0", expectedVersion: "0.5.0", replacingAppURL: target))
        }

        let mismatchedNewerApp = try await buildSyntheticApp(
            in: work.appending(path: "newer-mismatch"), bundleID: "io.github.miravassor.Polycop",
            version: "0.7.0")
        let mismatchedNewerDMG = try await packDiskImage(
            app: mismatchedNewerApp, in: work.appending(path: "dmg4"))

        await #expect(throws: UpdateError.notNewerVersion) {
            _ = try await UpdateInstaller.stageAndVerify(
                dmg: mismatchedNewerDMG,
                expectation: UpdateInstaller.BundleExpectation(
                    currentVersion: "0.5.0", expectedVersion: "0.6.0", replacingAppURL: target))
        }
    }

    @Test func readOnlyMountedDiskImageReportsCannotReplace() async throws {
        let work = try makeWorkFolder()
        defer { try? FileManager.default.removeItem(at: work) }

        let app = try await buildSyntheticApp(
            in: work.appending(path: "app"), bundleID: "io.github.miravassor.Polycop",
            version: "0.4.0")
        let dmg = try await packDiskImage(app: app, in: work.appending(path: "dmg"))
        let mountPoint = work.appending(path: "mnt")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        let attach = await runInstallerTool(
            "/usr/bin/hdiutil",
            [
                "attach", "-nobrowse", "-readonly", "-noverify", "-noautoopen",
                "-mountpoint", mountPoint.path(percentEncoded: false),
                dmg.path(percentEncoded: false),
            ])
        try #require(attach.status == 0, "hdiutil attach failed: \(attach.output)")

        let mountedApp = mountPoint.appending(path: "Polycop.app")
        let installability = UpdateInstaller.installability(for: mountedApp)
        _ = await runInstallerTool(
            "/usr/bin/hdiutil", ["detach", mountPoint.path(percentEncoded: false)])
        #expect(installability == .cannotReplace(.readOnlyVolume))
    }

    @Test func endToEndDownloadStageAndSwapReplacesAppAndTrashesOldCopy() async throws {
        let work = try makeWorkFolder()
        defer { try? FileManager.default.removeItem(at: work) }

        let v1App = try await buildSyntheticApp(
            in: work.appending(path: "Applications"),
            bundleID: "io.github.miravassor.Polycop",
            version: "0.4.0")
        let v2App = try await buildSyntheticApp(
            in: work.appending(path: "build"),
            bundleID: "io.github.miravassor.Polycop",
            version: "0.5.0")
        let dmgFile = try await packDiskImage(app: v2App, in: work.appending(path: "release"))
        let downloaded = try await downloadReleaseDMG(dmgFile, into: work.appending(path: "dl"))

        let staged = try await UpdateInstaller.stageAndVerify(
            dmg: downloaded,
            expectation: UpdateInstaller.BundleExpectation(
                currentVersion: "0.4.0", expectedVersion: "0.5.0", replacingAppURL: v1App))
        #expect(staged.version == "0.5.0")
        #expect(!FileManager.default.fileExists(atPath: downloaded.path(percentEncoded: false)))

        let trashDir = work.appending(path: "Trash")
        let (sleeper, sleeperStream) = try startSleeper(duration: "0.2")
        defer { if sleeper.isRunning { sleeper.terminate() } }

        try UpdateInstaller.launchSwapHelper(
            plan: UpdateInstaller.SwapPlan(
                staged: staged,
                targetURL: v1App,
                currentVersion: "0.4.0",
                parentPID: sleeper.processIdentifier,
                relaunch: false,
                trashDirectory: trashDir))

        for await _ in sleeperStream {}
        await waitForSwap(
            appURL: v1App,
            trashDir: trashDir,
            stagingDir: staged.stagingDirectory,
            expectedVersion: "0.5.0")

        #expect(readInstalledVersion(of: v1App) == "0.5.0")
        let trashed = try FileManager.default.contentsOfDirectory(
            atPath: trashDir.path(percentEncoded: false))
        #expect(trashed.count == 1)
        let installedEntries = try FileManager.default.contentsOfDirectory(
            atPath: v1App.deletingLastPathComponent().path(percentEncoded: false))
        #expect(installedEntries == ["Polycop.app"])
        #expect(!FileManager.default.fileExists(atPath: staged.stagingDirectory.path))
    }

    @Test func verifyStagedRejectsBundleDamagedAfterStaging() async throws {
        let work = try makeWorkFolder()
        defer { try? FileManager.default.removeItem(at: work) }

        let target = try await buildSyntheticApp(
            in: work.appending(path: "dest"), bundleID: "io.github.miravassor.Polycop",
            version: "0.4.0")
        let next = try await buildSyntheticApp(
            in: work.appending(path: "next"), bundleID: "io.github.miravassor.Polycop",
            version: "0.5.0")
        let dmg = try await packDiskImage(app: next, in: work.appending(path: "dmg"))
        let expectation = UpdateInstaller.BundleExpectation(
            currentVersion: "0.4.0", expectedVersion: "0.5.0", replacingAppURL: target)
        let staged = try await UpdateInstaller.stageAndVerify(dmg: dmg, expectation: expectation)
        defer { try? FileManager.default.removeItem(at: staged.stagingDirectory) }

        try FileManager.default.removeItem(
            at: staged.appURL.appending(path: "Contents/Resources/marker.txt"))

        #expect(throws: UpdateError.invalidSignature) {
            try UpdateInstaller.verifyStaged(staged, expectation: expectation)
        }
    }
}

private func downloadReleaseDMG(_ dmgFile: URL, into directory: URL) async throws -> URL {
    let dmgData = try Data(contentsOf: dmgFile)
    let server = try LoopbackServer(body: dmgData) { _ in .file }
    defer { server.stop() }
    let url = try await server.start()
    let request = UpdateInstaller.DownloadRequest(
        url: url,
        expectedSize: Int64(dmgData.count),
        expectedSHA256: SHA256.hash(data: dmgData).map { String(format: "%02x", $0) }.joined(),
        allowsTestHosts: true)
    return try await UpdateInstaller.download(request, into: directory)
}

private func startSleeper(duration: String) throws -> (Process, AsyncStream<Void>) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sleep")
    process.arguments = [duration]
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    process.terminationHandler = { _ in
        continuation.yield()
        continuation.finish()
    }
    try process.run()
    return (process, stream)
}

private func waitForSwap(
    appURL: URL, trashDir: URL, stagingDir: URL, expectedVersion: String
) async {
    for _ in 0..<80 {
        if readInstalledVersion(of: appURL) == expectedVersion,
            let trashed = try? FileManager.default.contentsOfDirectory(
                atPath: trashDir.path(percentEncoded: false)),
            !trashed.isEmpty,
            !FileManager.default.fileExists(atPath: stagingDir.path(percentEncoded: false))
        {
            return
        }
        try? await Task.sleep(for: .milliseconds(100))
    }
}

private func makeWorkFolder() throws -> URL {
    let dir = URL.temporaryDirectory.appending(path: "polycop-installer-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func readInstalledVersion(of appURL: URL) -> String? {
    let plistURL = appURL.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: plistURL),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
            as? [String: Any]
    else { return nil }
    return plist["CFBundleShortVersionString"] as? String
}

private func buildSyntheticApp(
    in parent: URL, bundleID: String, version: String
) async throws -> URL {
    let appURL = parent.appending(path: "Polycop.app")
    let macOS = appURL.appending(path: "Contents/MacOS")
    let resources = appURL.appending(path: "Contents/Resources")
    try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

    let plist: [String: Any] = [
        "CFBundleExecutable": "PolycopStub",
        "CFBundleIdentifier": bundleID,
        "CFBundleName": "Polycop",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version == "0.5.0" ? "2" : "1",
    ]
    let plistData = try PropertyListSerialization.data(
        fromPropertyList: plist, format: .xml, options: 0)
    try plistData.write(to: appURL.appending(path: "Contents/Info.plist"))

    let binary = macOS.appending(path: "PolycopStub")
    try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: binary)
    try Data(version.utf8).write(to: resources.appending(path: "marker.txt"))

    let entitlements = parent.appending(path: "stub.entitlements")
    let entitlementsXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
        """
    try Data(entitlementsXML.utf8).write(to: entitlements)

    let status = await runInstallerTool(
        "/usr/bin/codesign",
        [
            "--force", "--deep", "--sign", "-", "--options", "runtime",
            "--entitlements", entitlements.path(percentEncoded: false),
            "--timestamp=none", appURL.path(percentEncoded: false),
        ]
    ).status
    try #require(status == 0)
    try? FileManager.default.removeItem(at: entitlements)
    return appURL
}

private func packDiskImage(app: URL, in folder: URL) async throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let src = folder.appending(path: "src")
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    let copiedApp = src.appending(path: app.lastPathComponent)
    #expect(
        await runInstallerTool(
            "/usr/bin/ditto",
            [app.path(percentEncoded: false), copiedApp.path(percentEncoded: false)]
        ).status == 0)
    let dmg = folder.appending(path: "Polycop.dmg")
    let volume = "Polycop-\(UUID().uuidString.prefix(8))"
    let status = await runInstallerTool(
        "/usr/bin/hdiutil",
        [
            "create", "-quiet", "-fs", "HFS+", "-volname", volume,
            "-srcfolder", src.path(percentEncoded: false),
            "-format", "UDZO", dmg.path(percentEncoded: false),
        ]
    ).status
    try #require(status == 0)
    return dmg
}

@discardableResult
private func runInstallerTool(_ executable: String, _ arguments: [String]) async -> (
    status: Int32, output: String
) {
    let process = Process()
    let stderr = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = stderr
    let (stream, continuation) = AsyncStream<Int32>.makeStream()
    process.terminationHandler = { finished in
        continuation.yield(finished.terminationStatus)
        continuation.finish()
    }
    do {
        try process.run()
        try? stderr.fileHandleForWriting.close()
        let reader = stderr.fileHandleForReading
        async let output = DispatchQueue.global(qos: .utility).run {
            defer { try? reader.close() }
            return String(decoding: reader.readDataToEndOfFile(), as: UTF8.self)
        }
        var status: Int32 = -1
        for await code in stream { status = code }
        return (status, await output)
    } catch {
        continuation.finish()
        return (-1, error.localizedDescription)
    }
}
