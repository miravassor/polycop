#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# End-to-end tests for Tools/make-release-key.sh, Tools/sign-release.sh and
# Tools/release-signer.swift using throwaway offline keys, a temporary git
# repository and a fake gh CLI. Runs without network access or Touch ID.

set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/polycop-tools-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

expect_fail() {
    local pattern="$1"
    shift
    local err_file="$WORK/last.err"
    if "$@" >/dev/null 2>"$err_file"; then
        fail "expected failure matching '$pattern': $*"
    fi
    if ! grep -q "$pattern" "$err_file"; then
        echo "--- stderr ---" >&2
        cat "$err_file" >&2
        fail "expected error matching '$pattern'"
    fi
}

# 1. Strict Swift 6 compile with warnings as errors.
xcrun swiftc -O -swift-version 6 -warnings-as-errors -parse-as-library \
    "$ROOT/App/Polycop/Application/UpdateSignature.swift" \
    "$ROOT/Tools/release-signer.swift" \
    -o "$WORK/compile-check"
rm -f "$WORK/compile-check"

# 2. Build an isolated scratch git repository holding copies of the tools.
REPO_DIR="$WORK/repo"
mkdir -p "$REPO_DIR/Tools" "$REPO_DIR/App/Polycop/Application" "$REPO_DIR/.github/workflows"
cp "$ROOT/Tools/make-release-key.sh" "$ROOT/Tools/sign-release.sh" "$ROOT/Tools/release-signer.swift" "$REPO_DIR/Tools/"
chmod +x "$REPO_DIR/Tools/make-release-key.sh" "$REPO_DIR/Tools/sign-release.sh"

git -C "$REPO_DIR" init -q -b main
git -C "$REPO_DIR" config user.name "Polycop Test"
git -C "$REPO_DIR" config user.email "test@example.invalid"

# Tag v0.4.0: last release before the updater existed (no UpdateSignature.swift).
printf 'name: Release\n' > "$REPO_DIR/.github/workflows/release.yml"
git -C "$REPO_DIR" add .
git -C "$REPO_DIR" commit -q -m "release 0.4.0"
git -C "$REPO_DIR" tag v0.4.0

cp "$ROOT/App/Polycop/Application/UpdateSignature.swift" "$REPO_DIR/App/Polycop/Application/UpdateSignature.swift"

# 3. Test make-release-key.sh with throwaway backup keys.
expect_fail "refusing to store a signing key inside the repository" bash -c \
    '"$1" --backup "$2" --passphrase-fd 0 </dev/null' _ \
    "$REPO_DIR/Tools/make-release-key.sh" "$REPO_DIR/inside.key"

ln -s "$REPO_DIR" "$WORK/repo-link"
expect_fail "refusing to store a signing key inside the repository" bash -c \
    '"$1" --backup "$2" --passphrase-fd 0 </dev/null' _ \
    "$REPO_DIR/Tools/make-release-key.sh" "$WORK/repo-link/via-symlink.key"

PASS="correct-horse-battery-staple-2026"
KEY_A="$WORK/keys/key-a.enc.json"
KEY_B="$WORK/keys/key-b.enc.json"
KEY_C="$WORK/keys/key-c.enc.json"

expect_fail "at least 16" bash -c \
    'printf "too-short\n" | "$1" --backup "$2" --passphrase-fd 0' _ \
    "$REPO_DIR/Tools/make-release-key.sh" "$KEY_A"
[ ! -e "$KEY_A" ] || fail "short passphrase left key file behind"

make_backup_key() {
    local dest="$1"
    local out_file="$2"
    printf '%s\n' "$PASS" | "$REPO_DIR/Tools/make-release-key.sh" --backup "$dest" --passphrase-fd 0 > "$out_file"
    [ "$(stat -f '%Lp' "$dest")" = "600" ] || fail "$dest mode is not 0600"
    tail -n 1 "$out_file"
}

PUB_A="$(make_backup_key "$KEY_A" "$WORK/key-a.out")"
PUB_B="$(make_backup_key "$KEY_B" "$WORK/key-b.out")"
PUB_C="$(make_backup_key "$KEY_C" "$WORK/key-c.out")"
[ "$(stat -f '%Lp' "$WORK/keys")" = "700" ] || fail "keys directory mode is not 0700"

expect_fail "Refusing to overwrite" bash -c \
    'printf "%s\n" "$1" | "$2" --backup "$3" --passphrase-fd 0' _ \
    "$PASS" "$REPO_DIR/Tools/make-release-key.sh" "$KEY_A"

# 4. Create tags with empty keys (v0.5.2), single key (v0.5.3), non-descendant (v0.5.1),
#    first updater release pinning A+B (v0.5.0), and rotation release pinning C+B (v0.6.0).
write_update_signature() {
    local pins="$1"
    mkdir -p "$REPO_DIR/App/Polycop/Application"
    sed "s|^    static let pinnedPublicKeys: \[String\] = \[\]$|    static let pinnedPublicKeys: [String] = [$pins]|" \
        "$ROOT/App/Polycop/Application/UpdateSignature.swift" \
        > "$REPO_DIR/App/Polycop/Application/UpdateSignature.swift"
}

# v0.5.2: empty pinnedPublicKeys (must be refused)
rm -f "$REPO_DIR/App/Polycop/Application/UpdateSignature.swift"
git -C "$REPO_DIR" checkout -q -b branch-empty v0.4.0
mkdir -p "$REPO_DIR/App/Polycop/Application"
cp "$ROOT/App/Polycop/Application/UpdateSignature.swift" "$REPO_DIR/App/Polycop/Application/UpdateSignature.swift"
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "empty pinned keys"
git -C "$REPO_DIR" tag v0.5.2

# v0.5.3: only one pinned key (must be refused)
git -C "$REPO_DIR" checkout -q -b branch-one v0.4.0
write_update_signature "\"$PUB_A\""
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "one pinned key"
git -C "$REPO_DIR" tag v0.5.3

# v0.5.1: orphan commit not descending from v0.4.0 (must be refused)
git -C "$REPO_DIR" checkout -q --orphan orphan-branch
write_update_signature "\"$PUB_A\", \"$PUB_B\""
git -C "$REPO_DIR" add .
git -C "$REPO_DIR" commit -q -m "orphan release"
git -C "$REPO_DIR" tag v0.5.1

# v0.5.0: valid descendant of v0.4.0 pinning A and B, plus a .github change
git -C "$REPO_DIR" checkout -q main
write_update_signature "\"$PUB_A\", \"$PUB_B\""
printf 'name: Release\n# reviewed change\n' > "$REPO_DIR/.github/workflows/release.yml"
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift .github/workflows/release.yml
git -C "$REPO_DIR" commit -q -m "add updater with primary and backup keys"
git -C "$REPO_DIR" tag v0.5.0
COMMIT_050="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.0^{commit}')"

# v0.6.0: valid descendant of v0.5.0 rotating primary A -> C while keeping backup B
write_update_signature "\"$PUB_C\", \"$PUB_B\""
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "rotate primary signing key"
git -C "$REPO_DIR" tag v0.6.0
COMMIT_060="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.6.0^{commit}')"

# 5. Fake gh CLI backed by local mock files.
MOCK_BIN="$WORK/mock-bin"
ASSETS_DIR="$WORK/assets"
mkdir -p "$MOCK_BIN" "$ASSETS_DIR"

cat > "$MOCK_BIN/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "$1 ${2:-}" in
    "api repos/miravassor/polycop")
        printf '{"id": %s}\n' "${MOCK_REPO_ID:-1374799774}"
        ;;
    "api repos/miravassor/polycop/releases/latest")
        printf '{"tag_name": "%s"}\n' "${MOCK_LATEST_TAG}"
        ;;
    "release view")
        cat "$MOCK_RELEASE_JSON"
        ;;
    "release download")
        DIR=""
        PAT=""
        shift 2
        while [ "$#" -gt 0 ]; do
            case "$1" in
                --dir) DIR="$2"; shift 2 ;;
                --pattern) PAT="$2"; shift 2 ;;
                *) shift ;;
            esac
        done
        cp "$MOCK_ASSETS_DIR/$PAT" "$DIR/$PAT"
        ;;
    "attestation verify")
        if [ "${MOCK_ATTEST_FAIL:-0}" = "1" ]; then
            echo "attestation verification failed" >&2
            exit 1
        fi
        cat "$MOCK_ATTEST_JSON"
        ;;
    "release upload")
        shift 2
        UPLOAD_FILE="$2"
        cp "$UPLOAD_FILE" "$MOCK_ASSETS_DIR/$(basename "$UPLOAD_FILE")"
        ;;
    *)
        echo "unexpected mock gh call: $*" >&2
        exit 99
        ;;
esac
SH
chmod +x "$MOCK_BIN/gh"

setup_mock_draft() {
    local tag="$1"
    local latest_tag="$2"
    local commit="$3"
    local is_draft="$4"
    local runner_env="$5"
    local version="${tag#v}"
    local dmg_name="Polycop-${version}.dmg"
    local sha_name="${dmg_name}.sha256"
    local sig_name="${dmg_name}.sig"

    printf 'synthetic-dmg-%s' "$version" > "$ASSETS_DIR/$dmg_name"
    local dmg_size
    dmg_size="$(stat -f '%z' "$ASSETS_DIR/$dmg_name")"
    local dmg_sha
    dmg_sha="$(shasum -a 256 "$ASSETS_DIR/$dmg_name" | awk '{print tolower($1)}')"
    printf '%s  %s\n' "$dmg_sha" "$dmg_name" > "$ASSETS_DIR/$sha_name"

    local sig_json=""
    if [ -f "$ASSETS_DIR/$sig_name" ]; then
        local sig_size
        sig_size="$(stat -f '%z' "$ASSETS_DIR/$sig_name")"
        sig_json=",{\"name\":\"$sig_name\",\"size\":$sig_size}"
    fi

    export MOCK_LATEST_TAG="$latest_tag"
    export MOCK_ASSETS_DIR="$ASSETS_DIR"
    export MOCK_RELEASE_JSON="$WORK/release.json"
    export MOCK_ATTEST_JSON="$WORK/attest.json"
    export MOCK_REPO_ID="1374799774"
    export MOCK_ATTEST_FAIL="0"

    printf '{"isDraft":%s,"tagName":"%s","assets":[{"name":"%s","size":%s},{"name":"%s","size":84}%s]}\n' \
        "$is_draft" "$tag" "$dmg_name" "$dmg_size" "$sha_name" "$sig_json" > "$MOCK_RELEASE_JSON"
    printf '[{"verificationResult":{"signature":{"certificate":{"sourceRepositoryIdentifier":"1374799774","sourceRepositoryRef":"refs/tags/%s","sourceRepositoryDigest":"%s","buildTrigger":"push","runnerEnvironment":"%s"}},"statement":{"subject":[{"name":"%s","digest":{"sha256":"%s"}}]}}}]\n' \
        "$tag" "$commit" "$runner_env" "$dmg_name" "$dmg_sha" > "$MOCK_ATTEST_JSON"
}

run_sign() {
    local pass="$1"
    shift
    printf '%s\n' "$pass" | PATH="$MOCK_BIN:$PATH" "$REPO_DIR/Tools/sign-release.sh" "$@" --passphrase-fd 0
}

# 6. Refusal checks on v0.5.0 (latest published: v0.4.0).
setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" false github-hosted
expect_fail "not a draft" run_sign "$PASS" v0.5.0 --key "$KEY_A"

setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" true github-hosted
MOCK_REPO_ID="999999" expect_fail "repository ID mismatch" run_sign "$PASS" v0.5.0 --key "$KEY_A"

COMMIT_051="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.1^{commit}')"
setup_mock_draft v0.5.1 v0.4.0 "$COMMIT_051" true github-hosted
expect_fail "does not descend" run_sign "$PASS" v0.5.1 --key "$KEY_A"

COMMIT_052="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.2^{commit}')"
setup_mock_draft v0.5.2 v0.4.0 "$COMMIT_052" true github-hosted
expect_fail "must pin exactly 2 keys" run_sign "$PASS" v0.5.2 --key "$KEY_A"

COMMIT_053="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.3^{commit}')"
setup_mock_draft v0.5.3 v0.4.0 "$COMMIT_053" true github-hosted
expect_fail "must pin exactly 2 keys" run_sign "$PASS" v0.5.3 --key "$KEY_A"

# Unpinned signing key C refused on v0.5.0 (which pins A and B)
setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" true github-hosted
expect_fail "not pinned" run_sign "$PASS" v0.5.0 --key "$KEY_C"

# Wrong passphrase and tampered AAD refused
expect_fail "wrong passphrase or damaged file" run_sign "wrong-passphrase-16-chars" v0.5.0 --key "$KEY_A"
sed 's/600000/600001/' "$KEY_A" > "$WORK/tampered.enc.json"
expect_fail "wrong passphrase or damaged file" run_sign "$PASS" v0.5.0 --key "$WORK/tampered.enc.json"

# Sidecar mismatch, commit mismatch, self-hosted runner, failed attestation
printf '%s  Polycop-0.5.0.dmg\n' "$(printf '0%.0s' {1..64})" > "$ASSETS_DIR/Polycop-0.5.0.dmg.sha256"
expect_fail "sidecar does not match" run_sign "$PASS" v0.5.0 --key "$KEY_A"

setup_mock_draft v0.5.0 v0.4.0 "$(printf '0%.0s' {1..40})" true github-hosted
expect_fail "did not match" run_sign "$PASS" v0.5.0 --key "$KEY_A"

setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" true self-hosted
expect_fail "did not match" run_sign "$PASS" v0.5.0 --key "$KEY_A"

setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" true github-hosted
MOCK_ATTEST_FAIL="1" expect_fail "attestation verification failed" run_sign "$PASS" v0.5.0 --key "$KEY_A"

# 7. Dry run prints commits and sensitive files without uploading.
setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" true github-hosted
run_sign "$PASS" v0.5.0 --key "$KEY_A" --dry-run > "$WORK/dry.out"
grep -q "add updater with primary and backup keys" "$WORK/dry.out" || fail "missing commit log"
grep -q ".github/workflows/release.yml" "$WORK/dry.out" || fail "missing .github diff"
grep -q "UpdateSignature.swift" "$WORK/dry.out" || fail "missing updater diff"
[ ! -e "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" ] || fail "dry run uploaded a signature"

# 8. Sign v0.5.0 with A, refuse duplicate A, append B, replace with --clobber.
run_sign "$PASS" v0.5.0 --key "$KEY_A" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line"

setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" true github-hosted
expect_fail "already signed" run_sign "$PASS" v0.5.0 --key "$KEY_A"

run_sign "$PASS" v0.5.0 --key "$KEY_B" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" | tr -d ' ')" = "2" ] || fail "expected 2 sig lines after append"

setup_mock_draft v0.5.0 v0.4.0 "$COMMIT_050" true github-hosted
run_sign "$PASS" v0.5.0 --key "$KEY_A" --clobber >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line after --clobber"

# 9. Key rotation on v0.6.0 (v0.5.0 pinned A+B; v0.6.0 pins C+B):
#    signing first with C alone must fail; signing with B then appending C must pass.
setup_mock_draft v0.6.0 v0.5.0 "$COMMIT_060" true github-hosted
expect_fail "not pinned" run_sign "$PASS" v0.6.0 --key "$KEY_C"

run_sign "$PASS" v0.6.0 --key "$KEY_B" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.6.0.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line on v0.6.0"

setup_mock_draft v0.6.0 v0.5.0 "$COMMIT_060" true github-hosted
run_sign "$PASS" v0.6.0 --key "$KEY_C" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.6.0.dmg.sig" | tr -d ' ')" = "2" ] || fail "expected 2 sig lines on rotated v0.6.0"

# 10. Signer binary was compiled only in temporary folders, never kept in build/.
[ ! -e "$REPO_DIR/build/polycop-release-sign" ] || fail "signer binary persisted in build/"
[ ! -e "$ROOT/build/polycop-release-sign" ] || fail "signer binary persisted in checkout build/"

echo "✔ Release tools tests passed."
