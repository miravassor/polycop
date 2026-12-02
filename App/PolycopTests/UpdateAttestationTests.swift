// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
import os

@testable import Polycop

@Test func releaseDiskImageAssetAndTrimmedNotesAreParsed() throws {
    let digest = String(repeating: "a", count: 64)
    let answer = Data(
        """
        {
          "tag_name": "v0.5.0",
          "html_url": "https://github.com/miravassor/polycop/releases/tag/v0.5.0",
          "body": "### Added\\r\\n\\r\\n* Automatic update.\\r\\n\\r\\n### Files\\r\\n\\r\\nBuilt from commit abc.",
          "assets": [
            {
              "name": "Polycop-0.5.0.dmg",
              "size": 12345678,
              "digest": "sha256:\(digest.uppercased())",
              "browser_download_url": "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg"
            },
            {
              "name": "Polycop-0.5.0.dmg.sha256",
              "size": 84,
              "browser_download_url": "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sha256"
            }
          ]
        }
        """.utf8)

    let release = try UpdateCheck.release(from: answer)
    #expect(release.version == "0.5.0")
    #expect(release.notes == "### Added\n\n* Automatic update.")
    let asset = try #require(release.asset)
    #expect(asset.name == "Polycop-0.5.0.dmg")
    #expect(asset.size == 12_345_678)
    #expect(asset.sha256 == digest)
    #expect(
        asset.downloadURL.absoluteString
            == "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg")
    #expect(
        asset.checksumURL?.absoluteString
            == "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg.sha256"
    )
}

@Test(arguments: [
    "https://example.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg",
    "http://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg",
    "https://github.com/miravassor/polycop/releases/download/v0.4.0/Polycop-0.4.0.dmg",
])
func untrustedAssetDownloadURLsAreIgnored(assetURL: String) throws {
    let answer = Data(
        """
        {
          "tag_name": "v0.5.0",
          "html_url": "https://github.com/miravassor/polycop/releases/tag/v0.5.0",
          "assets": [
            {
              "name": "Polycop-0.5.0.dmg",
              "size": 1024,
              "browser_download_url": "\(assetURL)"
            }
          ]
        }
        """.utf8)
    let release = try UpdateCheck.release(from: answer)
    #expect(release.asset == nil)
}

@Test func checksumFallbackFileProvidesDigestWhenFieldIsAbsent() async throws {
    let digest = String(repeating: "b", count: 64)
    let path = "/checksum-\(UUID().uuidString).sha256"
    let url = try stubURL(path: path)
    let configuration = AttestationStubProtocol.register(for: path) {
        (200, Data("\(digest)  Polycop-0.5.0.dmg\n".utf8))
    }
    defer { AttestationStubProtocol.unregister(path) }

    let downloadURL = try stubURL(
        host: "github.com",
        path: "/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg")
    let asset = UpdateCheck.Asset(
        name: "Polycop-0.5.0.dmg",
        size: 100,
        sha256: nil,
        downloadURL: downloadURL,
        checksumURL: url)

    let resolved = try await UpdateCheck.resolveDigest(for: asset, configuration: configuration)
    #expect(resolved == digest)
    #expect(
        UpdateCheck.parseChecksumFile(
            Data("\(digest)  Other.dmg\n".utf8), expectedName: "Polycop-0.5.0.dmg") == nil)
}

@Test func validBuildProvenanceAttestationPasses() throws {
    let sample = ProvenanceSample()
    try UpdateCheck.verifyAttestation(
        data: provenanceJSON(sample), expectedDigest: sample.digest, expectedTag: "v0.5.0",
        expectedAssetName: "Polycop-0.5.0.dmg")
}

@Test func emptyAttestationsListIsRejected() {
    let digest = String(repeating: "d", count: 64)
    #expect(throws: UpdateCheck.Failure.noAttestation) {
        try UpdateCheck.verifyAttestation(
            data: Data(#"{"attestations": []}"#.utf8), expectedDigest: digest,
            expectedTag: "v0.5.0", expectedAssetName: "Polycop-0.5.0.dmg")
    }
}

enum MismatchKind: CaseIterable, Sendable {
    case outerRepository
    case innerRepository
    case workflowPath
    case workflowRef
    case digest
    case eventName
}

@Test(arguments: MismatchKind.allCases)
func mismatchedAttestationIsRejected(kind: MismatchKind) {
    let expectedDigest = String(repeating: "d", count: 64)
    var sample = ProvenanceSample(digest: expectedDigest)
    switch kind {
    case .outerRepository: sample.outerRepositoryID = 999
    case .innerRepository: sample.innerRepositoryID = "999"
    case .workflowPath: sample.workflowPath = ".github/workflows/other.yml"
    case .workflowRef: sample.workflowRef = "refs/tags/v0.4.0"
    case .digest: sample.digest = String(repeating: "e", count: 64)
    case .eventName: sample.eventName = "workflow_dispatch"
    }
    #expect(throws: UpdateCheck.Failure.noAttestation) {
        try UpdateCheck.verifyAttestation(
            data: provenanceJSON(sample), expectedDigest: expectedDigest, expectedTag: "v0.5.0",
            expectedAssetName: "Polycop-0.5.0.dmg")
    }
}

@Test func missingRemoteAttestationThrowsNoAttestation() async throws {
    let digest = String(repeating: "f", count: 64)
    let missingPath = "/attestations-\(UUID().uuidString)"
    let url = try stubURL(path: missingPath)
    let configuration = AttestationStubProtocol.register(for: missingPath) { (404, Data()) }
    defer { AttestationStubProtocol.unregister(missingPath) }
    await #expect(throws: UpdateCheck.Failure.noAttestation) {
        try await UpdateCheck.checkAttestation(
            forDigest: digest,
            tag: "v0.5.0",
            assetName: "Polycop-0.5.0.dmg",
            url: url,
            configuration: configuration)
    }
}

private func stubURL(host: String = "stub.invalid", path: String) throws -> URL {
    var components = URLComponents()
    components.scheme = "https"
    components.host = host
    components.path = path
    return try #require(components.url)
}

private struct ProvenanceSample {
    var outerRepositoryID = UpdateCheck.repositoryID
    var innerRepositoryID = String(UpdateCheck.repositoryID)
    var digest = String(repeating: "c", count: 64)
    var assetName = "Polycop-0.5.0.dmg"
    var workflowPath = UpdateCheck.releaseWorkflowPath
    var workflowRef = "refs/tags/v0.5.0"
    var eventName = "push"
}

private func provenanceJSON(_ sample: ProvenanceSample) -> Data {
    let statement: [String: Any] = [
        "_type": "https://in-toto.io/Statement/v1",
        "predicateType": "https://slsa.dev/provenance/v1",
        "subject": [
            [
                "name": sample.assetName,
                "digest": ["sha256": sample.digest],
            ]
        ],
        "predicate": [
            "buildDefinition": [
                "buildType": "https://actions.github.io/buildtypes/workflow/v1",
                "externalParameters": [
                    "workflow": [
                        "ref": sample.workflowRef,
                        "path": sample.workflowPath,
                    ]
                ],
                "internalParameters": [
                    "github": [
                        "repository_id": sample.innerRepositoryID,
                        "event_name": sample.eventName,
                    ]
                ],
            ]
        ],
    ]
    let statementData = (try? JSONSerialization.data(withJSONObject: statement)) ?? Data()
    let wrapper: [String: Any] = [
        "attestations": [
            [
                "repository_id": sample.outerRepositoryID,
                "bundle": [
                    "dsseEnvelope": [
                        "payloadType": "application/vnd.in-toto+json",
                        "payload": statementData.base64EncodedString(),
                    ]
                ],
            ]
        ]
    ]
    return (try? JSONSerialization.data(withJSONObject: wrapper)) ?? Data()
}

private final class AttestationStubProtocol: URLProtocol, @unchecked Sendable {
    private static let handlers = OSAllocatedUnfairLock(
        initialState: [String: @Sendable () -> (Int, Data)]())

    static func register(
        for path: String, handler: @escaping @Sendable () -> (Int, Data)
    ) -> URLSessionConfiguration {
        handlers.withLock { $0[path] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AttestationStubProtocol.self]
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
        let (status, body) = handler?() ?? (404, Data())
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
