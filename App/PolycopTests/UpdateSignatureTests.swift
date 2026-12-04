// SPDX-License-Identifier: GPL-3.0-or-later

// swiftlint:disable file_length

import CryptoKit
import Foundation
import Testing
import os

@testable import Polycop

@Test func validSignatureFromPrimaryOrBackupPinnedKeyPasses() throws {
    let primary = P256.Signing.PrivateKey()
    let backup = P256.Signing.PrivateKey()
    let pinned = [
        primary.publicKey.derRepresentation.base64EncodedString(),
        backup.publicKey.derRepresentation.base64EncodedString(),
    ]
    let statement = sampleStatement()

    let primarySig = try signStatement(statement, with: primary)
    try UpdateSignature.verify(
        signatureData: primarySig, statement: statement, pinnedKeys: pinned)

    let backupSig = try signStatement(statement, with: backup)
    try UpdateSignature.verify(
        signatureData: backupSig, statement: statement, pinnedKeys: pinned)
}

@Test func defaultEmptyPinnedKeysRefusesEverySignature() throws {
    #expect(UpdateSignature.pinnedPublicKeys.isEmpty)
    let key = P256.Signing.PrivateKey()
    let statement = sampleStatement()
    let signatureData = try signStatement(statement, with: key)

    #expect(throws: UpdateSignature.Failure.noPinnedKeys) {
        try UpdateSignature.verify(signatureData: signatureData, statement: statement)
    }
    #expect(throws: UpdateSignature.Failure.noPinnedKeys) {
        try UpdateSignature.verify(
            signatureData: signatureData, statement: statement, pinnedKeys: [])
    }
}

@Test func malformedPinnedKeyFailsClosedEvenWhenOtherKeyIsValid() throws {
    let key = P256.Signing.PrivateKey()
    let statement = sampleStatement()
    let signatureData = try signStatement(statement, with: key)
    let pinned = [
        key.publicKey.derRepresentation.base64EncodedString(),
        "not-a-valid-der-key",
    ]
    #expect(throws: UpdateSignature.Failure.invalidSignature) {
        try UpdateSignature.verify(
            signatureData: signatureData, statement: statement, pinnedKeys: pinned)
    }
}

@Test func signatureByUnpinnedWrongKeyIsRejected() throws {
    let trusted = P256.Signing.PrivateKey()
    let attacker = P256.Signing.PrivateKey()
    let pinned = [trusted.publicKey.derRepresentation.base64EncodedString()]
    let statement = sampleStatement()
    let forged = try signStatement(statement, with: attacker)

    #expect(throws: UpdateSignature.Failure.invalidSignature) {
        try UpdateSignature.verify(signatureData: forged, statement: statement, pinnedKeys: pinned)
    }
}

struct StatementTampering: CustomTestStringConvertible, Sendable {
    let testDescription: String
    let mutate: @Sendable (UpdateSignature.Statement) -> UpdateSignature.Statement

    static let all: [Self] = [
        Self(testDescription: "repositoryID") {
            UpdateSignature.Statement(
                repositoryID: $0.repositoryID + 1, tag: $0.tag, version: $0.version,
                assetName: $0.assetName, assetSize: $0.assetSize, sha256: $0.sha256)
        },
        Self(testDescription: "tagAndVersion") {
            UpdateSignature.Statement(
                repositoryID: $0.repositoryID, tag: "v0.6.0", version: "0.6.0",
                assetName: "Polycop-0.6.0.dmg", assetSize: $0.assetSize, sha256: $0.sha256)
        },
        Self(testDescription: "assetSize") {
            UpdateSignature.Statement(
                repositoryID: $0.repositoryID, tag: $0.tag, version: $0.version,
                assetName: $0.assetName, assetSize: $0.assetSize + 1, sha256: $0.sha256)
        },
        Self(testDescription: "sha256") {
            UpdateSignature.Statement(
                repositoryID: $0.repositoryID, tag: $0.tag, version: $0.version,
                assetName: $0.assetName, assetSize: $0.assetSize,
                sha256: String(repeating: "b", count: 64))
        },
    ]
}

@Test(arguments: StatementTampering.all)
func validSignatureOverDifferentStatementFieldIsRejected(tampering: StatementTampering) throws {
    let key = P256.Signing.PrivateKey()
    let pinned = [key.publicKey.derRepresentation.base64EncodedString()]
    let signed = sampleStatement()
    let signatureData = try signStatement(signed, with: key)
    let expected = tampering.mutate(signed)

    #expect(throws: UpdateSignature.Failure.invalidSignature) {
        try UpdateSignature.verify(
            signatureData: signatureData, statement: expected, pinnedKeys: pinned)
    }
}

@Test func mismatchedOrInjectedStatementFieldsAreRefused() {
    let digest = String(repeating: "a", count: 64)
    let invalidStatements: [UpdateSignature.Statement] = [
        UpdateSignature.Statement(
            repositoryID: 0, tag: "v0.5.0", version: "0.5.0",
            assetName: "Polycop-0.5.0.dmg", assetSize: 1024, sha256: digest),
        UpdateSignature.Statement(
            repositoryID: UpdateCheck.repositoryID, tag: "v0.5.0", version: "0.5.0",
            assetName: "Polycop-0.5.0.dmg", assetSize: 0, sha256: digest),
        UpdateSignature.Statement(
            repositoryID: UpdateCheck.repositoryID, tag: "v0.5.1", version: "0.5.0",
            assetName: "Polycop-0.5.0.dmg", assetSize: 1024, sha256: digest),
        UpdateSignature.Statement(
            repositoryID: UpdateCheck.repositoryID, tag: "v0.5.0", version: "0.5.0",
            assetName: "Other-0.5.0.dmg", assetSize: 1024, sha256: digest),
        UpdateSignature.Statement(
            repositoryID: UpdateCheck.repositoryID, tag: "v0.5.0\nsha256=deadbeef",
            version: "0.5.0\nsha256=deadbeef",
            assetName: "Polycop-0.5.0\nsha256=deadbeef.dmg", assetSize: 1024, sha256: digest),
        UpdateSignature.Statement(
            repositoryID: UpdateCheck.repositoryID, tag: "v0.5.0", version: "0.5.0",
            assetName: "Polycop-0.5.0.dmg", assetSize: 1024, sha256: digest.uppercased()),
    ]
    for bad in invalidStatements {
        #expect(throws: UpdateSignature.Failure.invalidSignature) {
            _ = try bad.canonicalData()
        }
    }
}

@Test func hostileSignatureFilesAreRejected() throws {
    let key = P256.Signing.PrivateKey()
    let pinned = [key.publicKey.derRepresentation.base64EncodedString()]
    let statement = sampleStatement()
    let validData = try signStatement(statement, with: key)
    let validLine = String(decoding: validData, as: UTF8.self)
    let trimmed = String(validLine.dropLast())

    let hostilePayloads: [Data] = [
        Data(),
        validData.prefix(validData.count / 2),
        validData.prefix(validData.count - 5),
        Data((validLine + validLine).utf8),
        Data((validLine + "\n").utf8),
        Data((trimmed + "\r\n").utf8),
        Data((" " + validLine).utf8),
        Data((trimmed + " extra\n").utf8),
        Data(validLine.replacingOccurrences(of: "polycop-sig-v1", with: "polycop-sig-v2").utf8),
        Data(validLine.replacingOccurrences(of: " p256 ", with: " ed25519 ").utf8),
        Data(repeating: 0xFF, count: 109),
        Data((trimmed + String(repeating: " ", count: UpdateSignature.maxFileSize)).utf8),
    ]
    for payload in hostilePayloads {
        #expect(throws: UpdateSignature.Failure.invalidSignature) {
            try UpdateSignature.verify(
                signatureData: payload, statement: statement, pinnedKeys: pinned)
        }
    }
}

@Test func releaseAssetParsingRejectsUntrustedOversizedOrDuplicateSignatureAssets() throws {
    let digest = String(repeating: "a", count: 64)
    let cases: [String] = [
        // Untrusted host
        """
        {"name": "Polycop-0.5.0.dmg.sig", "size": 109,
         "browser_download_url": "https://example.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sig"}
        """,
        // Oversized asset
        """
        {"name": "Polycop-0.5.0.dmg.sig", "size": 513,
         "browser_download_url": "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sig"}
        """,
        // Zero-byte asset
        """
        {"name": "Polycop-0.5.0.dmg.sig", "size": 0,
         "browser_download_url": "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sig"}
        """,
        // Duplicate signature assets
        """
        {"name": "Polycop-0.5.0.dmg.sig", "size": 109,
         "browser_download_url": "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sig"},
        {"name": "Polycop-0.5.0.dmg.sig", "size": 109,
         "browser_download_url": "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sig"}
        """,
    ]
    for sigAssets in cases {
        let json = Data(
            """
            {
              "tag_name": "v0.5.0",
              "html_url": "https://github.com/miravassor/polycop/releases/tag/v0.5.0",
              "assets": [
                {
                  "name": "Polycop-0.5.0.dmg",
                  "size": 1024,
                  "digest": "sha256:\(digest)",
                  "browser_download_url": "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg"
                },
                \(sigAssets)
              ]
            }
            """.utf8)
        let release = try UpdateCheck.release(from: json)
        let asset = try #require(release.asset)
        #expect(asset.signatureURL == nil)
    }
}

@Test func verifyReleaseSucceedsEndToEndAndRejectsOlderOrEqualVersions() async throws {
    let key = P256.Signing.PrivateKey()
    let pinned = [key.publicKey.derRepresentation.base64EncodedString()]
    let digest = String(repeating: "c", count: 64)
    let path = "/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sig"
    let sigURL = try #require(URL(string: "https://github.com\(path)"))
    let statement = UpdateSignature.Statement(
        repositoryID: UpdateCheck.repositoryID,
        tag: "v0.5.0", version: "0.5.0", assetName: "Polycop-0.5.0.dmg",
        assetSize: 2048, sha256: digest)
    let signatureData = try signStatement(statement, with: key)

    let configuration = SignatureStubProtocol.register(for: path) { (200, signatureData, nil) }
    defer { SignatureStubProtocol.unregister(path) }
    let release = try makeSignedRelease(
        version: "0.5.0", size: 2048, digest: digest, sigURL: sigURL)
    let policy = UpdateSignature.FetchPolicy(configuration: configuration, allowsTestHosts: false)

    try await UpdateSignature.verifyRelease(
        release, digest: digest, currentVersion: "0.4.0", pinnedKeys: pinned, policy: policy)
    #expect(UpdateSignature.fingerprint(of: key.publicKey).count == 64)

    // Rollback attack: valid signature over an older or equal version is refused.
    await #expect(throws: UpdateSignature.Failure.notNewerVersion) {
        try await UpdateSignature.verifyRelease(
            release, digest: digest, currentVersion: "0.5.0", pinnedKeys: pinned, policy: policy)
    }
    await #expect(throws: UpdateSignature.Failure.notNewerVersion) {
        try await UpdateSignature.verifyRelease(
            release, digest: digest, currentVersion: "0.6.0", pinnedKeys: pinned, policy: policy)
    }
}

@Test func verifyReleaseRejectsEmptyKeysWithoutNetworkAndRejectsContentLengthOverflow() async throws
{
    let digest = String(repeating: "d", count: 64)
    let called = OSAllocatedUnfairLock(initialState: false)
    let untouchedPath = "/sig-never-called-\(UUID().uuidString).sig"
    let untouchedURL = try #require(URL(string: "https://github.com\(untouchedPath)"))
    let untouchedConfig = SignatureStubProtocol.register(for: untouchedPath) {
        called.withLock { $0 = true }
        return (200, Data(), nil)
    }
    defer { SignatureStubProtocol.unregister(untouchedPath) }

    let release = try makeSignedRelease(
        version: "0.5.0", size: 1024, digest: digest, sigURL: untouchedURL)
    await #expect(throws: UpdateSignature.Failure.noPinnedKeys) {
        try await UpdateSignature.verifyRelease(
            release, digest: digest, currentVersion: "0.4.0", pinnedKeys: [],
            policy: UpdateSignature.FetchPolicy(
                configuration: untouchedConfig, allowsTestHosts: false))
    }
    #expect(!called.withLock { $0 })

    let key = P256.Signing.PrivateKey()
    let pinned = [key.publicKey.derRepresentation.base64EncodedString()]
    let headerHugePath = "/sig-header-huge-\(UUID().uuidString).sig"
    let headerHugeURL = try #require(URL(string: "https://github.com\(headerHugePath)"))
    let headerHugeConfig = SignatureStubProtocol.register(for: headerHugePath) {
        (200, Data("short".utf8), ["Content-Length": "\(UpdateSignature.maxFileSize + 1)"])
    }
    defer { SignatureStubProtocol.unregister(headerHugePath) }
    let headerRelease = try makeSignedRelease(
        version: "0.5.0", size: 1024, digest: digest, sigURL: headerHugeURL)
    await #expect(throws: UpdateSignature.Failure.invalidSignature) {
        try await UpdateSignature.verifyRelease(
            headerRelease, digest: digest, currentVersion: "0.4.0", pinnedKeys: pinned,
            policy: UpdateSignature.FetchPolicy(
                configuration: headerHugeConfig, allowsTestHosts: false))
    }
}

@Test func verifyReleaseRejectsMissingAsset404OversizedBodyAndUntrustedRedirect() async throws {
    let key = P256.Signing.PrivateKey()
    let pinned = [key.publicKey.derRepresentation.base64EncodedString()]
    let digest = String(repeating: "d", count: 64)

    // Missing .dmg.sig asset
    let noSigRelease = try makeSignedRelease(
        version: "0.5.0", size: 1024, digest: digest, sigURL: nil)
    await #expect(throws: UpdateSignature.Failure.missingSignature) {
        try await UpdateSignature.verifyRelease(
            noSigRelease, digest: digest, currentVersion: "0.4.0", pinnedKeys: pinned)
    }

    // 404 response
    let missingPath = "/sig-missing-\(UUID().uuidString).sig"
    let missingURL = try #require(URL(string: "https://github.com\(missingPath)"))
    let missingConfig = SignatureStubProtocol.register(for: missingPath) { (404, Data(), nil) }
    defer { SignatureStubProtocol.unregister(missingPath) }
    let missingRelease = try makeSignedRelease(
        version: "0.5.0", size: 1024, digest: digest, sigURL: missingURL)
    await #expect(throws: UpdateSignature.Failure.missingSignature) {
        try await UpdateSignature.verifyRelease(
            missingRelease, digest: digest, currentVersion: "0.4.0", pinnedKeys: pinned,
            policy: UpdateSignature.FetchPolicy(
                configuration: missingConfig, allowsTestHosts: false))
    }

    // Oversized body streamed without Content-Length
    let hugePath = "/sig-huge-\(UUID().uuidString).sig"
    let hugeURL = try #require(URL(string: "https://github.com\(hugePath)"))
    let hugeBody = Data(repeating: 0x41, count: UpdateSignature.maxFileSize + 64)
    let hugeConfig = SignatureStubProtocol.register(for: hugePath) { (200, hugeBody, nil) }
    defer { SignatureStubProtocol.unregister(hugePath) }
    let hugeRelease = try makeSignedRelease(
        version: "0.5.0", size: 1024, digest: digest, sigURL: hugeURL)
    await #expect(throws: UpdateSignature.Failure.invalidSignature) {
        try await UpdateSignature.verifyRelease(
            hugeRelease, digest: digest, currentVersion: "0.4.0", pinnedKeys: pinned,
            policy: UpdateSignature.FetchPolicy(configuration: hugeConfig, allowsTestHosts: false))
    }

    // Untrusted redirect on .dmg.sig
    let server = try RedirectingServer(location: "https://example.com/Polycop-0.5.0.dmg.sig")
    defer { server.stop() }
    let redirectURL = try await server.start()
    await #expect(throws: UpdateSignature.Failure.untrustedRedirect) {
        _ = try await UpdateSignature.fetchSignature(
            from: redirectURL,
            policy: UpdateSignature.FetchPolicy(
                configuration: ModelDownloader.configuration, allowsTestHosts: true))
    }
}

private func sampleStatement() -> UpdateSignature.Statement {
    UpdateSignature.Statement(
        repositoryID: UpdateCheck.repositoryID,
        tag: "v0.5.0",
        version: "0.5.0",
        assetName: "Polycop-0.5.0.dmg",
        assetSize: 12_345_678,
        sha256: String(repeating: "a", count: 64))
}

private func signStatement(
    _ statement: UpdateSignature.Statement, with key: P256.Signing.PrivateKey
) throws -> Data {
    let payload = try statement.canonicalData()
    let signature = try key.signature(for: payload)
    return Data(UpdateSignature.formatSignature(signature).utf8)
}

private func makeSignedRelease(
    version: String, size: Int64, digest: String, sigURL: URL?
) throws -> UpdateCheck.Release {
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
        body: "### Added\n\n* Signed update.",
        asset: UpdateCheck.Asset(
            name: "Polycop-\(version).dmg",
            size: size,
            sha256: digest,
            downloadURL: download,
            checksumURL: nil,
            signatureURL: sigURL))
}

private final class SignatureStubProtocol: URLProtocol, @unchecked Sendable {
    private static let handlers = OSAllocatedUnfairLock(
        initialState: [String: @Sendable () -> (Int, Data, [String: String]?)]())

    static func register(
        for path: String,
        handler: @escaping @Sendable () -> (Int, Data, [String: String]?)
    ) -> URLSessionConfiguration {
        handlers.withLock { $0[path] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SignatureStubProtocol.self]
        return configuration
    }

    static func unregister(_ path: String) {
        handlers.withLock { $0[path] = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let handler = Self.handlers.withLock { $0[url.path()] }
        let (status, body, headers) = handler?() ?? (404, Data(), nil)
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
