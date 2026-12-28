# AGENTS.md

Polycop is a macOS transcription and editing suite for lectures on Apple
Silicon, fully offline once a model is downloaded. New work goes into both: the
transcription and the tools to listen, correct and export. SwiftUI, Swift 6,
macOS 14 or later, arm64 only. Licence GPL-3.0-or-later.

This file holds the rules, for people and agents alike. The rest lives in one
place each: what the app does for students in `README.md`; updating dependencies
and releasing in `CONTRIBUTING.md`; how the parts fit, and why, in
`ARCHITECTURE.md`; how releases are attested and vulnerabilities reported in
`SECURITY.md`.

## Commands

Run from the repository root. Xcode 27 is required; the scripts set
`DEVELOPER_DIR` to `/Applications/Xcode.app` when it is not set.

```sh
Tools/build-ffmpeg.sh      # once: LGPL ffmpeg helper into build/ffmpeg (needs GnuPG)
Tools/build-audiocpp.sh    # once: audio.cpp framework into Packages/AudioCppFramework (needs CMake)
Tools/lint.sh              # swift-format for style, SwiftLint (pinned, downloaded once) for size
Tools/lint-workflows.sh    # actionlint and zizmor on .github, after changing anything in it
Tools/test.sh              # the test suite, or the tests named; --thread or --address under a sanitizer, --coverage as CI
Tools/preflight.sh         # before a pull request: the lint, the suite and what the table below asks of the branch
Tools/scenes.sh            # pictures of the app's states, each in a window, into build/scenes
Tools/package.sh           # locally signed app and zip with its sources, in build/releases/
```

* The test suite takes about 3 minutes once built. Run it once per change set, not after each edit.
* Tests can run while Polycop is open. The app they run in opens an empty library of
  its own, keeps its settings in memory and clears no leftover files, so it leaves
  the user's copy alone.
* Tests that need a model skip themselves when that model is not installed.
* CI runs the suite under the thread and address sanitizers, but has no model, so it
  never reaches the engines. After changing `Engine/`, `Audio/`, a version in
  `Tools/versions.sh` or any code that uses unsafe pointers, run the suite locally
  with the models installed, once with `Tools/test.sh --thread` and once with
  `Tools/test.sh --address`.
* In `.github/workflows/release.yml`, only the job that drafts the release may write
  to the repository.

## Layout

```
App/Polycop/
  Application/         PolycopApp, and AppModel: the one holder of app state,
                       split by concern into AppModel+*.swift
  Views/               SwiftUI views and sheets; Views/Entry/ holds the transcript page
  Engine/              TranscriptionEngine protocol, WhisperEngine (whisper.cpp), AudioCppEngine (audio.cpp)
  Audio/               AudioDecoder (runs the bundled ffmpeg), Player
  Models/              ModelCatalog (pinned URLs, sizes, SHA-256), ModelStore, ModelDownloader
  History/             Entry (a transcript and its edits), HistoryStore, TranscriptImport
  Output/              paragraphs, SRT, loop reduction, credits, word diff, search
  Glossary/            course glossaries and term extraction
  Support/             small helpers shared across folders: text decoding, file digests,
                       blocking work run on a queue
  Resources/Licenses/  licence texts shipped in the app
App/PolycopTests/      Swift Testing suites; Fixtures/ holds synthetic data only, Scenes/ the
                       states of the app that Tools/scenes.sh captures
Packages/              local packages wrapping the whisper.cpp and audio.cpp binaries
Tools/                 build, fixture and packaging scripts
```

## Code conventions

* Swift 6 language mode, main actor by default. Engine and value types are `nonisolated`.
* `@Observable` classes hold state, structs carry values, caseless enums group pure functions.
* Observed state changes only when its value does. An observed collection is changed
  in place (`insert`, `remove`, a subscript) only when the result differs, since such a
  change notifies its readers whatever it did; an assignment of an equal value does not.
  What changes at each edit (`corrections`) is kept unobserved, apart from the coarse
  observed state views read (`undoable`).
* Names follow the Swift API Design Guidelines: explicit, no abbreviations, and
  Booleans that read as assertions (`isEditable`, `showsChanges`). Stored names of
  persisted types are the exception: they never change.
* A binding to a property of an `@Observable` object is `@Bindable`'s, never a hand-written
  `Binding(get:set:)` that only reads and writes that property. A choice stored in a record
  is shown from its facts and changed through the model's method for it, so its binding is
  written by hand: the getter reads the fact, the setter calls that one method.
* A `nonisolated async` function runs on its caller's actor (approachable concurrency),
  so blocking work in it blocks the main actor. Such work goes in a `@concurrent`
  function, or on a queue through `DispatchQueue.run` for a long C call.
* `@unchecked Sendable` only where a serial queue or a lock guards the state, with a comment
  saying which. Prefer checked `Sendable`.
* The build has no warnings: `Tools/test.sh`, which CI runs too, fails on one.
* Comments are English, short, and say why, not what. No dates, no measurement stories,
  and no comparison with another app in place of the reason.
* Every Swift file, script and workflow starts with
  `// SPDX-License-Identifier: GPL-3.0-or-later` (`#` in scripts and workflows).
* Formatting follows `.swift-format`; the lint must stay clean. No force unwrap or
  `try!`: where a value can never be missing, such as a URL built from literals, say
  why in a comment above a `swift-format-ignore` for that one rule.
* Size and complexity follow `.swiftlint.yml`. A warning there is debt: the lint
  fails on any not listed in `.swiftlint-baseline.json`, and that list only
  shrinks. Split code rather than raise a limit. When a split brings the largest
  case down, lower the error limit to just above what remains.
* No abstraction before a second use exists. Prefer the simplest code that reads well.
* `try?` only where a failure changes nothing the user relies on, such as removing a
  temporary file. A failure the user would notice is shown, or kept and retried as
  history writes are; one they would not notice but a maintainer needs is logged
  through `Log`.
* Layers call one way, as `ARCHITECTURE.md` draws them.
* A new dependency, tool or model is pinned to a version and checked against a digest,
  as the build scripts and `Tools/lint.sh` do. Versions of what ships with its source
  live in `Tools/versions.sh`; `Tools/check-versions.sh` checks that both
  `Package.swift` files and the notices agree. Three tools come unpinned from
  Homebrew or the build machine: GnuPG, which only checks a download already pinned
  by digest; CMake, which builds audio.cpp; and the ffmpeg of `Tools/fixtures.sh`,
  whose output is committed.
* Interface strings are in English. No emoji, and no dashes as punctuation, in the
  interface or the documentation.

## Official documentation

Apple's documentation and the Human Interface Guidelines settle interface and API
choices, not memory, which misses recent APIs and what macOS 14 lacks.

* Read the page before relying on an API, a flag or a behaviour; for a C library,
  its headers or source. Say so when it cannot be checked.
* Apple's pages need JavaScript, so read them as JSON, which also gives the
  version each API appeared in:
  `developer.apple.com/documentation/swiftui/buttonstyle` is
  `developer.apple.com/tutorials/data/documentation/swiftui/buttonstyle.json`, and
  `developer.apple.com/design/human-interface-guidelines/layout` is
  `developer.apple.com/tutorials/data/design/human-interface-guidelines/layout.json`.
* A pull request that makes an interface or API choice links the page it follows.
  Code that departs from it says why in a comment.
* Where this file and Apple's documentation disagree, the pull request says so
  rather than picking one in silence.

## Interface

Every page speaks the same visual language. The shared pieces live in
`Views/Styles.swift`; use them rather than a new variant.

* Settings and choices are the system's grouped form (`Form` with `.formStyle(.grouped)`),
  one setting a row: a page's in the system inspector
  (`InspectorColumn` gives every page the same width, `InspectorToggle` the same button), a sheet's in the
  sheet. No tinted cards or hand drawn boxes. A section of the transcript's inspector
  is a `FoldingSection`.
* An empty page is the system's empty state (`ContentUnavailableView`), with the way
  to fill it.
* A page's main action is one `ActionButton`: a large capsule with an SF Symbol, glass
  in the accent colour on macOS 26, centred right under what it acts on. The player
  is a capsule too, floating at the foot of the text, which scrolls under it: the
  timeline across it, and under it the time played, Return to Playback, the previous
  and next paragraph either side of 5 seconds back, play and 5 seconds on, with Play at
  the centre, the speed and the time left, on `FloatingSurface` (glass on macOS 26, the
  system's material before).
  The paragraphs are faint marks on the timeline, which grow around the pointer.
  Find opens at the top, away from it.
  Work under way on a transcript is one capsule on the same surface, centred above
  the text, in the words of its row in the library. Return to Playback is a button of
  the player, lit once the page stops following.
* `FloatingSurface` keeps its glass in a `GlassEffectContainer`: glass placed in
  plain glass, such as a glass button, turns the surface dark in a light window.
* A list's Add and Clear sit on its title line at the trailing edge, aligned with the
  rows, removal last. A list of things kept, such as courses, has the Mac's + and −
  inside the foot of its edge. Managing a choice ("Manage Models…") is the last item
  of that choice's menu.
* A page's tools are window toolbar items, drawn by the system, each also a menu
  command. Controls are the system's, never drawn by hand. Two exceptions: the player's
  timeline, since no system slider magnifies its marks under the pointer or opens a
  passage on a double click, and the fold of an inspector's section, since the form's own
  hangs its arrow outside the titles.
* The sidebars' buttons and their View menu commands are the app's own (`LibraryToggle`,
  `InspectorToggle`, `SidebarToggleCommands`), in the system's place, with its symbols,
  words and shortcuts. The system's reach a column through AppKit, which SwiftUI reports
  back as it reports the window folding one, so the reader's choice could not be told
  from a fold. The sidebars open and close without sliding, folds included: while the
  inspector slides, SwiftUI ignores the next change to it.
* Text editors: `PlainTextEditor`, with `editorBorder()`, the corners of a control. Not
  `TextEditor`: what is undone there is not reported, so it stays saved.
* Warnings and failures: a `Notice`, `.warning` or `.failure`, each with one symbol
  and colour; a notice with a symbol of its own is a `Label` with `notice(_:)`. Colour
  goes on the icon only. Text stays in the label colours, since orange, red or green
  text is too faint to read on a light window; emphasis inside text is a line
  (underline, strikethrough). A message is centred in what holds it, on a line with
  its button if it has one; several lines centre as a block, their text aligned left.
  On the transcript page each is a `statusCapsule`, and checks on the text gather
  into one that opens their list, so that the text stays in place. A check's times
  wrap; in a capsule a long list stops at "and N more", which opens all of them. A
  warning about the text can be dismissed for its transcript; the inspector's Warnings
  section lists them all and brings one back.
  A sheet shows its own failures, never through `AppModel.failure`, which the page
  behind it would show too.
* Spacing comes from its role in `Spacing`: `page` (28 points) around a page,
  `block` (16) between blocks, the transcript page's first one under the toolbar
  included, `sheet` (24) around a sheet; popovers have 20. The player floats 8 above
  the window's foot, level with the foot of the library beside it. A small gap
  inside a row is the stack's own.
* Type: a page's title is the window's (`navigationTitle`); a sheet's title is
  `.sheetTitle`. A row says what it is in a few words; a line under it only for what a
  student could not guess. Text styles only, no fixed point sizes.
* One prominent button per area, for its main action; the rest use the default style,
  except a button showing only an icon, in a row or a bar, which is `.borderless`.
  `.plain` hides that a button can be pressed: only for a row pressed as a whole.
* A button showing only an icon is a `Label` with `.labelStyle(.iconOnly)`, titled with
  the action's name as in its menu: VoiceOver reads that name. Its `.help` is both the
  tooltip and VoiceOver's hint: a few words on what happens, in the imperative as Apple's
  tooltips, without repeating the name
  ([Offering help](https://developer.apple.com/design/human-interface-guidelines/offering-help)).
* Names say what happens, in the app's own words: a recording is audio or video, an
  action that finds terms is Find Terms. One action keeps one name and one SF Symbol
  in the toolbar, the menu and the row.
* Buttons, menu items, section headers (as macOS 26 writes them, see
  [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass))
  and window or sheet titles are in title case, with an ellipsis when the action asks
  for more before it acts. Labels, pickers and toggles are in sentence case.
* Alignment comes from the container: `Form`, `LabeledContent` for a label and its
  value, `Grid` for columns, a stack's alignment. No fixed width to line things up.
* Colour comes from the system: its styles (`.primary`, `.secondary`, `.tint`,
  `.fill`) for text and surfaces, its named colours (`.orange`, `.red`) only on the
  icon of a state. No colour or opacity chosen by hand outside the timeline. A state
  such as paused, stopped or failed keeps one colour and one symbol wherever it shows.
* Hover, focus and disabled states are the system's; animations use its defaults
  and respect Reduce Motion.
* A new view has a `#Preview` with made-up data. A state of a page that a reader can
  meet has a scene in `App/PolycopTests/Scenes`, so that `Tools/scenes.sh` shows it in
  the whole window. It captures that window alone: not what opens over it, a sheet, an
  alert or a menu.
* Text keeps a reading width, about 75 characters at the reader's size, centred:
  a wide window adds margins rather than longer lines, and the inspector can take
  the width. Check a change from the smallest window to full screen, in light and
  dark appearance, and a change to an `#available(macOS 26, *)` branch also with
  the look before it.
* No `.frame(minWidth:minHeight:)` around a whole page: SwiftUI asks for the minimum
  after every change, and such a frame measures the page to answer. The window and the
  detail column give theirs with `minimumSize` in `ContentView`.
* No `@AppStorage`, or a binding made from one, in a view that should stay as it is
  while the reader types: SwiftUI redoes such a view at every update of its parent. A
  setting the transcript page reads belongs in `ReadingSettings`, or `WindowLayout` for
  how the window was left, on the model.
* Window structure reads no record. A view declares window structure when it declares
  the split view or one of its columns, the window's title, an inspector, toolbar items, a
  focused scene value or menu commands. It reads identities, the layout, and facts that a
  change of the text leaves equal, as `EntryTools.Facts` and `LibraryItem` do; never a
  record's text, nor `entries`, which `NewTranscriptionView` alone still reads, through the
  recordings waiting. The record is read by the leaf that draws it, as `EntryText` does,
  and an action reads it from the model when it runs. SwiftUI runs a body again when an
  observed value it read changes, makes again with it the content of every inspector,
  toolbar item and menu it declares, then updates and lays out each hosting view below.
  `RedrawTests` counts how many times the body of each such view in the window and on the
  transcript page runs, and fails when a change of the text runs one, or a change of what
  one shows no longer does; a new one counts itself there. Its window has no menu bar:
  `LibraryFactsTests` checks that the library facts the menu commands read stay equal
  through a change of the text.

## Things that break silently

* `Entry`, `Segment`, `Transcript.Paragraph`, `TranscriptFolder` and the course
  corrections (`<course>.corrections.json`) are stored as JSON, and glossaries as
  `<course>.txt`, in `~/Library/Application Support/Polycop/`. Never rename their stored properties or
  change their meaning: existing libraries must still load.
* A stored property added to them is optional. Synthesized decoding ignores default
  values, so `var isPinned = false` would make every record written before it fail
  to load. `RecordFormatTests` decodes records as each release wrote them; a release
  that changes what is stored adds its own to `App/PolycopTests/Fixtures/records/`.
* That promise has no end, and it runs one way. A record written by a later version
  is best effort: a version rewrites only what it knows, so what it does not know is
  lost. A stored property an earlier version would lose or misread raises
  `HistoryStore.knownFormat` and sets `requires` on the records that hold it, and no
  others. A version from 0.5.0 on then lists those records without opening or writing
  them (`UnavailableRecord`); earlier ones still strip them. `dismissedWarnings`,
  `isPinned` and `flairs` are the exceptions: losing them only resets sidebar
  markers or brings a warning back, which is no reason to close the whole record
  to an earlier version, and neither does `auto` in `language`, which earlier
  versions pass on to the engine, which detects. Folders and course corrections
  have no such number: what they cannot lose goes in a new file, which earlier
  versions never open.
* The library is also kept in `Snapshots/` (`LibrarySnapshots`). Code that deletes a
  file of the library for good takes it out of the copies with `LibrarySnapshots.remove`,
  or what the user deleted stays there.
* Model files are identified by catalog id and verified by size and SHA-256. Changing
  a catalog entry means a new pinned file, never an edited hash.
* Typed text stays in the paragraph's text view and reaches the model after a pause,
  after `TypingBuffer.longestWait` without one, or before any click, shortcut, menu or
  quit (`TypingBuffer`). The actions of `AppModel` on the text call
  `TypingBuffer.flush()` first; so does other code that reads a transcript outside
  those, such as a timer.
* Undo is one history per transcript, held by the model (`CorrectionHistory`). A
  paragraph's text view keeps none (`allowsUndo` off) and is given no `UndoManager`:
  AppKit would record each key in it too. A change of the text that undo should take
  back calls `AppModel.remember` first.
* SwiftUI drops an `onChange` that comes several times in one frame. What a held key
  can repeat calls the view instead (`PageNavigationState.jump`, `AppModel.showStep`).
* A drag across paragraphs is followed in `WordTextView.setSelectedRanges`, among
  the text views registered with the page's `PageSelection` (`ParagraphEditor`
  registers a paragraph's when given its index). A new text view on the transcript
  page takes part by registering; one that is not given an index, as the original
  text when comparing, stays out, and a press in it ends the selection.
* A drag in a text view of the lazy list scrolls through the scroll view it was in at
  the press, not through its ancestors, which a row far out of sight no longer has
  (see Editing and playback in `ARCHITECTURE.md`).
* A focused scene value outlives a sheet, which belongs to its scene, so a menu command
  reading one, or the model, would act on the page behind it. A command that acts on the
  main window, its library, its page or the work it shows waits for `windowWithoutSheet`,
  nil while a sheet, an alert or a confirmation dialog covers that window: it sits in
  `ForWindowWithoutSheet`, or reads the value as the sidebar toggles do.
* Space plays and pauses through a key monitor (`SpaceToPlay`) unless text being
  edited or a control reached with the keyboard has it. A new view that needs Space
  must be one of those, or the player takes the key.
* Engines call C APIs on their own serial queue: every call that uses a loaded
  context stays on that instance's queue. Loading a model and Whisper's silence
  detector run on queues of their own on purpose. Respect the object lifetimes
  documented next to them.
* The app must work offline. The only network uses are downloading catalog models,
  reading the latest release (when the user asks or daily once they allow it),
  and fetching an attested update disk image when the user asks to install it. A
  failed automatic check is only logged.
* `THIRD_PARTY_NOTICES.md` and `App/Polycop/Resources/Licenses/ThirdPartyNotices.txt`
  must stay identical (CI checks). A new bundled component needs its licence text there.

## Tests and data

* Tests use Swift Testing. Add a test with each behaviour change. A bug fix comes with
  the test that fails without it, unless the bug lives only in audio timing or on
  screen; the pull request then says how it was checked.
* Fixtures are synthetic: the recordings in `Fixtures/formats/` are made by
  `Tools/fixtures.sh` from the macOS `say` voices; records and paragraphs are written
  by hand from made-up text.
* Never commit, or attach to an issue or a pull request, recordings or transcripts of
  real lectures, model weights, or a screenshot that shows a real library: blur
  course names first, and use a short synthetic clip rather than a recording.
* Tests never touch the user's library, preferences or Trash: use a temporary folder or
  an injected one, and give a test its own settings in memory, as `PlayerTests` does:
  a set value leaves a file behind, and a registered one is shared by every test
  running at once.
* A test that waits for asynchronous work polls for its result with a bound, as
  `open(_:)` in `PlayerTests` does, rather than sleeping a fixed time: CI's machines
  are slow. `Tools/test.sh` runs one test at a time, since they share one app, its
  main thread and its windows; run from Xcode, they all start together.
* A test that fails once without a known cause becomes an issue. Running it again
  until it passes hides the bug it found.
* Player tests check what was asked, which the player shows at once, not what the
  audio does, and play muted under the test host (`TestHost`): fades and playback
  timing are checked by ear, since CI runs on busy virtual machines where audio
  timing is unreliable.

## Commits and pull requests

* English, imperative subject in lower case, one concern per commit and per pull
  request. A pull request is squash merged, so its title becomes the commit's
  subject: a title that needs "and" is two pull requests.
* A problem found and not fixed in the pull request at hand becomes a GitHub issue
  saying where it is and how it fails, not a TODO comment, a note file in the
  repository or a line in a merged pull request.
* A feature that adds a page or changes what is stored starts with an issue saying
  what the student does and what is stored, before any code.
* What a pull request needs before it is merged depends on what it changes:

  | It changes | It needs |
  |---|---|
  | behaviour | a test, as Tests and data says |
  | what the user sees or does | a line under Unreleased in `CHANGELOG.md`, in the user's words |
  | the interface | screenshots at the smallest window and full screen, light and dark, with no real course name: `Tools/scenes.sh` takes them, the large one in a window that fills a 13 inch screen |
  | `Engine/`, `Audio/`, unsafe pointers or `Tools/versions.sh` | the suite run locally under both sanitizers, as Commands says, and a second reading |
  | what is stored, or `.github/workflows/` | a second reading |
  | a dependency | a pull request of its own, as `CONTRIBUTING.md` says |
  | an interface or API choice | a link to the Apple page it follows, as Official documentation says |
  | a model setting | a measurement on corrected transcripts showing it does at least as well, and how it was measured |
  | what a document describes: a command, the layout, a flow in `ARCHITECTURE.md` | that document, updated in the same pull request |

  A second reading is a review by someone, or a coding agent, that did not write
  the change and reads the diff rather than its description.
* Before editing, and again before committing, read `git status` in full: another
  session may be changing the same files. Never overwrite changes you did not make,
  and stage only the paths the task changed.
* Before committing, read the diff itself, not a summary of it, and check that:
  * nothing in it exists already: search for the main word of each new function;
  * every new parameter, branch, type and file has a caller now;
  * what it replaces is deleted, with the tests that guarded only that;
  * each "cannot", "must" or "always" in a comment was checked, in the
    documentation or by trying it;
  * the system does not already do it: a formatter, `Form`, a menu command,
    observation, the undo manager;
  * a stored `Task` is cancelled when another replaces it, and a new `static var`
    says why it is safe to share;
  * a test checks what the user would see, not a state on the way such as "not
    busy", and an API added to production code for a test says so in its comment;
  * a fact in the documentation is stated in one place, and the others link to it.
* The lint and the test suite pass before a pull request is opened: `Tools/preflight.sh`
  runs both.
