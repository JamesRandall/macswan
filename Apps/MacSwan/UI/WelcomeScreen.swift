import SwiftUI

/// The first thing MacSwan shows (unless Settings says otherwise): its
/// three parts, the console, the Game Library and the debugger, and things
/// worth trying. (After MacBeeb's and MacArch's.)
struct WelcomeScreen: View {
    static let title = "Welcome to MacSwan"
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    @State private var library = GameLibrary.shared
    @State private var unseen = WhatsNew.unseen

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            hero
            HStack(alignment: .top, spacing: 18) { consoleCard; gamesCard; debugCard }
                .fixedSize(horizontal: false, vertical: true)
            explore
            footer
        }
        .padding(.horizontal, 36).padding(.top, 30).padding(.bottom, 22)
        .frame(width: 1060)
        .background(HomeBackground())
        .preferredColorScheme(.dark)
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: Machine.canOpen) else { return false }
            go { Machine.shared.open(u) }
            return true
        }
    }

    private func go(_ action: () -> Void) {
        action()
        Windows.dismiss?(id: Windows.ID.welcome.rawValue)
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Welcome to").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                Text("MacSwan")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, Theme.sky], startPoint: .top, endPoint: .bottom))
                Text("The WonderSwan, on your Mac. Open a game and play, look through your library, or take the whole machine apart while it runs.")
                    .font(.title3).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420, alignment: .leading)
                ButtonClusters().padding(.top, 4)
            }
            Spacer(minLength: 0)
            HandheldArt().frame(width: 500, height: 236)
        }
    }

    // MARK: The three parts

    private var consoleCard: some View {
        WelcomeCard(colour: Theme.sky, symbol: "gamecontroller", title: "The Console",
                    blurb: "The grey one, the Color or the SwanCrystal, with the picture turned for games that are held upright. Use a controller or the keyboard. Rewind when it goes wrong.") {
            TurningArt()
        } actions: {
            if let g = library.recent.first {
                Button { go { Machine.shared.open(g.url, resume: Machine.shared.hasResume(g.url)) } } label: {
                    Label("Continue \(g.title)", systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
                .help("Pick up where you left off")
            }
            Button { if let u = Included.all[0].url { go { Machine.shared.open(u) } } } label: { Label("Try a Demo", systemImage: "sparkles.tv").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
                .help("One of the programs that come with MacSwan")
            Button { let m = Machine.shared; m.openGame(); if m.isOn { go {} } } label: { Label("Open a Game…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Theme.lake).controlSize(.large)
                .help("A cartridge: WS, WSC or PC2, zipped or not. Or 80186 source")
        }
    }

    private var gamesCard: some View {
        WelcomeCard(colour: Theme.reed, symbol: "books.vertical", title: "Game Library",
                    blurb: "Drag in your games, or a whole folder of them, and they’re sorted, named and ready. With the WonderSwan Classics, a Top 25 to look out on your shelves.") {
            CoverFan()
        } actions: {
            Button { go { Windows.open(.library) } } label: { Label("Browse Games", systemImage: "gamecontroller").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Color(red: 0.22, green: 0.46, blue: 0.40)).controlSize(.large)
        }
    }

    private var debugCard: some View {
        WelcomeCard(colour: Theme.coral, symbol: "ladybug", title: "The Debugger",
                    blurb: "Step forwards, or backwards. Watch memory, see both screens and every sprite, silence a channel, patch code as it runs, and find which routine is eating the frame.") {
            CodeArt()
        } actions: {
            Button { go { Windows.open(.console); Windows.open(.video) } } label: { Label("Look at the Sprites", systemImage: "square.grid.3x3.square").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
            Button { go { Windows.open(.console); Windows.open(.debugger) } } label: { Label("Open the Debugger", systemImage: "hammer").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Theme.lake).controlSize(.large)
        }
    }

    // MARK: Explore

    private var explore: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Things to Try").font(.headline).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ExploreTile(symbol: "brain", colour: Theme.reed, title: "Let an AI drive", detail: "Connect an agent with MCP") { Windows.open(.agentSetup) }
                ExploreTile(symbol: "flame", colour: Theme.sky, title: "Keep a lantern lit", detail: "Moths, with both thumbs") { if let u = Included.all[1].url { go { Machine.shared.open(u) } } }
                ExploreTile(symbol: "hammer", colour: Theme.coral, title: "Write something", detail: "Open its source, and it runs") {
                    if let u = Included.all[2].url { go { Machine.shared.open(u); Windows.open(.debugger) } }
                }
                ExploreTile(symbol: "gift", colour: Theme.sky, title: "What’s new in \(WhatsNew.version)", detail: "Everything in this version", badge: unseen ? "New" : nil) {
                    unseen = false
                    Windows.open(.whatsNew)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("When MacSwan opens, show").foregroundStyle(.secondary)
            Picker("When MacSwan opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
            Spacer()
            Text("Window ▸ Welcome to MacSwan brings this back.").font(.callout).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Pieces

private struct WelcomeCard<Art: View, Actions: View>: View {
    let colour: Color
    let symbol: String
    var fallback: String?
    let title: String
    let blurb: String
    @ViewBuilder var art: Art
    @ViewBuilder var actions: Actions
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            art.frame(height: 132).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 8) {
                Image(systemName: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? fallback ?? "square" : symbol).foregroundStyle(colour)
                Text(title).font(.title2.weight(.bold))
            }
            Text(blurb).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            VStack(spacing: 8) { actions }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: 18).fill(.white.opacity(hovering ? 0.10 : 0.06)) }
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(LinearGradient(colors: [colour.opacity(hovering ? 0.9 : 0.4), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
        }
        .shadow(color: Color.black.opacity(hovering ? 0.45 : 0.25), radius: hovering ? 22 : 10, y: 4)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.snappy(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct ExploreTile: View {
    let symbol: String, colour: Color, title: String, detail: String
    var badge: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(colour).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let badge { Text(badge).font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3).foregroundStyle(.white).background(colour, in: Capsule()) }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(hovering ? 0.11 : 0.06), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(hovering ? colour.opacity(0.7) : Color.white.opacity(0.08), lineWidth: 1.5) }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.15), value: hovering)
    }
}

private struct HomeBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.14, green: 0.20, blue: 0.32), Theme.night], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Theme.sky.opacity(0.26), .clear], center: UnitPoint(x: 0.76, y: 0.16), startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Theme.reed.opacity(0.07), .clear], center: UnitPoint(x: 0, y: 1), startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

/// One set of four buttons, as the console has them: apart, and round.
private struct Cluster: View {
    var letter: String? = nil
    let size: Double
    var colour = Theme.pearl
    var body: some View {
        ZStack {
            ForEach(0..<4) { i in
                Circle().fill(LinearGradient(colors: [colour, colour.mix(with: Theme.dusk, by: 0.35)], startPoint: .top, endPoint: .bottom))
                    .frame(width: size, height: size)
                    .overlay { if let letter { Text("\(letter)\(i + 1)").font(.system(size: size * 0.42, weight: .bold, design: .rounded)).foregroundStyle(Theme.lake) } }
                    .shadow(color: .black.opacity(0.35), radius: size * 0.1, y: size * 0.08)
                    .offset(x: [0, 1, 0, -1][i] * size * 0.86, y: [-1, 0, 1, 0][i] * size * 0.86)
            }
        }.frame(width: size * 2.72, height: size * 2.72)
    }
}

/// The console's two sets of four, Y above and X below, laid side by side.
struct ButtonClusters: View {
    var size = 20.0
    var body: some View {
        HStack(spacing: size * 0.7) {
            Cluster(letter: "Y", size: size)
            Cluster(letter: "X", size: size)
            HStack(spacing: size * 0.4) {
                ForEach(["B", "A"], id: \.self) { l in
                    Circle().fill(LinearGradient(colors: [Theme.coral, Theme.coral.mix(with: .black, by: 0.3)], startPoint: .top, endPoint: .bottom)).frame(width: size * 1.35, height: size * 1.35)
                        .overlay { Text(l).font(.system(size: size * 0.62, weight: .heavy, design: .rounded)).foregroundStyle(.white) }
                        .offset(y: l == "A" ? -size * 0.4 : size * 0.4)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The console turning on its end and back, with its picture staying the right way up: what other handhelds didn't do.
private struct TurningArt: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { c in
            let t = c.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 9)
            // Still, a turn, still, and back.
            let ease = { (x: Double) in let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
            let turned = ease((t - 2.6) / 1.2) - ease((t - 7.4) / 1.2)
            ZStack {
                LinearGradient(colors: [Theme.dusk, Color(red: 0.10, green: 0.14, blue: 0.23)], startPoint: .top, endPoint: .bottom)
                HandheldArt(alive: false).frame(width: 190, height: 98).rotationEffect(.degrees(-90 * turned)).scaleEffect(1 - 0.36 * turned)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Some covers, fanned out: the user's own, or the Classics'.
private struct CoverFan: View {
    @State private var library = GameLibrary.shared
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.reed.opacity(0.42), Theme.dusk.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
            let mine = library.games.filter { library.cover($0) != nil }.prefix(5)
            ForEach(0..<5) { i in
                let place = Double(i) - 2
                Group {
                    if mine.count >= 5 { CoverView(game: mine[i]) } else { DrawnCover(classic: Classic.all[[3, 1, 0, 2, 5][i]]) }
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                .rotationEffect(.degrees(place * 9), anchor: .bottom)
                .offset(x: place * 42, y: abs(place) * 7 + 6)
                .zIndex(-abs(place))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Code scrolling past a breakpoint.
private struct CodeArt: View {
    static let code = ["mov   si, Swan", "mov   di, 0E00h", "mov   cx, 64", "rep   movsw", "out   SPR_COUNT, al", "hlt", "in    al, KEYPAD", "test  al, 1", "jz    .still", "call  Paddle", "inc   word [Tick]", "jmp   Loop"]
    static let places = [3, 3, 3, 2, 2, 1, 2, 2, 2, 3, 4, 2].reduce(into: [0xF0230]) { $0.append($0.last! + $1) }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.8)) { c in
            let n = Int(c.date.timeIntervalSinceReferenceDate / 0.8)
            ZStack(alignment: .leading) {
                LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.31), Color(red: 0.05, green: 0.07, blue: 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<7) { row in
                        let i = (n + row) % Self.code.count
                        HStack(spacing: 8) {
                            Circle().fill(i == 5 ? Theme.coral : .clear).frame(width: 8, height: 8)
                            Text(String(format: "%05X", Self.places[i])).foregroundStyle(.white.opacity(0.35))
                            Text(Self.code[i]).foregroundStyle(row == 3 ? Color.black : .white.opacity(0.85)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .background(row == 3 ? Theme.sky : .clear)
                    }
                }
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A slim, pearly handheld with two sets of four buttons on its left: a drawing of the idea of one, and nobody's in particular.
struct HandheldArt: View {
    /// Whether anything moves on its screen.
    var alive = true
    var body: some View {
        GeometryReader { g in
            let h = g.size.height, w = g.size.width, r = h * 0.17
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r * 1.5, bottomTrailingRadius: r * 1.5, topTrailingRadius: r, style: .continuous)
                    .fill(LinearGradient(colors: [.white, Color(red: 0.84, green: 0.90, blue: 0.96), Color(red: 0.68, green: 0.78, blue: 0.90)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r * 1.5, bottomTrailingRadius: r * 1.5, topTrailingRadius: r, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.white, Theme.lake.opacity(0.45)], startPoint: .top, endPoint: .bottom), lineWidth: max(1, h * 0.007))
                    }
                    .shadow(color: .black.opacity(0.45), radius: h * 0.09, y: h * 0.05)
                // A sheen, as if off the inside of a shell
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)).frame(width: w * 0.8, height: h * 0.25).offset(y: -h * 0.34).blur(radius: h * 0.05)
                HStack(spacing: w * 0.03) {
                    VStack(spacing: h * 0.05) {
                        Cluster(size: h * 0.135, colour: Color(red: 0.55, green: 0.72, blue: 0.89))
                        Cluster(size: h * 0.135, colour: Color(red: 0.55, green: 0.72, blue: 0.89))
                    }
                    LakeScreen(alive: alive)
                        .clipShape(RoundedRectangle(cornerRadius: h * 0.015))
                        .padding(h * 0.04)
                        .background(RoundedRectangle(cornerRadius: h * 0.05).fill(Color(red: 0.13, green: 0.17, blue: 0.25)))
                        .frame(width: h * 1.17, height: h * 0.78)
                    VStack(spacing: h * 0.055) {
                        Spacer(minLength: 0)
                        button.offset(x: h * 0.05)
                        button.offset(x: -h * 0.03)
                        Capsule().fill(Color(red: 0.62, green: 0.71, blue: 0.82)).frame(width: h * 0.15, height: h * 0.05).padding(.top, h * 0.05)
                    }.frame(width: h * 0.24, height: h * 0.74)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("A slim pearl-white handheld with two sets of four buttons, and a swan on a lake on its screen")
    }
    private var button: some View {
        GeometryReader { g in
            Circle().fill(LinearGradient(colors: [Theme.coral, Theme.coral.mix(with: .black, by: 0.25)], startPoint: .top, endPoint: .bottom)).shadow(color: .black.opacity(0.3), radius: g.size.width * 0.06, y: g.size.width * 0.05)
        }.aspectRatio(1, contentMode: .fit).padding(.horizontal, 2).scaleEffect(0.62)
    }
}

/// A swan on a lake at first light, in dots.
private struct LakeScreen: View {
    let alive: Bool
    private static let swan = [
        "....kk..............", "...wwww.............", "..owwkww............", ".oo.wwww............", ".....www............", "......ww............", "......ww......w.....", ".....www....www.w...",
        ".....ww...wwwwwww...", "....www.wwwwwwwwwww.", "....wwwwwwwwggwwwww.", "....wwwwwwggggwwww..", ".....wwwwwwwwwwww...", "......gwwwwwwwwg....",
    ]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !alive)) { c in
            let t = alive ? c.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600) : 1
            Canvas { g, size in
                let across = 112, px = size.width / Double(across), down = Int(size.height / px) + 1, shore = down * 11 / 20
                func dot(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) { g.fill(Path(CGRect(x: Double(x) * px, y: Double(y) * px, width: Double(w) * px + 0.4, height: Double(h) * px + 0.4)), with: .color(c)) }
                // The sky, two lines to a colour
                for y in stride(from: 0, to: shore, by: 2) { let f = Double(y) / Double(shore); dot(0, y, across, 2, Color(red: 0.36 + f * 0.62, green: 0.55 + f * 0.25, blue: 0.82 - f * 0.10)) }
                for (x, y, w) in [(12, 7, 20), (17, 5, 11), (70, 11, 26), (78, 9, 13)] { dot((x + Int(t * 0.8)) % (across + 30) - 26, y, w, 2, .white.opacity(0.55)) }
                // Hills, and the reeds in front of them
                for x in 0..<across { let h = Int(5 + 3 * sin(Double(x) * 0.09) + 2.5 * sin(Double(x) * 0.043 + 2)); dot(x, shore - h, 1, h, Color(red: 0.36, green: 0.46, blue: 0.62)) }
                for y in shore..<down { let f = Double(y - shore) / Double(down - shore); dot(0, y, across, 1, Color(red: 0.72 - f * 0.50, green: 0.72 - f * 0.34, blue: 0.80 - f * 0.18)) }
                // Light on the water, wider as it's nearer
                for i in 0..<26 {
                    let y = shore + 1 + i * 37 % max(1, down - shore - 1), w = 2 + (y - shore) / 4, x = Int(Double(i * 53) + sin(t * 1.3 + Double(i)) * 2.5) % across
                    dot(x, y, w, 1, .white.opacity(0.28 + 0.2 * sin(t * 1.7 + Double(i) * 2)))
                }
                let x = 38 + Int(sin(t * 0.35) * 14), y = shore - 3 + Int((sin(t * 1.6) * 0.7).rounded()), n = Self.swan.count
                for (r, row) in Self.swan.enumerated() {
                    for (i, ch) in row.enumerated() where ch != "." {
                        let c = ch == "o" ? Theme.coral : ch == "k" ? Color(red: 0.14, green: 0.16, blue: 0.24) : ch == "g" ? Color(red: 0.80, green: 0.86, blue: 0.94) : Color.white
                        dot(x + i, y + r, 1, 1, c)
                        // And the other way up, underneath
                        if r > 5 { dot(x + i + Int(sin(t * 2 + Double(r)) * 1.2), y + n + (n - 1 - r) / 2, 1, 1, c.opacity(0.22)) }
                    }
                }
                for (i, x) in [3, 5, 8, 10, 100, 103, 105, 108].enumerated() { let h = 10 + i * 5 % 7, lean = Int((sin(t * 0.9 + Double(i)) * 1.2).rounded()); dot(x, down - h, 1, h, Color(red: 0.20, green: 0.38, blue: 0.36)); dot(x + lean, down - h - 4, 1, 4, Color(red: 0.42, green: 0.27, blue: 0.22)) }
            }
        }
    }
}

/// What MacSwan shows when it opens.
enum LaunchScreen: String, CaseIterable, Identifiable {
    case welcome, console, library
    var id: String { rawValue }
    static let key = "launchScreen"
    var title: String {
        switch self {
        case .welcome: "The Welcome Screen"
        case .console: "The Console"
        case .library: "The Game Library"
        }
    }
    static var preference: LaunchScreen { AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome }
    nonisolated static let atLaunch: LaunchScreen = AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome
}

/// With the welcome screen as the opening screen, MacSwan's a place to
/// come back to: closing the last other window brings it back, and closing
/// that quits.
@MainActor
enum WelcomeReturn {
    static func start() {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let title = (note.object as? NSWindow)?.title
            MainActor.assumeIsolated {
                guard LaunchScreen.preference == .welcome, !AppSettings.isSelfTest else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !NSApp.windows.contains(where: { $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) }) else { return }
                    if title == WelcomeScreen.title { NSApp.terminate(nil) } else { Windows.open(.welcome) }
                }
            }
        }
    }
}
