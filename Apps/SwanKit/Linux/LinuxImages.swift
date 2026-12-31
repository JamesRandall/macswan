#if os(Linux)
import CZlib
import Foundation

/// A picture. Linux has no Core Graphics, so this is as much of its CGImage as
/// the console needs, by the same name: code for both says the same thing.
public final class CGImage: @unchecked Sendable {
    public let width: Int, height: Int
    /// RGBA, a byte each, a row after another; not premultiplied.
    public let pixels: [UInt32]
    public let hasAlpha: Bool

    public init?(width: Int, height: Int, pixels: [UInt32], hasAlpha: Bool = false) {
        guard width > 0, height > 0, pixels.count >= width * height else { return nil }
        (self.width, self.height, self.hasAlpha) = (width, height, hasAlpha)
        let n = width * height
        self.pixels = hasAlpha ? Array(pixels.prefix(n)) : pixels.prefix(n).map { $0 | 0xFF00_0000 }
    }

    /// From the core's RGBA pixels.
    public static func pixels(_ px: [UInt32], width: Int, height: Int, alpha: Bool = false) -> CGImage? {
        CGImage(width: width, height: height, pixels: px, hasAlpha: alpha)
    }

    /// So many times the size, in whole pixels.
    public static func enlarged(_ image: CGImage, by n: Int) -> CGImage? { image.scaled(width: image.width * n, height: image.height * n) }

    /// Any size, each dot the nearest.
    public func scaled(width w: Int, height h: Int) -> CGImage? {
        guard w > 0, h > 0 else { return nil }
        if w == width, h == height { return self }
        let xs = (0..<w).map { $0 * width / w }
        var out = [UInt32](repeating: 0, count: w * h)
        out.withUnsafeMutableBufferPointer { o in
            pixels.withUnsafeBufferPointer { p in
                var last = -1
                for y in 0..<h {
                    let from = y * height / h
                    if from == last {
                        for x in 0..<w { o[y * w + x] = o[(y - 1) * w + x] }
                    } else {
                        for x in 0..<w { o[y * w + x] = p[from * width + xs[x]] }
                    }
                    last = from
                }
            }
        }
        return CGImage(width: w, height: h, pixels: out, hasAlpha: hasAlpha)
    }

    public func cropping(to r: CGRect) -> CGImage? {
        let x0 = max(0, Int(r.minX)), y0 = max(0, Int(r.minY)), x1 = min(width, Int(r.maxX)), y1 = min(height, Int(r.maxY))
        guard x1 > x0, y1 > y0 else { return nil }
        var out: [UInt32] = []
        out.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 { out += pixels[(y * width + x0)..<(y * width + x1)] }
        return CGImage(width: x1 - x0, height: y1 - y0, pixels: out, hasAlpha: hasAlpha)
    }

    /// As a PNG file: 8 bits a channel, sRGB, each row against the one above.
    public var png: Data? {
        let channels = hasAlpha ? 4 : 3, stride = width * channels
        var raw = [UInt8](repeating: 0, count: (stride + 1) * height), above = [UInt8](repeating: 0, count: stride), row = above
        for y in 0..<height {
            for x in 0..<width {
                let p = pixels[y * width + x], o = x * channels
                row[o] = UInt8(truncatingIfNeeded: p)
                row[o + 1] = UInt8(truncatingIfNeeded: p >> 8)
                row[o + 2] = UInt8(truncatingIfNeeded: p >> 16)
                if hasAlpha { row[o + 3] = UInt8(truncatingIfNeeded: p >> 24) }
            }
            let start = y * (stride + 1)
            raw[start] = 2
            for i in 0..<stride { raw[start + 1 + i] = row[i] &- above[i] }
            swap(&row, &above)
        }
        var length = compressBound(uLong(raw.count))
        var packed = [UInt8](repeating: 0, count: Int(length))
        guard compress2(&packed, &length, raw, uLong(raw.count), 6) == Z_OK else { return nil }

        func big(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
        var d = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func chunk(_ type: String, _ body: [UInt8]) {
            let typed = Array(type.utf8) + body
            d.append(contentsOf: big(UInt32(body.count)) + typed + big(UInt32(truncatingIfNeeded: crc32(0, typed, uInt(typed.count)))))
        }
        chunk("IHDR", big(UInt32(width)) + big(UInt32(height)) + [8, hasAlpha ? 6 : 2, 0, 0, 0])
        chunk("sRGB", [0])
        chunk("IDAT", Array(packed[0..<Int(length)]))
        chunk("IEND", [])
        return d
    }
}

extension Picture {
    public var image: CGImage? { CGImage.pixels(pixels, width: width, height: height) }

    /// Large enough to look at, with whole pixels.
    public var enlarged: CGImage? { image.flatMap { CGImage.enlarged($0, by: 6) } }
}
#endif
