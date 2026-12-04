// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

nonisolated extension UpdateInstaller {
    /// Fixed tag written to `/usr/bin/logger` (both `-t` and message prefix,
    /// since macOS unified logging omits `-t` from `log show` output).
    static let swapHelperLogTag = "polycop-update-helper"

    struct SwapPlan: Sendable {
        let staged: StagedUpdate
        let targetURL: URL
        let currentVersion: String
        let parentPID: Int32
        let relaunch: Bool
        let trashDirectory: URL?

        init(
            staged: StagedUpdate,
            targetURL: URL = Bundle.main.bundleURL,
            currentVersion: String = Bundle.main.shortVersion ?? "previous",
            parentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
            relaunch: Bool = true,
            trashDirectory: URL? = nil
        ) {
            self.staged = staged
            self.targetURL = targetURL
            self.currentVersion = currentVersion
            self.parentPID = parentPID
            self.relaunch = relaunch
            self.trashDirectory = trashDirectory
        }
    }

    // /usr/bin/trash was introduced in macOS 15; fall back to NSFileManager via JXA on macOS 14.
    private static let swapHelperScript = #"""
        set -eu
        trap '' TERM HUP
        LOG_TAG="$0"
        PID="$1"
        TARGET="$2"
        STAGED="$3"
        STAGING="$4"
        RELAUNCH="$5"
        TEST_TRASH="$6"
        OLD_VERSION="$7"
        LOGGER="$8"

        ERR_FILE="$(/usr/bin/mktemp -t "$LOG_TAG" 2>/dev/null || echo /dev/null)"
        cleanup_err() {
            if [ "$ERR_FILE" != "/dev/null" ]; then
                rm -f "$ERR_FILE" || true
            fi
        }
        trap cleanup_err EXIT

        log_failure() {
            step="$1"
            detail="$(printf '%s' "$2" | /usr/bin/tr '\r\n\t' '   ' | /usr/bin/sed 's/  */ /g; s/^ //; s/ $//')"
            "$LOGGER" -p user.err -t "$LOG_TAG" -- "$LOG_TAG: $step failed: $detail" || true
        }

        run_step() {
            step="$1"
            shift
            if "$@" >/dev/null 2>"$ERR_FILE"; then
                return 0
            else
                rc=$?
            fi
            detail=""
            if [ "$ERR_FILE" != "/dev/null" ] && [ -s "$ERR_FILE" ]; then
                detail="$(/usr/bin/tr '\r\n\t' '   ' <"$ERR_FILE" | /usr/bin/sed 's/  */ /g; s/^ //; s/ $//')"
            fi
            if [ -n "$detail" ]; then
                log_failure "$step" "exit $rc ($detail)"
            else
                log_failure "$step" "exit $rc"
            fi
            return "$rc"
        }

        i=0
        while kill -0 "$PID" 2>/dev/null; do
            i=$((i + 1))
            if [ "$i" -ge 300 ]; then
                log_failure "wait-parent" "timed out waiting for process $PID to exit"
                exit 1
            fi
            sleep 0.1
        done

        reopen_target() {
            if [ "$RELAUNCH" = "1" ] && [ -e "$TARGET" ]; then
                run_step reopen-target /usr/bin/open "$TARGET" || true
            fi
        }

        TARGET_DIR="$(dirname "$TARGET")"
        NAME="$(basename "$TARGET")"
        BASE="${NAME%.app}"
        SIBLING="$TARGET_DIR/.${NAME}.update-$$"
        BACKUP="$TARGET_DIR/$BASE $OLD_VERSION.app"
        if [ -e "$BACKUP" ]; then
            BACKUP="$TARGET_DIR/$BASE $OLD_VERSION ($$).app"
        fi

        if ! run_step stage-to-sibling mv "$STAGED" "$SIBLING"; then
            rm -rf "$SIBLING" || true
            reopen_target
            exit 1
        fi

        if ! run_step target-to-backup mv "$TARGET" "$BACKUP"; then
            mv "$SIBLING" "$STAGED" 2>/dev/null || rm -rf "$SIBLING" || true
            reopen_target
            exit 1
        fi

        if ! run_step sibling-to-target mv "$SIBLING" "$TARGET"; then
            if [ -e "$BACKUP" ] && [ ! -e "$TARGET" ]; then
                run_step restore-backup mv "$BACKUP" "$TARGET" || true
            fi
            mv "$SIBLING" "$STAGED" 2>/dev/null || rm -rf "$SIBLING" || true
            reopen_target
            exit 1
        fi

        if [ -n "$TEST_TRASH" ]; then
            mkdir -p "$TEST_TRASH"
            run_step trash-backup mv "$BACKUP" "$TEST_TRASH/$(basename "$BACKUP")-$$" || true
        elif [ -x /usr/bin/trash ]; then
            run_step trash-backup /usr/bin/trash -s "$BACKUP" || true
        else
            run_step trash-backup /usr/bin/osascript -l JavaScript -e 'ObjC.import("Foundation"); function run(argv) { var err = $(); var url = $.NSURL.fileURLWithPath(argv[0]); if (!$.NSFileManager.defaultManager.trashItemAtURLResultingItemURLError(url, null, err)) { throw new Error(err.localizedDescription.js); } }' "$BACKUP" || true
        fi

        rmdir "$STAGING" 2>/dev/null || true
        run_step touch-target touch "$TARGET"
        if [ "$RELAUNCH" = "1" ]; then
            run_step open-target /usr/bin/open "$TARGET"
        fi
        """#

    /// Spawns a shell helper that ignores TERM and HUP, waits for this process
    /// to exit, moves the staged bundle to a hidden sibling beside the target,
    /// renames the old bundle to a visible versioned sibling in the same
    /// folder, renames the staged bundle into place, moves the old sibling to
    /// the Trash, and opens the new bundle when requested. `environment` and
    /// `loggerExecutable` are for tests that inject shims to stop, fail, or
    /// capture log output from individual swap steps.
    @discardableResult
    static func launchSwapHelper(
        plan: SwapPlan,
        environment: [String: String]? = nil,
        loggerExecutable: URL = URL(fileURLWithPath: "/usr/bin/logger")
    ) throws -> Int32 {
        let safeVersion = String(
            plan.currentVersion.filter {
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_")
            }
        )
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", swapHelperScript, swapHelperLogTag,
            String(plan.parentPID),
            plan.targetURL.path(percentEncoded: false),
            plan.staged.appURL.path(percentEncoded: false),
            plan.staged.stagingDirectory.path(percentEncoded: false),
            plan.relaunch ? "1" : "0",
            plan.trashDirectory?.path(percentEncoded: false) ?? "",
            safeVersion.isEmpty ? "previous" : safeVersion,
            loggerExecutable.path(percentEncoded: false),
        ]
        if let environment {
            process.environment = environment
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return process.processIdentifier
        } catch {
            throw UpdateError.swapHelperFailed
        }
    }

    @MainActor
    static func reveal(_ staged: StagedUpdate) {
        NSWorkspace.shared.activateFileViewerSelecting([staged.appURL])
    }
}
