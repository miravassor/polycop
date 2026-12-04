// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

nonisolated extension UpdateCheck {
    /// Only a release page on GitHub is ever opened from the answer, under
    /// whatever name the repository has by then.
    static func release(from data: Data) throws -> Release {
        let raw = try JSONDecoder().decode(RawRelease.self, from: data)
        guard isTrustedGitHubURL(raw.page, expectedMiddle: ["releases", "tag", raw.tag], count: 5)
        else {
            throw Failure.unexpectedPage
        }
        let version = raw.tag.hasPrefix("v") ? String(raw.tag.dropFirst()) : raw.tag
        let asset = selectDiskImage(in: raw.assets ?? [], tag: raw.tag, version: version)
        return Release(tag: raw.tag, page: raw.page, body: raw.body ?? "", asset: asset)
    }

    private struct RawRelease: Decodable {
        let tag: String
        let page: URL
        let body: String?
        let assets: [RawAsset]?

        enum CodingKeys: String, CodingKey {
            case tag = "tag_name"
            case page = "html_url"
            case body
            case assets
        }
    }

    private struct RawAsset: Decodable {
        let name: String
        let size: Int64
        let digest: String?
        let downloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case size
            case digest
            case downloadURL = "browser_download_url"
        }
    }

    private static func selectDiskImage(
        in assets: [RawAsset], tag: String, version: String
    ) -> Asset? {
        let imageName = "Polycop-\(version).dmg"
        guard let image = assets.first(where: { $0.name == imageName }),
            image.size > 0,
            isTrustedGitHubURL(
                image.downloadURL, expectedMiddle: ["releases", "download", tag, imageName],
                count: 6)
        else {
            return nil
        }
        let checksumName = "\(imageName).sha256"
        let checksumURL = assets.first(where: { $0.name == checksumName }).flatMap { entry in
            isTrustedGitHubURL(
                entry.downloadURL, expectedMiddle: ["releases", "download", tag, checksumName],
                count: 6) ? entry.downloadURL : nil
        }
        let signatureName = "\(imageName).sig"
        let signatureMatches = assets.filter { $0.name == signatureName }
        let signatureURL: URL? =
            if signatureMatches.count == 1, let entry = signatureMatches.first,
                entry.size > 0, entry.size <= Int64(UpdateSignature.maxFileSize),
                isTrustedGitHubURL(
                    entry.downloadURL,
                    expectedMiddle: ["releases", "download", tag, signatureName],
                    count: 6)
            {
                entry.downloadURL
            } else {
                nil
            }
        return Asset(
            name: image.name,
            size: image.size,
            sha256: parseDigest(image.digest),
            downloadURL: image.downloadURL,
            checksumURL: checksumURL,
            signatureURL: signatureURL)
    }

    private static func isTrustedGitHubURL(
        _ url: URL, expectedMiddle: [String], count: Int
    ) -> Bool {
        guard url.scheme == "https", url.host() == "github.com",
            url.user == nil, url.port == nil, url.query == nil, url.fragment == nil
        else {
            return false
        }
        let parts = url.path().split(separator: "/").map(String.init)
        guard parts.count == count else { return false }
        return Array(parts.dropFirst(2)) == expectedMiddle
    }

    static func parseDigest(_ raw: String?) -> String? {
        guard let raw, raw.hasPrefix("sha256:") else { return nil }
        let hex = String(raw.dropFirst("sha256:".count)).lowercased()
        return hex.count == 64 && hex.allSatisfy(\.isHexDigit) ? hex : nil
    }

    static func trimmedNotes(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        let kept: ArraySlice<Substring> =
            if let footerIndex = lines.firstIndex(where: {
                $0.trimmingCharacters(in: .whitespaces) == "### Files"
            }) {
                lines[..<footerIndex]
            } else {
                lines[...]
            }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func attestationsURL(forDigest digest: String) -> URL? {
        URL(
            string:
                "https://api.github.com/repositories/\(repositoryID)/attestations/sha256:\(digest)?predicate_type=https://slsa.dev/provenance/v1"
        )
    }

    /// Resolves the expected SHA-256 digest of a release disk image from its
    /// API field, or falls back to the release's `.dmg.sha256` asset.
    static func resolveDigest(
        for asset: Asset,
        configuration: URLSessionConfiguration = ModelDownloader.configuration
    ) async throws -> String {
        if let sha256 = asset.sha256 { return sha256 }
        guard let checksumURL = asset.checksumURL else { throw Failure.missingChecksum }
        return try await fetchChecksum(
            from: checksumURL, expectedName: asset.name, configuration: configuration)
    }

    struct SmallAssetTooLarge: Error {}

    /// Downloads a small sidecar asset (`.sha256` or `.sig`) over an ephemeral
    /// session with fixed headers, restricting redirects to GitHub release
    /// hosts and aborting once `maxBytes` would be exceeded. `allowsTestHosts`
    /// is for loopback tests only.
    static func fetchSmallAsset(
        from url: URL,
        maxBytes: Int,
        configuration: URLSessionConfiguration = ModelDownloader.configuration,
        allowsTestHosts: Bool = false
    ) async throws -> Data {
        guard UpdateInstaller.isTrustedDownloadURL(url, allowsTestHosts: allowsTestHosts) else {
            throw Failure.unexpectedPage
        }
        let delegate = GitHubAssetRedirectDelegate(allowsTestHosts: allowsTestHosts)
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(
            for: ModelDownloader.request(for: url), delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if (300..<400).contains(http.statusCode) { throw Failure.unexpectedPage }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.unavailable(http.statusCode)
        }
        if http.expectedContentLength > Int64(maxBytes) {
            throw SmallAssetTooLarge()
        }
        var data = Data()
        data.reserveCapacity(maxBytes)
        for try await byte in bytes {
            if data.count >= maxBytes { throw SmallAssetTooLarge() }
            data.append(byte)
        }
        return data
    }

    /// Downloads and parses a `.sha256` sidecar file, blocking untrusted
    /// redirects and stripping OS headers on redirects. `allowsTestHosts` is for
    /// loopback tests only.
    static func fetchChecksum(
        from url: URL,
        expectedName: String,
        configuration: URLSessionConfiguration = ModelDownloader.configuration,
        allowsTestHosts: Bool = false
    ) async throws -> String {
        do {
            let data = try await fetchSmallAsset(
                from: url, maxBytes: 4096, configuration: configuration,
                allowsTestHosts: allowsTestHosts)
            guard let parsed = parseChecksumFile(data, expectedName: expectedName) else {
                throw Failure.missingChecksum
            }
            return parsed
        } catch is SmallAssetTooLarge {
            throw Failure.missingChecksum
        }
    }

    static func parseChecksumFile(_ data: Data, expectedName: String) -> String? {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines)
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count == 2 else { return nil }
        let hex = tokens[0].lowercased()
        guard hex.count == 64, hex.allSatisfy(\.isHexDigit) else { return nil }
        let filename = tokens[1].hasPrefix("*") ? String(tokens[1].dropFirst()) : tokens[1]
        return filename == expectedName ? hex : nil
    }

    /// Queries GitHub's artifact attestations endpoint to confirm `digest` was
    /// produced for `tag` and `assetName` by `.github/workflows/release.yml` on
    /// repository `1374799774`.
    static func checkAttestation(
        forDigest digest: String,
        tag: String,
        assetName: String,
        url: URL? = nil,
        configuration: URLSessionConfiguration = ModelDownloader.configuration
    ) async throws {
        guard let endpoint = url ?? attestationsURL(forDigest: digest) else {
            throw Failure.noAttestation
        }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request(for: endpoint))
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if http.statusCode == 404 { throw Failure.noAttestation }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.unavailable(http.statusCode)
        }
        try verifyAttestation(
            data: data, expectedDigest: digest, expectedTag: tag, expectedAssetName: assetName)
    }

    static func verifyAttestation(
        data: Data,
        expectedDigest: String,
        expectedTag: String,
        expectedAssetName: String
    ) throws {
        let normalizedDigest = expectedDigest.lowercased()
        guard let list = try? JSONDecoder().decode(AttestationList.self, from: data) else {
            throw Failure.noAttestation
        }
        let valid = list.attestations.contains { entry in
            isValidProvenance(
                entry, expectedDigest: normalizedDigest, expectedTag: expectedTag,
                expectedAssetName: expectedAssetName)
        }
        guard valid else { throw Failure.noAttestation }
    }

    private static func isValidProvenance(
        _ entry: AttestationEntry,
        expectedDigest: String,
        expectedTag: String,
        expectedAssetName: String
    ) -> Bool {
        guard entry.repositoryId == repositoryID else { return false }
        let envelope = entry.bundle.dsseEnvelope
        guard envelope.payloadType == "application/vnd.in-toto+json",
            let payloadData = Data(base64Encoded: envelope.payload),
            let statement = try? JSONDecoder().decode(InTotoStatement.self, from: payloadData)
        else {
            return false
        }
        guard statement.type == "https://in-toto.io/Statement/v1",
            statement.predicateType == "https://slsa.dev/provenance/v1"
        else {
            return false
        }
        let matchesSubject = statement.subject.contains { subject in
            subject.digest["sha256"]?.lowercased() == expectedDigest
                && (subject.name == nil || subject.name == expectedAssetName)
        }
        guard matchesSubject else { return false }
        let build = statement.predicate.buildDefinition
        return build.buildType == "https://actions.github.io/buildtypes/workflow/v1"
            && build.externalParameters.workflow.path == releaseWorkflowPath
            && build.externalParameters.workflow.ref == "refs/tags/\(expectedTag)"
            && build.internalParameters.github.repositoryId == String(repositoryID)
            && build.internalParameters.github.eventName == "push"
    }

    private struct AttestationList: Decodable {
        let attestations: [AttestationEntry]
    }

    private struct AttestationEntry: Decodable {
        let repositoryId: Int
        let bundle: AttestationBundle

        enum CodingKeys: String, CodingKey {
            case repositoryId = "repository_id"
            case bundle
        }
    }

    private struct AttestationBundle: Decodable {
        let dsseEnvelope: DSSEEnvelope
    }

    private struct DSSEEnvelope: Decodable {
        let payloadType: String
        let payload: String
    }

    private struct InTotoStatement: Decodable {
        let type: String
        let predicateType: String
        let subject: [InTotoSubject]
        let predicate: SLSAPredicate

        enum CodingKeys: String, CodingKey {
            case type = "_type"
            case predicateType
            case subject
            case predicate
        }
    }

    private struct InTotoSubject: Decodable {
        let name: String?
        let digest: [String: String]
    }

    private struct SLSAPredicate: Decodable {
        let buildDefinition: BuildDefinition
    }

    private struct BuildDefinition: Decodable {
        let buildType: String
        let externalParameters: ExternalParameters
        let internalParameters: InternalParameters
    }

    private struct ExternalParameters: Decodable {
        let workflow: WorkflowReference
    }

    private struct WorkflowReference: Decodable {
        let ref: String
        let path: String
    }

    private struct InternalParameters: Decodable {
        let github: GitHubInternalParameters
    }

    private struct GitHubInternalParameters: Decodable {
        let repositoryId: String
        let eventName: String

        enum CodingKeys: String, CodingKey {
            case repositoryId = "repository_id"
            case eventName = "event_name"
        }
    }

    private final class GitHubAssetRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        private let allowsTestHosts: Bool

        init(allowsTestHosts: Bool) {
            self.allowsTestHosts = allowsTestHosts
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard let target = request.url,
                UpdateInstaller.isTrustedDownloadURL(target, allowsTestHosts: allowsTestHosts)
            else {
                completionHandler(nil)
                return
            }
            completionHandler(ModelDownloader.request(for: target))
        }
    }
}
