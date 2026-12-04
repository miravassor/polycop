#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Creates a Polycop release signing key pair outside the repository:
#   --primary <file>  Secure Enclave P-256 key (Touch ID required to sign)
#   --backup  <file>  Passphrase-encrypted offline P-256 key (AES-256-GCM + PBKDF2)
#
# Never prints or writes a private key in clear, refuses to overwrite an
# existing file, refuses any path inside the repository working tree, and
# compiles the signer fresh into a temporary directory each run.

set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERIFIER_SRC="$ROOT/App/Polycop/Application/UpdateSignature.swift"
DIGEST_SRC="$ROOT/App/Polycop/Support/FileDigest.swift"
SIGNER_SRC="$ROOT/Tools/release-signer.swift"

if [ "$#" -lt 2 ]; then
    echo "Usage:" >&2
    echo "  Tools/make-release-key.sh --primary <output-file>" >&2
    echo "  Tools/make-release-key.sh --backup <output-file>" >&2
    exit 2
fi

umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/polycop-keygen.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
SIGNER="$WORK/polycop-release-sign"

xcrun swiftc -swift-version 6 -parse-as-library \
    "$VERIFIER_SRC" "$DIGEST_SRC" "$SIGNER_SRC" -o "$SIGNER"

"$SIGNER" keygen --forbid-under "$ROOT" "$@"
