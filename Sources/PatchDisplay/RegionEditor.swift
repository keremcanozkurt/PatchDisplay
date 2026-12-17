import AppKit

/// Full-screen editor on the target screen: the user drags a box over the part of the panel that works.
/// Drag inside: move. Drag an edge or corner: resize. Arrows: move 1 pt, Shift+arrows: resize 1 pt.
final class RegionEditor {
    private var window: NSWindow?
    private var onDone: ((CGRect?) -> Void)?
    var isOpen: Bool { window != nil }

    func open(on target: CGDirectDisplayID, initial: CGRect?, done: @escaping (CGRect?) -> Void) {
        close()
        guard let screen = OverlayWindow.screen(for: target) else { done(nil); return }
        onDone = done

        let size = screen.frame.size
        let start = initial.map { $0.intersection(CGRect(origin: .zero, size: size)) }
            .flatMap { $0.width >= RegionView.minSize.width && $0.height >= RegionView.minSize.height ? $0 : nil }
            ?? CGRect(x: 0, y: 0, width: size.width, height: size.height)

        let w = KeyableWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.setFrame(screen.frame, display: false)
        w.level = .screenSaver
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = RegionView(frame: NSRect(origin: .zero, size: size), region: start.integral)
        view.onFinish = { [weak self] r in self?.finish(r) }
        w.contentView = view
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view)
        window = w
    }

    private func finish(_ r: CGRect?) {
        let cb = onDone
        close()
        cb?(r)
    }

    func close() {
        window?.orderOut(nil)
        window = nil
        onDone = nil
    }
}

private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

final class RegionView: NSView {
    static let minSize = CGSize(width: 320, height: 200)
    var onFinish: ((CGRect?) -> Void)?

    private var region: CGRect
    private enum Drag { case move, resize(l: Bool, r: Bool, t: Bool, b: Bool) }
    private var drag: Drag?
    private var startPoint = CGPoint.zero
    private var startRegion = CGRect.zero
    private let edge: CGFloat = 16
    private let saveButton = NSButton(title: "Kaydet", target: nil, action: nil)
    private let cancelButton = NSButton(title: "İptal", target: nil, action: nil)

    init(frame: NSRect, region: CGRect) {
        self.region = region
        super.init(frame: frame)
        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        saveButton.bezelStyle = .rounded
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.bezelStyle = .rounded
        addSubview(saveButton)
        addSubview(cancelButton)
        layoutButtons()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func save() { onFinish?(region.integral) }
    @objc private func cancel() { onFinish?(nil) }

    private func layoutButtons() {
        let w: CGFloat = 90, h: CGFloat = 32, gap: CGFloat = 12
        let y = region.midY + 30
        cancelButton.frame = NSRect(x: region.midX - w - gap / 2, y: y, width: w, height: h)
        saveButton.frame = NSRect(x: region.midX + gap / 2, y: y, width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.8).setFill()
        bounds.fill()
        NSColor.clear.setFill()
        region.fill(using: .copy)
        NSColor.systemBlue.withAlphaComponent(0.35).setFill()
        region.fill(using: .sourceOver)

        // Grid lines so dead pixels and broken stripes inside the box stand out.
        NSColor.white.withAlphaComponent(0.25).setStroke()
        let grid = NSBezierPath()
        var x = region.minX + 50
        while x < region.maxX { grid.move(to: CGPoint(x: x, y: region.minY)); grid.line(to: CGPoint(x: x, y: region.maxY)); x += 50 }
        var y = region.minY + 50
        while y < region.maxY { grid.move(to: CGPoint(x: region.minX, y: y)); grid.line(to: CGPoint(x: region.maxX, y: y)); y += 50 }
        grid.lineWidth = 1
        grid.stroke()

        NSColor.white.setStroke()
        let border = NSBezierPath(rect: region.insetBy(dx: 1.5, dy: 1.5))
        border.lineWidth = 3
        border.stroke()

        NSColor.white.setFill()
        for c in [CGPoint(x: region.minX, y: region.minY), CGPoint(x: region.maxX, y: region.minY),
                  CGPoint(x: region.minX, y: region.maxY), CGPoint(x: region.maxX, y: region.maxY)] {
            NSBezierPath(ovalIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)).fill()
        }

        let title = "Görüntünün çıkacağı sağlam alanı seç"
        let info = "\(Int(region.width)) × \(Int(region.height)) pt   ·   x \(Int(region.minX)), y \(Int(region.minY))"
        let help = "Sürükle: taşı  ·  Kenar/köşe: boyutlandır  ·  Oklar: 1 pt kaydır  ·  Shift+Ok: boyut  ·  Enter: kaydet  ·  Esc: iptal"
        drawCentered(title, size: 22, weight: .semibold, y: region.midY - 70)
        drawCentered(info, size: 15, weight: .regular, y: region.midY - 36)
        drawCentered(help, size: 12, weight: .regular, y: region.midY - 12)
    }

    private func drawCentered(_ s: String, size: CGFloat, weight: NSFont.Weight, y: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: s, attributes: attrs)
        let sz = str.size()
        str.draw(at: CGPoint(x: region.midX - sz.width / 2, y: y))
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard region.insetBy(dx: -edge, dy: -edge).contains(p) else { drag = nil; return }
        let l = abs(p.x - region.minX) < edge, r = abs(p.x - region.maxX) < edge
        let t = abs(p.y - region.minY) < edge, b = abs(p.y - region.maxY) < edge
        drag = (l || r || t || b) ? .resize(l: l, r: r, t: t, b: b) : .move
        startPoint = p
        startRegion = region
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = convert(event.locationInWindow, from: nil)
        apply(drag, dx: (p.x - startPoint.x).rounded(), dy: (p.y - startPoint.y).rounded(), from: startRegion)
    }

    override func mouseUp(with event: NSEvent) { drag = nil }

    override func keyDown(with event: NSEvent) {
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch event.keyCode {
        case 123: dx = -1
        case 124: dx = 1
        case 125: dy = 1
        case 126: dy = -1
        default: super.keyDown(with: event); return
        }
        if event.modifierFlags.contains(.shift) {
            apply(.resize(l: false, r: true, t: false, b: true), dx: dx, dy: dy, from: region)
        } else {
            apply(.move, dx: dx, dy: dy, from: region)
        }
    }

    private func apply(_ drag: Drag, dx: CGFloat, dy: CGFloat, from s: CGRect) {
        let minW = RegionView.minSize.width, minH = RegionView.minSize.height
        switch drag {
        case .move:
            region.origin.x = min(max(0, s.minX + dx), bounds.width - s.width)
            region.origin.y = min(max(0, s.minY + dy), bounds.height - s.height)
        case let .resize(l, r, t, b):
            var x0 = s.minX, x1 = s.maxX, y0 = s.minY, y1 = s.maxY
            if l { x0 = min(max(0, x0 + dx), x1 - minW) }
            if r { x1 = max(min(bounds.width, x1 + dx), x0 + minW) }
            if t { y0 = min(max(0, y0 + dy), y1 - minH) }
            if b { y1 = max(min(bounds.height, y1 + dy), y0 + minH) }
            region = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        layoutButtons()
        needsDisplay = true
    }
}
