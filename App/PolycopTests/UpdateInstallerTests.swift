// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Darwin
import Foundation
import Network
import Testing
import os

@testable import Polycop

@Test func downloadVerifiesSizeDigestAndPrivacyHeaders() async throws {
    let payload = Data((0..<8192).map { UInt8(truncatingIfNeeded: $0 &* 17) })
    let server = try LoopbackServer(body: payload) { _ in .file }
    defer { server.stop() }
    let url = try await server.start()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }

    let request = UpdateInstaller.DownloadRequest(
        url: url,
        expectedSize: Int64(payload.count),
        expectedSHA256: sha256Hex(payload),
        allowsTestHosts: true)
    let dmg = try await UpdateInstaller.download(request, into: folder)
    defer { try? FileManager.default.removeItem(at: dmg) }

    #expect(try Data(contentsOf: dmg) == payload)
    #expect(server.requests.first?.headers["user-agent"] == "Polycop")
    #expect(server.requests.first?.headers["accept-language"] == "en")
    #expect(server.requests.first?.headers["cookie"] == nil)
}

@Test(arguments: [-512, 512])
func downloadRejectsWrongSizeWithoutLeavingTempFile(delta: Int) async throws {
    let payload = Data(repeating: 0x2A, count: 4096)
    let server = try LoopbackServer(body: payload) { _ in .file }
    defer { server.stop() }
    let url = try await server.start()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let request = UpdateInstaller.DownloadRequest(
        url: url,
        expectedSize: Int64(payload.count + delta),
        expectedSHA256: sha256Hex(payload),
        allowsTestHosts: true)

    await #expect(throws: UpdateError.wrongSize) {
        _ = try await UpdateInstaller.download(request, into: folder)
    }
    let remaining = try FileManager.default.contentsOfDirectory(
        atPath: folder.path(percentEncoded: false))
    #expect(remaining.isEmpty)
}

@Test func downloadRejectsWrongDigestWithoutLeavingTempFile() async throws {
    let payload = Data(repeating: 0x3C, count: 4096)
    let server = try LoopbackServer(body: payload) { _ in .file }
    defer { server.stop() }
    let url = try await server.start()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let request = UpdateInstaller.DownloadRequest(
        url: url,
        expectedSize: Int64(payload.count),
        expectedSHA256: String(repeating: "0", count: 64),
        allowsTestHosts: true)

    await #expect(throws: UpdateError.checksumMismatch) {
        _ = try await UpdateInstaller.download(request, into: folder)
    }
    let remaining = try FileManager.default.contentsOfDirectory(
        atPath: folder.path(percentEncoded: false))
    #expect(remaining.isEmpty)
}

@Test func downloadRejectsLowDiskSpaceBeforeRequest() async throws {
    let payload = Data(repeating: 0x41, count: 2048)
    let server = try LoopbackServer(body: payload) { _ in .file }
    defer { server.stop() }
    let url = try await server.start()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }

    let request = UpdateInstaller.DownloadRequest(
        url: url,
        expectedSize: Int64(payload.count),
        expectedSHA256: sha256Hex(payload),
        allowsTestHosts: true)

    await #expect(throws: UpdateError.notEnoughSpace(needed: 2048, available: 1024)) {
        _ = try await UpdateInstaller.download(
            request, into: folder, availableCapacity: { _ in 1024 })
    }
    #expect(server.requests.isEmpty)
}

@Test func downloadRejectsUntrustedRedirectAndPreservesHeadersOnAllowedRedirect() async throws {
    let payload = Data(repeating: 0x55, count: 1024)
    let targetServer = try LoopbackServer(body: payload) { _ in .file }
    defer { targetServer.stop() }
    let targetURL = try await targetServer.start()

    let evilServer = try RedirectingServer(
        location: "https://evil.example.com/Polycop-0.5.0.dmg")
    defer { evilServer.stop() }
    let evilURL = try await evilServer.start()

    let goodRedirectServer = try RedirectingServer(location: targetURL.absoluteString)
    defer { goodRedirectServer.stop() }
    let goodURL = try await goodRedirectServer.start()

    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }

    let rejectedRequest = UpdateInstaller.DownloadRequest(
        url: evilURL,
        expectedSize: Int64(payload.count),
        expectedSHA256: sha256Hex(payload),
        allowsTestHosts: true)
    await #expect(throws: UpdateError.untrustedRedirect) {
        _ = try await UpdateInstaller.download(rejectedRequest, into: folder)
    }

    let allowedRequest = UpdateInstaller.DownloadRequest(
        url: goodURL,
        expectedSize: Int64(payload.count),
        expectedSHA256: sha256Hex(payload),
        allowsTestHosts: true)
    let dmg = try await UpdateInstaller.download(allowedRequest, into: folder)
    defer { try? FileManager.default.removeItem(at: dmg) }
    #expect(try Data(contentsOf: dmg) == payload)
    #expect(targetServer.requests.first?.headers["user-agent"] == "Polycop")
    #expect(targetServer.requests.first?.headers["accept-language"] == "en")
}

@Test func installabilityDetectsWritableTranslocatedAndLockedFolders() throws {
    let root = URL.temporaryDirectory.appending(path: "installability-\(UUID().uuidString)")
    let appURL = root.appending(path: "Polycop.app")
    try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: appURL.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try? FileManager.default.removeItem(at: root)
    }

    #expect(UpdateInstaller.installability(for: appURL) == .canReplace)

    let translocated = URL(
        filePath: "/private/var/folders/xx/T/AppTranslocation/ABC/d/Polycop.app")
    #expect(UpdateInstaller.installability(for: translocated) == .cannotReplace(.translocated))

    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: appURL.path)
    #expect(UpdateInstaller.installability(for: appURL) == .cannotReplace(.noWritePermission))
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: appURL.path)

    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
    #expect(UpdateInstaller.installability(for: appURL) == .cannotReplace(.noWritePermission))
}

@Test func removeQuarantineClearsHiddenFilesInsideBundle() throws {
    let root = URL.temporaryDirectory.appending(path: "quarantine-\(UUID().uuidString)")
    let hidden = root.appending(path: "Contents/.hidden-resource")
    try FileManager.default.createDirectory(
        at: hidden.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("data".utf8).write(to: hidden)

    let value = Array("0081;00000000;Safari;".utf8)
    let hiddenPath = hidden.path(percentEncoded: false)
    try #require(setxattr(hiddenPath, "com.apple.quarantine", value, value.count, 0, 0) == 0)
    #expect(getxattr(hiddenPath, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) > 0)

    UpdateInstaller.removeQuarantine(at: root)
    #expect(getxattr(hiddenPath, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) == -1)
}

@Test func sweepRemovesLeftoverDownloadsAndStaleStagingWithoutTouchingFreshCopy() throws {
    let folder = URL.temporaryDirectory.appending(path: "sweep-\(UUID().uuidString)")
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: folder) }

    let dmg = folder.appending(path: "Polycop-update-old.dmg")
    let mount = folder.appending(path: "polycop-mount-old")
    let staleStage = folder.appending(path: "PolycopUpdate-stale")
    let freshStage = folder.appending(path: "PolycopUpdate-fresh")
    let unrelated = folder.appending(path: "keep.txt")
    try Data("dmg".utf8).write(to: dmg)
    try manager.createDirectory(at: mount, withIntermediateDirectories: true)
    try manager.createDirectory(at: staleStage, withIntermediateDirectories: true)
    try manager.createDirectory(at: freshStage, withIntermediateDirectories: true)
    try Data("keep".utf8).write(to: unrelated)
    try manager.setAttributes(
        [.modificationDate: Date.now.addingTimeInterval(-48 * 60 * 60)],
        ofItemAtPath: staleStage.path(percentEncoded: false))

    UpdateInstaller.sweep(in: folder)

    let remaining = try manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        .sorted()
    #expect(remaining == ["PolycopUpdate-fresh", "keep.txt"])
}

private func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Loopback redirect server for download and checksum tests. `location` is
/// immutable, `listener` and `respond` execute only on `queue`, and `state` is
/// guarded by `OSAllocatedUnfairLock`.
final class RedirectingServer: @unchecked Sendable {
    private let location: String
    private let listener: NWListener
    private let queue = DispatchQueue(label: "RedirectingServer")
    private let state = OSAllocatedUnfairLock(initialState: [NWConnection]())

    init(location: String) throws {
        self.location = location
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        let ready = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { ready.continuation.yield($0) }
        listener.newConnectionHandler = { [self] connection in
            state.withLock { $0.append(connection) }
            connection.start(queue: queue)
            respond(on: connection, buffer: Data())
        }
        listener.start(queue: queue)
        for await status in ready.stream {
            if case .failed(let error) = status { throw error }
            if case .ready = status, let port = listener.port {
                return try #require(URL(string: "http://127.0.0.1:\(port.rawValue)/redirect"))
            }
        }
        throw CancellationError()
    }

    func stop() {
        listener.cancel()
        for connection in state.withLock({ $0 }) { connection.cancel() }
    }

    private func respond(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
            [self] data, _, isComplete, error in
            let next = buffer + (data ?? Data())
            if next.range(of: Data("\r\n\r\n".utf8)) != nil {
                let response =
                    "HTTP/1.1 302 Found\r\nLocation: \(location)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(
                    content: Data(response.utf8), isComplete: true,
                    completion: .contentProcessed { _ in connection.cancel() })
            } else if !isComplete, error == nil {
                respond(on: connection, buffer: next)
            }
        }
    }
}
