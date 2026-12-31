import Foundation
import SwanAgent
import SwanKit
#if os(macOS)
import QuartzCore
#endif

/// Runs the console on its own thread. Everything else talks to it with
/// `send` and `ask`, whose closures run there between slices of emulation,
/// and reads what it publishes under a lock.
final class EmulatorHost: @unchecked Sendable {
    struct Published {
        var picture = Picture()
        var now: UInt64 = 0
        /// The game's just saved.
        var saving = false
        var crashed = false
        /// Of real time, lately.
        var speed = 0.0
        var refresh = 75.0
        /// What's lit beside the picture, by name; and whether that's in colours or in greys.
        var icons: [String] = []
        var colour = true
    }

    let audio = AudioOutput()
    private let condition = NSCondition()
    private var commands: [(Swan) -> Void] = []
    private var state = Published()
    private var stopping = false
    private var paused = false
    private var unlimited = false
    private var held: PadButtons = []
    private var agentHeld: PadButtons?
    private var agentRun: (end: UInt64, done: ([String: Any]?) -> Void)?
    private var recorder: VideoRecorder?
    private var ended = false
    /// Why the debugger stopped it, until it goes on.
    private var stopped: [String: Any]?

    /// Called on the emulation thread. The first has whether an agent was running it.
    var onStop: (([String: Any], Bool) -> Void)?
    var onSaved: ((Data) -> Void)?
    let hz: Double
    /// Otherwise macOS slows it right down when its windows are covered and it's making no sound: and an agent may be using it.
    private let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "The console’s on")

    init(swan: Swan) {
        hz = swan.hz
        let t = Thread { [self] in loop(swan) }
        t.name = "MacSwan console"
        t.stackSize = 4 << 20
        t.qualityOfService = .userInteractive
        t.start()
        if !AppSettings.isSelfTest { audio.start() }
    }

    // MARK: From other threads

    var published: Published { condition.lock(); defer { condition.unlock() }; return state }

    /// Says whether it'll be done: it won't once it's been switched off.
    @discardableResult func send(_ body: @escaping (Swan) -> Void) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard !ended else { return false }
        commands.append(body)
        condition.signal()
        return true
    }
    private static let off = SwanError("That game’s been taken out.")
    /// Waits for the answer: not from the emulation thread.
    func ask<T>(_ body: @escaping (Swan) throws -> T) throws -> T {
        let done = DispatchSemaphore(value: 0)
        var r: Result<T, Error>!
        guard send({ s in r = Result { try body(s) }; done.signal() }) else { throw Self.off }
        done.wait()
        return try r.get()
    }
    func answer<T: Sendable>(_ body: @escaping @Sendable (Swan) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            if !send({ s in c.resume(with: Result { try body(s) }) }) { c.resume(throwing: Self.off) }
        }
    }

    var isPaused: Bool {
        get { condition.lock(); defer { condition.unlock() }; return paused }
        set { condition.lock(); paused = newValue; if !newValue { stopped = nil }; condition.signal(); condition.unlock() }
    }
    /// Whether it's stopped, and why if the debugger did it.
    var stop: (Bool, [String: Any]?) { condition.lock(); defer { condition.unlock() }; return (paused, stopped) }
    var isUnlimited: Bool {
        get { condition.lock(); defer { condition.unlock() }; return unlimited }
        set { condition.lock(); unlimited = newValue; condition.unlock() }
    }
    func setInput(_ b: PadButtons) { condition.lock(); held = b; condition.unlock() }
    func setRecorder(_ r: VideoRecorder?) { condition.lock(); recorder = r; condition.unlock() }

    func shutDown() {
        condition.lock()
        stopping = true
        condition.signal()
        while !ended { condition.wait() }
        condition.unlock()
        audio.stop()
        ProcessInfo.processInfo.endActivity(activity)
    }

    /// Runs for an agent: for so long, with its buttons, whether or not it was paused; then as before.
    func advance(seconds: Double, input: PadButtons?) -> [String: Any]? {
        let done = DispatchSemaphore(value: 0)
        var why: [String: Any]?
        let sent = send { [self] s in
            condition.lock()
            agentHeld = input
            agentRun = (s.now + UInt64(seconds * hz), { why = $0; done.signal() })
            condition.unlock()
        }
        if sent { done.wait() }
        return why
    }

    private func finishAgentRun(_ why: [String: Any]?) {
        condition.lock()
        let r = agentRun
        agentRun = nil
        agentHeld = nil
        condition.unlock()
        r?.done(why)
    }

    // MARK: The emulation thread

    private func loop(_ s: Swan) {
        var sound = [Int16](repeating: 0, count: 16384)
        // What's saved on the cartridge.
        let keeps = s.object("cartridge")["battery"] as? Bool == true
        var saved = keeps ? s.ram : Data(), looked = 0.0, glanced = 0.0, changed = 0.0, unsaved = false
        func save() { if unsaved { unsaved = false; onSaved?(saved) } }
        func look() { guard keeps else { return }; let r = s.ram; if r != saved { saved = r; unsaved = true; changed = CACurrentMediaTime() } }
        var due = CACurrentMediaTime(), last = s.now
        var measured = (wall: due, cycles: last)
        publish(s, fresh: true)
        glance(s)
        while true {
            condition.lock()
            while commands.isEmpty, !stopping, paused, agentRun == nil {
                condition.unlock()
                // (Saved games are safe even if it's never resumed.)
                look()
                save()
                condition.lock()
                if commands.isEmpty, !stopping, paused, agentRun == nil { condition.wait() }
                due = CACurrentMediaTime()
            }
            let todo = commands
            commands.removeAll()
            let (stop, still, fast) = (stopping, paused && agentRun == nil, unlimited)
            let buttons = agentHeld ?? held
            condition.unlock()
            for c in todo { c(s) }
            if stop {
                look()
                save()
                // Whoever asked while it was finishing gets an answer; and after that, nobody can ask.
                while true {
                    condition.lock()
                    let late = commands
                    commands.removeAll()
                    if late.isEmpty { ended = true; condition.broadcast() }
                    condition.unlock()
                    if late.isEmpty { break }
                    for c in late { c(s) }
                }
                finishAgentRun(nil)
                return
            }
            if still {
                if !todo.isEmpty { publish(s, fresh: true); glance(s) }
                continue
            }
            if !todo.isEmpty { condition.lock(); let again = !commands.isEmpty; condition.unlock(); if again { continue } }

            s.input(buttons)
            // (A state that's been loaded, or a rewind, is a jump: not time to be waited for.)
            measured.cycles = measured.cycles &+ (s.now &- last)
            last = s.now
            let before = s.now
            var budget: UInt64 = 1_000_000
            condition.lock(); let run = agentRun; condition.unlock()
            if let run { budget = min(budget, run.end > before ? run.end - before : 1) }
            let why = s.run(cycles: budget)

            let n = s.takeAudio(&sound)
            condition.lock(); let recorder = self.recorder; condition.unlock()
            if n > 0 {
                sound.withUnsafeBufferPointer { b in
                    let b = UnsafeBufferPointer(rebasing: b[0..<n])
                    if !fast { audio.push(b) }
                    recorder?.add(sound: b)
                }
            }
            publish(s, fresh: why != .ran)
            if why == .frame, let recorder { recorder.add(published.picture, at: s.now) }
            // Saved a moment after it's stopped changing. (Some games keep more than saves there, and it never does: then every few seconds.)
            let t = CACurrentMediaTime()
            if t - looked > 0.5 {
                looked = t
                let since = changed
                look()
                if unsaved, since == changed || t - since > 5 { save() }
            }
            condition.lock(); state.saving = t - changed < 0.6; condition.unlock()
            if t - glanced > 0.1 { glanced = t; glance(s) }

            if why == .debugger {
                let reason = s.object("stop_reason")
                condition.lock(); paused = true; stopped = reason; let agent = agentRun != nil; condition.unlock()
                if agent { finishAgentRun(reason) }
                onStop?(reason, agent)
                continue
            }
            if let run, s.now >= run.end { finishAgentRun(nil) }

            // Keeping time: by the clock, leaning on how much sound is waiting.
            if t - measured.wall > 0.5 {
                let speed = Double(s.now &- measured.cycles) / hz / (t - measured.wall)
                condition.lock(); state.speed = speed; condition.unlock()
                measured = (t, s.now)
            }
            if fast { due = t; last = s.now; continue }
            var step = Double(s.now &- last) / hz
            last = s.now
            if audio.started { step *= 1 + min(0.01, max(-0.01, (audio.waiting - 0.07) * 0.2)) }
            due += step
            let wait = due - CACurrentMediaTime()
            if wait > 0.0005 { Thread.sleep(forTimeInterval: wait) } else if wait < -0.25 { due = CACurrentMediaTime() }
        }
    }

    private func glance(_ s: Swan) {
        let d = s.object("status")
        condition.lock(); defer { condition.unlock() }
        state.icons = d["icons"] as? [String] ?? []
        state.colour = d["colour"] as? Bool ?? true
    }

    private func publish(_ s: Swan, fresh: Bool) {
        let p = fresh ? s.picture() : nil
        condition.lock(); defer { condition.unlock() }
        if let p { state.picture = p }
        state.now = s.now
        state.crashed = s.isCrashed
        state.refresh = s.refreshRate
    }
}
