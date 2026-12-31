import SwanKit
import CGtk
import Foundation

@MainActor
enum SettingsWindow {
    private static var s: AppSettings { .shared }
    private static var m: Machine { .shared }
    private(set) static var open: Dialog?

    static func show() { show("general") }
    static func show(_ page: String) {
        if open != nil { return }
        let pages = ViewStack().add(general(), name: "general", title: "General", icon: "preferences-system-symbolic")
            .add(picture(), name: "picture", title: "Picture & Sound", icon: "video-display-symbolic")
            .add(controllers(), name: "controls", title: "Controls", icon: "input-gaming-symbolic").add(BootRom.page(), name: "boot", title: "Boot ROMs", icon: "application-x-firmware-symbolic")
        pages.visible = page
        let d = Dialog(title: "Preferences", content: ToolbarView(content: pages).top(HeaderBar(title: pages.switcher(narrow: true))), width: 740, height: 620)
        open = d
        d.onClosed { open = nil }
        d.present(over: Ask.parent)
    }

    /// A switch for a setting, that follows it wherever it's changed.
    static func toggle(_ title: String, _ about: String? = nil, _ path: ReferenceWritableKeyPath<AppSettings, Bool>, _ then: @escaping () -> Void = {}) -> SwitchRow {
        let r = SwitchRow(title, subtitle: about, isOn: s[keyPath: path]) { if s[keyPath: path] != $0 { s[keyPath: path] = $0; then() } }
        r.track { r.isOn = s[keyPath: path] }
        return r
    }
    static func pick<T: Equatable>(_ title: String, _ about: String? = nil, _ all: [(T, String)], _ path: ReferenceWritableKeyPath<AppSettings, T>, _ then: @escaping () -> Void = {}) -> ComboRow {
        let r = ComboRow(title, subtitle: about, items: all.map(\.1), selected: all.firstIndex { $0.0 == s[keyPath: path] } ?? 0) { if s[keyPath: path] != all[$0].0 { s[keyPath: path] = all[$0].0; then() } }
        linux_preferences_combo_row_full_labels(cast(r.widget))
        r.track { r.selected = all.firstIndex { $0.0 == s[keyPath: path] } ?? 0 }
        return r
    }
    private static func general() -> Widget {
        let all = LaunchScreen.allCases
        return PreferencesPage {
            PreferencesGroup {
                ComboRow("When \(App.name) opens, show", items: all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
                Updates.row()
            }
            PreferencesGroup(title: "Console") {
                pick("Console", "A cartridge says whether it wants colour. Some that don’t need it have more to show on a Color or a SwanCrystal.", consoles, \.console) { m.setupChanged() }
                pick("Turn the picture", "For games played with the console on its end. The buttons turn with it. Changing either of these starts the game again.", turns, \.turn) { m.setupChanged() }
                EntryRow("Whose it is", text: s.owner) { s.owner = $0; m.optionsChanged() }
                Label("The console remembers a name, and some games use it: up to sixteen letters and figures.", style: "caption", "dim-label").xalign(0).wrap().margin(horizontal: 12, vertical: 8)
            }
            PreferencesGroup(title: "Running") {
                toggle("Rewind", "Keeps the last minute, to go back to and for the debugger’s backwards steps.", \.rewindEnabled) { m.optionsChanged() }
                toggle("Pause when \(App.name) is in the background", nil, \.pauseInBackground)
            }
            PreferencesGroup(title: "AI Agents") {
                toggle("Let agents attach", "Programs on this computer, run by you, can work the console with MCP. Changes when \(App.name) next opens.", \.servesAgents)
            }
        }
    }

    static let consoles = [("auto", "Whichever suits"), ("wonderswan", "WonderSwan"), ("color", "WonderSwan Color"), ("crystal", "SwanCrystal"), ("pcv2", "Pocket Challenge V2")]
    static let turns = [("auto", "As the game says"), ("none", "Not turned"), ("right", "To the right"), ("left", "To the left"), ("over", "Upside down")]

    private static func picture() -> Widget {
        let volume = Scale(value: s.volume, range: 0...1, step: 0.05) { s.volume = $0; m.applyVolume() }.drawValue(false).size(width: 240).accessibleLabel("Volume")
        return PreferencesPage {
            PreferencesGroup(title: "Picture") {
                pick("Style", nil, DisplayStyle.allCases.map { ($0, $0.name) }, \.displayStyle)
                toggle("Icons beside the picture", nil, \.showsIcons)
                toggle("As its own screen showed it", "Greys on a grey-green sheet, or colours about as pale as they were.", \.paleColours)
            }
            PreferencesGroup(title: "Sound") {
                ActionRow("Volume").suffix(volume)
                toggle("Headphones in", "Its own speaker isn’t stereo, and Hyper Voice can only be heard in headphones. Some games ask which it is.", \.headphones) { m.optionsChanged() }
                toggle("Mute", nil, \.muted) { m.applyVolume() }
            }
        }
    }

    private static func controllers() -> Widget {
        let connected = ActionRow("Connected")
        connected.track { let n = InputCenter.shared.names; connected.subtitle = n.isEmpty ? "None: use the keyboard" : n.joined(separator: ", ") }
        return PreferencesPage {
            PreferencesGroup(title: "Controllers", description: "Any controller that works with your computer works here. The D-pad or left stick is the first set of direction buttons, and the right stick’s the second. In a game held upright the four face buttons are the second set too, with A and B on the shoulders. Start is Start.") { connected }
            PreferencesGroup(title: "Keyboard", description: "The console has two sets of four, X and Y. The first here is what steers: X, or Y in a game held upright. Up is always up on the picture. Click a key to change it. Backspace clears it, and Esc leaves it as it was.") { KeyRows.make(KeyAction.allCases) }.headerSuffix(Button("Restore Defaults") { s.keyMap = KeyAction.standard }.style("flat"))
        }
    }
}

/// Which keys do what, to change.
@MainActor
enum KeyRows {
    private static var s: AppSettings { .shared }
    static func make(_ all: [KeyAction]) -> [Widget] { all.map(row) }
    private static func row(_ a: KeyAction) -> Widget {
        let b = Button().align(vertical: GTK_ALIGN_CENTER).size(width: 130)
        var waiting = false
        func label() {
            let k = s.keyMap.filter { $0.value == a }.keys.sorted().map(KeyAction.keyName)
            b.label = waiting ? "Press a key…" : k.isEmpty ? "—" : k.joined(separator: ", ")
        }
        b.track { label() }
        b.onClicked { waiting = true; b.grabFocus(); label() }
        let keys = KeyController()
        keys.phase(GTK_PHASE_CAPTURE)
        keys.onPressed { _, code, _ in
            guard waiting, let k = PCKeys.macCode(code) else { return false }
            waiting = false
            var m = s.keyMap.filter { $0.value != a }
            if k != 51 { m[k] = a }
            if k != 53 { s.keyMap = m }
            label()
            return true
        }
        b.add(keys)
        let focus = FocusController()
        focus.onLeave { waiting = false; label() }
        b.add(focus)
        return ActionRow(a.name).suffix(b)
    }
}

/// The consoles' own boot ROMs, for those who have them.
@MainActor
enum BootRom {
    private static var s: AppSettings { .shared }
    static func page() -> Widget {
        let kinds = AppSettings.BootKind.allCases
        let rows = kinds.map { ActionRow($0.rawValue, subtitle: $0 == .grey ? "4 KB" : "8 KB. The SwanCrystal’s goes here too.") }
        let there = kinds.map { _ in Label("", style: "dim-label").align(vertical: GTK_ALIGN_CENTER) }, remove = kinds.map { _ in Button("Remove").align(vertical: GTK_ALIGN_CENTER) }
        let wrong = Label("", style: "error").xalign(0).wrap().margin(top: 8)
        let use = SettingsWindow.toggle("Use them", "Otherwise everything’s started by \(App.name)’s own.", \.usesBootRom) { Machine.shared.bootRomChanged() }
        func look() {
            for (i, k) in kinds.enumerated() {
                let u = s.bootRom(k)
                there[i].text = u.map { "Added · CRC " + ((try? AppSettings.look($0))?["crc"] as? String ?? "").uppercased() } ?? "Not added"
                remove[i].isVisible = u != nil
            }
            use.isEnabled = kinds.contains { s.bootRom($0) != nil }
        }
        func done(_ e: String?) { wrong.isVisible = e != nil; wrong.text = e ?? ""; look() }
        func add(_ all: [URL]) {
            var e: String?
            for u in all { do { try s.addBootRom(u); Machine.shared.bootRomChanged() } catch { e = error.localizedDescription } }
            done(e)
        }
        for (i, k) in kinds.enumerated() {
            rows[i].suffix(there[i]).suffix(remove[i])
            remove[i].onClicked { s.removeBootRom(k); done(nil); Machine.shared.bootRomChanged() }
        }
        done(nil)
        let about = "A WonderSwan starts with a small ROM of its own, before the cartridge. That’s Bandai’s, so it isn’t included: \(App.name) has one of its own instead, which leaves everything the way games expect to find it, so there’s no need of theirs to play.\n\nIf you’ve copied the ROM from a console of yours, add it here. You’ll get its opening picture and jingle; and its settings, if you hold Start as it’s switched on, where you can type in your name and birthday. It stays on this computer. Adding one starts the game again."
        let choose = Button("Add a Boot ROM…") { Platform.chooseSeveral([], "Choose a WonderSwan’s boot ROM: a file of 4 KB, or 8 KB for the colour ones", add) }.align(horizontal: GTK_ALIGN_START).margin(top: 12)
        let page = PreferencesPage {
            PreferencesGroup(title: "Boot ROMs") { for r in rows { r }; use; choose; wrong }
            PreferencesGroup { Label(about, style: "dim-label").xalign(0).wrap() }
        }
        page.onDropFiles { u, _, _ in add(u); return true }
        return page
    }
}
