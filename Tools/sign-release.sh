#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Verifies a drafted GitHub release disk image against its build provenance
# attestation, local git tag and ancestry from the last published release,
# prints the commits and sensitive files changed since that release, signs the
# canonical release statement, and uploads Polycop-X.Y.Z.dmg.sig to the draft.
#
# Usage:
#   Tools/sign-release.sh <tag> --key <key-file> [--repo miravassor/polycop] [--clobber] [--dry-run]

set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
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

umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/polycop-sign.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
SIGNER="$WORK/polycop-release-sign"

xcrun swiftc -O -swift-version 6 -parse-as-library \
    "$VERIFIER_SRC" "$SIGNER_SRC" -o "$SIGNER"

gh api "repos/$REPO" > "$WORK/repo.json"
gh api "repos/$REPO/releases/latest" > "$WORK/latest.json"
gh release view "$TAG" --repo "$REPO" --json isDraft,tagName,assets > "$WORK/release.json"

INSPECT_ARGS=(
    inspect-draft
    --repo-json "$WORK/repo.json"
    --latest-json "$WORK/latest.json"
    --release-json "$WORK/release.json"
    --tag "$TAG"
)
if [ "$REPO" = "$EXPECTED_CANONICAL_REPO" ]; then
    INSPECT_ARGS+=(--expected-repo-id "$EXPECTED_CANONICAL_REPO_ID")
fi
if [ "$CLOBBER" = "1" ]; then
    INSPECT_ARGS+=(--clobber)
fi
read -r REPO_ID EXPECTED_SIZE HAS_SHA _HAS_SIG PREV_TAG <<< "$("$SIGNER" "${INSPECT_ARGS[@]}")"

PREV_COMMIT="$(git -C "$ROOT" rev-parse --verify "refs/tags/${PREV_TAG}^{commit}" 2>/dev/null || true)"
if [ -z "$PREV_COMMIT" ]; then
    echo "error: local git tag '$PREV_TAG' (last published release) not found. Fetch tags before signing." >&2
    exit 1
fi
if ! git -C "$ROOT" merge-base --is-ancestor "$PREV_COMMIT" "$LOCAL_COMMIT"; then
    echo "error: tag '$TAG' does not descend from the last published release '$PREV_TAG'." >&2
    exit 1
fi

gh release download "$TAG" --repo "$REPO" --dir "$WORK" --pattern "$DMG_NAME"
if [ "$HAS_SHA" = "1" ]; then
    gh release download "$TAG" --repo "$REPO" --dir "$WORK" --pattern "$SHA_NAME"
fi

gh attestation verify "$WORK/$DMG_NAME" \
    --repo "$REPO" \
    --signer-workflow "$REPO/.github/workflows/release.yml" \
    --source-ref "refs/tags/$TAG" \
    --source-digest "$LOCAL_COMMIT" \
    --predicate-type "https://slsa.dev/provenance/v1" \
    --deny-self-hosted-runners \
    --format json > "$WORK/attestation.json"

CHECK_ARGS=(
    check-draft
    --repo-id "$REPO_ID"
    --tag "$TAG"
    --commit "$LOCAL_COMMIT"
    --dmg "$WORK/$DMG_NAME"
    --expected-size "$EXPECTED_SIZE"
    --attestation-json "$WORK/attestation.json"
)
if [ "$HAS_SHA" = "1" ]; then
    CHECK_ARGS+=(--sha256-file "$WORK/$SHA_NAME")
fi
LOCAL_SHA256="$("$SIGNER" "${CHECK_ARGS[@]}")"

PUB_INFO="$("$SIGNER" public-key --key "$KEY_FILE")"
PUB_KEY="$(printf '%s\n' "$PUB_INFO" | sed -n 's/^Public key: //p')"
PUB_FP="$(printf '%s\n' "$PUB_INFO" | sed -n 's/^Fingerprint: //p')"

echo "Commits since $PREV_TAG ($PREV_TAG..$TAG):"
git -C "$ROOT" log --format='  %h %an: %s' "${PREV_TAG}..${TAG}"
echo "Sensitive files changed since $PREV_TAG (.github, Tools, updater):"
SENSITIVE_DIFF="$(git -C "$ROOT" diff --stat "${PREV_TAG}..${TAG}" -- \
    .github Tools \
    'App/Polycop/Application/Update*' \
    'App/Polycop/Application/AppDelegate.swift' \
    'App/Polycop/Application/PolycopApp.swift' \
    'App/Polycop/Views/UpdateView.swift')"
if [ -n "$SENSITIVE_DIFF" ]; then
    printf '%s\n' "$SENSITIVE_DIFF"
else
    echo "  (none)"
fi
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
