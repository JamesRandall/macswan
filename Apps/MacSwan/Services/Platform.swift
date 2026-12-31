#if os(macOS)
import AppKit
import SwanKit
import UniformTypeIdentifiers

typealias PlatformImage = NSImage

/// What the shared code asks of the system it's on: here, AppKit. (Linux's is in Linux/Platform.swift.)
@MainActor
enum Platform {
    /// For `choose`: any sort of picture.
    static let pictures = ["*pictures*"]

    /// Asks for a file, and does something with it if there is one.
    static func choose(_ extensions: [String], _ message: String? = nil, _ then: @escaping @MainActor (URL) -> Void) {
        let p = NSOpenPanel()
        p.allowedContentTypes = extensions == pictures ? [.image] : extensions.compactMap { UTType(filenameExtension: $0) }
        if let message { p.message = message }
        if p.runModal() == .OK, let u = p.url { then(u) }
    }
    static func save(as name: String, _ then: @escaping @MainActor (URL) -> Void) {
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        if p.runModal() == .OK, let u = p.url { then(u) }
    }
    static func noteRecent(_ u: URL) { NSDocumentController.shared.noteNewRecentDocumentURL(u) }
    static func copy(_ i: CGImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)])
    }

    /// Filling so much, in grey: a byte a dot.
    static func grey(_ u: URL, width w: Int, height h: Int) -> [UInt8]? {
        guard let i = NSImage(contentsOf: u)?.cgImage(forProposedRect: nil, context: nil, hints: nil), i.width > 0, i.height > 0,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let by = max(Double(w) / Double(i.width), Double(h) / Double(i.height)), size = CGSize(width: Double(i.width) * by, height: Double(i.height) * by)
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: (Double(w) - size.width) / 2, y: (Double(h) - size.height) / 2, width: size.width, height: size.height))
        return c.data.map { Array(UnsafeRawBufferPointer(start: $0, count: w * h)) }
    }

    static func image(at u: URL) -> PlatformImage? { NSImage(contentsOf: u) }
    static func png(_ i: PlatformImage) -> Data? { i.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) } }

    /// Whether Shift's down, if it's this key that's being pressed.
    static func shifted(_ key: Int) -> Bool? {
        guard let e = NSApp.currentEvent, e.type == .keyDown, Int(e.keyCode) == key else { return nil }
        return e.modifierFlags.contains(.shift)
    }
}
#endif
