import GameController
import SwanKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Picture & Sound", systemImage: "display") { PictureSettings() }
            Tab("Controls", systemImage: "gamecontroller") { ControllerSettings() }
            Tab("Boot ROMs", systemImage: "memorychip") { BootRomView() }
        }
        .frame(width: 580)
    }
}

private struct GeneralSettings: View {
    @State private var s = AppSettings.shared
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    var body: some View {
        Form {
            Picker("When MacSwan opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }
            Section("Console") {
                Picker(selection: $s.console) { Text("Whichever suits").tag("auto"); Text("WonderSwan").tag("wonderswan"); Text("WonderSwan Color").tag("color"); Text("SwanCrystal").tag("crystal"); Text("Pocket Challenge V2").tag("pcv2") } label: { Text("Console"); Text("A cartridge says whether it wants colour. Some that don’t need it have more to show on a Color or a SwanCrystal.") }
                    .onChange(of: s.console) { Machine.shared.setupChanged() }
                Picker(selection: $s.turn) { Text("As the game says").tag("auto"); Text("Not turned").tag("none"); Text("To the right").tag("right"); Text("To the left").tag("left"); Text("Upside down").tag("over") } label: { Text("Turn the picture"); Text("For games played with the console on its end. The buttons turn with it. Changing either of these starts the game again.") }
                    .onChange(of: s.turn) { Machine.shared.setupChanged() }
                TextField(text: $s.owner, prompt: Text("MACSWAN")) { Text("Whose it is"); Text("The console remembers a name, and some games use it: up to sixteen letters and figures.") }
                    .onChange(of: s.owner) { Machine.shared.optionsChanged() }
            }
            Section("Running") {
                Toggle(isOn: $s.rewindEnabled) { Text("Rewind"); Text("Keeps the last minute, to go back to and for the debugger’s backwards steps.") }.onChange(of: s.rewindEnabled) { Machine.shared.optionsChanged() }
                Toggle("Pause when MacSwan is in the background", isOn: $s.pauseInBackground)
            }
            Section("AI Agents") {
                Toggle(isOn: $s.servesAgents) { Text("Let agents attach"); Text("Programs on this Mac, run by you, can work the console with MCP. Changes when MacSwan next opens.") }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct PictureSettings: View {
    @State private var s = AppSettings.shared
    var body: some View {
        Form {
            Section("Picture") {
                Picker("Style", selection: $s.displayStyle) { ForEach(DisplayStyle.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                Toggle("Icons beside the picture", isOn: $s.showsIcons)
                Toggle(isOn: $s.paleColours) { Text("As its own screen showed it"); Text("Greys on a grey-green sheet, or colours about as pale as they were.") }
            }
            Section("Sound") {
                Slider(value: $s.volume, in: 0...1) { Text("Volume") } minimumValueLabel: { Image(systemName: "speaker") } maximumValueLabel: { Image(systemName: "speaker.wave.3") }
                    .onChange(of: s.volume) { Machine.shared.applyVolume() }
                Toggle(isOn: $s.headphones) { Text("Headphones in"); Text("Its own speaker isn’t stereo, and Hyper Voice can only be heard in headphones. Some games ask which it is.") }.onChange(of: s.headphones) { Machine.shared.optionsChanged() }
                Toggle("Mute", isOn: $s.muted).onChange(of: s.muted) { Machine.shared.applyVolume() }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct ControllerSettings: View {
    @State private var s = AppSettings.shared
    @State private var waiting: KeyAction?
    @State private var monitor: Any?
    @State private var connected: [String] = []
    private let columns = [GridItem(.flexible(), spacing: 20), GridItem(.flexible())]

    var body: some View {
        Form {
            Section {
                LabeledContent("Connected", value: connected.isEmpty ? "None: use the keyboard" : connected.joined(separator: ", "))
            } header: { Text("Controllers") } footer: { Text("Any controller that works with your Mac works here. The D-pad or left stick is the first set of direction buttons, and the right stick’s the second. In a game held upright the four face buttons are the second set too, with A and B on the shoulders. Menu is Start.").foregroundStyle(.secondary) }
            Section {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(KeyAction.allCases) { a in
                        HStack {
                            Text(a.name)
                            Spacer()
                            Button(waiting == a ? "Press a key…" : keys(a)) { wait(a) }.frame(minWidth: 90).foregroundStyle(waiting == a ? Color.accentColor : .primary)
                        }.font(.callout)
                    }
                }
            } header: { HStack { Text("Keyboard"); Spacer(); Button("Restore Defaults") { s.keyMap = KeyAction.standard } } } footer: { Text("The console has two sets of four, X and Y. The first here is what steers: X, or Y in a game held upright. Up is always up on the picture. Delete clears a key.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).frame(height: 560)
        .onAppear { list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in list() }
        .onDisappear { stop() }
    }
    private func list() { connected = GCController.controllers().map { $0.vendorName ?? "Controller" } }
    private func keys(_ a: KeyAction) -> String {
        let k = s.keyMap.filter { $0.value == a }.keys.sorted().map(KeyAction.keyName)
        return k.isEmpty ? "—" : k.joined(separator: ", ")
    }
    private func wait(_ a: KeyAction) {
        stop()
        waiting = a
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            if e.type == .flagsChanged, e.modifierFlags.isDisjoint(with: [.shift, .control, .option]) { return e }
            var m = s.keyMap.filter { $0.value != a }
            if e.keyCode != 51 { m[e.keyCode] = a }
            if e.keyCode != 53 { s.keyMap = m }
            stop()
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; waiting = nil }
}

/// The consoles' own boot ROMs, for those who have them.
struct BootRomView: View {
    @State private var s = AppSettings.shared
    @State private var there: [AppSettings.BootKind: String] = [:]
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                ForEach(AppSettings.BootKind.allCases) { k in
                    LabeledContent {
                        Text(there[k] ?? "Not added").foregroundStyle(.secondary)
                        if there[k] != nil { Button("Remove") { s.removeBootRom(k); look(); Machine.shared.bootRomChanged() } }
                    } label: { Text(k.rawValue); Text(k == .grey ? "4 KB" : "8 KB. The SwanCrystal’s goes here too.") }
                }
                Toggle(isOn: $s.usesBootRom) { Text("Use them"); Text("Otherwise everything’s started by MacSwan’s own.") }
                    .disabled(there.isEmpty).onChange(of: s.usesBootRom) { Machine.shared.bootRomChanged() }
                Button("Add a Boot ROM…") { choose() }
                if let error { Text(error).foregroundStyle(.red) }
            } header: { Text("Boot ROMs") } footer: {
                Text("A WonderSwan starts with a small ROM of its own, before the cartridge. That’s Bandai’s, so it isn’t included: MacSwan has one of its own instead, which leaves everything the way games expect to find it, so there’s no need of theirs to play.\n\nIf you’ve copied the ROM from a console of yours, add it here. You’ll get its opening picture and jingle; and its settings, if you hold Start as it’s switched on, where you can type in your name and birthday. It stays on this Mac. Adding one starts the game again.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .onAppear { look() }
        .dropDestination(for: URL.self) { u, _ in u.forEach(add); return true }
    }
    private func look() {
        there = AppSettings.BootKind.allCases.reduce(into: [:]) { d, k in if let u = s.bootRom(k) { d[k] = "Added · CRC " + ((try? AppSettings.look(u))?["crc"] as? String ?? "").uppercased() } }
    }
    private func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.message = "Choose a WonderSwan’s boot ROM: a file of 4 KB, or 8 KB for the colour ones"
        if p.runModal() == .OK { p.urls.forEach(add) }
    }
    private func add(_ u: URL) {
        do { try s.addBootRom(u); error = nil; Machine.shared.bootRomChanged() } catch { self.error = error.localizedDescription }
        look()
    }
}
