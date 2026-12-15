// Renders a 32x32 pixel-art record and writes an .iconset with nearest-neighbour upscales.
import Cocoa

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let n = 32
var px = [UInt32](repeating: 0, count: n * n)  // 0xAARRGGBB
func set(_ x: Int, _ y: Int, _ c: UInt32) { if x >= 0 && y >= 0 && x < n && y < n { px[y * n + x] = c } }
let bayer: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }
for y in 0..<n { for x in 0..<n {
    // rounded pixel tile
    let inset = (x < 2 || x > 29) && (y < 2 || y > 29)
    let corner = (x == 2 || x == 29) && (y == 2 || y == 29)
    if x == 0 || y == 0 || x == n - 1 || y == n - 1 || inset { continue }
    if corner { set(x, y, 0xFF1A1424); continue }
    set(x, y, bayer[(y & 3) * 4 + (x & 3)] < 0.5 - Double(y) / 64 ? 0xFF3B2D4D : 0xFF2E2340)
}}
let cx = 15.0, cy = 16.0
for y in 0..<n { for x in 0..<n {
    let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy, d = (dx * dx + dy * dy).squareRoot()
    if d > 12 { continue }
    var c: UInt32
    if d < 1.1 { c = 0xFFD0D0DA }
    else if d < 4.5 { c = (dx < 0 && dy < 0) ? 0xFFFF9F1C : 0xFFE63946 }
    else if d < 5.2 { c = 0xFF0B0B0E }
    else {
        let lobe = pow(max(0, cos(2 * (atan2(dy, dx) + Double.pi / 4))), 5) * 0.85
        c = (Int(d) & 1) == 1 ? 0xFF141418 : 0xFF0D0D10
        if d > 11 { c = 0xFF26262E }
        if lobe > bayer[(y & 3) * 4 + (x & 3)] { c = 0xFF4A4A58 }
    }
    set(x, y, c)
}}
// tonearm
for i in 0..<12 { set(27, 4 + i, 0xFFC4C4D0); set(28, 4 + i, 0xFF787886) }
for i in 0..<3 { set(26 - i, 16 + i, 0xFFC4C4D0) }
set(23, 19, 0xFFFF9F1C); set(24, 19, 0xFFFF9F1C); set(23, 20, 0xFFFF9F1C)
for y in 2...5 { for x in 26...29 { set(x, y, 0xFF5C5C6E) } }

func write(_ size: Int, _ name: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: size * 4, bitsPerPixel: 32)!
    let data = rep.bitmapData!
    for y in 0..<size { for x in 0..<size {
        let c = px[(y * n / size) * n + (x * n / size)]
        let o = (y * size + x) * 4
        data[o] = UInt8((c >> 16) & 0xFF); data[o + 1] = UInt8((c >> 8) & 0xFF)
        data[o + 2] = UInt8(c & 0xFF); data[o + 3] = UInt8((c >> 24) & 0xFF)
    }}
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
for (s, name) in [(16, "icon_16x16"), (32, "icon_16x16@2x"), (32, "icon_32x32"), (64, "icon_32x32@2x"),
                  (128, "icon_128x128"), (256, "icon_128x128@2x"), (256, "icon_256x256"),
                  (512, "icon_256x256@2x"), (512, "icon_512x512"), (1024, "icon_512x512@2x")] { write(s, name) }
