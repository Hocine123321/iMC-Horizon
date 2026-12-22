import SwiftUI
import UIKit
import CoreText

/// The game's own letters as a font for the launcher. They are read from the player's prepared game files each time the
/// app runs and turned into a font on the phone (PixelFont.c): nothing of Mojang's is in the app or the repository.
enum MinecraftFont {
    static let name = "iMCMinecraft-Regular"

    private static var loaded: Bool? = nil

    private static var assets: String {
        (HZLauncherModel.shared()!.resources as NSString).appendingPathComponent("assets/minecraft")
    }

    /// Whether the game files that hold the letters are on the phone.
    static var available: Bool {
        loaded == true || FileManager.default.fileExists(atPath: (assets as NSString).appendingPathComponent("font/include/default.json"))
    }

    /// Looks again after a download or an import.
    static func retry() { if loaded == false { loaded = nil } }

    /// Builds and registers the font once. False when the game files are not there or cannot be read.
    @discardableResult static func load() -> Bool {
        if let loaded { return loaded }
        let ok = build()
        loaded = ok
        return ok
    }

    private static func build() -> Bool {
        let list = (assets as NSString).appendingPathComponent("font/include/default.json")
        guard let data = FileManager.default.contents(atPath: list),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let providers = json["providers"] as? [[String: Any]],
              let font = HZPixelFontCreate() else { return false }
        defer { HZPixelFontDestroy(font) }

        // The game's space is its own provider: four pixels, no picture.
        let blank: [UInt8] = [0]
        HZPixelFontAdd(font, 32, 1, 1, 0, 4, blank)

        // The first picture that has a character wins, as in the game.
        for provider in providers where provider["type"] as? String == "bitmap" {
            add(provider, to: font)
        }
        guard HZPixelFontCount(font) > 64 else { return false }

        var length = 0
        guard let bytes = HZPixelFontBuild(font, &length) else { return false }
        let file = Data(bytesNoCopy: bytes, count: length, deallocator: .free)
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("imc-minecraft-font.ttf")
        guard (try? file.write(to: url, options: .atomic)) != nil else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    private static func add(_ provider: [String: Any], to font: OpaquePointer) {
        guard let reference = provider["file"] as? String,
              let rows = provider["chars"] as? [String],
              let ascent = provider["ascent"] as? Int,
              let first = rows.first else { return }
        let parts = reference.split(separator: ":", maxSplits: 1).map(String.init)
        let path = parts.count == 2 ? parts[1] : reference
        guard !path.contains(".."),
              let image = UIImage(contentsOfFile: (assets as NSString).appendingPathComponent("textures/\(path)"))?.cgImage else { return }

        let columns = first.unicodeScalars.count
        guard columns > 0 else { return }
        let width = image.width, height = image.height
        let cellWidth = width / columns, cellHeight = height / rows.count
        guard cellWidth > 0, cellWidth <= 32, cellHeight > 0, cellHeight <= 32 else { return }

        // The letters are white on clear, so the red channel of the premultiplied picture is the ink.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return }

        let declared = (provider["height"] as? Int) ?? 8
        let baseline = declared > 0 ? ascent * cellHeight / declared : ascent
        var cell = [UInt8](repeating: 0, count: cellWidth * cellHeight)
        for (row, line) in rows.enumerated() {
            for (column, scalar) in line.unicodeScalars.enumerated() where column < columns && scalar.value > 32 {
                var right = -1
                for y in 0..<cellHeight {
                    for x in 0..<cellWidth {
                        let ink = pixels[((row * cellHeight + y) * width + column * cellWidth + x) * 4] > 127
                        cell[y * cellWidth + x] = ink ? 1 : 0
                        if ink { right = max(right, x) }
                    }
                }
                if right < 0 { continue }
                HZPixelFontAdd(font, scalar.value, Int32(cellWidth), Int32(cellHeight), Int32(baseline), Int32(right + 2), cell)
            }
        }
    }
}
