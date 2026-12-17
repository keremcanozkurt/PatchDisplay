import Foundation
import CoreGraphics

/// Settings, kept in ~/Library/Application Support/PatchDisplay/config.json.
/// x, y, width, height: where the stream is drawn on the target screen, in points from the top-left.
/// The virtual screen gets the same size (width x height points).
struct Config: Codable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var refreshRate: Double
    var hiDPI: Bool
    var lockCursor: Bool
    /// nil = the built-in display (falls back to the main display if there is none).
    var targetDisplayID: UInt32?

    init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        refreshRate = 60
        hiDPI = true
        lockCursor = true
        targetDisplayID = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decodeIfPresent(Int.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Int.self, forKey: .y) ?? 0
        width = try c.decode(Int.self, forKey: .width)
        height = try c.decode(Int.self, forKey: .height)
        refreshRate = try c.decodeIfPresent(Double.self, forKey: .refreshRate) ?? 60
        hiDPI = try c.decodeIfPresent(Bool.self, forKey: .hiDPI) ?? true
        lockCursor = try c.decodeIfPresent(Bool.self, forKey: .lockCursor) ?? true
        targetDisplayID = try c.decodeIfPresent(UInt32.self, forKey: .targetDisplayID)
    }
}

enum ConfigStore {
    static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PatchDisplay", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.json")
    }()

    static func read() -> Config? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            NSLog("PatchDisplay: config.json okunamadı: \(error)")
            return nil
        }
    }

    static func save(_ cfg: Config) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(cfg) { try? data.write(to: url) }
    }
}
