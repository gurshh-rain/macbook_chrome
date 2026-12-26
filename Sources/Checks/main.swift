// Run with: swift run Checks
import AppKit
import JavaScriptCore
import PadSliderKit

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "ok    \(name)" : "FAIL  \(name)")
    if !ok { failures += 1 }
}
func near(_ events: [SliderEvent], _ v: Double) -> Bool {
    if case .changed(let x)? = events.last { return abs(x - v) < 0.001 }
    return false
}
func at(_ x: Double, _ y: Double, id: Int32 = 1) -> [Touch] { [Touch(id: id, x: x, y: y)] }

let base = Config()
func run(_ e: inout SliderEngine, _ t: [Touch], held: Bool = true, _ c: Config = base) -> [SliderEvent] {
    e.process(touches: t, held: held, config: c) { _ in 0.5 }
}

do {
    var e = SliderEngine()
    check("no key: nothing happens", run(&e, at(0.5, 0.1), held: false).isEmpty)
    check("key pressed with finger in strip: begins", run(&e, at(0.5, 0.1)) == [.began])
    check("drag right 20%: volume +20%", near(run(&e, at(0.7, 0.1)), 0.7))
    check("finger may leave strip mid-slide", near(run(&e, at(0.6, 0.9)), 0.6))
    check("key released: ends", run(&e, at(0.6, 0.9), held: false) == [.ended])
}
do {
    var c = base; c.modifiers = [.fn]
    check("hold key: fn", c.modifiersHeld(.maskSecondaryFn, fnDown: true))
    check("hold key: an arrow key is not fn", !c.modifiersHeld([.maskSecondaryFn, .maskNumericPad], fnDown: false))
    c.modifiers = [.control]
    check("hold key: others don't need fn", c.modifiersHeld(.maskControl, fnDown: false))
    c.modifiers = [.fn, .control]
    check("hold key: control and an arrow key are not fn and control", !c.modifiersHeld([.maskControl, .maskSecondaryFn], fnDown: false))
}
do {
    var e = SliderEngine()
    check("landing outside strip: ignored", run(&e, at(0.5, 0.6)).isEmpty)
    check("wandering into strip: ignored", run(&e, at(0.5, 0.1)).isEmpty)
    _ = run(&e, [])
    check("new touch in strip: begins", run(&e, at(0.5, 0.1, id: 2)) == [.began])
    check("finger lifted: ends", run(&e, []) == [.ended])
}
do {
    var e = SliderEngine()
    check("two fingers: ignored", run(&e, at(0.4, 0.1) + at(0.6, 0.1, id: 2)).isEmpty)
}
do {
    var c = base; c.sensitivity = 3
    var e = SliderEngine()
    _ = run(&e, at(0.1, 0.1), c)
    check("clamps at 100%", near(run(&e, at(0.9, 0.1), c), 1))
    check("responds at once after clamping", near(run(&e, at(0.8, 0.1), c), 0.7))
}
do {
    var c = base; c.mode = .absolute
    var e = SliderEngine()
    check("jump mode: middle = 50%", near(run(&e, at(0.5, 0.1), c), 0.5))
    check("jump mode: left end = 0%", near(run(&e, at(0.03, 0.1), c), 0))
}
do {
    var c = base; c.strips = [Strip(edge: .right)]; c.inverted = true
    var e = SliderEngine()
    check("right edge: begins", run(&e, at(0.95, 0.5), c) == [.began])
    check("right edge reversed: up lowers", near(run(&e, at(0.95, 0.7), c), 0.3))
}
do {
    let suite = "PadSliderChecks"
    let d = UserDefaults(suiteName: suite)!
    let s = Settings(defaults: d)
    s.config.strips = [Strip(edge: .left, target: .spotify), Strip(size: 0.4)]; s.config.modifiers = [.control, .option]
    check("settings survive relaunch", Settings(defaults: d).config == s.config)
    // Settings from before haptic strength existed must not be reset.
    var old = try! JSONSerialization.jsonObject(with: d.data(forKey: "config")!) as! [String: Any]
    old["hapticStrength"] = nil
    old["strips"] = nil
    old["edge"] = "top"; old["zoneSize"] = 0.33; old["target"] = "spotify"
    old["glide"] = nil
    d.set(try! JSONSerialization.data(withJSONObject: old), forKey: "config")
    let upgraded = Settings(defaults: d).config
    check("older settings still load", upgraded.strips == [Strip(edge: .top, target: .spotify, size: 0.33)] && upgraded.hapticStrength == .medium)
    d.removePersistentDomain(forName: suite)
}
do {
    var c = base
    c.strips = [Strip(edge: .bottom), Strip(edge: .top, target: .spotify), Strip(edge: .right, target: .video)]
    func landed(_ x: Double, _ y: Double) -> SliderTarget? {
        var e = SliderEngine()
        return run(&e, at(x, y), c) == [.began] ? e.strip.target : nil
    }
    check("several strips: each edge is its own", landed(0.4, 0.1) == .volume && landed(0.4, 0.9) == .spotify && landed(0.9, 0.5) == .video)
    check("several strips: middle does nothing", landed(0.4, 0.5) == nil)
    check("corner goes to the nearer edge", landed(0.9, 0.05) == .volume && landed(0.95, 0.1) == .video)
    var e = SliderEngine()
    _ = run(&e, at(0.4, 0.1), c)
    check("slide keeps its strip when crossing another", near(run(&e, at(0.5, 0.9), c), 0.6) && e.strip.target == .volume)

    var d = base
    d.add(on: .top); d.add(on: .left); d.add(on: .left)
    check("added strips pick unused controls", d.strips.map(\.target) == [.volume, .spotify, .video])
    d.move(from: .bottom, to: .top)
    check("moving onto a strip trades places", d.strip(on: .top)?.target == .volume && d.strip(on: .bottom)?.target == .spotify)
    d.strips = [Strip(edge: .left, size: 0.6), Strip(edge: .top)]
    d.add(on: .right); d.move(from: .top, to: .right)
    check("opposite strips never overlap", (d.strip(on: .left)?.size ?? 1) + (d.strip(on: .right)?.size ?? 1) <= 1.0001)
    for edge in PadEdge.allCases { d.remove(on: edge) }
    check("the last strip stays", d.strips.count == 1)
}
do {
    // On a pasteboard of its own, so the real clipboard is left alone.
    let board = NSPasteboard.withUniqueName(), history = ClipboardHistory(pasteboard: board)
    func copy(_ text: String, _ extra: String? = nil) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let extra { item.setString("", forType: .init(extra)) }
        board.clearContents()
        board.writeObjects([item])
        history.update()
    }
    ["one", "two", "three"].forEach { copy($0) }
    check("clipboard: newest first", history.clips.map(\.text) == ["three", "two", "one"])
    history.update()
    check("clipboard: nothing new, nothing added", history.clips.count == 3 && history.current == history.clips[0].id)
    let picked = history.select(history.clips[2])
    check("clipboard: picking puts it back", picked && board.string(forType: .string) == "one" && history.clips.map(\.text) == ["one", "three", "two"])
    history.update()
    check("clipboard: picking isn't a new copy", history.clips.count == 3)
    copy("two")
    check("clipboard: copied again moves to the front", history.clips.map(\.text) == ["two", "one", "three"])
    copy("password", "org.nspasteboard.ConcealedType")
    check("clipboard: passwords are left out", history.clips.count == 3 && history.current == nil)
    (0..<30).forEach { copy("n\($0)") }
    check("clipboard: keeps the last 10", history.clips.count == 10 && history.clips[0].text == "n29")
    let image = NSImage(size: NSSize(width: 40, height: 20), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
    board.clearContents(); board.writeObjects([image]); history.update()
    check("clipboard: pictures", history.clips[0].kind == .image && history.clips[0].image != nil)
    board.clearContents(); board.writeObjects([URL(fileURLWithPath: "/tmp/a b.txt") as NSURL, URL(fileURLWithPath: "/tmp/c.txt") as NSURL]); history.update()
    let files = history.clips[0]
    copy("later"); history.select(files)
    check("clipboard: several files come back", files.text == "a b.txt\nc.txt" && board.readObjects(forClasses: [NSURL.self])?.count == 2)
    board.releaseGlobally()
}
do {
    let text = """
    diff --git a/a b.txt b/a b.txt
    --- a/a b.txt\t
    +++ b/a b.txt\t
    @@ -1,3 +1,3 @@ heading
     keep
    --- not a file name
    +++ nor this
     keep
    @@ -20 +20,14 @@
    -old
    \((1...14).map { "+new \($0)" }.joined(separator: "\n"))
    \\ No newline at end of file
    diff --git a/gone.txt b/gone.txt
    deleted file mode 100644
    --- a/gone.txt
    +++ /dev/null
    @@ -1 +0,0 @@
    -bye
    """
    let s = Diff.parse(text)
    check("diff: finds every change", s.map(\.file) == ["a b.txt", "a b.txt", "a b.txt", "gone.txt"])
    check("diff: lines that look like headers", s.first?.lines.map(\.kind) == [.same, .removed, .added, .same])
    check("diff: long changes are split", s.count == 4 && s[1].lines.count == 12 && s[2].lines.count == 3 && s[2].line == 31)
    check("diff: opens at the changed line", s.map(\.changedLine) == [2, 20, 31, 1])
    check("diff: a deleted file can't be opened", Diff.open(s[3], in: "/nonexistent") == .fileGone)
    check("diff: slider reaches first and last", Diff.index(0, of: 7) == 0 && Diff.index(1, of: 7) == 6 && Diff.index(0.5, of: 0) == 0)
}
do {
    /// Plays frames 10 ms apart; nil is a lifted finger. Returns how many double taps were seen.
    func taps(_ frames: [[Touch]], held: Bool = true, _ c: Config = base) -> Int {
        var d = DoubleTap(), n = 0
        for (i, f) in frames.enumerated() where d.process(touches: f, held: held, config: c, time: 50 + Double(i) * 0.01) { n += 1 }
        return n
    }
    func tap(_ x: Double, _ y: Double, _ id: Int32, frames: Int = 6) -> [[Touch]] { Array(repeating: at(x, y, id: id), count: frames) }
    func up(_ n: Int = 8) -> [[Touch]] { Array(repeating: [], count: n) }
    let two = tap(0.5, 0.6, 1) + up() + tap(0.52, 0.61, 2) + up()
    check("double tap in the middle", taps(two) == 1)
    check("double tap: one tap is not enough", taps(tap(0.5, 0.6, 1) + up(60)) == 0)
    check("double tap: too slow", taps(tap(0.5, 0.6, 1) + up(50) + tap(0.5, 0.6, 2) + up()) == 0)
    check("double tap: long press", taps(tap(0.5, 0.6, 1) + up() + tap(0.5, 0.6, 2, frames: 40) + up()) == 0)
    check("double tap: far apart", taps(tap(0.2, 0.6, 1) + up() + tap(0.8, 0.6, 2) + up()) == 0)
    check("double tap: not on a strip", taps(tap(0.5, 0.1, 1) + up() + tap(0.5, 0.1, 2) + up()) == 0)
    check("double tap: needs the key", taps(two, held: false) == 0)
    let pair = Array(repeating: at(0.4, 0.6, id: 1) + at(0.6, 0.6, id: 2), count: 6)
    check("double tap: two fingers ignored", taps(pair + up() + pair + up()) == 0)
    let moving = (0..<6).map { at(0.4 + Double($0) * 0.02, 0.6) }
    check("double tap: moving finger ignored", taps(moving + up() + moving + up()) == 0)
    check("double tap: three taps count once", taps(two + tap(0.5, 0.6, 3) + up()) == 1)
    var off = base; off.doubleTap = .off
    check("double tap: turned off", taps(two, off) == 0)

    let usual = Screenshot.shortcut(for: .screen, saved: nil)
    check("screenshot: usual shortcut", usual?.key == 20 && usual?.flags == [.maskShift, .maskCommand])
    let custom = Screenshot.shortcut(for: .area, saved: ["30": ["enabled": true, "value": ["parameters": [115, 1, 262144]]] as [String: Any]])
    check("screenshot: changed shortcut", custom?.key == 1 && custom?.flags == .maskControl)
    check("screenshot: shortcut turned off", Screenshot.shortcut(for: .screen, saved: ["28": ["enabled": false]]) == nil)
}
for target in [SliderTarget.screen, .keyboard] {
    guard let original = Brightness.get(target) else { print("skip  \(target.rawValue) brightness"); continue }
    let goal = original > 0.5 ? original - 0.1 : original + 0.1
    let start = Date()
    let set = Brightness.set(target, goal)
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    usleep(700_000)
    check("\(target.rawValue) brightness changes (\(ms) ms)", set && abs((Brightness.get(target) ?? -1) - goal) < 0.04)
    Brightness.set(target, original)
    usleep(700_000)
    check("\(target.rawValue) brightness restored", abs((Brightness.get(target) ?? -1) - original) < 0.04)
}
if let original = SystemVolume.get() {
    // Nudge down only, then restore.
    let target = max(0, original - 0.1)
    check("set system volume", SystemVolume.set(target) && abs((SystemVolume.get() ?? -1) - target) < 0.04)
    SystemVolume.set(original)
    check("restore system volume", abs((SystemVolume.get() ?? -1) - original) < 0.04)
} else {
    print("skip  current output has no volume control")
}
if let original = SystemVolume.get(), NativeVolume.isAvailable {
    // Same calls a slide makes, kept at low volume, then restored.
    func wait(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    /// Seconds until the volume first arrives at `v`; nil if it doesn't, or doesn't stay.
    func arrival(_ v: Double) -> Double? {
        let start = Date()
        var at: Double?
        while Date().timeIntervalSince(start) < 1.3 {
            let there = abs((SystemVolume.get() ?? -1) - v) < 0.009
            if there, at == nil { at = Date().timeIntervalSince(start) } else if !there { at = nil }
            wait(0.01)
        }
        return at
    }
    func report(_ name: String, _ t: Double?) {
        check("system bar: \(name) (\(t.map { "\(Int($0 * 1000)) ms behind" } ?? "never settled"))", (t ?? 9) < 0.4)
    }
    SystemVolume.set(0.1)
    wait(0.3)
    let native = NativeVolume()
    native.begin(volume: 0.1)
    for i in 1...20 { native.move(to: 0.1 + Double(i) * 0.01); wait(0.008) }
    report("fast slide up", arrival(0.3))
    for i in 1...20 { native.move(to: 0.3 - Double(i) * 0.015); wait(0.008) }
    report("fast slide down to 0", arrival(0))
    native.begin(volume: 0)
    native.move(to: 0.25)
    report("jump from 0", arrival(0.25))
    native.move(to: 0.2)
    wait(0.4)
    SystemVolume.set(0.1)
    wait(0.5)
    check("later volume changes are left alone", abs((SystemVolume.get() ?? -1) - 0.1) < 0.02)
    SystemVolume.set(0.02)
    SystemVolume.set(original)
    check("restore system volume again", abs((SystemVolume.get() ?? -1) - original) < 0.04)
} else {
    print("skip  system-bar steps (needs Accessibility permission and a volume control)")
}
do {
    var e = SliderEngine()
    _ = run(&e, at(0.4, 0.1))
    _ = run(&e, at(0.5, 0.1))
    check("late start value keeps earlier movement", abs(e.rebase(from: 0.2, config: base) - 0.3) < 0.001)
    check("slide continues from there", near(run(&e, at(0.6, 0.1)), 0.4))
}
do {
    /// Slides through `xs` in a song of 200 s that was `start` seconds in.
    func back(_ xs: [Double], start: Double, _ c: Config = base) -> Bool {
        var e = SliderEngine()
        _ = run(&e, at(xs[0], 0.1), c)
        _ = e.rebase(from: start / 200, config: c)
        for x in xs.dropFirst() { _ = run(&e, at(x, 0.1), c) }
        return e.pullsBeforeStart(from: start, config: c)
    }
    check("at 0:00, sliding back: previous song", back([0.5, 0.4], start: 0))
    check("just after 0:00: still previous song", back([0.5, 0.4], start: 2))
    check("mid-song, sliding back to 0:00: same song", !back([0.5, 0.1], start: 20))
    check("at 0:00, a small nudge: same song", !back([0.5, 0.47], start: 0))
    check("at 0:00, sliding forward: same song", !back([0.5, 0.6], start: 0))
    check("back, then forward again: same song", !back([0.5, 0.4, 0.45], start: 0))
    var jump = base; jump.mode = .absolute
    check("jump mode: never changes song", !back([0.5, 0.01], start: 0, jump))
}
do {
    func slide(_ xs: [Double]) -> Double { // one frame every 8 ms, then lift
        var e = SliderEngine()
        var t = 100.0
        for x in xs { _ = e.process(touches: at(x, 0.1), held: true, config: base, time: t) { _ in 0.5 }; t += 0.008 }
        _ = e.process(touches: [], held: true, config: base, time: t) { _ in 0.5 }
        return e.velocity(at: t, config: base)
    }
    let flick = (0..<15).map { 0.2 + Double($0) * 0.008 } // 1 pad width per second
    check("flick speed is measured", abs(slide(flick) - 1) < 0.01)
    check("finger resting before lift: no speed", slide(flick + Array(repeating: 0.312, count: 15)) == 0)
    check("slow slide: no glide", Glide(value: 0.5, velocity: 0.2, config: base) == nil)
    func tap(_ xs: [Double], frame: Double) -> Bool {
        var e = SliderEngine()
        var t = 100.0
        for x in xs { _ = e.process(touches: at(x, 0.1), held: true, config: base, time: t) { _ in 0.5 }; t += frame }
        _ = e.process(touches: [], held: true, config: base, time: t) { _ in 0.5 }
        return e.isTap(at: t)
    }
    check("quick touch is a tap", tap([0.5, 0.503, 0.504, 0.502], frame: 0.02))
    check("long touch is not a tap", !tap([0.5, 0.5, 0.5, 0.5], frame: 0.1))
    check("flick is not a tap", !tap([0.5, 0.52, 0.55, 0.6], frame: 0.02))
    check("there and back is not a tap", !tap([0.5, 0.55, 0.5], frame: 0.02))
    var off = base; off.glide = false
    check("glide turned off", Glide(value: 0.5, velocity: 2, config: off) == nil)

    var g = Glide(value: 0.2, velocity: 1, config: base)!
    var gaps: [Double] = [], last = g.value, moving = true
    while moving, gaps.count < 1000 { moving = g.step(1.0 / 60); gaps.append(g.value - last); last = g.value }
    check("glide eases out (ends at \(g.value), \(gaps.count * 1000 / 60) ms)",
          abs(g.value - 0.5) < 0.01 && zip(gaps, gaps.dropFirst()).allSatisfy { $0 > $1 })
    var end = Glide(value: 0.9, velocity: 3, config: base)!
    while end.step(1.0 / 60) {}
    check("glide stops at 100%", end.value == 1)
}
do {
    let source = "https://github.com/a/b/releases/download/"
    func release(_ url: String, _ name: String = "Chrome-1.2.zip") -> Release? {
        Release(json: Data("""
            {"tag_name": "v1.2", "assets": [{"name": "notes.txt", "browser_download_url": "\(source)v1.2/notes.txt"},
             {"name": "\(name)", "browser_download_url": "\(url)", "digest": "sha256:ab12"}]}
            """.utf8), source: source)
    }
    let r = release(source + "v1.2/Chrome-1.2.zip")
    check("update: reads the release", r?.version == "1.2" && r?.sha256 == "ab12" && r?.download.lastPathComponent == "Chrome-1.2.zip")
    check("update: other download sites refused", release("https://example.com/Chrome-1.2.zip") == nil)
    check("update: release without the app ignored", release(source + "v1.2/x.zip", "Source.zip") == nil)
    check("update: newer versions", Release.isNewer("1.1", than: "1.0") && Release.isNewer("1.10", than: "1.9") && Release.isNewer("2", than: "1.9.9"))
    check("update: same or older versions", !Release.isNewer("1.0", than: "1.0.0") && !Release.isNewer("1.0", than: "1.1"))
}
do {
    // Fed 120 frames a second, like the trackpad does.
    var s = FrameStepper(), t = 0.0
    func slide(to travel: Double, seconds: Double) -> [Int] {
        (0..<Int(seconds * 120)).map { _ in t += 1 / 120.0; return s.step(travel: travel, time: t) }.filter { $0 != 0 }
    }
    check("timeline: resting finger, no steps", slide(to: 0.01, seconds: 0.5).isEmpty)
    check("timeline: a small move is one frame", slide(to: 1.0 / 60, seconds: 0.5) == [1])
    check("timeline: trembling doesn't step back", slide(to: 0.5 / 60, seconds: 0.5).isEmpty)
    check("timeline: never too many keys at once", (30...60).contains(slide(to: 3, seconds: 1).count))
    _ = slide(to: 3, seconds: 5)
    check("timeline: catches up, past a full swipe", s.frames == 180)
    check("timeline: goes back", slide(to: -0.5, seconds: 6).allSatisfy { $0 == -1 } && s.frames == -30)
}
do {
    // The browser scripts, run against a stand-in page.
    let js = JSContext()!
    js.evaluateScript("""
        var video = (paused, size, t, d) => ({paused, currentTime: t, duration: d,
            getBoundingClientRect: () => ({width: size, height: size})});
        var ad = video(true, 900, 0, 30), main = video(false, 500, 61.5, 240), live = video(false, 999, 5, Infinity);
        var document = {title: 'My  \\n video', querySelectorAll: () => [ad, live, main]};
        var location = {href: 'https://www.youtube.com/watch?v="x"', hostname: 'www.youtube.com'};
        """)
    let read = js.evaluateScript(MediaPlayer.readScript)?.toString() ?? ""
    check("video: finds the one playing", read == "https://www.youtube.com/watch?v=\"x\"\n61500\n240000\nMy video")
    js.evaluateScript(MediaPlayer.seekScript(id: "https://other", milliseconds: 1000))
    check("video: page changed, no jump", js.evaluateScript("main.currentTime")?.toDouble() == 61.5)
    js.evaluateScript(MediaPlayer.seekScript(id: "https://www.youtube.com/watch?v=\"x\"", milliseconds: 90500))
    check("video: jumps", js.evaluateScript("main.currentTime")?.toDouble() == 90.5)
    js.evaluateScript("main.pause = () => { main.paused = true }; main.play = () => { main.paused = false }")
    let page = "https://www.youtube.com/watch?v=\"x\""
    check("video: page changed, no pause", js.evaluateScript(MediaPlayer.toggleScript(id: "https://other"))?.toString() == ""
        && js.evaluateScript("main.paused")?.toBool() == false)
    check("video: tap pauses", js.evaluateScript(MediaPlayer.toggleScript(id: page))?.toString() == "paused"
        && js.evaluateScript("main.paused")?.toBool() == true)
    check("video: tap plays again", js.evaluateScript(MediaPlayer.toggleScript(id: page))?.toString() == "playing"
        && js.evaluateScript("main.paused")?.toBool() == false)
    js.evaluateScript("location.hostname = 'www.netflix.com'")
    check("video: Netflix left alone", js.evaluateScript(MediaPlayer.readScript)?.toString() == "unsupported")
}
// Read-only, so running the checks never disturbs the music.
let started = Date()
switch MediaPlayer.spotify.current() {
case .success(let s):
    print("      Spotify: \(s.position) of \(s.duration) s, answered in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    check("Spotify song times make sense", s.duration > 5 && s.position >= 0 && s.position <= s.duration + 1)
    var cover: NSImage?
    if let url = s.artworkURL { Artwork.load(url) { cover = $0 } }
    let limit = Date().addingTimeInterval(8)
    while cover == nil, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    check("Spotify cover loads", cover != nil)
case .failure(let f): print("skip  Spotify (\(f))")
}
do {
    let pad = Trackpad { _, _ in }
    let n = pad.start(includeExternal: true)
    check("trackpad starts (\(n) device)", n > 0)
    for s in HapticStrength.allCases {
        check("haptic tick: \(s.rawValue)", pad.tick(s))
        usleep(300_000)
    }
    pad.stop()
}
print(failures == 0 ? "\nAll checks passed" : "\n\(failures) failed")
exit(failures == 0 ? 0 : 1)
