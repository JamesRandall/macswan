import SwanKit
import CGtk
import Foundation

/// Everything inside: the picture and what changes on its way down, the
/// sound, the copiers and timers, and the banks.
@MainActor
enum ChipsWindow {
    enum Tab: String, CaseIterable { case raster = "Raster", sound = "Sound", timers = "Copiers & Timers", everything = "The Rest" }
    private static var m: Machine { .shared }
    private static var d: DebuggerModel { m.debugger }

    static func make() -> Window { make(.raster) }
    static func make(_ tab: Tab) -> Window {
        let tabs = Tabs([(Tab.raster.rawValue, RasterView().widget), (Tab.sound.rawValue, sound()), (Tab.timers.rawValue, timers()), (Tab.everything.rawValue, everything())], selected: Tab.allCases.firstIndex(of: tab)!)
        let title = WindowTitle("Hardware")
        let w = toolWindow("Hardware", 1040, 700, header: HeaderBar(title: title).start(tabs.group), tabs.stack)
        w.minimumSize(width: 820, height: 480)
        w.track { title.subtitle = m.isOn ? m.paused ? "Paused" : "Running" : "The console’s off"; tabs.stack.isEnabled = m.isOn }
        d.watchers += 1
        d.wantsHardware += 1
        d.refresh()
        w.onDestroy { d.watchers -= 1; d.wantsHardware -= 1 }
        return w
    }

    /// The hardware, whenever there's more of it.
    private static func follow(_ w: Widget, _ show: @escaping @MainActor (JSON) -> Void) { w.track { _ = d.hardwareNumber; show(d.hardware) } }
    private static func page(_ w: Widget) -> Widget { ScrolledWindow(w.margin(20)) }

    /// The debugger's, at its side.
    static func little() -> Widget {
        let b = FactsView()
        let box = Box(.vertical, spacing: 16) {
            Button("All the Hardware…").action("app.hardware").align(horizontal: GTK_ALIGN_START)
            pictureRows()
            Box(.vertical, spacing: 5) { Label("Sound", style: "heading").xalign(0); channels(compact: true) }
            b.box
        }
        follow(box) { b.show(interrupts($0)) }
        box.onMap { d.wantsHardware += 1; d.refresh() }
        box.onUnmap { d.wantsHardware -= 1 }
        return ScrolledWindow(box.margin(14), horizontal: GTK_POLICY_NEVER)
    }
    private static func everything() -> Widget {
        let rest = FactsView(), b = Box(.horizontal, spacing: 40) { pictureRows().align(vertical: GTK_ALIGN_START); rest.box.align(vertical: GTK_ALIGN_START) }.homogeneous()
        follow(b) { rest.show(others($0) + interrupts($0)) }
        return page(b)
    }

    // MARK: Facts

    static func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
    static func names(_ v: Any?) -> String { let l = v as? [String] ?? []; return l.isEmpty ? "none" : l.joined(separator: ", ") }
    static func yes(_ v: Any?) -> Bool { v as? Bool ?? false }
    static func number(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
    private static func whole(_ v: Any?) -> Int { v as? Int ?? 0 }
    private static func hex(_ v: Any?) -> String { Swan.hex(v) }

    private static func text(_ v: Any?) -> String { v as? String ?? "" }
    /// One of the core's colours, which have red lowest.
    private static func paint(_ v: Any?) -> Paint { let c = u32(v); return Paint(Double(c & 255) / 255, Double(c >> 8 & 255) / 255, Double(c >> 16 & 255) / 255) }

    /// The picture, with its shades and what's behind it; and its layers, to look at and to leave out.
    private static func pictureRows() -> Widget {
        let a = FactsView(), windows = FactsView()
        var shades: [Int] = [], behind = Paint(0, 0, 0)
        let greys = DrawingArea(height: 16) { c, w, h in
            let each = (w + 2) / Double(max(1, shades.count))
            for (i, v) in shades.enumerated() { let g = Double(15 - v) / 15; c.color(g, g, g); c.roundedRectangle(Double(i) * each, 0, each - 2, h, radius: 2); c.fill() }
        }.accessibleLabel("The eight shades it’s using")
        let back = DrawingArea(width: 40, height: 14) { c, w, h in c.paint(behind); c.roundedRectangle(0, 0, w, h, radius: 2); c.fill() }.align(vertical: GTK_ALIGN_CENTER)
        let layers = Box(.vertical, spacing: 3), what = [("Screen 1", 2), ("Screen 2", 4), ("Sprites", 8)].map { name, bit -> Label in
            let l = Label("", style: "dim-label", "numeric").xalign(1)
            layers.append(Box(.horizontal, spacing: 8) { layer(name, bit).expand(horizontal: true); l })
            return l
        }
        let box = Box(.vertical, spacing: 16) {
            Box(.vertical, spacing: 6) { a.box; greys; Box(.horizontal) { Label("Behind it all", style: "dim-label").xalign(0).expand(horizontal: true); back } }
            Box(.vertical, spacing: 5) { Label("Its Layers", style: "heading").xalign(0); layers; windows.box }
        }
        follow(box) { h in
            let p = part(h, "picture"), screens = h["screens"] as? [JSON] ?? [], sprites = part(h, "sprites")
            a.show([Facts("The Picture", [
                ("Display", yes(p["on"]) ? "on" : "off"),
                ("Colours", text(p["mode"])),
                ("Turned", ["right": "to the right", "left": "to the left", "over": "upside down"][text(p["turn"])] ?? "no"),
                ("Line, dot", "\(whole(p["line"])) of \(whole(p["lines"])), \(whole(p["dot"]))"),
                ("Compared with line", "\(whole(p["lineCompare"]))"),
                ("Frame", "\(whole(p["frame"]))"),
                ("Frames a second", String(format: "%.2f", number(p["refresh"]))),
                ("Tiles at", hex(p["tiles"])),
                ("Icons", names(p["icons"]))])])
            shades = p["shades"] as? [Int] ?? []
            behind = paint(p["background"])
            greys.isVisible = !shades.isEmpty
            greys.queueDraw()
            back.queueDraw()
            var l: [(String, String)?] = []
            for (i, s) in screens.prefix(2).enumerated() {
                let at = s["scroll"] as? [Int] ?? [0, 0]
                what[i].text = yes(s["on"]) ? "at \(hex(s["map"])), scrolled \(at[0]), \(at[1])" : "off"
                if let w = s["window"] as? JSON, yes(w["on"]) { l.append(("Screen \(i + 1)’s window", (yes(w["outside"]) ? "outside " : "inside ") + area(w))) }
            }
            what[2].text = yes(sprites["on"]) ? "\(whole(sprites["count"])) from \(whole(sprites["first"])), at \(hex(sprites["table"]))" : "off"
            if let w = sprites["window"] as? JSON, yes(w["on"]) { l.append(("Sprites’ window", area(w))) }
            windows.box.isVisible = !l.isEmpty
            windows.show([l.isEmpty ? nil : Facts("Windows", l)])
        }
        return box
    }
    /// Whether one of its layers is drawn.
    static func layer(_ name: String, _ bit: Int) -> Widget {
        let c = CheckButton(name, isOn: true) { if $0 != (m.hiddenLayers & bit == 0) { m.hide(layers: m.hiddenLayers ^ bit) } }.tooltip("Whether \(App.name) draws it")
        c.track { c.isOn = m.hiddenLayers & bit == 0 }
        return c
    }
    private static func area(_ w: JSON) -> String {
        let x = w["x"] as? [Int] ?? [0, 0], y = w["y"] as? [Int] ?? [0, 0]
        return "\(x[0]), \(y[0]) to \(x[1]), \(y[1])"
    }
    private static func interrupts(_ h: JSON) -> [Facts?] {
        let i = part(h, "interrupts"), known = ["vblank": "End of the picture", "line": "Line compared", "vblank timer": "Frame timer", "hblank timer": "Line timer", "key": "A button", "serial send": "Serial, sent", "serial receive": "Serial, received"]
        return [Facts("Interrupts", [("The processor", yes(i["halted"]) ? "halted, until there’s one" : yes(i["off"]) ? "isn’t taking any" : "takes them")] + (i["sources"] as? [JSON] ?? []).map { s in
            (known[text(s["name"])] ?? text(s["name"]).capitalized, yes(s["enabled"]) ? "on, at \(hex(s["handler"]))\(yes(s["pending"]) ? ", waiting" : "")" : "off")
        })]
    }
    private static func others(_ h: JSON) -> [Facts?] {
        let s = part(h, "serial"), m = part(h, "memory"), rom = m["fileBanks"] as? [Int] ?? [], c = m["clock"] as? [Int] ?? []
        var cartridge: [(String, String)?] = [("Mapper", text(m["mapper"])), ("10000h, its RAM", "bank \(whole(m["ramBank"]))")]
        for (i, b) in rom.enumerated() { cartridge.append((["20000h", "30000h", "40000h on"][min(i, 2)], "bank \(b) of its ROM")) }
        cartridge.append(("Saves in", text(m["save"]).isEmpty ? "nothing" : text(m["save"])))
        if c.count == 7 { cartridge.append(("Clock", String(format: "20%02X-%02X-%02X %02X:%02X:%02X", c[0], c[1], c[2], c[4] & 0x7F, c[5], c[6]))) }
        return [Facts("Memory", [("Console", text(h["consoleName"])), ("RAM", "\(whole(m["ram"]) / 1024) KB"), ("Boot ROM", yes(m["boot"]) ? "still there" : "out of the way"),
                                 ("The cartridge’s bus", (yes(m["wide"]) ? "16 bits" : "8 bits") + (yes(m["slow"]) ? ", slowly" : ""))]),
                Facts("The Cartridge", cartridge),
                Facts("Buttons", [("Held", names(part(h, "pad")["buttons"]))]),
                Facts("Serial Port", [("Speed", yes(s["on"]) ? "\(whole(s["baud"])) baud" : "off"), ("Sent", "\(whole(s["sent"])) bytes")])]
    }

    // MARK: Sound

    /// The four channels and Hyper Voice, to look at and to silence.
    static func channels(compact: Bool) -> Widget {
        let row = Box(.horizontal, spacing: compact ? 6 : 18).homogeneous()
        var bars: [(area: DrawingArea, label: Label, button: Button)] = [], levels: [(level: Double, muted: Bool, colour: Paint)] = [], names: [String] = []
        follow(row) { h in
            let l = part(h, "sound")["voices"] as? [JSON] ?? [], new = l.map { $0["name"] as? String ?? "" }
            levels = l.map { v in
                let kind = v["kind"] as? String ?? ""
                return (min(1, max(0, Double(whole(v["level"])) / 1023)), yes(v["muted"]), kind == "noise" ? Look.reed : ["voice", "samples"].contains(kind) ? Look.coral : Look.sky)
            }
            if new != names {
                names = new
                row.removeAll()
                bars = new.enumerated().map { n, name in
                    let area = DrawingArea(width: 36, height: compact ? 40 : 120) { c, w, h in
                        guard levels.indices.contains(n) else { return }
                        c.color(0.5, 0.5, 0.5, 0.2); c.roundedRectangle(0, 0, w, h, radius: 4); c.fill()
                        let up = h * levels[n].level
                        if up > 0 { if levels[n].muted { c.color(0.5, 0.5, 0.5) } else { c.paint(levels[n].colour) }; c.roundedRectangle(0, h - up, w, up, radius: min(4, up / 2)); c.fill() }
                    }
                    let label = Label(compact ? n == 4 ? "HV" : "\(n + 1)" : name, style: "caption-heading")
                    let b = Button(child: Box(.vertical, spacing: 3) { area; label }) { m.mute(voices: levels.enumerated().reduce(0) { $0 | ($1.element.muted ? 1 << $1.offset : 0) } ^ 1 << n) }.style("flat").tooltip(name)
                    row.append(b)
                    return (area, label, b)
                }
            }
            for (n, b) in bars.enumerated() { b.area.queueDraw(); b.label.setStyle("off", levels[n].muted); b.button.accessibleLabel(names[n] + (levels[n].muted ? ", silenced" : "")) }
        }
        return Box(.vertical, spacing: 6) {
            Label(compact ? "Click a channel to silence it." : "Four that play a wave of 32 steps, out of RAM. The second can play samples instead, the third can slide, and the fourth can hiss. Hyper Voice is a Color’s, for headphones. Click one to silence it.", style: "caption", "dim-label").xalign(0).wrap()
            row
        }
    }

    private static func sound() -> Widget {
        var waves: [(steps: [Int], place: Int?, on: Bool)] = []
        // A channel's wave: thirty-two steps, of sixteen heights.
        let table = DrawnTable(["Channel", "Now", "Its wave", "Pitch", "", "Left, right"], drawn: 2, width: 191, height: 44) { c, n, _, h in
            guard waves.indices.contains(n) else { return }
            for (i, v) in waves[n].steps.enumerated() {
                let up = 3 + Double(v) * 2.6
                if !waves[n].on { c.color(0.5, 0.5, 0.5, 0.4) } else { c.paint(i == waves[n].place ? Look.coral : Look.sky) }
                c.roundedRectangle(Double(i) * 6, h - up, 5, up, radius: 1)
                c.fill()
            }
        }
        let rest = FactsView()
        let b = Box(.vertical, spacing: 18) { channels(compact: false); table.grid; rest.box.size(width: 420).align(horizontal: GTK_ALIGN_START) }
        follow(b) { h in
            let s = part(h, "sound"), all = s["voices"] as? [JSON] ?? [], slide = part(s, "slide")
            waves = all.map { v in (v["wave"] as? [Int] ?? [], v["place"] as? Int, yes(v["on"]) && !["noise", "voice"].contains(text(v["kind"]))) }
            table.show(all.map { v in
                let kind = text(v["kind"]), on = yes(v["on"]), side = v["volume"] as? [Int] ?? [0, 0]
                return [text(v["name"]), !on ? "off" : ["wave": "its wave", "voice": "samples", "slide": "its wave, sliding", "noise": "noise", "samples": "samples"][kind] ?? kind, "",
                        (v["pitch"] as? Int).map(String.init) ?? "", on ? "\(Int(number(v["hz"]))) Hz" : "", "\(side[0]), \(side[1])"]
            })
            rest.show([Facts("The Rest", [
                ("The waves are at", hex(s["table"])),
                ("The third’s slide", whole(slide["step"]) == 0 ? "none" : "\(whole(slide["step"])), every \(whole(slide["time"]) + 1) ticks"),
                ("Heard in", yes(s["headphones"]) ? yes(s["phones"]) ? "headphones" : "headphones, but the game has them off" : yes(s["speaker"]) ? "its speaker" : "its speaker, but the game has it off")])])
        }
        return page(b)
    }

    // MARK: Copiers and timers

    private static func timers() -> Widget {
        var left: [(Double, Bool)] = []
        let counters = DrawnTable(["Timer", "Now", "From", "Again", "Rate"], drawn: 1, width: 128, height: 14) { c, n, w, h in
            guard left.indices.contains(n) else { return }
            c.color(0.5, 0.5, 0.5, 0.2); c.roundedRectangle(0, 0, w, h, radius: 3); c.fill()
            let across = w * left[n].0
            if across > 0 { if left[n].1 { c.paint(Look.sky) } else { c.color(0.5, 0.5, 0.5) }; c.roundedRectangle(0, 0, across, h, radius: min(3, across / 2)); c.fill() }
        }
        let copiers = DrawnTable(["Copier", "Now", "From", "To", "Bytes left", "Way", "Rate"], drawn: -1, width: 0, height: 0) { _, _, _, _ in }
        func about(_ s: String) -> Widget { Label(s, style: "dim-label").xalign(0).wrap() }
        let b = Box(.vertical, spacing: 14) {
            Label("Timers", style: "heading").xalign(0)
            about("Two that count down: one at every line of the picture, and one at every frame. Each has an interrupt.")
            counters.grid
            Label("Copiers", style: "heading").xalign(0).margin(top: 16)
            about("On a Color or a SwanCrystal: one that copies to RAM while the processor waits, and one that feeds sound a byte at a time.")
            copiers.grid
        }
        follow(b) { h in
            let l = h["timers"] as? [JSON] ?? [], d = h["dma"] as? [JSON] ?? []
            left = l.map { t in (min(1, Double(whole(t["count"])) / Double(max(1, whole(t["reload"])))), yes(t["on"])) }
            counters.show(l.map { t in
                let on = yes(t["on"])
                return [text(t["name"]), "", "\(whole(t["reload"]))", !on ? "off" : yes(t["repeats"]) ? "yes" : "once", on ? String(format: "%.2f Hz", number(t["hz"])) : ""]
            }, dim: l.map { !yes($0["on"]) })
            copiers.show(d.enumerated().map { i, c in
                let on = yes(c["on"])
                return [i == 0 ? "General" : "Sound", !yes(c["available"]) ? "not on this one" : on ? yes(c["repeats"]) ? "on, over and over" : "on" : "off", hex(c["from"]),
                        i == 1 ? u32(c["to"]) == Swan.ports + 0x69 ? "Hyper Voice" : "Channel 2" : hex(c["to"]), "\(whole(c["count"]))", yes(c["down"]) ? "down" : "up", i == 1 && on ? "\(whole(c["hz"])) Hz" : ""]
            }, dim: d.map { !yes($0["on"]) })
        }
        return page(b)
    }
}

/// A small table that's always the same size, with a column that's drawn: so only what's changed is.
@MainActor
final class DrawnTable {
    let grid = Grid(rowSpacing: 9, columnSpacing: 24)
    private let heads: [String], drawn: Int, size: (Int32, Int32), draw: @MainActor (Cairo, Int, Double, Double) -> Void
    private var cells: [[Label?]] = [], areas: [DrawingArea] = []
    init(_ heads: [String], drawn: Int, width: Int32, height: Int32, _ draw: @escaping @MainActor (Cairo, Int, Double, Double) -> Void) {
        (self.heads, self.drawn, size, self.draw) = (heads, drawn, (width, height), draw)
    }
    func show(_ rows: [[String]], dim: [Bool] = []) {
        if rows.count != cells.count {
            grid.removeAll()
            areas = []
            for (x, h) in heads.enumerated() { grid.attach(Label(h, style: "dim-label").xalign(0), column: Int32(x), row: 0) }
            grid.attach(Separator(), column: 0, row: 1, width: Int32(heads.count))
            cells = rows.indices.map { y in heads.indices.map { x in
                if x == drawn {
                    let draw = draw, a = DrawingArea(width: size.0, height: size.1) { c, w, h in draw(c, y, w, h) }.align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_CENTER)
                    areas.append(a)
                    grid.attach(a, column: Int32(x), row: Int32(y + 2))
                    return nil
                }
                let l = Label("", style: "numeric").xalign(0)
                grid.attach(l, column: Int32(x), row: Int32(y + 2))
                return l
            } }
        }
        for (y, r) in rows.enumerated() { for (x, t) in r.enumerated() {
            guard let l = cells[y][x] else { continue }
            if l.text != t { l.text = t }
            if dim.indices.contains(y) { l.setStyle("dim-label", dim[y]) }
        } }
        areas.forEach { $0.queueDraw() }
    }
}

/// What a write to the display's ports changes.
private enum WriteKind: String, CaseIterable {
    case colour = "Colours", place = "Scrolling", other = "The rest"
    init(_ r: Int) {
        self = switch r {
        case 0x01, 0x1C...0x3F: .colour
        case 0x07, 0x10...0x13: .place
        default: .other
        }
    }
    var paint: Paint { switch self { case .colour: Paint(1, 0.84, 0.04); case .place: Ink.cyan; case .other: Ink.pink } }
}

/// The last frame, with a dot wherever a register was written.
@MainActor
private final class RasterView {
    struct Write: Equatable, Sendable { var line: Int, dot: Int, x: Int, y: Int, register: Int, name: String, value: Int }
    struct Shot: Sendable { var image: CGImage?, writes: [Write], total: Int }
    private var writes: [Write] = [], selected: Int?, strength = 1.0
    private let picture = DotView(), table = Table(), total = Label("", style: "caption", "dim-label").xalign(0).wrap()
    private(set) var widget: Widget!

    init() {
        picture.area.expand()
        picture.over = { [unowned self] c, x, y in
            for (i, w) in writes.enumerated() where (0..<144).contains(w.y) {
                // (Those at the sides are between the lines.)
                c.paint(WriteKind(w.register).paint, strength)
                c.circle(Double(min(max(w.x, 0), 224)) * x, (Double(w.y) + 0.5) * y, radius: i == selected ? 6 : 2.5)
                c.fill()
            }
        }
        let key = WrapBox(spacing: 12)
        for k in WriteKind.allCases {
            key.append(Box(.horizontal, spacing: 5) { DrawingArea(width: 9, height: 9) { c, _, _ in c.color(0, 0, 0, 0.4); c.circle(4.5, 4.5, radius: 4.5); c.fill(); c.paint(k.paint); c.circle(4.5, 4.5, radius: 3.7); c.fill() }.align(vertical: GTK_ALIGN_CENTER); Label(k.rawValue, style: "caption") })
        }
        let dots = Scale(value: 1, range: 0...1, step: 0.05) { [unowned self] in strength = $0; picture.area.queueDraw() }.drawValue(false).size(width: 130).tooltip("Dots")
        table.column("Line, dot", width: 90) { [unowned self] in "\(writes[$0].line), \(writes[$0].dot)" }
        table.column("Port", expand: true) { [unowned self] in writes[$0].name }
        table.column("Value", width: 60, monospace: true) { [unowned self] in String(format: "%02Xh", writes[$0].value) }
        table.onSelectionChanged { [unowned self] in selected = $0.first; picture.area.queueDraw() }
        let left = Box(.vertical) { picture.area.style("screen"); Box(.horizontal, spacing: 12) { key.expand(horizontal: true); dots }.margin(10) }
        let right = Box(.vertical) { Box(.vertical, spacing: 10) { Label("What was written to the display last frame, and where the picture had got to. The way the console sees it, if it’s turned. (A Color’s palettes are in RAM, so changes to those aren’t here.)").xalign(0).wrap(); total }.margin(12); ScrolledWindow(table).expand() }.size(width: 310)
        widget = Paned(.horizontal, start: left, end: right, position: 700).resizes(start: true, end: false).keep(self)
        poll(widget, { 200 }, { { s in
            let l = s.object("picture_log", ["max": 3000]), p = s.picture(of: "screen", ["turned": false])
            let w = (l["changes"] as? [JSON] ?? []).map { w in Write(line: w["line"] as? Int ?? 0, dot: w["dot"] as? Int ?? 0, x: w["x"] as? Int ?? 224, y: w["y"] as? Int ?? -1, register: w["register"] as? Int ?? 0, name: w["name"] as? String ?? "", value: w["value"] as? Int ?? 0) }
            return Shot(image: p.flatMap { CGImage.pixels($0.pixels, width: $0.width, height: $0.height) }, writes: w, total: l["total"] as? Int ?? w.count)
        } }) { [unowned self] (s: Shot) in
            total.text = "\(s.total) writes"
            if s.writes != writes { writes = s.writes; table.reload(count: writes.count) }
            picture.show(s.image)
        }
        widget.onUnmap { Machine.shared.host?.send { _ = try? $0.command("options", ["logPicture": false]) } }
    }
}
