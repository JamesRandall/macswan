import SwanKit
import SwiftUI

struct DebuggerWindow: View {
    @State private var machine = Machine.shared
    @State private var tab = Lower.memory
    enum Lower: String, CaseIterable, Identifiable { case memory = "Memory", log = "Log", trace = "Trace", profile = "Profile"; var id: Self { self } }
    private var d: DebuggerModel { machine.debugger }

    var body: some View {
        HSplitView {
            VSplitView {
                DisassemblyView(d: d).frame(minHeight: 200, maxHeight: .infinity)
                VStack(spacing: 0) {
                    Picker("Show", selection: $tab) { ForEach(Lower.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(8)
                    switch tab {
                    case .memory: MemoryView(d: d)
                    case .log: LogView(d: d)
                    case .trace: TraceView(d: d)
                    case .profile: ProfileView(d: d)
                    }
                }
                .frame(minHeight: 160, idealHeight: 260, maxHeight: .infinity)
            }
            .frame(minWidth: 520, maxWidth: .infinity)
            SidePanel(d: d).frame(minWidth: 300, idealWidth: 330, maxWidth: 460)
        }
        .frame(minWidth: 860, minHeight: 560)
        .navigationTitle("Debugger")
        .navigationSubtitle(machine.isOn ? machine.stopReason ?? (machine.paused ? "Paused" : "Running") : "The console’s off")
        .toolbar { toolbar }
        .alert("Debugger", isPresented: Binding(get: { d.error != nil }, set: { if !$0 { d.error = nil } })) { Button("OK") {} } message: { Text(d.error ?? "") }
        .onAppear { d.watchers += 1; d.refresh(follow: true) }
        .onDisappear { d.watchers -= 1 }
        .onChange(of: machine.isOn) { d.refresh(follow: true) }
        .disabled(!machine.isOn)
    }

    private static func f(_ n: Int) -> KeyEquivalent { KeyEquivalent(Character(UnicodeScalar(NSF1FunctionKey + n - 1)!)) }
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { d.shiftF5() } label: { Label("Reverse", systemImage: "backward.end.fill") }.keyboardShortcut(Self.f(5), modifiers: .shift).help("Run backwards to the last breakpoint (⇧F5)")
            Button { d.f7(back: true) } label: { Label("Step Back", systemImage: "arrow.uturn.backward") }.keyboardShortcut(Self.f(7), modifiers: .shift).help("Back one instruction (⇧F7)")
        }
        ToolbarItem {
            Button { machine.togglePause() } label: { Label(machine.paused ? "Continue" : "Pause", systemImage: machine.paused ? "play.fill" : "pause.fill") }
                .help(machine.paused ? "Continue" : "Pause")
        }
        ToolbarItemGroup {
            Button { d.step("over") } label: { Label("Step Over", systemImage: "arrow.turn.up.right") }.keyboardShortcut(Self.f(6), modifiers: []).help("Step over calls (F6)")
            Button { d.f7(back: false) } label: { Label("Step Into", systemImage: "arrow.down.to.line") }.keyboardShortcut(Self.f(7), modifiers: []).help("One instruction (F7)")
            Button { d.step("out") } label: { Label("Step Out", systemImage: "arrow.up.to.line") }.keyboardShortcut(Self.f(8), modifiers: []).help("Run until this routine returns (F8)")
            Button { d.step("frame") } label: { Label("Next Frame", systemImage: "forward.frame") }.keyboardShortcut(Self.f(9), modifiers: []).help("Run to the next frame (F9)")
            Menu {
                Button("Next Source Line") { d.step("line_over") }
                Button("Into Source Line") { d.step("line") }
                Divider()
                Button("Next Scanline") { d.step("scanline") }
                Button("Next Interrupt") { d.step("interrupt") }
            } label: { Label("More Steps", systemImage: "ellipsis") }.help("Other ways to step")
        }
        ToolbarItem { Button { d.show(d.pc) } label: { Label("Show PC", systemImage: "scope") }.help("Show where it is") }
        ToolbarItem {
            Menu {
                Button("Load Symbols…") { d.loadSymbols() }
                Button("Forget Symbols") { d.run("clear_symbols") }.disabled(d.symbolCount == 0)
                Text(d.symbolCount == 0 ? "None loaded" : "\(d.symbolCount) loaded")
            } label: { Label("Symbols", systemImage: "tag") }
        }
        ToolbarItem { Button { Windows.open(.chips) } label: { Label("Hardware", systemImage: "cpu") }.help("The picture, the sound, and everything else inside") }
        ToolbarItem { Button { Windows.open(.video) } label: { Label("Pictures in Memory", systemImage: "square.grid.3x3.square") }.help("The screens, tiles, sprites and colours") }
    }
}

/// Scroll wheels, where a view only draws what's in sight.
struct ScrollCatcher: NSViewRepresentable {
    let rowHeight: CGFloat
    let action: (Int) -> Void
    final class Catcher: NSView {
        var action: ((Int) -> Void)?
        var rowHeight: CGFloat = 18
        private var monitor: Any?
        private var left: CGFloat = 0
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                guard let self, e.window === window, bounds.contains(convert(e.locationInWindow, from: nil)) else { return e }
                left -= e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / rowHeight : e.scrollingDeltaY * 3
                let n = Int(left.rounded(.towardZero))
                if n != 0 { left -= CGFloat(n); action?(n) }
                return nil
            }
        }
    }
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.action = action; v.rowHeight = rowHeight }
}

/// "Go to": an address, symbol or expression.
private struct GoField: View {
    let d: DebuggerModel, prompt: String, go: (UInt32) -> Void
    @State private var text = ""
    var body: some View {
        TextField("Go to", text: $text, prompt: Text(prompt)).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced)).labelsHidden()
            .onSubmit { if !text.isEmpty { d.go(text, then: go) } }
    }
}

// MARK: - Disassembly

private struct DisassemblyView: View {
    let d: DebuggerModel
    @State private var selected: UInt32?
    @State private var patching: DebuggerModel.Line?
    @State private var patch = ""
    @FocusState private var focused: Bool
    private let row = 19.0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GoField(d: d, prompt: "Go to an address, symbol or expression: 0400h, main, F000:0123, ds*16+si") { d.look(at: $0); selected = $0 }
            }.padding(8)
            Divider()
            GeometryReader { g in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(d.lines) { l in
                        if let f = l.file, let n = l.line {
                            HStack(spacing: 6) {
                                Text("\((f as NSString).lastPathComponent):\(n)").foregroundStyle(.tertiary)
                                Text((d.source(f, n) ?? "").replacingOccurrences(of: "\t", with: "    ")).foregroundStyle(.green)
                            }
                            .font(.system(size: 11, design: .monospaced)).lineLimit(1).padding(.leading, 34).frame(height: row)
                        }
                        if let s = l.symbol { Text(s + ":").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(.purple).padding(.leading, 34).frame(height: row).lineLimit(1) }
                        line(l)
                    }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
                .background(ScrollCatcher(rowHeight: row) { d.scroll($0) })
                .onChange(of: g.size.height, initial: true) { d.rows = max(4, Int(g.size.height / row)) }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .onAppear { focused = true }
            .onMoveCommand { m in
                if m == .up || m == .down {
                    guard let i = d.lines.firstIndex(where: { $0.address == selected ?? d.pc }) else { selected = d.lines.first?.address; return }
                    let to = i + (m == .up ? -1 : 1)
                    if d.lines.indices.contains(to), to < d.rows - 2 { selected = d.lines[to].address } else { d.scroll(m == .up ? -1 : 1) }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .alert("Change the instruction at \(hexa(patching?.address ?? 0))", isPresented: Binding(get: { patching != nil }, set: { if !$0 { patching = nil } })) {
            TextField("Assembly", text: $patch)
            Button("Change") { if let p = patching { d.patch(p.address, patch) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It’s changed in memory only. The next one may have to change too, if this is longer.") }
    }

    private func line(_ l: DebuggerModel.Line) -> some View {
        HStack(spacing: 10) {
            Button { d.toggleBreakpoint(l) } label: {
                ZStack {
                    // How much time was spent here, when profiling.
                    Rectangle().fill(l.cycles > 0 ? Color.orange.opacity(0.12 + 0.55 * log(Double(l.cycles + 1)) / log(Double(d.hottest + 2))) : Color.primary.opacity(0.04))
                    if l.breakpoint != nil { Circle().fill(l.breakpointEnabled ? Color.red : Color.red.opacity(0.35)).padding(4) }
                    if l.current { Image(systemName: "arrowtriangle.right.fill").font(.system(size: 10)).foregroundStyle(l.breakpoint == nil ? Color.accentColor : .white) }
                }
                .frame(width: 24, height: row).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l.breakpoint == nil ? "Add breakpoint" : "Remove breakpoint")
            Text(hexa(l.address)).foregroundStyle(.secondary)
            Text(l.hex).foregroundStyle(.tertiary).frame(width: 140, alignment: .leading)
            Text(l.text).fontWeight(l.current ? .bold : .regular).foregroundStyle(colour(l.text))
            if let n = l.note { Text("; \(n)").foregroundStyle(.teal) }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, design: .monospaced)).lineLimit(1)
        .frame(height: row)
        .background(l.current ? Color.accentColor.opacity(0.2) : selected == l.address ? Color.primary.opacity(0.1) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { patch = l.text; patching = l }
        .simultaneousGesture(TapGesture().onEnded { selected = l.address; focused = true })
        .contextMenu {
            Button("Run to Here") { d.step("to", ["address": l.address]) }
            Button(l.breakpoint == nil ? "Add Breakpoint" : "Remove Breakpoint") { d.toggleBreakpoint(l) }
            Button("Continue from Here") { d.setRegister("pc", "\(l.address)") }
            Divider()
            if let t = l.target { Button("Go to \(hexa(t))") { d.look(at: t); selected = t } }
            Button("Show in Memory") { d.space = "cpu"; d.memoryTop = l.address & ~15 }
            Button("Change Instruction…") { patch = l.text; patching = l }
            Button("Replace with nop") { d.patch(l.address, Array(repeating: "nop", count: max(1, l.hex.split(separator: " ").count)).joined(separator: "\n")) }
            Divider()
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("\(hexa(l.address))  \(l.hex)  \(l.text)", forType: .string) }
        }
    }

    private func colour(_ s: String) -> Color {
        if s.hasPrefix("nop") { return .secondary }
        let w = String(s.prefix { $0.isLetter })
        if ["call", "ret", "retf", "iret", "loop", "loopz", "loopnz"].contains(w) || w.hasPrefix("j") { return .blue }
        if ["int", "into", "cli", "sti", "hlt"].contains(w) { return .red }
        return .primary
    }
}

// MARK: - Memory

private struct MemoryView: View {
    let d: DebuggerModel
    @State private var selected: Int?
    @State private var typed = ""
    @FocusState private var focused: Bool
    private let row = 18.0, cell = 22.0
    private func move(_ n: Int) { d.memoryTop = UInt32(min(max(0, Int(d.memoryTop) + n), max(0, d.memorySize - 1) & ~15)) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GoField(d: d, prompt: "Go to an address or expression") { d.memoryTop = $0 & ~15; selected = Int($0 & 15) }
                Picker("Memory", selection: Binding(get: { d.space }, set: { d.space = $0; selected = nil })) { ForEach(d.spaces, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize().help("Which memory")
                Menu("Jump") {
                    ForEach([("Interrupts’ handlers", "0"), ("Where the program is", "pc"), ("The stack", "ss*16+sp"), ("What ds:si points at", "ds*16+si"), ("Screen 1", "(b[SCR_BASE] & 15) * 0800h"), ("Screen 2", "(b[SCR_BASE] >> 4) * 0800h"), ("Sprites", "b[SPR_BASE] * 0200h"),
                             ("Tiles", "2000h"), ("The waves", "b[SOUND_WAVE_BASE] * 64"), ("A Color’s palettes", "0FE00h"), ("The cartridge’s RAM", "10000h"), ("The cartridge’s header", "0FFFF0h")], id: \.1) { n, a in
                        Button(n) { d.go(a) { d.space = "cpu"; d.memoryTop = $0 & ~15 } }
                    }
                }.fixedSize()
                if let i = selected {
                    if ["cpu", "ram", "ports"].contains(d.space) { Button("Watch") { d.run("add_breakpoint", ["kind": "write", "address": d.memoryTop &+ UInt32(i) &+ (d.space == "ports" ? Swan.ports : 0), "length": 1]) }.help("Stop when this byte’s written") }
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
            GeometryReader { g in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<(d.memory.count + 15) / 16, id: \.self) { r in
                        HStack(spacing: 0) {
                            Text(hexa(d.memoryTop &+ UInt32(r * 16))).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
                            ForEach(0..<16, id: \.self) { c in
                                let i = r * 16 + c, b = i < d.memory.count ? d.memory[i] : 0
                                Text(i >= d.memory.count ? "" : selected == i && !typed.isEmpty ? typed + "_" : String(format: "%02X", b))
                                    .foregroundStyle(d.memoryChanged.contains(i) ? Color.red : b == 0 ? Color.secondary.opacity(0.6) : .primary)
                                    .frame(width: cell, height: row)
                                    .background(selected == i ? Color.accentColor.opacity(0.35) : .clear)
                                    .contentShape(Rectangle())
                                    
                                    .onTapGesture { guard i < d.memory.count else { return }; selected = i; typed = ""; focused = true }
                                    .padding(.trailing, c % 4 == 3 ? 6 : 0)
                            }
                            Text(String(d.memory[(r * 16)..<min(r * 16 + 16, d.memory.count)].map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "·" })).foregroundStyle(.secondary).padding(.leading, 6)
                        }
                        .frame(height: row)
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.leading, 10)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
                .background(ScrollCatcher(rowHeight: row) { move($0 * 16); selected = nil })
                .onChange(of: g.size.height, initial: true) { d.memoryRows = max(1, Int(g.size.height / row)) }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .onKeyPress(characters: .init(charactersIn: "0123456789abcdefABCDEF")) { k in
                guard let i = selected else { return .ignored }
                typed += k.characters.uppercased()
                if typed.count == 2, let v = UInt8(typed, radix: 16) {
                    d.write(d.memoryTop &+ UInt32(i), v)
                    typed = ""
                    if i + 1 < d.memory.count { selected = i + 1 }
                }
                return .handled
            }
            .onMoveCommand { m in
                guard let i = selected else { return }
                typed = ""
                let to = i + (m == .left ? -1 : m == .right ? 1 : m == .up ? -16 : 16)
                if d.memory.indices.contains(to) { selected = to } else { move(to < 0 ? -16 : 16) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

// MARK: - Logs, trace and profile

private struct LogView: View {
    let d: DebuggerModel
    var body: some View {
        List(d.log) { l in
            HStack(alignment: .firstTextBaseline) {
                Text(l.seconds.formatted(.number.precision(.fractionLength(4)))).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                Text(l.text).textSelection(.enabled)
            }.font(.system(size: 12, design: .monospaced))
        }
        .defaultScrollAnchor(.bottom)
        .overlay { if d.log.isEmpty { ContentUnavailableView("Nothing logged", systemImage: "text.alignleft", description: Text("Give a breakpoint a message, and it’s written here instead of stopping.")) } }
        .overlay(alignment: .bottomTrailing) { if !d.log.isEmpty { Button("Clear") { d.clearLogs() }.padding(10) } }
    }
}

private struct TraceView: View {
    let d: DebuggerModel
    var body: some View {
        VStack(spacing: 0) {
            Toggle("Record every instruction", isOn: Binding(get: { d.tracing }, set: { d.run("trace", ["on": $0]) })).padding(.bottom, 6)
            List(d.trace) { t in
                HStack {
                    Text(hexa(t.address)).foregroundStyle(.secondary)
                    Text(t.text).frame(width: 190, alignment: .leading)
                    Text(t.registers).foregroundStyle(.teal)
                    Text(t.place).foregroundStyle(.secondary)
                }.font(.system(size: 12, design: .monospaced)).lineLimit(1)
                    .onTapGesture(count: 2) { d.show(t.address) }
            }.defaultScrollAnchor(.bottom)
        }
        .onAppear { d.wantsTrace = true; d.refresh() }
        .onDisappear { d.wantsTrace = false }
    }
}

private struct ProfileView: View {
    let d: DebuggerModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("Count where the time goes", isOn: Binding(get: { d.profiling }, set: { d.run("profile", ["on": $0]) }))
                Button("Start Again") { d.run("profile", ["clear": true]) }
            }.padding(.bottom, 6)
            List(d.profile) { p in
                HStack {
                    Text("\(p.percent.formatted(.number.precision(.fractionLength(1))))%").monospacedDigit().frame(width: 54, alignment: .trailing)
                    GeometryReader { g in RoundedRectangle(cornerRadius: 2).fill(.orange.gradient).frame(width: max(1, g.size.width * p.percent / 100)) }.frame(width: 150, height: 9)
                    Text(p.name).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                }.onTapGesture(count: 2) { d.show(p.address) }
            }
        }
        .onAppear { d.wantsProfile = true; d.refresh() }
        .onDisappear { d.wantsProfile = false }
    }
}

// MARK: - The side

private struct SidePanel: View {
    enum Tab: String, CaseIterable, Identifiable { case registers = "CPU", breakpoints = "Breaks", stack = "Stack", hardware = "Hardware"; var id: Self { self } }
    let d: DebuggerModel
    @State private var tab = Tab.registers
    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(8)
            Divider()
            switch tab {
            case .registers: RegistersView(d: d)
            case .breakpoints: BreakpointsView(d: d)
            case .stack: StackView(d: d)
            case .hardware: ChipsView(d: d)
            }
        }
    }
}

private struct RegisterGrid: View {
    let d: DebuggerModel, title: String, registers: [DebuggerModel.Register]
    @State private var editing: String?
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 2) {
                ForEach(registers) { r in
                    HStack(spacing: 6) {
                        Text(r.name).foregroundStyle(.secondary).frame(width: 38, alignment: .leading)
                        Text(String(format: "%0\(r.bits / 4)X", r.value)).foregroundStyle(r.changed ? Color.red : .primary)
                    }
                    .font(.system(size: 12, design: .monospaced)).lineLimit(1)
                    .help(r.bits == 16 ? "\(r.value), or \(Int16(truncatingIfNeeded: r.value))" : "\(r.value), or \(Int8(truncatingIfNeeded: r.value))")
                    .onTapGesture(count: 2) { text = String(format: "0x%0\(r.bits / 4)X", r.value); editing = r.name }
                    .contextMenu {
                        Button("Show in Memory") { d.pointed(r.name) { d.space = "cpu"; d.memoryTop = $0 & ~15 } }
                        Button("Show in Disassembly") { d.pointed(r.name) { d.look(at: $0) } }
                        Button("Change…") { text = String(format: "0x%0\(r.bits / 4)X", r.value); editing = r.name }
                    }
                }
            }
        }
        .alert("Change \(editing ?? "")", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Value", text: $text)
            Button("Change") { if let e = editing { d.setRegister(e, text) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct RegistersView: View {
    let d: DebuggerModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RegisterGrid(d: d, title: "V30MZ", registers: d.main)
                HStack(spacing: 3) {
                    Text("Flags").foregroundStyle(.secondary)
                    Spacer()
                    ForEach(Array("ODITSZAPC".enumerated()), id: \.offset) { i, f in
                        let on = d.flags.count == 9 && Array(d.flags)[i].isUppercase
                        Button { if let v = d.main.first(where: { $0.name == "PSW" })?.value { d.setRegister("psw", "\(v ^ [0x800, 0x400, 0x200, 0x100, 0x80, 0x40, 0x10, 4, 1][i])") } } label: {
                            Text(String(f)).font(.system(size: 11, weight: .bold, design: .monospaced)).frame(width: 24, height: 20)
                                .background(on ? Color.accentColor : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(on ? .white : .secondary)
                        }.buttonStyle(.plain).help(["Overflow", "Down", "Interrupts on", "Trap", "Sign", "Zero", "Half carry", "Parity", "Carry"][i])
                    }
                }
                if d.halted { Label("Halted, until there’s an interrupt", systemImage: "moon.zzz").font(.callout).foregroundStyle(.secondary) }
            }.padding(12)
        }
    }
}

private struct StackView: View {
    let d: DebuggerModel
    var body: some View {
        List(d.stack) { f in
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name ?? Swan.hex(f.pc)).font(.system(size: 12, weight: f.id == 0 ? .bold : .regular, design: .monospaced))
                Text([hexa(f.pc), f.file.map { "\(($0 as NSString).lastPathComponent):\(f.line ?? 0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture { d.show(f.pc) }
        }
    }
}

private struct BreakpointsView: View {
    let d: DebuggerModel
    @State private var editing: DebuggerModel.Breakpoint?
    @State private var adding = false
    var body: some View {
        VStack(spacing: 0) {
            List(d.breakpoints) { b in
                HStack(alignment: .top) {
                    Toggle("On", isOn: Binding(get: { b.enabled }, set: { d.run("update_breakpoint", ["id": b.id, "enabled": $0]) })).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.place).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(2)
                        Text(details(b)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text("\(b.hits)").font(.caption.monospacedDigit()).padding(.horizontal, 6).background(.quaternary, in: Capsule()).help("Times it’s been met")
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { editing = b }
                .contextMenu {
                    Button("Edit…") { editing = b }
                    if b.kind == "execute" { Button("Show") { d.show(b.address) } }
                    Button("Delete", role: .destructive) { d.run("delete_breakpoint", ["id": b.id]) }
                }
            }
            .overlay { if d.breakpoints.isEmpty { ContentUnavailableView("No breakpoints", systemImage: "circle.fill", description: Text("Click beside an instruction, or add one for memory, an interrupt, a line of the picture, or anything going wrong.")) } }
            Divider()
            HStack {
                Button("Add…") { adding = true }
                Spacer()
                Button("Delete All") { d.run("delete_breakpoint", ["all": true]) }.disabled(d.breakpoints.isEmpty)
            }.padding(8)
        }
        .sheet(isPresented: $adding) { BreakpointSheet(d: d) }
        .sheet(item: $editing) { BreakpointSheet(d: d, editing: $0) }
    }
    private func details(_ b: DebuggerModel.Breakpoint) -> String {
        var s = [["execute": "When run", "read": "When read", "write": "When written", "access": "When used", "interrupt": "Interrupt", "crash": "Gone wrong", "scanline": "Line"][b.kind] ?? b.kind]
        if !b.condition.isEmpty { s.append("if \(b.condition)") }
        if !b.log.isEmpty { s.append("logs “\(b.log)”") }
        if b.ignore > 0 { s.append("skips \(b.ignore)") }
        return s.joined(separator: " · ")
    }
}

private struct BreakpointSheet: View {
    let d: DebuggerModel
    var editing: DebuggerModel.Breakpoint?
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "execute"
    @State private var address = ""
    @State private var length = "1"
    @State private var source = "any"
    @State private var condition = ""
    @State private var log = ""
    @State private var ignore = 0

    var body: some View {
        VStack(alignment: .leading) {
            Form {
                if editing == nil {
                    Picker("Stop when", selection: $kind) {
                        Text("An instruction runs").tag("execute")
                        Text("Memory’s written").tag("write")
                        Text("Memory’s read").tag("read")
                        Text("Memory’s read or written").tag("access")
                        Text("There’s an interrupt").tag("interrupt")
                        Text("The program goes wrong: stuck, or lost").tag("crash")
                        Text("The picture gets to a line").tag("scanline")
                    }
                    switch kind {
                    case "interrupt": Picker("Which", selection: $source) { Text("Any").tag("any"); Text("The end of the picture").tag("vblank"); Text("The line in LINE_CMP").tag("line"); Text("The line timer").tag("hblank_timer"); Text("The frame timer").tag("vblank_timer"); Text("A button").tag("key"); Text("The cartridge").tag("cartridge"); Text("Serial, sent").tag("serial_send"); Text("Serial, received").tag("serial_receive") }
                    case "crash": EmptyView()
                    case "scanline": TextField("Line", text: $address, prompt: Text("0 to 158, from the top of the frame"))
                    default: TextField("Address", text: $address, prompt: Text("An address, symbol or expression; or a port’s name"))
                    }
                    if ["read", "write", "access"].contains(kind) { TextField("Bytes", text: $length) }
                }
                TextField("Only if", text: $condition, prompt: Text("ax == 3 && b[0480h] > 5"))
                TextField("Log instead of stopping", text: $log, prompt: Text("score is {w[score]}"))
                Stepper("Skip the first \(ignore)", value: $ignore, in: 0...100_000)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add" : "Change") { done() }.keyboardShortcut(.defaultAction)
                    .disabled(editing == nil && !["interrupt", "crash"].contains(kind) && address.isEmpty)
            }
        }
        .formStyle(.grouped).frame(width: 440).padding(.bottom, 14).padding(.trailing, 14)
        .onAppear { if let e = editing { (condition, log, ignore) = (e.condition, e.log, e.ignore) } }
    }
    private func done() {
        var a: JSON = ["condition": condition, "log": log, "ignore": ignore]
        if let e = editing { a["id"] = e.id; d.run("update_breakpoint", a) } else {
            a["kind"] = kind
            if kind == "interrupt" { a["source"] = source } else if kind != "crash", !address.isEmpty { a["address"] = address }
            if ["read", "write", "access"].contains(kind) { a["length"] = Int(length) ?? 1 }
            d.run("add_breakpoint", a)
        }
        dismiss()
    }
}

private struct ChipsView: View {
    let d: DebuggerModel
    var body: some View {
        let _ = d.hardwareNumber
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button("All the Hardware…") { Windows.open(.chips) }
                PictureRows(h: d.hardware)
                ChipGroup("Sound") { VoicesView(h: d.hardware, compact: true) }
                InterruptRows(h: d.hardware)
            }.padding(12)
        }
        .onAppear { d.wantsHardware += 1; d.refresh() }
        .onDisappear { d.wantsHardware -= 1 }
    }
}

struct ChipRow: View {
    let name: String, value: String
    init(_ n: String, _ v: String) { (name, value) = (n, v) }
    var body: some View { HStack(alignment: .top) { Text(name).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled) }.font(.callout) }
}
struct ChipGroup<C: View>: View {
    let title: String, content: C
    init(_ t: String, @ViewBuilder _ c: () -> C) { (title, content) = (t, c()) }
    var body: some View { VStack(alignment: .leading, spacing: 5) { Text(title).font(.headline); content } }
}
