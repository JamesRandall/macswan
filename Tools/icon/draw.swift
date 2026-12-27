// Draws the app icon's layers:  swiftc Tools/icon/draw.swift -o build/draw-icon && build/draw-icon
// (Apps/MacSwan/Resources/AppIcon.icon/icon.json puts them together.)
import AppKit

let out = URL(fileURLWithPath: "Apps/MacSwan/Resources/AppIcon.icon/Assets")
let size = 1024.0
func layer(_ name: String, _ draw: (CGContext) -> Void) {
    let c = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(c)
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func circle(_ c: CGContext, _ p: CGPoint, _ r: Double) { c.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
func rounded(_ c: CGContext, _ r: CGRect, _ k: Double) { c.addPath(CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)) }
func shade(_ c: CGContext, _ a: CGColor, _ b: CGColor, from: CGPoint, to: CGPoint) {
    c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [a, b] as CFArray, locations: [0, 1])!, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func disc(_ c: CGContext, _ p: CGPoint, _ r: Double, _ a: CGColor, _ b: CGColor) {
    c.saveGState(); circle(c, p, r); c.clip()
    shade(c, a, b, from: CGPoint(x: p.x, y: p.y + r), to: CGPoint(x: p.x, y: p.y - r))
    c.restoreGState()
}

// Four round buttons, hung in the sky like moons.
layer("buttons") { c in
    let p = CGPoint(x: 668, y: 640), step = 158.0
    for (x, y) in [(0.0, 1.0), (1, 0), (0, -1), (-1, 0)] {
        disc(c, CGPoint(x: p.x + x * step, y: p.y + y * step), 92, colour(0.97, 0.99, 1), colour(0.60, 0.78, 0.94))
    }
}

// A swan: one stroke of a neck, and a wing folded over a body like a boat.
layer("swan") { c in
    let white = colour(1, 1, 1), shadow = colour(0.80, 0.88, 0.96)
    let body = CGMutablePath()
    body.move(to: CGPoint(x: 236, y: 330))
    body.addCurve(to: CGPoint(x: 846, y: 420), control1: CGPoint(x: 330, y: 560), control2: CGPoint(x: 640, y: 560))
    body.addCurve(to: CGPoint(x: 560, y: 196), control1: CGPoint(x: 820, y: 270), control2: CGPoint(x: 710, y: 196))
    body.addCurve(to: CGPoint(x: 236, y: 330), control1: CGPoint(x: 390, y: 196), control2: CGPoint(x: 250, y: 226))
    c.saveGState(); c.addPath(body); c.clip()
    shade(c, white, shadow, from: CGPoint(x: 0, y: 500), to: CGPoint(x: 0, y: 196))
    c.restoreGState()
    let neck = CGMutablePath()
    neck.move(to: CGPoint(x: 300, y: 330))
    neck.addCurve(to: CGPoint(x: 330, y: 640), control1: CGPoint(x: 190, y: 470), control2: CGPoint(x: 420, y: 520))
    neck.addCurve(to: CGPoint(x: 236, y: 770), control1: CGPoint(x: 262, y: 712), control2: CGPoint(x: 300, y: 800))
    c.setLineCap(.round); c.setLineJoin(.round); c.setLineWidth(86); c.setStrokeColor(white); c.addPath(neck); c.strokePath()
    // The bill, and what joins it to the eye
    let bill = CGMutablePath()
    bill.move(to: CGPoint(x: 226, y: 792)); bill.addCurve(to: CGPoint(x: 92, y: 694), control1: CGPoint(x: 160, y: 780), control2: CGPoint(x: 116, y: 738))
    bill.addCurve(to: CGPoint(x: 214, y: 730), control1: CGPoint(x: 126, y: 690), control2: CGPoint(x: 176, y: 700)); bill.closeSubpath()
    c.setFillColor(colour(0.97, 0.52, 0.38)); c.addPath(bill); c.fillPath()
    c.setFillColor(colour(0.13, 0.18, 0.30)); circle(c, CGPoint(x: 240, y: 782), 13); c.fillPath()
    // The wing's feathers
    c.setLineWidth(17); c.setStrokeColor(colour(0.62, 0.76, 0.90))
    for i in 0..<3 {
        let d = Double(i) * 46, w = CGMutablePath()
        w.move(to: CGPoint(x: 470 + d * 0.5, y: 396 - d)); w.addCurve(to: CGPoint(x: 770 - d * 0.4, y: 404 - d * 0.8), control1: CGPoint(x: 560 + d * 0.4, y: 322 - d * 0.6), control2: CGPoint(x: 690, y: 340 - d * 0.7))
        c.addPath(w); c.strokePath()
    }
}

// The water in front, in three bands.
layer("water") { c in
    for (y, a) in [(262.0, 0.55), (196, 0.75), (130, 1.0)] {
        let w = CGMutablePath()
        w.move(to: CGPoint(x: 0, y: y))
        for i in 0..<8 { let x = Double(i) * 128, up = i % 2 == 0 ? 22.0 : -22; w.addCurve(to: CGPoint(x: x + 128, y: y), control1: CGPoint(x: x + 44, y: y + up), control2: CGPoint(x: x + 84, y: y + up)) }
        w.addLine(to: CGPoint(x: size, y: 0)); w.addLine(to: CGPoint(x: 0, y: 0)); w.closeSubpath()
        c.setFillColor(colour(0.20 - (1 - a) * 0.0, 0.50 + (1 - a) * 0.3, 0.78 + (1 - a) * 0.2, 0.55 + a * 0.3)); c.addPath(w); c.fillPath()
    }
}
