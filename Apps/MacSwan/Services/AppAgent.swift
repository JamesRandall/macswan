import Foundation
import Observation
import SwanAgent
import SwanKit

/// What agents have done here.
@MainActor @Observable
final class AgentLog {
    static let shared = AgentLog()
    enum ServerState: Equatable { case notStarted, serving, inUse, failed(String) }
    struct Entry: Identifiable {
        enum Kind { case call(tool: String, arguments: String, result: String, images: [Data], isError: Bool, took: Duration), connected, disconnected }
        let id = UUID()
        let time = Date()
        let kind: Kind
        init(kind: Kind) { self.kind = kind }
    }
    private(set) var entries: [Entry] = []
    var serverState = ServerState.notStarted
    private(set) var connections = 0
    private(set) var callsRunning = 0

    func clear() { entries.removeAll() }
    private func add(_ k: Entry.Kind) {
        entries.append(Entry(kind: k))
        if entries.count > 1000 { entries.removeFirst(100) }
    }
    func connected(_ on: Bool) { connections += on ? 1 : -1; add(on ? .connected : .disconnected) }
    func began() { callsRunning += 1 }
    func ended(_ k: Entry.Kind) { callsRunning -= 1; add(k) }
}

/// The app's console, as agents' tools drive it.
final class AppAgent: AgentMachine, ToolProvider, @unchecked Sendable {
    @MainActor static let shared = AppAgent()
    private lazy var tools = SwanTools(machine: self)
    private var server: AgentSocketServer?

    @MainActor func start() {
        guard server == nil, AppSettings.shared.servesAgents,
              !AppSettings.isSelfTest || ProcessInfo.processInfo.environment["MACSWAN_AGENT_SOCKET"] != nil else { return }
        let s = AgentSocketServer(tools: self, machine: self)
        s.onDebugger = { on in Task { @MainActor in Machine.shared.debuggers += on ? 1 : -1 } }
        s.onConnection = { on in Task { @MainActor in AgentLog.shared.connected(on) } }
        do {
            try s.start()
            server = s
            AgentLog.shared.serverState = .serving
        } catch AgentSocketServer.StartError.inUse {
            AgentLog.shared.serverState = .inUse
        } catch { AgentLog.shared.serverState = .failed(error.localizedDescription) }
    }

    // MARK: ToolProvider: the tools, logged

    var toolList: [[String: Any]] { tools.toolList }
    func call(_ name: String, _ a: [String: Any]) -> [String: Any] {
        DispatchQueue.main.sync { MainActor.assumeIsolated { AgentLog.shared.began() } }
        let clock = ContinuousClock(), from = clock.now
        let r = tools.call(name, a)
        let took = clock.now - from
        let parts = r["content"] as? [[String: Any]] ?? []
        let arguments = a.isEmpty ? "" : (try? JSONSerialization.data(withJSONObject: a, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let entry = AgentLog.Entry.Kind.call(tool: name, arguments: arguments, result: parts.compactMap { $0["text"] as? String }.joined(separator: "\n"),
                                             images: parts.compactMap { ($0["data"] as? String).flatMap { Data(base64Encoded: $0) } },
                                             isError: r["isError"] as? Bool ?? false, took: took)
        Task { @MainActor in
            AgentLog.shared.ended(entry)
            Machine.shared.sync()
        }
        return r
    }

    // MARK: AgentMachine

    private func host() throws -> EmulatorHost {
        guard let h = DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { Machine.shared.host } }) else { throw noGame }
        return h
    }
    func use<T>(_ body: @escaping (Swan) throws -> T) throws -> T { try host().ask(body) }
    func advance(seconds: Double, input: PadButtons?) throws -> [String: Any]? { try host().advance(seconds: seconds, input: input) }
    func setRunning(_ running: Bool) throws {
        try host().isPaused = !running
        Task { @MainActor in Machine.shared.sync() }
    }
    func interrupt() {}
    func runOn(while going: () -> Bool) throws -> [String: Any]? {
        try setRunning(true)
        while going() {
            guard let h = DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { Machine.shared.host } }) else { return nil }
            let (paused, why) = h.stop
            if paused { return why }
            Thread.sleep(forTimeInterval: 0.01)
        }
        try setRunning(false)
        return nil
    }
    var isRunning: Bool { (try? !host().isPaused) ?? false }
    func open(_ path: String, setup: Setup) throws -> Any {
        try DispatchQueue.main.sync { try MainActor.assumeIsolated {
            Windows.open(.console)
            try Machine.shared.start(URL(fileURLWithPath: path), setup: setup)
            return Machine.shared.cartridge?.json ?? [:]
        } }
    }
}
