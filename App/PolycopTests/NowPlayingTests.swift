// SPDX-License-Identifier: GPL-3.0-or-later

import MediaPlayer
import Testing

@testable import Polycop

/// A player that reads none of the user's settings and leaves no file behind.
@MainActor
private func playerOfItsOwn() throws -> Player {
    Player(defaults: MemoryDefaults())
}

/// The system controls follow an open recording and let go of it when it stops.
@MainActor
@Test func systemControlsFollowAnOpenRecording() throws {
    let commands = MPRemoteCommandCenter.shared()
    let info = MPNowPlayingInfoCenter.default()
    let nowPlaying = NowPlaying()

    nowPlaying.activate(for: try playerOfItsOwn())
    #expect(commands.togglePlayPauseCommand.isEnabled)
    #expect(commands.nextTrackCommand.isEnabled)
    #expect(commands.changePlaybackPositionCommand.isEnabled)
    #expect(
        commands.changePlaybackRateCommand.supportedPlaybackRates.map(\.floatValue) == Player.speeds
    )

    nowPlaying.publish(title: "Synthetic", duration: 60, position: 5, speed: 1.5, isPlaying: true)
    #expect(info.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Synthetic")
    #expect(info.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1.5)
    #expect(info.playbackState == .playing)

    nowPlaying.deactivate()
    #expect(!commands.togglePlayPauseCommand.isEnabled)
    #expect(info.nowPlayingInfo == nil)
    #expect(info.playbackState == .stopped)
}

/// Every control with a fixed action, and its direction for the skips.
@MainActor
@Test func eachSystemControlMapsToItsAction() {
    let center = MPRemoteCommandCenter.shared()
    let actions = Dictionary(
        uniqueKeysWithValues: NowPlaying.fixedActions(in: center).map {
            (ObjectIdentifier($0.command), $0.action)
        })
    let step = NowPlaying.skipInterval
    let expected: [(MPRemoteCommand, RemoteAction)] = [
        (center.togglePlayPauseCommand, .togglePlayPause),
        (center.playCommand, .play),
        (center.pauseCommand, .pause),
        (center.stopCommand, .stop),
        (center.skipForwardCommand, .skip(step)),
        (center.skipBackwardCommand, .skip(-step)),
        (center.nextTrackCommand, .step(1)),
        (center.previousTrackCommand, .step(-1)),
    ]
    #expect(actions.count == expected.count)
    for (command, action) in expected {
        #expect(actions[ObjectIdentifier(command)] == action)
    }
}

@Test func aHeldKeySeeksOnceWhenItGoesDown() {
    #expect(NowPlaying.seekAction(for: .beginSeeking, offset: 5) == .skip(5))
    #expect(NowPlaying.seekAction(for: .endSeeking, offset: 5) == .ignore)
}

@Test func onlyTheOfferedSpeedsAreAccepted() {
    #expect(NowPlaying.speedAction(for: 1.5) == .speed(1.5))
    #expect(NowPlaying.speedAction(for: 0) == nil)
    #expect(NowPlaying.speedAction(for: 1.1) == nil)
}

/// The actions change the player as the controls promise, on the synthetic clip.
@MainActor
@Test func remoteActionsDriveThePlayer() async throws {
    let clip = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/clip-fr.wav")
    let player = try playerOfItsOwn()
    defer { player.stop() }
    player.play(clip, from: 0)
    for _ in 0..<100 where !(player.isOpen && player.duration > 0) {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(player.isOpen && player.duration > 2)

    RemoteAction.pause.apply(to: player)
    #expect(!player.isPlaying)
    RemoteAction.play.apply(to: player)
    #expect(player.isPlaying)
    RemoteAction.togglePlayPause.apply(to: player)
    #expect(!player.isPlaying)

    RemoteAction.seek(2).apply(to: player)
    #expect(player.position == 2)
    RemoteAction.skip(-1).apply(to: player)
    #expect(player.position == 1)
    RemoteAction.skip(-5).apply(to: player)
    #expect(player.position == 0)
    RemoteAction.skip(1000).apply(to: player)
    #expect(player.position == player.duration)

    // A track command with no transcript to step through skips as far as a held key.
    RemoteAction.seek(0).apply(to: player)
    RemoteAction.step(1).apply(to: player)
    #expect(player.position == min(NowPlaying.skipInterval, player.duration))

    RemoteAction.speed(1.5).apply(to: player)
    #expect(player.speed == 1.5)
    RemoteAction.ignore.apply(to: player)
    #expect(player.speed == 1.5)

    RemoteAction.stop.apply(to: player)
    #expect(!player.isOpen)
}

/// The previous and next track play the paragraph before and after the one
/// playing in the transcript shown, from where the player's buttons start it,
/// skip with none to go to, and never open a stopped player.
@MainActor
@Test func trackCommandsStepThroughTheParagraphs() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let history = folder.appending(path: "History")
    var entry = Entry(
        recording: URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "Fixtures/clip-fr.wav"),
        modelFile: ModelCatalog.recommended.id, glossary: nil, skipsSilence: false,
        subtitles: false)
    entry.publish(
        [
            Segment(start: 0, end: 1, text: "Bonjour."),
            Segment(start: 3, end: 4, text: "Au revoir."),
        ],
        partial: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(
        history: history, glossaries: folder.appending(path: "Glossaries"),
        models: folder.appending(path: "Models"),
        playbackCopies: folder.appending(path: "Copies"), defaults: MemoryDefaults())
    defer { model.player.stop() }
    let starts = try #require(model.entry(entry.id)).paragraphs.map(\.seconds)
    try #require(starts == [0, 3])

    model.pane = .entry(entry.id)
    model.replay(entry.id, from: 0, leadIn: 0)
    for _ in 0..<100 where !(model.player.isOpen && model.player.duration > 0) {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(model.player.isOpen && model.player.duration > 0)
    // Back to the first paragraph, which the recording may have played past
    // by the time a busy machine gets here.
    RemoteAction.seek(0).apply(to: model.player)

    RemoteAction.step(1).apply(to: model.player)
    #expect(model.player.position == starts[1] - 0.5)
    RemoteAction.step(-1).apply(to: model.player)
    #expect(model.player.position == 0)

    RemoteAction.step(1).apply(to: model.player)
    RemoteAction.step(1).apply(to: model.player)
    #expect(
        model.player.position
            == min(starts[1] - 0.5 + NowPlaying.skipInterval, model.player.duration))

    model.player.stop()
    RemoteAction.step(1).apply(to: model.player)
    #expect(model.player.recording == nil)
    await model.shutDown()
}
