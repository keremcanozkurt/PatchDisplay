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

    /// The private classes and the selectors used below exist on this macOS version.
    static var isAvailable: Bool {
        guard let descriptor = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let settings = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let mode = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type,
              let display = NSClassFromString("CGVirtualDisplay") as? NSObject.Type
        else { return false }
        return descriptor.instancesRespond(to: NSSelectorFromString("setDispatchQueue:"))
            && descriptor.instancesRespond(to: NSSelectorFromString("setMaxPixelsWide:"))
            && descriptor.instancesRespond(to: NSSelectorFromString("setMaxPixelsHigh:"))
            && descriptor.instancesRespond(to: NSSelectorFromString("setSizeInMillimeters:"))
            && descriptor.instancesRespond(to: NSSelectorFromString("setVendorID:"))
            && descriptor.instancesRespond(to: NSSelectorFromString("setProductID:"))
            && descriptor.instancesRespond(to: NSSelectorFromString("setSerialNum:"))
            && settings.instancesRespond(to: NSSelectorFromString("setModes:"))
            && settings.instancesRespond(to: NSSelectorFromString("setHiDPI:"))
            && mode.instancesRespond(to: NSSelectorFromString("initWithWidth:height:refreshRate:"))
            && display.instancesRespond(to: NSSelectorFromString("initWithDescriptor:"))
            && display.instancesRespond(to: NSSelectorFromString("applySettings:"))
    }

    init?(width: Int, height: Int, refreshRate: Double, hiDPI: Bool) {
        scale = hiDPI ? 2 : 1
        pointWidth = width
        pointHeight = height
        let pw = width * scale
        let ph = height * scale

        let d = CGVirtualDisplayDescriptor()
        d.setDispatchQueue(DispatchQueue.main)
        if d.responds(to: NSSelectorFromString("setName:")) { d.name = "PatchDisplay" }
        d.maxPixelsWide = UInt32(pw)
        d.maxPixelsHigh = UInt32(ph)
        // A realistic physical size; very small or odd sizes have made macOS treat the display oddly.
        let ppi = hiDPI ? 220.0 : 110.0
        d.sizeInMillimeters = CGSize(width: Double(pw) / ppi * 25.4, height: Double(ph) / ppi * 25.4)
        // Non-zero vendor ID is required since macOS 14. The product ID follows the size, so macOS's
        // remembered mode for this vendor/product never belongs to a different size.
        d.vendorID = VirtualScreen.vendorID
        d.productID = UInt32(truncatingIfNeeded: (width & 0xFFFF) << 16 | (height & 0xFFFF)) & 0xFFFF_FFFF
        d.serialNum = 0x0001

        guard let v = CGVirtualDisplay(descriptor: d) else { return nil }
        let s = CGVirtualDisplaySettings()
        s.hiDPI = hiDPI ? 1 : 0
        // The wanted mode goes first: macOS runs a new virtual display in the first listed mode.
        s.modes = [CGVirtualDisplayMode(width: UInt(pw), height: UInt(ph), refreshRate: refreshRate)]
        guard v.applySettings(s) else { return nil }
        display = v
    }

    /// The display is online and reports its modes.
    var isOnline: Bool {
        guard Displays.online().contains(id) else { return false }
        return CGDisplayCopyDisplayMode(id) != nil
    }

    /// Pixel size of the mode the display is actually in.
    var pixelSize: (Int, Int)? {
        guard let m = CGDisplayCopyDisplayMode(id) else { return nil }
        return (m.pixelWidth, m.pixelHeight)
    }

    private func isWanted(_ m: CGDisplayMode) -> Bool {
        m.width == pointWidth && m.height == pointHeight && m.pixelWidth == pointWidth * scale
    }

    /// Makes sure the Retina mode (pointWidth × pointHeight points) is active. Does nothing when it
    /// already is, since a mode change can keep macOS from removing the display later.
    @discardableResult
    func ensureMode() -> Bool {
        if let current = CGDisplayCopyDisplayMode(id), isWanted(current) { return true }
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode],
              let mode = modes.first(where: isWanted) else {
            NSLog("PatchDisplay: \(pointWidth)×\(pointHeight) @\(scale)x modu bulunamadı")
            return false
        }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
        CGConfigureDisplayWithDisplayMode(cfg, id, mode, nil)
        let ok = CGCompleteDisplayConfiguration(cfg, .forSession) == .success
        if !ok { NSLog("PatchDisplay: mod değiştirilemedi") }
        return ok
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

    /// True while any virtual screen of ours is still online.
    static var virtualPresent: Bool { online().contains { CGDisplayVendorNumber($0) == VirtualScreen.vendorID } }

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

    /// The parts of the layout that must hold: the virtual screen is main and not mirrored.
    /// The target's exact position is not checked, since macOS may move it to a nearby edge.
    static func isArranged(virtual v: CGDirectDisplayID, target t: CGDirectDisplayID) -> Bool {
        CGMainDisplayID() == v
            && CGDisplayMirrorsDisplay(v) == kCGNullDirectDisplay
            && CGDisplayMirrorsDisplay(t) == kCGNullDirectDisplay
    }

    /// The virtual screen becomes the main display (menu bar, Dock). The target only touches it at
    /// its top-left corner, so the cursor rarely gets there. Other screens go to the right.
    static func arrange(virtual v: CGDirectDisplayID, target t: CGDirectDisplayID) {
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return }
        // macOS may restore an old mirror set for a new display; a mirrored display can't be captured.
        if CGDisplayMirrorsDisplay(v) != kCGNullDirectDisplay {
            CGConfigureDisplayMirrorOfDisplay(cfg, v, kCGNullDirectDisplay)
        }
        if CGDisplayMirrorsDisplay(t) != kCGNullDirectDisplay {
            CGConfigureDisplayMirrorOfDisplay(cfg, t, kCGNullDirectDisplay)
        }
        let tb = CGDisplayBounds(t)
        CGConfigureDisplayOrigin(cfg, v, 0, 0)
        CGConfigureDisplayOrigin(cfg, t, -Int32(tb.width), -Int32(tb.height))
        var x = Int32(CGDisplayBounds(v).width)
        for id in online() where id != v && id != t && CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay {
            CGConfigureDisplayOrigin(cfg, id, x, 0)
            x += Int32(CGDisplayBounds(id).width)
        }
        if CGCompleteDisplayConfiguration(cfg, .forSession) != .success {
            NSLog("PatchDisplay: ekran düzeni uygulanamadı")
        }
    }
}
