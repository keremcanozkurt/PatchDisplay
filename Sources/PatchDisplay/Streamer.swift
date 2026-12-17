import AppKit
import CoreMedia
import ScreenCaptureKit

/// Black window covering the whole target screen, with the stream drawn into the configured region.
final class OverlayWindow {
    let window: NSWindow
    let streamLayer = CALayer()
    private let targetID: CGDirectDisplayID
    private let region: (x: Int, y: Int, w: Int, h: Int)

    init?(target: CGDirectDisplayID, config: Config) {
        targetID = target
        region = (config.x, config.y, config.width, config.height)
        guard let screen = OverlayWindow.screen(for: target) else { return nil }

        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        streamLayer.contentsGravity = .resize
        streamLayer.backgroundColor = NSColor.black.cgColor
        view.layer?.addSublayer(streamLayer)
        window.contentView = view

        reposition()
        window.orderFrontRegardless()
    }

    static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }

    /// Called again whenever the display arrangement changes.
    func reposition() {
        guard let screen = OverlayWindow.screen(for: targetID) else { return }
        window.setFrame(screen.frame, display: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        streamLayer.contentsScale = screen.backingScaleFactor
        streamLayer.frame = CGRect(
            x: region.x,
            y: Int(screen.frame.height) - region.y - region.h,
            width: region.w,
            height: region.h
        )
        CATransaction.commit()
    }

    func close() { window.orderOut(nil); window.close() }
}

/// Captures the virtual screen with ScreenCaptureKit and puts each frame's IOSurface into a layer.
final class Streamer: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let layer: CALayer
    private var frames = 0
    var onStop: (() -> Void)?

    init(layer: CALayer) { self.layer = layer }

    func start(displayID: CGDirectDisplayID, pixelWidth: Int, pixelHeight: Int, fps: Double) async throws {
        var found: SCDisplay?
        for _ in 0..<20 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            found = content.displays.first { $0.displayID == displayID }
            if found != nil { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        guard let display = found else {
            throw NSError(domain: "PatchDisplay", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Sanal ekran ScreenCaptureKit'te görünmedi"])
        }

        let c = SCStreamConfiguration()
        c.width = pixelWidth
        c.height = pixelHeight
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, fps.rounded())))
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.showsCursor = true
        c.queueDepth = 3

        let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: c, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        try await s.startCapture()
        stream = s
    }

    func stop() {
        stream?.stopCapture { _ in }
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let infos = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = infos.first?[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue()
        else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        CATransaction.commit()
        frames += 1
        if frames == 1 { NSLog("PatchDisplay: ilk kare geldi (\(IOSurfaceGetWidth(surface))x\(IOSurfaceGetHeight(surface)))") }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("PatchDisplay: stream durdu: \(error.localizedDescription)")
        DispatchQueue.main.async { self.onStop?() }
    }
}

/// Keeps the cursor out of the target screen: if it gets there, it is put back on the virtual screen.
final class CursorLock {
    private var monitors: [Any] = []
    private var virtualID: CGDirectDisplayID = 0
    private var targetID: CGDirectDisplayID = 0

    func start(virtual v: CGDirectDisplayID, target t: CGDirectDisplayID) {
        stop()
        virtualID = v
        targetID = t
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.check() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.check(); return e }) {
            monitors.append(m)
        }
        check()
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func check() {
        guard let p = CGEvent(source: nil)?.location else { return }
        guard CGDisplayBounds(targetID).contains(p) else { return }
        let b = CGDisplayBounds(virtualID)
        let clamped = CGPoint(x: min(max(p.x, b.minX), b.maxX - 1), y: min(max(p.y, b.minY), b.maxY - 1))
        CGWarpMouseCursorPosition(clamped)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
