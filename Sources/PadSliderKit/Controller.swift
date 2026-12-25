import AppKit
import os

/// One slide through a song or video. The player answers a moment after it begins.
private final class MediaSlide {
    let device: Int
    let config: Config
    let began = Date()
    var item: MediaItem?
    var fraction: Double? // where to jump when the finger lifts
    var moved = false
    var ended = false

    init(device: Int, config: Config) {
        self.device = device
        self.config = config
        moved = config.mode == .absolute
    }
}

/// Wires trackpad frames to the engine, volume, HUD and cursor.
public final class Controller {
    private let settings: Settings
    private let hud = HUD()
    private let pointer = PointerGuard()
    private let native = NativeVolume()
    private let log = Logger(subsystem: "local.padslider", category: "volume-bar")
    private var usingNative = false // fixed for the length of a slide
    private var trackpad: Trackpad!
    private var watchdog: Timer?

    // Main thread only.
    private var engines: [Int: SliderEngine] = [:]
    private var activeDevice: Int?
    private var lastFrame = Date()
    private var lastTick = 0
    private var media: MediaSlide?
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
        if settings.config.target == .volume, settings.config.showHUD,
           settings.config.hudStyle == .system, !NativeVolume.isAvailable {
            PointerGuard.requestAccess()
        }
        log.notice("launch: accessibility allowed = \(NativeVolume.isAvailable, privacy: .public)")
        restartTrackpad()
        // The framework stops delivering frames after sleep, so reconnect on wake.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.restartTrackpad() }
        }
    }

    public func stop() {
        finish()
        trackpad.stop()
    }

    public func restartTrackpad() {
        finish()
        engines = [:]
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
        if new.target != old.target { finish() }
        if new.target != old.target, new.target != .volume {
            // Contact the player now, so macOS asks for permission here and not mid-slide.
            fetch(new.target) { _ in }
        }
        if new.haptics, new.enabled, old.hapticStrength != new.hapticStrength || !old.haptics {
            trackpad.tick(new.hapticStrength) // let the user feel the choice
        }
        if new.showHUD, new.hudStyle == .custom, old.hudStyle != .custom || old.hudPosition != new.hudPosition || old.tintHex != new.tintHex || !old.showHUD {
            hud.show(SystemVolume.get().map { .volume($0) } ?? .noVolume, config: new)
            hud.hide(after: 1)
        }
    }

    /// Trackpad thread. Normal pointing never reaches the main thread: frames are
    /// forwarded only while the key is held, plus one more when it is released.
    private func frame(device: Int, touches: [Touch]) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let held: Bool? = lock.withLock {
            let held = sharedConfig.modifiersHeld(flags)
            let was = heldDevices.contains(device)
            if held { heldDevices.insert(device) } else { heldDevices.remove(device) }
            return held || was ? held : nil
        }
        guard let held else { return }
        DispatchQueue.main.async { self.process(device: device, touches: touches, held: held) }
    }

    private func process(device: Int, touches: [Touch], held: Bool) {
        let config = settings.config
        guard config.enabled, activeDevice == nil || activeDevice == device else { return }
        lastFrame = Date()
        var engine = engines[device] ?? SliderEngine()
        let events = engine.process(touches: touches, held: held, config: config) {
            config.target == .volume ? SystemVolume.get() ?? 0 : 0.5 // media: corrected by rebase
        }
        engines[device] = engine
        for event in events {
            switch event {
            case .began: begin(device, config)
            case .changed(let v): change(v, config)
            case .ended: finish()
            }
        }
        if activeDevice != nil, config.freezeCursor { pointer.hold() }
    }

    private func begin(_ device: Int, _ config: Config) {
        activeDevice = device
        media = nil
        pointer.begin(freeze: config.freezeCursor, blockClicks: config.blockClicks)
        usingNative = false
        if config.target == .volume { beginVolume(config) } else { beginMedia(device, config) }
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
        else if config.showHUD { hud.show(v.map { .volume($0) } ?? .noVolume, config: config) }
    }

    // MARK: Songs and videos

    private func fetch(_ target: SliderTarget, then: @escaping (Result<MediaItem, MediaFailure>) -> Void) {
        let players = target == .spotify ? [.spotify] : MediaPlayer.videoCandidates()
        mediaQueue.async {
            let result = target == .spotify ? MediaPlayer.spotify.current() : MediaPlayer.firstItem(in: players)
            DispatchQueue.main.async { then(result) }
        }
    }

    private func beginMedia(_ device: Int, _ config: Config) {
        let slide = MediaSlide(device: device, config: config)
        media = slide
        fetch(config.target) { [weak self] in self?.loaded($0, slide) }
    }

    private func loaded(_ result: Result<MediaItem, MediaFailure>, _ slide: MediaSlide) {
        // Drop answers for an older slide, or ones held up by a permission prompt.
        guard media === slide, Date().timeIntervalSince(slide.began) < 3 else { return }
        let delay = Int(Date().timeIntervalSince(slide.began) * 1000)
        switch result {
        case .success(let item):
            log.notice("media: ready after \(delay, privacy: .public) ms")
            slide.item = item
            slide.fraction = engines[slide.device]?
                .rebase(from: min(1, max(0, item.position / item.duration)), config: slide.config)
            lastTick = Int((slide.fraction ?? 0) * 10)
            showMedia(slide)
            if slide.ended { commit(slide) } // a quick flick that finished first
        case .failure(let failure):
            log.notice("media: \(String(describing: failure), privacy: .public)")
            media = nil
            // Shown even with the bar turned off, or the slider would just seem dead.
            hud.show(.message(failure.message, icon: "exclamationmark.triangle.fill"), config: slide.config)
            hud.hide(after: 2.5)
        }
    }

    private func showMedia(_ slide: MediaSlide) {
        guard slide.config.showHUD, let item = slide.item, let fraction = slide.fraction else { return }
        hud.show(.media(icon: slide.config.target == .spotify ? "music.note" : "play.rectangle.fill",
                        name: item.name, position: fraction * item.duration, duration: item.duration),
                 config: slide.config)
    }

    private func commit(_ slide: MediaSlide) {
        media = nil
        if slide.moved, let item = slide.item, let fraction = slide.fraction {
            mediaQueue.async { MediaPlayer.seek(item, to: fraction * item.duration) }
        }
        hud.hide(after: 0.7)
    }

    private func change(_ v: Double, _ config: Config) {
        let ok: Bool
        if config.target != .volume {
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
        } else {
            ok = SystemVolume.set(v)
            if config.showHUD { hud.show(ok ? .volume(v) : .noVolume, config: config) }
        }
        let tick = v >= 1 ? 11 : v <= 0 ? -1 : Int(v * 10)
        if tick != lastTick {
            lastTick = tick
            // Fall back to the gentler public API if the actuator is unavailable.
            if config.haptics, ok, !trackpad.tick(config.hapticStrength, device: activeDevice) {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }

    private func finish() {
        guard let device = activeDevice else { return }
        activeDevice = nil
        _ = engines[device]?.end()
        watchdog?.invalidate()
        watchdog = nil
        pointer.end()
        if let media {
            media.ended = true
            if media.item != nil { commit(media) }
        } else if !usingNative, settings.config.target == .volume {
            hud.hide(after: 0.7)
        }
    }
}
