#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import SwanKit

public protocol ToolProvider: AnyObject {
    var toolList: [[String: Any]] { get }
    func call(_ name: String, _ arguments: [String: Any]) -> [String: Any]
}

public func textResult(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]]] }
public func errorResult(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": true] }
func imageResult(_ png: Data, _ text: String) -> [String: Any] {
    ["content": [["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"], ["type": "text", "text": text]]]
}

public let agentInstructions = """
MacSwan is a WonderSwan, with a full debugger. Load a cartridge (ws, wsc, pc2), or 80186 assembly source, with open; \
let it run with run or press; and look at it with screenshot. It has two sets of four direction buttons, X and Y: up down left right are the set that steers (X, or Y in a game that's held upright), and up2 down2 left2 right2 the other, all as they point with the picture the right way up; and a b start. \
Everything is exact and repeatable: keep and restore take instant snapshots, and rewind, step_back and reverse_continue go back in time. \
Addresses can be numbers, hex strings ("0xF0400" or "0400h"), segment and offset ("F000:0400" or "ds:si"), symbols, or expressions ("Table + bx"). They're of the whole megabyte: RAM from 0 (16K, or 64K on a Color, with its palettes at 0xFE00), the cartridge's own RAM at 0x10000, and its ROM from 0x20000, in banks. \
The ports are at 0x100000 on, for reading, watching and by name: KEYPAD is 0x1000B5. Screens, sprites and tiles are all in RAM, wherever the ports say. The whole of the ROM, the saved game, the console's own EEPROM and the boot ROM are elsewhere: give read_memory a space. \
In expressions b[a] is a byte of memory, w[a] a word and l[a] a long word, low byte first. A stopped console stays stopped until continue, step or run.
"""

/// The tools agents get. Most are the core's own commands, described.
public final class SwanTools: ToolProvider {
    typealias Args = [String: Any]
    struct Tool {
        let name: String
        let about: String
        var properties: [String: [String: Any]] = [:]
        var required: [String] = []
        let run: (SwanTools, Args) throws -> [String: Any]
    }

    let machine: AgentMachine

    public init(machine: AgentMachine) { self.machine = machine }

    public var toolList: [[String: Any]] {
        Self.tools.map { ["name": $0.name, "description": $0.about,
                          "inputSchema": ["type": "object", "properties": $0.properties, "required": $0.required] as [String: Any]] }
    }

    public func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        guard let t = Self.tools.first(where: { $0.name == name }) else { return errorResult("There's no tool called \(name).") }
        if let missing = t.required.first(where: { arguments[$0] == nil || arguments[$0] is NSNull }) { return errorResult("\(name) needs “\(missing)”.") }
        do { return try t.run(self, arguments) } catch { return errorResult(error.localizedDescription) }
    }

    // MARK: Helpers

    static func text(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    static func number(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
    static func flag(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }
    static func address(_ d: String) -> [String: Any] { ["type": ["string", "integer"], "description": d + " A number, hex, a symbol or an expression."] }
    static func choice(_ d: String, _ c: [String]) -> [String: Any] { ["type": "string", "enum": c, "description": d] }
    static let buttons: [String: Any] = ["type": "array", "items": ["type": "string", "enum": PadButtons.names], "description": "Buttons to hold, together"]

    static let spaces = choice("Which memory (cpu): what the processor sees; the console's RAM; the whole cartridge; its RAM or its EEPROM, where games save; the console's own EEPROM; the boot ROM; or the ports",
                                ["cpu", "ram", "rom", "sram", "eeprom", "own", "bootrom", "ports"])

    static func hex(_ v: Any?) -> String { Swan.hex(v) }

    /// JSON, with addresses as people write them.
    static func pretty(_ v: Any) -> [String: Any] {
        let keys: Set = ["address", "pc", "value", "function", "target", "to", "source"]
        func tidy(_ v: Any, _ key: String?) -> Any {
            if let d = v as? [String: Any] { return Dictionary(uniqueKeysWithValues: d.map { ($0.key, tidy($0.value, $0.key == "from" && d["length"] != nil ? "address" : $0.key)) }) }
            if let a = v as? [Any] { return a.map { tidy($0, key == "addresses" ? "address" : nil) } }
            if let key, keys.contains(key), let n = v as? NSNumber { return hex(n) }
            return v
        }
        let t = tidy(v, nil)
        guard JSONSerialization.isValidJSONObject(t), let d = try? JSONSerialization.data(withJSONObject: t, options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]) else {
            return textResult(t is NSNull ? "Done." : "\(t)")
        }
        return textResult(String(decoding: d, as: UTF8.self))
    }

    func command(_ name: String, _ a: Args = [:]) throws -> Any { try machine.use { try $0.command(name, a) } }

    /// Where it is now, in a line or two.
    func place(_ why: [String: Any]?) throws -> [String: Any] {
        let s = try machine.use { s -> String in
            let st = s.object("status")
            let d = s.list("disassemble", ["count": 1]).first ?? [:]
            let place = (st["place"] as? String).map { " (\($0))" } ?? ""
            return "\(Self.hex(st["pc"]))\(place): \(d["text"] as? String ?? "")\nframe \(st["frame"] ?? 0), \(String(format: "%.3f", st["seconds"] as? Double ?? 0)) s"
        }
        let head = (why?["text"] as? String).map { $0 + "\n" } ?? ""
        return textResult(head + s)
    }

    func run(_ seconds: Double, buttons: [String]? = nil) throws -> [String: Any]? {
        let held = try buttons.map { l in
            try l.reduce(into: PadButtons()) { b, n in
                guard let x = PadButtons(name: n) else { throw SwanError("“\(n)” isn’t a button: \(PadButtons.names.joined(separator: ", ")).") }
                b.insert(x)
            }
        }
        return try machine.advance(seconds: min(max(seconds, 0), 600), input: held)
    }

    /// Sets a step going, and waits for it.
    func step(_ a: Args) throws -> [String: Any] {
        _ = try command("step", a)
        let why = try machine.advance(seconds: a["timeout"] as? Double ?? 10, input: nil)
        if why == nil {
            _ = try command("cancel_step")
            return try place(["text": "It hasn’t got there yet, and has been left where it is."])
        }
        return try place(why)
    }

    static func passes(_ name: String, _ about: String, _ properties: [String: [String: Any]] = [:], required: [String] = [], command: String? = nil, alone: Bool = false) -> Tool {
        Tool(name: name, about: about, properties: properties, required: required) { t, a in pretty(alone ? try Swan.command(name, a) : try t.command(command ?? name, a)) }
    }

    // MARK: The tools

    static let tools: [Tool] = [
        passes("status", "What's in the console and what it's doing: the game, where the program is, time, picture size."),
        Tool(name: "open", about: "Put a game in and switch on: a cartridge (ws, wsc, pc2), zipped or not, or 80186 source (asm, as NASM has it), which is assembled, with its labels and lines known to the debugger.",
             properties: ["path": text("The file"), "console": choice("Which console: auto goes by the cartridge", Swan.consoles), "turn": choice("Which way the picture's turned: auto goes by the game", Swan.turns),
                          "boot": text("The user's own copy of the console's boot ROM, to start it with instead of MacSwan's"), "headphones": flag("False for the console's own speaker, which hasn't stereo or Hyper Voice"), "owner": text("Whose console it is: some games use the name")], required: ["path"]) { t, a in
            pretty(try t.machine.open(a["path"] as? String ?? "", setup: Setup(a)))
        },
        passes("cartridge", "What's in: title, maker, size, CRC, checksum, which console it's for, how it's held, its mapper, what it saves in, and whether it has a clock."),
        Tool(name: "reset", about: "Start again, without losing what's in memory.") { t, _ in _ = try t.command("reset"); return try t.place(["text": "Reset."]) },
        Tool(name: "power_cycle", about: "Switch the console off and on again.") { t, _ in _ = try t.command("power_cycle"); return try t.place(["text": "Off and on again."]) },
        Tool(name: "run", about: "Let the console run for some emulated seconds. Says so if a breakpoint stops it first.",
             properties: ["seconds": number("How long (1)")]) { t, a in
            try t.place(try t.run((a["seconds"] as? NSNumber)?.doubleValue ?? 1))
        },
        Tool(name: "press", about: "Hold buttons on a controller for a time, let go, then run on for a moment.",
             properties: ["buttons": buttons, "seconds": number("How long to hold them (0.1)"), "after": number("How long to run on afterwards (0.25)")],
             required: ["buttons"]) { t, a in
            let why = try t.run((a["seconds"] as? NSNumber)?.doubleValue ?? 0.1, buttons: a["buttons"] as? [String] ?? [])
            return try t.place(try why ?? t.run((a["after"] as? NSNumber)?.doubleValue ?? 0.25))
        },
        Tool(name: "play", about: "A sequence of button presses in one go, for menus and combos.",
             properties: ["steps": ["type": "array", "items": ["type": "object", "properties": ["buttons": buttons, "seconds": number("How long (0.1)")]] as [String: Any],
                                    "description": "In order; no buttons is a wait"]], required: ["steps"]) { t, a in
            for s in a["steps"] as? [[String: Any]] ?? [] {
                if let why = try t.run((s["seconds"] as? NSNumber)?.doubleValue ?? 0.1, buttons: s["buttons"] as? [String] ?? []) { return try t.place(why) }
            }
            return try t.place(try t.run(0.1))
        },
        Tool(name: "screenshot", about: "The picture on the screen now.") { t, _ in
            let p = try t.machine.use { $0.picture() }
            guard let png = p.enlarged?.png else { return errorResult("There’s no picture.") }
            return imageResult(png, "\(p.width) x \(p.height), frame \(p.number)")
        },
        Tool(name: "view_video", about: "What's in memory as a picture: all the tiles, either whole screen (screen 2 is in front), every sprite, one of them, or the sixteen palettes.",
             properties: ["what": choice("Which", ["tiles", "map", "sprites", "sprite", "palette"]),
                          "bg": number("For map: screen 1 or 2"), "palette": number("For tiles: which palette, 0 to 15"), "first": number("For tiles: the first (0)"),
                          "columns": number("For tiles: how many to a row (32)"), "number": number("For sprite: which, 0 to 127")],
             required: ["what"]) { t, a in
            let what = a["what"] as? String ?? ""
            let r = try t.machine.use { s -> (Int, Int, [UInt32]) in
                if let p = s.picture(of: what, a) { return p }
                // (For why not.)
                _ = try s.command("save_picture", a.merging(["path": "/dev/null"]) { $1 })
                throw SwanError("There’s no picture of that.")
            }
            // Palettes and the like are tiny.
            let n = max(1, min(16, 256 / max(1, r.0)))
            let px = n == 1 ? r.2 : (0..<r.1 * n).flatMap { y in (0..<r.0 * n).map { x in r.2[y / n * r.0 + x / n] } }
            guard let png = CGImage.pixels(px, width: r.0 * n, height: r.1 * n, alpha: true)?.png else { return errorResult("There’s no picture of that.") }
            return imageResult(png, "\(r.0) x \(r.1)" + (n > 1 ? ", \(n) times its size" : ""))
        },
        passes("keep", "Take an instant snapshot of the whole console, under a name.", ["name": text("What to call it")]),
        Tool(name: "restore", about: "Go back to a kept snapshot, exactly.", properties: ["name": text("Which")]) { t, a in
            _ = try t.command("restore", a); return try t.place(["text": "Restored."])
        },
        passes("snapshots", "The snapshots that have been kept."),
        Tool(name: "save_state", about: "Save the console to a file.", properties: ["path": text("Where")], required: ["path"]) { t, a in
            try t.machine.use { $0.saveState() }.write(to: URL(fileURLWithPath: a["path"] as? String ?? ""))
            return textResult("Saved.")
        },
        Tool(name: "load_state", about: "Load a saved console from a file.", properties: ["path": text("Which")], required: ["path"]) { t, a in
            let d = try Data(contentsOf: URL(fileURLWithPath: a["path"] as? String ?? ""))
            try t.machine.use { try $0.loadState(d) }
            return try t.place(["text": "Loaded."])
        },
        passes("set_input", "Hold buttons down until told otherwise (press is easier).",
               ["buttons": buttons], command: "input"),
        passes("options", "Things to switch off, to see or hear what's left.", ["mutedVoices": number("A mask of the sound channels to silence: the four, then Hyper Voice"), "hiddenLayers": number("A mask of what not to draw: 2 screen 1, 4 screen 2, 8 sprites"), "headphones": flag("Whether they're in")]),
        Tool(name: "pause", about: "Hold the console still (in the app).") { t, _ in try t.machine.setRunning(false); return try t.place(["text": "Paused."]) },
        Tool(name: "continue", about: "Carry on after a breakpoint. In the app it then runs by itself; without a window, for up to `seconds`.",
             properties: ["seconds": number("How long to wait for the next breakpoint (5)")]) { t, a in
            let why = try t.machine.advance(seconds: a["seconds"] as? Double ?? 5, input: nil)
            if why == nil { try? t.machine.setRunning(true) }
            return try t.place(why ?? ["text": "Still running: nothing stopped it."])
        },
        Tool(name: "step", about: "Step the CPU: into (one instruction, or `count`), over calls, out of the subroutine, by source line, or to the next frame, scanline or interrupt.",
             properties: ["kind": choice("What to step", ["into", "over", "out", "line", "line_over", "frame", "scanline", "interrupt"]),
                          "count": number("How many (1)"), "line": number("The scanline to stop at")]) { t, a in try t.step(a) },
        Tool(name: "run_to", about: "Run until the program reaches an address.",
             properties: ["address": address("Where to stop."), "timeout": number("Emulated seconds to wait (10)")], required: ["address"]) { t, a in
            var a = a; a["kind"] = "to"; return try t.step(a)
        },
        Tool(name: "step_back", about: "Undo instructions: the console goes back in time.", properties: ["count": number("How many (1)")]) { t, a in
            _ = try t.command("back", a); return try t.place(nil)
        },
        Tool(name: "reverse_continue", about: "Run backwards to the last time a breakpoint or watchpoint would have stopped it: who wrote this value?") { t, _ in
            let r = try t.command("reverse_continue") as? [String: Any]
            return try t.place(r?["reason"] as? [String: Any])
        },
        Tool(name: "rewind", about: "Go back some seconds (up to about a minute).", properties: ["seconds": number("How far (1)")]) { t, a in
            _ = try t.command("rewind", a); return try t.place(nil)
        },
        Tool(name: "registers", about: "The processor's registers, and whether it's halted.") { t, a in
            let r = try t.command("registers") as? [String: Any] ?? [:]
            let row = { (l: Any?) in (l as? [[String: Any]] ?? []).map { "\($0["name"] ?? "")=" + String(format: "%0\(($0["bits"] as? Int ?? 16) / 4)Xh", ($0["value"] as? Int) ?? 0) }.joined(separator: " ") }
            return textResult(row(r["main"]) + " flags=\(r["flags"] ?? "")" + " pc=\(hex(r["pc"]))" + (r["halted"] as? Bool == true ? " (halted, until an interrupt)" : ""))
        },
        passes("set_register", "Change a register.", ["name": text("ax, al, ah and so on, si, di, bp, sp, cs, ds, es, ss, ip, psw; or pc, for a whole address"), "value": address("Its new value.")], required: ["name", "value"]),
        Tool(name: "read_memory", about: "Memory, as hex and text.", properties: ["address": address("Where."), "length": number("How many bytes (128)"), "space": spaces], required: ["address"]) { t, a in
            var a = a; a["length"] = min((a["length"] as? NSNumber)?.intValue ?? 128, 16384)
            let r = try t.command("peek", a) as? [String: Any] ?? [:]
            let at = UInt32(truncatingIfNeeded: (r["address"] as? NSNumber)?.int64Value ?? 0)
            let b = Array((r["hex"] as? String ?? "").utf8)
            let bytes = stride(from: 0, to: b.count, by: 2).compactMap { UInt8(String(decoding: b[$0..<$0 + 2], as: UTF8.self), radix: 16) }
            return textResult(stride(from: 0, to: bytes.count, by: 16).map { i in
                let row = bytes[i..<min(i + 16, bytes.count)]
                let h = row.map { String(format: "%02X", $0) }.joined(separator: " ").padding(toLength: 47, withPad: " ", startingAt: 0)
                return hex(NSNumber(value: at &+ UInt32(i))).replacingOccurrences(of: "0x", with: "") + "  " + h + "  " + String(row.map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "." })
            }.joined(separator: "\n"))
        },
        passes("write_memory", "Change memory: hex bytes, text, or a value of a size.",
               ["address": address("Where."), "hex": text("Bytes, such as \"0A 00\""), "text": text("Text"), "value": address("A number."), "size": number("Its size, 1 to 4 bytes: otherwise, as many as it needs"), "space": spaces],
               required: ["address"], command: "poke"),
        passes("search_memory", "Find bytes, text or a value in RAM, the console's or the cartridge's. Give an earlier search's addresses as `within` to narrow it down as the value changes.",
               ["hex": text("Bytes"), "text": text("Text"), "value": address("A number."), "size": number("1 to 4 bytes: otherwise, as many as it needs"),
                "within": ["type": "array", "items": ["type": "integer"], "description": "Addresses to look at again"], "max": number("How many to list (100)")], command: "search"),
        Tool(name: "disassemble", about: "The code at an address (or where the program is).",
             properties: ["address": address("Where (PC)."), "count": number("Instructions (24)"), "before": number("Instructions before it to show too")]) { t, a in
            var a = a; if a["count"] == nil { a["count"] = 24 }
            let l = try t.command("disassemble", a) as? [[String: Any]] ?? []
            return textResult(l.map { d in
                let head = (d["symbol"] as? String).map { "\($0):\n" } ?? ""
                let mark = d["current"] as? Bool == true ? "→" : d["breakpoint"] != nil ? "●" : " "
                let note = (d["note"] as? String).map { "   ; \($0)" } ?? ""
                return "\(head)\(mark) \(hex(d["address"]))  \((d["hex"] as? String ?? "").padding(toLength: 21, withPad: " ", startingAt: 0))  \(d["text"] ?? "")\(note)"
            }.joined(separator: "\n"))
        },
        passes("assemble", "Assemble 80186 code, as NASM has it, at an address, and write it there with write.",
               ["address": address("Where it goes."), "source": text("One instruction, label or directive to a line"), "write": flag("Put it in memory")], required: ["address", "source"]),
        passes("add_breakpoint", "Stop when code runs (execute), memory or a hardware register is read or written (read, write, access), an interrupt is taken, a line of the picture is reached (scanline), or the program goes wrong (crash: a division that can't be done, or running where there's nothing). Ports count as memory, by name.",
               ["kind": choice("What sort (execute)", ["execute", "read", "write", "access", "interrupt", "scanline", "crash"]),
                "address": address("Where; for scanline, the line."), "length": number("Bytes to watch (1)"),
                "source": choice("For interrupt: whose. vblank's at the end of each picture, and line at the line in LINE_CMP", ["any", "serial_send", "key", "cartridge", "serial_receive", "line", "vblank_timer", "vblank", "hblank_timer"]), "file": text("Or a source file…"), "line": number("…and line"),
                "condition": text("Only when this is true, such as ax == 5 && w[0400h] > 100"), "log": text("Don't stop: log this, with {expressions}"),
                "ignore": number("Let it pass this many times first")]),
        passes("breakpoints", "The breakpoints, and how often each has been met."),
        passes("update_breakpoint", "Change a breakpoint.", ["id": number("Which"), "enabled": flag("On or off"), "condition": text("A condition"), "log": text("Text to log"), "ignore": number("Times to ignore")], required: ["id"]),
        passes("delete_breakpoint", "Delete a breakpoint, or all of them.", ["id": number("Which"), "all": flag("All of them")]),
        passes("call_stack", "Who called whom to get here."),
        passes("evaluate", "Work out an expression: registers, symbols, b[…], w[…] and l[…] for memory, and C's operators.", ["expression": text("Such as w[0400h + bx] & 0FFh")], required: ["expression"]),
        passes("hardware", "The hardware's state: the picture and its icons, the screens and windows, the palettes, the copiers, the timers, interrupts, the sound channels, the banks, the serial port and the buttons."),
        passes("serial", "What the program's sent out of the serial port, as text and as hex: homebrew often says things there.", ["since": number("Only after so many bytes")]),
        passes("sprites", "All 128 sprites the picture was drawn with: where, which tile and palette, which way round, and whether it's in front of screen 2."),
        passes("picture_log", "What was written to the display's ports in the last frame, with the line and dot: raster effects. The first call turns it on; then run a frame.", ["max": number("How many (2000)")]),
        passes("trace", "Record every instruction. Turn it on, run, then read the last of them with the values they made.", ["on": flag("Start or stop"), "count": number("How many to list (100)")]),
        passes("profile", "Find where the time goes, by function. Turn it on, run, then read it.", ["on": flag("Start or stop"), "clear": flag("Start again from nothing"), "max": number("How many functions (40)")]),
        passes("debug_log", "What log points have written.", ["since": number("Only lines after this number")], command: "log"),
        passes("load_symbols", "Names for addresses, from the ELF file the Wonderful toolchain makes, which has source lines too, or lines of \"address name\".",
               ["path": text("The file"), "replace": flag("Forget the others")], required: ["path"]),
        passes("find_symbols", "Look symbols up by name.", ["text": text("Part of the name"), "max": number("How many (100)")]),
        passes("add_symbol", "Name an address.", ["name": text("Its name"), "address": address("Where.")], required: ["name", "address"]),
        Tool(name: "save_ram", about: "Write what's been saved on the cartridge to a file (.sav).", properties: ["path": text("Where")], required: ["path"]) { t, a in
            pretty(try t.command("save_ram", a))
        },
        passes("load_ram", "Put saved games (.sav) back on the cartridge. Best followed by a reset.", ["path": text("Which")], required: ["path"]),
        passes("build", "Assemble a program's source to a cartridge that runs elsewhere (.ws or .wsc), without running it.", ["path": text("The source"), "to": text("Where that goes")], required: ["path", "to"], alone: true),
    ]
}
