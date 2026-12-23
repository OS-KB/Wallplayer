import Foundation
import Testing
@testable import Wallplayer

struct SyncTests {
    private func library(_ count: Int = 48) -> ManagerSnapshot {
        let items = (0..<count).map { index in
            Wallpaper(title: "배경화면 \(index)", kind: .video,
                      url: URL(fileURLWithPath: "/Movies/clip-\(index).mov"), readAccessRoot: nil)
        }
        let state = LibraryState(items: items, assignments: ["a": items[0].id],
                                 defaultWallpaper: items[0].id, playlist: items.map(\.id))
        return ManagerSnapshot(state: state, displays: [], target: "a", selection: items[0].id,
                               status: "", importing: false, audioAvailable: true, recovery: false,
                               acknowledged: 0)
    }

    private func packet(_ next: ManagerSnapshot, after base: ManagerSnapshot?) throws -> HostMessage {
        let bytes = try JSONEncoder().encode(HostMessage.update(next, after: base))
        return try JSONDecoder().decode(HostMessage.self, from: bytes)
    }

    @Test func delayedAcknowledgmentUpdatesBaselineWithoutRollingBackTheUI() throws {
        let initial = library()
        var mirror = ManagerMirror()
        let first = try packet(initial, after: nil)
        #expect(mirror.receive(first, awaiting: 0) == initial)

        var early = initial
        early.state.items[0].favorite = true
        early.state.playlist.removeLast()
        early.acknowledged = 1
        let edit = try packet(early, after: initial)
        guard case .delta = edit else { Issue.record("Expected a sparse edit"); return }
        #expect(mirror.receive(edit, awaiting: 2) == nil)
        #expect(mirror.baseline == early)

        var latest = early
        latest.state.items[1].settings.zoom = 1.75
        latest.acknowledged = 2
        let slider = try packet(latest, after: early)
        #expect(mirror.receive(slider, awaiting: 2) == latest)
    }

    @Test func sameAcknowledgmentCanCarryHostChangesAndNoOpStillAcknowledges() throws {
        let initial = library()
        var mirror = ManagerMirror()
        _ = mirror.receive(.sync(initial), awaiting: 0)
        var changed = initial
        changed.state.items[2].displaySettings["external"] = PlaybackSettings()
        changed.status = "저장됨"
        let edit = try packet(changed, after: initial)
        #expect(mirror.receive(edit, awaiting: 0) == changed)

        var cleared = changed
        cleared.selection = nil
        cleared.state.defaultWallpaper = nil
        cleared.state.playlist = []
        cleared.state.assignments = [:]
        cleared.state.items[2].displaySettings = [:]
        cleared.status = ""
        let reset = try packet(cleared, after: changed)
        #expect(mirror.receive(reset, awaiting: 0) == cleared)

        var noOp = cleared
        noOp.acknowledged = 1
        let ack = try packet(noOp, after: cleared)
        #expect(mirror.receive(ack, awaiting: 1) == noOp)
    }

    @Test func structuralChangesAndReopenedSessionsUseCompleteSnapshots() throws {
        let initial = library()
        var reordered = initial
        reordered.state.items.swapAt(0, 10)
        var removed = reordered
        removed.state.items.removeLast()
        let small = library(4)
        var changed = small
        changed.state.paused = true
        let scenarios: [(ManagerSnapshot, ManagerSnapshot?)] = [
            (initial, nil), (reordered, initial), (removed, reordered),
            (reordered, removed), (changed, small), (removed, nil)
        ]
        for (snapshot, previous) in scenarios {
            guard case .sync(let copy) = try packet(snapshot, after: previous) else {
                Issue.record("Expected a self-contained snapshot")
                continue
            }
            #expect(copy == snapshot)
        }
    }

    @Test func unexpectedOrMissingBaseRequiresFullSync() throws {
        let initial = library()
        var changed = initial
        changed.state.items[5].title = "변경"
        let edit = try packet(changed, after: initial)
        var mirror = ManagerMirror()
        #expect(mirror.receive(edit, awaiting: 0) == nil)
        _ = mirror.receive(.sync(library()), awaiting: 0)
        #expect(mirror.receive(edit, awaiting: 0) == nil)
        #expect(mirror.baseline == nil)
        #expect(mirror.receive(.sync(changed), awaiting: 0) == changed)
    }

    @Test func oneEditDoesNotResendTheLibraryOrUnchangedPlaylist() throws {
        let initial = library(1_000)
        var changed = initial
        changed.state.items[997].settings.brightness = 0.25
        changed.acknowledged = 1
        let encoder = JSONEncoder()
        let full = try encoder.encode(HostMessage.sync(changed))
        let delta = try encoder.encode(HostMessage.update(changed, after: initial))
        #expect(delta.count * 100 < full.count)
        var mirror = ManagerMirror()
        _ = mirror.receive(.sync(initial), awaiting: 0)
        let decoded = try JSONDecoder().decode(HostMessage.self, from: delta)
        #expect(mirror.receive(decoded, awaiting: 1) == changed)
    }
}
