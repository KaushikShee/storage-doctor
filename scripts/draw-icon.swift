// Draws the app icon: a drive with its usage bar, a disk chart, and a health pulse.
// Usage: swift scripts/draw-icon.swift <output.png> <pixels>
import AppKit
let args = CommandLine.arguments, out = args[1], px = Int(args[2])!, small = px <= 32
let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)   // y points up
func col(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func grad(_ stops: [(CGColor, CGFloat)]) -> CGGradient { CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))! }
func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func clipped(_ p: CGPath, _ body: () -> Void) { c.saveGState(); c.addPath(p); c.clip(); body(); c.restoreGState() }
let all: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

// Plate, on Apple's 824 pt grid
let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12 * CGFloat(px) / 1024), blur: 26 * CGFloat(px) / 1024, color: col(0x000000, 0.35)); c.addPath(plate); c.setFillColor(col(0x123A66)); c.fillPath(); c.restoreGState()
clipped(plate) {
    c.drawLinearGradient(grad([(col(0x2A6DB4), 0), (col(0x174A85), 0.45), (col(0x0B2447), 1)]), start: P(420, 924), end: P(600, 100), options: all)
    c.drawRadialGradient(grad([(col(0x8CC4FF, 0.55), 0), (col(0x8CC4FF, 0), 1)]), startCenter: P(330, 900), startRadius: 0, endCenter: P(330, 900), endRadius: 560, options: [])
}
// light along the plate's edge
c.saveGState(); c.addPath(plate); c.clip(); c.addPath(plate); c.setLineWidth(9); c.replacePathWithStrokedPath(); c.clip()
c.drawLinearGradient(grad([(col(0xFFFFFF, 0.55), 0), (col(0xFFFFFF, 0.05), 0.5), (col(0xFFFFFF, 0.18), 1)]), start: P(300, 924), end: P(700, 100), options: all); c.restoreGState()

let k = CGFloat(px) / 1024
func drop(_ y: CGFloat, _ blur: CGFloat, _ a: CGFloat) { c.setShadow(offset: CGSize(width: 0, height: -y * k), blur: blur * k, color: col(0x020D1F, a)) }
let blue: (UInt32, UInt32) = (0x9AD3FF, 0x2F8CF0), pearl: (UInt32, UInt32) = (0xFFFFFF, 0xBFD2E6), peach: (UInt32, UInt32) = (0xFFC9B0, 0xF27F55), aqua: (UInt32, UInt32) = (0x8FF0E4, 0x1FB7B0)

// MARK: the disk chart
let mid = P(512, small ? 606 : 616), outer: CGFloat = small ? 262 : 254, inner: CGFloat = small ? 126 : 142
func wedge(_ from: CGFloat, _ to: CGFloat) -> CGPath {
    // degrees clockwise from the top, with an even gap along the whole cut
    let half: CGFloat = small ? 13 : 8, a = asin(half / outer) * 180 / .pi, b = asin(half / inner) * 180 / .pi
    func t(_ d: CGFloat) -> CGFloat { (90 - d) * .pi / 180 }
    let p = CGMutablePath()
    p.addArc(center: mid, radius: outer, startAngle: t(from + a), endAngle: t(to - a), clockwise: true)
    p.addArc(center: mid, radius: inner, startAngle: t(to - b), endAngle: t(from + b), clockwise: false)
    p.closeSubpath()
    // soften the corners
    let soft: CGFloat = small ? 1 : 12
    let shrunk = p.copy(strokingWithWidth: soft * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
    return small ? p : p.subtracting(shrunk).union(p.subtracting(shrunk).copy(strokingWithWidth: soft * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
}
let parts: [(CGFloat, CGFloat, (UInt32, UInt32))] = small ? [(0, 160, blue), (160, 255, pearl), (255, 360, peach)] : [(0, 142, blue), (142, 226, pearl), (226, 290, peach), (290, 360, aqua)]
c.saveGState(); drop(16, 40, 0.5); c.beginTransparencyLayer(auxiliaryInfo: nil)
for (from, to, tone) in parts {
    clipped(wedge(from, to)) {
        c.drawLinearGradient(grad([(col(tone.0), 0), (col(tone.1), 1)]), start: P(400, 880), end: P(640, 330), options: all)
        guard !small else { return }
        // a lit outer edge and a shaded inner one
        c.addEllipse(in: CGRect(x: mid.x - outer + 11, y: mid.y - outer + 11, width: 2 * outer - 22, height: 2 * outer - 22)); c.setLineWidth(9); c.setStrokeColor(col(0xFFFFFF, 0.38)); c.strokePath()
        c.addEllipse(in: CGRect(x: mid.x - inner - 6, y: mid.y - inner - 6, width: 2 * inner + 12, height: 2 * inner + 12)); c.setLineWidth(12); c.setStrokeColor(col(0x0B2447, 0.12)); c.strokePath()
    }
}
c.endTransparencyLayer(); c.restoreGState()
// the pulse inside it
let beat = CGMutablePath(), dots: [(CGFloat, CGFloat)] = [(-104, -4), (-56, -4), (-34, 30), (-6, 84), (24, -82), (46, 14), (60, -4), (104, -4)]
if small { c.addEllipse(in: CGRect(x: mid.x - 52, y: mid.y - 52, width: 104, height: 104)); c.setFillColor(col(0xFFFFFF)); c.fillPath() } else {
    beat.move(to: P(mid.x + dots[0].0, mid.y + dots[0].1)); for d in dots.dropFirst() { beat.addLine(to: P(mid.x + d.0, mid.y + d.1)) }
    c.saveGState(); drop(5, 12, 0.5); c.addPath(beat.copy(strokingWithWidth: px <= 64 ? 32 : 22, lineCap: .round, lineJoin: .round, miterLimit: 1)); c.setFillColor(col(0xFFFFFF)); c.fillPath(); c.restoreGState()
}

// MARK: the drive
let body = small ? CGRect(x: 176, y: 156, width: 672, height: 178) : CGRect(x: 190, y: 164, width: 644, height: 152)
let shell = CGPath(roundedRect: body, cornerWidth: small ? 48 : 46, cornerHeight: small ? 48 : 46, transform: nil)
c.saveGState(); drop(14, 34, 0.55); c.addPath(shell); c.setFillColor(col(0xC9D5E2)); c.fillPath(); c.restoreGState()
clipped(shell) {
    c.drawLinearGradient(grad([(col(0xFFFFFF), 0), (col(0xE3EBF3), 0.35), (col(0xAFBFD0), 1)]), start: P(512, body.maxY), end: P(512, body.minY), options: all)
    c.addPath(shell); c.setLineWidth(8); c.setStrokeColor(col(0xFFFFFF, 0.9)); c.strokePath()
}
// used space along its front, in the chart's colours
let bar = small ? CGRect(x: 232, y: 206, width: 560, height: 78) : CGRect(x: 236, y: 211, width: 470, height: 58)
let track = CGPath(roundedRect: bar, cornerWidth: bar.height / 2, cornerHeight: bar.height / 2, transform: nil)
c.addPath(track); c.setFillColor(col(0x12305A)); c.fillPath()
clipped(track) {
    var x = bar.minX
    for (share, tone) in small ? [(0.42, blue), (0.24, pearl), (0.18, peach)] : [(0.36, blue), (0.2, pearl), (0.15, peach), (0.12, aqua)] {
        let w = bar.width * share, piece = CGRect(x: x, y: bar.minY, width: w - (small ? 14 : 7), height: bar.height)
        clipped(CGPath(rect: piece, transform: nil)) { c.drawLinearGradient(grad([(col(tone.0), 0), (col(tone.1), 1)]), start: P(x, bar.maxY), end: P(x, bar.minY), options: all) }
        x += w
    }
    if !small { c.addRect(CGRect(x: bar.minX, y: bar.maxY - 20, width: bar.width, height: 9)); c.setFillColor(col(0xFFFFFF, 0.28)); c.fillPath() }
}
if !small {
    // status light
    let light = CGRect(x: 742, y: 222, width: 36, height: 36)
    c.saveGState(); c.setShadow(offset: .zero, blur: 22 * k, color: col(0x2EE59D, 0.9)); c.addEllipse(in: light); c.setFillColor(col(0x23C988)); c.fillPath(); c.restoreGState()
    c.addEllipse(in: CGRect(x: 751, y: 239, width: 14, height: 11)); c.setFillColor(col(0xFFFFFF, 0.8)); c.fillPath()
}
try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
