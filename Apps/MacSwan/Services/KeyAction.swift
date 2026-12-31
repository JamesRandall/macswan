import SwanKit
import Foundation
#if os(macOS)
import Carbon.HIToolbox
#endif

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
}
