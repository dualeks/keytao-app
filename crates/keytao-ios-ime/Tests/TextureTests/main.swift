import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        print("FAIL: \(message)")
        exit(1)
    }
}

func fnv1a64(_ bytes: [UInt8]) -> UInt64 {
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for byte in bytes {
        hash ^= UInt64(byte)
        hash = hash &* 0x0000_0100_0000_01B3
    }
    return hash
}

// FNV-1a of texture_ref.py's tile() and premultiply() output for #FF5C8A66.
let expected: [(pattern: String, scale: Double, density: Double, size: Int, pixels: UInt64, premultiplied: UInt64)] = [
    ("grain", 1.0, 3.0, 192, 0x0DAC_D89D_087E_95B7, 0xFDB6_C513_5B54_A315),
    ("dots", 1.0, 3.0, 24, 0x2A05_6DAD_245E_8AA5, 0x0FD6_F1FB_8D0E_FCB5),
    ("grid", 1.0, 3.0, 48, 0x64FC_04C2_4425_7882, 0x3FBF_C84B_8606_C3ED),
    ("scanlines", 1.0, 3.0, 9, 0x257D_70E4_3CBD_A64A, 0xF929_F31E_24C5_EA5D),
    ("grain", 0.5, 3.0, 128, 0xA3C2_CD21_402F_39AD, 0xB810_1B9D_88A7_65DD),
]

func pinkTile(_ pattern: String, scale: Double?, density: Double = 3, alpha: Int = 0x66) -> (size: Int, pixels: [UInt8])? {
    KeyTaoIOSTexture.tile(pattern: pattern, scale: scale, density: density, red: 0xFF, green: 0x5C, blue: 0x8A, alpha: alpha)
}

for row in expected {
    guard let tile = pinkTile(row.pattern, scale: row.scale, density: row.density) else {
        expect(false, "\(row.pattern) at scale \(row.scale) builds a tile")
        continue
    }
    let label = "\(row.pattern) at scale \(row.scale), dpr \(row.density)"
    expect(tile.size == row.size && tile.pixels.count == row.size * row.size * 4, "\(label) is \(row.size) px square")
    expect(fnv1a64(tile.pixels) == row.pixels, "\(label) matches texture_ref.py pixel for pixel")
    expect(fnv1a64(KeyTaoIOSTexture.premultiplied(tile.pixels)) == row.premultiplied,
           "\(label) premultiplies like texture_ref.py")
}

let capped = pinkTile("dots", scale: 1, alpha: 0xCC)?.pixels
expect(capped != nil && capped! == pinkTile("dots", scale: 1, alpha: 0x80)?.pixels, "alpha re-clamps to 0x80")
expect(pinkTile("grid", scale: 9)?.size == 96 && pinkTile("grid", scale: .nan)?.size == 48, "scale re-clamps to 0.5...2")
expect(pinkTile("hatch", scale: 1) == nil && pinkTile("dots", scale: 1, alpha: 0) == nil,
       "unknown patterns and transparent colours draw nothing")

print("Texture tiles match texture_ref.py, premultiply once and re-clamp")
