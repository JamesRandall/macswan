import SwanKit
import CGtk
import Foundation

/// What's in the console: what sort of thing it is, what's on it, and what's been saved.
@MainActor
enum CartridgeWindow {
    private static var m: Machine { .shared }

    static func make() -> Window {
        let bin = Bin()
        let bar = HeaderBar().end(Button(icon: "folder-symbolic") { Platform.open(Machine.savesFolder) }.tooltip("Show every game’s saves in Files"))
        let w = toolWindow("Game", 560, 720, header: bar, bin.expand())
        w.minimumSize(width: 460, height: 420)
        w.track {
            w.title = m.isOn ? m.title : "Game"
            bin.child = m.cartridge.map(page) ?? StatusPage(icon: "input-gaming-symbolic", title: "Nothing in it", description: "Open a game, and this is where to see what’s inside it.")
        }
        return w
    }

    private static func fact(_ n: String, _ v: String) -> ActionRow { ActionRow(n, subtitle: v).property().subtitleSelectable() }

    private static func page(_ c: Machine.Cartridge) -> Widget {
        let j = c.json, clock = yes(j["clock"]), saves = j["ram"] as? Int ?? 0 > 0
        return PreferencesPage {
            PreferencesGroup(title: "Cartridge") {
                fact("Title", words(j["title"]).isEmpty ? "It doesn’t say" : words(j["title"]))
                if !words(j["maker"]).isEmpty { fact("Maker", words(j["maker"])) }
                fact("Kind", words(j["kind"]))
                fact("Size", size(j["size"] as? Int ?? 0))
                fact("Number, version", "\(j["number"] ?? 0), \(j["version"] ?? 0)")
                fact("Mapper", words(j["mapper"]))
                fact("Held", ["right": "Upright, turned to the right", "left": "Upright, turned to the left", "over": "Upside down"][words(j["turn"])] ?? "The usual way")
                fact("Checksum", String(format: "%04X", j["checksum"] as? Int ?? 0) + (yes(j["checksumOK"]) ? ", right" : ", which is wrong: it may be damaged, or changed"))
                fact("CRC", words(j["crc"]).uppercased())
                fact("File", c.url.lastPathComponent).suffix(Button(icon: "folder-open-symbolic") { Platform.reveal(c.url) }.style("flat").align(vertical: GTK_ALIGN_CENTER).tooltip("Show in Files"))
            }
            PreferencesGroup(title: "Starting") { fact("Started by", m.hasRealBoot ? "Your boot ROM" : "\(App.name)’s own") }
            if saves || clock {
                PreferencesGroup(title: "Saved Games", description: "On the cartridge there’s \([saves ? words(j["save"]) : "", clock ? "a clock" : ""].filter { !$0.isEmpty }.joined(separator: ", and ")). It’s written as the game does it, and put back when it’s next played. The files are .sav: a plain copy\(clock ? ", with twelve bytes at the end for the clock" : "").") {
                    fact("Kept in", m.ramURL(c.url).lastPathComponent)
                    ButtonRow("Save a Copy…") { m.exportRAM() }
                    ButtonRow("Load…") { m.importRAM() }
                    ButtonRow("Clear…") {
                        Ask.confirm("Clear what this game has saved?", "Everything it’s saved is lost, and it’s switched off and on. This can’t be undone.", "_Clear") { m.clearRAM() }
                    }.style("destructive-action")
                }
            }
        }
    }
    private static func yes(_ v: Any?) -> Bool { v as? Bool ?? false }
    private static func words(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespaces) }
    static func size(_ n: Int) -> String { n >= 1 << 20 ? "\((Double(n) / Double(1 << 20)).formatted(.number.precision(.fractionLength(0...1)))) MB" : n >= 1024 ? "\((Double(n) / 1024).formatted(.number.precision(.fractionLength(0...1)))) KB" : "\(n) bytes" }
}
