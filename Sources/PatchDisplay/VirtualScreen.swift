import CoreGraphics
import Foundation
import CGVirtualDisplayPrivate

/// A virtual display that lives as long as this object does.
final class VirtualScreen {
    static let vendorID: UInt32 = 0xEEEE
    private let display: CGVirtualDisplay
    let scale: Int
    let pointWidth: Int
    let pointHeight: Int
    var id: CGDirectDisplayID { display.displayID }

    init?(width: Int, height: Int, refreshRate: Double, hiDPI: Bool) {
        scale = hiDPI ? 2 : 1
        pointWidth = width
        pointHeight = height
        let pw = width * scale
        let ph = height * scale

        let d = CGVirtualDisplayDescriptor()
        d.setDispatchQueue(DispatchQueue.main)
        d.name = "PatchDisplay"
        d.maxPixelsWide = UInt32(pw)
        d.maxPixelsHigh = UInt32(ph)
        let ppi = hiDPI ? 220.0 : 110.0
        d.sizeInMillimeters = CGSize(width: Double(pw) / ppi * 25.4, height: Double(ph) / ppi * 25.4)
        d.vendorID = VirtualScreen.vendorID
        d.productID = 0x1248
        d.serialNum = 0x0125
        d.terminationHandler = { _, _ in NSLog("PatchDisplay: sanal ekran sistem tarafından kapatıldı") }

        guard let v = CGVirtualDisplay(descriptor: d) else { return nil }
        let s = CGVirtualDisplaySettings()
        s.hiDPI = hiDPI ? 1 : 0
        s.modes = [CGVirtualDisplayMode(width: UInt(pw), height: UInt(ph), refreshRate: refreshRate)]
        guard v.applySettings(s) else { return nil }
        display = v
    }

    /// With hiDPI the system offers both the 1x and the 2x (Retina) mode; pick the Retina one.
    @discardableResult
    func selectMode() -> Bool {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode] else { return false }
        let match = modes.first {
            $0.width == pointWidth && $0.height == pointHeight && $0.pixelWidth == pointWidth * scale
        } ?? modes.first { $0.width == pointWidth && $0.height == pointHeight }
        guard let mode = match else { return false }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
        CGConfigureDisplayWithDisplayMode(cfg, id, mode, nil)
        return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
    }
}

enum Displays {
    static func online() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }

    /// Real screens only (our own virtual screen left out).
    static func physical() -> [CGDirectDisplayID] {
        online().filter { CGDisplayVendorNumber($0) != VirtualScreen.vendorID }
    }

    /// Preferred ID if it is online, else the built-in display, else the first real screen.
    static func resolveTarget(_ preferred: UInt32?) -> CGDirectDisplayID {
        let ids = physical()
        if let p = preferred, ids.contains(p) { return p }
        if let builtin = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) { return builtin }
        return ids.first ?? CGMainDisplayID()
    }

    static func name(_ id: CGDirectDisplayID) -> String {
        let n = OverlayWindow.screen(for: id)?.localizedName ?? "Ekran \(id)"
        let b = CGDisplayBounds(id)
        return "\(n) (\(Int(b.width))×\(Int(b.height)))"
    }

    /// Virtual screen becomes the main display (menu bar, Dock); the target sits to its left.
    static func arrange(virtual v: CGDirectDisplayID, target t: CGDirectDisplayID) {
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return }
        CGConfigureDisplayOrigin(cfg, v, 0, 0)
        CGConfigureDisplayOrigin(cfg, t, -Int32(CGDisplayBounds(t).width), 0)
        // Any other screens (external monitors) go to the right of the virtual one.
        var x = Int32(CGDisplayBounds(v).width)
        for id in online() where id != v && id != t && CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay {
            CGConfigureDisplayOrigin(cfg, id, x, 0)
            x += Int32(CGDisplayBounds(id).width)
        }
        CGCompleteDisplayConfiguration(cfg, .forSession)
    }
}
