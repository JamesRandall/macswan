import SwanKit
import SwiftUI

/// What's in the console: what sort of thing it is, what's on it, and what's been saved.
struct CartridgeWindow: View {
    @State private var machine = Machine.shared
    @State private var clearing = false

    var body: some View {
        Group {
            if let c = machine.cartridge {
                let j = c.json, clock = yes(j["clock"]), saves = j["ram"] as? Int ?? 0 > 0
                Form {
                    Section("Cartridge") {
                        LabeledContent("Title", value: words(j["title"]).isEmpty ? "It doesn’t say" : words(j["title"]))
                        if !words(j["maker"]).isEmpty { LabeledContent("Maker", value: words(j["maker"])) }
                        LabeledContent("Kind", value: words(j["kind"]))
                        LabeledContent("Size", value: size(j["size"] as? Int ?? 0))
                        LabeledContent("Number, version", value: "\(j["number"] ?? 0), \(j["version"] ?? 0)")
                        LabeledContent("Mapper", value: words(j["mapper"]))
                        LabeledContent("Held", value: ["right": "Upright, turned to the right", "left": "Upright, turned to the left", "over": "Upside down"][words(j["turn"])] ?? "The usual way")
                        LabeledContent("Checksum", value: String(format: "%04X", j["checksum"] as? Int ?? 0) + (yes(j["checksumOK"]) ? ", right" : ", which is wrong: it may be damaged, or changed"))
                        LabeledContent("CRC", value: words(j["crc"]).uppercased())
                        LabeledContent("File") { Button(c.url.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([c.url]) }.buttonStyle(.link).help("Show in Finder") }
                    }
                    Section("Starting") { LabeledContent("Started by", value: machine.hasRealBoot ? "Your boot ROM" : "MacSwan’s own") }
                    if saves || clock {
                    Section {
                        LabeledContent("Kept in", value: machine.ramURL(c.url).lastPathComponent)
                        HStack {
                            Button("Save a Copy…") { machine.exportRAM() }
                            Button("Load…") { machine.importRAM() }
                            Spacer()
                            Button("Clear…", role: .destructive) { clearing = true }
                        }
                    } header: { Text("Saved Games") } footer: {
                        Text("On the cartridge there’s \([saves ? words(j["save"]) : "", clock ? "a clock" : ""].filter { !$0.isEmpty }.joined(separator: ", and ")). It’s written as the game does it, and put back when it’s next played. The files are .sav: a plain copy\(clock ? ", with twelve bytes at the end for the clock" : "").").foregroundStyle(.secondary)
                    }
                    }
                }.formStyle(.grouped)
            } else {
                ContentUnavailableView("Nothing in it", systemImage: "gamecontroller", description: Text("Open a game, and this is where to see what’s inside it."))
            }
        }
        .frame(minWidth: 460, minHeight: 420)
        .navigationTitle(machine.isOn ? machine.title : "Game")
        .toolbar { Button { NSWorkspace.shared.open(Machine.savesFolder) } label: { Label("Saves Folder", systemImage: "folder") }.help("Show every game’s saves in the Finder") }
        .confirmationDialog("Clear what this game has saved?", isPresented: $clearing) { Button("Clear", role: .destructive) { machine.clearRAM() } } message: { Text("Everything it’s saved is lost, and it’s switched off and on. This can’t be undone.") }
    }
    private func words(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespaces) }
    private func yes(_ v: Any?) -> Bool { v as? Bool ?? false }
    private func size(_ n: Int) -> String { Int64(n).formatted(.byteCount(style: .memory)) }
}
