<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/icon-dark.png">
  <source media="(prefers-color-scheme: light)" srcset=".github/icon.png">
  <img src=".github/icon.png" alt="Polycop" width="64" height="64">
</picture>

# Polycop

[![CI](https://github.com/miravassor/polycop/actions/workflows/ci.yml/badge.svg)](https://github.com/miravassor/polycop/actions/workflows/ci.yml)
![Licence: GPL-3.0-or-later](https://img.shields.io/badge/licence-GPL--3.0--or--later-blue)
![macOS 14 or later on Apple Silicon](https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-lightgrey)

Polycop turns speech into text on Apple Silicon Macs. It was first built to
transcribe university lectures with open source tools only, running entirely on
the student's own Mac: the recording never leaves it.

Because the code is open source and the app is free, teachers and students can
both check what it does.

Lectures are what it was made for, but it transcribes any audio or video file.

A transcript is only a first draft, so Polycop is growing into a transcription
and editing suite: everything needed to listen to the text, correct it and export
it clean, in the same window as the recording. New work goes into both halves.

![The New transcription page of Polycop](.github/screenshot.png)

A lecture belongs to the people who give it. Record and transcribe one only
with the teacher's permission, and keep the transcript for your own study
unless they agree to more.

## Features

### Transcription

* **On your Mac.** No account, no upload, no tracking. The network is only used
  to download models, to check for a new version, when you ask or once a day
  if you allow it, and to download that version when you choose to install it.
* **Several models**, each downloaded from inside the app and checked before
  use (see below).
* **Course glossaries** for the models that use them: type the terms, import a
  list, or let the app suggest them from your course documents (PDF, Word, RTF,
  plain text).
* **Import** of a transcript made elsewhere (TXT or Word document with
  timestamps, SRT, VTT, Whisper or audio.cpp JSON) with its recording, to correct
  it the same way.
* **Library** of transcripts in nested course folders (up to two levels, sorted by name, with Finder colours), sorted by date or name, each one renamed as you like. Pin key lectures to the top of the sidebar, mark transcripts with workflow flairs (Done, To Do, Urgent, Exam) or custom coloured tags, and filter or search the sidebar by name, folder, tag or colour.
  A removed transcript waits 30 days in Recently Deleted. Your recordings stay
  where they are.
* **Your own model files**: a model downloaded elsewhere can be imported, once
  checked against the catalogue.
* **Silence skipping** for Whisper, which leaves out the stretches without
  speech, and says how much was left out.
* **Safeguards**: a passage where a model repeats itself is shortened and can be
  transcribed again, subtitle credits Whisper invents over silence are set aside
  with a button to put them back, stretches of a minute or more without text are
  pointed out with their times, stretches that need a second listen are marked,
  and the Mac stays awake during a long job.

### Editing

![A transcript in Polycop, with the audio player and the export](.github/screenshot-editing.png)

* **Correction while listening.** Click a timestamp to hear the passage. In a
  transcript timed word by word (Whisper, and Qwen3-ASR with its aligner),
  Option-click a word or press Option Command P to play from the text cursor,
  and the word being heard is highlighted. Playback pauses when you
  start typing, resumes on its own once you stop, and steps back a little so the
  sentence is heard again. Fix the text in place, step back one correction at a
  time, or return to the original. Select text across paragraphs to copy it,
  by dragging from one into the next ones or with a Shift-click. Select All
  (Command-A) selects the paragraph, then the whole transcript.
* **Words the model was unsure of** are underlined, for Whisper transcripts.
* **Find and replace**, with Replace All as one correction to undo. A
  replacement can be remembered for a course and applied to its next
  transcripts.
* **Changes shown as a diff** between what the model wrote and your corrected
  text.
* **Audio player** made for proofreading, floating at the foot of the text:
  the previous and next paragraph either side of 5 seconds back and on, a
  timeline with the paragraphs, and playback speed. The inspector beside the
  text (Control-Command-I, resizable by its edge) holds the video and export,
  each folding by its title. Follow, in the Text and Playback menus, scrolls
  the page with playback (Page), or also takes the text cursor along with the
  word heard (Page and Cursor), so the next correction is typed where the audio
  is. Scrolling away pauses it until Return to Playback (Option-Command-L),
  in the player and in the Playback menu, brings the paragraph playing to the
  top. Space plays and pauses when you are
  not typing, and Esc leaves the text. The keyboard media keys, Control Center
  and headphone buttons control it too. It pauses when the Mac goes to sleep or
  when the headphones it plays through disconnect.
* **Video** of a class recorded with Zoom or Teams plays in the inspector,
  driven by the same player. With the pointer over the picture, its controls
  play or pause and go 5 seconds back or on. A click on the picture plays or
  pauses, and a double click fills the screen. The buttons on its corner float it in
  Picture in Picture, above other apps and on any screen, or fill the screen,
  and folding its section keeps the sound only. Copy Frame, in the picture's
  menu, copies a slide to paste into notes.
* **Review marks** on passages to check later.
* **Export** to plain text, Markdown or a Word document, with or without
  timecodes and with filler words such as "euh" left out if you want, or to SRT
  subtitles when the model times its sentences. Each export is a new file;
  corrections stay in the library.

## Models

| Model | Download | Memory at peak | Notes |
|---|---:|---:|---|
| Whisper Large v3 turbo (recommended) | 1.6 GB | 2.8 GB | fast; reads a glossary |
| Whisper Large v3 turbo quantized | 0.9 GB | 2.0 GB | fast; half the download |
| Whisper Large v3 | 3.1 GB | 5.0 GB | the full Whisper model, slower |
| Qwen3-ASR 1.7B | 2.5 GB | 3.9 GB | sentence and word timings with the optional aligner (1.1 GB more) |
| MOSS-Transcribe-Diarize 0.9B | 1.1 GB | 5.6 GB | labels speaker turns |
| Voxtral Mini 4B Realtime | 5.1 GB | 6.0 GB | streamed; takes about as long as the recording |

The optional Qwen3 Forced Aligner (1.1 GB) times each word of a Qwen3-ASR
transcript, which gives it timed sentences, subtitles and word timings. Whisper and Qwen3-ASR are told the
language or, on Automatic, detect it: Whisper once, from the start of the recording, and Qwen3-ASR
for each 30 seconds, and a glossary is then read as a plain list. MOSS and Voxtral always detect it. Hiding invented credits and removing filler words cover
French and English, and Find Terms expects French. In Chinese and Japanese, written without
spaces, a correction or the highlighted word covers a whole sentence or more. Every model has
its own licence, shown before you download it.

Each engine's settings and every processing step, such as where long audio is
cut, what a glossary is turned into and how repetitions are reduced, were chosen
after benchmarks on real lecture recordings against transcripts corrected by
hand. No model is best everywhere: results vary with the course, the room and the
speaker, so trying two models on your own recordings is worth it.

## Requirements

* A Mac with Apple Silicon (M1 or later) and macOS 14 Sonoma or later. This
  version has not been tried on macOS 14 and 15.
* Enough free disk space for the models you choose, and enough memory for the
  one you run: the app checks the disk before a download and the memory before
  it loads a model, and says why it refuses.
* Nothing else to install. The app downloads the models itself, over a secure
  connection, and checks each file against its published SHA-256 fingerprint.

## Install

1. Download `Polycop-X.Y.Z.dmg` and its `.sha256` file from the
   [latest release](https://github.com/miravassor/polycop/releases/latest).
2. Check the disk image: `shasum -a 256 -c Polycop-X.Y.Z.dmg.sha256`. A match
   shows the file arrived intact, but the checksum comes from the same page, so
   it cannot show who built it. For that, with the
   [GitHub command line tool](https://cli.github.com), run
   `gh attestation verify Polycop-X.Y.Z.dmg --repo miravassor/polycop
   --signer-workflow miravassor/polycop/.github/workflows/release.yml`: it
   checks the file was built by this repository's release workflow and names
   the commit. Releases after 0.3.2 are attested.
3. Open it and drag Polycop to Applications. Replacing an older version keeps
   your library in `~/Library/Application Support/Polycop/`. Without a
   developer signature, macOS sees each version as a new app, so it may ask
   again for access to the folders that hold your recordings.
4. Open the app. Polycop is not yet signed with an Apple Developer ID, so macOS
   refuses to open it the first time. See below.

The release also offers `Polycop-X.Y.Z.zip`: the same app, with the source of
every component it ships and the instructions to build it.

Before a new version first opens your library, Polycop keeps a copy of your
transcripts and glossaries, in the folder `Snapshots` beside them, for the last
two versions. A transcript you delete for good, or a glossary, leaves these
copies too. If a version damages your library:

1. Quit Polycop.
2. Move the folders `History` and `Glossaries` somewhere else. Keep them: what you
   added or corrected since the copy is only there.
3. Put a duplicate of the copy's two folders in their place, then open Polycop.
4. To bring back later work, quit, and add to the new folders the files of the old
   ones changed since the copy. In `History` each transcript is a file of its own,
   so one that is damaged can be left out.

On its second launch, Polycop asks with a quiet notice whether to check for a new
version once a day; you can change that in Settings, or choose **Check for
Updates…** in the Polycop menu at any time. When a newer version is out, you can
review the list of changes and update inside the app; it verifies the download
and moves the previous copy to the Trash when it installs on quit.

### If macOS refuses to open it

1. Open System Settings, then Privacy & Security, scroll down and click
   **Open Anyway** next to the message about Polycop
   ([Apple's instructions](https://support.apple.com/102445)).
2. If there is no Open Anyway button, which happens with apps that have no
   developer signature, run this once in Terminal:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Polycop.app
   ```

   It removes the mark macOS puts on downloaded files, for this app only, and
   changes no other setting. Do it only for a copy you checked in install step 2,
   ideally with the attestation.

## Using it

1. Download a model from inside the app. Start with Whisper Large v3 turbo.
2. On the New transcription page, add your recordings, check the settings in
   the inspector beside them (a course glossary if you have one), then Start
   Transcription.
   They are transcribed one after another, with no conversion on your side.
   Recordings added while one runs join the queue with Add to Queue.
3. Listen back and correct the text: click a time, or Option-click a word in a
   transcript timed word by word, to hear it, and use Find
   and Replace for a name the model keeps mishearing. Corrections are saved in
   the library.
4. Export the text in the format you want: plain text, Markdown, Word, or
   subtitles, which keep the model's words and timings. Your corrections go into
   the other three.

## Good to know

* Every model makes mistakes, and now and then one writes a sentence nobody
  said. Listening back is still part of the work.
* A glossary nudges the vocabulary, it promises nothing. Whisper reads at most
  its last 223 tokens, and the app warns when yours is longer. MOSS reads it as
  hotwords. Qwen3-ASR and Voxtral do not use it.
* Recordings can be up to four hours long.
* A model download that is cancelled, cut off or stopped by quitting continues
  where it left off the next time.
* Recordings waiting in the queue stay there when you quit, for the next Start.
* The window opens as you left it: the same transcript, the library and the
  inspector shown or hidden, the same sort order, and the same folders open.
* Pausing keeps the text obtained so far; a few words may be dropped or repeated
  where the work resumes, and those spots are marked. A paused job stops when you
  quit the app. A stopped transcript with no corrections of yours can continue with
  **Resume Transcription**, since resuming writes the text again.
* A transcription under way is saved every minute. After a crash or a dead
  battery, the transcript stops at what was saved, ready to resume or to be
  transcribed again.

## Uninstall

1. Quit Polycop and move `Polycop.app` to the Bin.
2. To remove your transcripts, glossaries and downloaded models as well, delete
   the folder `~/Library/Application Support/Polycop/` (in the Finder, choose
   Go > Go to Folder). Each model takes up to 5.1 GB.

Your recordings and exported files are never stored there, and stay where they
are.

## Build from source

See [CONTRIBUTING.md](CONTRIBUTING.md). The scripts in `Tools/` build ffmpeg and
audio.cpp from pinned, verified sources, and Swift Package Manager checks the
official whisper.cpp framework against its checksum.

## Licence

Polycop is free software under the GNU General Public License version 3 or later
(see [LICENSE](LICENSE)). The components it ships and their licences are listed
in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Model weights carry their own
licence, and their training data is not fully published.
