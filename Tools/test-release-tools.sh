#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# End-to-end tests for Tools/make-release-key.sh, Tools/sign-release.sh and
# Tools/release-signer.swift using throwaway offline keys, a temporary git
# repository and a strict fake gh CLI. Runs without network access or Touch ID.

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
    if ! grep -Eq "$pattern" "$err_file"; then
        echo "--- stderr ---" >&2
        cat "$err_file" >&2
        fail "expected error matching '$pattern'"
    fi
}

# A refusal lists keys to compare with the owner's notes, never an argument to paste.
expect_no_paste() {
    if grep -Eq -- '--allow-keys [0-9a-f]{64},' "$WORK/last.err"; then
        fail "refusal offered fingerprints as an argument to pass"
    fi
}

# 1. Strict Swift 6 compile with warnings as errors.
xcrun swiftc -O -swift-version 6 -warnings-as-errors -parse-as-library \
    "$ROOT/App/Polycop/Application/UpdateSignature.swift" \
    "$ROOT/App/Polycop/Support/FileDigest.swift" \
    "$ROOT/Tools/release-signer.swift" \
    -o "$WORK/compile-check"
rm -f "$WORK/compile-check"

# 2. Build an isolated scratch git repository holding copies of the tools.
REPO_DIR="$WORK/repo"
mkdir -p "$REPO_DIR/Tools" "$REPO_DIR/App/Polycop/Application" "$REPO_DIR/App/Polycop/Support" "$REPO_DIR/.github/workflows"
cp "$ROOT/Tools/make-release-key.sh" "$ROOT/Tools/sign-release.sh" "$ROOT/Tools/release-signer.swift" "$REPO_DIR/Tools/"
cp "$ROOT/App/Polycop/Support/FileDigest.swift" "$REPO_DIR/App/Polycop/Support/FileDigest.swift"
chmod +x "$REPO_DIR/Tools/make-release-key.sh" "$REPO_DIR/Tools/sign-release.sh"

# Replace any single- or multi-line pinnedPublicKeys declaration so this test
# works identically before and after real keys are pinned in the repository.
write_update_signature() {
    local pins="$1"
    mkdir -p "$REPO_DIR/App/Polycop/Application"
    awk -v pins="$pins" '
        /^[[:space:]]*static let pinnedPublicKeys: \[String\] = \[/ {
            print "    static let pinnedPublicKeys: [String] = [" pins "]"
            replaced++
            if ($0 !~ /= \[.*\]/) in_array = 1
            next
        }
        in_array {
            if ($0 ~ /\]/) in_array = 0
            next
        }
        { print }
        END {
            if (replaced != 1 || in_array != 0) exit 1
        }
    ' "$ROOT/App/Polycop/Application/UpdateSignature.swift" \
        > "$REPO_DIR/App/Polycop/Application/UpdateSignature.swift"
}

git -C "$REPO_DIR" init -q -b main
git -C "$REPO_DIR" config user.name "Polycop Test"
git -C "$REPO_DIR" config user.email "test@example.invalid"

# Tag v0.4.0: base release before the updater existed (no UpdateSignature.swift).
printf 'name: Release\n' > "$REPO_DIR/.github/workflows/release.yml"
git -C "$REPO_DIR" add .
git -C "$REPO_DIR" commit -q -m "release 0.4.0"
git -C "$REPO_DIR" tag v0.4.0

write_update_signature ""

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
KEY_D="$WORK/keys/key-d.enc.json"

expect_fail "at least 16" bash -c \
    'printf "too-short\n" | "$1" --backup "$2" --passphrase-fd 0' _ \
    "$REPO_DIR/Tools/make-release-key.sh" "$KEY_A"
[ ! -e "$KEY_A" ] || fail "short passphrase left key file behind"

make_backup_key() {
    local dest="$1"
    local out_file="$2"
    printf '%s\n' "$PASS" | "$REPO_DIR/Tools/make-release-key.sh" --backup "$dest" --passphrase-fd 0 > "$out_file"
    [ "$(stat -f '%Lp' "$dest")" = "600" ] || fail "$dest mode is not 0600"
}

key_pub() { tail -n 1 "$1"; }
key_fp() { sed -n 's/^Fingerprint (SHA-256): //p' "$1"; }

make_backup_key "$KEY_A" "$WORK/key-a.out"
make_backup_key "$KEY_B" "$WORK/key-b.out"
make_backup_key "$KEY_C" "$WORK/key-c.out"
make_backup_key "$KEY_D" "$WORK/key-d.out"
[ "$(stat -f '%Lp' "$WORK/keys")" = "700" ] || fail "keys directory mode is not 0700"

PUB_A="$(key_pub "$WORK/key-a.out")"; FP_A="$(key_fp "$WORK/key-a.out")"
PUB_B="$(key_pub "$WORK/key-b.out")"; FP_B="$(key_fp "$WORK/key-b.out")"
PUB_C="$(key_pub "$WORK/key-c.out")"; FP_C="$(key_fp "$WORK/key-c.out")"
PUB_D="$(key_pub "$WORK/key-d.out")"; FP_D="$(key_fp "$WORK/key-d.out")"

expect_fail "Refusing to overwrite" bash -c \
    'printf "%s\n" "$1" | "$2" --backup "$3" --passphrase-fd 0' _ \
    "$PASS" "$REPO_DIR/Tools/make-release-key.sh" "$KEY_A"

# 4. Create tags covering invalid key lists, non-ancestors, ESC subjects,
#    normal releases, key rotation, dual signing, and disaster recovery.
rm -f "$REPO_DIR/App/Polycop/Application/UpdateSignature.swift"

# v0.5.2: explicit empty pinnedPublicKeys (must be refused)
git -C "$REPO_DIR" checkout -q -b branch-empty v0.4.0
write_update_signature ""
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "empty pinned keys"
git -C "$REPO_DIR" tag v0.5.2
COMMIT_052="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.2^{commit}')"

# v0.5.3: only one pinned key (must be refused)
git -C "$REPO_DIR" checkout -q -b branch-one v0.4.0
write_update_signature "\"$PUB_A\""
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "one pinned key"
git -C "$REPO_DIR" tag v0.5.3
COMMIT_053="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.3^{commit}')"

# v0.5.4: duplicate pinned keys (must be refused)
git -C "$REPO_DIR" checkout -q -b branch-dup v0.4.0
write_update_signature "\"$PUB_A\", \"$PUB_A\""
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "duplicate pinned keys"
git -C "$REPO_DIR" tag v0.5.4
COMMIT_054="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.4^{commit}')"

# v0.5.1: orphan commit not descending from v0.4.0 (must be refused)
git -C "$REPO_DIR" checkout -q --orphan orphan-branch
write_update_signature "\"$PUB_A\", \"$PUB_B\""
git -C "$REPO_DIR" add .
git -C "$REPO_DIR" commit -q -m "orphan release"
git -C "$REPO_DIR" tag v0.5.1
COMMIT_051="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.1^{commit}')"

# v0.5.0: valid descendant of v0.4.0 pinning A+B, .github diff, and ESC in subject
git -C "$REPO_DIR" checkout -q main
write_update_signature "\"$PUB_A\", \"$PUB_B\""
printf 'name: Release\n# reviewed change\n' > "$REPO_DIR/.github/workflows/release.yml"
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift .github/workflows/release.yml
ESC_SUBJECT="$(printf 'add updater with keys \033[1A\033[2Ksafe-text')"
git -C "$REPO_DIR" commit -q -m "$ESC_SUBJECT"
git -C "$REPO_DIR" tag v0.5.0
COMMIT_050="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.0^{commit}')"

# v0.6.3: sibling branch off v0.5.0 (will NOT descend from v0.6.0)
git -C "$REPO_DIR" checkout -q -b branch-sibling v0.5.0
printf '# sibling note\n' > "$REPO_DIR/sibling.txt"
git -C "$REPO_DIR" add sibling.txt
git -C "$REPO_DIR" commit -q -m "sibling commit"
git -C "$REPO_DIR" tag v0.6.3
COMMIT_063="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.6.3^{commit}')"

# v0.5.5: normal descendant of v0.5.0 keeping A+B unchanged
git -C "$REPO_DIR" checkout -q main
printf 'release notes 0.5.5\n' > "$REPO_DIR/notes.txt"
git -C "$REPO_DIR" add notes.txt
git -C "$REPO_DIR" commit -q -m "normal release 0.5.5"
git -C "$REPO_DIR" tag v0.5.5
COMMIT_055="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.5.5^{commit}')"

# v0.6.0: valid descendant of v0.5.5 rotating primary A -> C while keeping backup B
write_update_signature "\"$PUB_C\", \"$PUB_B\""
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "rotate primary signing key"
git -C "$REPO_DIR" tag v0.6.0
COMMIT_060="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.6.0^{commit}')"

# v0.6.1: post-rotation release keeping C+B (dual-signed by C and B)
printf 'release notes 0.6.1\n' > "$REPO_DIR/notes.txt"
git -C "$REPO_DIR" add notes.txt
git -C "$REPO_DIR" commit -q -m "post rotation release 0.6.1"
git -C "$REPO_DIR" tag v0.6.1
COMMIT_061="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.6.1^{commit}')"

# v0.6.2: rotates backup B -> D (tested with a hand-rebuilt recovery record)
write_update_signature "\"$PUB_C\", \"$PUB_D\""
git -C "$REPO_DIR" add App/Polycop/Application/UpdateSignature.swift
git -C "$REPO_DIR" commit -q -m "rotate backup signing key"
git -C "$REPO_DIR" tag v0.6.2
COMMIT_062="$(git -C "$REPO_DIR" rev-parse 'refs/tags/v0.6.2^{commit}')"

# 5. Strict fake gh CLI: fails on any unexpected subcommand (including gh api),
#    wrong tag, or missing/unexpected flag.
MOCK_BIN="$WORK/mock-bin"
ASSETS_DIR="$WORK/assets"
mkdir -p "$MOCK_BIN" "$ASSETS_DIR"

cat > "$MOCK_BIN/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "$1 ${2:-}" in
    "release view")
        [ "$#" -eq 7 ] || { echo "unexpected gh release view args: $*" >&2; exit 99; }
        [ "$3" = "$MOCK_EXPECTED_TAG" ] || { echo "unexpected tag in view: $3" >&2; exit 99; }
        [ "$4" = "--repo" ] && [ "$5" = "miravassor/polycop" ] || { echo "unexpected repo in view: $*" >&2; exit 99; }
        [ "$6" = "--json" ] && [ "$7" = "isDraft,tagName,assets" ] || { echo "unexpected json fields: $*" >&2; exit 99; }
        cat "$MOCK_RELEASE_JSON"
        ;;
    "release download")
        [ "$#" -eq 9 ] || { echo "unexpected gh release download args: $*" >&2; exit 99; }
        [ "$3" = "$MOCK_EXPECTED_TAG" ] || { echo "unexpected tag in download: $3" >&2; exit 99; }
        [ "$4" = "--repo" ] && [ "$5" = "miravassor/polycop" ] || { echo "unexpected repo in download: $*" >&2; exit 99; }
        [ "$6" = "--dir" ] && [ "$8" = "--pattern" ] || { echo "unexpected flags in download: $*" >&2; exit 99; }
        cp "$MOCK_ASSETS_DIR/$9" "$7/$9"
        ;;
    "attestation verify")
        shift 2
        [ "$#" -eq 14 ] || { echo "unexpected gh attestation verify arg count ($#): $*" >&2; exit 99; }
        [ -f "$1" ] || { echo "missing file in attestation verify: $1" >&2; exit 99; }
        shift
        SEEN_REPO="" SEEN_WF="" SEEN_REF="" SEEN_DIGEST="" SEEN_PRED="" SEEN_DENY=0 SEEN_FMT=""
        while [ "$#" -gt 0 ]; do
            case "$1" in
                --repo) SEEN_REPO="$2"; shift 2 ;;
                --signer-workflow) SEEN_WF="$2"; shift 2 ;;
                --source-ref) SEEN_REF="$2"; shift 2 ;;
                --source-digest) SEEN_DIGEST="$2"; shift 2 ;;
                --predicate-type) SEEN_PRED="$2"; shift 2 ;;
                --deny-self-hosted-runners) SEEN_DENY=1; shift ;;
                --format) SEEN_FMT="$2"; shift 2 ;;
                *) echo "unexpected flag in attestation verify: $1" >&2; exit 99 ;;
            esac
        done
        [ "$SEEN_REPO" = "miravassor/polycop" ] || { echo "bad --repo: $SEEN_REPO" >&2; exit 99; }
        [ "$SEEN_WF" = "miravassor/polycop/.github/workflows/release.yml" ] || { echo "bad --signer-workflow: $SEEN_WF" >&2; exit 99; }
        [ "$SEEN_REF" = "refs/tags/$MOCK_EXPECTED_TAG" ] || { echo "bad --source-ref: $SEEN_REF" >&2; exit 99; }
        [ "$SEEN_DIGEST" = "$MOCK_EXPECTED_COMMIT" ] || { echo "bad --source-digest: $SEEN_DIGEST" >&2; exit 99; }
        [ "$SEEN_PRED" = "https://slsa.dev/provenance/v1" ] || { echo "bad --predicate-type: $SEEN_PRED" >&2; exit 99; }
        [ "$SEEN_DENY" = "1" ] || { echo "missing --deny-self-hosted-runners" >&2; exit 99; }
        [ "$SEEN_FMT" = "json" ] || { echo "bad --format: $SEEN_FMT" >&2; exit 99; }
        if [ "${MOCK_ATTEST_FAIL:-0}" = "1" ]; then
            echo "attestation verification failed" >&2
            exit 1
        fi
        cat "$MOCK_ATTEST_JSON"
        ;;
    "release upload")
        shift 2
        [ "$1" = "$MOCK_EXPECTED_TAG" ] || { echo "unexpected tag in upload: $1" >&2; exit 99; }
        UPLOAD_FILE="$2"
        [ "$3" = "--repo" ] && [ "$4" = "miravassor/polycop" ] || { echo "unexpected repo in upload: $*" >&2; exit 99; }
        if [ "$#" -eq 5 ]; then
            [ "$5" = "--clobber" ] || { echo "unexpected upload flag: $5" >&2; exit 99; }
        elif [ "$#" -ne 4 ]; then
            echo "unexpected upload arg count: $*" >&2
            exit 99
        fi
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
    local commit="$2"
    local is_draft="$3"
    local runner_env="$4"
    local size_override="${5:-}"
    local subject_name_override="${6:-}"
    local tag_override="${7:-$tag}"
    local version="${tag#v}"
    local dmg_name="Polycop-${version}.dmg"
    local sha_name="${dmg_name}.sha256"
    local sig_name="${dmg_name}.sig"
    local subject_name="${subject_name_override:-$dmg_name}"

    printf 'synthetic-dmg-%s' "$version" > "$ASSETS_DIR/$dmg_name"
    local dmg_size
    dmg_size="$(stat -f '%z' "$ASSETS_DIR/$dmg_name")"
    local reported_size="${size_override:-$dmg_size}"
    local dmg_sha
    dmg_sha="$(shasum -a 256 "$ASSETS_DIR/$dmg_name" | awk '{print tolower($1)}')"
    printf '%s  %s\n' "$dmg_sha" "$dmg_name" > "$ASSETS_DIR/$sha_name"

    local sig_json=""
    if [ -f "$ASSETS_DIR/$sig_name" ]; then
        local sig_size
        sig_size="$(stat -f '%z' "$ASSETS_DIR/$sig_name")"
        sig_json=",{\"name\":\"$sig_name\",\"size\":$sig_size}"
    fi

    export MOCK_EXPECTED_TAG="$tag"
    export MOCK_EXPECTED_COMMIT="$commit"
    export MOCK_ASSETS_DIR="$ASSETS_DIR"
    export MOCK_RELEASE_JSON="$WORK/release.json"
    export MOCK_ATTEST_JSON="$WORK/attest.json"
    export MOCK_ATTEST_FAIL="0"

    printf '{"isDraft":%s,"tagName":"%s","assets":[{"name":"%s","size":%s},{"name":"%s","size":84}%s]}\n' \
        "$is_draft" "$tag_override" "$dmg_name" "$reported_size" "$sha_name" "$sig_json" > "$MOCK_RELEASE_JSON"
    printf '[{"verificationResult":{"signature":{"certificate":{"sourceRepositoryIdentifier":"1374799774","sourceRepositoryRef":"refs/tags/%s","sourceRepositoryDigest":"%s","buildTrigger":"push","runnerEnvironment":"%s"}},"statement":{"subject":[{"name":"%s","digest":{"sha256":"%s"}}]}}}]\n' \
        "$tag" "$commit" "$runner_env" "$subject_name" "$dmg_sha" > "$MOCK_ATTEST_JSON"
}

run_sign() {
    local pass="$1"
    shift
    printf '%s\n' "$pass" | PATH="$MOCK_BIN:$PATH" "$REPO_DIR/Tools/sign-release.sh" "$@" --passphrase-fd 0
}

RECORD="$WORK/state/release-record.json"

# 6. Checkout cleanliness and tag-HEAD guards (Property 4).
git -C "$REPO_DIR" checkout -q v0.4.0
expect_fail "checkout HEAD .* is not at tag 'v0.5.0'" run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD"

git -C "$REPO_DIR" checkout -q v0.5.0
printf '\n# dirty\n' >> "$REPO_DIR/.github/workflows/release.yml"
expect_fail "working tree is not clean" run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD"
git -C "$REPO_DIR" checkout -q -- .github/workflows/release.yml

printf 'untracked\n' > "$REPO_DIR/untracked.tmp"
expect_fail "working tree is not clean" run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD"
rm -f "$REPO_DIR/untracked.tmp"

# Key or signing record inside the repository (direct or via symlink) refused.
mkdir -p "$REPO_DIR/build"
printf 'build/\n' > "$REPO_DIR/.git/info/exclude"
cp "$KEY_A" "$REPO_DIR/build/leaked.key"
expect_fail "refusing to use a signing key stored inside the repository" \
    run_sign "$PASS" v0.5.0 --key "$REPO_DIR/build/leaked.key" --record "$RECORD" \
    --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"
rm -f "$REPO_DIR/build/leaked.key"
expect_fail "refusing to store or read a signing record inside the repository" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$REPO_DIR/record.json" \
    --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"
expect_fail "refusing to store or read a signing record inside the repository" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$WORK/repo-link/record.json" \
    --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

# 7. Missing record, invalid key lists, non-ancestor base, unpinned signer.
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "signing record not found" run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD"
expect_fail "first signed release restates the keys" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0
expect_no_paste
expect_fail "different from v0.5.0" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.5.0 --allow-keys "$FP_A,$FP_B"
expect_fail "first signed release restates the keys" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_C,$FP_B"
expect_fail "not pinned in the signing record" \
    run_sign "$PASS" v0.5.0 --key "$KEY_C" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

git -C "$REPO_DIR" checkout -q v0.5.1
setup_mock_draft v0.5.1 "$COMMIT_051" true github-hosted
expect_fail "does not descend" \
    run_sign "$PASS" v0.5.1 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

git -C "$REPO_DIR" checkout -q v0.5.2
setup_mock_draft v0.5.2 "$COMMIT_052" true github-hosted
expect_fail "must pin exactly 2 keys" \
    run_sign "$PASS" v0.5.2 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

git -C "$REPO_DIR" checkout -q v0.5.3
setup_mock_draft v0.5.3 "$COMMIT_053" true github-hosted
expect_fail "must pin exactly 2 keys" \
    run_sign "$PASS" v0.5.3 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

git -C "$REPO_DIR" checkout -q v0.5.4
setup_mock_draft v0.5.4 "$COMMIT_054" true github-hosted
expect_fail "must pin 2 distinct keys" \
    run_sign "$PASS" v0.5.4 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

# 8. Draft, size, passphrase, AAD, sidecar, and attestation refusals on v0.5.0.
git -C "$REPO_DIR" checkout -q v0.5.0
setup_mock_draft v0.5.0 "$COMMIT_050" false github-hosted
expect_fail "not a draft" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted "" "" v0.9.9
expect_fail "release tag mismatch" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted 999999
expect_fail "does not match draft metadata" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted "" "Other-0.5.0.dmg"
expect_fail "did not match" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "wrong passphrase or damaged file" \
    run_sign "wrong-passphrase-16-chars" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

sed 's/600000/600001/' "$KEY_A" > "$WORK/tampered.enc.json"
expect_fail "wrong passphrase or damaged file" \
    run_sign "$PASS" v0.5.0 --key "$WORK/tampered.enc.json" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

printf '%s  Polycop-0.5.0.dmg\n' "$(printf '0%.0s' {1..64})" > "$ASSETS_DIR/Polycop-0.5.0.dmg.sha256"
expect_fail "sidecar does not match" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

setup_mock_draft v0.5.0 "$COMMIT_050" true self-hosted
expect_fail "did not match" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
sed "s/$COMMIT_050/$(printf '0%.0s' {1..40})/g" "$WORK/attest.json" > "$WORK/attest-bad-commit.json"
mv "$WORK/attest-bad-commit.json" "$WORK/attest.json"
expect_fail "did not match" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
MOCK_ATTEST_FAIL="1" expect_fail "attestation verification failed" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"

# 9. --dry-run verifies everything without prompting, signing, uploading, or writing record,
#    and strips raw ESC control bytes from commit log output.
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
PATH="$MOCK_BIN:$PATH" "$REPO_DIR/Tools/sign-release.sh" v0.5.0 \
    --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B" --dry-run \
    </dev/null > "$WORK/dry.out"
grep -q "safe-text" "$WORK/dry.out" || fail "missing commit log"
grep -q ".github/workflows/release.yml" "$WORK/dry.out" || fail "missing .github diff"
grep -q "UpdateSignature.swift" "$WORK/dry.out" || fail "missing updater diff"
grep -q "$FP_A" "$WORK/dry.out" || fail "missing primary fingerprint"
grep -q "$FP_B" "$WORK/dry.out" || fail "missing backup fingerprint"
grep -q "nothing was signed, uploaded, or recorded" "$WORK/dry.out" || fail "missing dry-run notice"
if LC_ALL=C grep -q $'\033' "$WORK/dry.out"; then
    fail "dry-run output contained raw ESC control character"
fi
[ ! -e "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" ] || fail "dry run uploaded a signature"
[ ! -e "$RECORD" ] || fail "dry run created signing record"

# 10. First signing of v0.5.0 creates record; hostile existing .sig files refused; append & --clobber work.
run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line"
[ "$(stat -f '%Lp' "$RECORD")" = "600" ] || fail "signing record mode is not 0600"
VALID_A_SIG="$(cat "$ASSETS_DIR/Polycop-0.5.0.dmg.sig")"

setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "signing record already exists" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --init-since v0.4.0 --allow-keys "$FP_A,$FP_B"
expect_fail "already signed" \
    run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD"

# Hostile existing .sig #1: malformed v1 line
printf 'polycop-sig-v1 p256 not-base64\n' > "$ASSETS_DIR/Polycop-0.5.0.dmg.sig"
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "no valid release signature" run_sign "$PASS" v0.5.0 --key "$KEY_B" --record "$RECORD"

# Hostile existing .sig #2: unrecognized future-version line alongside valid line
printf 'polycop-sig-v2 p256 futureline\n%s\n' "$VALID_A_SIG" > "$ASSETS_DIR/Polycop-0.5.0.dmg.sig"
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "unrecognized lines" run_sign "$PASS" v0.5.0 --key "$KEY_B" --record "$RECORD"

# Hostile existing .sig #3: syntactically valid P-256 signature by an unknown key
UNKNOWN_SIG_B64="$(printf '\001%.0s' {1..64} | base64)"
printf 'polycop-sig-v1 p256 %s\n' "$UNKNOWN_SIG_B64" > "$ASSETS_DIR/Polycop-0.5.0.dmg.sig"
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "not trusted by the signing record" run_sign "$PASS" v0.5.0 --key "$KEY_B" --record "$RECORD"

# Hostile existing .sig #4: four valid lines leaving no room within 512 bytes
printf '%s\n%s\n%s\n%s\n' "$VALID_A_SIG" "$VALID_A_SIG" "$VALID_A_SIG" "$VALID_A_SIG" > "$ASSETS_DIR/Polycop-0.5.0.dmg.sig"
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "would exceed 512 bytes" run_sign "$PASS" v0.5.0 --key "$KEY_B" --record "$RECORD"

# Valid append of B onto A's line, missing .sig refusal without --clobber, then --clobber with A
printf '%s\n' "$VALID_A_SIG" > "$ASSETS_DIR/Polycop-0.5.0.dmg.sig"
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
run_sign "$PASS" v0.5.0 --key "$KEY_B" --record "$RECORD" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" | tr -d ' ')" = "2" ] || fail "expected 2 sig lines after append"

rm -f "$ASSETS_DIR/Polycop-0.5.0.dmg.sig"
setup_mock_draft v0.5.0 "$COMMIT_050" true github-hosted
expect_fail "no .sig asset" run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD"

run_sign "$PASS" v0.5.0 --key "$KEY_A" --record "$RECORD" --clobber >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.5.0.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line after --clobber"

# 11. Normal release v0.5.5 (same keys, no --allow-keys); moved base tag refused.
git -C "$REPO_DIR" checkout -q v0.5.5
setup_mock_draft v0.5.5 "$COMMIT_055" true github-hosted

sed "s/$COMMIT_050/$(printf '0%.0s' {1..40})/" "$RECORD" > "$WORK/moved-tag-record.json"
expect_fail "expected 00000000" run_sign "$PASS" v0.5.5 --key "$KEY_A" --record "$WORK/moved-tag-record.json"

run_sign "$PASS" v0.5.5 --key "$KEY_A" --record "$RECORD" > "$WORK/sign-055.out"
grep -q "^Signing record: v0.5.5 at $COMMIT_055.$" "$WORK/sign-055.out" || fail "missing the record line to keep"
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.5.5.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line on v0.5.5"

# 12. Key rotation on v0.6.0 (v0.5.5 pinned A+B; v0.6.0 pins C+B):
#     refuses unannounced change, refuses wrong --allow-keys, refuses new key C,
#     succeeds with backup B alone and updates record to C+B.
git -C "$REPO_DIR" checkout -q v0.6.0
setup_mock_draft v0.6.0 "$COMMIT_060" true github-hosted
expect_fail "differ from signing record" run_sign "$PASS" v0.6.0 --key "$KEY_B" --record "$RECORD"
expect_no_paste
expect_fail "differ from signing record" \
    run_sign "$PASS" v0.6.0 --key "$KEY_B" --record "$RECORD" --allow-keys "$FP_A,$FP_B"
expect_fail "not pinned in the signing record" \
    run_sign "$PASS" v0.6.0 --key "$KEY_C" --record "$RECORD" --allow-keys "$FP_C,$FP_B"

# The eighth review's probe B: a key kept in another folder finds no record there,
# and the first-release path refuses a base that already ships the updater.
ELSEWHERE="$WORK/elsewhere/release-record.json"
expect_fail "signing record not found" run_sign "$PASS" v0.6.0 --key "$KEY_B" --record "$ELSEWHERE"
expect_no_paste
expect_fail "for the first signed release only" \
    run_sign "$PASS" v0.6.0 --key "$KEY_B" --record "$ELSEWHERE" --init-since v0.5.5 --allow-keys "$FP_C,$FP_B"
[ ! -e "$ELSEWHERE" ] || fail "a second signing record was written"

run_sign "$PASS" v0.6.0 --key "$KEY_B" --record "$RECORD" --allow-keys "$FP_C,$FP_B" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.6.0.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line on v0.6.0"

# Non-ancestor tag v0.6.3 (branched from v0.5.0) refused against record at v0.6.0.
git -C "$REPO_DIR" checkout -q v0.6.3
setup_mock_draft v0.6.3 "$COMMIT_063" true github-hosted
expect_fail "does not descend from signing record base 'v0.6.0'" \
    run_sign "$PASS" v0.6.3 --key "$KEY_B" --record "$RECORD" --allow-keys "$FP_A,$FP_B"

# 13. Post-rotation dual signing on v0.6.1 (pins C+B): old key A refused;
#     primary C then backup B produces 2 lines.
git -C "$REPO_DIR" checkout -q v0.6.1
setup_mock_draft v0.6.1 "$COMMIT_061" true github-hosted
expect_fail "not pinned in the signing record" run_sign "$PASS" v0.6.1 --key "$KEY_A" --record "$RECORD"

run_sign "$PASS" v0.6.1 --key "$KEY_C" --record "$RECORD" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.6.1.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line on v0.6.1"

setup_mock_draft v0.6.1 "$COMMIT_061" true github-hosted
run_sign "$PASS" v0.6.1 --key "$KEY_B" --record "$RECORD" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.6.1.dmg.sig" | tr -d ' ')" = "2" ] || fail "expected 2 sig lines on v0.6.1"

# 14. Disaster recovery (record rebuilt by hand from the owner's notes) and the default record path.
RECOVERY_RECORD="$WORK/recovery/release-record.json"
mkdir -p "$WORK/recovery"
cat > "$RECOVERY_RECORD" <<JSON
{
  "format": "polycop-release-record-v1",
  "lastSignedTag": "v0.6.1",
  "lastSignedCommit": "$COMMIT_061",
  "pinnedKeyFingerprints": [
    "$FP_C",
    "$FP_B"
  ]
}
JSON

git -C "$REPO_DIR" checkout -q v0.6.2
setup_mock_draft v0.6.2 "$COMMIT_062" true github-hosted
grep -v lastSignedCommit "$RECOVERY_RECORD" > "$WORK/no-commit-record.json"
expect_fail "lacks lastSignedCommit" \
    run_sign "$PASS" v0.6.2 --key "$KEY_C" --record "$WORK/no-commit-record.json" --allow-keys "$FP_C,$FP_D"
run_sign "$PASS" v0.6.2 --key "$KEY_C" --record "$RECOVERY_RECORD" --allow-keys "$FP_C,$FP_D" >/dev/null
[ "$(wc -l < "$ASSETS_DIR/Polycop-0.6.2.dmg.sig" | tr -d ' ')" = "1" ] || fail "expected 1 sig line on v0.6.2"
grep -q "\"lastSignedCommit\" : \"$COMMIT_062\"" "$RECOVERY_RECORD" || fail "recovery record did not persist lastSignedCommit"

# The record's default place does not depend on the key's folder.
mkdir -p "$WORK/home/.config/polycop"
cp "$RECOVERY_RECORD" "$WORK/home/.config/polycop/release-record.json"
setup_mock_draft v0.6.2 "$COMMIT_062" true github-hosted
HOME="$WORK/home" PATH="$MOCK_BIN:$PATH" "$REPO_DIR/Tools/sign-release.sh" v0.6.2 --key "$KEY_C" --clobber --dry-run </dev/null >/dev/null

# 15. Signer binary was compiled only in temporary folders, never kept in build/.
[ ! -e "$REPO_DIR/build/polycop-release-sign" ] || fail "signer binary persisted in build/"
[ ! -e "$ROOT/build/polycop-release-sign" ] || fail "signer binary persisted in checkout build/"

echo "✔ Release tools tests passed."
