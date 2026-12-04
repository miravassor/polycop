#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Creates a Polycop release signing key pair outside the repository:
#   --primary <file>  Secure Enclave P-256 key (Touch ID required to sign)
#   --backup  <file>  Passphrase-encrypted offline P-256 key (AES-256-GCM + PBKDF2)
#
# Never prints or writes a private key in clear, refuses to overwrite an
# existing file, and refuses any path inside the repository working tree.

set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIGNER="$ROOT/build/polycop-release-sign"
VERIFIER_SRC="$ROOT/App/Polycop/Application/UpdateSignature.swift"
SIGNER_SRC="$ROOT/Tools/release-signer.swift"

usage() {
    echo "Usage:" >&2
    echo "  Tools/make-release-key.sh --primary <output-file> [--user-presence]" >&2
    echo "  Tools/make-release-key.sh --backup <output-file>" >&2
    exit 2
}

if [ "$#" -lt 2 ]; then
    usage
fi

TARGET=""
i=1
while [ "$i" -le "$#" ]; do
    arg="${!i}"
    case "$arg" in
        --primary | --backup)
            next=$((i + 1))
            if [ "$next" -gt "$#" ]; then usage; fi
            TARGET="${!next}"
            i=$((i + 2))
            ;;
        --passphrase-fd)
            next=$((i + 1))
            if [ "$next" -gt "$#" ]; then usage; fi
            i=$((i + 2))
            ;;
        --user-presence)
            i=$((i + 1))
            ;;
        *)
            usage
            ;;
    esac
done

if [ -z "$TARGET" ]; then
    usage
fi

# Refuse any output path inside the repository so keys cannot be committed.
if ! python3 - "$ROOT" "$TARGET" <<'PY'
import os
import sys

root = os.path.realpath(sys.argv[1])
target = os.path.realpath(os.path.abspath(sys.argv[2]))
if target == root or target.startswith(root + os.sep):
    sys.stderr.write("error: refusing to store a signing key inside the repository.\n")
    sys.exit(1)
PY
then
    exit 1
fi

if [ ! -x "$SIGNER" ] || [ "$VERIFIER_SRC" -nt "$SIGNER" ] || [ "$SIGNER_SRC" -nt "$SIGNER" ]; then
    mkdir -p "$ROOT/build"
    xcrun swiftc -O -swift-version 6 -parse-as-library \
        "$VERIFIER_SRC" "$SIGNER_SRC" -o "$SIGNER"
fi

exec "$SIGNER" keygen "$@"
