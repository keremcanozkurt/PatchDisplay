import AppKit
import CoreMedia
import ScreenCaptureKit

/// Black window covering the whole target screen, with the stream drawn into the configured region.
/// It is created hidden and only shown once the first frame has arrived.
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
        window.sharingType = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        streamLayer.contentsGravity = .resize
        streamLayer.backgroundColor = NSColor.black.cgColor
        view.layer?.addSublayer(streamLayer)
        window.contentView = view
        reposition()
    }

    static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }

    func show() { reposition(); window.orderFrontRegardless() }

    /// Called again whenever the display arrangement changes.
    func reposition() {
        guard let screen = OverlayWindow.screen(for: targetID) else { return }
        window.setFrame(screen.frame, display: window.isVisible)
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
    private var stopped = false
    private(set) var frames = 0
    var onFirstFrame: (() -> Void)?
    var onStop: ((String) -> Void)?

    init(layer: CALayer) { self.layer = layer }

    func start(displayID: CGDirectDisplayID, pixelWidth: Int, pixelHeight: Int, fps: Double) async throws {
        var found: SCDisplay?
        for _ in 0..<20 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            found = content.displays.first { $0.displayID == displayID }
            if found != nil || stopped { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        guard !stopped else { return }
        guard let display = found else {
            throw NSError(domain: "PatchDisplay", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Sanal ekran ScreenCaptureKit'te görünmedi"])
        }

        let c = SCStreamConfiguration()
        c.width = pixelWidth
        c.height = pixelHeight
        // Asking for exactly 1/fps makes ScreenCaptureKit drop frames; ask a bit faster.
        c.minimumFrameInterval = CMTime(value: 4, timescale: CMTimeScale(max(1, (fps * 5).rounded())))
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.showsCursor = true
        c.queueDepth = 3

        let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: c, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        try await s.startCapture()
        if stopped { try? await s.stopCapture(); return }
        stream = s
    }

    func stop() {
        stopped = true
        onFirstFrame = nil
        onStop = nil
        stream?.stopCapture { _ in }
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !stopped,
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
        if frames == 1 { onFirstFrame?() }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let reason = (error as NSError).localizedDescription
        DispatchQueue.main.async {
            guard !self.stopped else { return }
            self.onStop?(reason)
        }
    }
}

/// Keeps the cursor off the target screen. Polls the cursor position instead of using global event
/// monitors, so it needs no Accessibility or Input Monitoring permission.
final class CursorLock {
    private var timer: Timer?
    private var virtualID: CGDirectDisplayID = 0
    private var targetID: CGDirectDisplayID = 0

    func start(virtual v: CGDirectDisplayID, target t: CGDirectDisplayID) {
        stop()
        virtualID = v
        targetID = t
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func check() {
        guard let p = CGEvent(source: nil)?.location, CGDisplayBounds(targetID).contains(p) else { return }
        let b = CGDisplayBounds(virtualID)
        guard !b.isEmpty else { return }
        let clamped = CGPoint(x: min(max(p.x, b.minX), b.maxX - 1), y: min(max(p.y, b.minY), b.maxY - 1))
        CGWarpMouseCursorPosition(clamped)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
