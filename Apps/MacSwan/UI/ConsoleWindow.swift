import SwanKit
import SwiftUI

/// The console's window: its screen, and the toolbar.
struct ConsoleWindow: View {
    @State private var machine = Machine.shared
    @State private var settings = AppSettings.shared

    var body: some View {
        ZStack {
            Color.black
            IconsBeside(machine: machine) { ConsoleView(machine: machine) }
                .opacity(machine.isOn ? 1 : 0)
            if !machine.isOn { EmptySlot(machine: machine) }
            if machine.stopReason != nil || machine.paused { pausedBadge }
            if let n = machine.notice {
                Text(n)
                    .font(.headline)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .glassEffect()
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: machine.notice)
        .frame(minWidth: 480, minHeight: 320)
        .navigationTitle(machine.title)
        .navigationSubtitle(subtitle)
        .toolbar(id: "console") { ConsoleToolbar(machine: machine) }
        .sheet(isPresented: $machine.showingTimeline) { RewindSheet(machine: machine) }
        .alert("MacSwan", isPresented: Binding(get: { machine.error != nil }, set: { if !$0 { machine.error = nil } })) { Button("OK") {} } message: { Text(machine.error ?? "") }
        .onDisappear { machine.switchOff() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in machine.background(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in machine.background(false) }
    }

    private var subtitle: String {
        guard let c = machine.cartridge else { return "Nothing in it" }
        var s = [c.isSource ? "Assembled from source" : "", machine.console].filter { !$0.isEmpty }
        if machine.crashed { s.append("it’s crashed") }
        if machine.fullSpeed { s.append("\(machine.speed.formatted(.number.precision(.fractionLength(1))))× speed") }
        return s.joined(separator: " · ")
    }

    private var pausedBadge: some View {
        Button { machine.stopReason == nil ? machine.resume() : Windows.open(.debugger) } label: {
            Label(machine.stopReason ?? "Paused", systemImage: machine.stopReason == nil ? "pause.fill" : "ladybug.fill")
                .font(.callout.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive())
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
    }
}

/// The strip its own screen has at the edge, of things that light up: beside the picture, or below it when that's turned.
private struct IconsBeside<Picture: View>: View {
    let machine: Machine
    @ViewBuilder let picture: Picture
    static var icons: [(id: String, symbol: String, name: String)] {
        [("sleep", "moon.zzz.fill", "Asleep"), ("horizontal", "rectangle.fill", "Hold it the usual way"), ("vertical", "rectangle.portrait.fill", "Hold it upright"),
         ("dot1", "circle.fill", "First dot"), ("dot2", "circle.fill", "Second dot"), ("dot3", "circle.fill", "Third dot")]
    }
    var body: some View {
        let upright = machine.isUpright, shown = AppSettings.shared.showsIcons && machine.isOn
        let layout = upright ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let strip = upright ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            picture
            if shown {
                strip {
                    Image(systemName: AppSettings.shared.headphones ? "headphones" : "speaker.fill").foregroundStyle(Theme.pearl.opacity(0.9))
                    ForEach(Self.icons, id: \.id) { i in
                        let on = machine.icons.contains(i.id), dot = i.id.hasPrefix("dot")
                        Image(systemName: i.symbol).font(.system(size: dot ? 5 + 3 * CGFloat(Int(i.id.suffix(1)) ?? 1) : 12)).foregroundStyle(Theme.pearl.opacity(on ? 0.9 : 0.13))
                            .help(i.name).accessibilityLabel("\(i.name): \(on ? "on" : "off")")
                    }
                }
                .font(.system(size: 12))
                .frame(width: upright ? nil : 30, height: upright ? 30 : nil)
                .frame(maxWidth: upright ? .infinity : nil, maxHeight: upright ? nil : .infinity)
            }
        }
    }
}

struct ConsoleToolbar: CustomizableToolbarContent {
    let machine: Machine

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "library", placement: .navigation) {
            Button { Windows.open(.library) } label: { Label("Library", systemImage: "books.vertical") }.help("The Game Library")
        }
        ToolbarItem(id: "game") {
            Menu { GameItems(machine: machine) } label: { Label("Game", systemImage: "rectangle.portrait.on.rectangle.portrait") } primaryAction: { machine.openGame() }
                .help("Open a game; hold for more")
        }
        ToolbarItem(id: "reset") {
            Button { machine.reset() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }.help("Start again")
        }
        ToolbarItem(id: "power", showsByDefault: false) {
            Button { machine.powerCycle() } label: { Label("Power Cycle", systemImage: "power") }.help("Switch off and on again")
        }
        ToolbarItem(id: "rewind") {
            Menu {
                ForEach([1.0, 5, 30], id: \.self) { s in Button("Back \(Int(s)) Second\(s == 1 ? "" : "s")") { machine.rewind(s) } }
                Divider()
                Button("Timeline…") { machine.showingTimeline = true }
            } label: { Label("Rewind", systemImage: "backward.fill") } primaryAction: { machine.rewind(5) }
                .disabled(!AppSettings.shared.rewindEnabled)
                .help("Go back 5 seconds; hold for more")
        }
        ToolbarItem(id: "pause") {
            Button { machine.togglePause() } label: { Label(machine.paused ? "Resume" : "Pause", systemImage: machine.paused ? "play.fill" : "pause.fill") }
                .help(machine.paused ? "Resume" : "Pause")
        }
        ToolbarItem(id: "speed") {
            Toggle(isOn: Binding(get: { machine.fullSpeed }, set: { _ in machine.toggleSpeed() })) { Label("Full Speed", systemImage: "hare") }.help("Run as fast as possible")
        }
        ToolbarItem(id: "mute", showsByDefault: false) {
            Toggle(isOn: Binding(get: { AppSettings.shared.muted }, set: { AppSettings.shared.muted = $0; machine.applyVolume() })) {
                Label("Mute", systemImage: AppSettings.shared.muted ? "speaker.slash" : "speaker.wave.2")
            }.help("Mute the sound")
        }
        ToolbarItem(id: "screenshot") {
            Button { machine.screenshot() } label: { Label("Screenshot", systemImage: "camera") }.help("Save a screenshot")
        }
        ToolbarItem(id: "record") {
            Button { machine.toggleRecording() } label: {
                Label(machine.recording == nil ? "Record" : "Stop Recording", systemImage: machine.recording == nil ? "record.circle" : "stop.circle.fill")
                    .foregroundStyle(machine.recording == nil ? Color.primary : Color.red)
            }.help(machine.recording == nil ? "Record a movie" : "Stop recording")
        }
        ToolbarItem(id: "state") {
            Menu { StateItems(machine: machine) } label: { Label("Save State", systemImage: "square.and.arrow.down.on.square") } primaryAction: { machine.quickSave() }
                .help("Save where you are; hold for more")
        }
        ToolbarItem(id: "display", showsByDefault: false) {
            Menu { DisplayItems() } label: { Label("Display", systemImage: "display") }.help("Display style")
        }
        ToolbarItem(id: "debugger", showsByDefault: false) {
            Button { Windows.open(.debugger) } label: { Label("Debugger", systemImage: "ladybug") }.help("Open the debugger")
        }
        ToolbarItem(id: "video", showsByDefault: false) {
            Button { Windows.open(.video) } label: { Label("Pictures in Memory", systemImage: "square.grid.3x3.square") }.help("The screens, tiles, sprites and colours")
        }
        ToolbarItem(id: "lights", placement: .primaryAction) {
            HStack(spacing: 10) {
                AgentLight()
                Light(label: "POWER", on: machine.isOn, colour: Theme.sky)
                Light(label: "SAVE", on: machine.saving, colour: .green)
            }
            .padding(.horizontal, 8)
        }
    }
}

struct Light: View {
    let label: String, on: Bool, colour: Color
    var body: some View {
        VStack(spacing: 2) {
            Circle().fill(on ? colour : Color.secondary.opacity(0.25)).shadow(color: on ? colour.opacity(0.8) : .clear, radius: 3).frame(width: 7, height: 7)
            Text(label).font(.system(size: 8, weight: .medium)).foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel("\(label) light \(on ? "on" : "off")")
    }
}

struct GameItems: View {
    let machine: Machine
    var body: some View {
        Button("Open…") { machine.openGame() }
        Menu("Included") { IncludedItems(machine: machine) }
        Button(machine.cartridge?.isSource == true ? "Assemble Again" : "Start Again") { machine.reload() }.disabled(!machine.isOn)
        Button("Eject") { machine.eject() }.disabled(!machine.isOn)
        Divider()
        RecentItems(machine: machine)
        Divider()
        Button("About This Game") { Windows.open(.cartridge) }.disabled(!machine.isOn)
    }
}

struct IncludedItems: View {
    let machine: Machine
    var body: some View { ForEach(Included.all) { p in Button(p.title) { if let u = p.url { machine.open(u) } } } }
}

/// The window, with nothing in the console.
private struct EmptySlot: View {
    let machine: Machine
    var body: some View {
        VStack(spacing: 18) {
            ButtonClusters(size: 26)
            Text("Nothing’s in it").font(.largeTitle.bold())
            Text("Drop a game here, or open one. Or try something that comes with MacSwan.").foregroundStyle(.secondary)
            HStack {
                Button("Game Library") { Windows.open(.library) }
                Button("Open…") { machine.openGame() }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
            HStack(spacing: 14) {
                ForEach(Included.all) { p in
                    Button { if let u = p.url { machine.open(u) } } label: {
                        DrawnCover(title: p.title, detail: p.detail, hue: p.hue).frame(width: 116, height: 116).clipShape(RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).help(p.about)
                }
            }.padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [Theme.lake.opacity(0.45), .black], center: .center, startRadius: 0, endRadius: 520))
        .environment(\.colorScheme, .dark)
        .dropDestination(for: URL.self) { u, _ in
            guard let f = u.first(where: Machine.canOpen) else { return false }
            machine.open(f)
            return true
        }
    }
}

struct RecentItems: View {
    let machine: Machine
    var body: some View {
        ForEach(AppSettings.shared.recentGames.prefix(10), id: \.self) { p in
            Button(GameLibrary.tidy(((p as NSString).lastPathComponent as NSString).deletingPathExtension)) { machine.open(URL(fileURLWithPath: p)) }
        }
    }
}

struct StateItems: View {
    let machine: Machine
    var body: some View {
        ForEach(1..<5) { i in Button("Save to Slot \(i)") { machine.quickSave(i) } }
        Divider()
        ForEach(1..<5) { i in
            let there = FileManager.default.fileExists(atPath: machine.quickURL(i).path)
            Button("Load Slot \(i)") { machine.quickLoad(i) }.disabled(!there)
        }
        Divider()
        Button("Save State As…") { machine.saveStateAs() }
        Button("Load State…") { machine.loadStateFrom() }
    }
}

struct DisplayItems: View {
    @State private var settings = AppSettings.shared
    var body: some View {
        Picker("Display", selection: $settings.displayStyle) { ForEach(DisplayStyle.allCases) { Text($0.name).tag($0) } }.pickerStyle(.inline)
        Toggle("As Its Own Screen Showed It", isOn: $settings.paleColours)
        Toggle("Icons Beside the Picture", isOn: $settings.showsIcons)
    }
}

/// The last minute, as pictures to go back to.
struct RewindSheet: View {
    let machine: Machine
    @Environment(\.dismiss) private var dismiss
    @State private var shots: [(at: UInt64, image: CGImage)] = []
    @State private var now: UInt64 = 0
    @State private var chosen = 0.0
    @State private var hz = 3_072_000.0
    @State private var wasPaused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rewind").font(.title2.bold())
            if shots.isEmpty {
                ContentUnavailableView("Nothing to go back to yet", systemImage: "backward.fill", description: Text("Play for a moment first."))
            } else {
                let i = min(Int(chosen), shots.count - 1)
                Image(decorative: shots[i].image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fit).frame(maxHeight: 380).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 2) {
                    ForEach(Array(stride(from: 0, to: shots.count, by: max(1, shots.count / 12))), id: \.self) { n in
                        Image(decorative: shots[n].image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                            .overlay { if abs(n - i) < max(1, shots.count / 12) / 2 + 1 { Rectangle().strokeBorder(.tint, lineWidth: 2) } }
                            .onTapGesture { chosen = Double(n) }
                    }
                }
                Slider(value: $chosen, in: 0...Double(max(1, shots.count - 1)), step: 1) { Text("When") }.labelsHidden()
                Text("\((Double(now - shots[i].at) / hz).formatted(.number.precision(.fractionLength(1)))) seconds ago").foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { if !wasPaused { machine.resume() }; dismiss() }.keyboardShortcut(.cancelAction)
                Button("Go Back Here") {
                    let at = shots[min(Int(chosen), shots.count - 1)].at
                    machine.host?.send { _ = try? $0.command("go_to", ["at": at]) }
                    machine.resume()
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(shots.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 620)
        .task {
            wasPaused = machine.paused
            machine.pause()
            guard let r = try? await machine.host?.answer({ s -> (UInt64, [(at: UInt64, width: Int, height: Int, pixels: [UInt32])]) in
                let n = (s.object("timeline")["snapshots"] as? [Any])?.count ?? 0
                return (s.now, (0..<n).map { s.thumbnail($0) })
            }) else { return }
            now = r.0
            hz = machine.host?.hz ?? hz
            shots = r.1.compactMap { s in CGImage.pixels(s.pixels, width: s.width, height: s.height).map { (s.at, $0) } }
            chosen = Double(max(0, shots.count - 1))
        }
    }
}
