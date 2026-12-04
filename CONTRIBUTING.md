# Contributing

Thanks for helping. Bug reports, fixes and measured improvements are welcome.

## Build

You need an Apple Silicon Mac with macOS 14 or later, Xcode 27, CMake and GnuPG
(`brew install cmake gnupg`).

```sh
Tools/build-ffmpeg.sh       # the LGPL ffmpeg helper, verified against the FFmpeg signing key
Tools/build-audiocpp.sh     # the audio.cpp framework, from its pinned commit
open App/Polycop.xcodeproj  # then run the Polycop scheme
```

The lint, the tests and the other commands are in [AGENTS.md](AGENTS.md), with
the conventions a pull request follows.

## Dependencies

Dependabot proposes updates of the GitHub Actions. Everything else is pinned and
updated by hand, before each release, and at once for a security fix:

* ffmpeg, whisper.cpp and audio.cpp, in `Tools/versions.sh`. ffmpeg decodes
  files from anywhere, so its fixes come first; they are listed on
  [ffmpeg.org/security.html](https://ffmpeg.org/security.html). whisper.cpp and
  audio.cpp publish GitHub releases, which GitHub can notify (Watch, Custom,
  Releases). `Tools/check-versions.sh` names the other files that must agree,
  and `Packages/WhisperFramework/Package.swift` says how to update whisper.cpp.
* SwiftLint in `Tools/lint.sh`, actionlint and zizmor in
  `Tools/lint-workflows.sh`, each with its digest.

Each update is its own pull request.

## Releasing

1. Update the dependencies, as above.
2. On a branch `release/X.Y.Z`, set the new version, three plain numbers with
   no suffix, in `MARKETING_VERSION`, and raise `CURRENT_PROJECT_VERSION` for
   both targets, Polycop and PolycopTests, in Debug and Release: four lines in
   `App/Polycop.xcodeproj/project.pbxproj`.
   `grep MARKETING_VERSION App/Polycop.xcodeproj/project.pbxproj | sort -u` must
   show one value, or the release workflow refuses the tag. A release of fixes
   only raises the last number; one with a feature, or a change to what is
   stored, raises the middle one.
3. If the release stores something new in a record (see "Things that break
   silently" in [AGENTS.md](AGENTS.md)), add a record as this version writes it
   to `App/PolycopTests/Fixtures/records/`, such as `entry-X.Y.Z.json`, and
   decode it in `RecordFormatTests`. Later versions must still load it.
4. In `CHANGELOG.md`, turn "Unreleased" into the version's own section, headed
   `## X.Y.Z (YYYY-MM-DD)`, and merge the branch.
5. Optionally, run the Release workflow by hand on main: it builds and packages
   without publishing anything.
6. Once CI has passed on the merged commit, push a tag `vX.Y.Z` on it. The
   release workflow checks that CI passed there and that the tag matches the
   version, builds ffmpeg and audio.cpp from their pinned sources, runs the
   tests and packages the app in a job that can only read the repository. A
   second job, in the `release` environment that only version tags may use,
   attests the disk image and the zips, then drafts a GitHub release with them,
   the debugging symbols, their SHA-256 files and the changelog section as
   notes. Releases are immutable once published.
7. From a clean checkout of tag `vX.Y.Z`, sign the drafted release on your Mac
   before publishing it:

       Tools/sign-release.sh vX.Y.Z --key <primary-key-file>

   The script keeps its signing record at `~/.config/polycop/release-record.json`
   (`--record <file>` names another): the last signed tag, its
   commit and the two key fingerprints that release pins. It never reads
   GitHub's latest release. The first signed release, the first to ship the
   updater, creates the record from the release before it, restating the two
   fingerprints after comparing them with your notes:

       Tools/sign-release.sh vX.Y.Z --key <primary-key-file> \
           --init-since <previous-tag> --allow-keys <primary-fp>,<backup-fp>

   `--init-since` is refused once an earlier release ships the updater: a lost
   record is rebuilt as "Losing the primary key" below says.

   Pass `--dry-run` to run every check and print the review without signing,
   uploading or updating the record. The script refuses unless the checkout is
   clean and `HEAD` is at `vX.Y.Z`. It compiles the signer fresh into a
   temporary folder from the tag's own `UpdateSignature.swift` and
   `FileDigest.swift`, checks that the tag descends from the record's commit and
   that the keys in the tag's `UpdateSignature.pinnedPublicKeys` are the
   record's (refusing a change not restated with `--allow-keys`, and a signing
   key the record does not pin), downloads the draft's disk image, and checks
   its size, its SHA-256 and GitHub's build provenance attestation against the
   tag's commit. It then prints the commits and the sensitive files (`.github`,
   `Tools`, `Packages`, the Xcode project and the updater's files) changed since
   the record's release, without a pager and with control characters stripped.

   Before approving Touch ID (or entering the backup key's passphrase), match
   each commit against your own list of what you merged, not GitHub alone, which
   a compromised account controls. The key check covers
   `UpdateSignature.pinnedPublicKeys` only, so read each updater file in the
   sensitive list in full: code there could verify against another list. The
   script then signs the canonical release statement, uploads
   `Polycop-X.Y.Z.dmg.sig` to the draft in place of any file of that name,
   updates the record and prints it as `Signing record: vX.Y.Z at <commit>.`
   Add that line to the backup key's notes: it rebuilds the record if this Mac
   is lost.

   Discarding a draft does not withdraw its signature: whoever holds the account
   could still publish that build, so sign only a build you would publish. The
   record's last release is never signed again. If a signed draft is discarded,
   or drafted again, set the record back to the release signed before it, from
   its line in your notes, as step 2 of "Losing the primary key" writes it.
8. Read the draft, confirm `Polycop-X.Y.Z.dmg.sig` is attached, and publish it.
   Check for Updates finds a release only once it is published.

### Release signing keys

In-app updates verify `Polycop-X.Y.Z.dmg.sig` against two P-256 public keys
pinned in `App/Polycop/Application/UpdateSignature.swift` (see
[SECURITY.md](SECURITY.md) for what is checked). Neither private key ever
touches GitHub or the repository, and the signing record stays on the signing
Mac:

* **Creating keys.** Run `Tools/make-release-key.sh --primary <path>` to create
  a Secure Enclave P-256 key on the signing Mac (Touch ID required), and
  `Tools/make-release-key.sh --backup <path>` to create a passphrase-encrypted
  offline P-256 backup key (PBKDF2-HMAC-SHA256 and AES-256-GCM). Both refuse
  paths inside the repository, write mode `0600` without overwriting an existing
  file or writing through a link, and print only the SHA-256 fingerprint and
  Base64 public key to pin in `UpdateSignature.pinnedPublicKeys`. Keep the
  primary key file on the signing Mac, and store the backup key file, its
  passphrase, both key fingerprints and each `Signing record` line apart
  offline (for example in a password manager).
* **Losing the primary key (or moving to a new Mac).**
  1. On the new Mac, create a new primary key with
     `Tools/make-release-key.sh --primary <path>`.
  2. Rebuild `~/.config/polycop/release-record.json` by hand from your offline
     notes, never from the release page: the tag and commit of the last
     `Signing record` line in them, and the two fingerprints that release pins:

         {
           "format": "polycop-release-record-v1",
           "lastSignedTag": "vX.Y.Z",
           "lastSignedCommit": "<commit>",
           "pinnedKeyFingerprints": [
             "<old-primary-sha256-fingerprint>",
             "<backup-sha256-fingerprint>"
           ]
         }

  3. Replace the old primary public key in `UpdateSignature.pinnedPublicKeys`
     while keeping the backup public key pinned, draft the rotation release
     `vA.B.C`, and sign it from a clean checkout with the backup key alone,
     restating the new fingerprints:

         Tools/sign-release.sh vA.B.C --key <backup-key-file> \
             --allow-keys <new-primary-fp>,<backup-fp>

     No signature from the new primary key is needed on the rotation release
     itself, because copies from before the rotation verify the backup key and
     copies of the rotation release only install strictly newer releases.
  4. Sign each later release with the backup key alone
     (`Tools/sign-release.sh vA.B.D --key <backup-key-file>`) for as long as
     copies from before the rotation remain in use: both they and later copies
     pin the backup key. Then sign with the new primary key; copies still on a
     version from before the rotation refuse in-app updates from that release,
     and their users download it once by hand from the release page.
* **Replacing the backup key.** If the backup key is lost or suspected
  compromised, create a new backup key with
  `Tools/make-release-key.sh --backup <path>`, replace the old backup public key
  in `UpdateSignature.pinnedPublicKeys`, and ship the next release from a clean
  checkout signed with the primary key, restating the new fingerprints:

      Tools/sign-release.sh vX.Y.Z --key <primary-key-file> \
          --allow-keys <primary-fp>,<new-backup-fp>

  Copies that have not yet updated keep trusting the old backup key until they
  install a newer release. If both keys are lost at once, existing copies refuse
  in-app updates and users download the next release from the release page by
  hand.

## Compatibility

* **Older libraries always open.** Every release reads every record an earlier
  release wrote. The rules that keep this true are in `AGENTS.md`, "Things that
  break silently", and `RecordFormatTests` checks them.
* **Going back is best effort.** From 0.5.0 on, a record that needs a later
  version is listed as unavailable and left untouched. An earlier version may
  drop what it does not know.
* **Snapshots.** At each version change, before the new version opens the
  library, `LibrarySnapshots` copies `History/` and `Glossaries/` into
  `Snapshots/` and keeps the last two. Restoring one is done by hand, as
  [README.md](README.md) explains.
* **Versioning.** Before 1.0, a minor version (`0.Y.0`) may add stored fields or
  raise the record format, and still reads every older library. From 1.0 on, a
  change to the stored format is first tried on a copy of a real library.

## Guidelines

The conventions, and what a pull request needs before it is merged, are in
[AGENTS.md](AGENTS.md). They apply to people and coding agents alike.

By contributing, you agree that your contribution is licensed under the
GPL-3.0-or-later, like the rest of the project.
