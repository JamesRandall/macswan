import SwanKit
import CGtk
import Foundation

/// A game's cover: its picture, or one drawn for it.
@MainActor
final class Cover: Widget {
    enum What {
        case drawn(title: String, detail: String, hue: Double), picture(PlatformImage)
        @MainActor static func of(_ g: Game) -> What {
            if let i = GameLibrary.shared.cover(g) { return .picture(i) }
            if let c = g.classic { return of(c) }
            return .drawn(title: g.title, detail: g.kind, hue: Double(abs(g.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 997 })) / 997)
        }
        static func of(_ c: Classic) -> What { .drawn(title: c.title, detail: "\(c.maker) · \(c.year)", hue: c.hue) }
    }

    init(_ what: What, size: Int32, badge: String? = nil, dim: Bool = false) {
        let d = DrawingArea(width: size, height: size) { c, w, h in
            c.roundedRectangle(0, 0, w, h, radius: 9)
            c.clip()
            Self.draw(c, what, w, h)
            if dim { c.color(0.5, 0.5, 0.5, 0.45); c.rectangle(0, 0, w, h); c.fill() }
            if let badge {
                c.accent()
                c.circle(w - 20, 20, radius: 12)
                c.fill()
                c.color(1, 1, 1)
                let m = c.measure(badge, font: "Sans Bold 12px")
                c.text(badge, x: w - 20 - m.width / 2, y: 20 - m.height / 2, font: "Sans Bold 12px")
            }
        }
        super.init(d.widget)
        align(horizontal: GTK_ALIGN_CENTER, vertical: GTK_ALIGN_START)
    }

    static func draw(_ c: Cairo, _ what: What, _ w: Double, _ h: Double) {
        switch what {
        case .picture(let i):
            // (Filling it.)
            let by = max(w / Double(i.width), h / Double(i.height)), pw = Double(i.width) * by, ph = Double(i.height) * by
            c.image(i, x: (w - pw) / 2, y: (h - ph) / 2, width: pw, height: ph)
        case .drawn(let title, let detail, let hue):
            c.rectangle(0, 0, w, h)
            c.shade((w, 0), (0, h), [(Paint(hue: hue, saturation: 0.7, brightness: 0.55), 1), (Paint(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 0.16), 1)])
            // Facets, always the same for the same colour.
            var seed = UInt64(hue * 9973) &+ 17
            func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
            for _ in 0..<9 {
                let x = next() * w, y = next() * h * 0.75
                c.move(x, y)
                for _ in 0..<2 { c.line(x + (next() - 0.5) * w, y + (next() - 0.5) * h * 0.8) }
                c.paint(Paint(hue: hue, saturation: 0.45, brightness: 1), 0.05 + next() * 0.13)
                c.fill()
            }
            let edge = w * 0.08, small = w > 100 ? c.measure(detail, font: "Sans \(Int(w * 0.055))px").height + 2 : 0
            // As big as leaves it room.
            var px = Int(w * 0.115), lines = [title]
            while true {
                lines = wrap(c, title, "Sans Heavy \(px)px", w - edge * 2)
                if px <= Int(w * 0.07) || lines.count <= 4 && lines.allSatisfy({ c.measure($0, font: "Sans Heavy \(px)px").width <= w - edge * 2 }) { break }
                px -= 1
            }
            let each = c.measure("Ag", font: "Sans Heavy \(px)px").height
            var y = h - edge - small - each * Double(lines.count)
            for l in lines {
                c.color(0, 0, 0, 0.4); c.text(l, x: edge + 1, y: y + 1, font: "Sans Heavy \(px)px", width: w - edge * 2)
                c.color(1, 1, 1); c.text(l, x: edge, y: y, font: "Sans Heavy \(px)px", width: w - edge * 2)
                y += each
            }
            if small > 0 { c.color(1, 1, 1, 0.7); c.text(detail, x: edge, y: h - edge - small + 2, font: "Sans \(Int(w * 0.055))px", width: w - edge * 2) }
        }
    }
    private static func wrap(_ c: Cairo, _ s: String, _ font: String, _ w: Double) -> [String] {
        var lines: [String] = [], line = ""
        for word in s.split(separator: " ") {
            let longer = line.isEmpty ? String(word) : line + " " + word
            if !line.isEmpty, c.measure(longer, font: font).width > w { lines.append(line); line = String(word) } else { line = longer }
        }
        return lines + [line]
    }
}
