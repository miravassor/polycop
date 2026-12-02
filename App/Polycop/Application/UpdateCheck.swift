// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import os

/// Looks up the latest published release on GitHub, when the user chooses
/// Check for Updates, or once a day if they allowed it. The request names
/// the app and nothing else: not the Mac, its languages or the library.
nonisolated enum UpdateCheck {
    static let repositoryID = 1_374_799_774
    static let releaseWorkflowPath = ".github/workflows/release.yml"

    // The repository's number rather than its name, which a rename or a
    // transfer would change and someone else could then claim. A literal, so
    // the URL is always valid.
    // swift-format-ignore: NeverForceUnwrap
    static let latestRelease = URL(
        string: "https://api.github.com/repositories/\(repositoryID)/releases/latest")!

    struct Asset: Equatable, Sendable {
        let name: String
        let size: Int64
        let sha256: String?
        let downloadURL: URL
        let checksumURL: URL?
    }

    struct Release: Equatable, Sendable {
        let tag: String
        let page: URL
        let body: String
        let asset: Asset?

        init(tag: String, page: URL, body: String = "", asset: Asset? = nil) {
            self.tag = tag
            self.page = page
            self.body = body
            self.asset = asset
        }

        /// The tag without its leading "v", as in "0.2.0".
        var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }

        /// Release notes with Windows line endings normalized and the CI
        /// "### Files" footer removed so the sheet shows only what changed.
        var notes: String { UpdateCheck.trimmedNotes(body) }
    }

    enum Failure: LocalizedError, Equatable {
        case noRelease
        case unavailable(Int)
        case invalidResponse
        case unexpectedPage
        case noAttestation
        case missingChecksum

        var errorDescription: String? {
            switch self {
            case .noRelease:
                String(localized: "No version of Polycop has been published yet.")
            case .unavailable(let code):
                String(localized: "The release page could not be reached (code \(code)).")
            case .invalidResponse:
                String(localized: "The answer could not be read.")
            case .unexpectedPage:
                String(localized: "The answer did not point to the Polycop release page.")
            case .noAttestation:
                String(localized: "The update has no valid build provenance attestation.")
            case .missingChecksum:
                String(localized: "The release checksum could not be read.")
            }
        }
    }

    /// An ephemeral session keeps no cookie or cache between checks.
    static func latest(
        from url: URL = latestRelease,
        configuration: URLSessionConfiguration = ModelDownloader.configuration
    ) async throws -> Release {
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request(for: url))
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        switch http.statusCode {
        case 200..<300: return try release(from: data)
        case 404: throw Failure.noRelease
        case let code: throw Failure.unavailable(code)
        }
    }

    /// The system would add the macOS version and the user's languages to
    /// the request; fixed values replace them. GitHub requires a user agent.
    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Polycop", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        return request
    }

    /// Only a release page on GitHub is ever opened from the answer, under
    /// whatever name the repository has by then.
    static func release(from data: Data) throws -> Release {
        try decodeRelease(from: data)
    }

    /// Compares dotted version numbers, so "0.10.0" comes after "0.9.1". A
    /// missing component counts as zero, and a version with a suffix such as
    /// "-beta" comes before the same version without one.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func components(_ version: String) -> [Int] {
            let core = version.split(separator: "-").first ?? ""
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let new = components(candidate)
        let old = components(current)
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return current.contains("-") && !candidate.contains("-")
    }
}

/// When the automatic check runs: the user is asked once, from the second
/// launch, and a check that is allowed runs at most once a day.
nonisolated enum UpdateSchedule {
    enum Decision: Equatable {
        case ask
        case check
        case wait
    }

    static let interval: TimeInterval = 24 * 60 * 60
    static let refusalRetryDelay: TimeInterval = 60 * 60

    static func nextCheck(after now: Date) -> Date {
        now.addingTimeInterval(interval)
    }

    /// GitHub refuses unauthenticated requests beyond 60 an hour from one
    /// address, which a campus network can reach: a refused check is tried
    /// again an hour later rather than the next day.
    static func nextCheck(afterRefusalAt now: Date) -> Date {
        now.addingTimeInterval(refusalRetryDelay)
    }

    static func decision(allowed: Bool?, launches: Int, nextCheck: Date?, now: Date) -> Decision {
        guard let allowed else { return launches >= 2 ? .ask : .wait }
        guard allowed else { return .wait }
        guard let nextCheck else { return .check }
        return now >= nextCheck ? .check : .wait
    }
}

/// Runs the checks and answers them in alerts, one check at a time.
enum UpdatePrompt {
    static let automaticKey = "checksForUpdatesAutomatically"
    private static let launchesKey = "launchCount"
    static let nextCheckKey = "nextUpdateCheck"
    private static let skippedKey = "skippedVersion"
    private static var isChecking = false

    private static var currentVersion: String {
        Bundle.main.shortVersion ?? "0"
    }

    /// The Check for Updates command. It always answers, including when the
    /// check fails.
    static func checkForUpdates() {
        guard !isChecking else { return }
        isChecking = true
        let current = currentVersion
        Task {
            defer { isChecking = false }
            do {
                let release = try await UpdateCheck.latest()
                UserDefaults.standard.set(
                    UpdateSchedule.nextCheck(after: .now), forKey: nextCheckKey)
                if UpdateCheck.isNewer(release.version, than: current) {
                    offer(release, current: current, allowsSkipping: false)
                } else {
                    tell(
                        String(localized: "Polycop is up to date"),
                        String(localized: "Version \(current) is the latest."))
                }
            } catch {
                Log.updates.error("the update check failed: \(error, privacy: .private)")
                tell(String(localized: "Could not check for updates"), error.localizedDescription)
            }
        }
    }

    /// Called after launch, and whenever the app comes forward, so a copy left
    /// open for days still checks once a day. A failure is only logged: the
    /// automatic check never interrupts or blocks anything.
    static func checkAutomaticallyIfDue(atLaunch: Bool, defaults: UserDefaults = .standard) {
        guard !PolycopApp.isHostingTests else { return }
        switch takeScheduledCheck(atLaunch: atLaunch, defaults: defaults) {
        case .wait:
            return
        case .ask:
            let allowed = askToCheckAutomatically()
            defaults.set(allowed, forKey: automaticKey)
            guard allowed else { return }
            defaults.set(UpdateSchedule.nextCheck(after: .now), forKey: nextCheckKey)
            checkQuietly(defaults)
        case .check:
            checkQuietly(defaults)
        }
    }

    static func recordLaunch(in defaults: UserDefaults) {
        let launches = defaults.integer(forKey: launchesKey) + 1
        defaults.set(launches, forKey: launchesKey)
    }

    /// Claims the next automatic check slot when due. A check counts from the
    /// moment it starts, so one that fails waits a day like one that worked
    /// instead of asking GitHub again at every launch.
    static func takeScheduledCheck(atLaunch: Bool, defaults: UserDefaults, now: Date = .now)
        -> UpdateSchedule.Decision
    {
        if atLaunch { recordLaunch(in: defaults) }
        let decision = UpdateSchedule.decision(
            allowed: defaults.object(forKey: automaticKey) as? Bool,
            launches: defaults.integer(forKey: launchesKey),
            nextCheck: defaults.object(forKey: nextCheckKey) as? Date,
            now: now)
        switch decision {
        case .ask where !atLaunch:
            return .wait
        case .check:
            defaults.set(UpdateSchedule.nextCheck(after: now), forKey: nextCheckKey)
        default:
            break
        }
        return decision
    }

    private static func checkQuietly(_ defaults: UserDefaults) {
        guard !isChecking else { return }
        isChecking = true
        let current = currentVersion
        Task {
            defer { isChecking = false }
            do {
                let release = try await UpdateCheck.latest()
                guard UpdateCheck.isNewer(release.version, than: current),
                    release.version != defaults.string(forKey: skippedKey)
                else { return }
                if offer(release, current: current, allowsSkipping: true) == .skip {
                    defaults.set(release.version, forKey: skippedKey)
                }
            } catch UpdateCheck.Failure.unavailable(let code) where code == 403 || code == 429 {
                Log.updates.info(
                    "the automatic update check was refused (\(code, privacy: .public))")
                defaults.set(
                    UpdateSchedule.nextCheck(afterRefusalAt: .now), forKey: nextCheckKey)
            } catch {
                Log.updates.info("the automatic update check failed: \(error, privacy: .private)")
            }
        }
    }

    private static func askToCheckAutomatically() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Check for updates automatically?")
        alert.informativeText = String(
            localized:
                "Polycop can ask GitHub once a day whether a newer version is out. The request names only the app, and GitHub sees the network address it comes from, as any website does. You can change this in Settings."
        )
        // Neither button answers Return: the question appears by itself,
        // possibly while the user is typing.
        alert.addButton(withTitle: String(localized: "Check Automatically")).keyEquivalent = ""
        alert.addButton(withTitle: String(localized: "Don't Check"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private enum Choice {
        case download
        case skip
        case later
    }

    @discardableResult
    private static func offer(
        _ release: UpdateCheck.Release, current: String, allowsSkipping: Bool
    ) -> Choice {
        let alert = NSAlert()
        alert.messageText = String(localized: "Polycop \(release.version) is available")
        alert.informativeText = String(
            localized:
                "You have version \(current). The release page has the download and the list of changes."
        )
        alert.addButton(withTitle: String(localized: "Download"))
        alert.addButton(withTitle: String(localized: "Later"))
        if allowsSkipping { alert.addButton(withTitle: String(localized: "Skip This Version")) }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(release.page)
            return .download
        case .alertThirdButtonReturn:
            return .skip
        default:
            return .later
        }
    }

    private static func tell(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
