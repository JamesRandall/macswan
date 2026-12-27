import SwanKit
import SwiftUI

/// Everything inside: the picture and what changes on its way down, the
/// sound, the copiers and timers, and the banks.
struct ChipsWindow: View {
    enum Tab: String, CaseIterable, Identifiable { case raster = "Raster", sound = "Sound", timers = "Copiers & Timers", everything = "The Rest"; var id: Self { self } }
    @State private var machine = Machine.shared
    @State private var tab: Tab
    init(tab: Tab = .raster) { _tab = State(initialValue: tab) }
    private var d: DebuggerModel { machine.debugger }

    var body: some View {
        let _ = d.hardwareNumber
        Group {
            switch tab {
            case .raster: RasterView(h: d.hardware)
            case .sound: SoundView(h: d.hardware)
            case .timers: TimersView(h: d.hardware)
            case .everything:
                ScrollView { HStack(alignment: .top, spacing: 40) { VStack(alignment: .leading, spacing: 16) { PictureRows(h: d.hardware) }; VStack(alignment: .leading, spacing: 16) { RestRows(h: d.hardware) } }.padding(20) }
            }
        }
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .navigationTitle("Hardware")
        .navigationSubtitle(machine.isOn ? machine.paused ? "Paused" : "Running" : "The console’s off")
        .toolbar { ToolbarItem(placement: .principal) { Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) } }
        .onAppear { d.watchers += 1; d.wantsHardware += 1; d.refresh() }
        .onDisappear { d.watchers -= 1; d.wantsHardware -= 1 }
        .disabled(!machine.isOn)
    }
}

/// Asks for something again and again, while it's looked at.
struct Polling<T: Sendable>: ViewModifier {
    let every: Duration
    let ask: @Sendable (Swan) throws -> T
    let take: (T) -> Void
    func body(content: Content) -> some View {
        content.task(id: Machine.shared.consoles) {
            while !Task.isCancelled {
                if let v = try? await Machine.shared.host?.answer(ask), !Task.isCancelled { take(v) }
                try? await Task.sleep(for: every)
            }
        }
    }
}
extension View {
    func polling<T: Sendable>(_ every: Duration, _ ask: @escaping @Sendable (Swan) throws -> T, _ take: @escaping (T) -> Void) -> some View { modifier(Polling(every: every, ask: ask, take: take)) }
}

private func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
private func names(_ v: Any?) -> String { let l = v as? [String] ?? []; return l.isEmpty ? "none" : l.joined(separator: ", ") }
private func yes(_ v: Any?) -> Bool { v as? Bool ?? false }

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
    var colour: Color { switch self { case .colour: .yellow; case .place: .cyan; case .other: .pink } }
}

/// The last frame, with a dot wherever one of the display's ports was written.
private struct RasterView: View {
    let h: JSON
    struct Write: Identifiable, Sendable { var id: Int, line: Int, dot: Int, x: Int, y: Int, register: Int, name: String, value: Int }
    struct Shot: Sendable { var image: CGImage?, width: Int, lines: Int, writes: [Write], total: Int }
    @State private var shot: Shot?
    @State private var dots = 1.0
    @State private var selection: Int?
    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        if let s = shot, let i = s.image {
                            Image(decorative: i, scale: 1).resizable().interpolation(.none)
                            Canvas { c, size in
                                let (x, y) = (size.width / Double(max(1, s.width)), size.height / Double(s.lines))
                                for w in s.writes where (0..<s.lines).contains(w.y) {
                                    // (Those at the sides are between the lines.)
                                    let r = w.id == selection ? 6.0 : 2.5, px = min(max(0, Double(w.x) * x), size.width) - r
                                    c.fill(Path(ellipseIn: CGRect(x: px, y: (Double(w.y) + 0.5) * y - r, width: r * 2, height: r * 2)), with: .color(WriteKind(w.register).colour))
                                }
                            }.opacity(dots)
                        }
                    }.frame(width: g.size.width, height: g.size.height)
                }.aspectRatio(224 / 144, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
                HStack {
                    ForEach(WriteKind.allCases, id: \.self) { k in Label { Text(k.rawValue) } icon: { Circle().fill(k.colour).frame(width: 9, height: 9) }.font(.caption) }
                    Spacer()
                    Slider(value: $dots, in: 0...1) { Text("Dots") }.frame(width: 150)
                }.padding(10)
            }.frame(minWidth: 460, maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("What was written to the display last frame, and where the picture had got to. The way the console sees it, if it’s turned. (A Color’s palettes are in RAM, so changes to those aren’t here.)").font(.callout)
                    Text("\(shot?.total ?? 0) writes").font(.caption).foregroundStyle(.secondary)
                }.padding(12)
                Table(shot?.writes ?? [], selection: $selection) {
                    TableColumn("Line, dot") { w in Text("\(w.line), \(w.dot)").monospacedDigit() }.width(70)
                    TableColumn("Port") { w in Text(w.name) }.width(130)
                    TableColumn("Value") { w in Text(String(format: "%02Xh", w.value)).monospaced() }.width(48)
                }
            }.frame(minWidth: 280, idealWidth: 310, maxWidth: 380)
        }
        .polling(.milliseconds(200), { s in
            let l = s.object("picture_log", ["max": 3000]), p = s.picture(of: "screen", ["turned": false])
            let w = (l["changes"] as? [JSON] ?? []).enumerated().map { i, w in
                Write(id: i, line: w["line"] as? Int ?? 0, dot: w["dot"] as? Int ?? 0, x: w["x"] as? Int ?? 224, y: w["y"] as? Int ?? -1, register: w["register"] as? Int ?? 0, name: w["name"] as? String ?? "", value: w["value"] as? Int ?? 0)
            }
            return Shot(image: p.flatMap { CGImage.pixels($0.pixels, width: $0.width, height: $0.height) }, width: 224, lines: 144, writes: w, total: l["total"] as? Int ?? w.count)
        }, { shot = $0 })
        .onDisappear { Machine.shared.host?.send { _ = try? $0.command("options", ["logPicture": false]) } }
    }
}

struct PictureRows: View {
    let h: JSON
    var body: some View {
        let p = part(h, "picture"), screens = h["screens"] as? [JSON] ?? [], sprites = part(h, "sprites"), n = Machine.shared.hiddenLayers
        ChipGroup("The Picture") {
            ChipRow("Display", yes(p["on"]) ? "on" : "off")
            ChipRow("Colours", words(p["mode"]))
            ChipRow("Turned", ["right": "to the right", "left": "to the left", "over": "upside down"][p["turn"] as? String ?? ""] ?? "no")
            ChipRow("Line, dot", "\(p["line"] ?? 0) of \(p["lines"] ?? 0), \(p["dot"] ?? 0)")
            ChipRow("Compared with line", "\(p["lineCompare"] ?? 0)")
            ChipRow("Frame", "\(p["frame"] ?? 0)")
            ChipRow("Frames a second", (p["refresh"] as? Double ?? 0).formatted(.number.precision(.fractionLength(2))))
            ChipRow("Tiles at", hex(p["tiles"]))
            ChipRow("Icons", names(p["icons"]))
            if let g = p["shades"] as? [Int] {
                HStack(spacing: 2) { ForEach(Array(g.enumerated()), id: \.offset) { i, v in RoundedRectangle(cornerRadius: 2).fill(Color(white: Double(15 - v) / 15)).frame(height: 16).help("Shade \(i): \(v) of 15") } }
            }
            HStack { Text("Behind it all").foregroundStyle(.secondary); Spacer(); RoundedRectangle(cornerRadius: 2).fill(shade(p["background"])).frame(width: 40, height: 14) }.font(.callout)
        }
        ChipGroup("Its Layers") {
            ForEach(Array(screens.enumerated()), id: \.offset) { i, s in
                let at = s["scroll"] as? [Int] ?? [0, 0]
                layer("Screen \(i + 1)", 2 << i, n, yes(s["on"]) ? "at \(hex(s["map"])), scrolled \(at[0]), \(at[1])" : "off")
                if let w = s["window"] as? JSON, yes(w["on"]) { ChipRow("Its window", (yes(w["outside"]) ? "outside " : "inside ") + box(w)) }
            }
            layer("Sprites", 8, n, yes(sprites["on"]) ? "\(sprites["count"] ?? 0) from \(sprites["first"] ?? 0), at \(hex(sprites["table"]))" : "off")
            if let w = sprites["window"] as? JSON, yes(w["on"]) { ChipRow("Their window", box(w)) }
        }
    }
    private func layer(_ name: String, _ bit: Int, _ hidden: Int, _ what: String) -> some View {
        HStack {
            Toggle(name, isOn: Binding(get: { hidden & bit == 0 }, set: { _ in Machine.shared.hide(layers: hidden ^ bit) })).toggleStyle(.checkbox).help("Whether MacSwan draws it")
            Spacer()
            Text(what).monospacedDigit().foregroundStyle(.secondary)
        }.font(.callout)
    }
    private func box(_ w: JSON) -> String {
        let x = w["x"] as? [Int] ?? [0, 0], y = w["y"] as? [Int] ?? [0, 0]
        return "\(x[0]), \(y[0]) to \(x[1]), \(y[1])"
    }
}
private func hex(_ v: Any?) -> String { Swan.hex(v) }
private func words(_ v: Any?) -> String { v as? String ?? "" }
/// One of the core's colours.
private func shade(_ v: Any?) -> Color { colour(rgb(u32(v))) }

struct InterruptRows: View {
    let h: JSON
    var body: some View {
        let i = part(h, "interrupts")
        ChipGroup("Interrupts") {
            ChipRow("The processor", yes(i["halted"]) ? "halted, until there’s one" : yes(i["off"]) ? "isn’t taking any" : "takes them")
            ForEach(Array((i["sources"] as? [JSON] ?? []).enumerated()), id: \.offset) { _, s in
                let name = words(s["name"])
                ChipRow(["vblank": "End of the picture", "line": "Line compared", "vblank timer": "Frame timer", "hblank timer": "Line timer", "key": "A button", "serial send": "Serial, sent", "serial receive": "Serial, received"][name] ?? name.capitalized, yes(s["enabled"]) ? "on, at \(hex(s["handler"]))\(yes(s["pending"]) ? ", waiting" : "")" : "off")
            }
        }
    }
}

private struct RestRows: View {
    let h: JSON
    var body: some View {
        let s = part(h, "serial"), m = part(h, "memory"), rom = m["fileBanks"] as? [Int] ?? []
        ChipGroup("Memory") {
            ChipRow("Console", words(h["consoleName"]))
            ChipRow("RAM", "\((m["ram"] as? Int ?? 0) / 1024) KB")
            ChipRow("Boot ROM", yes(m["boot"]) ? "still there" : "out of the way")
            ChipRow("The cartridge’s bus", (yes(m["wide"]) ? "16 bits" : "8 bits") + (yes(m["slow"]) ? ", slowly" : ""))
        }
        ChipGroup("The Cartridge") {
            ChipRow("Mapper", words(m["mapper"]))
            ChipRow("10000h, its RAM", "bank \(m["ramBank"] ?? 0)")
            ForEach(Array(rom.enumerated()), id: \.offset) { i, b in ChipRow(["20000h", "30000h", "40000h on"][min(i, 2)], "bank \(b) of its ROM") }
            ChipRow("Saves in", words(m["save"]).isEmpty ? "nothing" : words(m["save"]))
            if let c = m["clock"] as? [Int], c.count == 7 { ChipRow("Clock", String(format: "20%02X-%02X-%02X %02X:%02X:%02X", c[0], c[1], c[2], c[4] & 0x7F, c[5], c[6])) }
        }
        ChipGroup("Buttons") { ChipRow("Held", names(part(h, "pad")["buttons"])) }
        ChipGroup("Serial Port") {
            ChipRow("Speed", yes(s["on"]) ? "\(s["baud"] ?? 0) baud" : "off")
            ChipRow("Sent", "\(s["sent"] ?? 0) bytes")
        }
        InterruptRows(h: h)
    }
}

private struct TimersView: View {
    let h: JSON
    var body: some View {
        let l = h["timers"] as? [JSON] ?? [], d = h["dma"] as? [JSON] ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Timers").font(.headline)
                Text("Two that count down: one at every line of the picture, and one at every frame. Each has an interrupt.").font(.callout).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 9) {
                    GridRow { ForEach(["Timer", "Now", "From", "Again", "Rate"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                    Divider()
                    ForEach(Array(l.enumerated()), id: \.offset) { _, t in
                        let on = yes(t["on"]), hz = t["hz"] as? Double ?? 0
                        GridRow {
                            Text(words(t["name"])).bold()
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3).fill(.quaternary).frame(width: 128, height: 14)
                                RoundedRectangle(cornerRadius: 3).fill(on ? Theme.sky : .secondary).frame(width: 128 * min(1, Double(t["count"] as? Int ?? 0) / Double(max(1, t["reload"] as? Int ?? 0))), height: 14)
                            }.frame(width: 128, alignment: .leading).clipped()
                            Text("\(t["reload"] as? Int ?? 0)")
                            Text(!on ? "off" : yes(t["repeats"]) ? "yes" : "once")
                            Text(on ? "\(hz.formatted(.number.precision(.fractionLength(2)))) Hz" : "")
                        }.font(.callout).monospacedDigit().foregroundStyle(on ? .primary : .secondary)
                    }
                }
                Text("Copiers").font(.headline).padding(.top, 16)
                Text("On a Color or a SwanCrystal: one that copies to RAM while the processor waits, and one that feeds sound a byte at a time.").font(.callout).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 9) {
                    GridRow { ForEach(["Copier", "Now", "From", "To", "Bytes left", "Way", "Rate"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                    Divider()
                    ForEach(Array(d.enumerated()), id: \.offset) { i, c in
                        let on = yes(c["on"])
                        GridRow {
                            Text(i == 0 ? "General" : "Sound").bold()
                            Text(!yes(c["available"]) ? "not on this one" : on ? yes(c["repeats"]) ? "on, over and over" : "on" : "off")
                            Text(hex(c["from"])).monospaced()
                            Text(i == 1 ? u32(c["to"]) == Swan.ports + 0x69 ? "Hyper Voice" : "Channel 2" : hex(c["to"])).monospaced()
                            Text("\(c["count"] as? Int ?? 0)")
                            Text(yes(c["down"]) ? "down" : "up")
                            Text(i == 1 && on ? "\(c["hz"] as? Int ?? 0) Hz" : "")
                        }.font(.callout).monospacedDigit().foregroundStyle(on ? .primary : .secondary)
                    }
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The four channels and Hyper Voice, to look at and to silence.
struct VoicesView: View {
    let h: JSON
    var compact = false
    var body: some View {
        let l = part(h, "sound")["voices"] as? [JSON] ?? []
        Text(compact ? "Click a channel to silence it." : "Four that play a wave of 32 steps, out of RAM. The second can play samples instead, the third can slide, and the fourth can hiss. Hyper Voice is a Color’s, for headphones. Click one to silence it.").font(.caption).foregroundStyle(.secondary)
        HStack(spacing: compact ? 6 : 18) {
            ForEach(Array(l.enumerated()), id: \.offset) { n, v in
                let muted = yes(v["muted"]), kind = v["kind"] as? String ?? "", name = v["name"] as? String ?? ""
                let level = Double(v["level"] as? Int ?? 0) / 1023
                Button { Machine.shared.mute(voices: l.enumerated().reduce(0) { $0 | (yes($1.element["muted"]) ? 1 << $1.offset : 0) } ^ 1 << n) } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                            RoundedRectangle(cornerRadius: 4).fill(muted ? Color.gray : kind == "noise" ? Theme.reed : ["voice", "samples"].contains(kind) ? Theme.coral : Theme.sky).frame(height: (compact ? 40 : 120) * min(1, max(0, level)))
                        }.frame(height: compact ? 40 : 120)
                        Text(compact ? n == 4 ? "HV" : "\(n + 1)" : name).font(.caption.bold()).lineLimit(1).strikethrough(muted).foregroundStyle(muted ? .red : .primary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(name).accessibilityLabel("\(name)\(muted ? ", silenced" : "")")
            }
        }
    }
}

/// A channel's wave: thirty-two steps, of sixteen heights.
private struct Wave: View {
    let steps: [Int], place: Int?, on: Bool
    var body: some View {
        HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, v in
                RoundedRectangle(cornerRadius: 1).fill(!on ? Color.secondary.opacity(0.4) : i == place ? Theme.coral : Theme.sky).frame(width: 5, height: 3 + Double(v) * 2.6)
            }
        }.frame(height: 44, alignment: .bottom)
    }
}

private struct SoundView: View {
    let h: JSON
    var body: some View {
        let s = part(h, "sound"), all = s["voices"] as? [JSON] ?? [], slide = part(s, "slide")
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VoicesView(h: h)
                Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 9) {
                    GridRow { ForEach(["Channel", "Now", "Its wave", "Pitch", "", "Left, right"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                    Divider()
                    ForEach(Array(all.enumerated()), id: \.offset) { _, v in
                        let kind = words(v["kind"]), on = yes(v["on"]), side = v["volume"] as? [Int] ?? [0, 0], hz = v["hz"] as? Double ?? 0
                        GridRow {
                            Text(words(v["name"]))
                            Text(!on ? "off" : ["wave": "its wave", "voice": "samples", "slide": "its wave, sliding", "noise": "noise", "samples": "samples"][kind] ?? kind)
                            Wave(steps: v["wave"] as? [Int] ?? [], place: v["place"] as? Int, on: on && kind != "noise" && kind != "voice")
                            Text((v["pitch"] as? Int).map(String.init) ?? "")
                            Text(on ? "\(Int(hz)) Hz" : "")
                            Text("\(side[0]), \(side[1])")
                        }.font(.callout).monospacedDigit()
                    }
                }
                VStack(spacing: 5) {
                    ChipRow("The waves are at", hex(s["table"]))
                    ChipRow("The third’s slide", (slide["step"] as? Int ?? 0) == 0 ? "none" : "\(slide["step"] ?? 0), every \((slide["time"] as? Int ?? 0) + 1) ticks")
                    ChipRow("Heard in", yes(s["headphones"]) ? yes(s["phones"]) ? "headphones" : "headphones, but the game has them off" : yes(s["speaker"]) ? "its speaker" : "its speaker, but the game has it off")
                }.frame(maxWidth: 420)
            }.padding(20)
        }
    }
}
