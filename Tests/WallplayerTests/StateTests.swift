import Foundation
import Testing
@testable import Wallplayer

struct PlaybackDecisionTests {
    @Test func lockScreenIsOptInAndNeverExtendsToWebOrSleep() throws {
        var p = Preferences()
        var clip = Wallpaper(title: "Example", kind: .video, url: URL(fileURLWithPath: "/tmp/clip.mp4"))
        func allowed(awake: Bool = true, playing: Bool = true) -> Bool {
            PlaybackDecision.canContinueBehindLock(clip, prefs: p, awake: awake, alreadyPlaying: playing)
        }
        #expect(!allowed())
        p.continueVideoWhenLocked = true
        #expect(allowed())
        #expect(!allowed(awake: false))
        #expect(!allowed(playing: false))
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        #expect(restored.continueVideoWhenLocked)
        for unsupported in [WallpaperKind.gif, .web] {
            clip.kind = unsupported
            #expect(!allowed())
        }
        clip.kind = .video
        clip.url = try #require(URL(string: "https://example.org/clip.mp4"))
        #expect(!allowed())
        p.audibleMasterVolume = 0.8
        p.muteFullscreen = false
        func locked(pause: Bool = false, sleep: Bool = false, lowPower: Bool = false,
                    busy: Bool = false) -> PlaybackDecision {
            PlaybackDecision(PlaybackSettings(), prefs: p, manualPause: pause, sleeping: sleep, battery: false,
                             lowPower: lowPower, busy: busy, fullscreen: true, covered: true,
                             otherAudio: false, primary: true, behindLock: true)
        }
        #expect(locked().playing && locked().volume == 0)
        #expect(!locked(pause: true).playing)
        #expect(!locked(sleep: true).playing)
        #expect(!locked(lowPower: true).playing)
        #expect(!locked(busy: true).playing)
    }

    private func decision(
        _ prefs: Preferences = Preferences(), fps: Int = 0, volume: Double = 0.5,
        paused: Bool = false, sleeping: Bool = false, battery: Bool = false,
        lowPower: Bool = false, busy: Bool = false, fullscreen: Bool = false,
        covered: Bool = false, otherAudio: Bool = false, primary: Bool = true
    ) -> PlaybackDecision {
        var settings = PlaybackSettings()
        settings.fps = fps
        settings.volume = volume
        return PlaybackDecision(
            settings, prefs: prefs, manualPause: paused, sleeping: sleeping, battery: battery,
            lowPower: lowPower, busy: busy, fullscreen: fullscreen, covered: covered,
            otherAudio: otherAudio, primary: primary
        )
    }

    @Test func defaultIsSilentButPlaying() {
        let initial = decision()
        #expect(Preferences().muted && Preferences().masterVolume == 0)
        #expect(initial.playing)
        #expect(!initial.unload)
        #expect(initial.volume == 0)
        #expect(initial.fps == 0)
    }

    @Test func masterSliderAndMuteStayInSync() {
        var p = Preferences()
        p.masterMuted.toggle()
        #expect(!p.muted && p.audibleMasterVolume == 0.2)
        p.audibleMasterVolume = 0.374
        #expect(!p.muted && p.masterVolume == 0.37)
        p.masterMuted = true
        #expect(p.muted && p.audibleMasterVolume == 0)
        #expect(p.masterVolume == 0.37 && decision(p).volume == 0)
        p.masterMuted = false
        #expect(p.audibleMasterVolume == 0.37)
        p.audibleMasterVolume = 0
        #expect(p.masterMuted && p.masterVolume == 0)
        p.audibleMasterVolume = 0.41
        #expect(!p.masterMuted && decision(p, volume: 1).volume == 0.41)
        p.audibleMasterVolume = .nan
        #expect(p.audibleMasterVolume == 0.41)
    }

    @Test func explicitPauseKeepsTheFrameUntilTheSystemSuspends() {
        var prefs = Preferences()
        prefs.muted = false
        let paused = decision(prefs, paused: true)
        #expect(!paused.playing)
        #expect(!paused.unload)
        #expect(paused.volume == 0)
        for suspended in [
            decision(prefs, paused: true, sleeping: true), decision(prefs, sleeping: true),
            decision(prefs, lowPower: true), decision(prefs, busy: true),
            decision(prefs, fullscreen: true), decision(prefs, covered: true)
        ] {
            #expect(!suspended.playing)
            #expect(suspended.unload)
            #expect(suspended.volume == 0)
        }
    }

    @Test func coverageKeepsOnlyTheLocalMovieFrame() {
        for pause in [decision(covered: true), decision(fullscreen: true), decision(fullscreen: true, covered: true)] {
            #expect(!pause.playing)
            #expect(pause.volume == 0)
            #expect(pause.keepsLastFrame(for: .video))
            #expect(!pause.keepsLastFrame(for: .web))
            #expect(!pause.keepsLastFrame(for: .gif))
        }
    }

    @Test func otherSuspensionsStillRetireTheCoveredMovie() {
        for pause in [decision(sleeping: true, covered: true), decision(busy: true, covered: true),
                      decision(lowPower: true, covered: true), decision(sleeping: true, fullscreen: true)] {
            #expect(pause.unload)
            #expect(!pause.keepsLastFrame(for: .video))
        }
        var prefs = Preferences()
        prefs.pauseCovered = false
        #expect(!decision(prefs, covered: true).keepsLastFrame(for: .video))
        prefs.pauseLowPower = false
        #expect(decision(prefs, lowPower: true, fullscreen: true).keepsLastFrame(for: .video))
    }

    @Test func pauseRulesAreIndependent() {
        var prefs = Preferences()
        prefs.pauseFullscreen = false
        #expect(decision(prefs, fullscreen: true).playing)
        #expect(decision(prefs, fullscreen: true, covered: true).unload)
        prefs.pauseCovered = false
        #expect(decision(prefs, covered: true).playing)
        #expect(decision(prefs, lowPower: true).unload)
        prefs.pauseLowPower = false
        #expect(decision(prefs, lowPower: true, fullscreen: true, covered: true).playing)
        #expect(decision(prefs, sleeping: true).unload)
        #expect(decision(prefs, busy: true).unload)
    }

    @Test(arguments: [0, 15, 24, 30, 60])
    func batteryCapsOnlyRatesAboveThirtyOrNativePlayback(_ rate: Int) {
        var prefs = Preferences()
        let cap = rate == 0 ? 30 : min(rate, 30)
        #expect(decision(prefs, fps: rate, battery: true).fps == cap)
        #expect(decision(prefs, fps: rate).fps == rate)
        prefs.limitBattery = false
        #expect(decision(prefs, fps: rate, battery: true).fps == rate)
    }

    @Test func automaticMutePreservesPlaybackAndRespectsIndividualOverrides() {
        var prefs = Preferences()
        prefs.muted = false
        prefs.masterVolume = 0.5
        prefs.pauseFullscreen = false
        #expect(decision(prefs).volume == 0.25)
        for muted in [
            decision(prefs, otherAudio: true), decision(prefs, primary: false),
            decision(prefs, fullscreen: true)
        ] {
            #expect(muted.playing)
            #expect(muted.volume == 0)
        }
        prefs.muteOtherAudio = false
        prefs.mainAudioOnly = false
        prefs.muteFullscreen = false
        #expect(decision(prefs, fullscreen: true, otherAudio: true, primary: false).volume == 0.25)
        #expect(decision(prefs, volume: 3).volume == 1)
        #expect(decision(prefs, volume: -1).volume == 0)
        prefs.muted = true
        #expect(decision(prefs).volume == 0)
    }
}

struct RotationTests {
    @Test func previousAndNextWrapAndHandleUnknownCurrent() {
        let a = UUID(), b = UUID(), c = UUID()
        func choose(_ current: UUID?, backwards: Bool = false) -> UUID? {
            Rotation.choose([a, b, c], current: current, backwards: backwards, random: false)
        }
        #expect(choose(nil) == a)
        #expect(choose(UUID(), backwards: true) == c)
        #expect(choose(a) == b)
        #expect(choose(c) == a)
        #expect(choose(a, backwards: true) == c)
        #expect(choose(c, backwards: true) == b)
    }

    @Test(arguments: [false, true])
    func emptyAndSingleItemPlaylists(_ random: Bool) {
        let only = UUID()
        #expect(Rotation.choose([], current: nil, backwards: false, random: random) == nil)
        #expect(Rotation.choose([only], current: only, backwards: true, random: random) == only)
    }

    @Test func randomSkipsTheCurrentWallpaperWhenAnAlternativeExists() {
        let a = UUID(), b = UUID()
        #expect(Rotation.choose([a, b, a], current: a, backwards: false, random: true) == b)
    }
}

struct LibraryStateTests {
    private func withTemporaryLibrary(_ body: (LibraryStorage) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(LibraryStorage(root: root))
    }

    private func wallpaper(_ title: String) -> Wallpaper {
        Wallpaper(title: title, kind: .video, url: URL(fileURLWithPath: "/Media/" + title + ".mov"),
                  addedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func normalizationRepairsReferencesButKeepsDisconnectedDisplaysAndPlaylistOrder() {
        let a = wallpaper("산"), b = wallpaper("바다"), stale = UUID()
        var duplicate = a
        duplicate.title = "duplicate"
        var state = LibraryState()
        state.items = [a, duplicate, b]
        state.assignments = ["offline": a.id, "removed": stale]
        state.defaultWallpaper = stale
        state.playlist = [b.id, stale, b.id, a.id, a.id]
        state.preferences.masterVolume = -2
        state.preferences.playlistMinutes = 5000
        state.normalize()
        #expect(state.items == [a, b])
        #expect(state.assignments == ["offline": a.id])
        #expect(state.defaultWallpaper == nil)
        #expect(state.playlist == [b.id, a.id])
        #expect(state.preferences.masterVolume == 0)
        #expect(state.preferences.playlistMinutes == 1440)
        let normalized = state
        state.normalize()
        #expect(state == normalized)
    }

    @Test func preferencesAndPerDisplayOverridesRoundTrip() throws {
        try withTemporaryLibrary { storage in
            #expect(try storage.load() == LibraryState())
            var item = wallpaper("푸른 밤")
            item.favorite = true
            item.collection = "자연"
            item.lastUsed = Date(timeIntervalSince1970: 1_800_000_000)
            item.settings.fit = .original
            var external = item.settings
            external.fit = .stretch
            external.volume = 0.25
            item.displaySettings["external"] = external
            var state = LibraryState()
            state.items = [item]
            state.assignments = ["external": item.id]
            state.defaultWallpaper = item.id
            state.playlist = [item.id]
            state.preferences.playlistEnabled = true
            state.preferences.dockMode = .hidden
            state.paused = true
            try storage.save(state)
            #expect(try LibraryStorage(root: storage.root).load() == state)

            state.preferences.masterVolume = 2
            state.preferences.playlistMinutes = 0
            state.playlist.append(UUID())
            try storage.save(state)
            let loaded = try storage.load()
            #expect(loaded.preferences.masterVolume == 1)
            #expect(loaded.preferences.playlistMinutes == 1)
            #expect(loaded.playlist == [item.id])
        }
    }

    @Test func failedSaveAndCorruptInputDoNotOverwriteExistingData() throws {
        try withTemporaryLibrary { storage in
            var state = LibraryState()
            state.items = [wallpaper("original")]
            try storage.save(state)
            var invalid = state
            invalid.items[0].settings.speed = .nan
            #expect(throws: EncodingError.self) { try storage.save(invalid) }
            #expect(try storage.load() == state)
            let damaged = Data("{truncated".utf8)
            try damaged.write(to: storage.file)
            #expect(throws: DecodingError.self) { _ = try storage.load() }
            #expect(try Data(contentsOf: storage.file) == damaged)
        }
    }

    @Test func safeModeAfterTwoInterruptedStartsAndResetAfterStableLaunch() throws {
        try withTemporaryLibrary { storage in
            let interrupted = try (0..<4).map { _ in try storage.beginSession() }
            #expect(interrupted == [false, false, true, true])
            storage.stable()
            #expect(!FileManager.default.fileExists(atPath: storage.marker.path))
            #expect(try storage.beginSession() == false)
            storage.stable()
            #expect(try storage.beginSession() == false)
        }
    }

    @Test func damagedStartupMarkerRecoversWithoutLosingLibrary() throws {
        try withTemporaryLibrary { storage in
            var state = LibraryState()
            state.items = [wallpaper("보존")]
            try storage.save(state)
            try Data("unreadable".utf8).write(to: storage.marker)
            #expect(try storage.beginSession() == false)
            storage.stable()
            #expect(try storage.load() == state)
        }
    }
}
