import SwanKit
import CGtk
import CSDL3
import Foundation
import Observation

/// The keyboard and the computer's game controllers (through SDL), as the console's buttons.
@MainActor @Observable
final class InputCenter {
    static let shared = InputCenter()
    @ObservationIgnored private var keys: Set<UInt16> = []
    @ObservationIgnored private weak var host: EmulatorHost?
    @ObservationIgnored private var pads: [(id: SDL_JoystickID, pad: OpaquePointer)] = []
    /// What the controllers call themselves.
    private(set) var names: [String] = []

    private init() {
        guard SDL.controllers else { return }
        // SDL's events, looked for often enough for a controller.
        g_timeout_add(8, { _ in MainActor.assumeIsolated { InputCenter.shared.look() }; return 1 }, nil)
    }

    private func look() {
        var e = SDL_Event(), changed = false
        while SDL_PollEvent(&e) {
            switch SDL_EventType(rawValue: e.type) {
            case SDL_EVENT_GAMEPAD_ADDED:
                if let p = SDL_OpenGamepad(e.gdevice.which) { pads.append((e.gdevice.which, p)) }
                refresh()
            case SDL_EVENT_GAMEPAD_REMOVED:
                if let i = pads.firstIndex(where: { $0.id == e.gdevice.which }) { SDL_CloseGamepad(pads.remove(at: i).pad) }
                refresh()
            case SDL_EVENT_GAMEPAD_AXIS_MOTION, SDL_EVENT_GAMEPAD_BUTTON_DOWN, SDL_EVENT_GAMEPAD_BUTTON_UP: changed = true
            default: break
            }
        }
        if changed { update() }
    }
    private func refresh() {
        names = pads.map { SDL_GetGamepadName($0.pad).map { String(cString: $0) } ?? "Controller" }
        update()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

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
        for c in pads { b.insert(read(c.pad)) }
        host?.setInput(b)
    }

    private func axis(_ p: OpaquePointer, _ a: SDL_GamepadAxis) -> Double {
        let v = Double(SDL_GetGamepadAxis(p, a)) / 32767
        return abs(v) < 0.12 ? 0 : max(-1, v)
    }
    private func read(_ p: OpaquePointer) -> PadButtons {
        // Its two sets of four are the D-pad (or left stick) and the right stick. Held upright, the second set's under the right thumb
        // and does what other consoles' buttons do; and otherwise A and B do, with A the outer one as it is on the console.
        // (By where they are, and not what they're called.)
        let upright = host.map { $0.published.picture.height > $0.published.picture.width } ?? false
        let face: [(SDL_GamepadButton, PadButtons)] = upright
            ? [(SDL_GAMEPAD_BUTTON_SOUTH, .down2), (SDL_GAMEPAD_BUTTON_EAST, .right2), (SDL_GAMEPAD_BUTTON_WEST, .left2), (SDL_GAMEPAD_BUTTON_NORTH, .up2), (SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, .b), (SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, .a)]
            : [(SDL_GAMEPAD_BUTTON_EAST, .a), (SDL_GAMEPAD_BUTTON_SOUTH, .b), (SDL_GAMEPAD_BUTTON_WEST, .b), (SDL_GAMEPAD_BUTTON_NORTH, .a), (SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, .left2), (SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, .right2)]
        let rest: [(SDL_GamepadButton, PadButtons)] = [
            (SDL_GAMEPAD_BUTTON_START, .start), (SDL_GAMEPAD_BUTTON_DPAD_UP, .up), (SDL_GAMEPAD_BUTTON_DPAD_DOWN, .down), (SDL_GAMEPAD_BUTTON_DPAD_LEFT, .left), (SDL_GAMEPAD_BUTTON_DPAD_RIGHT, .right),
        ]
        var held: PadButtons = []
        for (b, x) in face + rest where SDL_GetGamepadButton(p, b) { held.insert(x) }
        if axis(p, SDL_GAMEPAD_AXIS_LEFT_TRIGGER) > 0.5 { held.insert(upright ? .b : .down2) }
        if axis(p, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) > 0.5 { held.insert(upright ? .a : .up2) }
        let sticks: [(SDL_GamepadAxis, SDL_GamepadAxis, [PadButtons])] = [
            (SDL_GAMEPAD_AXIS_LEFTX, SDL_GAMEPAD_AXIS_LEFTY, [.left, .right, .up, .down]), (SDL_GAMEPAD_AXIS_RIGHTX, SDL_GAMEPAD_AXIS_RIGHTY, [.left2, .right2, .up2, .down2]),
        ]
        for (across, down, b) in sticks {
            let x = axis(p, across), y = axis(p, down)
            if x < -0.5 { held.insert(b[0]) }
            if x > 0.5 { held.insert(b[1]) }
            if y < -0.5 { held.insert(b[2]) }
            if y > 0.5 { held.insert(b[3]) }
        }
        return held
    }
}
