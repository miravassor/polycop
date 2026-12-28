# Changelog

All notable changes are listed here. Versions follow [Semantic Versioning](https://semver.org).

## Unreleased

### Added

* Update Polycop from inside the app. Check for Updates…, or an optional daily check through a quiet notice, opens the list of changes with Update and Restart; the update is verified before it replaces the app on quit, and the old copy goes to the Trash.
* The font and size of Word exports, in Settings: Helvetica, Arial, Times New Roman, Georgia or Verdana, from 8 to 18 points.
* Automatic, in the Language menu for Whisper and Qwen3-ASR: the model detects the language. Where the language is not known, Remove filler words starts off, since some filler sounds are words in other languages.
* A class recorded as a video, such as a Zoom or Teams recording in MP4 or MOV, shows its picture beside the transcript and plays with the same player and shortcuts. A click on the picture plays or pauses. A video that macOS cannot play, such as WebM or MKV, still plays its sound.
* Play or pause and 5 seconds back or on, in the middle of the picture while the pointer is over it, sized with the picture. They leave a playing video when the pointer rests, with the buttons on its corner.
* Picture in Picture and full screen, from the buttons on the picture's corner or its menu. A double click fills the screen, and Esc leaves it.
* Copy Frame, in the video's menu, copies the picture on screen, to paste a slide into notes.
* Select text across paragraphs, by dragging from one into the next ones or with a Shift-click, and copy it, with Command-C or the menu of a right-click on it, its paragraphs apart by a blank line. While it is selected, typing changes nothing; a click, an arrow key, Esc or a step of Find ends the selection. Select All (Command-A) selects the paragraph, then the whole transcript.
* The window opens as you left it: the same transcript, the library and the inspector shown or hidden, and the same folders open.
* Folders in the sidebar stay sorted by name, nested up to two levels for courses and subfolders, and take Finder colours; closed folders show indicators for the marks and tags inside them. Pinned, Unfiled, Folders and Recently Deleted sections each fold and stay as you left them. Transcripts can be pinned to Pinned while keeping their folder, marked with Done, To Do, Urgent, Exam, colour dots or existing custom tags from the shortcut menu, the selection bar or the File menu (Shift-Command-P, D, T, U, E), with new custom tags created from the shortcut menu or selection bar, and narrowed with the sidebar search field or Filter By in the sidebar's toolbar menu, shortcut menu and the View menu.
* Sort By in the sidebar's toolbar menu, shortcut menu and the View menu orders transcripts across Pinned, every folder and Unfiled by date added, newest or oldest first, or by name. The sort order stays as you left it.
* An inspector beside the transcript holds the video, the export settings and the transcription details. Each section folds by its title, and stays as you left it. Control-Command-I shows and hides it, and Control-Command-S the library.
* A transcript that cannot be opened, because it needs a newer Polycop or its file is damaged, stays in the library with a warning beside its name, and nothing can change it. Its page says what to do. So opening your library with an earlier version no longer risks what a later one stored, from this version on.
* Pause Transcription and Stop Transcription in the File menu, and Replay Passage and Stop in the Playback menu. Replay Passage replays the paragraph being heard, or once paused the one you work in; Stop keeps the playhead where it was, and Play starts there again.
* More languages to transcribe: Arabic, Chinese, Dutch, German, Hindi, Italian, Japanese, Korean, Portuguese, Russian and Spanish. Remove filler words stays with French and English, since "um" is a word in German and Portuguese.
* Before a new version first opens your library, Polycop keeps a copy of your transcripts and glossaries, for the last two versions, so a version that damages them can be undone. A transcript you delete for good, or a glossary, leaves these copies too. The README says how to restore one.
* A transcript stopped part way, even by quitting or a crash, can continue from where it stopped with Resume Transcription, rather than starting over with Retry.
* A transcription under way is saved every minute, so a crash or a dead battery no longer loses all of it: the transcript stops at what was saved.
* A warning about a transcript's text can be dismissed, alone or with the others, and stays dismissed for that transcript until new text is written. The inspector lists every warning under Warnings and brings a dismissed one back.
* A folder dropped on New Transcription, or chosen with Choose Recordings, adds the audio and video it holds, in the folders inside it too, in the order the Finder shows them.
* Show Recording in Finder, in the transcript's Transcript Actions menu on the toolbar, selects the recording in a Finder window.

### Changed

* Writing Tools are off in a transcript's paragraphs for now.
* New Transcription no longer shows a Language row for MOSS and Voxtral, which detect the language themselves, and a recording waiting its turn no longer names a language its model ignores.
* Warnings and failures are centred, closer to their icon, and take less room. On a transcript each sits in a capsule above the text, and several warnings gather into one capsule that opens their list, so the text stays in place.
* Export… asks where to save in a panel attached to the window, rather than one that floats on its own and holds up the whole app.
* Locate Recording… now opens attached to the transcript's window, like the rest of the app's file choosers, and reports any error on that transcript.
* A failure has the same red symbol wherever it shows, in the library too.
* A paragraph's flag lines up under its time, with the mark of a resumed transcription beside it.
* The times a warning offers to listen from wrap rather than scroll sideways. Above the text, a long list stops at "and N more", which opens all of them.
* A failed download, import or deletion of a model says which model or file it was about. It shows in the list of models while that is open, and goes when it closes.
* The player floats at the foot of the text. Its timeline runs across it, a thin line with a narrow playhead, so a long lecture has room on it; under it are the time played, Return to Playback, previous and next paragraph, 5 seconds back and on, the speed and the time left. The paragraphs are faint marks on the timeline, which grow around the pointer, where a small bead glides; the paragraph under it is highlighted in the text, on top of the one playing if it is the same. Return to Playback is a button of the player, lit once you scroll away from what plays. The paragraph playing no longer has a mark of its own on the timeline, where the playhead is. Find opens at the top.
* Previous Paragraph, in the player, the Playback menu and with Option-Command-Up Arrow, first goes back to the start of the paragraph playing, and to the one before in its first seconds, as the previous button of a music player does. Next Paragraph does nothing in the last paragraph, nor Previous Paragraph before the first, rather than going the other way.
* Next and previous track, from the keyboard's fast forward and rewind keys or from headphones, play the next or previous paragraph of the transcript shown. Held, or with no paragraph to go to, they skip 5 seconds as before.
* New Transcription has the recordings in the middle and their settings in the inspector, where a model not downloaded yet can be downloaded.
* Models, Glossaries and Find Terms in Documents, formerly Terms from Documents, are laid out like the rest of the app. Find Terms starts as soon as documents are chosen.
* Import Transcript and Recording matches the app's other sheets, with plain guidance under the rows, and greys out unsupported transcript files in the picker.
* A transcript being transcribed shows its progress above its text, with Pause, Resume and Stop. A transcript with no text yet says why and offers the button that moves it on.
* Recordings added while another is transcribed no longer wait for the whole queue: Add to Queue puts them behind the one running.
* Follow, in the toolbar's Text menu and the Playback menu, offers Off, Page, or Page and Cursor, and Page is on from the start. With Page and Cursor, clicking or typing in the text no longer stops the page from following, and the paragraph the cursor moves into is outlined as the one you work in. It needs a transcript with word timings. Once you scroll away, Return to Playback (⌥⌘L), in the player and in the Playback menu, brings the paragraph playing to the top.
* Export… (⌘S) makes a new file each time and always asks where. The format and its options are set in the inspector, and a new transcript starts from the format chosen last. Subtitles (SRT) is a format of its own, for a model that times its sentences, rather than a file beside the text.
* The page's tools are in the toolbar, in one group with no title beside them, so they fit above the text of a split screen window. The window is named after the open transcript in the Window menu.
* The text keeps a reading width of about 75 characters a line, so a wide window adds margins.
* Section headers in the Keyboard Shortcuts window and the Glossaries sheet are in title case, as macOS 26 writes them.
* The app icon is a layered Liquid Glass icon, with default, dark, clear and tinted appearances on macOS 26 and later.
* Playback steps back 1 second when it resumes after a pause, rather than 1.5, enough to hear the last words again. A step back chosen in Settings stays as it was.
* Stop sent by the Mac's media controls keeps the playhead where it was, as Stop in the Playback menu does, and Play starts there again.
* The widths of the library and the inspector, whether the library shows, and Compare are remembered across launches. Narrowing a window into split screen folds the inspector first and then the library to keep the page readable, and brings them back when the window widens.
* The library and the inspector each keep the width you drag them to. They start at the same width, the library wider than before, so the text sits centred between them.
* At half a laptop screen the library can still be opened, narrower, beside the text. The inspector stays folded there.
* The library and the inspector appear and fold at once, without sliding.
* Dragging the inspector's edge no longer shuts it, and the library dragged shut opens again: their buttons, or Control-Command-I and Control-Command-S, hide them.
* Renamed: Import Transcript and Audio is now Import Transcript and Recording, Leave out hesitations is now Remove filler words, and "Word following" is now "Word timings".
* Correcting a long transcript, and clicking from one paragraph to another, are faster.

### Removed

* Update Export and "needs updating". Corrections are saved in the library, so an export is a copy made when you need one.
* The Follow playback checkbox and the cursor setting in Settings, replaced by Follow in the Text and Playback menus.
* The export options popover, replaced by the inspector's Export section.
* "Always stored on this Mac" at the foot of the sidebar.

### Fixed

* Exporting an imported or automatically detected transcript with Remove filler words on keeps words such as "um" and "hum" when the transcript does not read as French or English.
* Remove filler words keeps a sound with a capital after its first letter, such as "HMM" or the unit "mH".
* Command-F and Command-Option-F open Find on a transcript, and Command-plus and Command-minus change the size of its text. They are now in the Edit menu, under Find, and in the View menu.
* While a sheet or an alert is open, the menu commands of the window behind wait for it to close: Command-F, Command-N or Command-S no longer act on the page under it.
* The play symbol over a video sits optically centred inside its circle.
* Leaving a video's transcript while its picture is still loading no longer leaves that video in the player of the next transcript, where Space played it.
* Selecting text in a paragraph no longer leaves the selection made in another one showing, and text dropped in a paragraph takes the cursor there.
* Selecting text by dragging until the page scrolls its paragraph far out of sight no longer leaves a grey selection there, nor loses the selection and the cursor when you drag back to it.
* Dragging to select text above the top of the text or onto the player now scrolls the page for as long as you hold, where it stopped after about a screen.
* Hiding the library no longer puts the cursor in the text, where the next Space typed instead of playing.
* A transcript's text no longer opens or shifts a little too high, with the first time out of view, when the window or the scroll bar changes its width, unless the cursor is in a paragraph that has to stay in view.
* Pasting too much text into Find Terms no longer freezes the window: the text is refused as it arrives, and Find Terms says why.
* Find Terms now fits inside a half-screen window without running past its bottom edge.
* Pasting a long text into a short paragraph no longer stalls the transcript.
* Find Terms leaves out common English words and slide headings such as "The", "This", "However", "Lecture" and "Slide", as it already did in French.
* Deleting a course keeps it, and says why, when its remembered corrections cannot go to the Trash, rather than leaving them to the next course given its name.
* The Glossaries window closes even when a glossary cannot be saved: the text is kept, and Retry Saving in the library writes it.
* A glossary whose file cannot be read, such as one grown too large in another application, is named in the Glossaries window rather than missing from the list without a word.
* A failed import shows why in the import window only, no longer on the New Transcription page behind it as well.
* A Finder alias or a link to a recording now adds the recording, which then transcribes. A file that cannot be read, chosen with recordings, is no longer left out without a word: New Transcription names each one and says why.
* A transcript dragged from the library and dropped on the text, or into another app, no longer types its identifier there.
* The Models sheet fits inside a half-screen window with margin above and below.
* A course correction no longer matches inside words containing extended Unicode letters or digits, such as mathematical italic letters.
* A transcript resumed twice from the same point, with no new text in between, lists that point once under "Resumed part way" rather than twice, as it now does a point an earlier version stored twice.
* With a recording that needs a decoded copy, such as Ogg or WMA, a point chosen on the timeline while the copy is made stays under the playhead, with its time, rather than going back to where you left the transcript until the recording opens. Previous and Next Paragraph and the 5 second skips move from that point meanwhile, in the player as in the Playback menu, and leaving the transcript keeps it as where you left off.
* A recording that needs a decoded copy, such as Ogg or WMA, no longer waits to open while another recording is prepared to be transcribed, or to have its repeats transcribed again.
* A glossary changed in another application while the Glossaries window shows it is no longer replaced by what the window had read: typing there shows the file as it is now, and says why.
* Undo in the Glossaries window, after choosing another course, no longer acts on that course's terms.
* The last keys of a fast burst in the Glossaries window are saved at once, rather than with the next key or Done.
* Undo and redo in the Glossaries window and in Find Terms in Documents now count: what was undone is no longer saved in the glossary or added to it.
* Retry starts the new transcript at its beginning, for reading and for playback, rather than where the previous attempt was left.
* Polycop reads recordings with ffmpeg 9.0.3, which brings its fixes for damaged and unusual audio and video files.
* With the cursor following playback, it no longer leaves a paragraph in the middle of your typing, where the rest of your words landed in another paragraph.
* A button pressed with VoiceOver or Voice Control just after typing acts on the text with what you typed. It could leave the last words out of a copy or an export, drop them, or take back a Replace All in that paragraph.
* Replace and Replace All, clicked just after typing, replace in the text as typed, rather than at places found before the last words.
* Typing that never pauses is saved too, every 10 seconds or so. Before, none of it reached the disk until you stopped, so a crash lost it all.
* Undo (Command-Z) in a transcript's text takes back the last correction wherever it was made: typing, Replace All, Revert to Original, or text dragged to another paragraph, which it puts back in one step. Before, it knew only the typing of the paragraph you were in. Redo (Shift-Command-Z) makes the correction again.
* Undo Last Correction steps through the same corrections, so Redo in the text brings back what it took. Before, text typed after a Replace All was lost for good once you had stepped back past it.
* An undo or a redo shows where the text changed, scrolling there when it is out of sight, and puts the cursor there if you were in the text. After Escape, or with the paragraph you were editing scrolled away, Command-Z still works.
* After Revert to Original with an accent waiting for its letter, the letter typed next goes where the accent was, rather than one character further.
* An accent waiting for its letter stays when your typing is handed over or playback moves on. Before, it could disappear, and the letter typed next came without it.

## 0.4.0 (2026-10-03)

This release makes the library safer to keep and the text easier to finish:
Word export, Export As…, renaming, Recently Deleted, a cursor that can follow
playback, pauses on sleep and departed headphones, and many fixes for
downloads, Voxtral, MOSS and course corrections. Your library from 0.3.2 opens
as it is, and 0.3.2 can still open what this version writes.

### Added

* Recently Deleted: a transcript removed from the library waits at the bottom of the sidebar for 30 days, with its corrections, as in Notes and Voice Memos. Recover puts it back in its folder; Delete Immediately removes it for good. A recording still waiting, with no text yet, is simply removed.
* Export to Word: a fourth text layout in Export options writes a .docx with the title as a heading and each paragraph after its time in bold, ready to open in Word, Pages or Google Docs. A transcript exported this way still opens in earlier versions of Polycop.
* Export As… once a transcript has been exported, beside Update Export, and a Format menu in the save panel, so an unchanged transcript can be exported again as another copy or in another format. The latest export is the one Update Export writes to.
* Each release also carries its debugging symbols (`Polycop-X.Y.Z.dSYM.zip`), so a crash report sent by a user can be read back to the line of code. Published releases can no longer be changed afterwards.
* Play From Cursor (⌥⌘P), in a new Playback menu, plays from the word at the text cursor: Option-click without the mouse.
* The text cursor can follow playback: after a correction, it moves with the word being heard, so the next one is typed where the audio is. Off by default, in Settings; a click keeps the cursor where you put it until you type.
* Playback pauses by itself when the Mac goes to sleep, and when the headphones or AirPods it plays through disconnect, so a lecture never moves to the speakers. Plugging headphones in, or choosing another output, keeps playing there, as in Music. Resuming works as usual. This holds while a recording is still being prepared for playback: it opens paused.
* Each release's disk image and zip are attested by GitHub: `gh attestation verify Polycop-X.Y.Z.dmg --repo miravassor/polycop --signer-workflow miravassor/polycop/.github/workflows/release.yml` names the commit and the workflow run that built the file. The build can no longer write to the repository; only the step that drafts the release can.
* A model download or import is refused up front when the disk lacks room for it plus 1 GB of margin, with a message saying how much is needed and how much is free, instead of failing after gigabytes.
* A transcript says where it has no text for a minute or more, with each stretch's times to listen from: a long pause, or speech the model missed.
* Rename Transcript…, in a transcript's menu in the library, changes the name the library shows. The recording keeps its file name, and the text, corrections, exports and folder stay as they were; giving it the recording's name back follows the recording again. New exports take the new name; files already exported keep theirs, and Update Export still writes to them. A Markdown or Word export, which starts with the name, then shows Update Export, and a copy or retry of "Séance 3.2" is named "Séance 3.2 (2)".

### Changed

* Repairing the repeats of a transcript made without Skip silences now says how much of the recording its silence removal left out, as Skip silences does, since some of it may have been speech.
* A Whisper transcription that runs out of memory part way says so and suggests quitting and reopening Polycop or choosing a smaller model, rather than a code; the model is opened afresh for the next one instead of being reused in a broken state.
* A glossary line longer than 100 characters, such as a pasted paragraph or a row of symbols, is left out of the prompt: it is not a term, and it could hold the model for minutes before a transcription starts.
* The update check asks GitHub for the repository by number, so it keeps working if the project is renamed or moves, and a name given up can never be used to offer a fake update. A check GitHub refuses, as can happen on a busy campus network, is tried again an hour later. A version with a suffix such as "-rc1" counts as older than the same version without one. The question about checking automatically no longer answers to Return, which could be pressed while typing.
* Quitting saves what was just typed before stopping a transcription, and the start-up cleanup of the model folder removes only files Polycop wrote there.
* Whisper large-v3-turbo and its Q8_0 version are listed under the MIT licence, as on their model card.
* Polycop opens a large library about three times faster: transcripts are read on every core at once. 200 three-hour lectures timed word by word took 10.5 seconds to read, now 3.1.
* Corrections are saved without holding up the window: each transcript is written in the background, in order. On a three-hour lecture timed word by word, every correction used to stop the window for about 50 milliseconds.
* Model downloads and the update check send only the app's name, rather than your macOS version and languages, and downloads keep no cookie between them. The download progress redraws once per percent instead of at every network packet, and a download interrupted while it was being checked no longer leaves gigabytes in the system's temporary folder.
* The disk image now holds a READ-ME naming the commit it was built from, how to check its origin, and where the complete source is. The About window says the app is free software and where its source and licences are.
* Released builds keep macOS's hardened runtime, so another program can no longer slip code into Polycop through environment variables and read the folders you let it open. Only library validation, which needs a developer signature, is lifted.
* Warnings and failures keep their colour on the icon and draw their text in the normal text colour, which reads better than orange or red on a light window. In Compare original, added words are underlined in green rather than written in green.
* Each engine's features, in the model list and under the chosen model, say whether it follows words: Whisper does, and Qwen3-ASR when its aligner is installed and fits in memory; MOSS and Voxtral do not. A tooltip says what word following allows.
* Export Text (⌘S) and Export Text As… (⇧⌘S) are in the File menu. ⌘S updates the export, or asks where to put the first one, and works right after typing, when the button could still show the export as up to date.
* New Transcription spaces its sections as the other pages do, the engine cards in the model list have the border of every other card, and the glossary and term editors have rounded corners like the other controls.
* Quitting keeps the recordings that were only waiting in the queue: after a relaunch they wait for Start again instead of showing as stopped, and quitting asks first only when something is in progress. The recording being transcribed still stops, as its progress cannot be resumed.
* Opening Polycop while it is already open brings the open copy forward instead of starting a second one. Two copies each wrote what they had read at launch, so one could write over the other's corrections. This includes a copy of 0.3.2 or earlier left open while this version starts; the other way round cannot be caught, so quit the older version before opening this one.

### Fixed

* Jumping by clicking a paragraph's time, the timeline or a word no longer shows the old position for a moment: the highlighted word and the timeline mark go straight to the new place.
* Settings are remembered across launches: the model, the language, the course glossary and Skip silences on New Transcription, the playback speed, and Keep the Mac awake. A model or glossary removed since falls back to the default.
* A glossary or transcript saved as "UTF-8 with BOM", as Excel and older Notepad write them, no longer starts with an invisible character on macOS versions that keep it, which made the first term never match.
* Playing a recording that needs a decoded copy, such as Ogg, WebM, Matroska or WMA, no longer holds the whole recording in memory while the copy is made (about 230 MB per hour), and coming back to its transcript plays the copy already made instead of decoding the recording again. The copy is deleted at quit.
* With a recording that needs a decoded copy, such as Ogg or WMA, a second click on a timestamp while the copy is being made no longer starts the decoding over; playback opens where the last click asked. After a recording failed to play, for example on a disconnected disk, clicking again reopens it instead of silently seeking the failed player.
* Cancelling a model download, or quitting during one, keeps what was downloaded: the next Download continues from there instead of starting the gigabytes over. A download that cannot continue, because the server's link expired or the app now pins a different file, starts over once on its own instead of failing.
* A download interrupted under 0.3.2 or earlier continues after the update instead of starting over: its resume data, named the old way, is no longer swept away at launch. A resumed download that fails for any reason other than a stop or a new interruption starts over once, as one refused by the server already did.
* Cancelling or quitting while a finished download is being checked keeps the file: the next Download checks it again instead of fetching the gigabytes once more. Quitting during a download says it will continue.
* Correcting a search result no longer makes the page scroll to the next one while you type. The next result waits where the corrected one was, and Next shows it.
* Replace moves on to the next result even when the replacement still matches the search, as "Freud" does "freud"; it used to stay on the word it had just replaced.
* Find, Replace All and course corrections read a curly apostrophe and a straight one as the same, so "l'inconscient" also finds "l’inconscient".
* A course correction no longer doubles words already corrected with the other apostrophe or at the start of a sentence: "L’homme social" stays as it is under a correction from "l'homme" to "l'homme social".
* A course's corrections file that cannot be read is reported, left as it is and read again later, instead of silently applying no corrections until Polycop restarts.
* Going back to a glossary's saved text after a save failed no longer lets Retry Saving, or quitting, write the failed text back.
* Typing in a transcript keeps what is typed, whatever the system's text input settings: apostrophes no longer turn curly, double hyphens no longer become dashes, and spelling correction no longer rewrites names. A curly apostrophe hid the word from Find, Replace All and course corrections.
* Pausing after a dead key, before its letter, no longer saves the accent alone as a correction.
* A glossary edited in another application while the Glossary sheet is open is no longer written back to what the sheet read when it opened. Choosing a course reads its file again, and only what is typed in the sheet is saved.
* A transcript with course corrections that shows a hidden lines or repeats notice checks the corrections over its text once per update instead of up to six times, which slowed typing in long lectures.
* With Leave out hesitations, a paragraph that was only "Euh." is left out of the export instead of leaving a time with a lone full stop, and a hesitation said as a sentence of its own takes its full stop with it.
* Subtitles no longer contain empty captions for segments without text.
* A Markdown export escapes the characters Markdown would read as formatting, so "2*3*4" no longer shows the 3 in italics and a line typed as "# Freud" or "1. Le moi" no longer becomes a heading or a list.
* Terms from Documents finds names written with Œ, œ or Ÿ, names joined to an elided word ("d’Œdipe", "l’Allemagne"), and names whose accents a PDF stored apart from their letters.
* Terms from Documents ends in moments on a long document with thousands of names, and stops working when its sheet is closed.
* VoiceOver names a paragraph's review flag with the paragraph's number and says whether it is set, and reads the playing speed. Your text and Compare original are one segmented control, which says which view is chosen.
* Jumping to a paragraph or along the timeline while playing no longer shows the old position again for a moment before the new one.
* Voxtral transcripts get a timestamp every 30 seconds, as they should, rather than one every five minutes, and keep the last words before each five-minute cut.
* Voxtral no longer loses whole minutes of a lecture when it stops writing in the middle of a five-minute stretch: after five seconds without text the stream starts again and reads the silent part once more.
* Pausing, stopping or quitting a MOSS or Voxtral transcription keeps what it had finished of the current five-minute stretch, so a pause resumes after it instead of reading minutes again, and a stop keeps them.
* A MOSS window that repeats itself until its token limit no longer ends the whole transcription: that window keeps what it had written, and the rest of the recording is transcribed, and the rest of that window is read once more from its last finished passage.
* Stopping or quitting while a Whisper transcription is about to start takes effect at once, and its progress no longer goes past 100%.
* A recording in a folder the app cannot read is reported as unreadable, with the reason, rather than as moved.
* Transcribing the repeats again waits while a revert can still be undone, instead of losing the corrected text, and a transcript stopped part way stays marked as stopped once repaired.
* Undoing a revert brings back the corrections remembered for the course along with the text, so repairing the repeats and putting credits back stay possible.
* A transcript where a speaker starts before the one they follow, as MOSS can write when voices overlap, opens again after a relaunch instead of being reported as a file that could not be read.
* A transcript whose saved playback position is out of range, as a damaged file can hold, opens without it instead of closing Polycop when its page shows the player. When several library files cannot be read, the warning counts them in the plural.
* A retry waiting for a model you deleted keeps the settings of the transcript it repeats when you press Start, instead of taking those on the New Transcription page, also after quitting and reopening Polycop.
* A second transcript of a numbered lecture keeps its number: retrying or duplicating "Cours 12.m4a" now gives "Cours 12 (2).m4a" rather than "Cours 2.m4a", another lecture's name.
* Subtitles and timestamped text saved in Windows Latin, as older subtitle tools do, are imported instead of being refused as an unsupported format.
* Playback you pause just after it starts, as typing does, stays paused: the player no longer takes a late report from the audio system as a request to play again.
* A transcript whose recording is on a disk that is not connected no longer mounts that disk while the page draws, which could wait on the network or ask for a password while you type. The recording shows as unavailable until you connect the disk.
* The automatic update check keeps to once a day: a check that fails waits a day like one that works, instead of asking GitHub again at every launch, and a copy left open for days checks when it comes forward. Only a release page on GitHub is ever opened from the answer.
* An export never replaces a file the save panel did not ask about: naming it "cours.text" no longer writes over a "cours.txt" already in that folder.
* While the list of folders cannot be read, transcripts stay in their folders: moving them is refused until the list is repaired, rather than taking them out of folders the app can no longer name.

## 0.3.2 (2026-09-27)

### Added

* Playback that typing paused resumes on its own once you stop typing, two seconds later by default, stepping back as any resume does. Settings offers other delays, or never.
* A transcript opens where you left it, when you come back to it or reopen the app: at the paragraph you were reading, with playback ready to resume where it stopped.

### Fixed

* The word being heard stays highlighted in a paragraph where you deleted or rewrote words: a short word such as "de" could send the highlight astray for the rest of the paragraph.
* Option-click plays from anywhere in an edited paragraph, including text you rewrote, from a time between the words still found around the click, and right after typing.
* In a passage you rewrote, the highlight moves through your words while the original ones are heard, and while a passage you deleted is heard no word is lit, rather than the word before it staying lit as if playback were stuck.

## 0.3.1 (2026-09-26)

### Added

* Space plays and pauses when no text is being edited, as in any player, and Esc leaves the text. Shift Command Space still works while typing.

### Fixed

* Pausing, resuming, jumping and stopping no longer click: the audio fades out and back in over a few hundredths of a second.
* Typing in a long transcript no longer lags: a key redraws only the text being typed, the transcript takes it after a short pause or before anything reads it, and it is written to disk after a pause of a second, when you leave the transcript, or when you quit.

## 0.3.0 (2026-09-26)

Polycop now grows as a transcription and editing suite: this release is mostly
about working on the text once it is written.

### Added

* Find and replace in a transcript, with Replace All (Option Command F). A replacement is one correction to undo, and it matches every spelling that differs only in case or accents.
* Playback steps back 1.5 seconds when it resumes after a pause, and pauses when you start typing a correction. Both can be changed in Settings.
* Option Command Down and Up play the next and previous paragraph, counted from the one playing.
* Text export with or without timestamps, or as Markdown, and an option to leave out hesitations such as "euh" or "hum". Words that can carry meaning stay.
* Word timings for new Whisper transcripts, and for Qwen3-ASR with the aligner: Option-click a word to play from it, and the word being played is highlighted. Words Whisper was unsure of are underlined, which can be turned off. Earlier transcripts have no word timings.
* Replace All can remember a correction for the course, applied to whole words in its next transcripts as your own corrections. The glossary editor lists them, and each can be forgotten.
* A transcript exported as a Word document with timestamps, as recorder apps write it, can be imported with its recording.
* Follow playback steps aside when you scroll, search or click in the text, and Return to playback takes you back. The timeline marks the paragraph being played.

### Changed

* Polycop can run as two copies at once. Each keeps the edits it made last, and a copy leaves the other's downloads and playback files alone.
* Cards and header buttons share one size and one shape across the app.
* Importing a transcript made elsewhere has its own card on the New transcription page, and the page uses two columns in a wide window.
* Changing the text layout or the subtitles after an export asks where to export again, instead of offering an update that could not be written.

### Fixed

* The system controls can only set the playback speeds the app offers.

## 0.2.1 (2026-09-26)

### Added

* The keyboard media keys, Control Center and headphone buttons control playback: play and pause, five seconds back or forward, a chosen position and the playback speed.
* Releases include a disk image: open it and drag Polycop to Applications.

### Changed

* Whisper Large v3 turbo is the recommended model. The app starts on an installed model when the recommended one is not, and model descriptions state features and speed only.

## 0.2.0 (2026-09-25)

### Added

* MOSS-Transcribe-Diarize, which labels speaker turns, and Voxtral Realtime, both run by audio.cpp.
* Optional Qwen3 Forced Aligner: Qwen3-ASR transcripts get sentence timings and subtitles.
* Import of an existing timestamped transcript (TXT, SRT, VTT, Whisper or audio.cpp JSON) with its recording, to correct it while listening.
* Search in a transcript, review flags on passages, and a window listing the keyboard shortcuts.
* Glossaries are passed to MOSS as hotwords.
* Check for Updates… in the Polycop menu, and an optional daily check, asked once on the second launch.

### Changed

* Repeated words from an engine loop are shortened to one occurrence, as the official Qwen3-ASR toolkit does, instead of hiding the passage. The original stays available.
* MOSS and Voxtral read the recording in 5 minute windows cut at the quietest point; Voxtral is streamed.
* A stopped or failed transcription keeps the text decoded so far.
* Release archives include the corresponding sources of every bundled component and the licence texts.

### Fixed

* A model download could not resume after its partial data became unusable.
* A waiting recording showed an unrelated model download as its own.
* The sidebar did not show the progress of a repeat repair.
* System menus appeared in French, because French was the development language.

## 0.1.1

First public test version: Whisper and Qwen3-ASR transcription, glossaries, correction while listening, and export to text and SRT.
