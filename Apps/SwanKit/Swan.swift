import CSwan
import Foundation

public typealias JSON = [String: Any]

public struct SwanError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Picture: Sendable {
    /// 224 by 144; or 144 by 224, for a game that's held upright.
    public var width = 224, height = 144
    /// RGBA, a byte each.
    public var pixels = [UInt32](repeating: 0xFF00_0000, count: 224 * 144)
    public var number: UInt64 = 0
    public init() {}

    /// Its dots are square.
    public var aspect: Double { Double(width) / Double(height) }
}

/// How a console's to be set up. What isn't said is left to whoever's asked.
public struct Setup: Sendable, Equatable {
    /// "auto", "wonderswan", "color", "crystal" or "pcv2"
    public var console: String?
    /// Which way it's turned: "auto", which goes by the game, "none", "right", "left" or "over"
    public var turn: String?
    /// Files of boot ROMs, each for its own sort of console: without one, MacSwan's own is used.
    public var boots: [String]?
    /// Whether it has headphones in, or its own speaker; and whose it is.
    public var headphones: Bool?, owner: String?
    /// What time it is, for cartridges with a clock: seconds since 1970, where the user is. Nothing said is always the same time, so
    /// that everything can be done again just the same.
    public var time: Int?
    public init(console: String? = nil, turn: String? = nil, boots: [String]? = nil, headphones: Bool? = nil, owner: String? = nil, time: Int? = nil) {
        (self.console, self.turn, self.boots, self.headphones, self.owner, self.time) = (console, turn, boots, headphones, owner, time)
    }
    /// From an agent's or an editor's arguments.
    public init(_ j: JSON) {
        self.init(console: j["console"] as? String, turn: j["turn"] as? String, boots: (j["boot"] as? String).map { [$0] } ?? j["boot"] as? [String], headphones: j["headphones"] as? Bool, owner: j["owner"] as? String)
    }
    public func or(_ o: Setup) -> Setup {
        Setup(console: console ?? o.console, turn: turn ?? o.turn, boots: boots ?? o.boots, headphones: headphones ?? o.headphones, owner: owner ?? o.owner, time: time ?? o.time)
    }
    public static var now: Int { Int(Date.now.timeIntervalSince1970) + TimeZone.current.secondsFromGMT() }
    var json: JSON {
        var j: JSON = ["console": console ?? "auto", "turn": turn ?? "auto", "boot": boots ?? [], "headphones": headphones ?? true]
        if let owner { j["owner"] = owner }
        if let time { j["time"] = time }
        return j
    }
}

/// The console's buttons, as the core numbers them: which way they point is on the picture, the right way up. The first four are
/// what steers: the X buttons, or when it's held upright the Ys; and the second four are the others.
public struct PadButtons: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let names = ["up", "right", "down", "left", "up2", "right2", "down2", "left2", "a", "b", "start"]
    public init?(name: String) {
        guard let i = Self.names.firstIndex(of: name.lowercased()) else { return nil }
        self.init(rawValue: 1 << UInt16(i))
    }
    public static let up = PadButtons(rawValue: 1), right = PadButtons(rawValue: 2), down = PadButtons(rawValue: 4), left = PadButtons(rawValue: 8)
    public static let up2 = PadButtons(rawValue: 0x10), right2 = PadButtons(rawValue: 0x20), down2 = PadButtons(rawValue: 0x40), left2 = PadButtons(rawValue: 0x80)
    public static let a = PadButtons(rawValue: 0x100), b = PadButtons(rawValue: 0x200), start = PadButtons(rawValue: 0x400)
}

/// A console with a game in: the Rust core's session. Not thread-safe: use it from one thread at a time.
public final class Swan: @unchecked Sendable {
    public enum Stop: Int32 { case ran, frame, debugger }
    public static let soundRate = Double(SWAN_SOUND_RATE)
    public static let consoles = ["auto", "wonderswan", "color", "crystal", "pcv2"], turns = ["auto", "none", "right", "left", "over"]

    private let s: OpaquePointer
    /// Its cycles, a second: they're what time's counted in.
    public let hz: Double
    public let refreshRate: Double

    /// A cartridge, a program, or a program's source, which is assembled.
    public init(path: String, setup: Setup = Setup()) throws {
        var error: UnsafeMutablePointer<CChar>?
        let json = String(decoding: try JSONSerialization.data(withJSONObject: setup.json.merging(["path": path]) { $1 }), as: UTF8.self)
        guard let made = swan_new(json, &error) else { throw SwanError(Self.take(error) ?? "The console couldn’t start.") }
        s = made
        hz = swan_hz(made)
        refreshRate = swan_refresh_rate(made)
    }

    deinit { swan_free(s) }

    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { swan_string_free(p) }
        return String(cString: p)
    }

    public func run(cycles: UInt64) -> Stop { Stop(rawValue: swan_run(s, cycles)) ?? .ran }
    public var now: UInt64 { swan_now(s) }
    /// The program's gone wrong: it's running where there's nothing.
    public var isCrashed: Bool { swan_crashed(s) }

    public func picture() -> Picture {
        var p = Picture(), w: UInt32 = 0, h: UInt32 = 0
        guard let px = swan_frame(s, &w, &h, &p.number), w > 0, h > 0 else { return p }
        p.width = Int(w); p.height = Int(h)
        p.pixels = Array(UnsafeBufferPointer(start: px, count: p.width * p.height))
        return p
    }

    /// What's in memory as a picture: "screen", "tiles", "map", "sprites", "sprite" or "palette".
    public func picture(of what: String, _ arguments: JSON = [:]) -> (width: Int, height: Int, pixels: [UInt32])? {
        guard let json = try? JSONSerialization.data(withJSONObject: arguments) else { return nil }
        var w: UInt32 = 0, h: UInt32 = 0, n = 0
        guard let p = swan_picture(s, what, String(decoding: json, as: UTF8.self), &w, &h, &n) else { return nil }
        defer { swan_bytes_free(p, n) }
        let px = [UInt32](unsafeUninitializedCapacity: n / 4) { b, count in
            memcpy(b.baseAddress!, p, n / 4 * 4)
            count = n / 4
        }
        return (Int(w), Int(h), px)
    }

    /// 48 kHz, left and right.
    public func takeAudio(_ buffer: inout [Int16]) -> Int {
        buffer.withUnsafeMutableBufferPointer { swan_audio(s, $0.baseAddress, $0.count) }
    }

    public func input(_ b: PadButtons) { swan_input(s, b.rawValue) }

    // MARK: Commands

    private static func command(_ s: OpaquePointer?, _ name: String, _ arguments: JSON) throws -> Any {
        let json = try JSONSerialization.data(withJSONObject: arguments)
        let reply = take(swan_command(s, name, String(decoding: json, as: UTF8.self))) ?? "{}"
        let r = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? JSON ?? [:]
        if let e = r["error"] as? String { throw SwanError(e) }
        return r["ok"] ?? NSNull()
    }

    @discardableResult
    public func command(_ name: String, _ arguments: JSON = [:]) throws -> Any { try Self.command(s, name, arguments) }
    public func object(_ name: String, _ arguments: JSON = [:]) -> JSON { (try? command(name, arguments)) as? JSON ?? [:] }
    public func list(_ name: String, _ arguments: JSON = [:]) -> [JSON] { (try? command(name, arguments)) as? [JSON] ?? [] }
    /// The few commands that don't need a console: "look", "build", "system", "buttons".
    @discardableResult
    public static func command(_ name: String, _ arguments: JSON = [:]) throws -> Any { try command(nil, name, arguments) }

    /// Memory as the processor sees it, but without setting anything off.
    public func peek(_ address: UInt32, _ count: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: count)
        swan_peek(s, address, &b, count)
        return b
    }
    @discardableResult
    public func poke(_ address: UInt32, _ bytes: [UInt8]) -> Bool { swan_poke(s, address, bytes, bytes.count) }

    /// Somewhere in memory as people write it.
    public static func hex(_ v: Any?) -> String {
        String(format: "0x%05X", UInt32(truncatingIfNeeded: (v as? NSNumber)?.int64Value ?? 0))
    }
    /// Where the debugger keeps the ports, which the processor has somewhere else altogether.
    public static let ports: UInt32 = 0x10_0000

    // MARK: States, and what's kept

    private func data(_ get: (UnsafeMutablePointer<Int>) -> UnsafeMutablePointer<UInt8>?) -> Data {
        var n = 0
        guard let p = get(&n) else { return Data() }
        defer { swan_bytes_free(p, n) }
        return Data(bytes: p, count: n)
    }
    public func saveState() -> Data { data { swan_save_state(s, $0) } }
    public func loadState(_ d: Data) throws {
        let e = d.withUnsafeBytes { swan_load_state(s, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        if let e = Self.take(e) { throw SwanError(e) }
    }
    /// What games have saved on the cartridge: empty if nothing has been.
    public var ram: Data { data { swan_ram(s, $0) } }
    @discardableResult
    public func loadRAM(_ d: Data) -> Bool {
        d.withUnsafeBytes { swan_load_ram(s, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }

    /// A moment there is to go back to, small.
    public func thumbnail(_ index: Int) -> (at: UInt64, width: Int, height: Int, pixels: [UInt32]) {
        var p = [UInt32](repeating: 0, count: Int(SWAN_THUMB_SIZE)), w: UInt32 = 0, h: UInt32 = 0
        let at = swan_thumbnail(s, index, &p, &w, &h)
        return (at, Int(w), Int(h), p)
    }
}
