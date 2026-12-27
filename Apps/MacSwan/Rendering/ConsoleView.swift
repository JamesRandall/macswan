import SwanKit
import MetalKit
import SwiftUI
import UniformTypeIdentifiers

/// The screen: the Metal view, taking the keyboard and dropped games.
struct ConsoleView: NSViewRepresentable {
    let machine: Machine

    func makeNSView(context: Context) -> ConsoleMTKView {
        let v = ConsoleMTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.colorPixelFormat = .bgra8Unorm
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        // (It's drawn by a link of ours: MTKView's own stops when its window's closed, and doesn't start when it's opened again.)
        v.isPaused = true
        v.enableSetNeedsDisplay = false
        v.machine = machine
        if let d = v.device, let r = Renderer(device: d, format: v.colorPixelFormat) {
            v.renderer = r
            v.delegate = r
            machine.renderer = r
        }
        v.registerForDraggedTypes([.fileURL])
        return v
    }
    func updateNSView(_ v: ConsoleMTKView, context: Context) {}
}

final class ConsoleMTKView: MTKView {
    var renderer: Renderer?
    weak var machine: Machine?

    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        link?.invalidate()
        link = nil
        if window != nil {
            let l = displayLink(target: self, selector: #selector(refresh))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 50, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
        }
        if let window { NotificationCenter.default.addObserver(self, selector: #selector(resigned), name: NSWindow.didResignKeyNotification, object: window) }
    }
    private var link: CADisplayLink?
    @objc private func refresh() { if window?.isVisible == true { draw() } }
    @objc private func resigned() { InputCenter.shared.releaseKeys() }
    override func resignFirstResponder() -> Bool { InputCenter.shared.releaseKeys(); return true }

    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self) }

    // MARK: The keyboard

    override func keyDown(with e: NSEvent) {
        if e.modifierFlags.contains(.command) { return super.keyDown(with: e) }
        if e.keyCode == 53, window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil); return }
        if !InputCenter.shared.key(e.keyCode, down: true), !e.isARepeat { super.keyDown(with: e) }
    }
    override func keyUp(with e: NSEvent) { _ = InputCenter.shared.key(e.keyCode, down: false) }
    override func flagsChanged(with e: NSEvent) {
        let down: Bool = switch e.keyCode {
        case 56, 60: e.modifierFlags.contains(.shift)
        case 59, 62: e.modifierFlags.contains(.control)
        case 58, 61: e.modifierFlags.contains(.option)
        default: false
        }
        _ = InputCenter.shared.key(e.keyCode, down: down)
    }

    private func dropped(_ i: NSDraggingInfo) -> URL? {
        (i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { dropped(i).map(Machine.canOpen) == true ? .copy : [] }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        guard let u = dropped(i) else { return false }
        machine?.open(u)
        return true
    }
}
