import AppKit
import Carbon
import ServiceManagement

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = Controller()
    private let editor = RegionEditor()
    private var hotKey: HotKey?
    private var statusItem: NSStatusItem!
    private let screenMenu = NSMenu()
    private let statusLine = NSMenuItem(title: "Kapalı", action: nil, keyEquivalent: "")
    private let toggleItem = NSMenuItem(title: "Başlat", action: #selector(toggle), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Girişte başlat", action: #selector(toggleLogin), keyEquivalent: "")

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        controller.onStatus = { [weak self] s in self?.statusLine.title = s }
        controller.onPermissionMissing = { [weak self] in self?.showPermissionAlert() }

        // ⌃⌥⌘P starts or stops the stream from anywhere, even when nothing is visible.
        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_P),
                        modifiers: UInt32(controlKey | optionKey | cmdKey)) { [weak self] in self?.toggle() }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.controller.screensChanged()
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.controller.restartStreamAfterWake() }
            }
        }

        // Safe mode: holding Shift at launch skips the automatic start.
        if NSEvent.modifierFlags.contains(.shift) {
            statusLine.title = "Güvenli mod: otomatik başlatılmadı"
        } else if ConfigStore.read() == nil {
            editRegion(on: nil)
        } else {
            controller.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { controller.stop() }

    // MARK: Menu

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.inset.topleft.filled",
                                           accessibilityDescription: "PatchDisplay")
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        toggleItem.target = self
        toggleItem.keyEquivalent = "p"
        toggleItem.keyEquivalentModifierMask = [.control, .option, .command]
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

    @objc private func toggle() {
        if editor.isOpen { return }
        if controller.isRunning { controller.stop() } else { restart() }
    }

    @objc private func restart() {
        ConfigStore.read() == nil ? editRegion(on: nil) : controller.start()
    }

    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func pickScreen(_ sender: NSMenuItem) { editRegion(on: CGDirectDisplayID(sender.tag)) }
    @objc private func editRegionAction() { editRegion(on: nil) }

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

    // MARK: Region editor

    /// Stops streaming, waits for the virtual screen to go away, lets the user mark the area on the
    /// real screen, saves it and starts again. `explicit`: a screen picked from the menu.
    private func editRegion(on explicit: CGDirectDisplayID?) {
        guard !editor.isOpen else { return }
        controller.stop()
        waitForVirtualToVanish(timeout: 4) { [self] in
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

    private func waitForVirtualToVanish(timeout: TimeInterval, then: @escaping () -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func tick() {
            if !Displays.virtualPresent || Date() > deadline {
                // A short pause more so NSScreen reflects the restored layout.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: then)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick)
        }
        tick()
    }

    // MARK: Permission

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Ekran Kaydı izni gerekli"
        alert.informativeText = "Sistem Ayarları → Gizlilik ve Güvenlik → Ekran Kaydı altında PatchDisplay'i açın, sonra uygulamayı yeniden açın."
        alert.addButton(withTitle: "Ayarları aç")
        alert.addButton(withTitle: "Yeniden aç")
        alert.addButton(withTitle: "Kapat")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            relaunch()
        default:
            break
        }
    }

    /// macOS applies a new Screen Recording grant only to a fresh process.
    private func relaunch() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
