// SPDX-License-Identifier: GPL-3.0-or-later

import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import LocalAuthentication
import Security

@main
enum ReleaseSignerCLI {
    private static let repo = "miravassor/polycop"
    private static let repositoryID = 1_374_799_774
    private static let seKeyFormat = "polycop-se-key-v1"
    private static let backupKeyFormat = "polycop-backup-key-v1"
    private static let recordFormat = "polycop-release-record-v1"
    private static let backupKDF = "pbkdf2-hmac-sha256"
    private static let backupCipher = "aes-256-gcm"
    private static let backupIterations: UInt32 = 600_000
    private static let backupSaltByteCount = 32
    private static let minPassphraseLength = 16
    private static let formattedSignatureLineBytes =
        UpdateSignature.signatureHeader.utf8.count + 1
        + UpdateSignature.algorithmName.utf8.count + 1
        + UpdateSignature.base64SignatureLength + 1
    private static let updaterSignaturePath = "App/Polycop/Application/UpdateSignature.swift"
    private static let sensitivePaths = [
        ".github", "Tools", "App/Polycop/Application/Update*",
        "App/Polycop/Application/AppDelegate.swift", "App/Polycop/Application/PolycopApp.swift",
        "App/Polycop/Support/FileDigest.swift", "App/Polycop/Views/UpdateView.swift",
    ]

    struct SecureEnclaveKeyEnvelope: Codable {
        let format, algorithm, publicKeyDER, dataRepresentation: String
    }

    struct BackupKeyEnvelope: Codable {
        let format, algorithm, kdf: String
        let iterations: UInt32
        let salt, cipher, publicKeyDER, sealedBox: String
    }

    /// The owner's own account of the last release they signed: the base of
    /// the next review and the keys it is compared with. Its tag and commit
    /// are kept with the backup key's notes, never taken from GitHub.
    struct ReleaseRecord: Codable {
        let format, lastSignedTag, lastSignedCommit: String
        let pinnedKeyFingerprints: [String]
    }

    private struct FormatHeader: Decodable { let format: String }

    private struct DraftRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int64
        }
        let isDraft: Bool
        let tagName: String
        let assets: [Asset]
    }

    private struct AttestationEntry: Decodable {
        struct VerificationResult: Decodable {
            struct Signature: Decodable {
                struct Certificate: Decodable {
                    let sourceRepositoryIdentifier, sourceRepositoryRef: String
                    let sourceRepositoryDigest, buildTrigger, runnerEnvironment: String
                }
                let certificate: Certificate
            }
            struct Statement: Decodable {
                struct Subject: Decodable {
                    let name: String?
                    let digest: [String: String]
                }
                let subject: [Subject]
            }
            let signature: Signature
            let statement: Statement
        }
        let verificationResult: VerificationResult
    }

    private enum LoadedKey {
        case secureEnclave(
            SecureEnclave.P256.Signing.PrivateKey, LAContext, P256.Signing.PublicKey)
        case backup(BackupKeyEnvelope, P256.Signing.PublicKey)

        var publicKey: P256.Signing.PublicKey {
            switch self {
            case .secureEnclave(_, _, let key), .backup(_, let key): key
            }
        }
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

    private struct ParsedArgs {
        let values: [String: String]
        let flags: Set<String>

        static func parse(
            _ args: [String], valueFlags: Set<String>, boolFlags: Set<String> = []
        ) throws -> Self {
            var values: [String: String] = [:]
            var flags: Set<String> = []
            var index = 0
            while index < args.count {
                let arg = args[index]
                if boolFlags.contains(arg) {
                    guard flags.insert(arg).inserted else {
                        throw CLIError.usage("Duplicate option: \(arg)")
                    }
                    index += 1
                } else if valueFlags.contains(arg) {
                    guard index + 1 < args.count else {
                        throw CLIError.usage("Missing value for \(arg).")
                    }
                    guard values[arg] == nil else {
                        throw CLIError.usage("Duplicate option: \(arg)")
                    }
                    values[arg] = args[index + 1]
                    index += 2
                } else {
                    throw CLIError.usage("Unknown option: \(arg)")
                }
            }
            return Self(values: values, flags: flags)
        }

        func require(_ flag: String) throws -> String {
            guard let value = values[flag] else {
                throw CLIError.usage("Missing required option: \(flag)")
            }
            return value
        }

        func optionalFD(_ flag: String) throws -> Int32? {
            guard let raw = values[flag] else { return nil }
            guard let fd = Int32(raw), fd >= 0 else {
                throw CLIError.usage("Invalid \(flag) value.")
            }
            return fd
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
            throw CLIError.usage("Usage: polycop-release-sign <keygen|sign> ...")
        }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "keygen": try runKeygen(args: rest)
        case "sign": try runSign(args: rest)
        default: throw CLIError.usage("Unknown command: \(command)")
        }
    }

    private static func runKeygen(args: [String]) throws {
        let parsed = try ParsedArgs.parse(
            args, valueFlags: ["--primary", "--backup", "--forbid-under", "--passphrase-fd"])
        let primaryPath = parsed.values["--primary"]
        let backupPath = parsed.values["--backup"]
        guard (primaryPath == nil) != (backupPath == nil),
            let outputPath = primaryPath ?? backupPath
        else {
            throw CLIError.usage("Pass one of --primary <path> or --backup <path>.")
        }
        if let forbiddenRoot = parsed.values["--forbid-under"] {
            try forbidPath(
                outputPath, under: forbiddenRoot,
                message: "refusing to store a signing key inside the repository.")
        }
        let passphraseFD = try parsed.optionalFD("--passphrase-fd")
        let outputURL = URL(fileURLWithPath: outputPath)
        if primaryPath != nil {
            guard passphraseFD == nil else {
                throw CLIError.usage("--passphrase-fd applies only to --backup.")
            }
            try generatePrimaryKey(at: outputURL)
        } else {
            try generateBackupKey(at: outputURL, passphraseFD: passphraseFD)
        }
    }

    private static func runSign(args: [String]) throws {
        let parsed = try ParsedArgs.parse(
            args,
            valueFlags: [
                "--repo-root", "--work-dir", "--tag", "--commit", "--key", "--record",
                "--init-since", "--allow-keys", "--passphrase-fd",
            ],
            boolFlags: ["--clobber", "--dry-run"])
        let repoRoot = try parsed.require("--repo-root")
        let workDir = URL(fileURLWithPath: try parsed.require("--work-dir"))
        let tag = try parsed.require("--tag")
        let localCommit = try parsed.require("--commit")
        let keyPath = try parsed.require("--key")
        let recordPath = parsed.values["--record"] ?? defaultRecordPath()
        let clobber = parsed.flags.contains("--clobber")
        let dryRun = parsed.flags.contains("--dry-run")
        let passphraseFD = try parsed.optionalFD("--passphrase-fd")

        guard isPlainReleaseTag(tag), isCanonicalHex(localCommit, length: 40) else {
            throw CLIError.failed("invalid release tag or commit.")
        }
        guard FileManager.default.fileExists(atPath: keyPath) else {
            throw CLIError.failed("key file not found: \(keyPath)")
        }
        try forbidPath(
            keyPath, under: repoRoot,
            message: "refusing to use a signing key stored inside the repository.")
        try forbidPath(
            recordPath, under: repoRoot,
            message: "refusing to store or read a signing record inside the repository.")

        let ghPath = try findExecutable("gh")
        let tagKeys = try loadCompiledPinnedKeys(label: tag)
        let loadedKey = try loadKeyOnce(
            fromKeyData: try Data(contentsOf: URL(fileURLWithPath: keyPath)), tag: tag)
        let recordURL = URL(fileURLWithPath: recordPath)
        let base = try resolveBaseAndCheckKeys(
            tag: tag, localCommit: localCommit, repoRoot: repoRoot, tagKeys: tagKeys,
            signerPublicKey: loadedKey.publicKey, recordURL: recordURL,
            initSince: parsed.values["--init-since"], allowKeysRaw: parsed.values["--allow-keys"])

        let version = String(tag.dropFirst())
        let dmgName = "Polycop-\(version).dmg"
        let sigName = "\(dmgName).sig"
        let draft = try fetchDraftMetadata(ghPath: ghPath, tag: tag, dmgName: dmgName)
        let dmgURL = try downloadReleaseAsset(
            ghPath: ghPath, tag: tag, name: dmgName, into: workDir)
        let shaURL =
            draft.hasSHA
            ? try downloadReleaseAsset(
                ghPath: ghPath, tag: tag, name: "\(dmgName).sha256", into: workDir)
            : nil
        var existingSigURL: URL?
        if draft.hasSig && !clobber {
            let downloaded = try downloadReleaseAsset(
                ghPath: ghPath, tag: tag, name: sigName, into: workDir)
            let moved = workDir.appendingPathComponent("existing.sig")
            try FileManager.default.moveItem(at: downloaded, to: moved)
            existingSigURL = moved
        }

        let attestationData = try runTool(
            ghPath,
            arguments: [
                "attestation", "verify", dmgURL.path(percentEncoded: false),
                "--repo", repo, "--signer-workflow", "\(repo)/.github/workflows/release.yml",
                "--source-ref", "refs/tags/\(tag)", "--source-digest", localCommit,
                "--predicate-type", "https://slsa.dev/provenance/v1",
                "--deny-self-hosted-runners", "--format", "json",
            ])
        let localSHA256 = try verifyDiskImageAndAttestation(
            dmgURL: dmgURL, dmgName: dmgName, expectedSize: draft.dmgSize, sha256URL: shaURL,
            attestationData: attestationData, tag: tag, commit: localCommit)
        let payload = try UpdateSignature.Statement(
            repositoryID: repositoryID, tag: tag, version: version,
            assetName: dmgName, assetSize: draft.dmgSize, sha256: localSHA256
        ).canonicalData()

        let existingPrefix: String
        if let existingSigURL {
            existingPrefix = try validateExistingSignature(
                at: existingSigURL, payload: payload, signerPublicKey: loadedKey.publicKey,
                trustedPublicKeys: base.trustedPublicKeys)
        } else if base.isResigningSameTag && !clobber {
            throw CLIError.failed(
                "draft \(tag) is already recorded as signed but has no .sig asset (inspect the draft or pass --clobber)."
            )
        } else {
            existingPrefix = ""
        }

        try printReview(
            repoRoot: repoRoot, baseTag: base.tag, tag: tag, commit: localCommit,
            dmgName: dmgName, dmgSize: draft.dmgSize, sha256: localSHA256,
            signerPublicKey: loadedKey.publicKey, keyLines: base.summaryLines)
        if dryRun {
            print("Dry run complete; nothing was signed, uploaded, or recorded.")
            return
        }

        let signature = try signPayload(
            loadedKey: loadedKey, payload: payload, passphraseFD: passphraseFD)
        let combinedData = Data((existingPrefix + UpdateSignature.formatSignature(signature)).utf8)
        guard combinedData.count <= UpdateSignature.maxFileSize else {
            throw CLIError.failed(
                "combined signature file exceeds \(UpdateSignature.maxFileSize) bytes.")
        }
        let outputURL = workDir.appendingPathComponent(sigName)
        try writeFile(
            combinedData, to: outputURL.path(percentEncoded: false),
            flags: O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, mode: 0o644)

        var uploadArgs = [
            "release", "upload", tag, outputURL.path(percentEncoded: false), "--repo", repo,
        ]
        if draft.hasSig || clobber { uploadArgs.append("--clobber") }
        _ = try runTool(ghPath, arguments: uploadArgs)

        let updatedRecord = ReleaseRecord(
            format: recordFormat, lastSignedTag: tag, lastSignedCommit: localCommit,
            pinnedKeyFingerprints: tagKeys.map(UpdateSignature.fingerprint(of:)))
        try writeAtomicPrivateJSON(updatedRecord, to: recordURL)

        print("Signed \(dmgName) with key \(UpdateSignature.fingerprint(of: loadedKey.publicKey))")
        print(
            "Uploaded \(sigName) to draft \(tag) and updated signing record. Review the draft on GitHub before publishing."
        )
        print("Signing record: \(tag) at \(localCommit).")
        print(
            "Keep that line with your backup key's notes: it rebuilds the record if this Mac is lost."
        )
    }

    private struct ResolvedBase {
        let tag: String
        let isResigningSameTag: Bool
        let trustedPublicKeys: [P256.Signing.PublicKey]
        let summaryLines: [String]
    }

    private static func resolveBaseAndCheckKeys(
        tag: String, localCommit: String, repoRoot: String, tagKeys: [P256.Signing.PublicKey],
        signerPublicKey: P256.Signing.PublicKey, recordURL: URL, initSince: String?,
        allowKeysRaw: String?
    ) throws -> ResolvedBase {
        let tagFPs = tagKeys.map(UpdateSignature.fingerprint(of:))
        let tagSet = Set(tagFPs)
        let allowed = try allowKeysRaw.map {
            try validateFingerprintPair(
                $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init),
                label: "--allow-keys")
        }
        let baseTag: String
        let recordedCommit: String?
        let baseFPs: [String]
        let isInitial = (initSince != nil)
        if let initSince {
            guard isPlainReleaseTag(initSince), initSince != tag else {
                throw CLIError.failed(
                    "--init-since must name a plain release tag different from \(tag).")
            }
            guard !FileManager.default.fileExists(atPath: recordURL.path(percentEncoded: false))
            else {
                throw CLIError.failed(
                    "signing record already exists at \(recordURL.path(percentEncoded: false)); omit --init-since."
                )
            }
            // A base without the updater has no keys to compare with, which only
            // the first signed release can say. After it, the keys come from the
            // record, whichever key signs.
            guard !gitPathExists(updaterSignaturePath, at: initSince, repoRoot: repoRoot) else {
                throw CLIError.failed(
                    "--init-since is for the first signed release only: \(initSince) already ships the updater. Sign against the signing record, rebuilt from your notes if it is lost (CONTRIBUTING.md)."
                )
            }
            (baseTag, recordedCommit, baseFPs) = (initSince, nil, tagFPs)
        } else {
            let record = try loadReleaseRecord(at: recordURL)
            (baseTag, recordedCommit, baseFPs) = (
                record.lastSignedTag, record.lastSignedCommit, record.pinnedKeyFingerprints
            )
        }

        let isResigningSameTag = !isInitial && tag == baseTag
        let keysChanged = !isInitial && Set(baseFPs) != tagSet
        let summaryLines = try checkKeyContinuity(
            tag: tag, baseTag: baseTag, tagFPs: tagFPs, baseFPs: baseFPs,
            allowed: allowed, isInitial: isInitial, keysChanged: keysChanged,
            isResigningSameTag: isResigningSameTag)
        try checkGitAncestry(
            tag: tag, localCommit: localCommit, baseTag: baseTag, recordedCommit: recordedCommit,
            isResigningSameTag: isResigningSameTag, repoRoot: repoRoot)

        let baseSet = Set(baseFPs)
        let signerFP = UpdateSignature.fingerprint(of: signerPublicKey)
        guard baseSet.contains(signerFP) else {
            throw CLIError.failed("signing key \(signerFP) is not pinned in the signing record.")
        }
        var trusted = tagKeys.filter { baseSet.contains(UpdateSignature.fingerprint(of: $0)) }
        if !trusted.contains(where: { $0.derRepresentation == signerPublicKey.derRepresentation }) {
            trusted.append(signerPublicKey)
        }
        return ResolvedBase(
            tag: baseTag, isResigningSameTag: isResigningSameTag,
            trustedPublicKeys: trusted, summaryLines: summaryLines)
    }

    private static func checkKeyContinuity(
        tag: String, baseTag: String, tagFPs: [String], baseFPs: [String],
        allowed: [String]?, isInitial: Bool, keysChanged: Bool, isResigningSameTag: Bool
    ) throws -> [String] {
        // Refusals list the keys one per line to compare with the owner's notes,
        // never as an argument ready to pass back.
        let tagSet = Set(tagFPs)
        let tagLines = tagFPs.map { "\n  \(tag) pins: \($0)" }.joined()
        if !isInitial && !keysChanged {
            if let allowed, Set(allowed) != tagSet {
                throw CLIError.failed(
                    "--allow-keys does not match the keys \(tag) pins.\(tagLines)")
            }
            return ["Pinned release keys (unchanged since \(baseTag)):"] + tagFPs.map { "  \($0)" }
        }
        guard !isResigningSameTag else {
            throw CLIError.failed("cannot change pinned keys while re-signing \(tag).")
        }
        guard let allowed, Set(allowed) == tagSet else {
            if isInitial {
                throw CLIError.failed(
                    "the first signed release restates the keys \(tag) pins with --allow-keys, after comparing each with your notes.\(tagLines)"
                )
            }
            let recordLines = baseFPs.map { "\n  record (\(baseTag)): \($0)" }.joined()
            throw CLIError.failed(
                "pinned release keys at \(tag) differ from signing record (\(baseTag)).\(recordLines)\(tagLines)\n"
                    + "  If you made this change, compare the new keys with your notes and restate them with --allow-keys."
            )
        }
        if isInitial {
            return ["Pinned release keys (initial record since \(baseTag), restated):"]
                + tagFPs.map { "  \($0)" }
        }
        return [
            "Pinned release keys (CHANGED since \(baseTag), restated with --allow-keys):",
            "  record (\(baseTag)): \(baseFPs.joined(separator: ", "))",
            "  tag (\(tag)):    \(tagFPs.joined(separator: ", "))",
        ]
    }

    private static func checkGitAncestry(
        tag: String, localCommit: String, baseTag: String, recordedCommit: String?,
        isResigningSameTag: Bool, repoRoot: String
    ) throws {
        guard let baseCommit = gitRevParse("refs/tags/\(baseTag)^{commit}", repoRoot: repoRoot)
        else {
            throw CLIError.failed("local git tag '\(baseTag)' (from signing record) not found.")
        }
        if let recordedCommit, baseCommit != recordedCommit {
            throw CLIError.failed(
                "local git tag '\(baseTag)' points to \(baseCommit), expected \(recordedCommit) from signing record."
            )
        }
        if isResigningSameTag {
            guard localCommit == baseCommit else {
                throw CLIError.failed(
                    "tag '\(tag)' commit (\(localCommit)) does not match signing record commit (\(baseCommit))."
                )
            }
            return
        }
        guard baseCommit != localCommit else {
            throw CLIError.failed(
                "tag '\(tag)' points to the same commit as signing record base '\(baseTag)'.")
        }
        guard isGitAncestor(baseCommit, of: localCommit, repoRoot: repoRoot) else {
            throw CLIError.failed(
                "tag '\(tag)' does not descend from signing record base '\(baseTag)'.")
        }
    }

    private struct DraftMetadata {
        let dmgSize: Int64
        let hasSHA, hasSig: Bool
    }

    private static func fetchDraftMetadata(
        ghPath: String, tag: String, dmgName: String
    ) throws -> DraftMetadata {
        let data = try runTool(
            ghPath,
            arguments: ["release", "view", tag, "--repo", repo, "--json", "isDraft,tagName,assets"])
        let release = try JSONDecoder().decode(DraftRelease.self, from: data)
        guard release.isDraft else {
            throw CLIError.failed(
                "release \(tag) is not a draft; refusing to sign a published release.")
        }
        guard release.tagName == tag else {
            throw CLIError.failed(
                "release tag mismatch (expected \(tag), got \(release.tagName)).")
        }
        let dmgs = release.assets.filter { $0.name == dmgName }
        guard dmgs.count == 1, let dmg = dmgs.first, dmg.size > 0 else {
            throw CLIError.failed(
                "expected exactly one valid \(dmgName) asset in draft \(tag), found \(dmgs.count)."
            )
        }
        let sigs = release.assets.filter { $0.name == "\(dmgName).sig" }
        guard sigs.count <= 1 else {
            throw CLIError.failed("draft \(tag) has duplicate \(dmgName).sig assets.")
        }
        return DraftMetadata(
            dmgSize: dmg.size,
            hasSHA: release.assets.contains { $0.name == "\(dmgName).sha256" },
            hasSig: !sigs.isEmpty)
    }

    private static func downloadReleaseAsset(
        ghPath: String, tag: String, name: String, into dir: URL
    ) throws -> URL {
        _ = try runTool(
            ghPath,
            arguments: [
                "release", "download", tag, "--repo", repo,
                "--dir", dir.path(percentEncoded: false), "--pattern", name,
            ])
        return dir.appendingPathComponent(name)
    }

    private static func verifyDiskImageAndAttestation(
        dmgURL: URL,
        dmgName: String,
        expectedSize: Int64,
        sha256URL: URL?,
        attestationData: Data,
        tag: String,
        commit: String
    ) throws -> String {
        let actualSize = Int64((try dmgURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
        guard actualSize == expectedSize else {
            throw CLIError.failed(
                "downloaded \(dmgName) size (\(actualSize)) does not match draft metadata (\(expectedSize))."
            )
        }
        let localSHA256 = try FileDigest.sha256(of: dmgURL)
        if let sha256URL {
            let sidecarData = try Data(contentsOf: sha256URL)
            guard FileDigest.parseChecksumFile(sidecarData, expectedName: dmgName) == localSHA256
            else {
                throw CLIError.failed(".sha256 sidecar does not match downloaded disk image.")
            }
        }
        let entries = try JSONDecoder().decode([AttestationEntry].self, from: attestationData)
        let expectedRef = "refs/tags/\(tag)"
        let matched = entries.contains { entry in
            let cert = entry.verificationResult.signature.certificate
            let certOK =
                cert.sourceRepositoryIdentifier == String(repositoryID)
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

    private static func validateExistingSignature(
        at url: URL,
        payload: Data,
        signerPublicKey: P256.Signing.PublicKey,
        trustedPublicKeys: [P256.Signing.PublicKey]
    ) throws -> String {
        let existingData = try Data(contentsOf: url)
        let existingSignatures = try UpdateSignature.parseSignatures(existingData)
        let existingText = String(decoding: existingData, as: UTF8.self)
        let body = existingText.hasSuffix("\n") ? String(existingText.dropLast()) : existingText
        let rawLineCount = body.split(separator: "\n", omittingEmptySubsequences: false).count
        guard existingSignatures.count == rawLineCount else {
            throw CLIError.failed(
                "existing .sig on draft contains unrecognized lines (inspect the draft or pass --clobber)."
            )
        }
        let allTrusted = existingSignatures.allSatisfy { signature in
            trustedPublicKeys.contains { $0.isValidSignature(signature, for: payload) }
        }
        guard allTrusted else {
            throw CLIError.failed(
                "existing .sig on draft contains a signature not trusted by the signing record (inspect the draft or pass --clobber)."
            )
        }
        let alreadySigned = existingSignatures.contains {
            signerPublicKey.isValidSignature($0, for: payload)
        }
        guard !alreadySigned else {
            throw CLIError.failed(
                "this key has already signed this draft (pass --clobber to replace the signature file)."
            )
        }
        let prefix = existingText.hasSuffix("\n") ? existingText : existingText + "\n"
        guard prefix.utf8.count + formattedSignatureLineBytes <= UpdateSignature.maxFileSize else {
            throw CLIError.failed(
                "combined signature file would exceed \(UpdateSignature.maxFileSize) bytes.")
        }
        return prefix
    }

    private static func printReview(
        repoRoot: String,
        baseTag: String,
        tag: String,
        commit: String,
        dmgName: String,
        dmgSize: Int64,
        sha256: String,
        signerPublicKey: P256.Signing.PublicKey,
        keyLines: [String]
    ) throws {
        if tag == baseTag {
            print("Appending to or replacing signature on already-signed tag \(tag) (\(commit)).")
        } else {
            print("Commits since \(baseTag) (\(baseTag)..\(tag)):")
            let logArgs = ["log", "--format=  %h %an: %s", "\(baseTag)..\(tag)"]
            let logText = stripControlCharacters(try runGit(logArgs, repoRoot: repoRoot))
            print(logText, terminator: logText.hasSuffix("\n") ? "" : "\n")
            print("Sensitive files changed since \(baseTag) (.github, Tools, updater):")
            let diffArgs =
                ["-c", "core.quotePath=true", "diff", "--stat", "\(baseTag)..\(tag)", "--"]
                + sensitivePaths
            let diffText = stripControlCharacters(try runGit(diffArgs, repoRoot: repoRoot))
            if diffText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                print("  (none)")
            } else {
                print(diffText, terminator: diffText.hasSuffix("\n") ? "" : "\n")
            }
        }
        for line in keyLines { print(line) }
        print("Verified draft release before signing:")
        print("  Repository ID: \(repositoryID)")
        print("  Tag:           \(tag) (version \(tag.dropFirst()))")
        print("  Commit:        \(commit)")
        print("  Asset:         \(dmgName) (\(dmgSize) bytes)")
        print("  SHA-256:       \(sha256)")
        print("  Signer key:    \(UpdateSignature.fingerprint(of: signerPublicKey))")
    }

    private static func stripControlCharacters(_ text: String) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v == 0x09 || v == 0x0A || (v >= 0x20 && v != 0x7F && !(0x80...0x9F).contains(v))
        }
        return String(String.UnicodeScalarView(filtered))
    }

    private static func loadCompiledPinnedKeys(label: String) throws -> [P256.Signing.PublicKey] {
        let encoded = UpdateSignature.pinnedPublicKeys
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

    private static func loadReleaseRecord(at url: URL) throws -> ReleaseRecord {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            throw CLIError.failed(
                "signing record not found at \(path). If it is lost, rebuild it from your notes as CONTRIBUTING.md says."
            )
        }
        let record: ReleaseRecord
        do {
            record = try JSONDecoder().decode(ReleaseRecord.self, from: try Data(contentsOf: url))
        } catch DecodingError.keyNotFound(let key, _) {
            throw CLIError.failed(
                "signing record at \(path) lacks \(key.stringValue); rebuild it from your notes as CONTRIBUTING.md says."
            )
        }
        guard record.format == recordFormat else {
            throw CLIError.failed("unsupported signing record format: \(record.format)")
        }
        guard isPlainReleaseTag(record.lastSignedTag) else {
            throw CLIError.failed("invalid lastSignedTag in signing record.")
        }
        guard isCanonicalHex(record.lastSignedCommit, length: 40) else {
            throw CLIError.failed("invalid lastSignedCommit in signing record.")
        }
        _ = try validateFingerprintPair(record.pinnedKeyFingerprints, label: "signing record")
        return record
    }

    private static func validateFingerprintPair(_ values: [String], label: String) throws
        -> [String]
    {
        guard values.count == 2,
            values.allSatisfy({ isCanonicalHex($0, length: 64) }),
            Set(values).count == 2
        else {
            throw CLIError.failed(
                "\(label) must list 2 distinct 64-character lowercase SHA-256 fingerprints.")
        }
        return values
    }

    private static func isPlainReleaseTag(_ tag: String) -> Bool {
        guard tag.hasPrefix("v") else { return false }
        let parts = tag.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3
            && parts.allSatisfy {
                !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber)
            }
    }

    private static func isCanonicalHex(_ value: String, length: Int) -> Bool {
        value.count == length
            && value.unicodeScalars.allSatisfy {
                (0x30...0x39).contains($0.value) || (0x61...0x66).contains($0.value)
            }
    }

    private static func forbidPath(_ path: String, under root: String, message: String) throws {
        let canonicalRoot = canonicalPath(root)
        let canonicalTarget = canonicalPath(path)
        if canonicalTarget == canonicalRoot || canonicalTarget.hasPrefix(canonicalRoot + "/") {
            throw CLIError.failed(message)
        }
    }

    private static func findExecutable(_ name: String) throws -> String {
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in pathEnv.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(dir))
                .appendingPathComponent(name).path(percentEncoded: false)
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        throw CLIError.failed("\(name) CLI is required.")
    }

    private static func runTool(
        _ executable: String, arguments: [String], silenceStderr: Bool = false
    ) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = silenceStderr ? FileHandle.nullDevice : FileHandle.standardError
        try process.run()
        let output = try outPipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let tool = URL(fileURLWithPath: executable).lastPathComponent
            throw CLIError.failed("\(tool) failed with exit status \(process.terminationStatus).")
        }
        return output
    }

    private static func runGit(_ args: [String], repoRoot: String) throws -> String {
        let data = try runTool("/usr/bin/git", arguments: ["-C", repoRoot, "--no-pager"] + args)
        return String(decoding: data, as: UTF8.self)
    }

    private static func gitRevParse(_ rev: String, repoRoot: String) -> String? {
        guard
            let data = try? runTool(
                "/usr/bin/git",
                arguments: ["-C", repoRoot, "rev-parse", "--verify", rev], silenceStderr: true)
        else { return nil }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func gitPathExists(_ path: String, at rev: String, repoRoot: String) -> Bool {
        (try? runTool(
            "/usr/bin/git", arguments: ["-C", repoRoot, "cat-file", "-e", "\(rev):\(path)"],
            silenceStderr: true)) != nil
    }

    /// One place for the record whichever key signs, so that a key kept in
    /// another folder never finds it missing.
    private static func defaultRecordPath() -> String {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appending(path: ".config/polycop/release-record.json")
            .path(percentEncoded: false)
    }

    private static func isGitAncestor(_ ancestor: String, of commit: String, repoRoot: String)
        -> Bool
    {
        (try? runTool(
            "/usr/bin/git",
            arguments: ["-C", repoRoot, "merge-base", "--is-ancestor", ancestor, commit],
            silenceStderr: true)) != nil
    }

    private static func generatePrimaryKey(at outputURL: URL) throws {
        guard SecureEnclave.isAvailable else {
            throw CLIError.failed("Secure Enclave is not available on this Mac.")
        }
        var authError: NSError?
        guard
            LAContext().canEvaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics, error: &authError)
        else {
            throw CLIError.failed("Touch ID is unavailable on this Mac.")
        }
        var cfError: Unmanaged<CFError>?
        guard
            let accessControl = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                [.privateKeyUsage, .biometryAny], &cfError)
        else {
            throw CLIError.failed(
                "Could not create Secure Enclave access control: \(cfError?.takeRetainedValue().localizedDescription ?? "unknown")"
            )
        }
        let privateKey = try SecureEnclave.P256.Signing.PrivateKey(accessControl: accessControl)
        let envelope = SecureEnclaveKeyEnvelope(
            format: seKeyFormat, algorithm: UpdateSignature.algorithmName,
            publicKeyDER: privateKey.publicKey.derRepresentation.base64EncodedString(),
            dataRepresentation: privateKey.dataRepresentation.base64EncodedString())
        try writeExclusiveJSON(envelope, to: outputURL)
        printPublicKeySummary(
            kind: "Secure Enclave primary key (Touch ID required)",
            keyPath: outputURL.path(percentEncoded: false), publicKey: privateKey.publicKey)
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
            Data(rawPrivateKey), using: SymmetricKey(data: derivedKeyBytes), authenticating: aad)
        guard let combined = sealed.combined else {
            throw CLIError.failed("Could not serialize encrypted backup key.")
        }

        let envelope = BackupKeyEnvelope(
            format: backupKeyFormat, algorithm: UpdateSignature.algorithmName, kdf: backupKDF,
            iterations: backupIterations, salt: saltBase64, cipher: backupCipher,
            publicKeyDER: publicKeyDER, sealedBox: combined.base64EncodedString())
        try writeExclusiveJSON(envelope, to: outputURL)
        printPublicKeySummary(
            kind: "Encrypted offline backup key",
            keyPath: outputURL.path(percentEncoded: false), publicKey: privateKey.publicKey)
    }

    private static func loadKeyOnce(fromKeyData data: Data, tag: String) throws -> LoadedKey {
        let header = try JSONDecoder().decode(FormatHeader.self, from: data)
        switch header.format {
        case seKeyFormat:
            let envelope = try JSONDecoder().decode(SecureEnclaveKeyEnvelope.self, from: data)
            guard envelope.algorithm == UpdateSignature.algorithmName,
                let rep = Data(base64Encoded: envelope.dataRepresentation)
            else {
                throw CLIError.failed("Invalid Secure Enclave key file.")
            }
            let expected = try parseSinglePublicKey(envelope.publicKeyDER)
            let context = LAContext()
            context.localizedReason = "sign Polycop \(tag)"
            context.localizedFallbackTitle = ""
            context.interactionNotAllowed = true
            let privateKey = try SecureEnclave.P256.Signing.PrivateKey(
                dataRepresentation: rep, authenticationContext: context)
            guard privateKey.publicKey.derRepresentation == expected.derRepresentation else {
                throw CLIError.failed("Secure Enclave key does not match its stored public key.")
            }
            return .secureEnclave(privateKey, context, expected)
        case backupKeyFormat:
            let envelope = try JSONDecoder().decode(BackupKeyEnvelope.self, from: data)
            guard envelope.algorithm == UpdateSignature.algorithmName,
                envelope.kdf == backupKDF,
                envelope.cipher == backupCipher,
                envelope.iterations >= backupIterations,
                let salt = Data(base64Encoded: envelope.salt),
                salt.count == backupSaltByteCount,
                salt.base64EncodedString() == envelope.salt,
                Data(base64Encoded: envelope.sealedBox) != nil
            else {
                throw CLIError.failed("Invalid encrypted backup key file.")
            }
            return .backup(envelope, try parseSinglePublicKey(envelope.publicKeyDER))
        default:
            throw CLIError.failed("Unsupported key format: \(header.format)")
        }
    }

    private static func signPayload(
        loadedKey: LoadedKey, payload: Data, passphraseFD: Int32?
    ) throws -> P256.Signing.ECDSASignature {
        switch loadedKey {
        case .secureEnclave(let privateKey, let context, _):
            context.interactionNotAllowed = false
            return try privateKey.signature(for: payload)
        case .backup(let envelope, let expectedPublicKey):
            return try signWithBackupKey(
                envelope: envelope, expectedPublicKey: expectedPublicKey,
                payload: payload, passphraseFD: passphraseFD)
        }
    }

    private static func signWithBackupKey(
        envelope: BackupKeyEnvelope,
        expectedPublicKey: P256.Signing.PublicKey,
        payload: Data,
        passphraseFD: Int32?
    ) throws -> P256.Signing.ECDSASignature {
        guard let salt = Data(base64Encoded: envelope.salt),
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
            publicKeyDER: envelope.publicKeyDER, iterations: envelope.iterations,
            saltBase64: envelope.salt)
        let decrypted: Data
        do {
            decrypted = try AES.GCM.open(
                try AES.GCM.SealedBox(combined: sealedData),
                using: SymmetricKey(data: derivedKeyBytes), authenticating: aad)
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
        var existing = URL(fileURLWithPath: path).standardizedFileURL
        var tail: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)) {
            let parent = existing.deletingLastPathComponent()
            if parent == existing { break }
            tail.append(existing.lastPathComponent)
            existing = parent
        }
        let existingPath = existing.path(percentEncoded: false)
        var resolvedPath = existingPath
        if let cResolved = Darwin.realpath(existingPath, nil) {
            resolvedPath = String(cString: cResolved)
            free(cResolved)
        }
        var components = [resolvedPath] + tail.reversed()
        if components.count > 1, components[0] == "/" { components[0] = "" }
        var joined = components.joined(separator: "/")
        while joined.count > 1 && joined.hasSuffix("/") { joined.removeLast() }
        return joined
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
                    passBuffer.bindMemory(to: Int8.self).baseAddress, passphrase.count,
                    saltBuffer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                    &derived, derived.count)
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
        if let fd { return try readLineBytes(fromFD: fd) }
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
        if let fd { return try readLineBytes(fromFD: fd) }
        return try readTTYPassphrase(prompt: prompt)
    }

    // `memset_s` clears the passphrase and derived-key buffers; intermediate
    // Swift `Data` copies rely on this tool being a short-lived process on the
    // signing Mac.
    private static func readTTYPassphrase(prompt: String) throws -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: 1025)
        defer {
            buffer.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress { _ = memset_s(base, raw.count, 0, raw.count) }
            }
        }
        let result = prompt.withCString {
            readpassphrase($0, &buffer, buffer.count, RPP_ECHO_OFF | RPP_REQUIRE_TTY)
        }
        guard result != nil else {
            throw CLIError.failed("Could not read passphrase from terminal (errno \(errno)).")
        }
        return buffer.prefix(strnlen(buffer, buffer.count)).map { UInt8(bitPattern: $0) }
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

    private static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    private static func writeExclusiveJSON<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try writeFile(
            try encodeJSON(value), to: url.path(percentEncoded: false),
            flags: O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode: 0o600,
            unlinkOnFailure: true, existsMessage: "Refusing to overwrite existing key file")
    }

    private static func writeAtomicPrivateJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = url.path(percentEncoded: false)
        var st = stat()
        if Darwin.lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK {
            throw CLIError.failed("Refusing to write signing record through a symlink: \(path)")
        }
        let tempPath = parent.appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString).tmp"
        ).path(percentEncoded: false)
        try writeFile(
            try encodeJSON(value), to: tempPath,
            flags: O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode: 0o600,
            sync: true, unlinkOnFailure: true)
        guard Darwin.rename(tempPath, path) == 0 else {
            Darwin.unlink(tempPath)
            throw CLIError.failed("Could not update signing record (errno \(errno)).")
        }
    }

    private static func writeFile(
        _ data: Data, to path: String, flags: Int32, mode: mode_t,
        sync: Bool = false, unlinkOnFailure: Bool = false, existsMessage: String? = nil
    ) throws {
        let fd = Darwin.open(path, flags, mode)
        guard fd >= 0 else {
            if errno == EEXIST, let existsMessage {
                throw CLIError.failed("\(existsMessage): \(path)")
            }
            throw CLIError.failed("Could not open \(path) for writing (errno \(errno)).")
        }
        let wrote = writeAll(data, toFD: fd) && (!sync || Darwin.fsync(fd) == 0)
        let closed = Darwin.close(fd) == 0
        guard wrote && closed else {
            if unlinkOnFailure { Darwin.unlink(path) }
            throw CLIError.failed("Could not finish writing \(path).")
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
            if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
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
