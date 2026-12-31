import SwanKit
import CGtk
import Foundation

/// The pictures there are in memory: the two screens, the tiles they're
/// made from, all the sprites, and the palettes.
@MainActor
enum VideoWindow {
    enum Tab: String, CaseIterable { case screens = "Screens", tiles = "Tiles", sprites = "Sprites", colours = "Colours" }
    /// The console it last showed.
    fileprivate(set) static weak var answered: EmulatorHost?
    static func make() -> Window { make(.screens) }
    static func make(_ tab: Tab) -> Window { VideoView(tab).window }
}

@MainActor
private final class VideoView {
    struct Sprite: Equatable, Sendable { var id: Int, x: Int, y: Int, tile: Int, address: Int, palette: Int, flips: String, front: Bool, used: Bool, visible: Bool }
    struct Info: Sendable { var ready = false, scroll = [[0, 0], [0, 0]], maps = [0, 0], on = [false, false], count = 0, colour = true, mode = "", sprites: [Sprite] = [], palettes: [[Int]] = [] }
    /// What's asked for: a picture, and which of the sprites.
    struct Asked: Equatable, Sendable { var what: String, with: [String: Int], sprite: Int? }
    private var m: Machine { .shared }
    private var tab: VideoWindow.Tab { didSet { changed() } }
    private var info = Info(), screen = 1, palette = 0, showsView = true, used: [Sprite] = [], chosen = 1, selected: Int?, at: (x: Int, y: Int)?
    private let picture = DotView(), one = DotView(), title = WindowTitle("Pictures in Memory"), left = Stack(), right = Stack()
    private let consoleOff = StatusPage(icon: "system-shutdown-symbolic", title: "The console’s off")
    private let facts = FactsView(), kind = FactsView(), sprites = Table(), spriteFacts = FactsView(), colourFacts = FactsView(), colourNote = VideoView.note("")
    private let swatches: DrawingArea, big: DrawingArea, details = Bin(), change = Box(.horizontal, spacing: 8)
    private let picker = gtk_color_dialog_button_new(gtk_color_dialog_new())!
    private var settingColour = false
    private(set) var window: Window!

    init(_ t: VideoWindow.Tab) {
        tab = t
        weak var me: VideoView?
        swatches = DrawingArea { c, w, h in me?.drawColours(c, w, h) }
        big = DrawingArea(height: 70) { c, w, h in if let me { c.paint(Paint(me.colour)); c.roundedRectangle(0, 0, w, h, radius: 8); c.fill() } }
        me = self
        picture.zoom = 2
        picture.over = { [unowned self] c, dot, _ in over(c, dot) }
        left.add(ScrolledWindow(picture.area.align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START).margin(16)), name: "picture").add(swatches.margin(20), name: "colours").expand()
        left.style("video-back")
        sides()
        let zooms = [1.0, 2, 3, 4, 6], zoom = DropDown(zooms.map { "\($0.formatted())×" }, selected: 1) { [unowned self] in picture.zoom = zooms[$0] }.tooltip("Zoom")
        let group = ToggleGroup(VideoWindow.Tab.allCases.map(\.rawValue), selected: VideoWindow.Tab.allCases.firstIndex(of: t)!) { [unowned self] in tab = VideoWindow.Tab.allCases[$0] }
        let copy = Button(icon: "edit-copy-symbolic") { [unowned self] in if let i = picture.image?.png { Clipboard.setPNG(i) } }.tooltip("Copy the picture")
        let both = Paned(.horizontal, start: left, end: right.size(width: 330), position: 700).resizes(start: true, end: false)
        let bar = HeaderBar(title: title).start(group).end(copy).end(zoom)
        window = toolWindow("Pictures in Memory", 1040, 700, header: bar, Overlay(both) { consoleOff }.expand())
        window.minimumSize(width: 860, height: 480)
        window.keep(self)

        let motion = MotionController()
        motion.onMotion { [unowned self] x, y in at = picture.dot(x, y); say() }
        motion.onLeave { [unowned self] in at = nil; say() }
        picture.area.add(motion)
        picture.area.onClick { [unowned self] _, x, y in
            guard tab == .sprites, let d = picture.dot(x, y) else { return }
            let n = d.y / 9 * 16 + d.x / 9
            choose(info.sprites.indices.contains(n) ? n : nil)
            mark()
        }
        swatches.onClick { [unowned self] _, x, y in
            if let n = places(Double(swatches.width)).first(where: { $0.0.contains(CGPoint(x: x, y: y)) })?.1 { chosen = n; settle() }
        }
        window.track { [unowned self] in
            _ = m.consoles
            (info, selected, used) = (Info(), nil, [])
            consoleOff.isVisible = !m.isOn
            picture.show(nil)
            one.show(nil)
            sprites.reload(count: 0)
            settle()
        }
        poll(both, { Machine.shared.paused ? 300 : 100 }, { [unowned self] in
            let a = asked
            return { s in (a, Self.draw(s, a.what, a.with), Self.look(s), a.sprite.flatMap { Self.draw(s, "sprite", ["number": $0]) }) }
        }) { [unowned self] (a: Asked, i: CGImage?, n: Info, sprite: CGImage?) in
            // (Something else may have been asked for since.)
            guard a == asked else { return }
            VideoWindow.answered = m.host
            if tab != .colours { picture.show(i) }
            one.show(sprite)
            let old = info.sprites
            info = n
            if n.sprites != old {
                used = n.sprites.filter(\.used)
                sprites.reload(count: used.count)
                mark()
            }
            settle()
        }
        changed()
    }

    private var asked: Asked {
        let (w, a): (String, [String: Int]) = switch tab {
        case .screens: ("map", ["bg": screen])
        case .tiles: ("tiles", ["palette": palette, "columns": 32])
        case .sprites: ("sprites", [:])
        case .colours: ("palette", [:])
        }
        return Asked(what: w, with: a, sprite: tab == .sprites ? selected : nil)
    }
    /// The table's row for the sprite that's chosen.
    private func mark() { sprites.select(used.firstIndex { $0.id == selected }.map { [$0] } ?? []) }
    nonisolated private static func draw(_ s: Swan, _ what: String, _ a: [String: Int]) -> CGImage? {
        s.picture(of: what, what == "tiles" ? (a as JSON).merging(["solid": true]) { $1 } : a).flatMap { CGImage.pixels($0.pixels, width: $0.width, height: $0.height, alpha: true) }
    }
    nonisolated private static func look(_ s: Swan) -> Info {
        let h = s.object("hardware"), p = h["picture"] as? JSON ?? [:], l = h["screens"] as? [JSON] ?? []
        var i = Info(ready: true, scroll: l.map { $0["scroll"] as? [Int] ?? [0, 0] }, maps: l.map { $0["map"] as? Int ?? 0 }, on: l.map { $0["on"] as? Bool ?? false },
                     count: (h["sprites"] as? JSON)?["count"] as? Int ?? 0, colour: p["colour"] as? Bool ?? true, mode: p["mode"] as? String ?? "")
        i.sprites = s.list("sprites").map { d in
            let n = { (k: String) in d[k] as? Int ?? 0 }, b = { (k: String) in d[k] as? Bool ?? false }
            return Sprite(id: n("number"), x: n("x"), y: n("y"), tile: n("tile"), address: n("address"), palette: n("palette"), flips: (b("flipX") ? "↔" : "") + (b("flipY") ? "↕" : ""), front: b("front"), used: b("used"), visible: b("visible"))
        }
        // (The core's have red lowest.)
        i.palettes = (h["palettes"] as? [[Any]] ?? []).map { $0.map { let v = Int(u32($0)); return (v & 0xFF) << 16 | v & 0xFF00 | v >> 16 & 0xFF } }
        return i
    }

    /// Another tab, or another thing in it.
    private func changed() {
        at = nil
        left.visible = tab == .colours ? "colours" : "picture"
        right.visible = tab.rawValue
        picture.show(nil)
        settle()
    }
    private func choose(_ n: Int?) {
        guard selected != n else { return }
        selected = n
        one.show(nil)
        settle()
    }
    private func say() {
        // How big each tile or sprite is, with any gap after it.
        let cell = tab == .sprites ? 9 : 8, i = at.map { ($0.x / cell, $0.y / cell) }, n = screen - 1
        guard m.isOn, info.ready else { return title.subtitle = "" }
        title.subtitle = switch tab {
        case .screens: !info.maps.indices.contains(n) ? "" : i.map { "Column \($0.0), row \($0.1), at " + Swan.hex(info.maps[n] + ($0.1 * 32 + $0.0) * 2) } ?? "From " + Swan.hex(info.maps[n])
        case .tiles: i.map { "Tile \($0.1 * 32 + $0.0)" } ?? info.mode
        case .sprites: "\(info.count) in use, of 128"
        case .colours: info.colour ? "Of 4,096" : "Of 16 greys, 8 at a time"
        }
    }
    /// Brings everything at the side up to date.
    private func settle() {
        say()
        picture.area.queueDraw()
        switch tab {
        case .screens:
            let n = screen - 1
            facts.show([info.ready && info.maps.indices.contains(n) ? Facts("Screen \(screen)", [("Now", info.on[n] ? "on" : "off"), ("Its map", Swan.hex(info.maps[n])), ("Scrolled", info.scroll[n].map(String.init).joined(separator: ", "))]) : nil])
        case .tiles: kind.show([Facts("The Tiles", [("Kind", info.mode)])])
        case .sprites:
            details.isVisible = selected.map(info.sprites.indices.contains) ?? false
            if let n = selected, info.sprites.indices.contains(n) {
                let s = info.sprites[n]
                spriteFacts.show([Facts("Sprite \(s.id)", [
                    ("Tile, at", "\(s.tile), \(Swan.hex(s.address))"), ("Palette", "\(s.palette)\(s.flips.isEmpty ? "" : ", flipped \(s.flips)")"),
                    ("Against screen 2", s.front ? "in front" : "behind"), ("In use", s.used ? s.visible ? "yes" : "yes, but out of sight" : "no")])])
            }
        case .colours:
            let c = colour
            colourFacts.show([Facts("Palette \(chosen / 16), Colour \(chosen % 16)", info.colour
                ? [("Red, green, blue", [16, 8, 0].map { "\(c >> $0 & 15)" }.joined(separator: ", ")), ("At", Swan.hex(0xFE00 + chosen * 2))] : [("Shade", "\(15 - (c & 15)) of 15")])])
            colourNote.text = info.colour ? "Sixteen palettes, in the last 512 bytes of RAM. Sprites have the second eight. Colour 0 is see-through, but for the first four palettes of each eight when tiles have only four colours."
                : "Each palette’s four shades come from a pool of eight, and the pool from the sixteen greys the screen can make. Sprites have the second eight palettes."
            change.isVisible = info.colour
            var v = GdkRGBA(red: Float(c >> 16 & 255) / 255, green: Float(c >> 8 & 255) / 255, blue: Float(c & 255) / 255, alpha: 1)
            settingColour = true
            if let now = gtk_color_dialog_button_get_rgba(cast(picker)), gdk_rgba_equal(now, &v) == 0 { gtk_color_dialog_button_set_rgba(cast(picker), &v) }
            settingColour = false
            swatches.queueDraw()
            big.queueDraw()
        }
    }

    /// What's in sight of a screen, which goes round the edges. Or the sprite that's chosen.
    private func over(_ c: Cairo, _ dot: Double) {
        guard let i = picture.image else { return }
        if tab == .screens, showsView, info.scroll.indices.contains(screen - 1) {
            let p = info.scroll[screen - 1]
            c.rectangle(0, 0, Double(i.width) * dot, Double(i.height) * dot)
            c.clip()
            c.paint(Look.coral)
            for dx in [0, -256] { for dy in [0, -256] { c.rectangle(Double(p[0] + dx) * dot + 1, Double(p[1] + dy) * dot + 1, 224 * dot - 2, 144 * dot - 2); c.stroke(width: 2) } }
        }
        if tab == .sprites, let n = selected { c.accent(); c.rectangle((Double(n % 16 * 9) - 1) * dot + 1, (Double(n / 16 * 9) - 1) * dot + 1, 10 * dot - 2, 10 * dot - 2); c.stroke(width: 2) }
    }

    // MARK: Colours

    private var colour: Int {
        let p = info.palettes.indices.contains(chosen / 16) ? info.palettes[chosen / 16] : []
        return p.indices.contains(chosen % 16) ? p[chosen % 16] : 0
    }
    /// A palette to a line, with its number first.
    private func places(_ w: Double) -> [(CGRect, Int)] {
        let high = max(8, (Double(swatches.height) - 75) / 16)
        return info.palettes.enumerated().flatMap { n, p in
            let each = p.count > 4 ? (w - 28 - Double(p.count) * 4) / Double(p.count) : 110
            return p.indices.map { i in (CGRect(x: 32 + Double(i) * (each + 4), y: Double(n) * (high + 5), width: each, height: high), n * 16 + i) }
        }
    }
    private func drawColours(_ c: Cairo, _ w: Double, _ h: Double) {
        for (r, n) in places(w) {
            if n % 16 == 0 {
                let s = "\(n / 16)", m = c.measure(s, font: "Sans 10")
                c.color(1, 1, 1, 0.6)
                c.text(s, x: 24 - m.width, y: r.midY - m.height / 2, font: "Sans 10")
            }
            c.paint(Paint(info.palettes[n / 16][n % 16]))
            c.roundedRectangle(r.minX, r.minY, r.width, r.height, radius: 4)
            c.fill()
            if n == chosen { c.color(1, 1, 1); c.roundedRectangle(r.minX + 1.25, r.minY + 1.25, r.width - 2.5, r.height - 2.5, radius: 4); c.stroke(width: 2.5) }
        }
    }

    // MARK: The side

    private static func note(_ s: String) -> Label { Label(s, style: "dim-label").xalign(0).wrap() }
    private func sides() {
        func page(_ w: [Widget]) -> Widget { ScrolledWindow(Box(.vertical, spacing: 14) { w }.margin(16), horizontal: GTK_POLICY_NEVER) }
        func line(_ n: Widget, _ w: Widget) -> Widget { Box(.horizontal, spacing: 8) { n.expand(horizontal: true); w } }
        right.add(page([line(Label("Which").xalign(0), DropDown(["Screen 1, behind", "Screen 2, in front"]) { [unowned self] in screen = $0 + 1; changed() }), facts.box,
                        CheckButton("Outline what’s in sight", isOn: true) { [unowned self] in showsView = $0; picture.area.queueDraw() },
                        Box(.vertical, spacing: 3) { Label("Drawn by \(App.name)", style: "heading").xalign(0); ChipsWindow.layer("Screen 1", 2); ChipsWindow.layer("Screen 2", 4); ChipsWindow.layer("Sprites", 8) },
                        Self.note("Each is 32 tiles by 32, and scrolls by itself, round and round. The console shows 28 by 18 of them. Screen 2 can have a window, to be seen only inside or outside.")]), name: "Screens")
        right.add(page([line(Label("In palette").xalign(0), DropDown((0..<16).map(String.init)) { [unowned self] in palette = $0 }), kind.box,
                        Self.note("Eight dots by eight, out of the console’s RAM: 512 of them, or 1,024 with a Color’s other bank. Two bits to a dot is four colours, and four is sixteen.")]), name: "Tiles")

        let none = Sprite(id: 0, x: 0, y: 0, tile: 0, address: 0, palette: 0, flips: "", front: false, used: false, visible: false)
        let s = { [unowned self] (n: Int) in used.indices.contains(n) ? used[n] : none }
        sprites.column("", width: 40) { "\(s($0).id)" }
        // (Those out of sight have a dash.)
        sprites.column("Where", width: 90) { "\(s($0).x), \(s($0).y)" + (s($0).visible ? "" : " –") }
        sprites.column("Tile", width: 50) { "\(s($0).tile)" }
        sprites.column("Palette", width: 60) { "\(s($0).palette)" }
        sprites.column("", width: 70) { "\(s($0).front ? "front " : "")\(s($0).flips)" }
        sprites.onSelectionChanged { [unowned self] in if let n = $0.first, used.indices.contains(n) { choose(used[n].id) } }
        one.area.size(height: 96)
        one.area.style("sprite-back")
        details.child = Box(.vertical, spacing: 8) { Separator(); Box(.vertical, spacing: 8) { one.area; spriteFacts.box }.margin(12) }
        right.add(Box(.vertical) { ScrolledWindow(sprites).expand(); details }, name: "Sprites")

        GObjectRef(picker).onChange("rgba") { [unowned self] in
            guard !settingColour, let c = gtk_color_dialog_button_get_rgba(cast(picker))?.pointee else { return }
            let v = [c.red, c.green, c.blue].map { Int(($0 * 15).rounded()) }
            m.debugger.run("poke", ["address": 0xFE00 + chosen * 2, "value": v[0] << 8 | v[1] << 4 | v[2], "size": 2])
        }
        change.append(Label("Change it").xalign(0).expand(horizontal: true))
        change.append(Widget(cast(picker) as WidgetPointer).tooltip("Change it"))
        right.add(page([big, colourFacts.box, change, colourNote]), name: "Colours")
    }
}
