import AppKit
import ServiceManagement

final class Controller {
    private var virtual: VirtualScreen?
    private var overlay: OverlayWindow?
    private var streamer: Streamer?
    private let cursorLock = CursorLock()
    private var generation = 0
    var onStatus: ((String) -> Void)?
    private(set) var status = "Kapalı" { didSet { onStatus?(status); NSLog("PatchDisplay: durum: \(status)") } }

    func start() {
        stop()
        generation += 1
        let gen = generation

        guard let cfg = ConfigStore.read() else {
            status = "Alan ayarlanmadı"
            return
        }
        let target = Displays.resolveTarget(cfg.targetDisplayID)

        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }

        guard let v = VirtualScreen(width: cfg.width, height: cfg.height,
                                    refreshRate: cfg.refreshRate, hiDPI: cfg.hiDPI) else {
            status = "Sanal ekran oluşturulamadı"
            return
        }
        virtual = v
        status = "Başlatılıyor…"

        // The new display needs a moment before its modes and position can be set.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.generation == gen else { return }
            v.selectMode()
            Displays.arrange(virtual: v.id, target: target)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.generation == gen else { return }
                self.attach(virtual: v, target: target, config: cfg, gen: gen)
            }
        }
    }

    private func attach(virtual v: VirtualScreen, target: CGDirectDisplayID, config cfg: Config, gen: Int) {
        guard let o = OverlayWindow(target: target, config: cfg) else {
            status = "Hedef ekran bulunamadı"
            return
        }
        overlay = o
        let s = Streamer(layer: o.streamLayer)
        s.onStop = { [weak self] in
            guard let self, self.generation == gen else { return }
            self.status = "Stream durdu, yeniden başlatılıyor…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.generation == gen else { return }
                self.start()
            }
        }
        streamer = s
        if cfg.lockCursor { cursorLock.start(virtual: v.id, target: target) }

        startStream(s, virtual: v, config: cfg, gen: gen, attempt: 1)
    }

    /// Retries every 3 s until capture starts, so granting the permission needs no manual restart.
    private func startStream(_ s: Streamer, virtual v: VirtualScreen, config cfg: Config, gen: Int, attempt: Int) {
        Task { @MainActor in
            do {
                try await s.start(displayID: v.id, pixelWidth: cfg.width * v.scale,
                                  pixelHeight: cfg.height * v.scale, fps: cfg.refreshRate)
                if self.generation == gen { self.status = "Çalışıyor (\(cfg.width)×\(cfg.height))" }
            } catch {
                guard self.generation == gen else { return }
                let ns = error as NSError
                NSLog("PatchDisplay: stream başlamadı (deneme \(attempt), izin: \(CGPreflightScreenCaptureAccess())): \(ns.domain) \(ns.code) \(ns.localizedDescription)")
                self.status = CGPreflightScreenCaptureAccess()
                    ? "Stream hatası, tekrar deneniyor: \(ns.localizedDescription)"
                    : "Ekran Kaydı izni bekleniyor…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    guard self.generation == gen else { return }
                    self.startStream(s, virtual: v, config: cfg, gen: gen, attempt: attempt + 1)
                }
            }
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
        status = "Kapalı"
    }

    func screensChanged() { overlay?.reposition() }
    var isRunning: Bool { virtual != nil }
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = Controller()
    private let editor = RegionEditor()
    private let screenMenu = NSMenu()
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Kapalı", action: nil, keyEquivalent: "")
    private let toggleItem = NSMenuItem(title: "Durdur", action: #selector(toggle), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Girişte başlat", action: #selector(toggleLogin), keyEquivalent: "")

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.inset.topleft.filled",
                                           accessibilityDescription: "PatchDisplay")

        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        toggleItem.target = self
        menu.addItem(toggleItem)
        menu.addItem(withTitle: "Alanı ayarla…", action: #selector(editRegionAction), keyEquivalent: "e").target = self
        let screenItem = NSMenuItem(title: "Hedef ekran", action: nil, keyEquivalent: "")
        screenItem.submenu = screenMenu
        menu.addItem(screenItem)
        menu.addItem(withTitle: "Yeniden başlat", action: #selector(restart), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Ayar dosyasını aç", action: #selector(openConfig), keyEquivalent: ",").target = self
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Çıkış", action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = menu

        controller.onStatus = { [weak self] s in self?.statusLine.title = s }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.controller.screensChanged()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            guard let self, self.controller.isRunning else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.controller.start() }
        }

        // First run: nothing is assumed about the screen, the user marks the working area.
        if ConfigStore.read() == nil { editRegion(on: nil) } else { controller.start() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        toggleItem.title = controller.isRunning ? "Durdur" : "Başlat"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off

        screenMenu.removeAllItems()
        let current = Displays.resolveTarget(ConfigStore.read()?.targetDisplayID)
        for id in Displays.physical() {
            let item = NSMenuItem(title: Displays.name(id), action: #selector(pickScreen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(id)
            item.state = id == current ? .on : .off
            screenMenu.addItem(item)
        }
    }

    @objc private func pickScreen(_ sender: NSMenuItem) { editRegion(on: CGDirectDisplayID(sender.tag)) }
    @objc private func editRegionAction() { editRegion(on: nil) }

    /// Stops streaming, lets the user mark the working area on the real screen, saves it and starts again.
    /// `explicit`: a screen picked from the menu; nil keeps the configured one.
    private func editRegion(on explicit: CGDirectDisplayID?) {
        guard !editor.isOpen else { return }
        let wasRunning = controller.isRunning
        controller.stop()
        // Give macOS a moment to remove the virtual screen and restore the layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasRunning ? 1.5 : 0.2)) { [self] in
            let stored = ConfigStore.read()
            let target = explicit ?? Displays.resolveTarget(stored?.targetDisplayID)
            let sameScreen = stored != nil && Displays.resolveTarget(stored?.targetDisplayID) == target
            let initial = sameScreen ? stored.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } : nil

            editor.open(on: target, initial: initial) { [self] rect in
                guard let rect else {
                    if stored != nil { controller.start() }
                    return
                }
                var cfg = stored ?? Config(x: 0, y: 0, width: 0, height: 0)
                cfg.x = Int(rect.minX)
                cfg.y = Int(rect.minY)
                cfg.width = Int(rect.width)
                cfg.height = Int(rect.height)
                // The built-in screen is found again on every launch; other screens are kept by ID.
                cfg.targetDisplayID = CGDisplayIsBuiltin(target) != 0 ? nil : target
                ConfigStore.save(cfg)
                controller.start()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { controller.stop() }

    @objc private func toggle() {
        if controller.isRunning { controller.stop() } else { restart() }
    }
    @objc private func restart() { ConfigStore.read() == nil ? editRegion(on: nil) : controller.start() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func openConfig() {
        guard ConfigStore.read() != nil else { editRegion(on: nil); return }
        NSWorkspace.shared.open(ConfigStore.url)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("PatchDisplay: giriş öğesi değiştirilemedi: \(error)")
        }
    }
}
