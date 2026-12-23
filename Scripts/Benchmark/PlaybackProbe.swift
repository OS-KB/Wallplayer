import AVFoundation
import AppKit
import Darwin

@main @MainActor struct Probe {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
      do { try await measure() } catch {
        print("error", (error as NSError).code)
        exit(2)
      }
      exit(0)
    }
    app.run()
  }
  static func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
  static func now() -> Double { CACurrentMediaTime() }
  static func phys() -> Double {
    var h = task_vm_info_data_t()
    var c = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &h) { v in
      v.withMemoryRebound(to: integer_t.self, capacity: Int(c)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &c)
      }
    }
    return Double(h.phys_footprint) / 1_048_576
  }
  static func measure() async throws {
    let url = URL(fileURLWithPath: fixturePath)
    guard url.path.hasPrefix("/"), url.lastPathComponent == "motion.mp4" else { exit(7) }
    let m = AppModel()
    let engine = m.engine
    engine.report = { reason in
      print("playback failure", reason)
      fflush(stdout)
      exit(4)
    }
    guard let display = engine.host.displays.first else {
      print("no display")
      exit(3)
    }
    m.displays = [display]
    let it = Wallpaper(title: "Test", kind: .video, url: url, readAccessRoot: nil)
    m.items = [it]
    m.assignments = [display.id: it.id]
    func view() -> VideoSurface? { engine.host.content as? VideoSurface }
    func layer() -> AVPlayerLayer? {
      view()?.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first
    }
    func stats(_ name: String, _ samples: [Double]) {
      guard let top = samples.max(), !samples.isEmpty else { exit(8) }
      print(
        String(
          format: "MEASURE %@ n=%d meanMiB=%.3f maxMiB=%.3f", name, samples.count,
          samples.reduce(0, +) / Double(samples.count), top))
      fflush(stdout)
    }
    func phase(_ name: String, count: Int = 10) async {
      var values = [Double]()
      for _ in 0..<count {
        await nap(100)
        values.append(phys())
      }
      stats(name, values)
    }
    let direct = CommandLine.arguments.contains("--direct")
    if !direct {
      m.paused = true
      let cold = now()
      engine.update(m)
      for _ in 0..<300 {
        if layer()?.isReadyForDisplay == true { break }
        await nap(10)
      }
      guard let coldPlayer = layer()?.player, layer()?.isReadyForDisplay == true,
        coldPlayer.rate == 0, coldPlayer.isMuted
      else {
        print("cold frame failed")
        exit(11)
      }
      print(
        "COLD elapsedMs", Int((now() - cold) * 1000), "queue", coldPlayer is AVQueuePlayer,
        "items", (coldPlayer as? AVQueuePlayer)?.items().count ?? 1)
      await nap(350)
      await phase("coldPaused")
      m.paused = false
      engine.update(m)
      await nap(650)
      guard layer()?.isReadyForDisplay == true, layer()?.player?.rate == 1,
        layer()?.player is AVQueuePlayer
      else {
        print("resume cold failed")
        exit(12)
      }
      print("COLD_RESUME queue=true ready=true rate=1")
    }
    var readyMs: Int?
    var playingMs: Int?
    let start = now()
    engine.update(m)
    guard let v = view() else {
      print("no view")
      exit(5)
    }
    let first = v
    if !direct { v.resumeAt(seconds: 4.5) }
    var t = 0.0
    var had = false
    var awaiting = false
    var wasReady = false
    var wasPlaying = false
    var resets = 0
    var gaps = 0
    var lost = 0
    var transitions = 0
    var lastStart = 0.0
    func log(_ label: String) {
      print(
        String(
          format: "%.4f  %@ position=%.5f ready=%d rate=%.2f phys=%.3f", now() - start, label,
          layer()?.player?.currentTime().seconds ?? -1,
          (layer()?.isReadyForDisplay ?? false) ? 1 : 0, layer()?.player?.rate ?? 0, phys()))
      fflush(stdout)
    }
    log("init")
    let end = direct ? 13.0 : 8.3
    var running = [Double]()
    var nextReading = 0.5
    if !direct { await nap(75) }
    while now() - start < end {
      if let l = layer(), let player = l.player {
        let time = player.currentTime().seconds
        let playing = player.timeControlStatus == .playing
        if l.isReadyForDisplay, readyMs == nil { readyMs = Int((now() - start) * 1000) }
        if playing, playingMs == nil { playingMs = Int((now() - start) * 1000) }
        if time.isFinite, time >= 0, playedOrReady(had, playing, l.isReadyForDisplay) {
          let ready = l.isReadyForDisplay
          if t > 1 && time < t - 1 {
            resets += 1
            log("time wrap")
          }
          if !had {
            print("player", String(describing: type(of: player)))
            log("starting")
          }
          if had && wasPlaying && !playing {
            gaps += 1
            lastStart = now()
            awaiting = true
            log("stall")
          }
          if awaiting && playing {
            log("playback resumed after \(Int((now()-lastStart)*1000))ms")
            awaiting = false
          }
          if wasReady && !ready {
            lost += 1
            log("frame lost")
          }
          if !wasReady && ready { log("frame appeared") }
          wasPlaying = playing
          wasReady = ready
          t = time
          had = true
        }
      }
      if now() - start >= nextReading {
        running.append(phys())
        nextReading += 0.1
      }
      await nap(8)
    }
    print("loops", resets, "stalls", gaps, "lostReady", lost)
    stats("playing", running)
    if direct {
      guard let readyMs, let playingMs, let p = layer()?.player as? AVQueuePlayer, p.isMuted,
        p.rate == 1, v === view()
      else { exit(19) }
      print("DIRECT readyMs", readyMs, "playingMs", playingMs, "queue", p.items().count)
      engine.stop()
      guard engine.liveCount == 0, view() == nil, resets >= 2, gaps == 0, lost == 0 else {
        exit(17)
      }
      print("RESULT PASS")
      return
    }
    var coverSamples = [Double]()
    for _ in 0..<2 {
      let originalView = view()
      engine.power.simulatedCover = true
      engine.update(m)
      log("cover")
      await nap(500)
      let frozen = view()?.playingPosition
      for _ in 0..<30 {
        await nap(100)
        coverSamples.append(phys())
      }
      guard frozen != nil, frozen == view()?.playingPosition, layer()?.player?.rate == 0,
        layer()?.isReadyForDisplay == true, view() === originalView
      else {
        print("cover failed")
        exit(13)
      }
      print(
        "after 3.5s: live", engine.liveCount, "view present", view() != nil, "same",
        view() === originalView)
      fflush(stdout)
      engine.power.simulatedCover = false
      let since = now()
      engine.update(m)
      log("reveal")
      let needsReady = layer()?.isReadyForDisplay != true
      var i = 0
      while layer()?.isReadyForDisplay != true && i < 500 {
        await nap(5)
        i += 1
      }
      if needsReady { transitions += 1 }
      log("display ready after \(Int((now()-since)*1000))ms")
      await nap(450)
    }
    stats("covered", coverSamples)
    log("post-cover")
    print("reveal gaps", transitions, "original surface retained", first === view())
    m.paused = true
    engine.update(m)
    await nap(250)
    let a = view()?.playingPosition
    await phase("manualPause")
    guard a != nil, a == view()?.playingPosition, layer()?.player?.rate == 0 else { exit(14) }
    print("pause holds true")
    m.paused = false
    engine.update(m)
    await nap(500)
    log("manual resume")
    do {
      func edit(_ key: String, _ mutate: (inout PlaybackSettings) -> Void) async {
        mutate(&m.items[0].settings)
        engine.update(m)
        await nap(720)
        let layers = (view()?.layer?.sublayers ?? []).compactMap { $0 as? AVPlayerLayer }
        print(
          "edit", key, "layers", layers.count, "queue", layer()?.player is AVQueuePlayer, "visible",
          layer()?.isReadyForDisplay == true, "muted", layer()?.player?.isMuted == true)
        fflush(stdout)
        log(key)
        guard layers.count == 1, layer()?.isReadyForDisplay == true,
          layer()?.player?.isMuted == true
        else { exit(15) }
      }
      await edit("speed") { $0.speed = 1.25 }
      await edit("customRange") {
        $0.startTime = 0.7
        $0.endTime = 1.9
      }
      await edit("filter") {
        $0.filtersEnabled = true
        $0.brightness = 0.1
      }
      await phase("filter1")
      await edit("filter2") { $0.brightness = 0.2 }
      await phase("filter2")
      await edit("filter3") { $0.brightness = 0.3 }
      await phase("filter3")
      await edit("default") { $0 = PlaybackSettings() }
      await phase("filtersOff")
      await edit("fps cap") { $0.fps = 15 }
      m.paused = true
      engine.update(m)
      await edit("default paused") { $0 = PlaybackSettings() }
      m.paused = false
      engine.update(m)
      await nap(600)
      log("resumed edits")
    }
    engine.power.activeApps = ["test"]
    engine.update(m)
    await nap(3500)
    print("busy releases", engine.liveCount == 0)
    engine.power.activeApps = []
    engine.update(m)
    await nap(600)
    log("busy resume")
    guard layer()?.player?.rate == 1, layer()?.isReadyForDisplay == true else { exit(16) }
    m.preferences.continueVideoWhenLocked = true
    engine.power.simulatedCover = true
    engine.power.lockedOrAsleep = true
    engine.power.awakeBehindShield = true
    let beforeLock = view()?.playingPosition
    engine.update(m)
    await nap(500)
    guard let beforeLock, let afterLock = view()?.playingPosition, beforeLock != afterLock,
          layer()?.player?.rate == 1, layer()?.player?.isMuted == true,
          !engine.canRotate("fake-primary") else { exit(18) }
    engine.host.isSleeping = true
    engine.update(m)
    guard engine.liveCount == 0, view() == nil else { exit(19) }
    print("lock simulation: movie advanced silently, sleep released player")
    engine.stop()
    print("stopped", engine.liveCount, view() == nil)
    guard engine.liveCount == 0, view() == nil, resets >= 2, gaps == 0, lost == 0, transitions == 0
    else { exit(17) }
    print("RESULT PASS")
  }
  static func playedOrReady(_ had: Bool, _ playing: Bool, _ ready: Bool) -> Bool {
    had || playing || ready
  }
}
