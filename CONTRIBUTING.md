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
7. Sign the drafted release on your Mac before publishing it:

       Tools/sign-release.sh vX.Y.Z --key <primary-key-file>

   The script compiles the signer fresh into a temporary folder, checks that
   `vX.Y.Z` descends from the last published release's tag, checks that two keys
   are pinned and that the signing key is trusted by the last published release
   that ships the updater, downloads the draft's disk image, checks its size,
   SHA-256 and GitHub build provenance attestation against the local tag's
   commit, and prints the commits and sensitive files changed since the last
   release. Match each printed commit to a pull request you merged before
   approving Touch ID; the script then signs the canonical release statement and
   uploads `Polycop-X.Y.Z.dmg.sig` to the draft (appending a line if a signature
   file is already attached, unless `--clobber` is given).
8. Read the draft, confirm `Polycop-X.Y.Z.dmg.sig` is attached, and publish it.
   Check for Updates finds a release only once it is published.

### Release signing keys

In-app updates verify `Polycop-X.Y.Z.dmg.sig` against two P-256 public keys
pinned in `App/Polycop/Application/UpdateSignature.swift` (see
[SECURITY.md](SECURITY.md) for what is checked). Neither private key ever
touches GitHub or the repository:

* **Creating keys.** Run `Tools/make-release-key.sh --primary <path>` to create
  a Secure Enclave P-256 key on the signing Mac (Touch ID required), and
  `Tools/make-release-key.sh --backup <path>` to create a passphrase-encrypted
  offline P-256 backup key (PBKDF2-HMAC-SHA256 and AES-256-GCM). Both refuse
  paths inside the repository, write mode `0600` without overwriting an existing
  file, and print only the public key to pin in `UpdateSignature.pinnedPublicKeys`.
  Keep the primary key file on the signing Mac and store the backup key file and
  its passphrase apart offline (for example in a password manager).
* **Losing the primary key (or moving to a new Mac).** Create a new primary key
  on the new Mac with `Tools/make-release-key.sh --primary <path>`, replace the
  old primary public key in `UpdateSignature.pinnedPublicKeys` while keeping the
  backup public key pinned, and sign the rotation release first with the backup
  key (`Tools/sign-release.sh vX.Y.Z --key <backup-key-file>`) and then with the
  new primary key (`Tools/sign-release.sh vX.Y.Z --key <new-primary-key-file>`),
  which appends a second signature line to `Polycop-X.Y.Z.dmg.sig`. Because
  Polycop reads only the latest release, each subsequent release must be signed
  by both the new primary key and the backup key for as long as copies from
  before the rotation remain in use; once signing with the backup key stops,
  copies still on a version from before the rotation refuse in-app updates and
  their users download once by hand from the release page.
* **Replacing the backup key.** If the backup key is lost or suspected
  compromised, create a new backup key with
  `Tools/make-release-key.sh --backup <path>`, replace the old backup public key
  in `UpdateSignature.pinnedPublicKeys`, and ship the next release signed with
  the primary key (`Tools/sign-release.sh vX.Y.Z --key <primary-key-file>`).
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
