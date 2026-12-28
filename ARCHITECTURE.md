# Architecture

How Polycop is put together: who owns which state, where work runs, and how
data moves from a recording to a corrected transcript. The conventions and the
rules that break silently are in `AGENTS.md`; this file explains the shape they
protect.

## Layers

```
Views (SwiftUI, AppKit text views)          main actor
   │  read state, call AppModel methods
   ▼
AppModel (+ one extension per concern)      main actor, the one holder of app state
   │  starts tasks, receives their results
   ├──► Player, NowPlaying,                 main actor, AVPlayer, media keys,
   │    PlaybackInterruptions,              sleep and output changes, Picture
   │    VideoPresentation                   in Picture and full screen
   ├──► AudioDecoder                        off the main actor, runs the bundled ffmpeg
   ├──► WhisperEngine, AudioCppEngine       own serial queues, C libraries
   ├──► ModelDownloader, ModelStore         URLSession, SHA-256 proofs, free space
   └──► HistoryStore, HistoryWriter,        JSON and text files in Application Support;
        GlossaryStore                       records written on the writer's queue
Output/                                     pure functions on values: paragraphs,
                                            SRT, word timing, loop and credit rules
```

Arrows point one way. Views never read or write files through a store, nor
call an engine or the decoder; stores and engines never know about views or
`AppModel`. `Output/` and `Glossary/Terms` are pure and hold no state, which is
why most tests live there.

Two parts sit beside `AppModel` rather than under it. The updater (`Updater`,
`UpdateCheck`, `UpdateInstaller`) runs from the main window's launch task, the
app menu, Settings and activation, and Find Terms (`TermFinder`) reads the
chosen documents itself, through `Documents`.

## State

* `AppModel` is the single holder of application state: the library
  (`entries`, `folders`), the queue (`stage`, `running`, `scheduled`), the
  selection (`pane`), settings on screen, and failures to show. Its
  extensions (`AppModel+Transcription`, `+Editing`, `+Library`, ...) add
  behaviour, never stored state.
* `WindowLayout`, on `AppModel`, keeps how the reader left the window across
  launches: the library and the inspector, their widths, the folders open,
  which sidebar sections are expanded (`Pinned`, `Unfiled`, `Folders`,
  `Recently Deleted`), and how transcripts are sorted. Transient library search
  text and active flair or colour filters also live on `WindowLayout`. It
  decides what the window shows: the reader's choices folded to the window's
  width (`windowWidth`), each sidebar by what it needs at its own width, the
  inspector first, opened and closed without animation; a sidebar the reader
  opens where it does not fit shows alone and narrower. The split view gets
  that and nothing back, since SwiftUI writes AppKit's state back through the
  same binding as a reader's action: the choices change only through the
  sidebars' buttons and View menu commands (`LibraryToggle`, `InspectorToggle`,
  `SidebarToggleCommands`), and a width only as the reader drags its divider
  (`LibraryColumn`, `InspectorColumn`).
  `AppModel+Pane` reopens the transcript left open.
* `Entry` is a value: one recording, its settings, the segments the engine
  wrote, the paragraphs as corrected, and where the reader left it. Every
  change to an entry goes through `AppModel.updateEntry`, which writes it to
  disk; a new entry is written by the action that makes it (adding, retrying,
  duplicating or importing).
* What the views that declare the window's structure read, by the rule
  "Window structure reads no record" in `AGENTS.md`:
  * `AppModel.library` (`LibraryFacts`) keeps a `LibraryItem` per record (name,
    state, folder, pin, flairs, whether it has text or was edited) and
    `hasWaiting`, derived from `entries` and `folders` and set only when a
    value differs. The sidebar, the selection page and the File menu read it.
  * `isBusy` is whether work is under way or paused, kept apart from `stage`,
    whose progress changes at each tick.
  * `undoable` is the set of transcripts with a step to take back, which
    `canUndo(_:)` reads. `corrections`, which grows at each correction, is
    unobserved, so only a transcript gaining its first step or losing its last
    notifies. `AGENTS.md` gives the rules.
* `Player` owns playback state (position, playing, speed) and is owned by
  `AppModel`. Views read it; `AppModel`, the player bar and the pause for
  typing in `EntryText` change it.
* Views keep only presentation state (`@State`: hover, popovers, scroll
  frames). What must survive a view going away belongs to `AppModel`.
* Text being typed lives in the paragraph's `NSTextView` until
  `TypingBuffer` hands it over, after a pause, before anything else reads the
  transcript, or once it has waited `TypingBuffer.longestWait` while the typing
  goes on. The write to disk waits for a pause of its own, no longer than that.

## Concurrency

* Everything is main actor by default (Swift 6, approachable concurrency).
  Types that run elsewhere are marked `nonisolated` and are `Sendable`.
* Each engine keeps its native context on a serial `DispatchQueue` of its
  own, bridged to `async` with continuations. A transcription blocks for
  minutes, so it never runs on the concurrency pool. That queue is the only
  reason the engines may be `@unchecked Sendable`.
* A job is a `Task` stored in `AppModel.work`, numbered by `beginJob()`.
  Results are applied only while `isCurrent(number)` holds, so a job
  cancelled after a newer one started cannot overwrite the newer state.
* Cancellation is cooperative: tasks check it between steps, the engines
  answer it from the callbacks the C libraries call while they compute, and
  the decoder terminates ffmpeg.
* Progress reaches the main actor through a `@Sendable` callback. Segments
  are collected under a lock and published when the job ends, pauses, stops
  or fails, so a paused job keeps what it had decoded. Every minute they
  also go in a write of the entry, not in `entries`, since the page reacts to
  them (`SavedProgress`).

## A transcription

1. `transcribe(_:)` adds entries in the waiting state; nothing starts until
   the user asks (`start()`).
2. `startNext()` picks the oldest scheduled entry; `run(_:)` decodes the
   recording through ffmpeg into 16 kHz mono samples.
3. `preparedEngine(for:)` reuses the loaded engine or opens one through
   `AppModel.engines`, which loads the model after proving its size and SHA-256.
4. The engine streams segments, which `run(_:)` collects as they arrive. The
   entry receives them when the job finishes, pauses, stops or fails, so the
   page shows its progress and a placeholder while the job runs.
5. The entry keeps the segments as the engine wrote them and is marked
   finished. What the page shows is derived from them through `Output/`:
   credits set aside, loops shortened, paragraphs laid out.
6. `finish()` starts the next entry, or releases the engine when none waits.

Quitting stops the job and keeps the segments it had decoded, flushes typing,
and writes every pending change before the app replies to the termination
request. A paused job comes back stopped, since its samples lived in memory.
A crash or a dead battery leaves a record still running, which the next launch
stops with what it had saved as its text. Resuming a stopped transcript
(`resumeStopped`) converts the recording again and continues from the end of its
segments. On Automatic, a resume and a repair first ask the engine for its language
on the whole recording (`TranscriptionEngine.language`), so that Whisper keeps the
one decision it makes for a recording.

## Editing and playback

* The transcript page is four views, so that the text redraws alone. `EntryView`
  resolves `model.entry(id)` so changes to other records stop there and hands
  the record to `LoadedEntryView`. `LoadedEntryView` updates `PageSegments`
  synchronously when its inputs change and builds `EntryPage.Facts`, which a
  correction leaves equal. `EntryPage` owns the page structure, title, toolbar
  (`EntryTools`), inspector (`EntryInspector`), focused values, dialogs,
  `PageNavigationState`, `ParagraphCursor` and `TranscriptFind`. `EntryText`
  below it reads the record again and draws progress, notices, Find, the text
  and the player; it
  owns the selection across paragraphs (`PageSelection`) as default `@State`
  rather than state built in an initializer each update runs, and no view of the
  structure reads its `isEmpty`, so making or ending one does not run
  `EntryPage`. When the page was following playback, stopping following also runs
  `EntryText`, the player bar and the Playback menu so Return to Playback lights.
  `PageNavigationState`, which the text and the Playback menu read, and
  `TranscriptFind`, which the text and the tools read, are objects of the page
  that `EntryPage` does not read, so scrolling away from playback or searching
  does not run it. The paragraph the reader works in, which Replay Passage, the
  steps and the flags act from, is the page's `ParagraphCursor`, read only by
  the edge of each row: a click into another paragraph that leaves following as
  it was runs neither `EntryText` nor the list. It also keeps, for the text views, whether a click holds the
  cursor where the reader put it and whether the row being edited was hidden, or
  taken out of the window, with the cursor in it, for the cursor that follows playback.
* A paragraph is an `NSTextView` (`ParagraphEditor`) inside a lazy list
  (`TranscriptView`). Word times come from `WordLayout`, which places the
  engine's timed words on the corrected text with a word diff (`Edits`). A
  drag past the text in sight scrolls the page by AppKit's autoscroll, which
  takes the player's height, a content inset SwiftUI gives the scroll view, as
  the foot of the text (tried on macOS 26, not on 14 and 15). The lazy list
  hides a row scrolled out of sight and takes it out of the window about a
  screen further, or at once when it is passed between two frames, while AppKit
  goes on tracking a drag in it, so
  `WordTextView` asks the scroll view it was in at the press rather than its
  own ancestors. The
  page has one selection, in the paragraph with the focus: a paragraph the
  reader leaves drops its own (`WordTextView`). A selection across paragraphs
  is the page's (`PageSelection`), by place in the transcript, since rows
  scrolled far away have no text view. It reads the paragraphs from the model,
  once typing is handed over, and keeps those it was made on to tell, when
  they change, whether it still stands. A drag is followed in `WordTextView`'s
  `setSelectedRanges`, which AppKit documents as called in response to user
  action and which, tried on macOS 26 alone, its tracking calls at each move
  even outside the view; the paragraph under the pointer is found among the
  text views the editors register with the page. Each of those text views
  draws its part as a temporary attribute, told by the selection as it moves,
  so a drag redraws no view of SwiftUI. A responder of the page
  (`SelectionResponder`) holds the focus for the selection: Copy, Select All,
  Escape and the arrows, and a local monitor that sees a press before the window
  moves the focus, for Shift-click and the menu of a secondary click on the
  selection. Select All selects the paragraph, then the whole transcript: in a
  paragraph whose text is all selected, or while text is selected across
  paragraphs, it selects the whole transcript through the page's selection.
* Undo has one history for each transcript, the model's (`CorrectionHistory`),
  kept until the app quits. A step is what one hand over or one command changed:
  typing up to a pause, text dragged from a paragraph to another, a Replace All,
  a revert. Undo Last Correction and Edit > Undo and Redo step through it. The
  text views keep none (`allowsUndo` is off): they answer the menu's `undo:` and
  `redo:` themselves, as `SelectionResponder` does, through `TranscriptUndo`,
  which the page's `ParagraphCursor` hands them. The window would answer them
  with nothing, so that responder also has the focus, with nothing selected,
  after Escape and once the row being edited is hidden or gone. In a field, those
  commands are the field's own. A step tells the page where it changed the text
  (`AppModel.showStep`): `EntryText` shows it, scrolling only when none of it is
  in sight, and takes the cursor there (`ParagraphCursor.destination`) only for
  a reader in the text, or the next Space would type rather than play. Paragraphs laid out again, by the engine or around
  credits put back, drop the history in `updateEntry`: it was made on others.
* A row is drawn again when its paragraph differs from what it last drew. A
  correction taken back in the turn that handed it over does not, so the page
  counts the hand overs of each paragraph (`HandOvers`), which the row compares too.
* Typing is saved after a one second pause, or `TypingBuffer.longestWait` after
  the first text waiting, and so is an undo or a redo; any other change is
  written at once, in the background.
* The player bar, floating over the foot of the text, and `SpaceToPlay` drive
  `Player`. The bar's paragraph steps and the way back to playback
  (`ParagraphSteps`, given the id and `ParagraphSteps.Facts`, which read the
  paragraphs when they act) also reach the Playback menu as a focused value,
  with their shortcuts. The paragraph under the pointer, by its time in the text or on the
  bar's timeline (`PlayerTimeline`), belongs to the page (`ParagraphPointer`), which
  hands it to both; only what draws it reads it. The inspector beside
  the text (`EntryInspector`) holds the video, above a grouped form so that it takes the
  width, then export, the warnings about the text and the transcript's details in
  the form. Each folds by its title (`FoldingSection`), and `ReadingSettings` remembers which.
* `NowPlaying` connects the player to the media keys and Control Center. Their
  previous and next track step by paragraph through the model's
  `stepParagraph`, the step the player's buttons take, and skip 5 seconds when
  held or with no paragraph to go to. Their stop goes through the model's
  `stopPlayback`, as the Playback menu's Stop does, so the playhead stays where it was.
  `PlaybackInterruptions` pauses it when the Mac sleeps or the output it plays
  through goes away.
* For a video AVFoundation plays, `VideoView` draws the picture of the same
  `AVPlayer`, so speed, seeking and every shortcut act on picture and sound
  together; the controls over it (`VideoTransport`) skip through the same player. `VideoPresentation`, held by `AppModel`, takes the
  picture elsewhere. Picture in Picture floats a hidden layer that the main window
  keeps, since macOS can end Picture in Picture only while that layer is in a
  window. Full screen shows `FullScreenVideo`, with the system's controls, in a
  window made for it and closed when it leaves full screen. While either shows,
  `Player` keeps playback that their controls start, rather than stopping it as
  playback nobody asked for.

## Persistence

Everything lives in `~/Library/Application Support/Polycop/`:

| Folder | Content | Owner |
|---|---|---|
| `History/` | one JSON file per entry, plus `folders.json` and `folder-details.json` | `HistoryStore` |
| `Glossaries/` | one text file per course, and its remembered corrections | `GlossaryStore`, `CourseCorrections` |
| `Models/` | downloaded or imported weights | `ModelStore`, `ModelDownloader` |
| `Snapshots/` | copies of `History/` and `Glossaries/` from before a new version opened them | `LibrarySnapshots` |

Decoded playback copies go to a temporary folder, emptied at launch. Each
folder is passed to `AppModel` when it is made: the window gets these, a test
run and a second copy of the app get temporary ones, models excepted, which
they only read.

There is no index: the directory listing is the library, read on every core
at launch. A removed entry keeps its file, with the date it was removed, in
Recently Deleted (`AppModel.recentlyDeleted`), and is deleted at the first
launch 30 days later. Deleted for good, it also leaves `Snapshots/`, in the
same call that deletes it from the library, and so does a glossary. A file that
fails to decode is left in place and never overwritten, and so is a record whose `requires` is above what this version
knows (see `AGENTS.md`). Each is an `UnavailableRecord`, listed where it belongs but
not an `Entry`, so nothing that writes a transcript can reach it. Each record says which version wrote it
(`writtenBy`). Records are encoded and written off the main
actor, one after another on `HistoryWriter`'s queue, so the last write of an
entry is the one on disk and a delete follows the writes asked before it. A
write that fails is kept in memory and retried, and quitting waits for every
write, then asks before losing one that failed. Stored property names never
change (see `AGENTS.md`).

## Outside the app

* whisper.cpp and audio.cpp, as binary frameworks in `Packages/`, built or
  downloaded at pinned versions with checked digests.
* ffmpeg, an LGPL helper inside the app bundle, built by
  `Tools/build-ffmpeg.sh`.
* The network, only for model downloads, release checks and user-requested updates.

## Updates

1. `Updater` asks `UpdateSchedule` at launch (from the main window `.task`) and
   when the app becomes active whether an automatic check is due or needs the
   second-launch opt-in. A quiet notice shows in the window (`UpdateNoticeBanner`
   on non-transcript pages, `UpdateNoticeCapsule` above a transcript);
   Check for Updates opens `UpdateSheet`.
2. Before downloading `Polycop-<version>.dmg`, `Updater` resolves its expected
   SHA-256, builds one `UpdateSignature.Statement`, checks
   `UpdateSignature.verifyRelease` against the pinned P-256 public keys
   (failing closed if no key is pinned), and checks
   `UpdateCheck.checkAttestation` against GitHub's artifact attestations API for
   `.github/workflows/release.yml` on repository `1374799774` using that same
   statement (see `SECURITY.md`).
3. `UpdateInstaller` streams the `.dmg` through an ephemeral delegate session
   preserving fixed headers on GitHub redirects, verifies exact size and
   SHA-256, mounts it read-only, copies `Polycop.app` into a staging directory
   via `ditto`, strips `com.apple.quarantine`, and verifies its deep strict code
   signature (`SecStaticCodeCheckValidityWithErrors`), bundle identifier and
   newer version.
4. When the app location can be replaced, `Restart to Update` re-verifies the
   staged copy, dismisses the update sheet first so its modal window does not
   block termination, and requests termination on the main run loop outside
   `DispatchQueue.main`. At the commit point of
   `AppDelegate.applicationShouldTerminate(_:)`, after quit alerts and
   `AppModel.shutDown()` finish, `Updater.commitPendingInstallForTermination()`
   re-verifies the staged copy and starts one shell helper (relaunching only on
   an explicit restart, and keeping Polycop open with the error if an explicit
   restart cannot start it). The helper ignores TERM and HUP, waits for the
   process to exit, moves the staged copy to a hidden sibling beside the
   target, renames the old bundle to a visible versioned sibling in the same
   folder, renames the new copy into place, moves the old sibling to the Trash
   and opens the new copy when restarting. Each failing step is logged through
   `/usr/bin/logger` with only the step name and exit status (no paths or
   command output), readable with
   `log show --predicate 'process == "logger" AND eventMessage BEGINSWITH "polycop-update-helper:"'`.
   Otherwise the sheet offers Show in Finder.

## Tests

`App/PolycopTests/` has one suite per subject. Pure code in `Output/`,
`Glossary/` and `History/` is tested directly on values. `AppModel` is
tested with temporary folders, and the player with settings in memory. The
queue is also tested with a scripted engine and silence detector given through
`Engines`, so pause, resume, stop, quit and failures run in CI; engine tests
run only when their model is installed.
