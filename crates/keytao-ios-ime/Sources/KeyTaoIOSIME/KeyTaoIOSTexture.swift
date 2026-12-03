import Foundation

/// Keyboard background texture tiles, ported verbatim from the tile contract in
/// docs/theme-spec.md (A.3). Everything after `cell` is integer math.
enum KeyTaoIOSTexture {
    static let patterns: Set<String> = ["grain", "dots", "grid", "scanlines"]

    /// The square tile in device pixels as unpremultiplied RGBA, or nil when
    /// nothing would draw. Re-clamps, because compiled themes merge verbatim.
    static func tile(
        pattern: String, scale: Double?, density: Double, red: Int, green: Int, blue: Int, alpha: Int
    ) -> (size: Int, pixels: [UInt8])? {
        let a = min(max(alpha, 0), 0x80)
        guard patterns.contains(pattern), a > 0, density.isFinite else { return nil }
        let textureScale = scale.map { $0.isNaN ? 1 : min(max($0, 0.5), 2) } ?? 1
        let cell = max(1, Int((textureScale * density + 0.5).rounded(.down)))
        let size: Int
        switch pattern {
        case "grain": size = min(64, 256 / cell) * cell
        case "dots": size = 8 * cell
        case "grid": size = 16 * cell
        default: size = 3 * cell
        }
        let rgb = [red, green, blue].map { UInt8(min(max($0, 0), 255)) }
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let value = pixelAlpha(pattern, x: x, y: y, cell: cell, a: a)
                guard value > 0 else { continue }
                let offset = (y * size + x) * 4
                pixels[offset] = rgb[0]
                pixels[offset + 1] = rgb[1]
                pixels[offset + 2] = rgb[2]
                pixels[offset + 3] = UInt8(value)
            }
        }
        return (size, pixels)
    }

    /// Premultiplies once: round(c·a/255).
    static func premultiplied(_ pixels: [UInt8]) -> [UInt8] {
        var out = pixels
        for offset in stride(from: 0, to: out.count, by: 4) {
            let a = Int(out[offset + 3])
            for channel in offset..<offset + 3 {
                out[channel] = UInt8((Int(out[channel]) * a * 2 + 255) / 510)
            }
        }
        return out
    }

    private static func lowbias32(_ value: UInt32) -> UInt32 {
        var x = value
        x ^= x >> 16
        x = x &* 0x7FEB352D
        x ^= x >> 15
        x = x &* 0x846CA68B
        x ^= x >> 16
        return x
    }

    private static func pixelAlpha(_ pattern: String, x: Int, y: Int, cell: Int, a: Int) -> Int {
        switch pattern {
        case "grain":
            let index = UInt32(truncatingIfNeeded: ((y / cell) << 16) | (x / cell))
            return (a * Int(lowbias32(index ^ 0x9E3779B9) >> 24) + 127) / 255
        case "dots":
            let c = 32 * cell
            let r2 = (12 * cell) * (12 * cell)
            var inside = 0
            for j in 0..<4 {
                let dy = 8 * y + 2 * j + 1 - c
                for i in 0..<4 {
                    let dx = 8 * x + 2 * i + 1 - c
                    if dx * dx + dy * dy <= r2 { inside += 1 }
                }
            }
            return (a * inside + 8) / 16
        case "grid":
            return x < cell || y < cell ? a : 0
        default:
            return y < cell ? a : 0
        }
    }
}
