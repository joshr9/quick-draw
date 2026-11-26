import AppKit

let src = NSImage(contentsOfFile: CommandLine.arguments[1])!
var r0 = CGRect(origin: .zero, size: src.size)
let cg = src.cgImage(forProposedRect: &r0, context: nil, hints: nil)!
let W = cg.width, H = cg.height
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
let px = ctx.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)
// Memory row 0 = top of the image.
func lum(_ x: Int, _ y: Int) -> Int { let i = (y * W + x) * 4; return Int(px[i]) + Int(px[i+1]) + Int(px[i+2]) }
func rgb(_ x: Int, _ y: Int) -> (CGFloat, CGFloat, CGFloat) {
    let i = (y * W + x) * 4; return (CGFloat(px[i]) / 255, CGFloat(px[i+1]) / 255, CGFloat(px[i+2]) / 255)
}

let midY = H / 2, midX = W / 2
var x0 = 0; while lum(x0, midY) < 300 { x0 += 1 }
var x1 = W - 1; while lum(x1, midY) < 300 { x1 -= 1 }
var y0 = 0; while lum(midX, y0) < 300 { y0 += 1 }
var y1 = H - 1; while lum(midX, y1) < 300 { y1 -= 1 }
// Corner radius from the top-left corner: walk the diagonal until the tile starts.
var t = 0; while lum(x0 + t, y0 + t) < 300 { t += 1 }
let radius = CGFloat(t) / (1 - 1 / 2.0.squareRoot())
// Cream from the tile's left margin, between its edge and the wooden board.
let c = rgb(x0 + 40, midY)
print("tile", x0, y0, x1, y1, "radius", Int(radius), "cream", c)

// Square crop centered on the tile (it's a few px taller than wide), so nothing stretches.
let zoomIn = 34 // crop inside the tile so the clipboard fills more of the icon
let side = max(x1 - x0, y1 - y0) + 1 - 2 * zoomIn
let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2
let crop = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)

let S: CGFloat = 1024, k = S / CGFloat(side)
let out = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
out.interpolationQuality = .high
out.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
out.fill(CGRect(x: 0, y: 0, width: S, height: S))
// The tile's own rounded shape (slightly inset, past its soft rim), in output space (y up).
let tile = CGRect(x: CGFloat(x0 - Int(crop.minX)) * k, y: S - CGFloat(y1 + 1 - Int(crop.minY)) * k,
                  width: CGFloat(x1 - x0 + 1) * k, height: CGFloat(y1 - y0 + 1) * k).insetBy(dx: 26, dy: 26)  // inside the tile's rim: only cream remains there
out.addPath(CGPath(roundedRect: tile, cornerWidth: radius * k, cornerHeight: radius * k, transform: nil))
out.clip()
// Draw the source so the crop square maps onto 0…1024.
out.draw(cg, in: CGRect(x: -crop.minX * k, y: -(CGFloat(H) - crop.maxY) * k, width: CGFloat(W) * k, height: CGFloat(H) * k))
let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("ok")
