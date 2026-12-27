import Foundation
import SwanAgent
import SwanKit

let help = """
macswan-mcp: MacSwan for AI agents (MCP) and editors (DAP), over standard input and output.

  macswan-mcp --attach        Drive the console in the MacSwan window (the app must be open)
  macswan-mcp                 Drive a console of its own, without a window
  macswan-mcp --dap           Be a debug adapter, for VS Code and other editors
  macswan-mcp --dap --attach  …debugging in the MacSwan window

  --boot FILE                Your own copy of a console’s boot ROM, instead of MacSwan’s. Repeatable, one for each sort
                             (without --attach: the app has its own setting)
"""

var arguments = Array(CommandLine.arguments.dropFirst())
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

var setup = Setup()
while let i = arguments.firstIndex(of: "--boot") {
    guard i + 1 < arguments.count else { fail("--boot needs a file.") }
    setup.boots = (setup.boots ?? []) + [arguments[i + 1]]
    do {
        guard let r = try Swan.command("system", ["path": arguments[i + 1]]) as? JSON, r["valid"] as? Bool == true else { fail("“\(arguments[i + 1])” isn’t a WonderSwan’s boot ROM.") }
    } catch { fail(error.localizedDescription) }
    arguments.removeSubrange(i...i + 1)
}

if arguments.contains("--help") || arguments.contains("-h") {
    print(help)
} else if let odd = arguments.first(where: { !["--attach", "--dap"].contains($0) }) {
    fail("There’s no “\(odd)” option.\n\n\(help)")
} else if arguments.contains("--attach"), arguments.contains("--dap") {
    do { try DAPRelay.run() } catch { fail(error.localizedDescription) }
} else if arguments.contains("--attach") {
    MCPServer(tools: AppConnection(), instructions: agentInstructions).run()
} else if arguments.contains("--dap") {
    DAPServer(machine: HeadlessMachine(setup: setup)).run()
} else {
    MCPServer(tools: SwanTools(machine: HeadlessMachine(setup: setup)), instructions: agentInstructions).run()
}
