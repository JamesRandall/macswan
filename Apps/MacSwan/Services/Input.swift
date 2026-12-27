import AppKit
import Carbon.HIToolbox
import GameController
import SwanKit

/// What a key does.
enum KeyAction: String, CaseIterable, Identifiable, Codable {
    case up, down, left, right, up2, down2, left2, right2, a, b, start
    var id: String { rawValue }
    var button: PadButtons { PadButtons(name: rawValue)! }
    var name: String {
        switch self {
        case .up, .down, .left, .right: "First \(rawValue)"
        case .up2, .down2, .left2, .right2: "Second \(rawValue.dropLast())"
        case .a, .b: "Button \(rawValue.uppercased())"
        case .start: "Start"
        }
    }

    static let standard: [UInt16: KeyAction] = {
        let l: [(Int, KeyAction)] = [
            (kVK_UpArrow, .up), (kVK_DownArrow, .down), (kVK_LeftArrow, .left), (kVK_RightArrow, .right), (kVK_ANSI_X, .a), (kVK_ANSI_Z, .b),
            (kVK_ANSI_W, .up2), (kVK_ANSI_S, .down2), (kVK_ANSI_A, .left2), (kVK_ANSI_D, .right2), (kVK_Space, .a), (kVK_Return, .start),
        ]
        return Dictionary(uniqueKeysWithValues: l.map { (UInt16($0.0), $0.1) })
    }()

    static func load() -> [UInt16: KeyAction] {
        guard let d = AppSettings.store.data(forKey: "keyMap"), let m = try? JSONDecoder().decode([UInt16: KeyAction].self, from: d) else { return standard }
        return m
    }
    static func save(_ m: [UInt16: KeyAction]) { AppSettings.store.set(try? JSONEncoder().encode(m), forKey: "keyMap") }

    static func keyName(_ code: UInt16) -> String {
        let named: [Int: String] = [
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Return: "Return", kVK_Space: "Space", kVK_Tab: "Tab",
            kVK_Delete: "Delete", kVK_Escape: "Esc", kVK_Shift: "Shift", kVK_RightShift: "Right Shift", kVK_Control: "Control", kVK_Option: "Option",
            kVK_RightOption: "Right Option", kVK_ANSI_KeypadEnter: "Enter",
        ]
        if let n = named[Int(code)] { return n }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes {
            _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).uppercased()
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Key \(code)" : s
    }
}

/// The keyboard and the Mac's game controllers, as the console's own buttons.
@MainActor
final class InputCenter {
    static let shared = InputCenter()
    private var keys: Set<UInt16> = []
    private weak var host: EmulatorHost?
    private(set) var controllers: [GCController] = []

    private init() {
        for n in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { InputCenter.shared.refresh() } }
        }
        refresh()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    private func refresh() {
        controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        for c in controllers {
            c.extendedGamepad?.valueChangedHandler = { _, _ in MainActor.assumeIsolated { InputCenter.shared.update() } }
        }
        update()
    }

    func key(_ code: UInt16, down: Bool) -> Bool {
        guard AppSettings.shared.keyMap[code] != nil else { return false }
        if down { keys.insert(code) } else { keys.remove(code) }
        update()
        return true
    }
    func releaseKeys() { keys.removeAll(); update() }

    /// (There's one player to a console, so any controller will do.)
    func update() {
        let map = AppSettings.shared.keyMap
        var b: PadButtons = []
        for k in keys { if let a = map[k] { b.insert(a.button) } }
        for c in controllers { if let g = c.extendedGamepad { read(g, &b) } }
        host?.setInput(b)
    }

    private func read(_ g: GCExtendedGamepad, _ p: inout PadButtons) {
        // Its two sets of four are the D-pad (or left stick) and the right stick. Held upright, the second set's under the right thumb
        // and does what other consoles' buttons do; and otherwise A and B do, with A the outer one as it is on the console.
        let upright = host.map { $0.published.picture.height > $0.published.picture.width } ?? false
        let face: [(GCControllerButtonInput?, PadButtons)] = upright
            ? [(g.buttonA, .down2), (g.buttonB, .right2), (g.buttonX, .left2), (g.buttonY, .up2), (g.leftShoulder, .b), (g.rightShoulder, .a), (g.leftTrigger, .b), (g.rightTrigger, .a)]
            : [(g.buttonB, .a), (g.buttonA, .b), (g.buttonX, .b), (g.buttonY, .a), (g.leftShoulder, .left2), (g.rightShoulder, .right2), (g.leftTrigger, .down2), (g.rightTrigger, .up2)]
        for (b, x) in face + [(g.buttonMenu, .start), (g.dpad.up, .up), (g.dpad.down, .down), (g.dpad.left, .left), (g.dpad.right, .right)] where b?.isPressed == true { p.insert(x) }
        for (s, up, down, left, right) in [(g.leftThumbstick, PadButtons.up, PadButtons.down, PadButtons.left, PadButtons.right), (g.rightThumbstick, .up2, .down2, .left2, .right2)] {
            if s.xAxis.value < -0.5 { p.insert(left) }
            if s.xAxis.value > 0.5 { p.insert(right) }
            if s.yAxis.value > 0.5 { p.insert(up) }
            if s.yAxis.value < -0.5 { p.insert(down) }
        }
    }
}
