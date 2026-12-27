import SwanKit
import SwiftUI

/// The pictures there are in memory: the two screens, the tiles they're
/// made from, all the sprites, and the palettes.
struct VideoView: View {
    enum Tab: String, CaseIterable, Identifiable { case screens = "Screens", tiles = "Tiles", sprites = "Sprites", colours = "Colours"; var id: Self { self } }
    struct Drawn: Sendable { var image: CGImage?, width = 0, height = 0 }
    struct Sprite: Identifiable, Sendable {
        var id: Int, x: Int, y: Int, tile: Int, address: Int, palette: Int, flips: String, front: Bool, used: Bool, visible: Bool
    }
    struct Info: Sendable { var ready = false, scroll = [[0, 0], [0, 0]], maps = [0, 0], on = [false, false], count = 0, colour = true, mode = "", sprites: [Sprite] = [], palettes: [[Int]] = [] }
    @State private var machine = Machine.shared
    @State private var tab: Tab
    @State private var screen = 1
    @State private var palette = 0
    @State private var drawn = Drawn()
    @State private var one = Drawn()
    @State private var info = Info()
    @State private var zoom = 2.0
    @State private var selected: Int?
    @State private var chosen = 1
    @State private var at: CGPoint?
    @State private var showsView = true
    /// The console it last showed.
    @MainActor private(set) static weak var answered: EmulatorHost?
    init(tab: Tab = .screens) { _tab = State(initialValue: tab) }

    private var what: (String, [String: any Sendable]) {
        switch tab {
        case .screens: ("map", ["bg": screen])
        case .tiles: ("tiles", ["palette": palette, "columns": 32, "solid": true])
        case .sprites: ("sprites", [:])
        case .colours: ("palette", [:])
        }
    }

    var body: some View {
        HSplitView {
            Group { if tab == .colours { colours } else { picture } }
                .frame(minWidth: 460, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity).background(Color(white: 0.12))
            side.frame(minWidth: 300, idealWidth: 330, maxWidth: 400)
        }
        .navigationTitle("Pictures in Memory")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) { Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
            ToolbarItem { Picker("Zoom", selection: $zoom) { ForEach([1.0, 2, 3, 4, 6], id: \.self) { Text("\($0.formatted())×").tag($0) } } }
            ToolbarItem { Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }.help("Copy the picture") }
        }
        .onChange(of: machine.consoles) { (drawn, one, info, selected) = (Drawn(), Drawn(), Info(), nil) }
        .task(id: "\(machine.consoles) \(tab) \(screen) \(palette) \(selected ?? -1)") {
            while !Task.isCancelled {
                let (w, a) = what, n = tab == .sprites ? selected : nil
                let h = machine.host
                if let r = try? await h?.answer({ s in (Self.draw(s, w, a), Self.look(s), n.map { Self.draw(s, "sprite", ["number": $0]) }) }) {
                    if Task.isCancelled { return }
                    Self.answered = h
                    (drawn, info) = (r.0, r.1)
                    one = r.2 ?? Drawn()
                }
                try? await Task.sleep(for: .milliseconds(machine.paused ? 300 : 100))
            }
        }
        .overlay { if !machine.isOn { ContentUnavailableView("The console’s off", systemImage: "power") } }
    }

    nonisolated private static func draw(_ s: Swan, _ what: String, _ a: [String: any Sendable]) -> Drawn {
        guard let p = s.picture(of: what, a) else { return Drawn() }
        return Drawn(image: CGImage.pixels(p.pixels, width: p.width, height: p.height, alpha: true), width: p.width, height: p.height)
    }
    nonisolated private static func look(_ s: Swan) -> Info {
        let h = s.object("hardware"), p = h["picture"] as? JSON ?? [:], l = h["screens"] as? [JSON] ?? []
        var i = Info(ready: true, scroll: l.map { $0["scroll"] as? [Int] ?? [0, 0] }, maps: l.map { $0["map"] as? Int ?? 0 }, on: l.map { $0["on"] as? Bool ?? false },
                     count: (h["sprites"] as? JSON)?["count"] as? Int ?? 0, colour: p["colour"] as? Bool ?? true, mode: p["mode"] as? String ?? "")
        i.sprites = s.list("sprites").map { d in
            let n = { (k: String) in d[k] as? Int ?? 0 }, b = { (k: String) in d[k] as? Bool ?? false }
            return Sprite(id: n("number"), x: n("x"), y: n("y"), tile: n("tile"), address: n("address"), palette: n("palette"), flips: (b("flipX") ? "↔" : "") + (b("flipY") ? "↕" : ""), front: b("front"), used: b("used"), visible: b("visible"))
        }
        i.palettes = (h["palettes"] as? [[NSNumber]] ?? []).map { $0.map { rgb($0.uint32Value) } }
        return i
    }

    /// How big each tile or sprite is, with any gap after it.
    private var cell: Int { tab == .sprites ? 9 : 8 }
    private var subtitle: String {
        guard machine.isOn, info.ready else { return "" }
        let i = at.map { (Int($0.x) / cell, Int($0.y) / cell) }
        switch tab {
        case .screens:
            let n = screen - 1
            guard info.maps.indices.contains(n) else { return "" }
            return i.map { "Column \($0.0), row \($0.1), at " + Swan.hex(info.maps[n] + ($0.1 * 32 + $0.0) * 2) } ?? "From " + Swan.hex(info.maps[n])
        case .tiles: return i.map { "Tile \($0.1 * 32 + $0.0)" } ?? info.mode
        case .sprites: return "\(info.count) in use, of 128"
        case .colours: return info.colour ? "Of 4,096" : "Of 16 greys, 8 at a time"
        }
    }

    private var picture: some View {
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                if let i = drawn.image { Image(decorative: i, scale: 1).resizable().interpolation(.none).frame(width: Double(drawn.width) * zoom, height: Double(drawn.height) * zoom) }
                if tab == .screens, showsView, info.scroll.indices.contains(screen - 1) {
                    // What's in sight, which goes round the edges.
                    let p = info.scroll[screen - 1]
                    ForEach([0, -256], id: \.self) { dx in ForEach([0, -256], id: \.self) { dy in
                        Rectangle().strokeBorder(Theme.coral, lineWidth: 2).frame(width: 224 * zoom, height: 144 * zoom).offset(x: Double(p[0] + dx) * zoom, y: Double(p[1] + dy) * zoom)
                    } }
                }
                if tab == .sprites, let n = selected {
                    Rectangle().strokeBorder(.tint, lineWidth: 2).frame(width: 10 * zoom, height: 10 * zoom).offset(x: (Double(n % 16 * 9) - 1) * zoom, y: (Double(n / 16 * 9) - 1) * zoom)
                }
            }
            .frame(width: Double(drawn.width) * zoom, height: Double(drawn.height) * zoom, alignment: .topLeading)
            .background(Color(white: 0.2))
            .contentShape(Rectangle())
            .onContinuousHover { if case .active(let p) = $0 { at = CGPoint(x: p.x / zoom, y: p.y / zoom) } else { at = nil } }
            .onTapGesture { p in
                guard tab == .sprites else { return }
                let n = Int(p.y / zoom) / 9 * 16 + Int(p.x / zoom) / 9
                selected = info.sprites.indices.contains(n) ? n : nil
            }
            .clipped()
            .padding(16)
        }.defaultScrollAnchor(.topLeading)
    }

    private var colours: some View {
        let deep = info.palettes.first?.count ?? 0 > 4
        return VStack(spacing: 5) {
            ForEach(Array(info.palettes.enumerated()), id: \.offset) { n, p in
                HStack(spacing: 4) {
                    Text("\(n)").font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.6)).frame(width: 24, alignment: .trailing)
                    ForEach(Array(p.enumerated()), id: \.offset) { i, c in
                        let me = n * 16 + i
                        RoundedRectangle(cornerRadius: 4).fill(colour(c)).frame(maxWidth: deep ? .infinity : 110, maxHeight: .infinity)
                            .overlay { if me == chosen { RoundedRectangle(cornerRadius: 4).strokeBorder(.white, lineWidth: 2.5) } }
                            .onTapGesture { chosen = me }.accessibilityLabel("Palette \(n), colour \(i)")
                    }
                }
            }
        }.padding(20)
    }

    @ViewBuilder private var side: some View {
        switch tab {
        case .screens:
            Form {
                Section {
                    Picker("Which", selection: $screen) { Text("Screen 1, behind").tag(1); Text("Screen 2, in front").tag(2) }
                    if info.maps.indices.contains(screen - 1) {
                        LabeledContent("Now", value: info.on[screen - 1] ? "on" : "off")
                        LabeledContent("Its map", value: Swan.hex(info.maps[screen - 1]))
                        LabeledContent("Scrolled", value: info.scroll[screen - 1].map(String.init).joined(separator: ", "))
                    }
                    Toggle("Outline what’s in sight", isOn: $showsView)
                }
                Section("Drawn by MacSwan") {
                    ForEach([("Screen 1", 2), ("Screen 2", 4), ("Sprites", 8)], id: \.1) { n, b in
                        Toggle(n, isOn: Binding(get: { machine.hiddenLayers & b == 0 }, set: { _ in machine.hide(layers: machine.hiddenLayers ^ b) }))
                    }
                }
                Section { Text("Each is 32 tiles by 32, and scrolls by itself, round and round. The console shows 28 by 18 of them. Screen 2 can have a window, to be seen only inside or outside.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        case .tiles:
            Form {
                Section {
                    Picker("In palette", selection: $palette) { ForEach(0..<16) { Text("\($0)").tag($0) } }
                    LabeledContent("Kind", value: info.mode)
                }
                Section { Text("Eight dots by eight, out of the console’s RAM: 512 of them, or 1,024 with a Color’s other bank. Two bits to a dot is four colours, and four is sixteen.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        case .sprites:
            VStack(spacing: 0) {
                Table(info.sprites.filter(\.used), selection: $selected) {
                    TableColumn("") { s in Text("\(s.id)") }.width(28)
                    TableColumn("Where") { s in Text("\(s.x), \(s.y)").foregroundStyle(s.visible ? .primary : .secondary) }.width(66)
                    TableColumn("Tile") { s in Text("\(s.tile)") }.width(36)
                    TableColumn("Palette") { s in Text("\(s.palette)") }.width(48)
                    TableColumn("") { s in Text("\(s.front ? "front " : "")\(s.flips)") }.width(56)
                }.monospacedDigit()
                if let n = selected, info.sprites.indices.contains(n) { Divider(); details(info.sprites[n]) }
            }
        case .colours:
            Form {
                Section("Palette \(chosen / 16), colour \(chosen % 16)") {
                    let p = info.palettes.indices.contains(chosen / 16) ? info.palettes[chosen / 16] : [], c = p.indices.contains(chosen % 16) ? p[chosen % 16] : 0
                    RoundedRectangle(cornerRadius: 8).fill(colour(c)).frame(height: 70)
                    if info.colour {
                        LabeledContent("Red, green, blue", value: [16, 8, 0].map { "\(c >> $0 & 15)" }.joined(separator: ", "))
                        LabeledContent("At", value: Swan.hex(0xFE00 + chosen * 2))
                        ColorPicker("Change it", selection: Binding(get: { colour(c) }, set: { change($0) }), supportsOpacity: false)
                    } else {
                        LabeledContent("Shade", value: "\(15 - (c & 15)) of 15")
                    }
                }
                Section { Text(info.colour ? "Sixteen palettes, in the last 512 bytes of RAM. Sprites have the second eight. Colour 0 is see-through, but for the first four palettes of each eight when tiles have only four colours." : "Each palette’s four shades come from a pool of eight, and the pool from the sixteen greys the screen can make. Sprites have the second eight palettes.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        }
    }

    private func details(_ s: Sprite) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let i = one.image {
                Image(decorative: i, scale: 1).resizable().interpolation(.none).aspectRatio(contentMode: .fit).frame(maxWidth: .infinity).frame(height: 96).background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 6))
            }
            ChipRow("Tile, at", "\(s.tile), \(Swan.hex(s.address))")
            ChipRow("Palette", "\(s.palette)\(s.flips.isEmpty ? "" : ", flipped \(s.flips)")")
            ChipRow("Against screen 2", s.front ? "in front" : "behind")
            ChipRow("In use", s.used ? s.visible ? "yes" : "yes, but out of sight" : "no")
        }.padding(12)
    }

    private func change(_ c: Color) {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
        let v = [n.redComponent, n.greenComponent, n.blueComponent].map { Int(($0 * 15).rounded()) }
        machine.debugger.run("poke", ["address": 0xFE00 + chosen * 2, "value": v[0] << 8 | v[1] << 4 | v[2], "size": 2])
    }
    private func copy() {
        guard let i = drawn.image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)])
    }
}

func colour(_ rgb: Int) -> Color { Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255) }
/// One of the core's colours, as red, green and blue.
func rgb(_ v: UInt32) -> Int { Int((v & 0xFF) << 16 | v & 0xFF00 | v >> 16 & 0xFF) }
