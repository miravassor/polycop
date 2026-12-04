// SPDX-License-Identifier: GPL-3.0-or-later

import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import LocalAuthentication
import Security

@main
enum ReleaseSignerCLI {
    private static let seKeyFormat = "polycop-se-key-v1"
    private static let backupKeyFormat = "polycop-backup-key-v1"
    private static let backupKDF = "pbkdf2-hmac-sha256"
    private static let backupCipher = "aes-256-gcm"
    private static let backupIterations: UInt32 = 600_000
    private static let backupSaltByteCount = 32
    private static let minPassphraseLength = 16

    struct SecureEnclaveKeyEnvelope: Codable {
        let format: String
        let algorithm: String
        let accessControl: String
        let publicKeyDER: String
        let dataRepresentation: String
    }

    struct BackupKeyEnvelope: Codable {
        let format: String
        let algorithm: String
        let kdf: String
        let iterations: UInt32
        let salt: String
        let cipher: String
        let publicKeyDER: String
        let sealedBox: String
    }

    private struct FormatHeader: Decodable {
        let format: String
    }

    private struct RepoInfo: Decodable {
        let id: Int
    }

    private struct LatestRelease: Decodable {
        let tagName: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
        }
    }

    private struct DraftRelease: Decodable {
        let isDraft: Bool
        let tagName: String
        let assets: [DraftAsset]
    }

    private struct DraftAsset: Decodable {
        let name: String
        let size: Int64
    }

    private struct AttestationEntry: Decodable {
        let verificationResult: VerificationResult
    }

    private struct VerificationResult: Decodable {
        let signature: AttestationSignature
        let statement: AttestationStatement
    }

    private struct AttestationSignature: Decodable {
        let certificate: AttestationCertificate
    }

    private struct AttestationCertificate: Decodable {
        let sourceRepositoryIdentifier: String
        let sourceRepositoryRef: String
        let sourceRepositoryDigest: String
        let buildTrigger: String
        let runnerEnvironment: String
    }

    private struct AttestationStatement: Decodable {
        let subject: [AttestationSubject]
    }

    private struct AttestationSubject: Decodable {
        let name: String?
        let digest: [String: String]
    }

    enum CLIError: LocalizedError {
        case usage(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .usage(let message), .failed(let message): message
            }
        }
    }

    static func main() {
        do {
            try run(arguments: Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func run(arguments: [String]) throws {
        guard let command = arguments.first else {
            throw CLIError.usage(
                "Usage: polycop-release-sign <keygen|inspect-draft|sign-draft> ...")
        }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "keygen": try runKeygen(args: rest)
        case "inspect-draft": try runInspectDraft(args: rest)
        case "sign-draft": try runSignDraft(args: rest)
        default: throw CLIError.usage("Unknown command: \(command)")
        }
    }

    private static func runKeygen(args: [String]) throws {
        var mode: String?
        var outputPath: String?
        var forbiddenRoot: String?
        var allowPasscode = false
        var passphraseFD: Int32?
        var index = 0
        while index < args.count {
            switch args[index] {
            case "--primary":
                guard mode == nil, index + 1 < args.count else {
                    throw CLIError.usage("Pass one of --primary <path> or --backup <path>.")
                }
                mode = "primary"
                outputPath = args[index + 1]
                index += 2
            case "--backup":
                guard mode == nil, index + 1 < args.count else {
                    throw CLIError.usage("Pass one of --primary <path> or --backup <path>.")
                }
                mode = "backup"
                outputPath = args[index + 1]
                index += 2
            case "--forbid-under":
                guard index + 1 < args.count else {
                    throw CLIError.usage("Missing value for --forbid-under.")
                }
                forbiddenRoot = args[index + 1]
                index += 2
            case "--user-presence":
                allowPasscode = true
                index += 1
            case "--passphrase-fd":
                // For automated tests only; interactive callers read from /dev/tty.
                guard index + 1 < args.count, let fd = Int32(args[index + 1]), fd >= 0 else {
                    throw CLIError.usage("Invalid --passphrase-fd value.")
                }
                passphraseFD = fd
                index += 2
            default:
                throw CLIError.usage("Unknown option: \(args[index])")
            }
        }
        guard let mode, let outputPath else {
            throw CLIError.usage("Pass --primary <path> or --backup <path>.")
        }
        if let forbiddenRoot {
            let root = canonicalPath(forbiddenRoot)
            let target = canonicalPath(outputPath)
            if target == root || target.hasPrefix(root + "/") {
                throw CLIError.failed("refusing to store a signing key inside the repository.")
            }
        }
        let outputURL = URL(fileURLWithPath: outputPath)
        if mode == "primary" {
            guard passphraseFD == nil else {
                throw CLIError.usage("--passphrase-fd applies only to --backup.")
            }
            try generatePrimaryKey(at: outputURL, allowPasscode: allowPasscode)
        } else {
            guard !allowPasscode else {
                throw CLIError.usage("--user-presence applies only to --primary.")
            }
            try generateBackupKey(at: outputURL, passphraseFD: passphraseFD)
        }
    }

    private static func runInspectDraft(args: [String]) throws {
        var repoJSONPath: String?
        var latestJSONPath: String?
        var releaseJSONPath: String?
        var expectedRepoID: Int?
        var tag: String?
        var index = 0
        while index < args.count {
            let flag = args[index]
            guard index + 1 < args.count else { throw CLIError.usage("Missing value for \(flag).") }
            let value = args[index + 1]
            switch flag {
            case "--repo-json": repoJSONPath = value
            case "--latest-json": latestJSONPath = value
            case "--release-json": releaseJSONPath = value
            case "--expected-repo-id": expectedRepoID = Int(value)
            case "--tag": tag = value
            default: throw CLIError.usage("Unknown option: \(flag)")
            }
            index += 2
        }
        guard let repoJSONPath, let latestJSONPath, let releaseJSONPath, let tag else {
            throw CLIError.usage("Missing required arguments for inspect-draft.")
        }
        let repoInfo = try JSONDecoder().decode(
            RepoInfo.self, from: try Data(contentsOf: URL(fileURLWithPath: repoJSONPath)))
        guard repoInfo.id > 0 else {
            throw CLIError.failed("could not resolve repository ID.")
        }
        if let expectedRepoID, repoInfo.id != expectedRepoID {
            throw CLIError.failed(
                "repository ID mismatch (expected \(expectedRepoID), got \(repoInfo.id)).")
        }
        let latest = try JSONDecoder().decode(
            LatestRelease.self, from: try Data(contentsOf: URL(fileURLWithPath: latestJSONPath)))
        guard isPlainReleaseTag(latest.tagName), latest.tagName != tag else {
            throw CLIError.failed(
                "unexpected last published release tag '\(latest.tagName)' for draft \(tag).")
        }
        let release = try JSONDecoder().decode(
            DraftRelease.self, from: try Data(contentsOf: URL(fileURLWithPath: releaseJSONPath)))
        guard release.isDraft else {
            throw CLIError.failed(
                "release \(tag) is not a draft; refusing to sign a published release.")
        }
        guard release.tagName == tag else {
            throw CLIError.failed(
                "release tag mismatch (expected \(tag), got \(release.tagName)).")
        }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let dmgName = "Polycop-\(version).dmg"
        let shaName = "\(dmgName).sha256"
        let sigName = "\(dmgName).sig"
        let dmgs = release.assets.filter { $0.name == dmgName }
        guard dmgs.count == 1, let dmg = dmgs.first, dmg.size > 0 else {
            throw CLIError.failed(
                "expected exactly one valid \(dmgName) asset in draft \(tag), found \(dmgs.count)."
            )
        }
        let sigs = release.assets.filter { $0.name == sigName }
        guard sigs.count <= 1 else {
            throw CLIError.failed("draft \(tag) has duplicate \(sigName) assets.")
        }
        let hasSHA = release.assets.contains { $0.name == shaName }
        let hasSig = !sigs.isEmpty
        print("\(repoInfo.id) \(dmg.size) \(hasSHA ? 1 : 0) \(hasSig ? 1 : 0) \(latest.tagName)")
    }

    private struct SignDraftOptions {
        var keyPath: String?
        var repoID: Int?
        var tag: String?
        var commit: String?
        var dmgPath: String?
        var expectedSize: Int64?
        var sha256FilePath: String?
        var attestationPath: String?
        var tagSignatureSwiftPath: String?
        var prevSignatureSwiftPath: String?
        var existingSigPath: String?
        var outputPath: String?
        var clobber = false
        var passphraseFD: Int32?
        var nonInteractive = false
    }

    private static func parseSignDraftOptions(_ args: [String]) throws -> SignDraftOptions {
        var options = SignDraftOptions()
        var index = 0
        while index < args.count {
            let flag = args[index]
            switch flag {
            case "--clobber":
                options.clobber = true
                index += 1
                continue
            case "--non-interactive":
                options.nonInteractive = true
                index += 1
                continue
            default:
                break
            }
            guard index + 1 < args.count else { throw CLIError.usage("Missing value for \(flag).") }
            let value = args[index + 1]
            switch flag {
            case "--key": options.keyPath = value
            case "--repo-id": options.repoID = Int(value)
            case "--tag": options.tag = value
            case "--commit": options.commit = value
            case "--dmg": options.dmgPath = value
            case "--expected-size": options.expectedSize = Int64(value)
            case "--sha256-file": options.sha256FilePath = value
            case "--attestation-json": options.attestationPath = value
            case "--tag-signature-swift": options.tagSignatureSwiftPath = value
            case "--prev-signature-swift": options.prevSignatureSwiftPath = value
            case "--existing-sig": options.existingSigPath = value
            case "--output": options.outputPath = value
            case "--passphrase-fd":
                // For automated tests only; interactive callers read from /dev/tty.
                guard let fd = Int32(value), fd >= 0 else {
                    throw CLIError.usage("Invalid --passphrase-fd value.")
                }
                options.passphraseFD = fd
            default:
                throw CLIError.usage("Unknown option: \(flag)")
            }
            index += 2
        }
        return options
    }

    private static func runSignDraft(args: [String]) throws {
        let options = try parseSignDraftOptions(args)
        guard let keyPath = options.keyPath,
            let repoID = options.repoID,
            let tag = options.tag,
            let commit = options.commit,
            let dmgPath = options.dmgPath,
            let expectedSize = options.expectedSize,
            let attestationPath = options.attestationPath,
            let tagSignatureSwiftPath = options.tagSignatureSwiftPath,
            let outputPath = options.outputPath
        else {
            throw CLIError.usage("Missing required arguments for sign-draft.")
        }

        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let dmgName = "Polycop-\(version).dmg"
        let localSHA256 = try verifyDiskImageAndAttestation(
            dmgURL: URL(fileURLWithPath: dmgPath),
            dmgName: dmgName,
            expectedSize: expectedSize,
            sha256FilePath: options.sha256FilePath,
            attestationPath: attestationPath,
            repoID: repoID,
            tag: tag,
            commit: commit)

        let statement = UpdateSignature.Statement(
            repositoryID: repoID,
            tag: tag,
            version: version,
            assetName: dmgName,
            assetSize: expectedSize,
            sha256: localSHA256)
        let payload = try statement.canonicalData()

        let tagKeys = try parsePinnedKeys(
            fromSwiftFile: URL(fileURLWithPath: tagSignatureSwiftPath), label: tag)
        let prevKeys: [P256.Signing.PublicKey]
        if let prevPath = options.prevSignatureSwiftPath {
            prevKeys = try parsePinnedKeys(
                fromSwiftFile: URL(fileURLWithPath: prevPath), label: "last published release")
        } else {
            prevKeys = tagKeys
        }

        let keyData = try Data(contentsOf: URL(fileURLWithPath: keyPath))
        let signerPublicKey = try readPublicKey(fromKeyData: keyData)
        let existingPrefix = try validateSigningPolicy(
            signerPublicKey: signerPublicKey,
            statement: statement,
            payload: payload,
            tagKeys: tagKeys,
            prevKeys: prevKeys,
            existingSigPath: options.clobber ? nil : options.existingSigPath)

        print("Verified draft release before signing:")
        print("  Repository ID: \(repoID)")
        print("  Tag:           \(tag) (version \(version))")
        print("  Commit:        \(commit)")
        print("  Asset:         \(dmgName) (\(expectedSize) bytes)")
        print("  SHA-256:       \(localSHA256)")
        print("  Signer key:    \(UpdateSignature.fingerprint(of: signerPublicKey))")

        let signature = try signPayload(
            keyData: keyData,
            expectedPublicKey: signerPublicKey,
            payload: payload,
            tag: tag,
            passphraseFD: options.passphraseFD,
            nonInteractive: options.nonInteractive)
        let combined = existingPrefix + UpdateSignature.formatSignature(signature)
        let combinedData = Data(combined.utf8)
        guard combinedData.count <= UpdateSignature.maxFileSize else {
            throw CLIError.failed(
                "combined signature file exceeds \(UpdateSignature.maxFileSize) bytes.")
        }
        try UpdateSignature.verify(
            signatureData: combinedData, statement: statement, keys: prevKeys)
        try writePublicFile(combinedData, to: URL(fileURLWithPath: outputPath))
        print("Signed \(dmgName) with key \(UpdateSignature.fingerprint(of: signerPublicKey))")
    }

    private static func verifyDiskImageAndAttestation(
        dmgURL: URL,
        dmgName: String,
        expectedSize: Int64,
        sha256FilePath: String?,
        attestationPath: String,
        repoID: Int,
        tag: String,
        commit: String
    ) throws -> String {
        let actualSize = Int64((try dmgURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
        guard actualSize == expectedSize else {
            throw CLIError.failed(
                "downloaded \(dmgName) size (\(actualSize)) does not match draft metadata (\(expectedSize))."
            )
        }
        let localSHA256 = try sha256Hex(of: dmgURL)
        if let sha256FilePath {
            let sidecarData = try Data(contentsOf: URL(fileURLWithPath: sha256FilePath))
            guard parseChecksumSidecar(sidecarData, expectedName: dmgName) == localSHA256 else {
                throw CLIError.failed(".sha256 sidecar does not match downloaded disk image.")
            }
        }
        let attestationData = try Data(contentsOf: URL(fileURLWithPath: attestationPath))
        let entries = try JSONDecoder().decode([AttestationEntry].self, from: attestationData)
        let expectedRef = "refs/tags/\(tag)"
        let matched = entries.contains { entry in
            let cert = entry.verificationResult.signature.certificate
            let certOK =
                cert.sourceRepositoryIdentifier == String(repoID)
                && cert.sourceRepositoryRef == expectedRef
                && cert.sourceRepositoryDigest == commit
                && cert.buildTrigger == "push"
                && cert.runnerEnvironment == "github-hosted"
            let subjectOK = entry.verificationResult.statement.subject.contains { subject in
                subject.digest["sha256"]?.lowercased() == localSHA256
                    && (subject.name == nil || subject.name == dmgName)
            }
            return certOK && subjectOK
        }
        guard matched else {
            throw CLIError.failed(
                "verified attestation did not match repository ID, tag, local commit, push event, hosted runner, and digest."
            )
        }
        return localSHA256
    }

    private static func validateSigningPolicy(
        signerPublicKey: P256.Signing.PublicKey,
        statement: UpdateSignature.Statement,
        payload: Data,
        tagKeys: [P256.Signing.PublicKey],
        prevKeys: [P256.Signing.PublicKey],
        existingSigPath: String?
    ) throws -> String {
        let signerDER = signerPublicKey.derRepresentation
        let inPrev = prevKeys.contains { $0.derRepresentation == signerDER }
        let inTag = tagKeys.contains { $0.derRepresentation == signerDER }
        guard let existingSigPath else {
            guard inPrev else {
                throw CLIError.failed(
                    "signing key is not pinned in the last published release that ships the updater."
                )
            }
            return ""
        }
        let existingURL = URL(fileURLWithPath: existingSigPath)
        let existingData = try Data(contentsOf: existingURL)
        let existingSignatures = try UpdateSignature.parseSignatures(existingData)
        let alreadySigned = existingSignatures.contains {
            signerPublicKey.isValidSignature($0, for: payload)
        }
        if alreadySigned {
            throw CLIError.failed(
                "this key has already signed this draft (pass --clobber to replace the signature file)."
            )
        }
        let existingVerifiesPrev =
            (try? UpdateSignature.verify(
                signatureData: existingData, statement: statement, keys: prevKeys)) != nil
        guard inPrev || (existingVerifiesPrev && inTag) else {
            throw CLIError.failed(
                "signing key is not pinned in the last published release (sign with a key pinned by that release first)."
            )
        }
        let existingText = String(decoding: existingData, as: UTF8.self)
        return existingText.hasSuffix("\n") ? existingText : existingText + "\n"
    }

    private static func parsePinnedKeys(
        fromSwiftFile url: URL, label: String
    ) throws -> [P256.Signing.PublicKey] {
        let source = try String(contentsOf: url, encoding: .utf8)
        let encoded = try extractPinnedKeyLiterals(fromSwiftSource: source, label: label)
        guard encoded.count == 2 else {
            throw CLIError.failed(
                "UpdateSignature.pinnedPublicKeys at \(label) must pin exactly 2 keys (found \(encoded.count))."
            )
        }
        let keys = try UpdateSignature.parsePublicKeys(encoded)
        guard Set(keys.map(\.derRepresentation)).count == 2 else {
            throw CLIError.failed(
                "UpdateSignature.pinnedPublicKeys at \(label) must pin 2 distinct keys.")
        }
        return keys
    }

    private static func extractPinnedKeyLiterals(
        fromSwiftSource source: String, label: String
    ) throws -> [String] {
        let stripped = stripSwiftComments(source)
        let pattern = #"static\s+let\s+pinnedPublicKeys(?:\s*:\s*\[\s*String\s*\])?\s*="#
        let regex = try NSRegularExpression(pattern: pattern)
        let nsRange = NSRange(stripped.startIndex..., in: stripped)
        let matches = regex.matches(in: stripped, range: nsRange)
        guard matches.count == 1, let match = matches.first,
            let matchRange = Range(match.range, in: stripped)
        else {
            throw CLIError.failed(
                "could not find a single UpdateSignature.pinnedPublicKeys declaration at \(label)."
            )
        }
        var cursor = matchRange.upperBound
        while cursor < stripped.endIndex, stripped[cursor].isWhitespace {
            cursor = stripped.index(after: cursor)
        }
        guard cursor < stripped.endIndex, stripped[cursor] == "[" else {
            throw CLIError.failed(
                "UpdateSignature.pinnedPublicKeys at \(label) must be an array literal.")
        }
        cursor = stripped.index(after: cursor)
        var literals: [String] = []
        while cursor < stripped.endIndex {
            let char = stripped[cursor]
            if char.isWhitespace || char == "," {
                cursor = stripped.index(after: cursor)
                continue
            }
            if char == "]" {
                return literals
            }
            guard char == "\"" else {
                throw CLIError.failed(
                    "unexpected token in UpdateSignature.pinnedPublicKeys at \(label).")
            }
            cursor = stripped.index(after: cursor)
            var value = ""
            while cursor < stripped.endIndex, stripped[cursor] != "\"" {
                let current = stripped[cursor]
                guard current != "\\", current != "\n", current != "\r" else {
                    throw CLIError.failed(
                        "invalid string literal in UpdateSignature.pinnedPublicKeys at \(label).")
                }
                value.append(current)
                cursor = stripped.index(after: cursor)
            }
            guard cursor < stripped.endIndex, stripped[cursor] == "\"" else {
                throw CLIError.failed(
                    "unterminated string literal in UpdateSignature.pinnedPublicKeys at \(label).")
            }
            literals.append(value)
            cursor = stripped.index(after: cursor)
        }
        throw CLIError.failed(
            "unterminated UpdateSignature.pinnedPublicKeys array at \(label).")
    }

    private static func stripSwiftComments(_ source: String) -> String {
        var result = ""
        result.reserveCapacity(source.count)
        let chars = Array(source)
        var i = 0
        var inString = false
        while i < chars.count {
            let c = chars[i]
            if inString {
                result.append(c)
                if c == "\\" && i + 1 < chars.count {
                    i += 1
                    result.append(chars[i])
                } else if c == "\"" {
                    inString = false
                }
                i += 1
            } else if c == "\"" {
                inString = true
                result.append(c)
                i += 1
            } else if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                i += 2
                while i < chars.count && chars[i] != "\n" { i += 1 }
            } else if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                i += 2
                var depth = 1
                while i + 1 < chars.count && depth > 0 {
                    if chars[i] == "/" && chars[i + 1] == "*" {
                        depth += 1
                        i += 2
                    } else if chars[i] == "*" && chars[i + 1] == "/" {
                        depth -= 1
                        i += 2
                    } else {
                        i += 1
                    }
                }
                result.append(" ")
            } else {
                result.append(c)
                i += 1
            }
        }
        return result
    }

    private static func isPlainReleaseTag(_ tag: String) -> Bool {
        guard tag.hasPrefix("v") else { return false }
        let parts = tag.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3
            && parts.allSatisfy {
                !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber)
            }
    }

    private static func generatePrimaryKey(at outputURL: URL, allowPasscode: Bool) throws {
        guard SecureEnclave.isAvailable else {
            throw CLIError.failed("Secure Enclave is not available on this Mac.")
        }
        let flags: SecAccessControlCreateFlags
        let policyLabel: String
        if allowPasscode {
            flags = [.privateKeyUsage, .userPresence]
            policyLabel = "user-presence"
        } else {
            let check = LAContext()
            var authError: NSError?
            guard
                check.canEvaluatePolicy(
                    .deviceOwnerAuthenticationWithBiometrics, error: &authError)
            else {
                throw CLIError.failed(
                    "Touch ID is unavailable on this Mac. Enroll Touch ID, or pass --user-presence to allow passcode authentication."
                )
            }
            flags = [.privateKeyUsage, .biometryAny]
            policyLabel = "biometry-any"
        }
        var cfError: Unmanaged<CFError>?
        guard
            let accessControl = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &cfError)
        else {
            throw CLIError.failed(
                "Could not create Secure Enclave access control: \(cfError?.takeRetainedValue().localizedDescription ?? "unknown")"
            )
        }
        let privateKey = try SecureEnclave.P256.Signing.PrivateKey(accessControl: accessControl)
        let publicKeyDER = privateKey.publicKey.derRepresentation.base64EncodedString()
        let envelope = SecureEnclaveKeyEnvelope(
            format: seKeyFormat,
            algorithm: UpdateSignature.algorithmName,
            accessControl: policyLabel,
            publicKeyDER: publicKeyDER,
            dataRepresentation: privateKey.dataRepresentation.base64EncodedString())
        try writeExclusiveJSON(envelope, to: outputURL)
        printPublicKeySummary(
            kind: allowPasscode
                ? "Secure Enclave primary key (Touch ID or passcode required)"
                : "Secure Enclave primary key (Touch ID required)",
            keyPath: outputURL.path(percentEncoded: false),
            publicKey: privateKey.publicKey)
    }

    private static func generateBackupKey(at outputURL: URL, passphraseFD: Int32?) throws {
        var passphraseBytes = try readNewPassphrase(fromFD: passphraseFD)
        defer { zeroBytes(&passphraseBytes) }
        guard passphraseBytes.count >= minPassphraseLength else {
            throw CLIError.failed(
                "Passphrase must be at least \(minPassphraseLength) characters long.")
        }

        let privateKey = P256.Signing.PrivateKey()
        var rawPrivateKey = Array(privateKey.rawRepresentation)
        defer { zeroBytes(&rawPrivateKey) }

        var salt = [UInt8](repeating: 0, count: backupSaltByteCount)
        let randomStatus = SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt)
        guard randomStatus == errSecSuccess else {
            throw CLIError.failed("Could not generate random salt (status \(randomStatus)).")
        }

        var derivedKeyBytes = try deriveBackupAESKey(
            passphrase: passphraseBytes, salt: salt, iterations: backupIterations)
        defer { zeroBytes(&derivedKeyBytes) }

        let publicKeyDER = privateKey.publicKey.derRepresentation.base64EncodedString()
        let saltBase64 = Data(salt).base64EncodedString()
        let aad = backupAAD(
            publicKeyDER: publicKeyDER, iterations: backupIterations, saltBase64: saltBase64)
        let sealed = try AES.GCM.seal(
            Data(rawPrivateKey),
            using: SymmetricKey(data: derivedKeyBytes),
            authenticating: aad)
        guard let combined = sealed.combined else {
            throw CLIError.failed("Could not serialize encrypted backup key.")
        }

        let envelope = BackupKeyEnvelope(
            format: backupKeyFormat,
            algorithm: UpdateSignature.algorithmName,
            kdf: backupKDF,
            iterations: backupIterations,
            salt: saltBase64,
            cipher: backupCipher,
            publicKeyDER: publicKeyDER,
            sealedBox: combined.base64EncodedString())
        try writeExclusiveJSON(envelope, to: outputURL)
        printPublicKeySummary(
            kind: "Encrypted offline backup key",
            keyPath: outputURL.path(percentEncoded: false),
            publicKey: privateKey.publicKey)
    }

    private static func readPublicKey(fromKeyData data: Data) throws -> P256.Signing.PublicKey {
        let header = try JSONDecoder().decode(FormatHeader.self, from: data)
        switch header.format {
        case seKeyFormat:
            let envelope = try JSONDecoder().decode(SecureEnclaveKeyEnvelope.self, from: data)
            let expected = try parseSinglePublicKey(envelope.publicKeyDER)
            guard let rep = Data(base64Encoded: envelope.dataRepresentation) else {
                throw CLIError.failed("Invalid Secure Enclave key data.")
            }
            let context = LAContext()
            context.interactionNotAllowed = true
            let loaded = try SecureEnclave.P256.Signing.PrivateKey(
                dataRepresentation: rep, authenticationContext: context)
            guard loaded.publicKey.derRepresentation == expected.derRepresentation else {
                throw CLIError.failed("Secure Enclave key does not match its stored public key.")
            }
            return expected
        case backupKeyFormat:
            let envelope = try JSONDecoder().decode(BackupKeyEnvelope.self, from: data)
            return try parseSinglePublicKey(envelope.publicKeyDER)
        default:
            throw CLIError.failed("Unsupported key format: \(header.format)")
        }
    }

    private static func signPayload(
        keyData: Data,
        expectedPublicKey: P256.Signing.PublicKey,
        payload: Data,
        tag: String,
        passphraseFD: Int32?,
        nonInteractive: Bool
    ) throws -> P256.Signing.ECDSASignature {
        let header = try JSONDecoder().decode(FormatHeader.self, from: keyData)
        switch header.format {
        case seKeyFormat:
            return try signWithSecureEnclaveKey(
                keyData: keyData, expectedPublicKey: expectedPublicKey, payload: payload, tag: tag,
                nonInteractive: nonInteractive)
        case backupKeyFormat:
            return try signWithBackupKey(
                keyData: keyData, expectedPublicKey: expectedPublicKey, payload: payload,
                passphraseFD: passphraseFD)
        default:
            throw CLIError.failed("Unsupported key format: \(header.format)")
        }
    }

    private static func signWithSecureEnclaveKey(
        keyData: Data,
        expectedPublicKey: P256.Signing.PublicKey,
        payload: Data,
        tag: String,
        nonInteractive: Bool
    ) throws -> P256.Signing.ECDSASignature {
        let envelope = try JSONDecoder().decode(SecureEnclaveKeyEnvelope.self, from: keyData)
        guard envelope.algorithm == UpdateSignature.algorithmName,
            let rep = Data(base64Encoded: envelope.dataRepresentation)
        else {
            throw CLIError.failed("Invalid Secure Enclave key file.")
        }
        let context = LAContext()
        context.localizedReason = "sign Polycop \(tag)"
        if envelope.accessControl == "biometry-any" {
            context.localizedFallbackTitle = ""
        }
        context.interactionNotAllowed = nonInteractive
        let privateKey = try SecureEnclave.P256.Signing.PrivateKey(
            dataRepresentation: rep, authenticationContext: context)
        guard privateKey.publicKey.derRepresentation == expectedPublicKey.derRepresentation else {
            throw CLIError.failed("Secure Enclave key does not match its stored public key.")
        }
        return try privateKey.signature(for: payload)
    }

    private static func signWithBackupKey(
        keyData: Data,
        expectedPublicKey: P256.Signing.PublicKey,
        payload: Data,
        passphraseFD: Int32?
    ) throws -> P256.Signing.ECDSASignature {
        let envelope = try JSONDecoder().decode(BackupKeyEnvelope.self, from: keyData)
        guard envelope.algorithm == UpdateSignature.algorithmName,
            envelope.kdf == backupKDF,
            envelope.cipher == backupCipher,
            envelope.iterations >= backupIterations,
            let salt = Data(base64Encoded: envelope.salt),
            salt.count == backupSaltByteCount,
            salt.base64EncodedString() == envelope.salt,
            let sealedData = Data(base64Encoded: envelope.sealedBox)
        else {
            throw CLIError.failed("Invalid encrypted backup key file.")
        }

        var passphraseBytes = try readSinglePassphrase(
            prompt: "Backup key passphrase: ", fromFD: passphraseFD)
        defer { zeroBytes(&passphraseBytes) }

        var derivedKeyBytes = try deriveBackupAESKey(
            passphrase: passphraseBytes, salt: Array(salt), iterations: envelope.iterations)
        defer { zeroBytes(&derivedKeyBytes) }

        let aad = backupAAD(
            publicKeyDER: envelope.publicKeyDER,
            iterations: envelope.iterations,
            saltBase64: envelope.salt)
        let box = try AES.GCM.SealedBox(combined: sealedData)
        let decrypted: Data
        do {
            decrypted = try AES.GCM.open(
                box, using: SymmetricKey(data: derivedKeyBytes), authenticating: aad)
        } catch {
            throw CLIError.failed(
                "Could not decrypt backup key (wrong passphrase or damaged file).")
        }
        var rawPrivateKey = Array(decrypted)
        defer { zeroBytes(&rawPrivateKey) }

        let privateKey = try P256.Signing.PrivateKey(rawRepresentation: rawPrivateKey)
        guard privateKey.publicKey.derRepresentation == expectedPublicKey.derRepresentation else {
            throw CLIError.failed("Decrypted backup key does not match its stored public key.")
        }
        return try privateKey.signature(for: payload)
    }

    private static func canonicalPath(_ path: String) -> String {
        let absolute = URL(fileURLWithPath: path).standardizedFileURL
        var existing = absolute
        var tail: [String] = []
        let manager = FileManager.default
        while !manager.fileExists(atPath: existing.path(percentEncoded: false)) {
            let name = existing.lastPathComponent
            let parent = existing.deletingLastPathComponent()
            if parent == existing { break }
            tail.append(name)
            existing = parent
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in tail.reversed() {
            resolved.append(path: component)
        }
        return resolved.standardizedFileURL.path(percentEncoded: false)
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func parseChecksumSidecar(_ data: Data, expectedName: String) -> String? {
        guard data.count <= 4096, let text = String(data: data, encoding: .utf8) else { return nil }
        let tokens = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard tokens.count == 2 else { return nil }
        let hex = tokens[0].lowercased()
        guard hex.count == 64,
            hex.unicodeScalars.allSatisfy({
                ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
            })
        else {
            return nil
        }
        let filename = tokens[1].hasPrefix("*") ? String(tokens[1].dropFirst()) : tokens[1]
        return filename == expectedName ? hex : nil
    }

    private static func parseSinglePublicKey(_ derBase64: String) throws -> P256.Signing.PublicKey {
        guard let key = try UpdateSignature.parsePublicKeys([derBase64]).first else {
            throw CLIError.failed("Invalid public key.")
        }
        return key
    }

    private static func deriveBackupAESKey(
        passphrase: [UInt8], salt: [UInt8], iterations: UInt32
    ) throws -> [UInt8] {
        var derived = [UInt8](repeating: 0, count: 32)
        let status = passphrase.withUnsafeBytes { passBuffer in
            salt.withUnsafeBytes { saltBuffer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passBuffer.bindMemory(to: Int8.self).baseAddress,
                    passphrase.count,
                    saltBuffer.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    iterations,
                    &derived,
                    derived.count)
            }
        }
        guard status == kCCSuccess else {
            zeroBytes(&derived)
            throw CLIError.failed("Key derivation failed (status \(status)).")
        }
        return derived
    }

    private static func backupAAD(
        publicKeyDER: String, iterations: UInt32, saltBase64: String
    ) -> Data {
        Data("\(backupKeyFormat)\n\(publicKeyDER)\n\(iterations)\n\(saltBase64)\n".utf8)
    }

    private static func readNewPassphrase(fromFD fd: Int32?) throws -> [UInt8] {
        if let fd {
            return try readLineBytes(fromFD: fd)
        }
        var first = try readTTYPassphrase(prompt: "Backup key passphrase (16+ characters): ")
        var second = try readTTYPassphrase(prompt: "Confirm passphrase: ")
        defer { zeroBytes(&second) }
        guard first == second else {
            zeroBytes(&first)
            throw CLIError.failed("Passphrases did not match.")
        }
        return first
    }

    private static func readSinglePassphrase(prompt: String, fromFD fd: Int32?) throws -> [UInt8] {
        if let fd {
            return try readLineBytes(fromFD: fd)
        }
        return try readTTYPassphrase(prompt: prompt)
    }

    // `memset_s` clears the passphrase and derived-key buffers; intermediate
    // Swift `Data` copies rely on this tool being a short-lived process on the
    // signing Mac.
    private static func readTTYPassphrase(prompt: String) throws -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: 1025)
        defer {
            buffer.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = memset_s(base, raw.count, 0, raw.count)
                }
            }
        }
        let result = prompt.withCString { promptPtr in
            readpassphrase(promptPtr, &buffer, buffer.count, RPP_ECHO_OFF | RPP_REQUIRE_TTY)
        }
        guard result != nil else {
            throw CLIError.failed("Could not read passphrase from terminal (errno \(errno)).")
        }
        let length = strnlen(buffer, buffer.count)
        return buffer.prefix(length).map { UInt8(bitPattern: $0) }
    }

    private static func readLineBytes(fromFD fd: Int32) throws -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(1025)
        var byte: UInt8 = 0
        while true {
            let count = Darwin.read(fd, &byte, 1)
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                zeroBytes(&bytes)
                throw CLIError.failed("Failed reading passphrase (errno \(errno)).")
            }
            if byte == 0x0A { break }
            if byte == 0x0D { continue }
            if bytes.count >= 1024 {
                zeroBytes(&bytes)
                throw CLIError.failed("Passphrase is too long.")
            }
            bytes.append(byte)
        }
        return bytes
    }

    private static func writeExclusiveJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(value)
        data.append(0x0A)

        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = url.path(percentEncoded: false)
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            if errno == EEXIST {
                throw CLIError.failed("Refusing to overwrite existing key file: \(path)")
            }
            throw CLIError.failed("Could not create key file (errno \(errno)).")
        }
        defer { Darwin.close(fd) }
        guard writeAll(data, toFD: fd) else {
            Darwin.unlink(path)
            throw CLIError.failed("Could not write key file.")
        }
    }

    private static func writePublicFile(_ data: Data, to url: URL) throws {
        let path = url.path(percentEncoded: false)
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o644)
        guard fd >= 0 else {
            throw CLIError.failed("Could not write output file (errno \(errno)).")
        }
        defer { Darwin.close(fd) }
        guard writeAll(data, toFD: fd) else {
            throw CLIError.failed("Could not finish writing output file.")
        }
    }

    private static func writeAll(_ data: Data, toFD fd: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
    }

    private static func zeroBytes(_ bytes: inout [UInt8]) {
        guard !bytes.isEmpty else { return }
        bytes.withUnsafeMutableBytes { buffer in
            if let base = buffer.baseAddress {
                _ = memset_s(base, buffer.count, 0, buffer.count)
            }
        }
        bytes.removeAll(keepingCapacity: false)
    }

    private static func printPublicKeySummary(
        kind: String, keyPath: String, publicKey: P256.Signing.PublicKey
    ) {
        print("Created: \(kind)")
        print("Key file (mode 0600): \(keyPath)")
        print("Fingerprint (SHA-256): \(UpdateSignature.fingerprint(of: publicKey))")
        print("Public key (pin in UpdateSignature.pinnedPublicKeys):")
        print(publicKey.derRepresentation.base64EncodedString())
    }
}
