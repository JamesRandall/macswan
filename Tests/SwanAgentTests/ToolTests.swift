import Foundation
import SwanKit
import Testing
@testable import SwanAgent

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let moths = root.appendingPathComponent("resources/programs/Moths.asm").path

private func tools(_ open: Bool = true) throws -> SwanTools {
    let t = SwanTools(machine: HeadlessMachine())
    if open { #expect(t.call("open", ["path": moths])["isError"] == nil) }
    return t
}
private func text(_ r: [String: Any]) -> String {
    (r["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
}

@Test func everyToolHasAGoodSchema() throws {
    let l = try tools(false).toolList
    #expect(Set(l.map { $0["name"] as! String }).count == l.count)
    #expect(JSONSerialization.isValidJSONObject(l))
    for t in l {
        let s = t["inputSchema"] as! [String: Any], p = s["properties"] as! [String: Any]
        for r in s["required"] as! [String] { #expect(p[r] != nil, "\(t["name"]!) requires \(r)") }
    }
}

@Test func debugsAProgram() throws {
    let t = try tools()
    #expect(text(t.call("run", ["seconds": 1.007])).contains("frame"))
    // A little loop in memory, that counts in ax.
    #expect(t.call("assemble", ["address": "3000h", "source": "cli\nxor ax, ax\nagain: inc ax\njmp again", "write": true])["isError"] == nil)
    _ = t.call("add_symbol", ["name": "counting", "address": 0x3003])
    for (n, v) in [("irqon", 0), ("cs", 0), ("ip", 0x3000)] { _ = t.call("set_register", ["name": n, "value": v]) }
    _ = t.call("add_breakpoint", ["address": "counting", "condition": "ax == 9"])
    let r = text(t.call("continue", [:]))
    #expect(r.contains("counting"), "\(r)")
    #expect(text(t.call("evaluate", ["expression": "ax"])).contains("9"))
    #expect(text(t.call("disassemble", ["count": 1])).contains("inc"))
    #expect(t.call("step_back", ["count": 2])["isError"] == nil)
    #expect(text(t.call("evaluate", ["expression": "ax"])).contains("8"))
    let shot = (t.call("screenshot", [:])["content"] as! [[String: Any]])[0]
    #expect(Data(base64Encoded: shot["data"] as! String)!.starts(with: [0x89, 0x50, 0x4E, 0x47]))
}

@Test func mistakesAreExplained() throws {
    let t = try tools()
    for (n, a) in [("nope", [:]), ("press", ["buttons": ["fire"]]), ("open", [:]), ("open", ["path": "/nowhere.ws"]), ("evaluate", ["expression": "1 +"])] as [(String, [String: Any])] {
        let r = t.call(n, a)
        #expect(r["isError"] as? Bool == true && !text(r).isEmpty, "\(n)")
    }
}

@Test func needsAGame() throws {
    let r = try tools(false).call("run", ["seconds": 1])
    #expect(r["isError"] as? Bool == true && text(r).contains("no game in"))
}
