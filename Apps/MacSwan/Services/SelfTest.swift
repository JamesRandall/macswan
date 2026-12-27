import AppKit
import SwanKit
import SwiftUI

/// With MACSWAN_SELFTEST set to a folder, the app goes through its own
/// windows with the programs that come with it, saves a picture of each
/// there, writes results.txt, and quits. Its settings and files are its own.
@MainActor
enum SelfTest {
    private static var lines: [String] = []
    private static var folder: URL { AppSettings.selfTestFolder! }

    private static func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "pass" : "FAIL")  \(what)\(detail.isEmpty ? "" : "  (\(detail))")")
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static func until(_ s: Double, _ f: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if f() { return true }; await wait(0.05) }
        return f()
    }
    private static func shoot(_ id: Windows.ID, as name: String? = nil) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true && $0.isVisible }), let v = w.contentView?.superview ?? w.contentView,
              let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return check("window \(id.rawValue)", false) }
        v.cacheDisplay(in: v.bounds, to: r)
        // Metal's picture isn't in that, so it's drawn again where it goes.
        if id == .console, Machine.shared.isOn, let tv = screen(in: v), let i = Machine.shared.renderer?.image(width: Int(tv.bounds.width * 2), height: Int(tv.bounds.height * 2)) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            var f = tv.convert(tv.safeAreaRect, to: v)
            if v.isFlipped { f.origin.y = v.bounds.height - f.maxY }
            NSGraphicsContext.current?.cgContext.draw(i, in: f)
            NSGraphicsContext.restoreGraphicsState()
        }
        try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name ?? id.rawValue).png"))
        check("window \(name ?? id.rawValue)", true, "\(Int(w.frame.width))x\(Int(w.frame.height))")
    }

    private static func screen(in v: NSView) -> ConsoleMTKView? {
        v as? ConsoleMTKView ?? v.subviews.lazy.compactMap { screen(in: $0) }.first
    }

    static func start() {
        Task {
            await run()
            check("finished", true)
            NSApp.terminate(nil)
        }
    }

    private static func run() async {
        await wait(1.5)
        let m = Machine.shared
        check("opens", NSApp.windows.contains { $0.isVisible }, NSApp.windows.map { "\($0.identifier?.rawValue ?? "-") \($0.isVisible)" }.joined(separator: ", "))
        shoot(.welcome)
        guard let hello = Included.all[0].url, let moths = Included.all[1].url, let cygnets = Included.all[2].url else { return check("the programs that come with it", false) }
        Windows.open(.console)
        await wait(1)
        check("nothing's in it", !m.isOn)
        shoot(.console, as: "console-empty")

        m.open(hello)
        check("no error opening", m.error == nil, m.error ?? "")
        check("switched on", m.isOn)
        guard let h = m.host else { return }
        check("runs", await until(5) { Double(h.published.now) > h.hz })
        await wait(3)
        check("at the right speed", abs(h.published.speed - 1) < 0.05, "\(h.published.speed)")
        m.toggleSpeed()
        await wait(2)
        check("full speed is faster", h.published.speed > 2, "\(h.published.speed)")
        m.toggleSpeed()
        check("a picture", Set(h.published.picture.pixels).count > 8, "\(Set(h.published.picture.pixels).count) colours")
        check("and it's what's in the window", Set(shown()).count > 8)
        if let i = m.renderer?.image(width: 896, height: 576), let png = i.png { try? png.write(to: folder.appendingPathComponent("screen.png")) }
        shoot(.console)

        // Input reaches it.
        let pads = { () async -> [String] in ((try? await h.answer { ($0.object("hardware")["pad"] as? JSON)?["buttons"] as? [String] }) ?? nil) ?? [] }
        _ = InputCenter.shared.key(6, down: true)
        await wait(0.2)
        let held = await pads()
        check("a key is a button", held == ["b"], held.joined(separator: ","))
        InputCenter.shared.releaseKeys()
        for k: UInt16 in [126, 0] { _ = InputCenter.shared.key(k, down: true) }
        await wait(0.2)
        let both = await pads()
        check("and there are two sets of four", both == ["up", "left2"], both.joined(separator: ","))
        InputCenter.shared.releaseKeys()
        check("its icons are known", m.icons.allSatisfy { ["sleep", "vertical", "horizontal", "dot1", "dot2", "dot3"].contains($0) } && !m.isUpright, m.icons.joined(separator: ","))
        m.pause()
        await wait(0.1)
        let at = h.published.now
        await wait(0.3)
        check("pauses", h.published.now == at)
        m.quickSave()
        check("saves a state", FileManager.default.fileExists(atPath: m.quickURL(1).path), m.error ?? "")
        m.resume()
        await wait(1)
        m.pause()
        m.quickLoad()
        await wait(0.2)
        check("loads a state", h.published.now == at, "\(h.published.now) and \(at)")
        m.resume()
        await wait(2)
        let before = h.published.now
        m.rewind(1)
        await wait(0.1)
        check("rewinds", h.published.now < before)
        m.showingTimeline = true
        await wait(1)
        check("the timeline holds it still", m.paused)
        m.showingTimeline = false
        m.resume()

        m.toggleRecording()
        await wait(1.5)
        let movie = m.recording
        m.toggleRecording()
        await wait(1.5)
        let size = movie.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
        check("records a movie", size > 10_000, "\(size) bytes")
        m.screenshot()
        check("no error so far", m.error == nil, m.error ?? "")

        await debugger()

        // The windows that look inside go on to the next game too.
        for w in [Windows.ID.video, .chips, .debugger] { Windows.open(w) }
        var stuck = "", waiting = "", undrawn = "", debugging = ""
        for i in 1...10 {
            let u = i % 2 == 1 ? cygnets : hello, old = m.host
            m.open(u)
            // The last one doesn't leave anybody waiting.
            var refused = false
            Task { do { _ = try await old?.answer { $0.now } } catch { refused = true } }
            if !(await until(2) { refused }) { waiting += " \(i)" }
            if !(await until(2) { m.host != nil && VideoView.answered === m.host }) { stuck += " \(i)" }
            if !(await until(2) { m.host != nil && m.renderer?.drawn === m.host }) { undrawn += " \(i)" }
            if !(await until(2) { m.debugger.answered === m.host }) { debugging += " \(i)" }
            await wait(0.02 * Double(i % 7))
        }
        check("the window goes on to the next game", undrawn.isEmpty, undrawn)
        check("a console that's been switched off says so", waiting.isEmpty, waiting)
        check("so do the pictures in memory", stuck.isEmpty, stuck)
        check("and the debugger", debugging.isEmpty, debugging)
        for w in [Windows.ID.debugger, .video, .chips] { Windows.dismiss?(id: w.rawValue) }

        // Another game, and what one keeps.
        m.open(cygnets)
        check("another game", m.isOn && m.cartridge?.url == cygnets && m.error == nil, m.error ?? "")
        await wait(2)
        let p = m.host?.published.picture ?? Picture()
        check("is what's in the window, and upright", p.width == 144 && p.height == 224 && m.title == "Cygnets", "\(m.title), \(p.width)x\(p.height)")
        shoot(.console, as: "console-upright")
        AppSettings.shared.paleColours = true
        await wait(0.3)
        shoot(.console, as: "console-grey")
        check("it knows it's grey", m.host?.published.colour == false && m.console == "WonderSwan", m.console)
        AppSettings.shared.paleColours = false
        AppSettings.shared.turn = "none"
        m.setupChanged()
        await wait(1)
        check("it can be left as it is", m.host?.published.picture.width == 224)
        AppSettings.shared.turn = "auto"
        m.setupChanged()
        m.open(moths)
        await wait(2.5)
        // Playing it: a good score, the last of the light, and nobody guarding it.
        let sav = m.ramURL(moths)
        _ = InputCenter.shared.key(7, down: true)
        await wait(0.3)
        InputCenter.shared.releaseKeys()
        let playing = await value("w[FireDue]")
        check("a game begins", (1..<900).contains(playing), "\(playing)")
        await wait(4)
        shoot(.console, as: "console-game")
        await tabs([("hardware game", AnyView(ChipsWindow(tab: .raster))), ("video game", AnyView(VideoView(tab: .sprites))), ("video map game", AnyView(VideoView(tab: .screens)))])
        for (n, v) in [("Caught", 7), ("Caught+1", 3), ("Light", 1)] { m.host?.send { _ = try? $0.command("poke", ["address": n, "value": v, "size": 1]) } }
        m.toggleSpeed()
        check("what it saves is written", await until(40) { (try? Data(contentsOf: sav)).map { $0.count == 32768 && $0.starts(with: Data("Mo".utf8)) } ?? false }, sav.lastPathComponent)
        m.toggleSpeed()
        m.switchOff()
        m.open(moths)
        await wait(1)
        let best = await value("b[Best+1] * 10 + b[Best]")
        check("and is there next time", (37..<60).contains(best), "\(best)")
        Windows.open(.cartridge)
        await wait(0.6)
        shoot(.cartridge)

        // Closing the window switches off; and the next one's drawn.
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(Windows.ID.console.rawValue) == true && $0.isVisible }?.performClose(nil)
        check("closing the window switches off", await until(3) { !m.isOn })
        await wait(0.5)
        m.open(hello, resume: true)
        await wait(1.5)
        check("resumes where it was", Double(m.host?.published.now ?? 0) > 10 * h.hz, "\(Double(m.host?.published.now ?? 0) / h.hz) s")
        let resumed = m.host?.published.now ?? 0
        check("and goes on from there", await until(1.5) { Double(m.host?.published.now ?? 0) > Double(resumed) + 0.5 * h.hz })
        check("and the window's drawn again", m.renderer?.drawn === m.host)
        // Again, with another: what's on the screen is what's in the console.
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(Windows.ID.console.rawValue) == true && $0.isVisible }?.performClose(nil)
        _ = await until(3) { !m.isOn }
        await wait(0.5)
        m.open(cygnets)
        check("and with another game", await until(3) { m.host != nil && m.renderer?.drawn === m.host })
        m.open(hello)
        await wait(0.5)

        // What it won't take.
        let bad = folder.appendingPathComponent("Bad.ws")
        try? Data(count: 100).write(to: bad)
        m.open(bad)
        check("a file that isn't one is turned down", m.error != nil && m.cartridge?.url == hello, m.error ?? "")
        m.error = nil

        // The library.
        let rom = folder.appendingPathComponent("Swan Test (Japan) [!].wsc")
        _ = try? Swan.command("build", ["path": hello.path, "to": rom.path])
        let n = await GameLibrary.shared.add([folder])
        check("the library finds games in a folder", n == 1 && GameLibrary.shared.games.first?.title == "Swan Test", GameLibrary.shared.games.map(\.title).joined(separator: ", "))
        for w in [Windows.ID.library, .agentSetup, .agentLog, .whatsNew] {
            Windows.open(w)
            await wait(1)
            shoot(w)
        }
        await tabs([GameLibraryView.Shelf.included, .classics].map { ("library \($0.rawValue)", AnyView(GameLibraryView(shelf: $0))) })
        await boots()
        check("no error at the end", m.error == nil, m.error ?? "")
        m.switchOff()
        check("switches off", !m.isOn)
    }

    private static func value(_ expression: String) async -> Int {
        (try? await Machine.shared.host?.answer { $0.object("evaluate", ["expression": expression])["value"] as? Int }) ?? 0
    }

    /// The console's memory of whose it is; and boot ROMs in Settings. (One of ours, a little changed: the real ones aren't ours to include.)
    private static func boots() async {
        let m = Machine.shared, rom = folder.appendingPathComponent("Boot.rom")
        AppSettings.shared.owner = "Odette"
        m.optionsChanged()
        await wait(0.3)
        let whose = { () async -> String in ((try? await m.host?.answer { $0.object("status")["owner"] as? String ?? "" }) ?? nil) ?? "" }
        let named = await whose()
        AppSettings.shared.owner = ""
        m.reload()
        await wait(0.3)
        let still = await whose()
        check("the console remembers whose it is", named == "ODETTE" && still == "ODETTE", "\(named), \(still)")
        try? Data(count: 8192).write(to: rom)
        check("what isn't a boot ROM is turned down", (try? AppSettings.shared.addBootRom(rom)) == nil && AppSettings.shared.bootRom(.colour) == nil)
        _ = try? Swan.command("save_system", ["path": rom.path, "colour": true])
        if var d = try? Data(contentsOf: rom) { d[d.count - 1] ^= 0x55; try? d.write(to: rom) }
        do { try AppSettings.shared.addBootRom(rom); m.bootRomChanged() } catch { check("a boot ROM can be added", false, error.localizedDescription) }
        await wait(1)
        check("someone's own boot ROM is what starts it", m.hasRealBoot && m.error == nil && Set(m.host?.published.picture.pixels ?? []).count > 8, m.error ?? "")
        await tabs([("settings Boot ROMs", AnyView(BootRomView()))])
        AppSettings.shared.removeBootRom(.colour)
        m.bootRomChanged()
        check("and can be taken away", !m.hasRealBoot && AppSettings.shared.bootRom(.colour) == nil)
    }

    /// The window's picture, small.
    private static func shown() -> [UInt32] {
        guard let d = Machine.shared.renderer?.image(width: 320, height: 240)?.dataProvider?.data as Data? else { return [] }
        return d.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
    }

    private static func press(_ code: UInt16, _ character: Int, shift: Bool = false, in id: Windows.ID) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true && $0.isVisible }) else { return check("there's a window for the key", false, id.rawValue) }
        if !w.isKeyWindow { w.makeKeyAndOrderFront(nil) }
        let c = String(UnicodeScalar(UInt32(character))!)
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.function, .shift] : .function, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
    }

    private static func debugger() async {
        let m = Machine.shared, d = m.debugger
        Windows.open(.debugger)
        await wait(1)
        m.pause()
        await wait(0.4)
        let pc = d.pc
        check("the debugger has code", d.lines.count > 10 && d.lines.contains { $0.current }, "\(d.lines.count) lines")
        check("with its source", d.lines.contains { $0.file?.hasSuffix(".asm") == true || $0.file?.hasSuffix(".inc") == true })
        check("and registers", d.main.count == 14 && d.flags.count == 9, d.flags)
        d.step("into")
        check("steps", await until(2) { m.paused && d.pc != pc }, hexa(d.pc))
        let next = d.pc
        await wait(0.3)
        d.goBack("back")
        check("steps back", await until(2) { d.pc == pc }, "\(hexa(d.pc)) and \(hexa(pc))")
        await wait(0.3)
        // By their keys, which only differ by Shift. (Menus are off, and so are their keys, unless the app can come to the front: not with the screen locked.)
        NSApp.activate()
        await wait(0.3)
        // (It's often in a loop of two instructions, where the one before is the one after: so by the time as well.)
        let then = m.host?.published.now ?? 0
        press(98, NSF7FunctionKey, in: .debugger)
        check("F7 steps into", await until(2) { m.paused && d.pc == next && m.host?.published.now ?? 0 > then }, "\(hexa(d.pc)) and \(hexa(next)), \(NSApp.isActive ? "in front" : "not in front")")
        await wait(0.3)
        press(98, NSF7FunctionKey, shift: true, in: .debugger)
        check("and ⇧F7 back", await until(2) { m.paused && d.pc == pc && m.host?.published.now == then }, "\(hexa(d.pc)) and \(hexa(pc))")
        await wait(0.3)
        d.run("add_breakpoint", ["kind": "interrupt", "source": "vblank"])
        m.resume()
        check("stops at a breakpoint", await until(2) { m.paused && m.stopReason != nil && d.breakpoints.first?.hits ?? 0 > 0 }, m.stopReason ?? "")
        await wait(0.4)
        shoot(.debugger)
        d.run("delete_breakpoint", ["all": true])
        check("it has memories to look at", d.spaces.map(\.id) == ["cpu", "ram", "rom", "own", "bootrom", "ports"], d.spaces.map(\.id).joined(separator: ", "))
        for s in d.spaces {
            d.space = s.id
            check("memory: \(s.name)", await until(1) { !d.memory.isEmpty })
        }
        d.space = "cpu"
        d.go("(b[SCR_BASE] & 15) * 0800h") { d.memoryTop = $0 & ~15 }
        check("and it goes where it's told", await until(1) { d.memoryTop >= 0x800 && !d.memory.isEmpty }, hexa(d.memoryTop))
        d.memoryTop = 0
        await wait(0.4)
        check("no debugger errors", d.error == nil, d.error ?? "")
        m.resume()
        for w in [Windows.ID.video, .chips] {
            Windows.open(w)
            await wait(1.2)
            shoot(w)
        }
        // The other tabs, in windows of their own.
        await tabs(VideoView.Tab.allCases.map { ("video \($0.rawValue)", AnyView(VideoView(tab: $0))) } + ChipsWindow.Tab.allCases.map { ("hardware \($0.rawValue)", AnyView(ChipsWindow(tab: $0))) })
        await tabs([("settings", AnyView(SettingsView())), ("settings Picture", AnyView(PictureSettings())), ("settings Controls", AnyView(ControllerSettings())), ("settings Boot ROMs empty", AnyView(BootRomView()))])
        m.mute(voices: 31)
        await wait(0.3)
        let silent = (try? await m.host?.answer { (($0.object("hardware")["sound"] as? JSON)?["voices"] as? [JSON] ?? []).filter { $0["muted"] as? Bool == true }.count }) ?? 0
        check("channels can be silenced", silent == 5, "\(silent)")
        m.mute(voices: 0)
        m.hide(layers: 14)
        await wait(0.3)
        let q = m.host?.published.picture ?? Picture()
        // (What's behind them all can change on the way down, but never along a line.)
        let bare = (0..<q.height).allSatisfy { y in Set(q.pixels[(y * q.width)..<((y + 1) * q.width)]).count == 1 }
        m.hide(layers: 0)
        await wait(0.3)
        check("and layers hidden", bare && Set((m.host?.published.picture.pixels ?? []).prefix(224 * 60)).count > 8)
        for w in [Windows.ID.debugger, .video, .chips] { Windows.dismiss?(id: w.rawValue) }
        await wait(0.3)
    }

    private static func tabs(_ l: [(String, AnyView)]) async {
        for (name, view) in l {
            let w = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1040, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: view.frame(width: 1040, height: 700).background(Color(nsColor: .windowBackgroundColor)))
            w.orderFront(nil)
            await wait(0.8)
            if let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
            }
            w.close()
        }
    }
}
