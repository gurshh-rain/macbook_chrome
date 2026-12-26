import AppKit
import os

/// One slide through a song or video. The player answers a moment after it begins.
private final class MediaSlide {
    let device: Int
    let target: SliderTarget
    let config: Config
    let began = Date()
    var item: MediaItem?
    var fraction: Double? // where to jump when the finger lifts
    var moved = false
    var ended = false
    var tapped = false
    var caughtGlide = false
    var goesBack = false // lifting now plays the previous song
    var velocity = 0.0 // when the finger lifted

    init(device: Int, target: SliderTarget, config: Config) {
        self.device = device
        self.target = target
        self.config = config
        moved = config.mode == .absolute
    }
}

/// Wires trackpad frames to the engine, volume, HUD and cursor.
public final class Controller {
    private let settings: Settings
    private let hud = HUD()
    private let pointer = PointerGuard()
    private let clicks = PointerGuard() // for double taps
    private let native = NativeVolume()
    private let log = Logger(subsystem: "local.padslider", category: "volume-bar")
    private var usingNative = false // fixed for the length of a slide
    private var trackpad: Trackpad!
    private var watchdog: Timer?

    // Main thread only.
    private var engines: [Int: SliderEngine] = [:]
    private var doubleTaps: [Int: DoubleTap] = [:]
    private var activeDevice: Int?
    private var activeTarget = SliderTarget.volume // of the current slide or glide
    private var lastFrame = Date()
    private var lastTick = 0
    private var lastLevel: Double? // last volume or brightness set in this slide
    private let clipboard = ClipboardHistory()
    private var clips: [Clip] = [] // as they were when the slide began
    private var clipIndex: Int? // nil until the finger has moved
    private var media: MediaSlide?
    private var diff: Diff?
    private var diffToOpen: (step: DiffStep, root: String)? // what a tap opens
    private var diffPosition = 0.0 // kept, so the next slide goes on from there
    private var editor: VideoEditor? // whose playhead is being moved
    private var stepper = FrameStepper()
    private var glide: Glide?
    private var glideTimer: Timer?
    private var artworkURL: URL? // cover the bar should be showing
    private let mediaQueue = DispatchQueue(label: "media", qos: .userInitiated)

    // Shared with the trackpad thread.
    private let lock = NSLock()
    private var sharedConfig: Config
    private var heldDevices: Set<Int> = []

    public init(settings: Settings) {
        self.settings = settings
        sharedConfig = settings.config
        trackpad = Trackpad { [weak self] in self?.frame(device: $0, touches: $1) }
    }

    public func start() {
        settings.onChange = { [weak self] in self?.apply($0) }
        if settings.config.uses(.volume), settings.config.showHUD,
           settings.config.hudStyle == .system, !NativeVolume.isAvailable {
            PointerGuard.requestAccess()
        }
        log.notice("launch: accessibility allowed = \(NativeVolume.isAvailable, privacy: .public)")
        restartTrackpad()
        watchClipboard(settings.config)
        // The framework stops delivering frames after sleep, so reconnect on wake.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.restartTrackpad() }
        }
    }

    public func stop() {
        finish()
        endGlide()
        trackpad.stop()
    }

    public func restartTrackpad() {
        finish()
        endGlide()
        engines = [:]
        doubleTaps = [:]
        clicks.end()
        lock.withLock { heldDevices = [] }
        if settings.config.enabled {
            trackpad.start(includeExternal: settings.config.externalTrackpads)
        } else {
            trackpad.stop()
        }
    }

    private func apply(_ new: Config) {
        let old = lock.withLock { () -> Config in
            defer { sharedConfig = new }
            return sharedConfig
        }
        if old.enabled != new.enabled || old.externalTrackpads != new.externalTrackpads { restartTrackpad() }
        if new.strips != old.strips {
            finish()
            endGlide()
        }
        watchClipboard(new)
        if new.uses(.clipboard), !old.uses(.clipboard), ClipboardHistory.access() == .notAsked {
            ClipboardHistory.requestAccess()
        }
        for target in SliderTarget.allCases where target.isMedia && new.uses(target) && !old.uses(target) {
            // Contact the player now, so macOS asks for permission here and not mid-slide.
            fetch(target) { _ in }
        }
        if new.haptics, new.enabled, old.hapticStrength != new.hapticStrength || !old.haptics {
            trackpad.tick(new.hapticStrength) // let the user feel the choice
        }
        if new.showHUD, new.hudStyle == .custom, old.hudStyle != .custom || old.hudPosition != new.hudPosition || old.hudGlass != new.hudGlass || old.tintHex != new.tintHex || !old.showHUD {
            hud.show(SystemVolume.get().map { .level(.volume, $0) } ?? .unavailable(.volume), config: new)
            hud.hide(after: 1)
        }
    }

    /// Trackpad thread. Normal pointing never reaches the main thread: frames are
    /// forwarded only while the key is held, plus one more when it is released.
    private func frame(device: Int, touches: () -> [Touch]) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let held: Bool? = lock.withLock {
            let held = sharedConfig.modifiersHeld(flags)
            let was = heldDevices.contains(device)
            if held { heldDevices.insert(device) } else { heldDevices.remove(device) }
            return held || was ? held : nil
        }
        guard let held else { return }
        let touches = touches()
        let time = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { self.process(device: device, touches: touches, held: held, time: time) }
    }

    func process(device: Int, touches: [Touch], held: Bool, time: Double) {
        var config = settings.config
        guard config.enabled, activeDevice == nil || activeDevice == device else { return }
        lastFrame = Date()
        var engine = engines[device] ?? SliderEngine()
        let target = engine.isActive ? engine.strip.target : touches.first.flatMap(config.strip)?.target
        // Lifting picks a clip and tapping opens a file, so a mere touch must not jump to another.
        // A timeline has no known length, so there is no position to jump to either.
        if target == .clipboard || target == .diff || target == .timeline { config.mode = .relative }
        let events = engine.process(touches: touches, held: held, config: config, time: time) { target in
            guard !target.isMedia, target != .timeline else { return 0.5 } // corrected by rebase, or not used
            let gliding = self.activeTarget == target ? self.glide?.value : nil
            return gliding ?? (target == .diff ? self.diffPosition : target == .clipboard ? 0 : Self.level(of: target)) ?? 0
        }
        engines[device] = engine
        for event in events {
            switch event {
            case .began: begin(device, engine.strip.target, config)
            case .changed(let v): change(v, config)
            // Only a lifted finger glides. Letting go of the key stops right there.
            case .ended: finish(velocity: held ? engine.velocity(at: time, config: config) : 0,
                                 tap: held && engine.isTap(at: time))
            }
        }
        if activeDevice != nil {
            updateGoesBack()
            updateTimeline(config, time)
            if config.freezeCursor { pointer.hold() }
        }
        detectDoubleTap(device, touches, held, config, time)
    }

    private static func level(of target: SliderTarget) -> Double? {
        target == .volume ? SystemVolume.get() : Brightness.get(target)
    }

    private func detectDoubleTap(_ device: Int, _ touches: [Touch], _ held: Bool, _ config: Config, _ time: Double) {
        var taps = doubleTaps[device] ?? DoubleTap()
        let wasSecond = taps.isSecond
        let done = taps.process(touches: touches, held: held, config: config, time: time)
        doubleTaps[device] = taps
        if taps.isSecond, !wasSecond {
            // With "tap to click" on, keep the two taps from double-clicking what is under the cursor.
            clicks.begin(freeze: false, blockClicks: true)
        } else if wasSecond, !taps.isSecond {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, !self.doubleTaps.values.contains(where: \.isSecond) else { return }
                self.clicks.end()
            }
        }
        guard done else { return }
        let problem = Screenshot.take(config.doubleTap)
        log.notice("double tap: \(problem.map { "\($0)" } ?? "screenshot", privacy: .public)")
        switch problem {
        case nil: if config.haptics { trackpad.tick(config.hapticStrength, device: device) }
        case .notAllowed: complain("Screenshots need Accessibility permission. See this app’s Settings.", config)
        case .turnedOff: complain("This screenshot shortcut is off in Keyboard settings", config)
        }
    }

    private func complain(_ text: String, _ config: Config) {
        hud.show(.message(text, icon: "exclamationmark.triangle.fill"), config: config)
        hud.hide(after: 2.5)
    }

    private func begin(_ device: Int, _ target: SliderTarget, _ config: Config) {
        if target != activeTarget { endGlide() } // let the other strip finish its jump
        let stopsGlide = glide != nil
        let caught = catchGlide()
        activeDevice = device
        activeTarget = target
        media = nil
        lastLevel = nil
        pointer.begin(freeze: config.freezeCursor, blockClicks: config.blockClicks)
        usingNative = false
        if target.isMedia { beginMedia(device, config, caught) }
        else if target == .volume { beginVolume(config) }
        else if target == .diff { beginDiff(config, stopsGlide: stopsGlide) }
        else if target == .clipboard { beginClipboard(config) }
        else if target == .timeline { beginTimeline(config) }
        else { beginBrightness(target, config) }
        // Never leave the cursor frozen if the trackpad goes quiet mid-slide.
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            let held = self.settings.config.modifiersHeld(CGEventSource.flagsState(.combinedSessionState))
            if !held || Date().timeIntervalSince(self.lastFrame) > 2 { self.finish() }
        }
    }

    private func beginVolume(_ config: Config) {
        let v = SystemVolume.get()
        lastTick = Int((v ?? 0) * 10)
        // Without permission, or with an output macOS can't adjust, use the app's own bar.
        usingNative = config.showHUD && config.hudStyle == .system && v != nil && NativeVolume.isAvailable
        log.notice("slide: macOS bar = \(self.usingNative, privacy: .public)")
        if usingNative { native.begin(volume: v ?? 0) }
        else if config.showHUD { hud.show(v.map { .level(.volume, $0) } ?? .unavailable(.volume), config: config) }
    }

    private func beginBrightness(_ target: SliderTarget, _ config: Config) {
        let v = Brightness.get(target)
        lastTick = Int((v ?? 0) * 10)
        if config.showHUD { hud.show(v.map { .level(target, $0) } ?? .unavailable(target), config: config) }
    }

    // MARK: Code changes

    private func beginDiff(_ config: Config, stopsGlide: Bool) {
        // Only what was already in view, so that a stray tap opens nothing.
        diffToOpen = nil
        if hud.isShowingDiff, !stopsGlide, let diff, !diff.steps.isEmpty {
            diffToOpen = (diff.steps[Diff.index(diffPosition, of: diff.steps.count)], diff.root)
        }
        showDiff(config)
        let began = Date()
        mediaQueue.async {
            let result = Diff.load()
            DispatchQueue.main.async {
                let isNews = (try? result.get()) != self.diff || self.diff == nil
                self.diff = try? result.get()
                // Drop answers for an older slide, or ones held up by a permission prompt.
                guard isNews, self.activeTarget == .diff, Date().timeIntervalSince(began) < 3 else { return }
                if case .failure(let failure) = result {
                    self.hud.show(.message(failure == .noProject ? "No Claude Code project with git found" : "Git didn’t answer",
                                           icon: "exclamationmark.triangle.fill"), config: config)
                } else {
                    self.showDiff(config)
                }
                if self.activeDevice == nil, self.glide == nil { self.hud.hide(after: self.hideDelay) }
            }
        }
    }

    private func openDiff(_ step: DiffStep, _ root: String, _ config: Config) {
        DispatchQueue.global(qos: .userInitiated).async {
            let problem = Diff.open(step, in: root)
            DispatchQueue.main.async {
                self.log.notice("diff: opened = \(problem == nil, privacy: .public)")
                switch problem {
                case nil: break
                case .noEditor: self.complain("VS Code isn’t installed", config)
                case .fileGone: self.complain("That file has been deleted", config)
                case .failed: self.complain("VS Code didn’t open the file", config)
                }
            }
        }
    }

    /// Shown even with the bar turned off, as there is nothing else to this slider.
    private func showDiff(_ config: Config) {
        guard let diff else {
            return hud.show(.message("Looking for changes…", icon: SliderTarget.diff.symbol), config: config)
        }
        guard !diff.steps.isEmpty else {
            return hud.show(.message("No uncommitted changes in \(diff.project)", icon: "checkmark.circle.fill"), config: config)
        }
        let i = Diff.index(diffPosition, of: diff.steps.count)
        hud.show(.diff(diff.steps[i], index: i, count: diff.steps.count), config: config)
    }

    /// Code takes longer to read than a volume.
    private var hideDelay: Double { activeTarget == .diff ? 1.5 : 0.7 }

    // MARK: Timeline

    private func beginTimeline(_ config: Config) {
        stepper = FrameStepper()
        editor = AXIsProcessTrusted() ? VideoEditor.inFront() : nil
        log.notice("timeline: editor = \(self.editor != nil, privacy: .public)")
        if editor != nil { showTimeline(config) }
        else if AXIsProcessTrusted() { complain("Open a video editor to move through its timeline", config) }
        else { complain("The timeline needs Accessibility permission. See this app’s Settings.", config) }
    }

    /// Follows the finger's whole movement, as the slider's own value stops at 0 and 1.
    private func updateTimeline(_ config: Config, _ time: Double) {
        guard activeTarget == .timeline, let editor, let device = activeDevice, let engine = engines[device] else { return }
        let step = stepper.step(travel: engine.travel, time: time)
        guard step != 0 else { return }
        guard editor.step(forward: step > 0) else { return self.editor = nil }
        showTimeline(config)
        playTick(config)
    }

    private func showTimeline(_ config: Config) {
        guard config.showHUD, let editor else { return }
        let n = abs(stepper.frames)
        hud.show(.message(n == 0 ? editor.name : "\(n) \(n == 1 ? "frame" : "frames") \(stepper.frames > 0 ? "forward" : "back")",
                          icon: SliderTarget.timeline.symbol), config: config)
    }

    // MARK: Clipboard

    /// Copies are only recorded while a strip is there to use them.
    private func watchClipboard(_ config: Config) {
        if config.enabled, config.uses(.clipboard) { clipboard.start() } else { clipboard.stop() }
    }

    private func beginClipboard(_ config: Config) {
        clipboard.update()
        clips = clipboard.clips
        clipIndex = nil
        showClip(0, config)
    }

    /// Shown even with the bar turned off, as there is no other way to see what is picked.
    private func showClip(_ i: Int, _ config: Config) {
        if clips.indices.contains(i) {
            hud.show(.clip(clips[i], index: i, count: clips.count, isCurrent: clips[i].id == clipboard.current), config: config)
        } else if ClipboardHistory.access() == .allowed {
            hud.show(.message("Nothing copied yet", icon: SliderTarget.clipboard.symbol), config: config)
        } else {
            hud.show(.message("Reading the clipboard isn’t allowed yet. See this app’s Settings.",
                              icon: "exclamationmark.triangle.fill"), config: config)
        }
    }

    private func pickClip(_ config: Config) {
        if let i = clipIndex, clips.indices.contains(i), clips[i].id != clipboard.current {
            let ok = clipboard.select(clips[i])
            log.notice("clipboard: picked \(i, privacy: .public), ok = \(ok, privacy: .public)")
            showClip(i, config) // now with a check mark
        }
        clipIndex = nil
        hud.hide(after: clips.isEmpty ? 2.5 : 1)
    }

    // MARK: Songs and videos

    private func fetch(_ target: SliderTarget, then: @escaping (Result<MediaItem, MediaFailure>) -> Void) {
        let players = target == .spotify ? [.spotify] : MediaPlayer.videoCandidates()
        mediaQueue.async {
            let result = target == .spotify ? MediaPlayer.spotify.current() : MediaPlayer.firstItem(in: players)
            DispatchQueue.main.async { then(result) }
        }
    }

    private func beginMedia(_ device: Int, _ config: Config, _ caught: MediaItem?) {
        let slide = MediaSlide(device: device, target: activeTarget, config: config)
        media = slide
        if let caught {
            slide.caughtGlide = true
            slide.moved = true // the jump it was gliding towards hasn't been made yet
            return loaded(.success(caught), slide)
        }
        fetch(slide.target) { [weak self] in self?.loaded($0, slide) }
    }

    private func loaded(_ result: Result<MediaItem, MediaFailure>, _ slide: MediaSlide) {
        // Drop answers for an older slide, or ones held up by a permission prompt.
        guard media === slide, Date().timeIntervalSince(slide.began) < 3 else { return }
        let delay = Int(Date().timeIntervalSince(slide.began) * 1000)
        switch result {
        case .success(let item):
            log.notice("media: ready after \(delay, privacy: .public) ms")
            slide.item = item
            showArtwork(item.artworkURL)
            slide.fraction = engines[slide.device]?
                .rebase(from: min(1, max(0, item.position / item.duration)), config: slide.config)
            lastTick = Int((slide.fraction ?? 0) * 10)
            showMedia(slide)
            updateGoesBack()
            guard slide.ended else { return }
            // The finger was quicker than the player.
            if !slide.tapped { release(slide) } else if slide.target == .video { togglePlayback(slide) }
        case .failure(let failure):
            log.notice("media: \(String(describing: failure), privacy: .public)")
            // A tap can still start Spotify when it has no current song.
            if slide.tapped, slide.target == .spotify, case .nothingPlaying = failure { return }
            media = nil
            // Shown even with the bar turned off, or the slider would just seem dead.
            hud.show(.message(failure.message, icon: "exclamationmark.triangle.fill"), config: slide.config)
            hud.hide(after: 2.5)
        }
    }

    private func showArtwork(_ url: URL?) {
        artworkURL = url
        hud.setArtwork(Artwork.cached(url)) // never the previous song's cover
        guard let url else { return }
        Artwork.load(url) { [weak self] image in
            guard let self, self.artworkURL == url else { return }
            self.hud.setArtwork(image)
        }
    }

    /// The slider itself stops at 0:00, so pulling on from there is followed here.
    private func updateGoesBack() {
        guard let media, media.target == .spotify, let item = media.item, let engine = engines[media.device] else { return }
        let back = engine.pullsBeforeStart(from: item.position, config: media.config)
        guard back != media.goesBack else { return }
        media.goesBack = back
        showMedia(media)
        if back, media.config.haptics, activeDevice != nil { trackpad.tick(media.config.hapticStrength, device: activeDevice) }
    }

    private func goBack(_ slide: MediaSlide, _ item: MediaItem) {
        mediaQueue.async {
            let previous = MediaPlayer.previousTrack(before: item)
            DispatchQueue.main.async {
                self.log.notice("previous song: \(previous != nil, privacy: .public)")
                guard self.media === slide else { return } // a newer touch owns the bar
                self.media = nil
                slide.goesBack = false
                if let previous {
                    slide.item = previous
                    slide.fraction = min(1, max(0, previous.position / previous.duration))
                    self.showArtwork(previous.artworkURL)
                    self.showMedia(slide)
                } else if slide.config.showHUD {
                    self.hud.show(.message("No previous song", icon: "backward.end.fill"), config: slide.config)
                }
                self.hud.hide(after: 1.5)
            }
        }
    }

    private func showMedia(_ slide: MediaSlide, badge: String? = nil) {
        guard slide.config.showHUD, let item = slide.item, let fraction = slide.fraction else { return }
        hud.show(.media(icon: slide.target == .spotify ? "music.note" : "play.rectangle.fill",
                        name: item.name, subtitle: item.subtitle, position: fraction * item.duration, duration: item.duration),
                 badge: badge ?? (slide.goesBack ? "backward.end.fill" : nil), config: slide.config)
    }

    private func togglePlayback(_ slide: MediaSlide) {
        let video = slide.target == .video ? slide.item : nil
        mediaQueue.async {
            let playing: Bool?
            if let video { playing = MediaPlayer.togglePlayback(video) } else { playing = MediaPlayer.togglePlayback() }
            DispatchQueue.main.async {
                self.log.notice("tap: playing = \(playing.map(String.init) ?? "failed", privacy: .public)")
                guard self.media === slide else { return } // a newer touch owns the bar
                self.media = nil
                if let playing { self.showMedia(slide, badge: playing ? "play.fill" : "pause.fill") }
                self.hud.hide(after: 1)
            }
        }
    }

    /// The finger is up: change song, glide on if it was a flick, or jump now.
    private func release(_ slide: MediaSlide) {
        if slide.goesBack, let item = slide.item { return goBack(slide, item) }
        if !startGlide(from: slide.fraction ?? 0, velocity: slide.velocity, slide.config) { commit(slide) }
    }

    private func commit(_ slide: MediaSlide) {
        media = nil
        if slide.moved, let item = slide.item, let fraction = slide.fraction {
            mediaQueue.async { MediaPlayer.seek(item, to: fraction * item.duration) }
        }
        hud.hide(after: 0.7)
    }

    // MARK: Gliding

    private func startGlide(from value: Double, velocity: Double, _ config: Config) -> Bool {
        guard let new = Glide(value: value, velocity: velocity, config: config) else { return false }
        glide = new
        var last = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            guard let self, var g = self.glide else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let moving = g.step(now - last)
            last = now
            self.glide = g
            self.change(g.value, config)
            if !moving { self.endGlide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        glideTimer = timer
        return true
    }

    private func endGlide() {
        guard glide != nil else { return }
        glideTimer?.invalidate()
        glideTimer = nil
        glide = nil
        if let media { commit(media) } else if !usingNative { hud.hide(after: hideDelay) }
    }

    /// A new touch stops the glide. Returns the song or video at the time it had reached.
    private func catchGlide() -> MediaItem? {
        guard glide != nil else { return nil }
        glideTimer?.invalidate()
        glideTimer = nil
        glide = nil
        guard let media, var item = media.item, let fraction = media.fraction else { return nil }
        item.position = fraction * item.duration
        return item
    }

    /// The same distance for each clip, however many there are.
    private static func clipStep(_ v: Double) -> Int { Int(v * Double(ClipboardHistory.limit)) }

    private func change(_ value: Double, _ config: Config) {
        guard activeTarget != .timeline else { return } // see updateTimeline
        var v = value
        if !activeTarget.isMedia {
            // A resting finger still trembles. Leave out changes too small to hear or see.
            v = (v * 1000).rounded() / 1000
            guard v != lastLevel else { return }
            lastLevel = v
        }
        let ok: Bool
        if activeTarget.isMedia {
            // Only preview here. Seeking on every frame would make playback stutter.
            guard let media else { return }
            media.moved = true
            guard media.item != nil else { return }
            media.fraction = v
            showMedia(media)
            ok = true
        } else if usingNative {
            ok = true
            native.move(to: v)
        } else if activeTarget == .diff {
            diffPosition = v
            ok = diff?.steps.isEmpty == false
            if ok { showDiff(config) }
        } else if activeTarget == .clipboard {
            let i = min(clips.count - 1, Self.clipStep(v))
            clipIndex = i
            ok = !clips.isEmpty
            if ok { showClip(i, config) }
        } else {
            ok = activeTarget == .volume ? SystemVolume.set(v) : Brightness.set(activeTarget, v)
            if config.showHUD { hud.show(ok ? .level(activeTarget, v) : .unavailable(activeTarget), config: config) }
        }
        // One tick per change of code or clip, or else one every 10%.
        let tick = activeTarget == .diff ? Diff.index(v, of: diff?.steps.count ?? 0)
            : activeTarget == .clipboard ? min(clips.count - 1, Self.clipStep(v))
            : v >= 1 ? 11 : v <= 0 ? -1 : Int(v * 10)
        if tick != lastTick {
            lastTick = tick
            if ok { playTick(config) }
        }
    }

    private func playTick(_ config: Config) {
        // Fall back to the gentler public API if the actuator is unavailable.
        if config.haptics, activeDevice != nil, !trackpad.tick(config.hapticStrength, device: activeDevice) {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    private func finish(velocity: Double = 0, tap: Bool = false) {
        guard let device = activeDevice else { return }
        activeDevice = nil
        log.notice("lift: velocity \(velocity, privacy: .public), tap \(tap, privacy: .public)")
        _ = engines[device]?.end()
        watchdog?.invalidate()
        watchdog = nil
        pointer.end()
        if let media {
            media.ended = true
            media.velocity = velocity
            // With "jumps to finger position" a tap already means "go here".
            media.tapped = tap && media.config.mode == .relative && !media.caughtGlide
            if media.tapped {
                // Which video it is may not be known yet. `loaded` takes over then.
                if media.target == .spotify || media.item != nil { togglePlayback(media) }
            } else if media.item != nil { release(media) }
        } else if activeTarget == .diff, tap, let (step, root) = diffToOpen {
            openDiff(step, root, settings.config)
            hud.hide(after: 0.3)
        } else if activeTarget == .clipboard {
            pickClip(settings.config) // no gliding on: what was showing is what you get
        } else if activeTarget == .timeline {
            hud.hide(after: editor == nil ? 2.5 : hideDelay) // nor here, to stop on the right frame
            editor = nil
        } else if !activeTarget.isMedia,
                  !startGlide(from: engines[device]?.value ?? 0, velocity: velocity, settings.config), !usingNative {
            hud.hide(after: hideDelay)
        }
    }
}
