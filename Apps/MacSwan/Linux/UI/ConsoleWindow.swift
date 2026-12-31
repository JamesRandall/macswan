import SwanKit
import CGtk
import Foundation

/// The console's window: its screen, and what's along the top.
@MainActor
enum ConsoleWindow {
    private(set) static weak var area: GLArea?
    /// The picture, and the icons beside it.
    private static weak var whole: Box?
    private static let strip: Int32 = 30
    /// How much the picture's place is short of the window's, across and down.
    static var beside: (Int32, Int32) { whole.flatMap { w in area.map { (w.width - $0.width, w.height - $0.height) } } ?? (0, 0) }
    private static var m: Machine { .shared }

    static func make() -> Window {
        let w = Window(title: App.name, width: 926, height: 623), screen = screen(), beside = Box(.horizontal), icons = icons()
        area = screen
        beside.append(screen)
        beside.append(icons)
        whole = beside
        let slot = EmptySlot.make()
        let badge = Button { m.stopReason == nil ? m.resume() : Windows.open(.debugger) }.style("badge", "flat").align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START).margin(14)
        let notice = Label("", style: "badge").align(horizontal: GTK_ALIGN_CENTER, vertical: GTK_ALIGN_END).margin(bottom: 24).canTarget(false)
        let over = Overlay(beside) { slot; badge; notice }
        over.style("screen")
        over.track {
            slot.isVisible = !m.isOn
            badge.isVisible = m.isOn && (m.paused || m.stopReason != nil)
            badge.label = m.stopReason ?? "Paused"
            notice.isVisible = m.notice != nil
            if let n = m.notice { notice.text = n }
        }
        // The strip its own screen has at the edge: beside the picture, or below it when that's turned.
        beside.track {
            let tall = m.isUpright
            gtk_orientable_set_orientation(cast(beside.widget), tall ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL)
            gtk_orientable_set_orientation(cast(icons.widget), tall ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL)
            icons.size(width: tall ? -1 : strip, height: tall ? strip : -1)
            // (Said outright, as what's in it wants all the room there is.)
            icons.expand(horizontal: tall, vertical: !tall)
            icons.isVisible = m.isOn && AppSettings.shared.showsIcons
        }
        over.onDropFiles { u, _, _ in
            guard let f = u.first(where: Machine.canOpen) else { return false }
            m.open(f)
            return true
        }

        let title = WindowTitle(App.name), view = ToolbarView(content: over).top(toolbar(title))
        w.content = view
        w.minimumSize(width: 480, height: 367)
        w.track { w.title = m.title; title.title = m.title; title.subtitle = subtitle }
        w.object.onChange("fullscreened") { view.revealsTopBars = !w.isFullscreen }
        // (Said once, and then forgotten.)
        w.track { if let e = m.error { MainLoop.after(0) { m.error = nil; Ask.tell(App.name, e) } } }
        w.track { if m.showingTimeline { MainLoop.after(0) { RewindDialog.show(over: w) } } }
        w.track { _ = m.isOn; MainLoop.after(0) { if m.isOn { screen.grabFocus() } } }
        w.onDestroy { m.switchOff(); m.renderer = nil }
        return w
    }

    private static var subtitle: String {
        guard let c = m.cartridge else { return "Nothing in it" }
        var s = [c.isSource ? "Assembled from source" : "", m.console].filter { !$0.isEmpty }
        if m.crashed { s.append("it’s crashed") }
        if m.fullSpeed { s.append(String(format: "%.1f× speed", m.speed)) }
        return s.joined(separator: " · ")
    }

    /// What lights up beside the picture.
    private static func icons() -> Box {
        func rectangle(_ w: Double, _ h: Double) -> Widget { shape { c, x, y in c.roundedRectangle(x - w / 2, y - h / 2, w, h, radius: 1.5) } }
        func shape(_ draw: @escaping @MainActor (Cairo, Double, Double) -> Void) -> Widget { DrawingArea(width: 14, height: 14) { c, w, h in c.paint(Look.pearl); draw(c, w / 2, h / 2); c.fill() } }
        let sound = Icon("audio-headphones-symbolic", size: 14).style("on")
        sound.track { let h = AppSettings.shared.headphones; sound.name = h ? "audio-headphones-symbolic" : "audio-volume-high-symbolic"; sound.tooltip(h ? "Headphones" : "Its speaker") }
        let all: [(id: String, name: String, look: Widget)] = [
            ("sleep", "Asleep", Icon("weather-clear-night-symbolic", size: 14)), ("horizontal", "Hold it the usual way", rectangle(13, 9)), ("vertical", "Hold it upright", rectangle(9, 13)),
            ("dot1", "First dot", shape { $0.circle($1, $2, radius: 3) }), ("dot2", "Second dot", shape { $0.circle($1, $2, radius: 4) }), ("dot3", "Third dot", shape { $0.circle($1, $2, radius: 5.5) }),
        ]
        let b = Box(.vertical, spacing: 12) { Spacer(); sound; for i in all { i.look.tooltip(i.name) }; Spacer() }.style("icons")
        b.track { for i in all { let on = m.icons.contains(i.id); i.look.setStyle("on", on); i.look.accessibleLabel("\(i.name): \(on ? "on" : "off")") } }
        return b
    }

    // MARK: Along the top

    private static func toolbar(_ title: WindowTitle) -> HeaderBar {
        let bar = HeaderBar(title: title)
        func button(_ icon: String, _ help: String, _ id: String) -> Button { Button(icon: icon).action("app." + id).tooltip(help) }
        func split(_ icon: String, _ help: String, _ id: String, _ entries: @escaping () -> [MenuEntry]) -> SplitButton {
            let b = SplitButton(icon: icon, menu: Menu(entries: [])) { Commands.all.first { $0.id == id }?.run() }
            Commands.live(b, entries) { b.setMenu($0) }
            return b.tooltip(help)
        }
        let pause = button("media-playback-pause-symbolic", "Pause", "pause"), record = button("media-record-symbolic", "Record a movie", "record")
        pause.track { pause.iconName = m.paused ? "media-playback-start-symbolic" : "media-playback-pause-symbolic"; pause.tooltip(m.paused ? "Resume" : "Pause") }
        record.track { record.iconName = m.recording == nil ? "media-record-symbolic" : "media-playback-stop-symbolic"; record.setStyle("error", m.recording != nil); record.tooltip(m.recording == nil ? "Record a movie" : "Stop recording") }
        let speed = ToggleButton(icon: "media-seek-forward-symbolic").action("app.speed").tooltip("Run as fast as possible")
        let state = split("document-save-symbolic", "Save where you are", "quick-save") { Commands.states }
        let rewind = split("media-seek-backward-symbolic", "Go back 5 seconds", "back-5") { [MenuSection { Commands.items("back-1", "back-5", "back-30") }, MenuSection { Commands.item("timeline") }] }
        rewind.track { rewind.isEnabled = Commands.isOn("back-5") }
        state.track { state.isEnabled = m.isOn }
        for b in [button("view-grid-symbolic", "The Game Library", "library"), split("document-open-symbolic", "Open a game", "open") { Commands.game },
                  button("view-refresh-symbolic", "Start again", "reset"), rewind, pause, speed] as [Widget] { bar.start(b) }
        let menu = MenuButton(icon: "open-menu-symbolic").primary().tooltip("Menu")
        Commands.live(menu, { Commands.main }) { menu.menu = $0 }
        bar.end(menu)
        bar.end(Box(.horizontal, spacing: 10) {
            agentLight()
            light("POWER", Look.sky) { m.isOn }
            light("SAVE", Paint(0.2, 0.82, 0.35)) { m.saving }
        }.margin(horizontal: 8))
        for b in [state, record, button("camera-photo-symbolic", "Save a screenshot", "screenshot")] as [Widget] { bar.end(b) }
        return bar
    }
    private static func bulb(_ name: String, _ colour: Paint, _ on: @escaping () -> Bool) -> Box {
        weak var me: DrawingArea?
        let d = DrawingArea(width: 11, height: 11) { c, w, h in
            let lit = on()
            if lit { c.paint(colour, 0.3); c.circle(Double(w) / 2, Double(h) / 2, radius: 5.5); c.fill(); c.paint(colour) } else if let me { c.foreground(of: me, alpha: 0.25) }
            c.circle(Double(w) / 2, Double(h) / 2, radius: 3.5)
            c.fill()
        }
        me = d
        d.align(horizontal: GTK_ALIGN_CENTER)
        let b = Box(.vertical, spacing: 1) { d; Label(name, style: "light-label") }.align(vertical: GTK_ALIGN_CENTER)
        b.track { b.accessibleLabel("\(name) light \(on() ? "on" : "off")"); d.queueDraw() }
        return b
    }
    private static func light(_ name: String, _ colour: Paint, _ on: @escaping () -> Bool) -> Widget { bulb(name, colour, on) }
    /// An agent's attached; and it's lit while it's doing something.
    private static func agentLight() -> Widget {
        let log = AgentLog.shared, b = Button(child: bulb("MCP", Paint(0.2, 0.82, 0.35)) { AgentLog.shared.callsRunning > 0 }) { Windows.open(.agentLog) }.style("flat")
        b.track {
            b.isVisible = log.connections > 0
            b.tooltip(log.connections == 1 ? "An AI agent is attached: click for the activity log" : "\(log.connections) AI agents are attached: click for the activity log")
        }
        return b
    }

    static func size(_ n: Int) {
        guard let w = Windows.existing(.console), let whole, !w.isFullscreen else { return }
        let p = m.host?.published.picture ?? Picture(), extra = w.height - whole.height, tall = p.height > p.width, strip = AppSettings.shared.showsIcons ? strip : 0
        w.setDefaultSize(width: max(480, Int32(p.width * n) + (tall ? 0 : strip)), height: Int32(p.height * n) + extra + (tall ? strip : 0))
    }
    static func toggleFullScreen() { if let w = Windows.existing(.console) { w.isFullscreen.toggle() } }

    // MARK: The screen

    private static func screen() -> GLArea {
        let a = GLArea(), r = Renderer()
        m.renderer = r
        a.focusable(true).expand()
        a.onRealize {
            a.makeCurrent()
            if let e = a.errorMessage { return NSLog("\(App.name): there’s no OpenGL: \(e)") }
            r.setUp()
        }
        a.onUnrealize { a.makeCurrent(); r.tearDown() }
        a.onRender { r.draw(width: Int(a.width * a.scale), height: Int(a.height * a.scale)); return true }
        a.onTick { _ in if r.isBehind { a.queueRender() }; return true }
        a.track {
            let s = AppSettings.shared
            _ = (s.displayStyle, s.paleColours, m.paused, m.fullSpeed)
            a.queueRender()
        }

        let keys = KeyController(), pressed = Pressed()
        keys.onPressed { value, code, state in
            // (Shortcuts are the menus'.)
            if state.rawValue & (GDK_CONTROL_MASK.rawValue | GDK_ALT_MASK.rawValue | GDK_SUPER_MASK.rawValue) != 0, !PCKeys.modifiers.contains(PCKeys.macCode(code) ?? 0) { return false }
            if value == UInt32(GDK_KEY_Escape), let w = Windows.existing(.console), w.isFullscreen { w.isFullscreen = false; return true }
            guard let k = PCKeys.macCode(code), InputCenter.shared.key(k, down: true) else { return false }
            pressed.keys.insert(code)
            return true
        }
        keys.onReleased { _, code, _ in if pressed.keys.remove(code) != nil, let k = PCKeys.macCode(code) { _ = InputCenter.shared.key(k, down: false) } }
        a.add(keys)
        let focus = FocusController()
        focus.onLeave { pressed.keys = []; InputCenter.shared.releaseKeys() }
        a.add(focus)
        a.onClick { _, _, _ in a.grabFocus() }
        return a
    }
    private final class Pressed { var keys: Set<UInt32> = [] }
}

extension PCKeys {
    static let modifiers: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62]
}

/// The window, with nothing in the console.
@MainActor
enum EmptySlot {
    static func make() -> Widget {
        let programs = Box(.horizontal, spacing: 14) {
            for p in Included.all {
                Button(child: Cover(.drawn(title: p.title, detail: p.detail, hue: p.hue), size: 116)) { if let u = p.url { Machine.shared.open(u) } }.style("flat", "tile").tooltip(p.about).accessibleLabel(p.title)
            }
        }.align(horizontal: GTK_ALIGN_CENTER)
        return Box(.vertical, spacing: 18) {
            LittleButtons.make(26)
            Label("Nothing’s in it", style: "title-1").centred()
            Label("Drop a game here, or open one. Or try something that comes with \(App.name).", style: "dim-label").wrap().centred()
            Box(.horizontal, spacing: 8) {
                Button("Game Library").action("app.library").style("pill")
                Button("Open…").action("app.open").style("pill", "suggested-action")
            }.align(horizontal: GTK_ALIGN_CENTER)
            programs
        }.align(vertical: GTK_ALIGN_CENTER).wrapped("slot")
    }
}

extension Widget {
    /// In something that fills the space it's given, with a style.
    @MainActor func wrapped(_ style: String) -> Widget { Box(.vertical) { self.expand(vertical: true) }.expand().style(style) }
}

/// The last minute, as pictures to go back to.
@MainActor
enum RewindDialog {
    static func show(over w: Window) {
        let m = Machine.shared, wasPaused = m.paused
        m.pause()
        Task { @MainActor in
            let r = try? await m.host?.answer({ s -> (UInt64, [(at: UInt64, width: Int, height: Int, pixels: [UInt32])]) in
                let n = (s.object("timeline")["snapshots"] as? [Any])?.count ?? 0
                return (s.now, (0..<n).map { s.thumbnail($0) })
            })
            // (It may have been thought better of.)
            guard m.showingTimeline else { if !wasPaused { m.resume() }; return }
            let (now, all) = r ?? (0, []), hz = m.host?.hz ?? 1
            let shots = all.compactMap { s in CGImage.pixels(s.pixels, width: s.width, height: s.height).map { (at: s.at, image: $0) } }
            present(over: w, shots, now, hz, wasPaused)
        }
    }

    private static func present(over w: Window, _ shots: [(at: UInt64, image: CGImage)], _ now: UInt64, _ hz: Double, _ wasPaused: Bool) {
        let m = Machine.shared, big = DotView(), when = Label("", style: "dim-label", "numeric")
        var chosen = max(0, shots.count - 1), went = false
        let step = max(1, shots.count / 12), strip = Box(.horizontal, spacing: 2).homogeneous()
        var little: [(Int, DrawingArea)] = []
        // (They're the shape the picture is: upright, for a game that's held so.)
        let shape = shots.first.map { Double($0.image.width) / Double($0.image.height) } ?? 1
        let slider = Scale(value: Double(chosen), range: 0...Double(max(1, shots.count - 1))) { pick(Int($0)) }.drawValue(false).accessibleLabel("When")
        func pick(_ n: Int) {
            guard shots.indices.contains(n) else { return }
            chosen = n
            big.show(shots[n].image)
            when.text = String(format: "%.1f seconds ago", Double(now - shots[n].at) / hz)
            little.forEach { $0.1.queueDraw() }
        }
        for n in stride(from: 0, to: shots.count, by: step) {
            let i = PlatformImage(shots[n].image)
            let high: Int32 = shape < 1 ? 64 : 30
            let d = DrawingArea(width: Int32((Double(high) * shape).rounded()), height: high) { c, w, h in
                let across = min(w, h * shape), down = across / shape, x = (w - across) / 2, y = (h - down) / 2
                c.image(i, x: x, y: y, width: across, height: down)
                if abs(n - chosen) < step / 2 + 1 { c.accent(); c.rectangle(x + 1, y + 1, across - 2, down - 2); c.stroke(width: 2) }
            }
            d.onClick { _, _, _ in slider.value = Double(n); pick(n) }
            little.append((n, d))
            strip.append(d)
        }
        big.area.size(width: 480, height: 366)
        pick(chosen)
        let go = Button("Go Back Here").style("suggested-action"), cancel = Button("Cancel")
        let content: Widget = shots.isEmpty ? StatusPage(icon: "media-seek-backward-symbolic", title: "Nothing to go back to yet", description: "Play for a moment first.")
            : Box(.vertical, spacing: 12) { big.area; strip; slider; when }.margin(horizontal: 18, vertical: 12)
        go.isEnabled = !shots.isEmpty
        let d = Dialog(title: "Rewind", content: ToolbarView(content: content).top(HeaderBar().showsWindowButtons(start: false, end: false).start(cancel).end(go)), width: 620)
        cancel.onClicked { d.close() }
        go.onClicked {
            went = true
            let at = shots[chosen].at
            m.host?.send { _ = try? $0.command("go_to", ["at": at]) }
            d.close()
        }
        d.onClosed {
            m.showingTimeline = false
            if went || !wasPaused { m.resume() }
        }
        d.defaultWidget(go)
        d.present(over: w)
        d.track { if !m.showingTimeline { d.close() } }
    }
}
