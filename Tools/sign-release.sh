#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Verifies a drafted GitHub release disk image against its build provenance
# attestation and local git tag, signs its canonical release statement with the
# owner's release key, and uploads Polycop-X.Y.Z.dmg.sig to the draft.
#
# Usage:
#   Tools/sign-release.sh <tag> --key <key-file> [--repo miravassor/polycop] [--clobber] [--dry-run]

set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIGNER="$ROOT/build/polycop-release-sign"
VERIFIER_SRC="$ROOT/App/Polycop/Application/UpdateSignature.swift"
SIGNER_SRC="$ROOT/Tools/release-signer.swift"
EXPECTED_CANONICAL_REPO="miravassor/polycop"
EXPECTED_CANONICAL_REPO_ID="1374799774"

usage() {
    echo "Usage: Tools/sign-release.sh <tag> --key <key-file> [--repo miravassor/polycop] [--clobber] [--dry-run]" >&2
    exit 2
}

if [ "$#" -lt 1 ]; then
    usage
fi

TAG="$1"
shift
KEY_FILE="${POLYCOP_RELEASE_KEY:-}"
REPO="$EXPECTED_CANONICAL_REPO"
CLOBBER=0
DRY_RUN=0
PASSPHRASE_FD=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --key)
            [ "$#" -ge 2 ] || usage
            KEY_FILE="$2"
            shift 2
            ;;
        --repo)
            [ "$#" -ge 2 ] || usage
            REPO="$2"
            shift 2
            ;;
        --clobber)
            CLOBBER=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --passphrase-fd)
            # For automated tests only.
            [ "$#" -ge 2 ] || usage
            PASSPHRASE_FD="$2"
            shift 2
            ;;
        *)
            usage
            ;;
    esac
done

if ! [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: tag must match vX.Y.Z (got '$TAG')." >&2
    exit 1
fi
if [ -z "$KEY_FILE" ] || [ ! -f "$KEY_FILE" ]; then
    echo "error: pass --key <key-file> pointing to an existing release key." >&2
    exit 1
fi
if ! command -v gh >/dev/null 2>&1; then
    echo "error: gh CLI is required." >&2
    exit 1
fi

VERSION="${TAG#v}"
DMG_NAME="Polycop-${VERSION}.dmg"
SHA_NAME="${DMG_NAME}.sha256"
SIG_NAME="${DMG_NAME}.sig"

LOCAL_COMMIT="$(git -C "$ROOT" rev-parse --verify "refs/tags/${TAG}^{commit}" 2>/dev/null || true)"
if [ -z "$LOCAL_COMMIT" ]; then
    echo "error: local git tag '$TAG' not found. Fetch and verify the tag before signing." >&2
    exit 1
fi

REPO_ID="$(gh api "repos/$REPO" --jq .id)"
if ! [[ "$REPO_ID" =~ ^[0-9]+$ ]]; then
    echo "error: could not resolve repository ID for '$REPO'." >&2
    exit 1
fi
if [ "$REPO" = "$EXPECTED_CANONICAL_REPO" ] && [ "$REPO_ID" != "$EXPECTED_CANONICAL_REPO_ID" ]; then
    echo "error: repository ID mismatch (expected $EXPECTED_CANONICAL_REPO_ID, got $REPO_ID)." >&2
    exit 1
fi

umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/polycop-sign.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

RELEASE_JSON="$WORK/release.json"
gh release view "$TAG" --repo "$REPO" --json isDraft,tagName,assets > "$RELEASE_JSON"

META="$(python3 - "$RELEASE_JSON" "$TAG" "$DMG_NAME" "$SHA_NAME" "$SIG_NAME" "$CLOBBER" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as f:
    release = json.load(f)
tag, dmg_name, sha_name, sig_name, clobber = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5], sys.argv[6] == "1"

if not release.get("isDraft"):
    sys.stderr.write(f"error: release {tag} is not a draft; refusing to sign a published release.\n")
    sys.exit(1)
if release.get("tagName") != tag:
    sys.stderr.write(f"error: release tag mismatch (expected {tag}, got {release.get('tagName')}).\n")
    sys.exit(1)

assets = release.get("assets") or []
dmgs = [a for a in assets if a.get("name") == dmg_name]
if len(dmgs) != 1:
    sys.stderr.write(f"error: expected exactly one {dmg_name} asset in draft {tag}, found {len(dmgs)}.\n")
    sys.exit(1)
dmg_size = dmgs[0].get("size")
if not isinstance(dmg_size, int) or dmg_size <= 0:
    sys.stderr.write(f"error: invalid size for {dmg_name}.\n")
    sys.exit(1)

has_sig = any(a.get("name") == sig_name for a in assets)
if has_sig and not clobber:
    sys.stderr.write(f"error: {sig_name} already exists on draft {tag} (pass --clobber to replace it).\n")
    sys.exit(1)

has_sha = any(a.get("name") == sha_name for a in assets)
print(f"{dmg_size} {1 if has_sha else 0}")
PY
)"
EXPECTED_SIZE="${META%% *}"
HAS_SHA="${META##* }"

gh release download "$TAG" --repo "$REPO" --dir "$WORK" --pattern "$DMG_NAME"
ACTUAL_SIZE="$(stat -f '%z' "$WORK/$DMG_NAME")"
if [ "$ACTUAL_SIZE" != "$EXPECTED_SIZE" ]; then
    echo "error: downloaded $DMG_NAME size ($ACTUAL_SIZE) does not match draft metadata ($EXPECTED_SIZE)." >&2
    exit 1
fi

LOCAL_SHA256="$(shasum -a 256 "$WORK/$DMG_NAME" | awk '{print tolower($1)}')"
if [ "${#LOCAL_SHA256}" -ne 64 ]; then
    echo "error: failed to compute SHA-256 of $DMG_NAME." >&2
    exit 1
fi

if [ "$HAS_SHA" = "1" ]; then
    gh release download "$TAG" --repo "$REPO" --dir "$WORK" --pattern "$SHA_NAME"
    python3 - "$WORK/$SHA_NAME" "$DMG_NAME" "$LOCAL_SHA256" <<'PY'
import sys

with open(sys.argv[1], "r", encoding="utf-8") as f:
    tokens = f.read().strip().split()
expected_name, expected_sha = sys.argv[2], sys.argv[3]
if len(tokens) != 2:
    sys.stderr.write("error: malformed .sha256 sidecar on draft.\n")
    sys.exit(1)
name = tokens[1][1:] if tokens[1].startswith("*") else tokens[1]
if tokens[0].lower() != expected_sha or name != expected_name:
    sys.stderr.write("error: .sha256 sidecar does not match downloaded disk image.\n")
    sys.exit(1)
PY
fi

ATTEST_JSON="$WORK/attestation.json"
gh attestation verify "$WORK/$DMG_NAME" \
    --repo "$REPO" \
    --signer-workflow "$REPO/.github/workflows/release.yml" \
    --source-ref "refs/tags/$TAG" \
    --source-digest "$LOCAL_COMMIT" \
    --predicate-type "https://slsa.dev/provenance/v1" \
    --deny-self-hosted-runners \
    --format json > "$ATTEST_JSON"

python3 - "$ATTEST_JSON" "$REPO_ID" "$TAG" "$LOCAL_COMMIT" "$DMG_NAME" "$LOCAL_SHA256" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as f:
    entries = json.load(f)
repo_id, tag, local_commit, dmg_name, local_sha = sys.argv[2:7]
expected_ref = f"refs/tags/{tag}"

if not isinstance(entries, list) or not entries:
    sys.stderr.write("error: attestation verification returned no results.\n")
    sys.exit(1)

matched = False
for entry in entries:
    vr = entry.get("verificationResult") or {}
    cert = (vr.get("signature") or {}).get("certificate") or {}
    stmt = vr.get("statement") or {}
    subjects = stmt.get("subject") or []

    cert_ok = (
        str(cert.get("sourceRepositoryIdentifier")) == repo_id
        and cert.get("sourceRepositoryRef") == expected_ref
        and cert.get("sourceRepositoryDigest") == local_commit
        and cert.get("buildTrigger") == "push"
        and cert.get("runnerEnvironment") == "github-hosted"
    )
    subject_ok = any(
        (s.get("digest") or {}).get("sha256", "").lower() == local_sha
        and (s.get("name") is None or s.get("name") == dmg_name)
        for s in subjects
    )
    if cert_ok and subject_ok:
        matched = True
        break

if not matched:
    sys.stderr.write(
        "error: verified attestation did not match repository ID, tag, local commit, push event, hosted runner, and digest.\n"
    )
    sys.exit(1)
PY

if [ ! -x "$SIGNER" ] || [ "$VERIFIER_SRC" -nt "$SIGNER" ] || [ "$SIGNER_SRC" -nt "$SIGNER" ]; then
    mkdir -p "$ROOT/build"
    xcrun swiftc -O -swift-version 6 -parse-as-library \
        "$VERIFIER_SRC" "$SIGNER_SRC" -o "$SIGNER"
fi

PUB_INFO="$("$SIGNER" public-key --key "$KEY_FILE")"
PUB_KEY="$(printf '%s\n' "$PUB_INFO" | sed -n 's/^Public key: //p')"
PUB_FP="$(printf '%s\n' "$PUB_INFO" | sed -n 's/^Fingerprint: //p')"

echo "Verified draft release before signing:"
echo "  Repository:  $REPO (id $REPO_ID)"
echo "  Tag:         $TAG (version $VERSION)"
echo "  Commit:      $LOCAL_COMMIT"
echo "  Asset:       $DMG_NAME ($EXPECTED_SIZE bytes)"
echo "  SHA-256:     $LOCAL_SHA256"
echo "  Signer key:  $PUB_FP"

SIGN_ARGS=(
    sign
    --key "$KEY_FILE"
    --repo-id "$REPO_ID"
    --tag "$TAG"
    --asset "$DMG_NAME"
    --size "$EXPECTED_SIZE"
    --sha256 "$LOCAL_SHA256"
    --output "$WORK/$SIG_NAME"
)
if [ -n "$PASSPHRASE_FD" ]; then
    SIGN_ARGS+=(--passphrase-fd "$PASSPHRASE_FD")
fi

"$SIGNER" "${SIGN_ARGS[@]}"

"$SIGNER" verify \
    --sig "$WORK/$SIG_NAME" \
    --repo-id "$REPO_ID" \
    --tag "$TAG" \
    --asset "$DMG_NAME" \
    --size "$EXPECTED_SIZE" \
    --sha256 "$LOCAL_SHA256" \
    --public-key "$PUB_KEY"

if [ "$DRY_RUN" = "1" ]; then
    echo "Dry run complete; signature was not uploaded."
    exit 0
fi

UPLOAD_ARGS=("$TAG" "$WORK/$SIG_NAME" --repo "$REPO")
if [ "$CLOBBER" = "1" ]; then
    UPLOAD_ARGS+=(--clobber)
fi
gh release upload "${UPLOAD_ARGS[@]}"
echo "Uploaded $SIG_NAME to draft $TAG. Review the draft on GitHub before publishing."
