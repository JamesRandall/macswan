import SwanKit
import CGtk
import Foundation

/// The first thing MacSwan shows (unless Preferences says otherwise): its
/// three parts, the console, the Game Library and the debugger, and things
/// worth trying.
@MainActor
enum WelcomeWindow {
    private static var m: Machine { .shared }
    private static func go(_ run: () -> Void) { run(); Windows.dismiss(.welcome) }
    private static func play(_ n: Int) { if let u = Included.all[n].url { m.open(u) } }

    static func make() -> Window {
        let hero = Box(.horizontal, spacing: 32) {
            Box(.vertical, spacing: 12) {
                Label("Welcome to", style: "title-2", "dim-label").xalign(0)
                title()
                Label("The WonderSwan, on your computer. Open a game and play, look through your library, or take the whole machine apart while it runs.", style: "title-4", "dim-label").xalign(0).wrap().maxWidthChars(44)
                LittleButtons.make(20).align(horizontal: GTK_ALIGN_START)
            }.expand(horizontal: true).align(vertical: GTK_ALIGN_CENTER)
            Handheld.make().align(vertical: GTK_ALIGN_CENTER)
        }
        let cards = Box(.horizontal, spacing: 18) {
            card("first", "input-gaming-symbolic", "The Console", "The grey one, the Color or the SwanCrystal, with the picture turned for games that are held upright. Use a controller or the keyboard. Rewind when it goes wrong.", Art.turning()) {
                if let g = GameLibrary.shared.recent.first { action("media-playback-start-symbolic", "Continue \(g.title)") { go { m.open(g.url, resume: m.hasResume(g.url)) } }.tooltip("Pick up where you left off") }
                action("video-display-symbolic", "Try a Demo") { go { play(0) } }.tooltip("One of the programs that come with \(App.name)")
                action("document-open-symbolic", "Open a Game…") { m.openGame() }.style("first").tooltip("A cartridge: WS, WSC or PC2, zipped or not. Or 80186 source")
            }
            card("second", "view-grid-symbolic", "Game Library", "Drag in your games, or a whole folder of them, and they’re sorted, named and ready. With the WonderSwan Classics, a Top 25 to look out on your shelves.", Art.covers()) {
                action("input-gaming-symbolic", "Browse Games") { go { Windows.open(.library) } }.style("second")
            }
            card("third", "applications-engineering-symbolic", "The Debugger", "Step forwards, or backwards. Watch memory, see both screens and every sprite, silence a channel, patch code as it runs, and find which routine is eating the frame.", Art.code()) {
                action("view-app-grid-symbolic", "Look at the Sprites") { go { Windows.open(.console); Windows.open(.video) } }
                action("applications-engineering-symbolic", "Open the Debugger") { go { Windows.open(.console); Windows.open(.debugger) } }.style("third")
            }
        }.homogeneous()
        let explore = Box(.horizontal, spacing: 12) {
            tile("network-server-symbolic", Look.reed, "Let an AI drive", "Connect an agent with MCP") { Windows.open(.agentSetup) }
            tile("night-light-symbolic", Look.sky, "Keep a lantern lit", "Moths, with both thumbs") { go { play(1) } }
            tile("document-edit-symbolic", Look.coral, "Write something", "Open its source, and it runs") { go { play(2); Windows.open(.debugger) } }
            tile("starred-symbolic", Look.sky, "What’s new in \(WhatsNew.version)", "Everything in this version", new: WhatsNew.unseen) { Windows.open(.whatsNew) }
        }.homogeneous()
        let all = LaunchScreen.allCases
        let launch = DropDown(all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
        let footer = Box(.horizontal, spacing: 10) {
            Label("When \(App.name) opens, show", style: "dim-label")
            launch
            Spacer()
            Label("Menu ▸ Welcome to \(App.name) brings this back.", style: "dim-label")
        }
        let body = Box(.vertical, spacing: 24) { hero; cards; Label("Things to Try", style: "heading", "dim-label").xalign(0); explore; footer }.margin(top: 0, bottom: 22, start: 36, end: 36)
        let w = toolWindow("Welcome to \(App.name)", 1080, 930, header: HeaderBar(title: Label("")), ScrolledWindow(body, horizontal: GTK_POLICY_NEVER).expand())
        w.style("home")
        // (It's dark whatever the rest of the desktop is.)
        w.minimumSize(width: 900, height: 480)
        body.onDropFiles { u, _, _ in
            guard let f = u.first(where: Machine.canOpen) else { return false }
            go { m.open(f) }
            return true
        }
        // A game chosen from here has gone in.
        let before = m.consoles
        w.track { if m.consoles != before { MainLoop.after(0) { w.close() } } }
        return w
    }

    /// Its name, in the lamp's colours.
    private static func title() -> Widget {
        DrawingArea(width: 420, height: 80) { c, _, h in
            cairo_push_group(c.context)
            c.color(1, 1, 1)
            let font = "Sans Heavy 64px", m = c.measure(App.name, font: font)
            c.text(App.name, x: 0, y: (h - m.height) / 2, font: font)
            let letters = cairo_pop_group(c.context), p = cairo_pattern_create_linear(0, 12, 0, h - 12)
            for (at, k) in [(0.0, Paint(1, 1, 1)), (1, Look.sky)] { cairo_pattern_add_color_stop_rgba(p, at, k.r, k.g, k.b, 1) }
            cairo_set_source(c.context, p)
            cairo_mask(c.context, letters)
            cairo_pattern_destroy(p)
            cairo_pattern_destroy(letters)
        }.align(horizontal: GTK_ALIGN_START).canTarget(false).accessibleLabel(App.name)
    }
    private static func action(_ icon: String, _ words: String, _ run: @escaping () -> Void) -> Button {
        Button(child: Box(.horizontal, spacing: 8) { Icon(icon); Label(words).ellipsize() }.align(horizontal: GTK_ALIGN_CENTER), run)
    }
    private static func card(_ style: String, _ icon: String, _ title: String, _ blurb: String, _ art: Widget, @WidgetList _ actions: () -> [Widget]) -> Widget {
        Box(.vertical, spacing: 12) {
            art.size(height: 132)
            Box(.horizontal, spacing: 8) { Icon(icon, size: 18).style("of-card"); Label(title, style: "title-2").xalign(0) }
            Label(blurb, style: "dim-label").xalign(0).wrap().align(vertical: GTK_ALIGN_START).expand(vertical: true)
            Box(.vertical, spacing: 8, actions)
        }.style("home-card", style)
    }
    private static func tile(_ icon: String, _ colour: Paint, _ title: String, _ detail: String, new: Bool = false, _ run: @escaping () -> Void) -> Widget {
        Button(child: Box(.horizontal, spacing: 12) {
            Icon(icon, size: 22).style(colour.r == Look.reed.r ? "reed" : colour.r == Look.coral.r ? "coral" : "sky")
            Box(.vertical, spacing: 2) { Label(title, style: "heading").xalign(0).ellipsize(); Label(detail, style: "caption", "dim-label").xalign(0).ellipsize() }.expand(horizontal: true)
            if new { Label("New", style: "new").align(vertical: GTK_ALIGN_CENTER) }
        }, run).style("explore")
    }
}

/// Something that moves, drawn so many times a second while it can be seen.
@MainActor
func moving(_ width: Int32, _ height: Int32, _ perSecond: Double, _ draw: @escaping @MainActor (Cairo, Double, Double, Double) -> Void) -> DrawingArea {
    let from = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600), started = CACurrentMediaTime()
    let d = DrawingArea(width: width, height: height) { c, w, h in draw(c, w, h, from + CACurrentMediaTime() - started) }
    var last = 0.0
    d.onTick { _ in
        let t = CACurrentMediaTime()
        if t - last >= 1 / perSecond - 0.004 { last = t; d.queueDraw() }
        return true
    }
    return d.canTarget(false)
}

extension Cairo {
    /// A soft shadow under a rounded shape: a few of them, each a little larger.
    @MainActor func shadow(_ x: Double, _ y: Double, _ w: Double, _ h: Double, radius: Double, blur: Double, _ colour: Paint, _ alpha: Double) {
        let n = 8
        for i in 0..<n {
            let out = blur * (Double(i) / Double(n - 1) * 2 - 1) * 0.6
            roundedRectangle(x - out, y - out, w + out * 2, h + out * 2, radius: max(0, radius + out))
            paint(colour, alpha / Double(n))
            fill()
        }
    }
}

extension Paint {
    /// Some of the way to another.
    func mixed(_ o: Paint, _ k: Double) -> Paint { Paint(r + (o.r - r) * k, g + (o.g - g) * k, b + (o.b - b) * k) }
}
private let black = Paint(0, 0, 0)

/// One set of four buttons, as the console has them: apart, and round.
@MainActor
private func cluster(_ c: Cairo, _ x: Double, _ y: Double, _ size: Double, _ colour: Paint, _ letter: String? = nil) {
    for i in 0..<4 {
        let x = x + [0, 1, 0, -1][i] * size * 0.86, y = y + [-1, 0, 1, 0][i] * size * 0.86, r = size / 2
        c.shadow(x - r, y - r + size * 0.08, size, size, radius: r, blur: size * 0.1, black, 0.35)
        c.circle(x, y, radius: r)
        c.shade((0, y - r), (0, y + r), [(colour, 1), (colour.mixed(Look.dusk, 0.35), 1)])
        if let letter { written(c, "\(letter)\(i + 1)", x, y, size * 0.42, Look.lake) }
    }
}
@MainActor
private func written(_ c: Cairo, _ s: String, _ x: Double, _ y: Double, _ size: Double, _ colour: Paint) {
    let font = "Sans Bold \(max(5, Int(size.rounded())))px", m = c.measure(s, font: font)
    c.paint(colour)
    c.text(s, x: x - m.width / 2, y: y - m.height / 2, font: font)
}

/// The console's two sets of four, Y above and X below, laid side by side; and its two buttons.
@MainActor
enum LittleButtons {
    static func make(_ s: Double) -> Widget {
        let set = s * 2.72, r = s * 1.35 / 2
        return DrawingArea(width: Int32(set * 2 + s * 1.4 + s * 0.4 + r * 4 + 6), height: Int32(set + 6)) { c, _, h in
            let y = h / 2
            var x = 2 + set / 2
            for l in ["Y", "X"] { cluster(c, x, y, s, Look.pearl, l); x += set + s * 0.7 }
            x += r - set / 2
            for l in ["B", "A"] {
                let y = y + (l == "A" ? -s : s) * 0.4
                c.circle(x, y, radius: r)
                c.shade((0, y - r), (0, y + r), [(Look.coral, 1), (Look.coral.mixed(black, 0.3), 1)])
                written(c, l, x, y, s * 0.62, Paint(1, 1, 1))
                x += r * 2 + s * 0.4
            }
        }.align(horizontal: GTK_ALIGN_CENTER).canTarget(false)
    }
}

/// A slim, pearly handheld with two sets of four buttons on its left: a drawing of the idea of one, and nobody's in particular.
@MainActor
enum Handheld {
    static func make() -> Widget {
        // (With room round it for its shadow.)
        moving(540, 280, 30) { c, w, _, t in
            c.translate(20, 12)
            draw(c, w - 40, 236, t)
        }.accessibleLabel("A slim pearl-white handheld with two sets of four buttons, and a swan on a lake on its screen")
    }

    /// Its corners are rounder at the bottom.
    private static func body(_ c: Cairo, _ w: Double, _ h: Double, _ inset: Double) {
        let r = h * 0.17 - inset, b = h * 0.255 - inset, x = inset, y = inset, w = w - inset * 2, h = h - inset * 2
        cairo_new_sub_path(c.context)
        cairo_arc(c.context, x + w - r, y + r, r, -.pi / 2, 0)
        cairo_arc(c.context, x + w - b, y + h - b, b, 0, .pi / 2)
        cairo_arc(c.context, x + b, y + h - b, b, .pi / 2, .pi)
        cairo_arc(c.context, x + r, y + r, r, .pi, 3 * .pi / 2)
        cairo_close_path(c.context)
    }
    static func draw(_ c: Cairo, _ w: Double, _ h: Double, _ t: Double) {
        c.shadow(0, h * 0.05, w, h, radius: h * 0.2, blur: h * 0.09, black, 0.45)
        body(c, w, h, 0)
        c.shade((0, 0), (w, h), [(Paint(1, 1, 1), 1), (Paint(0.84, 0.90, 0.96), 1), (Paint(0.68, 0.78, 0.90), 1)])
        // A sheen, as if off the inside of a shell
        c.save()
        body(c, w, h, 0)
        c.clip()
        c.translate(w / 2, h * 0.16)
        c.scale(1, h * 0.17 / (w * 0.42))
        let sheen = cairo_pattern_create_radial(0, 0, 0, 0, 0, w * 0.42)
        cairo_pattern_add_color_stop_rgba(sheen, 0, 1, 1, 1, 0.65)
        cairo_pattern_add_color_stop_rgba(sheen, 1, 1, 1, 1, 0)
        cairo_set_source(c.context, sheen)
        cairo_pattern_destroy(sheen)
        c.circle(0, 0, radius: w * 0.42)
        c.fill()
        c.restore()
        let line = max(1, h * 0.007), edge = cairo_pattern_create_linear(0, 0, 0, h)
        cairo_pattern_add_color_stop_rgba(edge, 0, 1, 1, 1, 1)
        cairo_pattern_add_color_stop_rgba(edge, 1, Look.lake.r, Look.lake.g, Look.lake.b, 0.45)
        body(c, w, h, line / 2)
        cairo_set_source(c.context, edge)
        cairo_pattern_destroy(edge)
        c.stroke(width: line)

        // Its buttons, the screen, and the other two, side by side in the middle.
        let size = h * 0.135, set = size * 2.72, gap = w * 0.03, sw = h * 1.17, sh = h * 0.78, right = h * 0.24, middle = h / 2
        var x = (w - set - gap * 2 - sw - right) / 2
        let blue = Paint(0.55, 0.72, 0.89)
        for side in [-1.0, 1] { cluster(c, x + set / 2, middle + side * (set / 2 + h * 0.025), size, blue) }
        x += set + gap
        c.roundedRectangle(x, middle - sh / 2, sw, sh, radius: h * 0.05); c.color(0.13, 0.17, 0.25); c.fill()
        let edges = h * 0.04
        c.save()
        c.roundedRectangle(x + edges, middle - sh / 2 + edges, sw - edges * 2, sh - edges * 2, radius: h * 0.015)
        c.clip()
        c.translate(x + edges, middle - sh / 2 + edges)
        lake(c, sw - edges * 2, sh - edges * 2, t)
        c.restore()
        x += sw + gap + right / 2
        let r = (right - 4) * 0.31, bottom = middle + h * 0.37
        c.roundedRectangle(x - h * 0.075, bottom - h * 0.05, h * 0.15, h * 0.05, radius: h * 0.025); c.color(0.62, 0.71, 0.82); c.fill()
        for (dx, up) in [(h * 0.05, h * 0.505), (-h * 0.03, h * 0.225)] {
            let y = bottom - h * 0.05 - up + h * 0.05
            c.shadow(x + dx - r, y - r + r * 0.1, r * 2, r * 2, radius: r, blur: r * 0.12, black, 0.3)
            c.circle(x + dx, y, radius: r)
            c.shade((0, y - r), (0, y + r), [(Look.coral, 1), (Look.coral.mixed(black, 0.25), 1)])
        }
    }

    private static let swan = [
        "....kk..............", "...wwww.............", "..owwkww............", ".oo.wwww............", ".....www............", "......ww............", "......ww......w.....", ".....www....www.w...",
        ".....ww...wwwwwww...", "....www.wwwwwwwwwww.", "....wwwwwwwwggwwwww.", "....wwwwwwggggwwww..", ".....wwwwwwwwwwww...", "......gwwwwwwwwg....",
    ]
    /// A swan on a lake at first light, in dots.
    private static func lake(_ c: Cairo, _ width: Double, _ height: Double, _ t: Double) {
        let t = t.truncatingRemainder(dividingBy: 3600), across = 112, px = width / Double(across), down = Int(height / px) + 1, shore = down * 11 / 20
        let white = Paint(1, 1, 1)
        func dot(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ p: Paint, _ a: Double = 1) { c.paint(p, a); c.rectangle(Double(x) * px, Double(y) * px, Double(w) * px + 0.4, Double(h) * px + 0.4); c.fill() }
        // The sky, two lines to a colour
        for y in stride(from: 0, to: shore, by: 2) { let f = Double(y) / Double(shore); dot(0, y, across, 2, Paint(0.36 + f * 0.62, 0.55 + f * 0.25, 0.82 - f * 0.10)) }
        for (x, y, w) in [(12, 7, 20), (17, 5, 11), (70, 11, 26), (78, 9, 13)] { dot((x + Int(t * 0.8)) % (across + 30) - 26, y, w, 2, white, 0.55) }
        // Hills, and the reeds in front of them
        for x in 0..<across { let h = Int(5 + 3 * sin(Double(x) * 0.09) + 2.5 * sin(Double(x) * 0.043 + 2)); dot(x, shore - h, 1, h, Paint(0.36, 0.46, 0.62)) }
        for y in shore..<down { let f = Double(y - shore) / Double(down - shore); dot(0, y, across, 1, Paint(0.72 - f * 0.50, 0.72 - f * 0.34, 0.80 - f * 0.18)) }
        // Light on the water, wider as it's nearer
        for i in 0..<26 {
            let y = shore + 1 + i * 37 % max(1, down - shore - 1), w = 2 + (y - shore) / 4, x = Int(Double(i * 53) + sin(t * 1.3 + Double(i)) * 2.5) % across
            dot(x, y, w, 1, white, 0.28 + 0.2 * sin(t * 1.7 + Double(i) * 2))
        }
        let x = 38 + Int(sin(t * 0.35) * 14), y = shore - 3 + Int((sin(t * 1.6) * 0.7).rounded()), n = swan.count
        for (r, row) in swan.enumerated() {
            for (i, ch) in row.enumerated() where ch != "." {
                let p = ch == "o" ? Look.coral : ch == "k" ? Paint(0.14, 0.16, 0.24) : ch == "g" ? Paint(0.80, 0.86, 0.94) : white
                dot(x + i, y + r, 1, 1, p)
                // And the other way up, underneath
                if r > 5 { dot(x + i + Int(sin(t * 2 + Double(r)) * 1.2), y + n + (n - 1 - r) / 2, 1, 1, p, 0.22) }
            }
        }
        for (i, x) in [3, 5, 8, 10, 100, 103, 105, 108].enumerated() {
            let h = 10 + i * 5 % 7, lean = Int((sin(t * 0.9 + Double(i)) * 1.2).rounded())
            dot(x, down - h, 1, h, Paint(0.20, 0.38, 0.36))
            dot(x + lean, down - h - 4, 1, 4, Paint(0.42, 0.27, 0.22))
        }
    }
}

@MainActor
private enum Art {
    private static func back(_ c: Cairo, _ w: Double, _ h: Double, _ to: (Double, Double), _ a: (Paint, Double), _ b: (Paint, Double)) {
        c.roundedRectangle(0, 0, w, h, radius: 12)
        c.clip()
        c.rectangle(0, 0, w, h)
        c.shade((0, 0), to, [a, b])
    }
    /// The console turning on its end and back, with its picture staying the right way up: what other handhelds didn't do.
    static func turning() -> Widget {
        moving(200, 132, 30) { c, w, h, t in
            back(c, w, h, (0, h), (Look.dusk, 1), (Paint(0.10, 0.14, 0.23), 1))
            // Still, a turn, still, and back.
            let t = t.truncatingRemainder(dividingBy: 9), ease = { (x: Double) in let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
            let turned = ease((t - 2.6) / 1.2) - ease((t - 7.4) / 1.2), size = 1 - 0.36 * turned
            c.translate(w / 2, h / 2)
            cairo_rotate(c.context, -.pi / 2 * turned)
            c.scale(size, size)
            c.translate(-95, -49)
            Handheld.draw(c, 190, 98, 1)
        }
    }
    /// Some covers, fanned out: the user's own, or the Classics'.
    static func covers() -> Widget {
        let l = GameLibrary.shared, mine = l.games.filter { l.cover($0) != nil }.prefix(5)
        let all: [Cover.What] = mine.count >= 5 ? mine.map { .of($0) } : [3, 1, 0, 2, 5].map { .of(Classic.all[$0]) }
        return DrawingArea(width: 200, height: 132) { c, w, h in
            back(c, w, h, (w, h), (Look.reed, 0.42), (Look.dusk, 0.5))
            for i in [0, 4, 1, 3, 2] {
                let place = Double(i) - 2
                c.save()
                c.translate(w / 2 + place * 42, h / 2 + 48 + abs(place) * 7)
                cairo_rotate(c.context, place * 9 * .pi / 180)
                c.translate(-42, -84)
                c.shadow(0, 3, 84, 84, radius: 5, blur: 6, black, 0.5)
                c.roundedRectangle(0, 0, 84, 84, radius: 5)
                c.clip()
                Cover.draw(c, all[i], 84, 84)
                c.restore()
            }
        }.canTarget(false)
    }
    /// Code scrolling past a breakpoint.
    private static let lines = ["mov   si, Swan", "mov   di, 0E00h", "mov   cx, 64", "rep   movsw", "out   SPR_COUNT, al", "hlt", "in    al, KEYPAD", "test  al, 1", "jz    .still", "call  Paddle", "inc   word [Tick]", "jmp   Loop"]
    private static let places = [3, 3, 3, 2, 2, 1, 2, 2, 2, 3, 4, 2].reduce(into: [0xF0230]) { $0.append($0.last! + $1) }
    static func code() -> Widget {
        moving(200, 132, 4) { c, w, h, t in
            back(c, w, h, (w, h), (Paint(0.13, 0.20, 0.31), 1), (Paint(0.05, 0.07, 0.11), 1))
            for row in 0..<7 {
                let i = (Int(t / 0.8) + row) % lines.count, y = h / 2 + (Double(row) - 3.5) * 18, font = "Monospace 12px"
                if row == 3 { c.paint(Look.sky); c.rectangle(0, y, w, 18); c.fill() }
                if i == 5 { c.paint(Look.coral); c.circle(16, y + 9, radius: 4); c.fill() }
                c.color(1, 1, 1, 0.35); c.text(String(format: "%05X", places[i]), x: 28, y: y + 1, font: font)
                if row == 3 { c.color(0, 0, 0) } else { c.color(1, 1, 1, 0.85) }
                c.text(lines[i], x: 76, y: y + 1, font: font)
            }
        }
    }
}
