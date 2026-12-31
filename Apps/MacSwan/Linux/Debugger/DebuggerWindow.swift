import SwanKit
import CGtk
import Foundation

@MainActor
enum DebuggerWindow {
    private static var m: Machine { .shared }
    private static var d: DebuggerModel { m.debugger }

    static func make() -> Window {
        let lower = Tabs([("Memory", MemoryView().box), ("Log", LogView.make()), ("Trace", TraceView.make()), ("Profile", ProfileView.make())]) { n in
            (d.wantsTrace, d.wantsProfile) = (n == 2, n == 3)
            if n > 1 { d.refresh() }
        }
        let bottom = Box(.vertical) { lower.group.align(horizontal: GTK_ALIGN_CENTER).margin(8); lower.stack }.size(height: 180)
        let left = Paned(.vertical, start: CodeView().box.size(height: 200), end: bottom, position: 430)
        let side = Tabs([("CPU", Registers.make()), ("Breaks", Breakpoints.make()), ("Stack", CallStack.make()), ("Hardware", ChipsWindow.little())])
        let right = Box(.vertical) { side.group.align(horizontal: GTK_ALIGN_CENTER).margin(8); Separator(); side.stack }.size(width: 330)
        let split = Paned(.horizontal, start: left, end: right, position: 750).resizes(start: true, end: false).expand()

        let title = WindowTitle("Debugger")
        let w = toolWindow("Debugger", 1100, 780, header: toolbar(title), split)
        w.minimumSize(width: 900, height: 560)
        w.track { title.subtitle = m.isOn ? m.stopReason ?? (m.paused ? "Paused" : "Running") : "The console’s off"; split.isEnabled = m.isOn }
        w.track { if let e = d.error { MainLoop.after(0) { d.error = nil; Ask.tell("Debugger", e) } } }
        w.track { _ = m.consoles; MainLoop.after(0) { d.refresh(follow: true) } }
        d.watchers += 1
        d.refresh(follow: true)
        w.onDestroy { d.watchers -= 1; (d.wantsTrace, d.wantsProfile) = (false, false) }
        return w
    }

    private static func toolbar(_ title: WindowTitle) -> HeaderBar {
        let bar = HeaderBar(title: title)
        func button(_ icon: String, _ help: String, _ id: String) -> Button { Button(icon: icon).action("app." + id).tooltip(help) }
        let go = button("media-playback-start-symbolic", "Continue", "pause")
        go.track { go.iconName = m.paused ? "media-playback-start-symbolic" : "media-playback-pause-symbolic"; go.tooltip(m.paused ? "Continue" : "Pause") }
        for b in [button("media-skip-backward-symbolic", "Run backwards to the last breakpoint (Shift+F5)", "run-back"), button("edit-undo-symbolic", "Back one instruction (Shift+F7)", "step-back"), go,
                  button("edit-redo-symbolic", "Step over calls (F6)", "step-over"), button("go-bottom-symbolic", "One instruction (F7)", "step-into"), button("go-top-symbolic", "Run until this routine returns (F8)", "step-out"),
                  button("media-skip-forward-symbolic", "Run to the next frame (F9)", "step-frame")] { bar.start(b) }
        bar.start(MenuButton(icon: "view-more-symbolic", menu: Menu { MenuSection { Commands.items("step-line-over", "step-line") }; MenuSection { Commands.items(steps[0], steps[1]) } }).tooltip("Other ways to step"))
        bar.end(button("video-display-symbolic", "The screens, tiles, sprites and colours", "video-memory")).end(button("application-x-firmware-symbolic", "The picture, the sound, and everything else inside", "hardware"))
        let symbols = MenuButton(icon: "user-bookmarks-symbolic").tooltip("Symbols")
        Commands.live(symbols, { [MenuSection(d.symbolCount == 0 ? "None loaded" : "\(d.symbolCount) loaded") { Commands.items("load-symbols", "forget-symbols") }] }) { symbols.menu = $0 }
        bar.end(symbols).end(Button(icon: "find-location-symbolic") { d.show(d.pc) }.tooltip("Show where it is"))
        return bar
    }
    private static let steps = ["step-scanline", "step-interrupt"]

    /// "Go to": an address, symbol or expression.
    static func goField(_ prompt: String, _ go: @escaping @MainActor (UInt32) -> Void) -> Entry {
        let e = Entry(placeholder: prompt).monospace()
        e.onActivate { if !e.text.isEmpty { d.go(e.text) { a in MainActor.assumeIsolated { go(a) } } } }
        return e.expand(horizontal: true)
    }
}

/// Colours for code, that can be read over light or dark.
enum Ink {
    static let red = Paint(0.88, 0.22, 0.24), orange = Paint(0.86, 0.50, 0.08), green = Paint(0.20, 0.62, 0.30), blue = Paint(0.24, 0.50, 0.92), teal = Paint(0.10, 0.60, 0.62), purple = Paint(0.62, 0.38, 0.84), pink = Paint(0.94, 0.40, 0.66), cyan = Paint(0.25, 0.75, 0.90)
}

/// Lines of writing that only draw what's in sight, and scroll by the line.
@MainActor
class LinesView {
    static let font = "Monospace 9"
    let area: DrawingArea, row = 19.0
    /// How wide a letter is.
    private(set) var letter = 7.2
    var d: DebuggerModel { Machine.shared.debugger }
    init() {
        weak var me: LinesView?
        area = DrawingArea { c, w, h in
            guard let me else { return }
            me.letter = c.measure("0000000000", font: Self.font).width / 10
            me.draw(c, w, h)
        }
        area.focusable(true).expand().keep(self)
        me = self
        area.object.onSize("resize") { _, h in me?.sized(Double(h)) }
        let scroll = ScrollController(GTK_EVENT_CONTROLLER_SCROLL_VERTICAL)
        var left = 0.0
        scroll.onScroll { _, dy in
            // (A wheel's notch is 1; a touchpad's many little ones.)
            left += dy * 3
            let n = Int(left.rounded(.towardZero))
            if n != 0 { left -= Double(n); me?.scrolled(n) }
            return true
        }
        area.add(scroll)
        let keys = KeyController()
        keys.onPressed { v, _, s in s.rawValue & (GDK_CONTROL_MASK.rawValue | GDK_ALT_MASK.rawValue) == 0 && me?.pressed(Int32(v)) ?? false }
        area.add(keys)
        area.onClick { n, x, y in me?.area.grabFocus(); me?.clicked(Int(n), x, y) }
        area.onContextClick { x, y in me?.menu(x, y) }
    }
    func put(_ c: Cairo, _ s: String, _ x: Double, _ y: Double, bold: Bool = false) { c.text(s, x: x, y: y + 2, font: bold ? "Monospace Bold 9" : Self.font) }
    func draw(_ c: Cairo, _ w: Double, _ h: Double) {}
    func sized(_ h: Double) {}
    func scrolled(_ n: Int) {}
    func pressed(_ key: Int32) -> Bool { false }
    func clicked(_ n: Int, _ x: Double, _ y: Double) {}
    func menu(_ x: Double, _ y: Double) {}
}

// MARK: - Disassembly

@MainActor
final class CodeView: LinesView {
    private var selected: UInt32? { didSet { area.queueDraw() } }
    private var places: [(y: Double, line: DebuggerModel.Line)] = []
    private(set) lazy var box: Box = {
        let go = DebuggerWindow.goField("Go to an address, symbol or expression: 0400h, main, F000:0123, ds*16+si") { [unowned self] in d.look(at: $0); selected = $0 }
        return Box(.vertical) { go.margin(8); Separator(); area }.style("view")
    }()
    override init() {
        super.init()
        area.track { [unowned self] in _ = (d.lines, d.hottest); keepCurrent(); area.queueDraw() }
        // (Its keys are the arrows, so it has the keyboard to begin with, and not the field above.)
        area.onMap { [unowned self] in MainLoop.after(0) { [weak self] in self?.area.grabFocus() } }
    }
    /// Where it's stopped, if this has seen to that being in view.
    private var stopped: UInt32?
    /// (An instruction can have its source and a symbol above it, so what's a third of the way down by instructions can be off the bottom.)
    private func keepCurrent() {
        guard Machine.shared.paused else { stopped = nil; return }
        guard let i = d.lines.firstIndex(where: \.current), stopped != d.lines[i].address else { return }
        stopped = d.lines[i].address
        let tall = d.lines[...i].map { 1 + ($0.file != nil && $0.line != nil ? 1 : 0) + ($0.symbol != nil ? 1 : 0) }
        guard tall.reduce(0, +) > d.rows else { return }
        var from = i, used = tall[i]
        while from > 0, used + tall[from - 1] <= d.rows * 2 / 3 { from -= 1; used += tall[from] }
        d.top = d.lines[from].address
    }
    override func sized(_ h: Double) { d.rows = max(4, Int(h / row)) }
    override func scrolled(_ n: Int) { d.scroll(n) }

    private static func colour(_ s: String) -> Paint? {
        let w = String(s.prefix { $0.isLetter })
        if ["call", "ret", "retf", "iret", "loop", "loopz", "loopnz"].contains(w) || w.hasPrefix("j") { return Ink.blue }
        return ["int", "into", "cli", "sti", "hlt"].contains(w) ? Ink.red : nil
    }

    override func draw(_ c: Cairo, _ w: Double, _ h: Double) {
        var y = 0.0
        places = []
        for l in d.lines {
            if y > h { break }
            if let f = l.file, let n = l.line {
                let s = "\((f as NSString).lastPathComponent):\(n)"
                c.foreground(of: area, alpha: 0.4); put(c, s, 34, y)
                c.paint(Ink.green); put(c, (d.source(f, n) ?? "").replacingOccurrences(of: "\t", with: "    "), 42 + Double(s.count) * letter, y)
                y += row
            }
            if let s = l.symbol { c.paint(Ink.purple); put(c, s + ":", 34, y, bold: true); y += row }
            places.append((y, l))
            if l.current || selected == l.address { if l.current { c.accent(alpha: 0.2) } else { c.foreground(of: area, alpha: 0.1) }; c.rectangle(24, y, w, row); c.fill() }
            // How much time was spent here, when profiling.
            if l.cycles > 0 { c.paint(Ink.orange, 0.12 + 0.55 * log(Double(l.cycles + 1)) / log(Double(d.hottest + 2))) } else { c.foreground(of: area, alpha: 0.04) }
            c.rectangle(0, y, 24, row); c.fill()
            if l.breakpoint != nil { c.paint(Ink.red, l.breakpointEnabled ? 1 : 0.35); c.circle(12, y + row / 2, radius: 6); c.fill() }
            if l.current {
                if l.breakpoint == nil { c.accent() } else { c.color(1, 1, 1) }
                c.move(9, y + row / 2 - 4); c.line(16, y + row / 2); c.line(9, y + row / 2 + 4); c.fill()
            }
            var x = 34.0
            let say = { (s: String, columns: Int) in self.put(c, s, x, y, bold: l.current && columns == 0); x += Double(max(columns, s.count) + (columns == 0 ? 1 : 2)) * self.letter }
            c.foreground(of: area, alpha: 0.6); say(hexa(l.address), 0 + hexa(l.address).count)
            c.foreground(of: area, alpha: 0.4); say(l.hex, 15)
            if let k = Self.colour(l.text) { c.paint(k) } else { c.foreground(of: area, alpha: l.text.hasPrefix("nop") ? 0.6 : 1) }
            say(l.text, 0)
            if let n = l.note { c.paint(Ink.teal); say("; \(n)", 0) }
            y += row
        }
    }
    private func line(at y: Double) -> DebuggerModel.Line? { places.first { y >= $0.y && y < $0.y + row }?.line }

    override func clicked(_ n: Int, _ x: Double, _ y: Double) {
        guard let l = line(at: y) else { return }
        if x < 24 { return d.toggleBreakpoint(l) }
        selected = l.address
        if n == 2 { change(l) }
    }
    override func pressed(_ key: Int32) -> Bool {
        guard key == GDK_KEY_Up || key == GDK_KEY_Down else { return false }
        let up = key == GDK_KEY_Up
        guard let i = d.lines.firstIndex(where: { $0.address == selected ?? d.pc }) else { selected = d.lines.first?.address; return true }
        let to = i + (up ? -1 : 1)
        if places.indices.contains(to), places[to].y + row < Double(area.height) { selected = d.lines[to].address } else { d.scroll(up ? -1 : 1) }
        return true
    }
    private func change(_ l: DebuggerModel.Line) {
        Ask.words("Change the instruction at \(hexa(l.address))", "It’s changed in memory only. The next one may have to change too, if this is longer.", l.text, "C_hange") { [self] in d.patch(l.address, $0) }
    }
    override func menu(_ x: Double, _ y: Double) {
        guard let l = line(at: y) else { return }
        let d = d
        var items: [(String, (@MainActor () -> Void)?)] = [("Run to Here", { d.step("to", ["address": l.address]) }), (l.breakpoint == nil ? "Add Breakpoint" : "Remove Breakpoint", { d.toggleBreakpoint(l) }),
                                                          ("Continue from Here", { d.setRegister("pc", "\(l.address)") }), ("", nil)]
        if let t = l.target { items.append(("Go to \(hexa(t))", { d.look(at: t); self.selected = t })) }
        items += [("Show in Memory", { d.space = "cpu"; d.memoryTop = l.address & ~15 }), ("Change Instruction…", { self.change(l) }),
                  ("Replace with nop", { d.patch(l.address, Array(repeating: "nop", count: max(1, l.hex.split(separator: " ").count)).joined(separator: "\n")) }), ("", nil),
                  ("Copy", { Clipboard.setText("\(hexa(l.address))  \(l.hex)  \(l.text)") })]
        contextMenu(area, x, y, items)
    }
}

// MARK: - Memory

@MainActor
final class MemoryView: LinesView {
    private var selected: Int? { didSet { watch.isVisible = selected != nil && ["cpu", "ram", "ports"].contains(d.space); area.queueDraw() } }
    private var typed = "" { didSet { area.queueDraw() } }
    private let watch = Button("Watch").tooltip("Stop when this byte’s written")
    static let jumps = [("Interrupts’ handlers", "0"), ("Where the program is", "pc"), ("The stack", "ss*16+sp"), ("What ds:si points at", "ds*16+si"), ("Screen 1", "(b[SCR_BASE] & 15) * 0800h"), ("Screen 2", "(b[SCR_BASE] >> 4) * 0800h"),
                        ("Sprites", "b[SPR_BASE] * 0200h"), ("Tiles", "2000h"), ("The waves", "b[SOUND_WAVE_BASE] * 64"), ("A Color’s palettes", "0FE00h"), ("The cartridge’s RAM", "10000h"), ("The cartridge’s header", "0FFFF0h")]
    private(set) lazy var box: Box = {
        let go = DebuggerWindow.goField("Go to an address or expression") { [unowned self] in d.memoryTop = $0 & ~15; selected = Int($0 & 15) }
        let which = DropDown([]) { [unowned self] in if d.spaces.indices.contains($0), d.space != d.spaces[$0].id { d.space = d.spaces[$0].id; selected = nil } }.tooltip("Which memory")
        which.track { [unowned self] in which.setItems(d.spaces.map(\.name), selected: d.spaces.firstIndex { $0.id == d.space } ?? 0) }
        let list = Box(.vertical), popover = Popover(list), jump = MenuButton(label: "Jump")
        for (n, a) in Self.jumps { list.append(Button(child: Label(n).xalign(0)) { [unowned self] in jump.popdown(); d.go(a) { a in MainActor.assumeIsolated { self.d.space = "cpu"; self.d.memoryTop = a & ~15 } } }.style("flat")) }
        gtk_menu_button_set_popover(cast(jump.widget), popover.widget)
        watch.isVisible = false
        watch.onClicked { [unowned self] in if let i = selected { d.run("add_breakpoint", ["kind": "write", "address": d.memoryTop &+ UInt32(i) &+ (d.space == "ports" ? Swan.ports : 0), "length": 1]) } }
        return Box(.vertical) { Box(.horizontal, spacing: 8) { go; which; jump; watch }.margin(bottom: 8, start: 8, end: 8); area }.style("view")
    }()
    override init() {
        super.init()
        area.track { [unowned self] in _ = (d.memory, d.memoryTop, d.memoryChanged); area.queueDraw() }
    }
    private func move(_ n: Int) { d.memoryTop = UInt32(min(max(0, Int(d.memoryTop) + n), max(0, d.memorySize - 1) & ~15)) }
    override func sized(_ h: Double) { d.memoryRows = max(1, Int(h / row)) }
    override func scrolled(_ n: Int) { move(n * 16); selected = nil }
    private var left: Double { 10 + letter * 11 }
    private func x(_ i: Int) -> Double { left + Double(i) * letter * 3 + Double(i / 4) * 6 }

    override func draw(_ c: Cairo, _ w: Double, _ h: Double) {
        let m = d.memory
        // (The last row may be a short one.)
        for r in 0..<(m.count + 15) / 16 {
            let end = min(r * 16 + 16, m.count)
            let y = Double(r) * row
            c.foreground(of: area, alpha: 0.6)
            put(c, hexa(d.memoryTop &+ UInt32(r * 16)), 10, y)
            put(c, String(m[(r * 16)..<end].map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "·" }), x(16) + 6, y)
            for i in r * 16..<end {
                if selected == i { c.accent(alpha: 0.35); c.rectangle(x(i % 16) - letter / 2, y, letter * 3, row); c.fill() }
                if d.memoryChanged.contains(i) { c.paint(Ink.red) } else { c.foreground(of: area, alpha: m[i] == 0 ? 0.4 : 1) }
                put(c, selected == i && !typed.isEmpty ? typed + "_" : String(format: "%02X", m[i]), x(i % 16), y)
            }
        }
    }
    override func clicked(_ n: Int, _ px: Double, _ y: Double) {
        let i = Int(y / row) * 16 + ((0..<16).last { px >= x($0) - letter / 2 } ?? 0)
        if d.memory.indices.contains(i) { selected = i; typed = "" }
    }
    override func pressed(_ key: Int32) -> Bool {
        guard let i = selected else { return false }
        if let by = [GDK_KEY_Left: -1, GDK_KEY_Right: 1, GDK_KEY_Up: -16, GDK_KEY_Down: 16][key] {
            typed = ""
            if d.memory.indices.contains(i + by) { selected = i + by } else { move(by < 0 ? -16 : 16) }
            return true
        }
        guard let u = UnicodeScalar(gdk_keyval_to_unicode(UInt32(key))), Character(u).isHexDigit else { return false }
        typed += String(Character(u)).uppercased()
        if typed.count == 2, let v = UInt8(typed, radix: 16) {
            d.write(d.memoryTop &+ UInt32(i), v)
            typed = ""
            if i + 1 < d.memory.count { selected = i + 1 }
        }
        return true
    }
}

// MARK: - Logs, trace and profile

/// A table that's asked to be up to date very often, and only is when there's something new.
@MainActor
private func keepUp<T>(_ t: Table, _ s: ScrolledWindow, toEnd: Bool, _ rows: @escaping () -> [T], same: @escaping (T, T) -> Bool, _ take: @escaping ([T]) -> Void) {
    var old: [T] = []
    t.track {
        let new = rows()
        guard new.count != old.count || !zip(new, old).allSatisfy(same) else { return }
        old = new
        take(new)
        t.reload(count: new.count)
        if toEnd { s.scrollToEnd() }
    }
}

@MainActor
private enum LogView {
    static func make() -> Widget {
        let d = Machine.shared.debugger, t = Table(), s = ScrolledWindow(t).expand()
        var l: [DebuggerModel.LogLine] = []
        t.column("Seconds", width: 100, monospace: true, alignRight: true) { l[$0].seconds.formatted(.number.precision(.fractionLength(4))) }
        t.column("Message", expand: true, monospace: true) { l[$0].text }
        keepUp(t, s, toEnd: true, { d.log }, same: { $0.id == $1.id }) { l = $0 }
        let none = StatusPage(title: "Nothing logged", description: "Give a breakpoint a message, and it’s written here instead of stopping.").compact()
        let clear = Button("Clear") { d.clearLogs() }.align(horizontal: GTK_ALIGN_END, vertical: GTK_ALIGN_END).margin(12)
        let o = Overlay(s) { none; clear }
        o.track { none.isVisible = d.log.isEmpty; clear.isVisible = !d.log.isEmpty }
        return o
    }
}

@MainActor
private enum TraceView {
    static func make() -> Widget {
        let d = Machine.shared.debugger, t = Table(), s = ScrolledWindow(t).expand()
        var l: [DebuggerModel.Traced] = []
        t.column("Address", width: 90, monospace: true) { hexa(l[$0].address) }
        t.column("Instruction", width: 200, monospace: true) { l[$0].text }
        t.column("Registers", expand: true, monospace: true) { l[$0].registers }
        t.column("Place", expand: true, monospace: true) { l[$0].place }
        t.onActivate { d.show(l[$0].address) }
        keepUp(t, s, toEnd: true, { d.trace }, same: { $0.address == $1.address && $0.registers == $1.registers }) { l = $0 }
        let on = CheckButton("Record every instruction") { if $0 != d.tracing { d.run("trace", ["on": $0]) } }.align(horizontal: GTK_ALIGN_CENTER)
        on.track { on.isOn = d.tracing }
        return Box(.vertical, spacing: 6) { on; s }
    }
}

@MainActor
private enum ProfileView {
    static func make() -> Widget {
        let d = Machine.shared.debugger, t = Table(), s = ScrolledWindow(t).expand()
        var l: [DebuggerModel.Hot] = []
        t.column("Time", width: 70, alignRight: true) { l[$0].percent.formatted(.number.precision(.fractionLength(1))) + "%" }
        t.column("", width: 170, monospace: true) { String(repeating: "█", count: Int((l[$0].percent / 6).rounded(.up))) }
        t.column("Routine", expand: true, monospace: true) { l[$0].name }
        t.onActivate { d.show(l[$0].address) }
        keepUp(t, s, toEnd: false, { d.profile }, same: { $0.address == $1.address && $0.percent == $1.percent }) { l = $0 }
        let on = CheckButton("Count where the time goes") { if $0 != d.profiling { d.run("profile", ["on": $0]) } }
        on.track { on.isOn = d.profiling }
        return Box(.vertical, spacing: 6) { Box(.horizontal, spacing: 12) { on; Button("Start Again") { d.run("profile", ["clear": true]) } }.align(horizontal: GTK_ALIGN_CENTER); s }
    }
}

// MARK: - The side

@MainActor
private enum Registers {
    private static var d: DebuggerModel { Machine.shared.debugger }
    private static func text(_ r: DebuggerModel.Register) -> String { String(format: "%0\(r.bits / 4)X", r.value) }

    /// Some registers, two to a line: made once, as there are always the same ones.
    static func grid(_ title: String, _ registers: @escaping () -> [DebuggerModel.Register]) -> Widget {
        let g = Grid(rowSpacing: 2, columnSpacing: 10)
        var values: [(name: String, label: Label)] = []
        func change(_ n: String) {
            guard let r = registers().first(where: { $0.name == n }) else { return }
            Ask.words("Change \(n)", nil, "0x" + text(r), "C_hange") { d.setRegister(n, $0) }
        }
        g.track {
            let all = registers()
            if all.map(\.name) != values.map(\.name) {
                g.removeAll()
                values = all.enumerated().map { i, r in
                    let v = Label("", style: "mono").xalign(0).expand(horizontal: true), n = r.name
                    v.onClick { c, _, _ in if c == 2 { change(n) } }
                    v.onContextClick { x, y in
                        contextMenu(v, x, y, [("Show in Memory", { d.pointed(n) { a in MainActor.assumeIsolated { d.space = "cpu"; d.memoryTop = a & ~15 } } }), ("Show in Disassembly", { d.pointed(n) { a in MainActor.assumeIsolated { d.look(at: a) } } }), ("Change…", { change(n) })])
                    }
                    g.attach(Label(n, style: "mono", "dim-label").xalign(0).widthChars(4), column: Int32(i % 2 * 2), row: Int32(i / 2)).attach(v, column: Int32(i % 2 * 2 + 1), row: Int32(i / 2))
                    return (n, v)
                }
            }
            for (r, v) in zip(all, values) {
                v.label.text = text(r)
                v.label.setStyle("changed", r.changed)
                v.label.tooltip(r.bits == 16 ? "\(r.value), or \(Int16(truncatingIfNeeded: r.value))" : "\(r.value), or \(Int8(truncatingIfNeeded: r.value))")
            }
        }
        return Box(.vertical, spacing: 6) { Label(title, style: "heading").xalign(0); g }
    }

    static func make() -> Widget {
        let names = ["Overflow", "Down", "Interrupts on", "Trap", "Sign", "Zero", "Half carry", "Parity", "Carry"], bits: [UInt32] = [0x800, 0x400, 0x200, 0x100, 0x80, 0x40, 0x10, 4, 1]
        let flags = Array("ODITSZAPC").enumerated().map { i, f -> ToggleButton in
            let b = ToggleButton(String(f)) { _ in }
            let set = { d.flags.count == 9 && Array(d.flags)[i].isUppercase }
            b.track { b.isOn = set() }
            b.onClicked { if b.isOn != set(), let v = d.main.first(where: { $0.name == "PSW" })?.value { d.setRegister("psw", "\(v ^ bits[i])") } }
            return b.style("flag").tooltip(names[i])
        }
        let halted = Box(.horizontal, spacing: 8) { Icon("weather-clear-night-symbolic"); Label("Halted, until there’s an interrupt") }.style("dim-label")
        halted.track { halted.isVisible = d.halted }
        return ScrolledWindow(Box(.vertical, spacing: 14) {
            grid("V30MZ") { d.main }
            Box(.horizontal, spacing: 8) { Label("Flags", style: "dim-label").xalign(0).expand(horizontal: true); Box(.horizontal) { flags }.linked() }
            halted
        }.margin(14), horizontal: GTK_POLICY_NEVER)
    }
}

@MainActor
private enum CallStack {
    static func make() -> Widget {
        let d = Machine.shared.debugger, l = ListBox()
        var all: [DebuggerModel.Frame] = [], shown = ""
        l.track {
            all = d.stack
            let now = all.map { "\($0.pc) \($0.name ?? "")" }.joined()
            guard now != shown else { return }
            shown = now
            l.set(all.map { f in
                ActionRow(f.name ?? Swan.hex(f.pc), subtitle: [hexa(f.pc), f.file.map { "\(($0 as NSString).lastPathComponent):\(f.line ?? 0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")).style("mono").onActivated {}
            })
        }
        l.onActivate { if all.indices.contains($0) { d.show(all[$0].pc) } }
        return ScrolledWindow(l)
    }
}

@MainActor
private enum Breakpoints {
    private static var d: DebuggerModel { Machine.shared.debugger }
    static func make() -> Widget {
        let l = ListBox(), clear = Button("Delete All") { d.run("delete_breakpoint", ["all": true]) }
        l.track {
            clear.isEnabled = !d.breakpoints.isEmpty
            l.set(d.breakpoints.map(row))
        }
        l.placeholder(StatusPage(title: "No breakpoints", description: "Click beside an instruction, or add one for memory, an interrupt, a line of the picture, or anything going wrong.").compact())
        return Box(.vertical) { ScrolledWindow(l, horizontal: GTK_POLICY_NEVER).expand(); Separator(); Box(.horizontal) { Button("Add…") { sheet() }.align(horizontal: GTK_ALIGN_START).expand(horizontal: true); clear }.margin(8) }
    }
    private static func row(_ b: DebuggerModel.Breakpoint) -> Widget {
        let r = ActionRow(b.place, subtitle: details(b)).style("mono")
            .prefix(CheckButton("", isOn: b.enabled) { if $0 != b.enabled { d.run("update_breakpoint", ["id": b.id, "enabled": $0]) } }.align(vertical: GTK_ALIGN_CENTER))
            .suffix(Label("\(b.hits)", style: "count").align(vertical: GTK_ALIGN_CENTER).tooltip("Times it’s been met"))
        r.onClick { n, _, _ in if n == 2 { sheet(b) } }
        r.onContextClick { x, y in
            contextMenu(r, x, y, [("Edit…", { sheet(b) })] + (b.kind == "execute" ? [("Show", { d.show(b.address) })] : []) + [("Delete", { d.run("delete_breakpoint", ["id": b.id]) })])
        }
        return r
    }
    private static func details(_ b: DebuggerModel.Breakpoint) -> String {
        var s = [["execute": "When run", "read": "When read", "write": "When written", "access": "When used", "interrupt": "Interrupt", "crash": "Gone wrong", "scanline": "Line"][b.kind] ?? b.kind]
        if !b.condition.isEmpty { s.append("if \(b.condition)") }
        if !b.log.isEmpty { s.append("logs “\(b.log)”") }
        if b.ignore > 0 { s.append("skips \(b.ignore)") }
        return s.joined(separator: " · ")
    }

    private static let kinds = [("execute", "An instruction runs"), ("write", "Memory’s written"), ("read", "Memory’s read"), ("access", "Memory’s read or written"), ("interrupt", "There’s an interrupt"),
                                ("crash", "The program goes wrong: stuck, or lost"), ("scanline", "The picture gets to a line")]
    private static let sources = [("any", "Any"), ("vblank", "The end of the picture"), ("line", "The line in LINE_CMP"), ("hblank_timer", "The line timer"), ("vblank_timer", "The frame timer"), ("key", "A button"), ("cartridge", "The cartridge"),
                                  ("serial_send", "Serial, sent"), ("serial_receive", "Serial, received")]

    private static func sheet(_ editing: DebuggerModel.Breakpoint? = nil) {
        var kind = "execute", source = "any", changed: @MainActor () -> Void = {}
        let done = Button(editing == nil ? "Add" : "Change").style("suggested-action"), cancel = Button("Cancel")
        let address = EntryRow("Address, symbol or expression") { _ in changed() }, length = SpinRow("Bytes", value: 1, range: 1...65536)
        let which = ComboRow("Which", items: sources.map(\.1)) { source = sources[$0].0 }
        let what = ComboRow("Stop when", items: kinds.map(\.1)) { kind = kinds[$0].0; changed() }
        for c in [what, which] { linux_preferences_combo_row_full_labels(cast(c.widget)) }
        let condition = EntryRow("Only if, such as ax == 3 && b[0480h] > 5", text: editing?.condition ?? ""), log = EntryRow("Log instead of stopping, such as score is {w[score]}", text: editing?.log ?? "")
        let ignore = SpinRow("Skip the first", value: Double(editing?.ignore ?? 0), range: 0...100_000)
        func update() {
            let placed = !["interrupt", "crash"].contains(kind)
            address.isVisible = placed
            adw_preferences_row_set_title(cast(address.widget), kind == "scanline" ? "Line: 0 to 158, from the top of the frame" : "Address, symbol or expression; or a port’s name")
            which.isVisible = kind == "interrupt"
            length.isVisible = ["read", "write", "access"].contains(kind)
            done.isEnabled = editing != nil || !placed || !address.text.isEmpty
        }
        changed = update
        update()
        let page = PreferencesPage {
            if editing == nil { PreferencesGroup { what; which; address; length } }
            PreferencesGroup { condition; log; ignore }
        }
        let sheet = Dialog(title: editing == nil ? "Add a Breakpoint" : "Change a Breakpoint", content: ToolbarView(content: page).top(HeaderBar().showsWindowButtons(start: false, end: false).start(cancel).end(done)), width: 480)
        cancel.onClicked { sheet.close() }
        done.onClicked {
            var a: JSON = ["condition": condition.text, "log": log.text, "ignore": Int(ignore.value)]
            if let e = editing { a["id"] = e.id; d.run("update_breakpoint", a) } else {
                a["kind"] = kind
                if kind == "interrupt" { a["source"] = source } else if kind != "crash" { a["address"] = address.text }
                if ["read", "write", "access"].contains(kind) { a["length"] = Int(length.value) }
                d.run("add_breakpoint", a)
            }
            sheet.close()
        }
        sheet.defaultWidget(done)
        sheet.present(over: Windows.existing(.debugger))
    }
}
