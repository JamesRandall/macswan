import Foundation
import Observation
import SwanKit

/// What Settings remembers.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    /// Self-tests keep their settings (and files) apart from the user's.
    nonisolated static let selfTestFolder: URL? = ProcessInfo.processInfo.environment["MACSWAN_SELFTEST"].map { URL(fileURLWithPath: $0) }
    nonisolated static var isSelfTest: Bool { selfTestFolder != nil }
    nonisolated(unsafe) static let store: UserDefaults = {
        #if os(Linux)
        guard isSelfTest else { return KeptDefaults(suiteName: nil)! }
        #else
        guard isSelfTest else { return .standard }
        #endif
        let d = UserDefaults(suiteName: "com.accidentalfish.macswan.selftest")!
        d.removePersistentDomain(forName: "com.accidentalfish.macswan.selftest")
        return d
    }()
    /// Application Support/MacSwan.
    nonisolated static let folder: URL = {
        let base = selfTestFolder?.appendingPathComponent("Support")
            ?? URL.applicationSupportDirectory.appendingPathComponent("MacSwan")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    nonisolated static func folder(_ name: String) -> URL {
        let u = folder.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func get<T>(_ key: String, _ or: T) -> T { store.object(forKey: key) as? T ?? or }
    private static func set(_ key: String, _ v: Any?) { store.set(v, forKey: key) }

    var displayStyle = DisplayStyle(rawValue: get("displayStyle", "")) ?? .lcd { didSet { Self.set("displayStyle", displayStyle.rawValue) } }
    /// As its own screen showed things: grey on grey-green, or paler colours. Not as the game mixed them.
    var paleColours = get("paleColours", false) { didSet { Self.set("paleColours", paleColours) } }
    var volume = get("volume", 0.8) { didSet { Self.set("volume", volume) } }
    var muted = get("muted", false) { didSet { Self.set("muted", muted) } }
    /// Which console it is, and which way it's turned: "auto" goes by the game.
    var console = get("console", "auto") { didSet { Self.set("console", console) } }
    var turn = get("turn", "auto") { didSet { Self.set("turn", turn) } }
    /// Its own speaker's mono, and Hyper Voice can't be heard.
    var headphones = get("headphones", true) { didSet { Self.set("headphones", headphones) } }
    /// Whose console it is, which some games ask it. Empty is however it's been left.
    var owner = get("owner", "") { didSet { Self.set("owner", owner) } }
    /// The little lights beside the picture.
    var showsIcons = get("showsIcons", true) { didSet { Self.set("showsIcons", showsIcons) } }
    /// Whether to use the user's own boot ROMs, if they've added any.
    var usesBootRom = get("usesBootRom", true) { didSet { Self.set("usesBootRom", usesBootRom) } }
    var setup: Setup { Setup(console: console, turn: turn, boots: usesBootRom ? BootKind.allCases.compactMap { bootRom($0)?.path } : [], headphones: headphones, time: Setup.now) }
    var rewindEnabled = get("rewind", true) { didSet { Self.set("rewind", rewindEnabled) } }
    var pauseInBackground = get("pauseInBackground", false) { didSet { Self.set("pauseInBackground", pauseInBackground) } }
    var servesAgents = get("servesAgents", true) { didSet { Self.set("servesAgents", servesAgents) } }
    var recentGames: [String] = get("recentGames", []) { didSet { Self.set("recentGames", recentGames) } }
    var keyMap: [UInt16: KeyAction] = KeyAction.load() { didSet { KeyAction.save(keyMap) } }

    func remember(_ game: URL) {
        recentGames = Array(([game.path] + recentGames.filter { $0 != game.path }).prefix(12))
    }

    // MARK: The boot ROMs

    /// The grey console's is 4 KB, and the colour ones' 8.
    enum BootKind: String, CaseIterable, Identifiable {
        case grey = "WonderSwan", colour = "WonderSwan Color"
        var id: Self { self }
    }
    private static func bootFile(_ k: BootKind) -> URL { folder("Boot ROMs").appendingPathComponent(k.rawValue + ".rom") }
    /// The user's own, if they've added it.
    func bootRom(_ k: BootKind) -> URL? { FileManager.default.fileExists(atPath: Self.bootFile(k).path) ? Self.bootFile(k) : nil }
    /// What the core makes of a file: its "name", which "colour" it's for, and whether it's "valid" at all.
    static func look(_ u: URL) throws -> JSON {
        guard let r = try Swan.command("system", ["path": u.path]) as? JSON, r["valid"] as? Bool == true else { throw SwanError("“\(u.lastPathComponent)” isn’t a WonderSwan’s boot ROM: they’re 4 KB, or 8 KB for the colour ones.") }
        return r
    }
    /// Keeps a copy of a boot ROM, and uses it. Which console it's for is plain from the file.
    func addBootRom(_ u: URL) throws {
        let k: BootKind = try Self.look(u)["colour"] as? Bool == true ? .colour : .grey
        try Data(contentsOf: u).write(to: Self.bootFile(k), options: .atomic)
        usesBootRom = true
    }
    func removeBootRom(_ k: BootKind) { try? FileManager.default.removeItem(at: Self.bootFile(k)) }

    /// The console's own small memory: its owner, how loud it was. The grey one's and the colour ones' are different sizes.
    static func ownFile(colour: Bool) -> URL { folder("Consoles").appendingPathComponent((colour ? BootKind.colour : .grey).rawValue + ".eeprom") }

    /// Something that comes with the app: in its Resources, or in the source tree's.
    nonisolated static func resource(_ name: String) -> URL? {
        #if os(Linux)
        Files.shared(name, source: "resources/" + name)
        #else
        [Bundle.main.resourceURL, URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../resources").standardized]
            .compactMap { $0?.appendingPathComponent(name) }.first { FileManager.default.fileExists(atPath: $0.path) }
        #endif
    }
}

enum DisplayStyle: String, CaseIterable, Identifiable {
    case sharp, smooth, lcd
    var id: Self { self }
    var name: String {
        switch self {
        case .sharp: "Sharp Pixels"
        case .smooth: "Smooth"
        case .lcd: "LCD"
        }
    }
}
