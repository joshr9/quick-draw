import AppKit

// Dark and tinted app icon variants from the light icon: the cream background is cut away around the clipboard,
// leaving it on transparency. iOS draws its own dark
// backdrop behind a dark icon and applies the user's tint to the grayscale one.
// Usage: swift make-variants.swift AppIcon.png AppIcon-Dark.png AppIcon-Tinted.png
let args = CommandLine.arguments
let src = NSImage(contentsOfFile: args[1])!
var r0 = CGRect(origin: .zero, size: src.size)
let cg = src.cgImage(forProposedRect: &r0, context: nil, hints: nil)!
let W = cg.width, H = cg.height
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
let px = ctx.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)
func at(_ x: Int, _ y: Int) -> Int { (y * W + x) * 4 }

// Keep shapes, not colours (the paper, the clip and the background are all warm cream-ish):
// - the wooden board: the bounding box of the strongly orange wood, as a rounded rectangle (everything on it stays);
// - the clip: its metal above the board.
// Everything else (the cream background and the drop shadows) is cut away.
func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = at(x, y); return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2])) }
func isWood(_ x: Int, _ y: Int) -> Bool { let (r, _, b) = rgb(x, y); return r - b > 90 && r > 120 }
// The clip's metal is the background's own warm tone, only darker (≈170 vs ≈235 brightness); the drop shadows are
// a more saturated brown. So: clearly darker than the cream, but not shadow-saturated.
func isMetal(_ x: Int, _ y: Int) -> Bool {
    let (r, g, b) = rgb(x, y)
    let lum = (r + g + b) / 3
    return lum < 214 && r - g < 24 && g - b < 26
}

var bx0 = W, by0 = H, bx1 = 0, by1 = 0
for y in stride(from: 0, to: H, by: 2) { for x in stride(from: 0, to: W, by: 2) where isWood(x, y) {
    bx0 = min(bx0, x); bx1 = max(bx1, x); by0 = min(by0, y); by1 = max(by1, y)
} }
// Corner radius: walk in from the board's top-left corner along the diagonal until the wood starts.
var t = 0; while t < 200, !isWood(bx0 + t, by1 - t) { t += 1 } // bottom-left (the clip covers the top)
let radius = CGFloat(t) / (1 - 1 / 2.0.squareRoot())
let board = CGRect(x: bx0, y: by0, width: bx1 - bx0, height: by1 - by0)
let boardPath = CGPath(roundedRect: board.insetBy(dx: 1, dy: 1), cornerWidth: radius, cornerHeight: radius, transform: nil)

var keep = [Bool](repeating: false, count: W * H)
for y in 0..<H { for x in 0..<W {
    let p = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
    if boardPath.contains(p) || (y < by0 + 60 && isMetal(x, y)) { keep[y * W + x] = true }
} }
// Tidy the clip: drop specks, fill pinholes (a pixel follows its 3×3 majority).
for _ in 0..<2 {
    var next = keep
    for y in 1..<min(H - 1, by0 + 60) { for x in 1..<(W - 1) {
        var n = 0
        for dy in -1...1 { for dx in -1...1 where keep[(y + dy) * W + x + dx] { n += 1 } }
        next[y * W + x] = n >= 5
    } }
    keep = next
}
let isBG = keep.map { !$0 }
let bg = rgb(0, 0)

// Alpha: 0 outside, 1 inside, softened over a 2 px band so the edge isn't jagged.
var alpha = [Float](repeating: 1, count: W * H)
for k in 0..<(W * H) where isBG[k] { alpha[k] = 0 }
for _ in 0..<2 {
    var next = alpha
    for y in 1..<(H - 1) {
        for x in 1..<(W - 1) {
            let k = y * W + x
            guard !isBG[k] else { continue }
            let n = (alpha[k - 1] + alpha[k + 1] + alpha[k - W] + alpha[k + W] + alpha[k]) / 5
            next[k] = min(alpha[k], n)
        }
    }
    alpha = next
}

func write(_ path: String, gray: Bool) {
    var out = [UInt8](repeating: 0, count: W * H * 4)
    for k in 0..<(W * H) {
        let i = k * 4, a = alpha[k]
        var r = Float(px[i]), g = Float(px[i + 1]), b = Float(px[i + 2])
        if gray {
            let l = 0.299 * r + 0.587 * g + 0.114 * b
            r = l; g = l; b = l
        }
        out[i] = UInt8(r * a); out[i + 1] = UInt8(g * a); out[i + 2] = UInt8(b * a); out[i + 3] = UInt8(255 * a)
    }
    let c = CGContext(data: &out, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
write(args[2], gray: false)
write(args[3], gray: true)
print("background", bg, "board", board, "radius", Int(radius), "cut", isBG.filter { $0 }.count, "of", W * H)
