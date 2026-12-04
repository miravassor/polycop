#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Verifies a drafted GitHub release disk image from a clean checkout of <tag>
# against the maintainer's local signing record (never GitHub's latest
# release), compiles the signer fresh into a temporary directory, reviews the
# commits and sensitive files changed since the last signed release, signs the
# canonical release statement, uploads Polycop-X.Y.Z.dmg.sig in place of any
# file of that name on the draft, and updates the local signing record.
#
# Usage:
#   Tools/sign-release.sh <tag> --key <key-file> [--record <record-file>]
#       [--init-since <base-tag>] [--allow-keys <fp1>,<fp2>]
#       [--dry-run]
#   --dry-run  verify everything and print the review without signing,
#              uploading, or updating the record

set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERIFIER_SRC="$ROOT/App/Polycop/Application/UpdateSignature.swift"
DIGEST_SRC="$ROOT/App/Polycop/Support/FileDigest.swift"
SIGNER_SRC="$ROOT/Tools/release-signer.swift"

if [ "$#" -lt 3 ]; then
    echo "Usage: Tools/sign-release.sh <tag> --key <key-file> [--record <record-file>] [--init-since <base-tag>] [--allow-keys <fp1>,<fp2>] [--dry-run]" >&2
    echo "  --dry-run  verify everything and print the review without signing, uploading, or updating the record" >&2
    exit 2
fi

TAG="$1"
shift

if ! [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: tag must match vX.Y.Z (got '$TAG')." >&2
    exit 1
fi

LOCAL_COMMIT="$(git -C "$ROOT" rev-parse --verify "refs/tags/${TAG}^{commit}" 2>/dev/null || true)"
if [ -z "$LOCAL_COMMIT" ]; then
    echo "error: local git tag '$TAG' not found. Fetch and verify the tag before signing." >&2
    exit 1
fi
HEAD_COMMIT="$(git -C "$ROOT" rev-parse --verify HEAD 2>/dev/null || true)"
if [ "$HEAD_COMMIT" != "$LOCAL_COMMIT" ]; then
    echo "error: checkout HEAD ($HEAD_COMMIT) is not at tag '$TAG' ($LOCAL_COMMIT). Check out '$TAG' in a clean tree before signing." >&2
    exit 1
fi
DIRTY="$(git -C "$ROOT" status --porcelain)"
if [ -n "$DIRTY" ]; then
    echo "error: working tree is not clean. Sign from a clean checkout of tag '$TAG'." >&2
    exit 1
fi

umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/polycop-sign.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
SIGNER="$WORK/polycop-release-sign"

xcrun swiftc -swift-version 6 -parse-as-library \
    "$VERIFIER_SRC" "$DIGEST_SRC" "$SIGNER_SRC" -o "$SIGNER"

"$SIGNER" sign --repo-root "$ROOT" --work-dir "$WORK" --tag "$TAG" --commit "$LOCAL_COMMIT" ${1+"$@"}
