# Security

Polycop runs locally. It reaches the network only to download models from the
catalog, each verified by size and SHA-256 before use, to read the latest
release from GitHub when the user asks or once a day if they allow it, and to
fetch a verified update disk image when the user chooses to install it. All of
those requests carry the app's name and no cookie, not the Mac's version or
languages.

Releases are built by the repository's workflow, which can only read the
code, attested by GitHub, and signed offline before publication with a
release key that never touches GitHub (`Polycop-X.Y.Z.dmg.sig`):

    gh attestation verify Polycop-X.Y.Z.dmg --repo miravassor/polycop \
        --signer-workflow miravassor/polycop/.github/workflows/release.yml

names the commit and the run that built a file. Releases published from 0.4.0
on cannot be changed. The app keeps macOS's hardened runtime; only
library validation is lifted, because ad hoc signed code carries no team
identifier.

## Threat model

### Assets

* The user's transcripts, corrections and glossaries, in
  `~/Library/Application Support/Polycop/`. Its folders are created readable by
  the user alone (mode `0700`).
* Recordings, which often hold someone else's words. They stay where the user
  keeps them. One that AVFoundation cannot play is decoded to a copy in the
  temporary folder, never in the library.
* The rest of the user's files. Polycop is not sandboxed, so it can reach what
  the user's account can.
* The integrity of model weights and of published releases.

### Trust boundaries and guards

* **Network.** Only `ModelDownloader`, `UpdateCheck` and `UpdateInstaller` open
  a `URLSession`, an ephemeral one with cookies, disk cache and stored
  credentials disabled. A model comes from a commit pinned in `ModelCatalog`.
  Its download stops once it passes the expected size, and it is installed only
  if its SHA-256 matches. `UpdateCheck` asks GitHub by the repository's number
  (`1374799774`), accepts only a release page, `.dmg`, `.dmg.sha256` and
  `.dmg.sig` assets on `https://github.com`, and streams sidecar files through a
  bounded helper allowing HTTPS redirects only to `github.com` or
  `*.githubusercontent.com`. Before any disk image is fetched,
  `UpdateSignature` fetches `Polycop-X.Y.Z.dmg.sig` (at most 512 bytes, one
  line per signing key) and verifies that at least one `polycop-sig-v1 p256`
  line is a valid P-256 ECDSA signature under one of the two public keys built
  into the app: a primary key held in the maintainer's Mac Secure Enclave
  (requiring Touch ID per release) and an encrypted offline backup key (stored
  apart, used for recovery and, after a primary-key rotation, alone for as long
  as earlier copies remain in use). Lines whose first
  two words are not `polycop-sig-v1 p256` are skipped so the format can grow
  without a new asset, while any blank line, leading space, carriage return or
  malformed `polycop-sig-v1 p256` line refuses the whole file. The signature
  covers one canonical statement naming repository `1374799774`, the tag, the
  version, the disk image name, its exact size and its SHA-256, and `Updater`
  passes that same statement to the attestation check and the download request.
  With no key pinned, every in-app update is refused. An update therefore
  requires the maintainer's signature, given from a clean checkout of the
  release tag after reviewing the commits, sensitive files (printed without a
  pager and with control characters stripped) and compiled pinned keys compared
  against the maintainer's local signing record on their Mac rather than
  GitHub's latest release; a malicious change merged to `main` and not noticed
  against the maintainer's own record before signing is not stopped, nor is a
  compromised build step or action in the release workflow (only a build
  reproduced and compared would stop it). The first release carrying the
  updater is installed by hand (trust on first use). Whoever controls GitHub
  cannot forge a signed update, but can withhold updates, serve an older signed
  release still newer than a given copy, and change the release notes, which
  are not signed. `UpdateCheck` then checks GitHub's artifact attestations
  endpoint over TLS to `api.github.com` for an `slsa.dev/provenance/v1`
  statement from `.github/workflows/release.yml` on the tag push. The in-app
  provenance check reads the decoded payload from GitHub's API over TLS rather
  than verifying the DSSE signature or Sigstore certificate chain locally
  (`Tools/sign-release.sh` verifies the full Sigstore chain against the local
  tag's commit and its ancestry from the local signing record before signing a
  draft).
  `UpdateInstaller` allows HTTPS redirects only to `github.com` or
  `*.githubusercontent.com` (reapplying `User-Agent: Polycop` and
  `Accept-Language: en`), stops if the download passes the expected size, checks
  exact size and SHA-256, strips any `com.apple.quarantine` attribute, and
  validates the staged bundle's deep strict integrity and
  `identifier "io.github.miravassor.Polycop"` requirement with
  `SecStaticCodeCheckValidityWithErrors` (since Polycop is ad hoc signed without
  a Developer ID team identifier, trust in the update comes from the pinned
  release signature, the digest and GitHub's attestation rather than the signing
  certificate), plus bundle identifier and strictly newer version, then
  re-verifies the code signature, bundle identifier and newer version at quit
  before a shell helper moves the staged copy beside the app, renames the old
  copy to a versioned backup sibling, renames the new copy into place and moves
  the old sibling to the Trash last. The bundled `ffmpeg` is built without
  network support and allowed only local files and pipes
  (`-protocol_whitelist file,pipe`).
* **Native engines (`whisper.cpp`, `audio.cpp`).** Only catalog weights reach
  them, checked by size and SHA-256 at import and again before each load. A
  model file placed in the models folder by hand is listed as unverified and
  never loaded. The silence detector's weights ship in the app, and
  `ModelTests` checks their SHA-256. Recordings reach the engines only as
  decoded samples, at most four hours long. `audio.cpp` and `ffmpeg` are built
  from pinned sources: a Git commit for `audio.cpp`, with its model downloader
  turned off, and a tarball checked by SHA-256 and by FFmpeg's signing key.
  `whisper.cpp` is upstream's prebuilt framework, pinned by SHA-256 in
  `Packages/WhisperFramework/Package.swift`.
* **Recordings and documents.** The bundled `ffmpeg` decodes recordings in a
  process of its own. It is not sandboxed, holds only the audio codecs needed,
  and only the last 8 KB of its error output is kept in memory. AVFoundation
  plays them. Imported
  transcripts are read in Swift: at most 5 MB, 50,000 cues and four hours,
  with times that only move forward. Glossary documents are read through
  PDFKit and `NSAttributedString`, with the document type always given, so
  HTML is never guessed. They stop at 50 MB, 2,000 PDF pages and 5 MB of text.
* **Logging.** Diagnostics go only to the Mac's own unified log. No transcript
  text is logged. File paths and error details are marked private, so macOS
  hides them.

### Out of scope

* An attacker or malware already running as the same macOS user.
* Encryption at rest of transcripts, glossaries or recordings. The user's
  account and FileVault cover them.

## Reporting

Please report a vulnerability privately, through GitHub's
[security advisories](https://github.com/miravassor/polycop/security/advisories/new)
or by email to polycopproject@proton.me, rather than in a public issue.
Include the version, the macOS version and the steps to reproduce.
