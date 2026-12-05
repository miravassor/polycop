// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Polycop

private let clip = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .appending(path: "Fixtures/clip-fr.wav")

/// Settings kept in memory for one test: a set value would leave a preferences
/// file behind, and a registered one is shared by every test running at once.
private typealias Settings = MemoryDefaults

/// Opens the synthetic clip and waits until its duration is known.
@MainActor
private func open(_ player: Player) async throws {
    player.play(clip, from: 0)
    for _ in 0..<100 where !(player.isOpen && player.duration > 0) {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(player.isOpen && player.duration > 3)
    // Heard by nobody: the suite runs beside people at work.
    #expect(player.isSilent)
}

/// A recording AVFoundation cannot play is decoded into a copy first. A click
/// meanwhile moves where it opens, rather than starting the decoding over, and
/// the player shows that point at once, as it does for a recording open.
@MainActor
@Test func aSecondClickWhilePreparingMovesTheStart() async throws {
    let ogg = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/formats/clip.ogg")
    let copies = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let player = Player(defaults: Settings(), copies: copies)
    defer {
        player.stop()
        try? FileManager.default.removeItem(at: copies)
    }

    #expect(player.playhead == nil)
    player.play(ogg, from: 1)
    try #require(player.isPreparing)
    #expect(player.playhead == 1)
    player.play(ogg, from: 2)
    #expect(player.isPreparing)
    #expect(player.playhead == 2)

    for _ in 0..<100 where !(player.isOpen && player.duration > 0) {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(player.isOpen)
    // Opened at the second time, then playing: on a busy machine it may
    // already have moved on by the time this reads it.
    #expect(player.position >= 2)
}

/// Sleep or headphones going away while a copy is being decoded pause what
/// was asked: the recording opens where it was asked, without playing.
@MainActor
@Test func anInterruptionWhilePreparingOpensPaused() async throws {
    let ogg = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/formats/clip.ogg")
    let copies = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let player = Player(defaults: Settings(), copies: copies)
    defer {
        player.stop()
        try? FileManager.default.removeItem(at: copies)
    }

    player.play(ogg, from: 1)
    try #require(player.isPreparing)
    player.pause()

    for _ in 0..<100 where !player.isOpen {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(player.isOpen)
    #expect(!player.isPlaying)
    #expect(player.position == 1)

    player.play(ogg, from: 1)
    #expect(player.isPlaying)
}

/// Leaving a transcript stops playback. Coming back plays the copy already
/// decoded rather than decoding the whole recording again.
@MainActor
@Test func aDecodedCopyIsKeptForTheNextPlayback() async throws {
    let mkv = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/formats/clip.mkv")
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let player = Player(defaults: Settings(), copies: folder)
    defer {
        player.discardCopy()
        try? FileManager.default.removeItem(at: folder)
    }

    var copies: [Player.KeptCopy] = []
    for _ in 0..<2 {
        player.play(mkv, from: 0)
        for _ in 0..<100 where !(player.isOpen && player.duration > 0) {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(player.isOpen)
        player.stop()
        copies.append(try #require(player.keptCopy))
    }
    let kept = copies[0]
    #expect(copies[1] == kept)
    #expect(FileManager.default.fileExists(atPath: kept.file.path(percentEncoded: false)))
    #expect(kept.recording == mkv)

    player.discardCopy()
    #expect(!FileManager.default.fileExists(atPath: kept.file.path(percentEncoded: false)))
}

/// After a jump, the position shown never goes back to where playback was
/// while the audio is still moving to the new place: the word highlight and
/// the timeline went back for a moment before reaching it.
@MainActor
@Test func aJumpNeverShowsTheOldPositionAgain() async throws {
    let player = Player(defaults: Settings())
    defer { player.stop() }
    try await open(player)
    try await Task.sleep(for: .milliseconds(300))

    for target in [2.5, 0.5, 3.0] {
        player.seek(to: target)
        var lowest = player.position
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(10))
            lowest = min(lowest, player.position)
        }
        #expect(lowest >= target)
    }
}

@MainActor
@Test func resumingStepsBackSoTheSentenceIsHeardAgain() async throws {
    let settings = Settings()
    let player = Player(defaults: settings)
    defer { player.stop() }
    try await open(player)

    player.seek(to: 3)
    player.toggle()
    player.toggle()
    #expect(player.isPlaying)
    #expect(player.position == 3 - Player.defaultResumeRewind)

    // Moved while paused: playback resumes exactly where the user chose.
    player.toggle()
    player.seek(to: 3)
    player.toggle()
    #expect(player.position == 3)

    player.seek(to: 3)
    player.toggle()
    settings.set(0.0, forKey: Player.resumeRewindKey)
    player.toggle()
    #expect(player.position == 3)
}

@MainActor
@Test func typingPausesPlaybackUnlessTheSettingIsOff() async throws {
    let settings = Settings()
    let player = Player(defaults: settings)
    defer { player.stop() }
    try await open(player)
    #expect(player.isPlaying)

    player.pauseForTyping()
    #expect(!player.isPlaying)

    player.toggle()
    settings.set(false, forKey: Player.pausesWhileTypingKey)
    player.pauseForTyping()
    #expect(player.isPlaying)
}

/// Playback that typing paused resumes once typing stops. Playback the user
/// paused, a command given meanwhile, or a delay set to never keeps it paused.
@MainActor
@Test func playbackResumesOnceTypingStops() async throws {
    let settings = Settings()
    settings.set(0.2, forKey: Player.resumeAfterTypingKey)
    let player = Player(defaults: settings)
    defer { player.stop() }
    try await open(player)

    player.pauseForTyping()
    #expect(!player.isPlaying)
    for _ in 0..<100 where !player.isPlaying {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(player.isPlaying)

    // What must not happen is waited for over twice the delay.
    player.toggle()
    player.pauseForTyping()
    try await Task.sleep(for: .milliseconds(500))
    #expect(!player.isPlaying)

    player.toggle()
    player.pauseForTyping()
    player.seek(to: 1)
    player.pauseForTyping()
    try await Task.sleep(for: .milliseconds(500))
    #expect(!player.isPlaying)

    player.toggle()
    player.pauseForTyping()
    player.pause()
    try await Task.sleep(for: .milliseconds(500))
    #expect(!player.isPlaying)

    settings.set(0.0, forKey: Player.resumeAfterTypingKey)
    player.toggle()
    player.pauseForTyping()
    try await Task.sleep(for: .milliseconds(500))
    #expect(!player.isPlaying)
}

/// Sleep and a departed output pause playback. Each test posts on a center of
/// its own and leaves the real audio devices alone, so tests running at once
/// never pause one another's players.
@MainActor
struct InterruptionTests {
    /// It also keeps paused what typing was about to resume, so playback never
    /// comes back by itself after the Mac woke or the headphones left.
    @Test func anInterruptionPausesPlaybackAndCancelsAResumeAfterTyping() async throws {
        let settings = Settings()
        settings.set(0.2, forKey: Player.resumeAfterTypingKey)
        let player = Player(defaults: settings)
        let interruptions = PlaybackInterruptions(
            player: player, center: NotificationCenter(), watchesOutput: false)
        defer { player.stop() }
        try await open(player)
        #expect(player.isPlaying)

        interruptions.interrupt()
        #expect(!player.isPlaying)

        // Resuming works as any resume.
        player.toggle()
        #expect(player.isPlaying)

        player.pauseForTyping()
        interruptions.interrupt()
        try await Task.sleep(for: .milliseconds(500))
        #expect(!player.isPlaying)
    }

    @Test func theMacGoingToSleepPausesPlayback() async throws {
        let center = NotificationCenter()
        let player = Player(defaults: Settings())
        var interruptions: PlaybackInterruptions? = PlaybackInterruptions(
            player: player, center: center, watchesOutput: false)
        defer { player.stop() }
        try await open(player)
        try #require(player.isPlaying)

        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        for _ in 0..<100 where player.isPlaying {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!player.isPlaying)

        // Once the observer is gone, sleep no longer touches the player.
        withExtendedLifetime(interruptions) {}
        interruptions = nil
        player.toggle()
        try #require(player.isPlaying)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.isPlaying)
    }

    /// As Music does: headphones that leave pause playback; headphones plugged
    /// in, or another output chosen, take it over.
    @Test func onlyAnOutputThatWentAwayPauses() {
        #expect(PlaybackInterruptions.wentAway(7, devices: [1, 2]))
        #expect(!PlaybackInterruptions.wentAway(7, devices: [1, 7, 9]))
        #expect(!PlaybackInterruptions.wentAway(nil, devices: [1]))
    }
}

/// A video's page opens its recording paused where the reader left it, so its
/// picture shows; playing the same recording then goes on from the player
/// already open, and preparing again changes nothing.
@MainActor
@Test func aVideoOpensPausedWhereTheReaderLeftIt() async throws {
    let video = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/formats/clip-video.mp4")
    let player = Player(defaults: Settings())
    defer { player.stop() }

    player.prepare(video, at: 1)
    for _ in 0..<100 where !(player.isOpen && player.duration > 0) {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(player.isOpen)
    #expect(!player.isPlaying)
    #expect(player.position == 1)

    player.prepare(video, at: 0)
    #expect(player.position == 1)
}

/// Only a picture AVFoundation draws counts: sound alone has none, and a
/// Matroska video plays from a copy with the sound only.
@Test(arguments: [
    ("clip-video.mp4", true), ("clip-silent.mp4", true), ("clip.mp4", false),
    ("clip-video.mkv", false),
])
func onlyAVideoAVFoundationPlaysHasAPicture(name: String, hasPicture: Bool) async {
    let file = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/formats/\(name)")
    let size = await Player.pictureSize(of: file)
    #expect((size != nil) == hasPicture)
    if let size { #expect(size == CGSize(width: 160, height: 120)) }
}

/// Picture in Picture and the video window's controls start AVPlayer
/// itself, at its default rate: followed while they show, at the reader's
/// speed, and stopped otherwise as playback nobody asked for.
@MainActor
@Test func playbackStartedOutsideIsFollowedOnlyWhileOutsideControlsShow() async throws {
    let player = Player(defaults: Settings())
    defer { player.stop() }
    player.speed = 1.5
    try await open(player)
    player.pause()
    let playing = try #require(player.player)
    for _ in 0..<100 where playing.rate != 0 { try await Task.sleep(for: .milliseconds(50)) }
    #expect(playing.defaultRate == 1.5)

    // Each play starts from the top: on a busy machine the short clip, at
    // 1.5 times its speed, could otherwise reach its end, where play stops.
    _ = await playing.seek(to: .zero)
    playing.play()
    for _ in 0..<100 where playing.rate != 0 { try await Task.sleep(for: .milliseconds(50)) }
    #expect(!player.isPlaying)

    // Played again whenever the clip ended before the player saw it start,
    // as on a busy machine: what is checked is that the player follows, at
    // the speed it set, not how fast the audio runs.
    player.followsOutsideControls = true
    for _ in 0..<200 where !player.isPlaying {
        if playing.rate == 0 {
            _ = await playing.seek(to: .zero)
            playing.play()
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(player.isPlaying)
    #expect(playing.defaultRate == 1.5)
}

/// The page stops following only while a recording is open, since otherwise
/// the way back would lead nowhere and Play would leave the page behind; a
/// selection stops it whatever the reader chose, a click only on Page.
@MainActor
@Test func thePageStopsFollowingOnlyWhileARecordingIsOpen() async throws {
    let player = Player(defaults: Settings())
    defer { player.stop() }
    let state = PageNavigationState()
    func page(following: Following) -> PageNavigation {
        PageNavigation(
            state: state, cursor: ParagraphCursor(), following: following, player: player)
    }

    page(following: .page).suspendFollowing()
    #expect(!state.isFollowSuspended)

    try await open(player)
    page(following: .off).suspendFollowing()
    #expect(!state.isFollowSuspended)
    page(following: .page).suspendFollowing()
    #expect(state.isFollowSuspended)
    // A selection across paragraphs, which suspends it, does in both modes; a
    // click in the text only when the cursor does not follow playback.
    for following in [Following.page, .cursor] {
        state.isFollowSuspended = false
        page(following: following).suspendForEditing()
        #expect(state.isFollowSuspended == (following == .page))
        state.isFollowSuspended = false
        page(following: following).suspendFollowing()
        #expect(state.isFollowSuspended)
    }
}
