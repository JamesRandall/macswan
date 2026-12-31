import SwanKit
import CGtk
import Foundation

/// MacSwan on Linux: a GNOME app (GTK 4 and libadwaita), one at a time, so
/// files opened again go to the one that's running. (The Mac's is UI/MacSwanApp.swift.)
@MainActor
enum App {
    nonisolated static let name = "MacSwan", id = "com.accidentalfish.MacSwan", command = "macswan"
    static let repository = "JamesRandall/macswan"
    /// What the shortcuts have in place of the Mac's Command key.
    static let key = "<Control>"
    static let about = "A WonderSwan emulator, free under the GPL.\n\nThanks to everyone who worked out how the console really behaves, and wrote it down.\n\nWonderSwan, WonderWitch and the rest are somebody else’s trademarks: nobody who made them has anything to do with this."

    static func main() -> Int32 {
        MainLoop.install()
        let app = Application(id: AppSettings.isSelfTest ? id + ".SelfTest" : id)
        app.onStartup {
            app.followSystemAppearance()
            Styles.install()
            Commands.install()
            _ = InputCenter.shared
            AppAgent.shared.start()
            Updates.start()
        }
        app.onActivate {
            if let w = app.windows.first { gtk_window_present(w) } else { first() }
        }
        app.onOpen { urls in
            guard let u = urls.first(where: Machine.canOpen) else { if app.windows.isEmpty { first() }; return }
            Machine.shared.open(u)
        }
        app.onShutdown { Machine.shared.switchOff(); AppSettings.store.synchronize() }
        return app.run(CommandLine.arguments)
    }

    private static func first() {
        switch LaunchScreen.preference {
        case .welcome: Windows.open(.welcome)
        case .console: Windows.open(.console)
        case .library: Windows.open(.library)
        }
        if WhatsNew.shouldShowOnLaunch() { MainLoop.after(0.5) { Windows.open(.whatsNew) } }
        if AppSettings.isSelfTest, ProcessInfo.processInfo.environment["MACSWAN_AGENT_SOCKET"] == nil { SelfTest.start() }
    }
}

/// The app's windows, opened from anywhere: one of each.
extension Windows {
    private static var there: [ID: Window] = [:]
    static func existing(_ id: ID) -> Window? { there[id] }

    static func open(_ id: ID) {
        if let w = there[id] { return w.present() }
        let w = make(id)
        there[id] = w
        Commands.shortcuts(w)
        w.onCloseRequest {
            // With the welcome screen as the opening screen, it's a place to come back to: closing the last other window brings it back.
            if id != .welcome, there.count == 1, LaunchScreen.preference == .welcome, !AppSettings.isSelfTest { open(.welcome) }
            return false
        }
        w.onDestroy { there[id] = nil }
        w.onActiveChanged { _ in
            // (Going from one of its windows to another isn't leaving it.)
            MainLoop.after(0.2) { Machine.shared.background(!there.values.contains { $0.isActive }) }
        }
        w.present()
    }
    static func dismiss(_ id: ID) { there[id]?.close() }

    private static func make(_ id: ID) -> Window {
        switch id {
        case .welcome: WelcomeWindow.make()
        case .console: ConsoleWindow.make()
        case .library: LibraryWindow.make()
        case .debugger: DebuggerWindow.make()
        case .video: VideoWindow.make()
        case .chips: ChipsWindow.make()
        case .cartridge: CartridgeWindow.make()
        case .agentSetup: AgentWindows.setup()
        case .agentLog: AgentWindows.log()
        case .whatsNew: WhatsNewWindow.make()
        }
    }
}

/// Everything the menus and shortcuts do.
@MainActor
struct Command {
    let id: String, title: () -> String, keys: [String], on: () -> Bool, ticked: (() -> Bool)?, run: () -> Void
    init(_ id: String, _ title: @autoclosure @escaping () -> String, _ keys: String..., when on: @autoclosure @escaping () -> Bool = true, ticked: (() -> Bool)? = nil, _ run: @escaping () -> Void) {
        (self.id, self.title, self.keys, self.on, self.ticked, self.run) = (id, title, keys, on, ticked, run)
    }
    /// For a menu.
    var item: MenuEntry { MenuItem(title(), "app." + id, accel: keys.first) }
}

@MainActor
enum Commands {
    private static var m: Machine { .shared }
    private static var s: AppSettings { .shared }
    private static func cmd(_ k: String) -> String { App.key + k }

    static let all: [Command] = [
        Command("open", "Open…", cmd("o")) { m.openGame() },
        Command("library", "Game Library", cmd("l")) { Windows.open(.library) },
        Command("again", m.cartridge?.isSource == true ? "Assemble Again" : "Start Again", cmd("b"), when: m.isOn) { m.reload() },
        Command("eject", "Eject", cmd("e"), when: m.isOn) { m.eject() },
        Command("clear-recent", "Clear Recent", when: !s.recentGames.isEmpty) { s.recentGames = [] },
        Command("quick-save", "Quick Save", cmd("s"), when: m.isOn) { m.quickSave() },
        Command("quick-load", "Quick Load", cmd("<Alt>s"), when: m.isOn) { m.quickLoad() },
        Command("save-state", "Save State As…", when: m.isOn) { m.saveStateAs() },
        Command("load-state", "Load State…") { m.loadStateFrom() },
        Command("screenshot", "Save Screenshot", cmd("<Shift>s"), when: m.isOn) { m.screenshot() },
        Command("copy-screenshot", "Copy Screenshot", cmd("<Shift>c"), when: m.isOn) { m.copyScreenshot() },
        Command("record", m.recording == nil ? "Record Movie" : "Stop Recording", cmd("<Shift>r"), when: m.isOn) { m.toggleRecording() },
        Command("pale", "As Its Own Screen Showed It", ticked: { s.paleColours }) { s.paleColours.toggle() },
        Command("icons", "Icons Beside the Picture", ticked: { s.showsIcons }) { s.showsIcons.toggle() },
        Command("size-2", "Twice the Size", cmd("1"), when: m.isOn) { ConsoleWindow.size(2) },
        Command("size-4", "Four Times the Size", cmd("2"), when: m.isOn) { ConsoleWindow.size(4) },
        Command("size-6", "Six Times the Size", cmd("3"), when: m.isOn) { ConsoleWindow.size(6) },
        Command("full-screen", "Full Screen", "F11") { ConsoleWindow.toggleFullScreen() },
        Command("pause", m.paused ? "Resume" : "Pause", cmd("p"), when: m.isOn) { m.togglePause() },
        Command("speed", "Full Speed", cmd("<Shift>f"), when: m.isOn, ticked: { m.fullSpeed }) { m.toggleSpeed() },
        Command("back-1", "Back 1 Second", when: m.isOn && s.rewindEnabled) { m.rewind(1) },
        Command("back-5", "Back 5 Seconds", cmd("z"), when: m.isOn && s.rewindEnabled) { m.rewind(5) },
        Command("back-30", "Back 30 Seconds", when: m.isOn && s.rewindEnabled) { m.rewind(30) },
        Command("timeline", "Rewind…", cmd("<Alt>z"), when: m.isOn && s.rewindEnabled) { Windows.open(.console); m.showingTimeline = true },
        Command("reset", "Reset", cmd("r"), when: m.isOn) { m.reset() },
        Command("power", "Power Cycle", cmd("<Alt>r"), when: m.isOn) { m.powerCycle() },
        Command("game", "About This Game", cmd("i"), when: m.isOn) { Windows.open(.cartridge) },
        Command("mute", "Mute", cmd("<Alt>m"), ticked: { s.muted }) { s.muted.toggle(); m.applyVolume() },
        Command("debugger", "Debugger", cmd("d"), when: m.isOn) { Windows.open(.debugger) },
        Command("video-memory", "Pictures in Memory", cmd("<Shift>d"), when: m.isOn) { Windows.open(.video) },
        Command("hardware", "Hardware", cmd("<Shift>h"), when: m.isOn) { Windows.open(.chips) },
        Command("step-over", "Step Over", "F6", when: m.isOn) { m.debugger.step("over") },
        Command("step-into", "Step Into", "F7", when: m.isOn) { m.debugger.f7(back: false) },
        Command("step-out", "Step Out", "F8", when: m.isOn) { m.debugger.step("out") },
        Command("step-frame", "Next Frame", "F9", when: m.isOn) { m.debugger.step("frame") },
        Command("step-line-over", "Next Source Line", when: m.isOn) { m.debugger.step("line_over") },
        Command("step-line", "Into Source Line", when: m.isOn) { m.debugger.step("line") },
        Command("step-scanline", "Next Scanline", when: m.isOn) { m.debugger.step("scanline") },
        Command("step-interrupt", "Next Interrupt", when: m.isOn) { m.debugger.step("interrupt") },
        Command("step-back", "Step Back", "<Shift>F7", when: m.isOn) { m.debugger.f7(back: true) },
        Command("run-back", "Run Backwards to Breakpoint", "<Shift>F5", when: m.isOn) { m.debugger.shiftF5() },
        Command("load-symbols", "Load Symbols…", when: m.isOn) { m.debugger.loadSymbols() },
        Command("forget-symbols", "Forget Symbols", when: m.isOn && m.debugger.symbolCount > 0) { m.debugger.run("clear_symbols") },
        Command("connect-agent", "Connect an AI Agent…") { Windows.open(.agentSetup) },
        Command("agent-log", "Activity Log") { Windows.open(.agentLog) },
        Command("welcome", "Welcome to \(App.name)") { Windows.open(.welcome) },
        Command("preferences", "Preferences", cmd("comma")) { SettingsWindow.show() },
        Command("shortcuts", "Keyboard Shortcuts", "<Control>question") { ShortcutsWindow.show() },
        Command("whats-new", "What’s New") { Windows.open(.whatsNew) },
        Command("check-updates", "Check for Updates…") { Updates.check() },
        Command("about", "About \(App.name)") { AboutWindow.show() },
        Command("quit", "Quit", "<Control>q") { Application.shared.quit() },
    ]
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func item(_ id: String) -> MenuEntry { byID[id]!.item }
    static func items(_ ids: String...) -> [MenuEntry] { ids.map(item) }
    static func isOn(_ id: String) -> Bool { byID[id]!.on() }

    static func install() {
        let map = OpaquePointer(Application.shared.app), object = Application.shared.object
        for c in all {
            let a = c.ticked.map { t in Action(toggle: c.id, isOn: t()) { _ in c.run() } } ?? Action(c.id) { c.run() }
            g_action_map_add_action(map, a.gAction)
            object.track { a.isEnabled = c.on(); if let t = c.ticked { a.isOn = t() } }
        }
        func choice(_ name: String, _ value: @escaping () -> String, _ set: @escaping (String) -> Void) {
            let a = Action(choice: name, value: value()) { if $0 != value() { set($0) } }
            g_action_map_add_action(map, a.gAction)
            object.track { a.value = value() }
        }
        choice("display", { s.displayStyle.rawValue }) { s.displayStyle = DisplayStyle(rawValue: $0) ?? .lcd }
        for (name, run) in [("open-path", { m.open(URL(fileURLWithPath: $0)) }), ("save-slot", { m.quickSave(Int($0) ?? 1) }), ("load-slot", { m.quickLoad(Int($0) ?? 1) })] as [(String, @MainActor (String) -> Void)] {
            let a = Action(about: name, run)
            g_action_map_add_action(map, a.gAction)
            if name != "open-path" { object.track { a.isEnabled = m.isOn } }
        }
    }

    /// They're each window's own, heard as a key comes back up from what has the keyboard: so that a text field keeps its own.
    static func shortcuts(_ w: Window) {
        w.shortcuts(all.filter { !$0.keys.isEmpty }.map { ("app." + $0.id, $0.keys) } + [("window.close", ["<Control>w"])])
    }

    // MARK: Menus

    static var recent: [MenuEntry] { s.recentGames.prefix(10).map { MenuItem(GameLibrary.tidy((($0 as NSString).lastPathComponent as NSString).deletingPathExtension), "app.open-path", target: $0) } }
    static var included: [MenuEntry] { Included.all.compactMap { p in p.url.map { MenuItem(p.title, "app.open-path", target: $0.path) } } }
    static var states: [MenuEntry] {
        [MenuSection { for i in 1..<5 { MenuItem("Save to Slot \(i)", "app.save-slot", target: "\(i)") } },
         MenuSection { for i in 1..<5 { MenuItem("Load Slot \(i)", "app.load-slot", target: "\(i)") } },
         MenuSection { items("save-state", "load-state") }]
    }
    static var game: [MenuEntry] {
        [MenuSection { item("open"); Submenu("Included") { included }; items("again", "eject") },
         MenuSection("Recent") { recent },
         MenuSection { item("game") }]
    }
    static var display: [MenuEntry] {
        [MenuSection { for d in DisplayStyle.allCases { MenuItem(d.name, "app.display", target: d.rawValue) } },
         MenuSection { items("pale", "icons") },
         MenuSection { items("size-2", "size-4", "size-6", "full-screen") }]
    }
    /// The one behind the button with three lines.
    static var main: [MenuEntry] {
        [MenuSection {
             Submenu("Game") { game; MenuSection { items("library", "clear-recent") } }
             Submenu("States and Pictures") { MenuSection { items("quick-save", "quick-load") }; Submenu("Slots") { states }; MenuSection { items("screenshot", "copy-screenshot", "record") } }
             Submenu("View") { display }
             Submenu("Console") {
                 MenuSection { items("pause", "speed", "mute") }
                 MenuSection { items("back-5", "timeline") }
                 MenuSection { items("reset", "power") }
             }
             Submenu("Debug") {
                 MenuSection { items("debugger", "video-memory", "hardware") }
                 MenuSection { items("step-over", "step-into", "step-out", "step-frame", "step-back", "run-back") }
                 MenuSection { items("load-symbols", "forget-symbols") }
             }
             Submenu("AI Agents") { items("connect-agent", "agent-log") }
         },
         MenuSection { items("welcome", "preferences", "shortcuts") },
         MenuSection { items("whats-new", "check-updates", "about", "quit") }]
    }
    /// A menu that keeps up with what it says.
    static func live(_ w: Widget, _ entries: @escaping () -> [MenuEntry], _ put: @escaping (Menu) -> Void) {
        var old = ""
        w.track {
            let new = entries(), now = String(describing: new)
            if now != old { old = now; put(Menu(entries: new)) }
        }
    }
}

enum Styles {
    @MainActor static func install() {
        let css = """
        .screen { background: black; }
        .slot { color: white; background: radial-gradient(circle, \(Look.lake.css(0.45)), black 70%); }
        .badge { background: alpha(black, 0.72); color: white; border-radius: 99px; padding: 8px 14px; font-weight: 600; }
        .count { background: alpha(currentColor, 0.12); border-radius: 99px; padding: 0 7px; }
        .new { background: @accent_bg_color; color: @accent_fg_color; border-radius: 99px; padding: 2px 8px; font-weight: 700; font-size: 80%; }
        .light-label { font-size: 6.5pt; font-weight: 600; opacity: 0.6; }
        .changed { color: @error_color; }
        .off { text-decoration: line-through; color: @error_color; }
        .sprite-back { background: #333; border-radius: 6px; }
        button.flag { min-width: 14px; padding: 2px 5px; font-family: monospace; }
        .mono { font-family: monospace; font-size: 95%; }
        .over { outline: 4px solid @accent_color; outline-offset: -8px; border-radius: 12px; }
        window.home { color: white; background-color: \(Look.night.css(1)); background-image: radial-gradient(circle at 76% 16%, \(Look.sky.css(0.26)), transparent 52%), radial-gradient(circle at 0% 100%, \(Look.reed.css(0.07)), transparent 56%), linear-gradient(\(Paint(0.14, 0.20, 0.32).css(1)), \(Look.night.css(1))); }
        window.home headerbar { background: transparent; color: white; }
        .icons { color: \(Look.pearl.css(1)); background: black; }
        .icons > * { opacity: 0.13; } .icons > .on { opacity: 0.9; }
        .home-card { background: alpha(white, 0.055); border-radius: 18px; padding: 16px; border: 1.5px solid alpha(white, 0.08); }
        .home-card:hover { background: alpha(white, 0.085); }
        .home-card.first { border-color: \(Look.sky.css(0.5)); } .home-card.second { border-color: \(Look.reed.css(0.5)); } .home-card.third { border-color: \(Look.coral.css(0.5)); }
        .home-card.first .of-card, image.sky { color: \(Look.sky.css(1)); } .home-card.second .of-card, image.reed { color: \(Look.reed.css(1)); } .home-card.third .of-card, image.coral { color: \(Look.coral.css(1)); }
        button.first, button.third { background: \(Look.lake.css(1)); color: white; } button.second { background: \(Paint(0.22, 0.46, 0.40).css(1)); color: white; }
        button.explore { background: alpha(white, 0.05); border-radius: 12px; padding: 12px; } button.explore:hover { background: alpha(white, 0.1); }
        button.tile { padding: 6px; border-radius: 14px; }
        """
        let provider = gtk_css_provider_new()!
        gtk_css_provider_load_from_string(provider, css)
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), OpaquePointer(provider), guint(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
        if let u = Files.shared("icons", source: "Resources/Linux/icons") { gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(gdk_display_get_default()), u.path) }
    }
}

/// A colour, for CSS and for Cairo.
struct Paint {
    let r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { (self.r, self.g, self.b) = (r, g, b) }
    init(_ rgb: Int) { self.init(Double(rgb >> 16 & 255) / 255, Double(rgb >> 8 & 255) / 255, Double(rgb & 255) / 255) }
    init(hue: Double, saturation s: Double, brightness v: Double) {
        let f = { (n: Double) -> Double in let k = (n + hue * 6).truncatingRemainder(dividingBy: 6); return v - v * s * max(0, min(k, 4 - k, 1)) }
        self.init(f(5), f(3), f(1))
    }
    func css(_ a: Double) -> String { "rgba(\(Int(r * 255)), \(Int(g * 255)), \(Int(b * 255)), \(a))" }
}

/// Pearl and pale blue, over a lake in the evening; and the coral of a swan's bill. (The Mac's Theme.)
enum Look {
    static let sky = Paint(0.60, 0.81, 0.97), lake = Paint(0.19, 0.45, 0.70), coral = Paint(0.97, 0.56, 0.43), reed = Paint(0.53, 0.76, 0.68), pearl = Paint(0.93, 0.95, 0.97), dusk = Paint(0.20, 0.25, 0.36), night = Paint(0.065, 0.085, 0.14)
}

/// What comes with the app: installed in its share folder, or in the source tree.
enum Files {
    static let root: URL? = {
        // (Apps/MacSwan/Linux/App.swift.)
        let u = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("Package.swift").path) ? u : nil
    }()
    static let executable = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
    /// Beside the executable, as scripts/install-linux.sh has it.
    static let installed: URL? = {
        let u = executable.deletingLastPathComponent().appendingPathComponent("share")
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("version").path) ? u : nil
    }()
    static func shared(_ name: String, source: String) -> URL? {
        [installed?.appendingPathComponent(name), installed == nil ? root?.appendingPathComponent(source) : nil].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    static var version: String? {
        installed.flatMap { try? String(contentsOf: $0.appendingPathComponent("version"), encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
