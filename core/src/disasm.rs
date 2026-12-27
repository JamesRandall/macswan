//! The V30MZ's instructions as text, the way NASM has them.

use crate::board::PORTS;
use crate::cpu::{Cpu, CS, DS, SS};

pub struct Instruction {
    pub bytes: Vec<u8>,
    pub text: String,
    /// Where it goes to, if it's a jump, branch or call that says.
    pub target: Option<u32>,
    /// It comes back from wherever it goes.
    pub is_call: bool,
    /// Where in memory it'll look, if it was asked to say with the registers as they are; and whether that's a word.
    pub address: Option<(u32, bool)>,
}
impl Instruction {
    pub fn length(&self) -> u32 {
        self.bytes.len() as u32
    }
}

const R16: [&str; 8] = ["ax", "cx", "dx", "bx", "sp", "bp", "si", "di"];
const R8: [&str; 8] = ["al", "cl", "dl", "bl", "ah", "ch", "dh", "bh"];
pub const SEGMENTS: [&str; 4] = ["es", "cs", "ss", "ds"];
const ALU: [&str; 8] = ["add", "or", "adc", "sbb", "and", "sub", "xor", "cmp"];
const SHIFTS: [&str; 8] = ["rol", "ror", "rcl", "rcr", "shl", "shr", "", "sar"];
const JUMPS: [&str; 16] = ["jo", "jno", "jc", "jnc", "jz", "jnz", "jna", "ja", "js", "jns", "jp", "jnp", "jl", "jnl", "jng", "jg"];
const BASES: [&str; 8] = ["bx+si", "bx+di", "bp+si", "bp+di", "si", "di", "bp", "bx"];

/// What an address is within, so there's something to say it by: the program's own segments, as they are now.
pub struct Around<'a> {
    pub cpu: &'a Cpu,
    pub read: &'a dyn Fn(u32) -> u8,
    pub label: &'a dyn Fn(u32) -> Option<String>,
}

struct Reader<'a> {
    around: &'a Around<'a>,
    /// Where the segment it's in starts, and how far in it is.
    base: u32,
    ip: u16,
    bytes: Vec<u8>,
    over: Option<usize>,
    address: Option<(u32, bool)>,
}

fn hex(v: u32) -> String {
    let s = format!("{v:X}h");
    if v < 10 { v.to_string() } else if s.starts_with(|c: char| c.is_ascii_alphabetic()) { format!("0{s}") } else { s }
}
fn signed(v: i32) -> String {
    if v < 0 { format!("-{}", hex(-v as u32)) } else { format!("+{}", hex(v as u32)) }
}

impl Reader<'_> {
    fn byte(&mut self) -> u8 {
        let v = (self.around.read)((self.base + self.ip as u32) & 0xF_FFFF);
        self.ip = self.ip.wrapping_add(1);
        self.bytes.push(v);
        v
    }
    fn word(&mut self) -> u16 {
        self.byte() as u16 | (self.byte() as u16) << 8
    }
    /// A number, or the name of where it is in the program's data, if it's plainly that.
    fn number(&mut self, w: bool) -> String {
        if !w {
            return hex(self.byte() as u32);
        }
        hex(self.word() as u32)
    }
    fn segment(&self, usual: usize) -> usize {
        self.over.unwrap_or(usual)
    }
    /// Somewhere in memory, in square brackets.
    fn memory(&mut self, seg: usize, base: &str, value: u16, by: Option<i32>, w: bool) -> String {
        let s = self.segment(seg);
        let a = (((self.around.cpu.s[s] as u32) << 4) + value.wrapping_add(by.unwrap_or(0) as u16) as u32) & 0xF_FFFF;
        self.address = Some((a, w));
        let prefix = self.over.map_or(String::new(), |s| format!("{}:", SEGMENTS[s]));
        let start = (((self.around.cpu.s[s] as u32) << 4) + by.unwrap_or(0) as u16 as u32) & 0xF_FFFF;
        // (A small number beside a register's how far along something it is; otherwise it's where something starts.)
        let name = by.filter(|b| base.is_empty() || !(-128..128).contains(b)).and_then(|_| (self.around.label)(start));
        let rest = match (by, name) {
            (Some(_), Some(n)) => if base.is_empty() { n } else { format!("+{n}") },
            (Some(b), None) => if base.is_empty() { hex(b as u16 as u32) } else if b == 0 { String::new() } else { signed(b) },
            (None, _) => String::new(),
        };
        format!("[{prefix}{base}{rest}]")
    }
    fn operand(&mut self, m: u8, w: bool) -> String {
        let n = m as usize & 7;
        if m >= 0xC0 {
            return if w { R16[n] } else { R8[n] }.into();
        }
        let r = &self.around.cpu.r;
        let base = [r[3].wrapping_add(r[6]), r[3].wrapping_add(r[7]), r[5].wrapping_add(r[6]), r[5].wrapping_add(r[7]), r[6], r[7], r[5], r[3]][n];
        let seg = if matches!(n, 2 | 3 | 6) { SS } else { DS };
        match m >> 6 {
            0 if n == 6 => {
                let v = self.word();
                self.memory(DS, "", 0, Some(v as i16 as i32), w)
            }
            0 => self.memory(seg, BASES[n], base, None, w),
            1 => {
                let v = self.byte() as i8 as i32;
                self.memory(seg, BASES[n], base, Some(v), w)
            }
            _ => {
                let v = self.word() as i16 as i32;
                self.memory(seg, BASES[n], base, Some(v), w)
            }
        }
    }
    fn place(&self, a: u32) -> String {
        (self.around.label)(a).unwrap_or_else(|| hex(a.wrapping_sub(self.base) & 0xFFFF))
    }
    fn near(&mut self, by: u16) -> u32 {
        (self.base + self.ip.wrapping_add(by) as u32) & 0xF_FFFF
    }
}

/// Whether an instruction stops what's after it from being reached.
pub fn ends(op: u8) -> bool {
    matches!(op, 0xC2 | 0xC3 | 0xCA | 0xCB | 0xCF | 0xE9 | 0xEA | 0xEB)
}

pub fn disassemble(at: u32, around: &Around) -> Instruction {
    // It's in the segment that's running, if it can be; or the nearest it could be in otherwise.
    let cs = (around.cpu.s[CS] as u32) << 4;
    let base = if at.wrapping_sub(cs) & 0xF_FFFF < 0x1_0000 { cs } else { at & 0xF_0000 };
    let mut r = Reader { around, base, ip: at.wrapping_sub(base) as u16, bytes: vec![], over: None, address: None };
    let mut target = None;
    let mut is_call = false;
    let mut front = String::new();
    let mut op = r.byte();
    while r.bytes.len() < 8 {
        match op {
            0x26 | 0x2E | 0x36 | 0x3E => r.over = Some(op as usize >> 3 & 3),
            0xF0 => front += "lock ",
            0xF2 => front += "repne ",
            0xF3 => front += "rep ",
            _ => break,
        }
        op = r.byte();
    }
    let w = op & 1 != 0;
    let regs = if w { &R16 } else { &R8 };
    let size = if w { "word " } else { "byte " };
    let low = op as usize & 7;
    // Something in memory has to say how big it is, if nothing else does.
    let sized = |m: u8, t: String| if m < 0xC0 { format!("{size}{t}") } else { t };
    let string = |r: &mut Reader, n: &str| {
        let o = r.over.map_or(String::new(), |s| format!("{} ", SEGMENTS[s]));
        format!("{o}{n}{}", if w { "w" } else { "b" })
    };
    let bad = "";
    let text: String = match op {
        0x00..=0x3F if low < 6 => {
            let n = ALU[op as usize >> 3];
            if low >= 4 {
                format!("{n} {}, {}", regs[0], r.number(w))
            } else {
                let m = r.byte();
                let (a, b) = (r.operand(m, w), regs[m as usize >> 3 & 7]);
                if op & 2 == 0 { format!("{n} {a}, {b}") } else { format!("{n} {b}, {a}") }
            }
        }
        0x06 | 0x0E | 0x16 | 0x1E => format!("push {}", SEGMENTS[op as usize >> 3]),
        0x07 | 0x17 | 0x1F => format!("pop {}", SEGMENTS[op as usize >> 3]),
        0x27 => "daa".into(),
        0x2F => "das".into(),
        0x37 => "aaa".into(),
        0x3F => "aas".into(),
        0x40..=0x5F => format!("{} {}", ["inc", "dec", "push", "pop"][op as usize >> 3 & 3], R16[low]),
        0x60 => "pusha".into(),
        0x61 => "popa".into(),
        0x62 | 0xC4 | 0xC5 | 0x8D => {
            let m = r.byte();
            let a = r.operand(m, true);
            if m >= 0xC0 { bad.into() } else {
                if op == 0x8D { r.address = None }
                format!("{} {}, {a}", match op { 0x62 => "bound", 0xC4 => "les", 0xC5 => "lds", _ => "lea" }, R16[m as usize >> 3 & 7])
            }
        }
        0x68 => format!("push word {}", r.number(true)),
        0x6A => format!("push byte {}", signed(r.byte() as i8 as i32).trim_start_matches('+')),
        0x69 | 0x6B => {
            let m = r.byte();
            let a = r.operand(m, true);
            let n = if op == 0x69 { r.number(true) } else { signed(r.byte() as i8 as i32).trim_start_matches('+').into() };
            format!("imul {}, {a}, {n}", R16[m as usize >> 3 & 7])
        }
        0x6C | 0x6D => string(&mut r, "ins"),
        0x6E | 0x6F => string(&mut r, "outs"),
        0x70..=0x7F | 0xE0..=0xE3 | 0xEB => {
            let by = r.byte() as i8 as u16;
            let to = r.near(by);
            target = Some(to);
            let n = match op { 0xE0 => "loopne", 0xE1 => "loope", 0xE2 => "loop", 0xE3 => "jcxz", 0xEB => "jmp short", _ => JUMPS[op as usize & 15] };
            format!("{n} {}", r.place(to))
        }
        0x80..=0x83 => {
            let m = r.byte();
            let a = r.operand(m, w);
            let n = if op == 0x83 { signed(r.byte() as i8 as i32).trim_start_matches('+').into() } else { r.number(w && op == 0x81) };
            format!("{} {}, {n}", ALU[m as usize >> 3 & 7], sized(m, a))
        }
        0x84..=0x8B => {
            let m = r.byte();
            let (a, b) = (r.operand(m, w), regs[m as usize >> 3 & 7]);
            match op { 0x84 | 0x85 => format!("test {a}, {b}"), 0x86 | 0x87 => format!("xchg {a}, {b}"), 0x88 | 0x89 => format!("mov {a}, {b}"), _ => format!("mov {b}, {a}") }
        }
        0x8C | 0x8E => {
            let m = r.byte();
            let (a, s) = (r.operand(m, true), SEGMENTS[m as usize >> 3 & 3]);
            if op == 0x8C { format!("mov {a}, {s}") } else { format!("mov {s}, {a}") }
        }
        0x8F => {
            let m = r.byte();
            let a = r.operand(m, true);
            format!("pop {}", sized(m, a))
        }
        0x90 => "nop".into(),
        0x91..=0x97 => format!("xchg ax, {}", R16[low]),
        0x98 => "cbw".into(),
        0x99 => "cwd".into(),
        0x9A | 0xEA => {
            let (o, s) = (r.word(), r.word());
            let to = (((s as u32) << 4) + o as u32) & 0xF_FFFF;
            target = Some(to);
            is_call = op == 0x9A;
            let name = (r.around.label)(to).map_or(String::new(), |n| format!("  ; {n}"));
            format!("{} 0{s:04X}h:0{o:04X}h{name}", if is_call { "call" } else { "jmp" })
        }
        0x9B => "wait".into(),
        0x9C => "pushf".into(),
        0x9D => "popf".into(),
        0x9E => "sahf".into(),
        0x9F => "lahf".into(),
        0xA0..=0xA3 => {
            let v = r.word();
            let a = r.memory(DS, "", 0, Some(v as i16 as i32), w);
            if op < 0xA2 { format!("mov {}, {a}", regs[0]) } else { format!("mov {a}, {}", regs[0]) }
        }
        0xA4 | 0xA5 => string(&mut r, "movs"),
        0xA6 | 0xA7 => string(&mut r, "cmps"),
        0xA8 | 0xA9 => format!("test {}, {}", regs[0], r.number(w)),
        0xAA | 0xAB => string(&mut r, "stos"),
        0xAC | 0xAD => string(&mut r, "lods"),
        0xAE | 0xAF => string(&mut r, "scas"),
        0xB0..=0xB7 => format!("mov {}, {}", R8[low], r.number(false)),
        0xB8..=0xBF => format!("mov {}, {}", R16[low], r.number(true)),
        0xC0 | 0xC1 | 0xD0..=0xD3 => {
            let m = r.byte();
            let a = r.operand(m, w);
            let by = match op { 0xC0 | 0xC1 => r.number(false), 0xD0 | 0xD1 => "1".into(), _ => "cl".into() };
            match SHIFTS[m as usize >> 3 & 7] { "" => bad.into(), n => format!("{n} {}, {by}", sized(m, a)) }
        }
        0xC2 | 0xCA => format!("{} {}", if op == 0xC2 { "ret" } else { "retf" }, r.number(true)),
        0xC3 => "ret".into(),
        0xC6 | 0xC7 => {
            let m = r.byte();
            let a = r.operand(m, w);
            format!("mov {}, {}", sized(m, a), r.number(w))
        }
        0xC8 => format!("enter {}, {}", r.number(true), r.number(false)),
        0xC9 => "leave".into(),
        0xCB => "retf".into(),
        0xCC => {
            is_call = true;
            "int3".into()
        }
        0xCD => {
            is_call = true;
            format!("int {}", r.number(false))
        }
        0xCE => {
            is_call = true;
            "into".into()
        }
        0xCF => "iret".into(),
        0xD4 | 0xD5 => {
            let n = if op == 0xD4 { "aam" } else { "aad" };
            match r.byte() { 10 => n.into(), v => format!("{n} {}", hex(v as u32)) }
        }
        0xD6 => "salc".into(),
        0xD7 => {
            let c = r.around.cpu;
            let s = r.segment(DS);
            r.address = Some(((((c.s[s] as u32) << 4) + c.r[3].wrapping_add(c.r[0] & 0xFF) as u32) & 0xF_FFFF, false));
            r.over.map_or(String::new(), |s| format!("{} ", SEGMENTS[s])) + "xlatb"
        }
        0xE4..=0xE7 | 0xEC..=0xEF => {
            let port = if op & 8 != 0 { "dx".into() } else {
                let p = r.byte() as u32;
                (r.around.label)(PORTS + p).unwrap_or_else(|| hex(p))
            };
            if op & 2 == 0 { format!("in {}, {port}", regs[0]) } else { format!("out {port}, {}", regs[0]) }
        }
        0xE8 | 0xE9 => {
            let by = r.word();
            let to = r.near(by);
            target = Some(to);
            is_call = op == 0xE8;
            format!("{} {}", if is_call { "call" } else { "jmp" }, r.place(to))
        }
        0xF4 => "hlt".into(),
        0xF5 => "cmc".into(),
        0xF6 | 0xF7 => {
            let m = r.byte();
            let a = r.operand(m, w);
            match m >> 3 & 7 {
                0 => {
                    let n = r.number(w);
                    format!("test {}, {n}", sized(m, a))
                }
                1 => bad.into(),
                n => format!("{} {}", ["not", "neg", "mul", "imul", "div", "idiv"][n as usize - 2], sized(m, a)),
            }
        }
        0xF8..=0xFD => ["clc", "stc", "cli", "sti", "cld", "std"][op as usize - 0xF8].into(),
        0xFE | 0xFF => {
            let m = r.byte();
            let a = r.operand(m, w);
            match m >> 3 & 7 {
                n @ (0 | 1) => format!("{} {}", ["inc", "dec"][n as usize], sized(m, a)),
                n if w && n < 7 && (m < 0xC0 || n & 1 == 0) => {
                    is_call = n == 2 || n == 3;
                    let k = ["call", "call far", "jmp", "jmp far", "push"][n as usize - 2];
                    format!("{k} {}", if n & 1 == 0 { sized(m, a) } else { a })
                }
                _ => bad.into(),
            }
        }
        _ => bad.into(),
    };
    let mut text = format!("{front}{text}");
    if text.trim_end() == front.trim_end() || text.is_empty() {
        text = format!("db {}", r.bytes.iter().map(|b| hex(*b as u32)).collect::<Vec<_>>().join(", "));
    } else if let (Some(s), None) = (r.over, text.find(':')) {
        // (A segment that makes no difference still has to be said, or it wouldn't be the same instruction.)
        if !text.starts_with(SEGMENTS[s]) && !text.contains(&format!("{} ", SEGMENTS[s])) { text = format!("{} {text}", SEGMENTS[s]) }
    }
    // (In columns, to be read.)
    if let Some((n, rest)) = text.split_once(' ') { text = format!("{n:<5} {rest}") }
    Instruction { bytes: r.bytes, text, target, is_call, address: r.address }
}
