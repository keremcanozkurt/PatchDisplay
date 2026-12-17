import AppKit

/// Owns the virtual screen, the overlay, the stream and the cursor lock.
///
/// Order matters so the user is never left looking at a black screen:
/// 1. nothing is created without Screen Recording permission,
/// 2. the virtual screen is created and the stream started while the layout is still untouched,
/// 3. only when the first frame arrives does the virtual screen become main and the overlay appear.
/// If the stream fails it is restarted alone (the virtual screen stays); after a few failures
/// everything is torn down and the normal layout comes back.
final class Controller {
    private static let maxFailures = 4
    private static let firstFrameTimeout: TimeInterval = 6

    private var virtual: VirtualScreen?
    private var overlay: OverlayWindow?
    private var streamer: Streamer?
    private let cursorLock = CursorLock()
    private var config: Config?
    private var target: CGDirectDisplayID = 0
    private var generation = 0
    private var failures = 0
    private var live = false
    private var arrangePending = false

    var onStatus: ((String) -> Void)?
    var onPermissionMissing: (() -> Void)?
    private(set) var status = "Kapalı" {
        didSet { onStatus?(status); NSLog("PatchDisplay: \(status)") }
    }

    var isRunning: Bool { virtual != nil }

    // MARK: Start / stop

    func start() {
        stop()
        guard let cfg = ConfigStore.read() else { status = "Alan ayarlanmadı"; return }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            status = "Ekran Kaydı izni gerekli"
            onPermissionMissing?()
            return
        }
        guard VirtualScreen.isAvailable else {
            status = "Bu macOS sürümünde sanal ekran API'si yok"
            return
        }

        generation += 1
        let gen = generation
        config = cfg
        target = Displays.resolveTarget(cfg.targetDisplayID)
        failures = 0
        live = false

        guard let v = VirtualScreen(width: cfg.width, height: cfg.height,
                                    refreshRate: cfg.refreshRate, hiDPI: cfg.hiDPI) else {
            status = "Sanal ekran oluşturulamadı"
            return
        }
        virtual = v
        status = "Başlatılıyor…"

        waitUntil(gen: gen, timeout: 5, { [weak self] in self?.virtual?.isOnline ?? false }) { [weak self] ok in
            guard let self, let v = self.virtual else { return }
            guard ok else { self.giveUp("Sanal ekran açılmadı"); return }
            v.ensureMode()
            guard let o = OverlayWindow(target: self.target, config: cfg) else {
                self.giveUp("Hedef ekran bulunamadı")
                return
            }
            self.overlay = o
            self.startStream(gen: gen)
        }
    }

    func stop() {
        generation += 1
        cursorLock.stop()
        streamer?.stop()
        streamer = nil
        overlay?.close()
        overlay = nil
        virtual = nil   // releasing it removes the virtual display; macOS restores the layout
        config = nil
        live = false
        status = "Kapalı"
    }

    private func giveUp(_ reason: String) {
        stop()
        status = "Durduruldu: \(reason)"
    }

    // MARK: Stream

    private func startStream(gen: Int) {
        guard gen == generation, let v = virtual, let o = overlay, let cfg = config else { return }
        streamer?.stop()
        let s = Streamer(layer: o.streamLayer)
        streamer = s
        s.onFirstFrame = { [weak self] in self?.wentLive(gen: gen) }
        s.onStop = { [weak self] reason in self?.streamFailed(gen: gen, reason: reason) }

        let (pw, ph) = v.pixelSize ?? (cfg.width * v.scale, cfg.height * v.scale)
        let displayID = v.id
        Task { @MainActor [weak self] in
            do {
                try await s.start(displayID: displayID, pixelWidth: pw, pixelHeight: ph, fps: cfg.refreshRate)
            } catch {
                self?.streamFailed(gen: gen, reason: error.localizedDescription)
                return
            }
            // A new capture normally delivers a frame right away; if none comes, treat it as a failure.
            DispatchQueue.main.asyncAfter(deadline: .now() + Controller.firstFrameTimeout) { [weak self] in
                guard let self, self.generation == gen, self.streamer === s, s.frames == 0 else { return }
                self.streamFailed(gen: gen, reason: "Görüntü gelmedi")
            }
        }
    }

    private func wentLive(gen: Int) {
        guard gen == generation, let v = virtual, let cfg = config else { return }
        failures = 0
        if !live {
            live = true
            Displays.arrange(virtual: v.id, target: target)
            overlay?.show()
            if cfg.lockCursor { cursorLock.start(virtual: v.id, target: target) }
        }
        status = "Çalışıyor (\(cfg.width)×\(cfg.height))"
    }

    private func streamFailed(gen: Int, reason: String) {
        guard gen == generation else { return }
        streamer?.stop()
        streamer = nil
        failures += 1
        NSLog("PatchDisplay: stream hatası \(failures)/\(Controller.maxFailures): \(reason)")
        guard failures < Controller.maxFailures else { giveUp(reason); return }
        let delay = pow(2.0, Double(failures))   // 2, 4, 8 s
        status = "\(reason) — \(Int(delay)) sn sonra yeniden deneniyor"
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.startStream(gen: gen)
        }
    }

    /// After wake the system often stops capture; restart the stream only, keep the virtual screen.
    func restartStreamAfterWake() {
        guard isRunning, live else { return }
        failures = 0
        startStream(gen: generation)
    }

    // MARK: Display changes

    func screensChanged() {
        guard isRunning else { return }
        if !Displays.physical().contains(target) { giveUp("Hedef ekran ayrıldı"); return }
        overlay?.reposition()
        guard live, !arrangePending, let v = virtual, !Displays.isArranged(virtual: v.id, target: target) else { return }
        // Debounced: our own arrange also posts a change notification.
        arrangePending = true
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.arrangePending = false
            guard self.generation == gen, let v = self.virtual,
                  !Displays.isArranged(virtual: v.id, target: self.target) else { return }
            Displays.arrange(virtual: v.id, target: self.target)
            self.overlay?.reposition()
        }
    }

    // MARK: Helpers

    /// Polls `check` every 0.1 s until it is true or `timeout` passes; stops early if a newer start/stop happened.
    private func waitUntil(gen: Int, timeout: TimeInterval, _ check: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func tick() {
            guard gen == generation else { return }
            if check() { then(true); return }
            if Date() > deadline { then(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick)
        }
        tick()
    }
}
