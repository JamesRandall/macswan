import Foundation
#if canImport(Glibc)
import Glibc
#endif
import SwanKit

/// The Debug Adapter Protocol, over stdio or a socket, so VS Code (and others) can debug
/// WonderSwan programs: source lines from its own assembler or a listing, or disassembly.
public final class DAPServer: @unchecked Sendable {
    let machine: AgentMachine
    private let input: FileHandle, to: FileHandle
    private let output = NSLock()
    private var sequence = 0
    private let work = DispatchQueue(label: "macswan.dap")
    private var running = false
    private var stopOnEntry = false
    /// Stop as soon as it’s attached.
    private var attached = false
    private var buffer = Data()
    /// Breakpoint ids by where they came from, to replace them when it changes.
    private var bySource: [String: [Int]] = [:]
    private var asked: [String: [Object]] = [:]
    private var launched: Object?
    private var logged = 0

    public init(machine: AgentMachine, input: FileHandle = .standardInput, output: FileHandle = .standardOutput) {
        self.machine = machine
        self.input = input
        to = output
    }

    typealias Object = [String: Any]

    // MARK: Messages

    private func send(_ m: Object) {
        output.lock(); defer { output.unlock() }
        sequence += 1
        var m = m
        m["seq"] = sequence
        guard let d = try? JSONSerialization.data(withJSONObject: m) else { return }
        try? to.write(contentsOf: Data("Content-Length: \(d.count)\r\n\r\n".utf8) + d)
    }
    private func event(_ name: String, _ body: Object = [:]) { send(["type": "event", "event": name, "body": body]) }

    private func read() -> Object? {
        while true {
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
                let n = head.split(separator: "\r\n").compactMap { l -> Int? in
                    let p = l.split(separator: ":", maxSplits: 1)
                    return p.count == 2 && p[0].lowercased() == "content-length" ? Int(p[1].trimmingCharacters(in: .whitespaces)) : nil
                }.first ?? 0
                if buffer.distance(from: end.upperBound, to: buffer.endIndex) >= n {
                    let stop = buffer.index(end.upperBound, offsetBy: n)
                    let body = buffer[end.upperBound..<stop]
                    let m = try? JSONSerialization.jsonObject(with: body) as? Object
                    buffer = Data(buffer[stop...])
                    return m ?? [:]
                }
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            #if canImport(Darwin)
            let n = Darwin.read(input.fileDescriptor, &chunk, chunk.count)
            #else
            let n = Glibc.read(input.fileDescriptor, &chunk, chunk.count)
            #endif
            guard n > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }

    public func run() {
        while let m = read() {
            guard m["type"] as? String == "request", let c = m["command"] as? String else { continue }
            let a = m["arguments"] as? Object ?? [:]
            var reply: Object = ["type": "response", "request_seq": m["seq"] ?? 0, "command": c]
            // Whatever it's doing gives way: the console answers between slices.
            let wasRunning = running
            if running { halt() }
            do {
                reply["success"] = true
                reply["body"] = try handle(c, a)
            } catch {
                reply["success"] = false
                reply["message"] = error.localizedDescription
            }
            send(reply)
            if c == "initialize" { event("initialized") }
            if c == "disconnect" || c == "terminate" { break }
            after(c, wasRunning: wasRunning)
        }
        halt()
        // An app's console goes on without us.
        for id in bySource.values.joined() { _ = try? command("delete_breakpoint", ["id": id]) }
        try? machine.setRunning(true)
    }

    private func halt() {
        running = false
        machine.interrupt()
        work.sync {}
    }

    /// What a request sets going, once it's been answered.
    private func after(_ c: String, wasRunning: Bool) {
        switch c {
        case "configurationDone":
            if attached { stopped("entry", nil) } else if stopOnEntry { goToEntry() } else { go() }
        case "continue", "next", "stepIn", "stepOut": go()
        case "pause": if wasRunning { stopped("pause", nil) }
        case "stepBack", "reverseContinue", "restart": if c == "restart" { go() } else { stopped("step", nil) }
        default: if wasRunning { go() }
        }
    }

    /// Paused where it begins: in the app's window it'll have been running since it was opened.
    private func fromTheStart() throws {
        try machine.setPaused()
        _ = try command("power_cycle")
    }

    private func goToEntry() {
        work.async { [self] in
            // (It's just been switched on, so it's there already.)
            stopped("entry", nil)
        }
    }

    private func go() {
        running = true
        work.async { [self] in
            let why = try? machine.runOn(while: { [self] in self.prints(); return self.running })
            prints()
            guard running else { return }
            running = false
            // (With no reason, someone paused it in the app.)
            stopped(why == nil ? "pause" : why!["kind"] as? String == "step" ? "step" : "breakpoint", why)
        }
    }

    private func prints() {
        guard let l = try? machine.use({ [logged] s in s.object("log", ["since": logged]) }) else { return }
        logged = l["last"] as? Int ?? logged
        for line in l["lines"] as? [Object] ?? [] { event("output", ["category": "console", "output": (line["text"] as? String ?? "") + "\n"]) }
    }

    private func stopped(_ reason: String, _ why: Object?) {
        var b: Object = ["reason": reason, "threadId": 1, "allThreadsStopped": true]
        if let t = why?["text"] as? String { b["text"] = t; b["description"] = t }
        if let i = why?["breakpoint"] as? Int { b["hitBreakpointIds"] = [i] }
        event("stopped", b)
    }

    // MARK: Requests

    private func command(_ n: String, _ a: Object = [:]) throws -> Any { try machine.use { try $0.command(n, a) } }
    private func hex(_ v: Any?) -> String { Swan.hex(v) }
    private static let flags = [("Overflow", 0x800), ("Down", 0x400), ("Interrupts on", 0x200), ("Trap", 0x100), ("Sign", 0x80), ("Zero", 0x40), ("Half carry", 0x10), ("Parity", 4), ("Carry", 1)]

    private func handle(_ c: String, _ a: Object) throws -> Object {
        switch c {
        case "initialize":
            return ["supportsConfigurationDoneRequest": true, "supportsConditionalBreakpoints": true, "supportsHitConditionalBreakpoints": true,
                    "supportsLogPoints": true, "supportsStepBack": true, "supportsSetVariable": true, "supportsReadMemoryRequest": true,
                    "supportsWriteMemoryRequest": true, "supportsDisassembleRequest": true, "supportsInstructionBreakpoints": true,
                    "supportsSteppingGranularity": true, "supportsEvaluateForHovers": true, "supportsRestartRequest": true, "supportsFunctionBreakpoints": true,
                    "supportsDataBreakpoints": true, "supportsTerminateRequest": true,
                    "exceptionBreakpointFilters": [["filter": "crash", "label": "BRK, and running where there’s only hardware", "default": true]]]
        case "launch":
            guard let p = a["program"] as? String else { throw SwanError("The launch configuration needs a “program”: 80186 source or a cartridge.") }
            _ = try machine.open(p, setup: Setup(a))
            launched = a
            try fromTheStart()
            if let s = a["symbols"] as? String { _ = try command("load_symbols", ["path": s]) }
            stopOnEntry = a["stopOnEntry"] as? Bool ?? false
            return [:]
        case "attach":
            try machine.setPaused()
            if let s = a["symbols"] as? String { _ = try command("load_symbols", ["path": s]) }
            attached = a["stopOnEntry"] as? Bool ?? false
            return [:]
        case "restart":
            try machine.setPaused()
            // Assembled afresh, if it's source; with the breakpoints it had.
            let wanted = asked
            if let l = (a["arguments"] as? Object) ?? launched, let p = l["program"] as? String {
                _ = try machine.open(p, setup: Setup(l))
                try fromTheStart()
                if let s = l["symbols"] as? String { _ = try command("load_symbols", ["path": s]) }
                bySource = [:]
                for (k, v) in wanted { _ = try replace(k, v) }
            } else { _ = try command("power_cycle") }
            logged = 0
            return [:]
        case "configurationDone", "disconnect", "terminate", "pause": return [:]
        case "setBreakpoints":
            let source = a["source"] as? Object ?? [:]
            let file = source["path"] as? String ?? source["name"] as? String ?? ""
            return ["breakpoints": try replace(file, (a["breakpoints"] as? [Object] ?? []).map { $0.merging(["file": file]) { x, _ in x } })]
        case "setInstructionBreakpoints":
            return ["breakpoints": try replace("*instructions", (a["breakpoints"] as? [Object] ?? []).map { b in
                var b = b
                b["address"] = "(\(b["instructionReference"] as? String ?? "0")) + \(b["offset"] as? Int ?? 0)"
                return b
            })]
        case "setFunctionBreakpoints":
            return ["breakpoints": try replace("*functions", (a["breakpoints"] as? [Object] ?? []).map { $0.merging(["address": $0["name"] ?? ""]) { x, _ in x } })]
        case "dataBreakpointInfo":
            let name = a["name"] as? String ?? ""
            guard let v = try? command("evaluate", ["expression": name]) as? Object else { return ["dataId": NSNull(), "description": "\(name) isn’t in memory."] }
            return ["dataId": hex(v["value"]), "description": "\(name) (\(hex(v["value"])))", "accessTypes": ["read", "write", "readWrite"]]
        case "setDataBreakpoints":
            return ["breakpoints": try replace("*data", (a["breakpoints"] as? [Object] ?? []).map { b in
                var b = b
                b["address"] = b["dataId"]
                b["kind"] = ["read": "read", "readWrite": "access"][b["accessType"] as? String ?? ""] ?? "write"
                return b
            })]
        case "setExceptionBreakpoints":
            let on = (a["filters"] as? [String] ?? []).contains("crash")
            return ["breakpoints": try replace("*crash", on ? [["kind": "crash"]] : [])]
        case "threads": return ["threads": [["id": 1, "name": "V30MZ"]]]
        case "stackTrace":
            let l = try command("call_stack") as? [Object] ?? []
            let frames = l.enumerated().map { i, f -> Object in
                var o: Object = ["id": i + 1, "name": f["name"] as? String ?? hex(f["pc"]), "line": 0, "column": 0, "instructionPointerReference": hex(f["pc"])]
                if let file = f["file"] as? String, let line = f["line"] as? Int {
                    o["source"] = ["name": (file as NSString).lastPathComponent, "path": file]
                    o["line"] = line
                }
                return o
            }
            return ["stackFrames": frames, "totalFrames": frames.count]
        case "scopes":
            return ["scopes": [["name": "V30MZ", "variablesReference": 1, "expensive": false, "presentationHint": "registers"], ["name": "Flags", "variablesReference": 2, "expensive": false]]]
        case "variables":
            let r = try command("registers") as? Object ?? [:]
            if a["variablesReference"] as? Int == 2 {
                let p = r["psw"] as? Int ?? 0
                return ["variables": Self.flags.map { n, bit -> Object in ["name": n, "value": p & bit == 0 ? "0" : "1", "variablesReference": 0] }]
            }
            let l = r["main"] as? [Object] ?? []
            return ["variables": l.map { v -> Object in
                let n = v["value"] as? Int ?? 0
                return ["name": v["name"] ?? "", "value": String(format: "0x%0\((v["bits"] as? Int ?? 16) / 4)X", n), "variablesReference": 0, "memoryReference": hex(n)]
            }]
        case "setVariable":
            if a["variablesReference"] as? Int == 2, let bit = Self.flags.first(where: { $0.0 == a["name"] as? String })?.1 {
                let on = !["0", "0h", "00h", "0x0", "false"].contains(a["value"] as? String ?? "0"), p = (try command("registers") as? Object)?["psw"] as? Int ?? 0
                _ = try command("set_register", ["name": "psw", "value": on ? p | bit : p & ~bit])
                return ["value": on ? "1" : "0"]
            }
            let v = try command("set_register", ["name": a["name"] ?? "", "value": a["value"] ?? "0"]) as? Object
            return ["value": hex(v?["value"])]
        case "evaluate":
            let e = a["expression"] as? String ?? ""
            let v = try command("evaluate", ["expression": e]) as? Object ?? [:]
            var s = "\(hex(v["value"])) (\(v["signed"] ?? 0))"
            if let n = v["symbol"] as? String { s += " \(n)" }
            return ["result": s, "variablesReference": 0, "memoryReference": hex(v["value"])]
        case "continue": return ["allThreadsContinued": true]
        case "next", "stepIn", "stepOut":
            let byLine = a["granularity"] as? String != "instruction"
            let kind = c == "stepOut" ? "out" : c == "next" ? (byLine ? "line_over" : "over") : (byLine ? "line" : "into")
            _ = try command("step", ["kind": kind])
            return [:]
        case "stepBack": _ = try command("back"); return [:]
        case "reverseContinue": _ = try command("reverse_continue"); return [:]
        case "readMemory":
            let at = "(\(a["memoryReference"] as? String ?? "0")) + \(a["offset"] as? Int ?? 0)"
            let r = try command("peek", ["address": at, "length": a["count"] ?? 0]) as? Object ?? [:]
            let h = Array((r["hex"] as? String ?? "").utf8)
            let d = Data(stride(from: 0, to: h.count, by: 2).compactMap { UInt8(String(decoding: h[$0..<$0 + 2], as: UTF8.self), radix: 16) })
            return ["address": hex(r["address"]), "data": d.base64EncodedString()]
        case "writeMemory":
            let d = Data(base64Encoded: a["data"] as? String ?? "") ?? Data()
            _ = try command("poke", ["address": "(\(a["memoryReference"] as? String ?? "0")) + \(a["offset"] as? Int ?? 0)", "hex": d.map { String(format: "%02X", $0) }.joined()])
            return ["bytesWritten": d.count]
        case "disassemble":
            // (Instructions are of any length, so going back's by asking for some before.)
            let skip = a["instructionOffset"] as? Int ?? 0, count = a["instructionCount"] as? Int ?? 32
            let at = "(\(a["memoryReference"] as? String ?? "0")) + \(a["offset"] as? Int ?? 0)"
            var l = try command("disassemble", ["address": at, "count": max(0, skip) + count, "before": max(0, -skip)]) as? [Object] ?? []
            l.removeFirst(min(l.count, max(0, skip)))
            l = Array(l.prefix(count))
            return ["instructions": l.map { d -> Object in
                var o: Object = ["address": hex(d["address"]), "instruction": d["text"] ?? "", "instructionBytes": d["hex"] ?? ""]
                if let s = d["symbol"] { o["symbol"] = s }
                if let f = d["file"] as? String, let n = d["line"] as? Int { o["location"] = ["name": (f as NSString).lastPathComponent, "path": f]; o["line"] = n }
                return o
            }]
        default: throw SwanError("MacSwan doesn’t do “\(c)”.")
        }
    }

    /// Swaps one source's breakpoints for new ones, saying which could be set.
    private func replace(_ source: String, _ wanted: [Object]) throws -> [Object] {
        asked[source] = wanted
        for id in bySource[source] ?? [] { _ = try? command("delete_breakpoint", ["id": id]) }
        var ids: [Int] = []
        let out = wanted.map { b -> Object in
            var a: Object = [:]
            for k in ["address", "file", "line", "condition", "kind"] { if let v = b[k] { a[k] = v } }
            if let m = b["logMessage"] as? String, !m.isEmpty { a["log"] = m }
            if let n = (b["hitCondition"] as? String).flatMap({ Int($0.filter(\.isNumber)) }) { a["ignore"] = max(0, n - 1) }
            do {
                let r = try command("add_breakpoint", a) as? Object ?? [:]
                let id = r["id"] as? Int ?? 0
                ids.append(id)
                var o: Object = ["id": id, "verified": true, "instructionReference": hex(r["address"])]
                if b["file"] != nil, let l = r["line"] as? Int { o["line"] = l }
                return o
            } catch { return ["verified": false, "message": error.localizedDescription] }
        }
        bySource[source] = ids
        return out
    }
}

extension AgentMachine {
    /// Held still, if it's the sort that isn't already.
    func setPaused() throws { try setRunning(false) }
}
