//! The debugger: breakpoints of every sort, stepping, tracing and profiling.
//! None of it changes what the machine does, only when it stops.

use crate::board::{Board, Seen, Watch, PORTS};
use crate::console::{Console, Stop};
use crate::cpu::{self, CS, SP, SS};
use crate::expr::{self, Scope};
use crate::symbols::Symbols;
use std::collections::{HashMap, HashSet, VecDeque};
use std::hash::{BuildHasherDefault, Hasher};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    Execute,
    Read,
    Write,
    Access,
    /// One of the eight things that ask, counting from 1; or any (0).
    Interrupt,
    /// It's divided by nothing, or gone where there's no memory: which means it's crashed.
    Crash,
    /// The picture gets to a line.
    Scanline,
}
pub const KINDS: [(&str, Kind); 7] =
    [("execute", Kind::Execute), ("read", Kind::Read), ("write", Kind::Write), ("access", Kind::Access), ("interrupt", Kind::Interrupt), ("crash", Kind::Crash), ("scanline", Kind::Scanline)];
/// What an interrupt breakpoint's address means.
pub const SOURCES: [&str; 9] = ["any", "serial_send", "key", "cartridge", "serial_receive", "line", "vblank_timer", "vblank", "hblank_timer"];
pub fn source(i: u32) -> String {
    ["any interrupt", "the serial port’s interrupt, when it’s sent something", "a button’s interrupt", "the cartridge’s interrupt", "the serial port’s interrupt, when something’s come", "the line interrupt", "the frame timer’s interrupt", "the interrupt at the end of the picture", "the line timer’s interrupt"][i.min(8) as usize].into()
}

#[derive(Clone, Debug)]
pub struct Breakpoint {
    pub id: u32,
    pub kind: Kind,
    pub address: u32,
    pub length: u32,
    /// Only when this is true (if it isn't empty).
    pub condition: String,
    /// Write this to the log, and carry on.
    pub log: String,
    /// Let it pass this many times first.
    pub ignore: u32,
    pub hits: u32,
    pub enabled: bool,
}

/// What a step is waiting for.
#[derive(Clone, PartialEq, Debug)]
pub enum Goal {
    Instructions(u64),
    /// An address, with the stack at least this high (so not in a deeper call).
    At { pc: u32, sp: u16 },
    /// The stack above this: the call's returned.
    Out(u16),
    Frame(u64),
    /// A line of the picture, after a time.
    Scanline(u8, u64),
    Interrupt(u64),
    /// Another source line: `over` stays out of calls; `away` is where a call being stepped over returns to.
    Line { file: String, line: u32, over: bool, away: Option<(u32, u16)> },
}

#[derive(Clone, Debug, Default)]
pub struct Reason {
    /// "breakpoint" or "step".
    pub kind: String,
    pub text: String,
    pub breakpoint: Option<u32>,
}

#[derive(Clone, Copy)]
pub struct Traced {
    pub pc: u32,
    pub op: [u8; 8],
    pub at: u64,
    /// The registers after it.
    pub r: [u16; 8],
    pub s: [u16; 4],
    pub f: u16,
}

pub struct LogLine {
    pub number: u64,
    pub at: u64,
    pub text: String,
}

#[derive(Default)]
pub struct Quick(u64);
impl Hasher for Quick {
    fn finish(&self) -> u64 {
        self.0
    }
    fn write(&mut self, b: &[u8]) {
        for b in b {
            self.write_u32(*b as u32);
        }
    }
    fn write_u32(&mut self, v: u32) {
        self.0 = (self.0 ^ v as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15).rotate_left(23);
    }
}
type Set = HashSet<u32, BuildHasherDefault<Quick>>;
/// Cycles spent on, and times through, each address.
pub type Profile = HashMap<u32, (u64, u32), BuildHasherDefault<Quick>>;

pub struct Debugger {
    pub breakpoints: Vec<Breakpoint>,
    next_id: u32,
    /// Addresses with an execution breakpoint; and ranges of them.
    marked: Set,
    ranges: Vec<(u32, u32)>,
    any_execute: bool,
    any_interrupt: bool,
    any_crash: bool,
    any_line: bool,
    any_watch: bool,
    pub goal: Option<Goal>,
    pub reason: Option<Reason>,
    /// Don't stop at the instruction execution's resuming from (the time it was at).
    pub pass: u64,
    pub trace_on: bool,
    pub trace: VecDeque<Traced>,
    pub trace_size: usize,
    pub profile_on: bool,
    pub profile: Profile,
    pub log: VecDeque<LogLine>,
    pub log_total: u64,
    line_was: u8,
}

impl Default for Debugger {
    fn default() -> Self {
        Debugger {
            breakpoints: vec![], next_id: 1, marked: Set::default(), ranges: vec![], any_execute: false, any_interrupt: false, any_crash: false, any_line: false, any_watch: false, goal: None, reason: None, pass: u64::MAX,
            trace_on: false, trace: VecDeque::new(), trace_size: 1 << 16, profile_on: false, profile: Profile::default(), log: VecDeque::new(), log_total: 0, line_was: 0,
        }
    }
}

/// Registers, symbols and memory, for expressions.
pub struct View<'a> {
    pub c: &'a Console,
    pub symbols: &'a Symbols,
}
impl Scope for View<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        // (A program's own Frame or Zero comes before the machine's.)
        let first = matches!(n, "$" | "$$") || REGISTERS.contains(&n.to_lowercase().as_str());
        let theirs = || self.symbols.address(n);
        if first { None } else { theirs() }.or_else(|| register(self.c, n)).or_else(theirs).map(i64::from)
    }
    fn read(&self, a: u32, bytes: u32) -> u32 {
        read(self.c, a, bytes)
    }
}
pub fn read(c: &Console, a: u32, bytes: u32) -> u32 {
    (0..bytes).rev().fold(0, |v, i| v << 8 | c.board.peek8(along(a, i)) as u32)
}
/// Further on, wherever that is: after the end comes the start.
pub fn along(a: u32, by: u32) -> u32 {
    if a >= PORTS { a + by } else { a.wrapping_add(by) & 0xF_FFFF }
}

const FLAGS: [(&str, u16); 9] = [("carry", cpu::CF), ("parity", cpu::PF), ("half", cpu::AF), ("zero", cpu::ZF), ("sign", cpu::SF), ("trap", cpu::TF), ("irqon", cpu::IF), ("down", cpu::DF), ("overflow", cpu::OF)];
const REGISTERS: [&str; 22] = ["ax", "cx", "dx", "bx", "sp", "bp", "si", "di", "es", "cs", "ss", "ds", "al", "cl", "dl", "bl", "ah", "ch", "dh", "bh", "ip", "psw"];

/// A register's value, or something else about the machine.
pub fn register(c: &Console, n: &str) -> Option<u32> {
    let l = n.to_lowercase();
    let z = &c.cpu;
    let b = &c.board;
    if let Some(f) = FLAGS.iter().find(|f| f.0 == l) {
        return Some((z.f & f.1 != 0) as u32);
    }
    if let Some(i) = REGISTERS.iter().position(|r| *r == l) {
        return Some(match i { 0..=7 => z.r[i], 8..=11 => z.s[i - 8], 12..=15 => z.r[i - 12] & 0xFF, 16..=19 => z.r[i - 16] >> 8, 20 => z.ip, _ => z.f } as u32);
    }
    Some(match l.as_str() {
        "pc" | "$" => c.pc(),
        "stack" => ((z.s[SS] as u32) << 4) + z.r[SP] as u32,
        "frame" => b.display.frame_number as u32,
        "scanline" => b.display.line as u32,
        "dot" => (b.now - b.display.line_start.min(b.now)) as u32,
        "cycles" => b.now as u32,
        "vblank" => b.display.row().is_none() as u32,
        "halted" => z.halted as u32,
        _ => return None,
    })
}

pub fn set_register(c: &mut Console, n: &str, v: u32) -> bool {
    let l = n.to_lowercase();
    let z = &mut c.cpu;
    let w = v as u16;
    if let Some(f) = FLAGS.iter().find(|f| f.0 == l) {
        z.set_flags(z.f & !f.1 | if v != 0 { f.1 } else { 0 });
        return true;
    }
    match REGISTERS.iter().position(|r| *r == l) {
        Some(i @ 0..=7) => z.r[i] = w,
        Some(i @ 8..=11) => z.s[i - 8] = w,
        Some(i @ 12..=15) => z.r[i - 12] = z.r[i - 12] & 0xFF00 | w & 0xFF,
        Some(i @ 16..=19) => z.r[i - 16] = z.r[i - 16] & 0xFF | w << 8,
        Some(20) => z.ip = w,
        Some(_) => z.set_flags(w),
        // (Somewhere in memory: in this segment, if it can be, or in one that starts nearby.)
        None if l == "pc" => {
            let from = (z.s[CS] as u32) << 4;
            if v.wrapping_sub(from) < 0x1_0000 { z.ip = v.wrapping_sub(from) as u16 } else { (z.s[CS], z.ip) = ((v >> 16 << 12) as u16, w) }
        }
        None => return false,
    }
    // (It's wanted there now, whatever it was waiting for.)
    if matches!(l.as_str(), "ip" | "cs" | "pc") { z.moved() }
    true
}

pub struct CallFrame {
    pub pc: u32,
    /// Where it was called, on the stack.
    pub sp: u16,
    /// What was called: 0 if it can't be told.
    pub function: u32,
}

/// The calls that led here: addresses on the stack that come just after a call.
pub fn call_stack(c: &Console) -> Vec<CallFrame> {
    let b = &c.board;
    let z = &c.cpu;
    let mut out = vec![CallFrame { pc: c.pc(), sp: z.r[SP], function: 0 }];
    let linear = |s: u16, o: u16| ((s as u32) << 4).wrapping_add(o as u32) & 0xF_FFFF;
    let stack = |a: u16| read(c, linear(z.s[SS], a), 2) as u16;
    let (mut at, mut cs) = (z.r[SP], z.s[CS]);
    for _ in 0..1024 {
        if at >= 0xFFFC || out.len() >= 40 || !b.is_memory(linear(z.s[SS], at)) {
            break;
        }
        // (There has to be a call just before it, of one of the sorts there are; and to somewhere there could be a program.)
        let near = |s: u16, o: u16| {
            let byte = |back: u16| b.peek8(linear(s, o.wrapping_sub(back)));
            if o >= 3 && byte(3) == 0xE8 {
                return Some((3, linear(s, o.wrapping_add(read(c, linear(s, o - 2), 2) as u16))));
            }
            // Through a register or memory, two to four bytes long.
            (2..=4).find(|n| o >= *n && byte(*n) == 0xFF && {
                let m = byte(n - 1);
                m >> 3 & 7 == 2 && *n == match m >> 6 { 1 => 3, 2 => 4, 0 if m & 7 == 6 => 4, _ => 2 }
            }).map(|n| (n, 0))
        };
        let o = stack(at);
        if let Some((n, to)) = near(cs, o) {
            out.last_mut().unwrap().function = to;
            out.push(CallFrame { pc: linear(cs, o.wrapping_sub(n)), sp: at, function: 0 });
            at = at.wrapping_add(2);
            continue;
        }
        let s = stack(at.wrapping_add(2));
        if o >= 5 && s > 0 && b.peek8(linear(s, o - 5)) == 0x9A && b.is_memory(linear(s, o)) {
            out.last_mut().unwrap().function = linear(read(c, linear(s, o - 2), 2) as u16, read(c, linear(s, o - 4), 2) as u16);
            out.push(CallFrame { pc: linear(s, o - 5), sp: at, function: 0 });
            cs = s;
            at = at.wrapping_add(4);
            continue;
        }
        // What an interrupt leaves: where it was, and flags, some of which are always the same.
        let f = stack(at.wrapping_add(4));
        if f & 0xF02A == 0xF002 && f & cpu::IF != 0 && s > 0 && b.is_memory(linear(s, o)) && s & 0xFFF == 0 {
            out.push(CallFrame { pc: linear(s, o), sp: at, function: 0 });
            cs = s;
            at = at.wrapping_add(6);
            continue;
        }
        at = at.wrapping_add(2);
    }
    out
}

impl Debugger {
    pub fn add(&mut self, kind: Kind, address: u32, length: u32) -> &mut Breakpoint {
        let id = self.next_id;
        self.next_id += 1;
        self.breakpoints.push(Breakpoint { id, kind, address, length: length.max(1), condition: String::new(), log: String::new(), ignore: 0, hits: 0, enabled: true });
        self.breakpoints.last_mut().unwrap()
    }

    /// Call after changing the breakpoints.
    pub fn refresh(&mut self, b: &mut Board) {
        self.marked.clear();
        self.ranges.clear();
        (self.any_execute, self.any_interrupt, self.any_crash, self.any_line, self.any_watch) = (false, false, false, false, false);
        b.watches.clear();
        b.seen.clear();
        for p in self.breakpoints.iter().filter(|b| b.enabled) {
            match p.kind {
                Kind::Execute => {
                    self.any_execute = true;
                    let from = p.address;
                    if p.length <= 1024 {
                        self.marked.extend(from..from + p.length);
                    } else {
                        self.ranges.push((from, p.length));
                    }
                }
                Kind::Interrupt => self.any_interrupt = true,
                Kind::Crash => self.any_crash = true,
                Kind::Scanline => self.any_line = true,
                Kind::Read | Kind::Write | Kind::Access => {
                    self.any_watch = true;
                    let from = p.address;
                    b.watches.push(Watch { id: p.id, from, length: p.length, read: p.kind != Kind::Write, write: p.kind != Kind::Read });
                }
            }
        }
        self.line_was = b.display.line;
    }

    pub fn active(&self) -> bool {
        self.any_execute || self.any_interrupt || self.any_crash || self.any_line || self.any_watch || self.goal.is_some() || self.trace_on || self.profile_on
    }

    pub fn write_log(&mut self, at: u64, text: String) {
        self.log_total += 1;
        self.log.push_back(LogLine { number: self.log_total, at, text });
        if self.log.len() > 10_000 {
            self.log.pop_front();
        }
    }

    /// `Console::run`, watching.
    pub fn run(&mut self, c: &mut Console, target: u64, symbols: &Symbols) -> Stop {
        self.reason = None;
        while c.board.now < target {
            // (While it's halted, or partway through repeating something, it isn't at an instruction but in the middle of one.)
            if c.board.now != self.pass && !c.cpu.busy() {
                if let Some(r) = self.before(c, symbols) {
                    self.reason = Some(r);
                    self.goal = None;
                    return Stop::Debugger;
                }
            }
            if self.step(c, symbols) {
                self.goal = None;
                return Stop::Debugger;
            }
            if matches!(self.goal, Some(Goal::Scanline(line, after)) if c.board.now > after && c.board.display.line_start > after && c.board.display.line == line) {
                return self.reached("a scanline");
            }
            if c.board.display.frame_ready {
                c.board.display.frame_ready = false;
                if matches!(self.goal, Some(Goal::Frame(n)) if c.board.display.frame_number >= n) {
                    return self.reached("a frame");
                }
                return Stop::Frame;
            }
        }
        Stop::Done
    }

    fn reached(&mut self, what: &str) -> Stop {
        self.goal = None;
        self.reason = Some(stepped(&format!("Stepped to {what}.")));
        Stop::Debugger
    }

    /// Sees whether any breakpoint of a kind that `suits` stops it.
    fn any(&mut self, c: &Console, symbols: &Symbols, text: &str, suits: impl Fn(&Breakpoint) -> bool) -> bool {
        for n in 0..self.breakpoints.len() {
            if self.breakpoints[n].enabled && suits(&self.breakpoints[n]) {
                if let Some(r) = self.hit(n, c, symbols, text) {
                    self.reason = Some(r);
                    return true;
                }
            }
        }
        false
    }

    /// One instruction, recorded. True if something in it should stop the machine.
    fn step(&mut self, c: &mut Console, symbols: &Symbols) -> bool {
        let (pc, at, sp) = (c.pc(), c.board.now, c.cpu.r[SP]);
        let (instructions, interrupts) = (c.cpu.instructions, c.cpu.interrupts);
        let over = matches!(self.goal, Some(Goal::Line { over: true, away: None, .. }));
        let call = if over && !c.cpu.busy() { Some(crate::disasm::disassemble(pc, &crate::disasm::Around { cpu: &c.cpu, read: &|a| c.board.peek8(a), label: &|_| None })) } else { None };
        let op = if self.trace_on { std::array::from_fn(|i| c.board.peek8(along(pc, i as u32))) } else { [0; 8] };
        c.step();
        let ran = c.cpu.instructions != instructions;
        if self.profile_on && ran {
            let e = self.profile.entry(pc).or_insert((0, 0));
            *e = (e.0 + c.board.now - at, e.1.saturating_add(1));
        }
        if self.trace_on && ran {
            if self.trace.len() >= self.trace_size {
                self.trace.pop_front();
            }
            let z = &c.cpu;
            self.trace.push_back(Traced { pc, op, at, r: z.r, s: z.s, f: z.f });
        }
        if !c.board.seen.is_empty() {
            for s in std::mem::take(&mut c.board.seen) {
                if self.any(c, symbols, &tell(symbols, pc, &s), |b| b.id == s.id) {
                    return true;
                }
            }
        }
        let interrupted = c.cpu.interrupts != interrupts;
        if self.any_interrupt && interrupted && c.cpu.outside {
            let which = (c.cpu.last & 7) as u32 + 1;
            let text = format!("{}, at {}", capital(&source(which)), symbols.name(pc));
            if self.any(c, symbols, &text, |b| b.kind == Kind::Interrupt && (b.address == 0 || b.address == which)) {
                return true;
            }
        }
        if self.any_crash {
            let divided = interrupted && !c.cpu.outside && c.cpu.last == 0;
            if divided || ran && !c.board.is_memory(pc) {
                let text = if divided { format!("A division that couldn’t be done, at {}", symbols.name(pc)) } else { format!("It’s at {}, where there’s no memory", symbols.name(pc)) };
                if self.any(c, symbols, &text, |b| b.kind == Kind::Crash) {
                    return true;
                }
            }
        }
        if self.any_line {
            let line = c.board.display.line;
            if line != self.line_was {
                // (One instruction can go on for more than a line.)
                let from = if line > self.line_was { self.line_was + 1 } else { 0 };
                self.line_was = line;
                let text = format!("The picture got to line {line}, at {}", symbols.name(c.pc()));
                if self.any(c, symbols, &text, |b| b.kind == Kind::Scanline && b.address <= line as u32 && b.address.saturating_add(b.length) > from as u32) {
                    return true;
                }
            }
        }
        match &mut self.goal {
            Some(Goal::Instructions(n)) if ran || interrupted => {
                *n = n.saturating_sub(1);
                if *n == 0 {
                    self.reason = Some(stepped("Stepped."));
                    return true;
                }
            }
            Some(Goal::Out(slot)) if ran && c.cpu.r[SP] > *slot => {
                self.reason = Some(stepped("Stepped out."));
                return true;
            }
            Some(Goal::Interrupt(n)) if c.cpu.interrupts > *n => {
                self.reason = Some(stepped("Stepped to an interrupt."));
                return true;
            }
            Some(Goal::Line { over: true, away: away @ None, .. }) if ran || interrupted => match call {
                Some(i) if i.is_call => *away = Some((along(pc, i.length()), sp)),
                _ if interrupted && !ran => *away = Some((pc, sp)),
                _ => {}
            },
            _ => {}
        }
        false
    }

    /// Whether to stop before the instruction at PC.
    #[inline(always)]
    fn before(&mut self, c: &Console, symbols: &Symbols) -> Option<Reason> {
        let pc = c.pc();
        match &mut self.goal {
            Some(Goal::At { pc: to, sp }) if c.cpu.r[SP] >= *sp && pc == *to => return Some(stepped("Stepped.")),
            Some(Goal::Line { file, line, away, .. }) => {
                if away.is_some_and(|(to, sp)| pc == to && c.cpu.r[SP] >= sp) {
                    *away = None;
                }
                if away.is_none() && symbols.line(pc).is_some_and(|(f, l)| l != *line || f != file) {
                    return Some(stepped("Stepped."));
                }
            }
            _ => {}
        }
        if self.any_execute {
            if self.is_marked(pc) && self.any(c, symbols, &format!("Reached {}", symbols.name(pc)), |b| b.kind == Kind::Execute && pc.wrapping_sub(b.address) < b.length) {
                return self.reason.take();
            }
        }
        None
    }
    fn is_marked(&self, at: u32) -> bool {
        self.marked.contains(&at) || self.ranges.iter().any(|r| at.wrapping_sub(r.0) < r.1)
    }

    /// A breakpoint's been met: whether it stops.
    fn hit(&mut self, n: usize, c: &Console, symbols: &Symbols, text: &str) -> Option<Reason> {
        let view = View { c, symbols };
        let b = &mut self.breakpoints[n];
        if !b.condition.is_empty() {
            match expr::eval(&b.condition, &view) {
                Ok(0) => return None,
                Ok(_) => {}
                Err(e) => return Some(Reason { kind: "breakpoint".into(), text: format!("{text}, but its condition doesn’t work: {e}"), breakpoint: Some(b.id) }),
            }
        }
        b.hits += 1;
        if b.hits <= b.ignore {
            return None;
        }
        if !b.log.is_empty() {
            let line = expr::format(&b.log, &view);
            self.write_log(c.board.now, line);
            return None;
        }
        Some(Reason { kind: "breakpoint".into(), text: text.into(), breakpoint: Some(b.id) })
    }

    /// Whether a plain breakpoint would stop here: for running backwards, so nothing's counted or logged.
    /// `was` is the instruction just run.
    pub fn would_stop(&self, c: &mut Console, symbols: &Symbols, was: u32) -> Option<(u32, String)> {
        let seen = std::mem::take(&mut c.board.seen);
        let c = &*c;
        let view = View { c, symbols };
        let ok = |b: &Breakpoint| b.enabled && b.log.is_empty() && (b.condition.is_empty() || expr::eval(&b.condition, &view).is_ok_and(|v| v != 0));
        for s in &seen {
            if self.breakpoints.iter().any(|b| b.id == s.id && ok(b)) {
                return Some((s.id, tell(symbols, was, s)));
            }
        }
        if self.any_execute && !c.cpu.busy() {
            let pc = c.pc();
            if self.is_marked(pc) {
                if let Some(b) = self.breakpoints.iter().find(|b| b.kind == Kind::Execute && pc.wrapping_sub(b.address) < b.length && ok(b)) {
                    return Some((b.id, format!("Went back to {}", symbols.name(pc))));
                }
            }
        }
        None
    }
}

fn capital(s: &str) -> String {
    let mut c = s.chars();
    c.next().map_or(String::new(), |f| f.to_uppercase().collect::<String>() + c.as_str())
}
fn stepped(t: &str) -> Reason {
    Reason { kind: "step".into(), text: t.into(), breakpoint: None }
}
fn tell(symbols: &Symbols, pc: u32, s: &Seen) -> String {
    let (from, to) = (symbols.name(pc), symbols.name(s.address));
    if s.write { format!("{from} wrote {:02X}h to {to} (it was {:02X}h)", s.value, s.was) } else { format!("{from} read {:02X}h from {to}", s.value) }
}
