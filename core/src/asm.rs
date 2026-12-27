//! An assembler for the 80186's instructions, for patches and for whole programs, written the way NASM's are:
//! sections, `times`, `incbin`, local labels, and all that `preprocess` does. What it makes of a source file is a
//! cartridge: the bytes in order, with the header the program put at the end, or one that's made for it if it didn't.

use crate::cart::{Cart, BANK, HEADER};
use crate::expr::{self, Scope};
use crate::preprocess::{self, beside, first_word, is_name, split, Preprocessor, Source};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug)]
pub struct Line {
    /// Where in memory it'll be.
    pub address: u32,
    pub bytes: Vec<u8>,
    pub source: String,
    /// Which of the files, and its line in it.
    pub file: usize,
    pub line: u32,
}

#[derive(Default, Debug)]
pub struct Program {
    pub lines: Vec<Line>,
    /// Name, value or where it is in memory, and whether it's somewhere rather than a number.
    pub labels: Vec<(String, u32, bool)>,
    pub files: Vec<String>,
    pub image: Vec<u8>,
    /// What `%pragma macswan` said.
    pub pragmas: Vec<(String, String)>,
    /// It had no header, so one was made up.
    pub plain: bool,
}

impl Program {
    pub fn cart(&self) -> Result<Cart, String> {
        let mut c = Cart::new(&self.image)?;
        if let Some(t) = self.pragmas.iter().find(|p| p.0 == "title") { c.title = t.1.clone() }
        Ok(c)
    }
}

/// What the programs that come with this include, for source that isn't in a file beside them.
const LIBRARY: [(&str, &str); 1] = [("wonderswan.inc", include_str!("../../resources/programs/lib/wonderswan.inc"))];

const R16: [&str; 8] = ["ax", "cx", "dx", "bx", "sp", "bp", "si", "di"];
const R8: [&str; 8] = ["al", "cl", "dl", "bl", "ah", "ch", "dh", "bh"];
const SEGMENTS: [&str; 4] = ["es", "cs", "ss", "ds"];
const ALU: [&str; 8] = ["add", "or", "adc", "sbb", "and", "sub", "xor", "cmp"];
const SHIFTS: [&str; 9] = ["rol", "ror", "rcl", "rcr", "shl", "shr", "", "sar", "sal"];
const JUMPS: [(&str, u8); 30] = [
    ("jo", 0), ("jno", 1), ("jb", 2), ("jc", 2), ("jnae", 2), ("jnb", 3), ("jnc", 3), ("jae", 3), ("jz", 4), ("je", 4), ("jnz", 5), ("jne", 5), ("jbe", 6), ("jna", 6), ("ja", 7), ("jnbe", 7),
    ("js", 8), ("jns", 9), ("jp", 10), ("jpe", 10), ("jnp", 11), ("jpo", 11), ("jl", 12), ("jnge", 12), ("jge", 13), ("jnl", 13), ("jle", 14), ("jng", 14), ("jg", 15), ("jnle", 15),
];
const LOOPS: [(&str, u8); 6] = [("loopne", 0xE0), ("loopnz", 0xE0), ("loope", 0xE1), ("loopz", 0xE1), ("loop", 0xE2), ("jcxz", 0xE3)];
/// The ones that are always the same.
const SIMPLE: [(&str, u8); 44] = [
    ("daa", 0x27), ("das", 0x2F), ("aaa", 0x37), ("aas", 0x3F), ("pusha", 0x60), ("popa", 0x61), ("insb", 0x6C), ("insw", 0x6D), ("outsb", 0x6E), ("outsw", 0x6F), ("nop", 0x90), ("cbw", 0x98), ("cwd", 0x99),
    ("wait", 0x9B), ("fwait", 0x9B), ("pushf", 0x9C), ("popf", 0x9D), ("sahf", 0x9E), ("lahf", 0x9F), ("movsb", 0xA4), ("movsw", 0xA5), ("cmpsb", 0xA6), ("cmpsw", 0xA7), ("stosb", 0xAA), ("stosw", 0xAB),
    ("lodsb", 0xAC), ("lodsw", 0xAD), ("scasb", 0xAE), ("scasw", 0xAF), ("leave", 0xC9), ("int3", 0xCC), ("into", 0xCE), ("iret", 0xCF), ("salc", 0xD6), ("xlat", 0xD7), ("xlatb", 0xD7), ("hlt", 0xF4), ("cmc", 0xF5),
    ("clc", 0xF8), ("stc", 0xF9), ("cli", 0xFA), ("sti", 0xFB), ("cld", 0xFC), ("std", 0xFD),
];
const PREFIXES: [(&str, u8); 10] = [("rep", 0xF3), ("repe", 0xF3), ("repz", 0xF3), ("repne", 0xF2), ("repnz", 0xF2), ("lock", 0xF0), ("es", 0x26), ("cs", 0x2E), ("ss", 0x36), ("ds", 0x3E)];
const OTHERS: [&str; 34] = [
    "mov", "push", "pop", "xchg", "test", "inc", "dec", "not", "neg", "mul", "imul", "div", "idiv", "lea", "les", "lds", "jmp", "call", "ret", "retn", "retf", "int", "in", "out", "aam", "aad", "enter", "bound", "retw", "ud0", "ud1", "ud2", "esc", "brk",
];
const DIRECTIVES: [&str; 22] = ["db", "dw", "dd", "dq", "resb", "resw", "resd", "times", "incbin", "align", "alignb", "section", "segment", "org", "cpu", "bits", "use16", "global", "extern", "default", "absolute", "end"];

fn find(list: &[(&'static str, u8)], n: &str) -> Option<u8> {
    list.iter().find(|x| x.0 == n).map(|x| x.1)
}
fn is_op(n: &str) -> bool {
    let i = n.strip_prefix("nop").is_some_and(str::is_empty);
    i || ALU.contains(&n) || !n.is_empty() && SHIFTS.contains(&n) || find(&JUMPS, n).is_some() || find(&LOOPS, n).is_some() || find(&SIMPLE, n).is_some() || find(&PREFIXES, n).is_some() || OTHERS.contains(&n) || DIRECTIVES.contains(&n)
}

struct Labels<'a> {
    own: &'a HashMap<String, i64>,
    outer: &'a dyn Scope,
    here: i64,
    start: i64,
    /// The last main label, for `.local` ones.
    parent: &'a str,
    /// Until everything's been seen once, what isn't known yet is taken to be here.
    guess: bool,
}
impl Scope for Labels<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        match n {
            "$" => return Some(self.here),
            "$$" => return Some(self.start),
            _ => {}
        }
        let whole;
        let key = if n.starts_with('.') && !n.starts_with("..") {
            whole = format!("{}{n}", self.parent);
            &whole
        } else { n };
        self.own.get(key).copied().or_else(|| self.outer.name(n)).or(if self.guess { Some(self.here) } else { None })
    }
    fn read(&self, a: u32, bytes: u32) -> u32 {
        self.outer.read(a, bytes)
    }
}

/// Either end of an instruction.
#[derive(Clone, Debug)]
enum What {
    R8(u8),
    R16(u8),
    Seg(u8),
    /// A segment said out loud, which registers (as in a ModR/M byte), and how far from there.
    Mem { seg: Option<u8>, rm: Option<u8>, disp: i64 },
    Number(i64),
    Far(i64, i64),
}
#[derive(Clone, Debug)]
struct Operand {
    what: What,
    /// 1, 2, or 0 if it doesn't say.
    size: u8,
    far: bool,
    short: bool,
    near: bool,
    text: String,
}

fn top_level(s: &str, c: char) -> Option<usize> {
    let (mut depth, mut q) = (0, preprocess::Quote::default());
    s.char_indices().find(|&(_, x)| {
        if !q.outside(x) {
            return false;
        }
        depth += matches!(x, '(' | '[') as i32 - matches!(x, ')' | ']') as i32;
        depth == 0 && x == c
    }).map(|x| x.0)
}

fn memory(inner: &str, l: &Labels) -> Result<What, String> {
    let mut e = inner.trim().to_string();
    for w in ["word ", "byte "] { e = e.strip_prefix(w).unwrap_or(&e).trim().into() }
    let mut seg = None;
    if let Some(i) = top_level(&e, ':') {
        let s = e[..i].trim().to_lowercase();
        seg = Some(SEGMENTS.iter().position(|x| *x == s).ok_or(format!("“{s}” isn’t a segment register."))? as u8);
        e = e[i + 1..].into();
    }
    // Registers are taken out, and what's left is a number.
    let (mut registers, mut rest) = (vec![], String::new());
    let mut term = String::new();
    let mut sign = '+';
    let mut depth = 0;
    let mut q = preprocess::Quote::default();
    let mut end = |term: &mut String, sign: char| {
        let t = term.trim().to_lowercase();
        if let Some(i) = R16.iter().position(|r| *r == t).filter(|_| sign == '+') { registers.push(i) } else if !t.is_empty() {
            rest.push(sign);
            rest += term;
        }
        term.clear();
    };
    for c in e.chars() {
        let out = q.outside(c);
        depth += (out && c == '(') as i32 - (out && c == ')') as i32;
        if out && depth == 0 && (c == '+' || c == ',' || c == '-') && (c == ',' || !term.trim_end().ends_with(['*', '/', '%', '<', '>', '&', '|', '^', '~'])) {
            end(&mut term, sign);
            sign = if c == '-' { '-' } else { '+' };
        } else {
            term.push(c);
        }
    }
    end(&mut term, sign);
    registers.sort();
    let rm = match registers[..] {
        [] => None,
        [3, 6] => Some(0),
        [3, 7] => Some(1),
        [5, 6] => Some(2),
        [5, 7] => Some(3),
        [6] => Some(4),
        [7] => Some(5),
        [5] => Some(6),
        [3] => Some(7),
        _ => return Err(format!("[{}] can’t be worked out: it can be BX or BP, and SI or DI, and a number.", inner.trim())),
    };
    let disp = if rest.is_empty() { 0 } else { expr::eval(rest.trim_start_matches('+'), l)? };
    Ok(What::Mem { seg, rm, disp })
}

fn operand(text: &str, l: &Labels) -> Result<Operand, String> {
    let mut o = Operand { what: What::Number(0), size: 0, far: false, short: false, near: false, text: text.into() };
    let mut t = text.trim();
    loop {
        let (w, r) = t.split_at(t.find(|c: char| !c.is_ascii_alphanumeric()).unwrap_or(t.len()));
        match w.to_lowercase().as_str() {
            "byte" => o.size = 1,
            "word" => o.size = 2,
            "dword" => o.size = 4,
            "far" => o.far = true,
            "near" => o.near = true,
            "short" => o.short = true,
            "strict" | "ptr" => {}
            _ => break,
        }
        t = r.trim_start();
    }
    let lower = t.to_lowercase();
    let at = |list: &[&str]| list.iter().position(|r| *r == lower).map(|i| i as u8);
    o.what = if let Some(r) = at(&R16) {
        o.size = 2;
        What::R16(r)
    } else if let Some(r) = at(&R8) {
        o.size = 1;
        What::R8(r)
    } else if let Some(r) = at(&SEGMENTS) {
        o.size = 2;
        What::Seg(r)
    } else if let Some(inner) = t.strip_prefix('[') {
        memory(inner.strip_suffix(']').ok_or("There’s a “]” missing.")?, l)?
    } else if let Some(i) = top_level(t, ':') {
        What::Far(expr::eval(&t[..i], l)?, expr::eval(&t[i + 1..], l)?)
    } else {
        What::Number(expr::eval(t, l)?)
    };
    Ok(o)
}

/// Whether a number's the same if it's only a byte that's then made longer.
fn small(v: i64) -> bool {
    let v = v as u16 as i16;
    (-128..128).contains(&v)
}

const FAR: u8 = 1;
const BIG: u8 = 2;

struct Coder<'a> {
    here: i64,
    guess: bool,
    /// Nothing's been seen yet, so there's no telling what fits.
    early: bool,
    /// Which parts of it have been made longer, and have to stay that way for things to settle: how far, and how many.
    long: &'a mut u8,
    out: Vec<u8>,
}
impl Coder<'_> {
    /// Notes that something doesn't fit the short way; or that it hasn't before.
    fn fits(&mut self, yes: bool, part: u8) -> bool {
        if !yes && !self.early { *self.long |= part }
        yes && *self.long & part == 0
    }
    fn word(&mut self, v: i64) {
        self.out.extend((v as u16).to_le_bytes());
    }
    fn byte(&mut self, v: i64) -> Result<(), String> {
        if !self.guess && !(-256..256).contains(&(v as i32)) {
            return Err(format!("{} is too big for a byte.", v as i32));
        }
        self.out.push(v as u8);
        Ok(())
    }
    fn immediate(&mut self, v: i64, wide: bool) -> Result<(), String> {
        if wide {
            self.word(v);
            Ok(())
        } else { self.byte(v) }
    }
    /// An opcode, and the ModR/M byte for something in a register or in memory.
    fn with(&mut self, op: u8, reg: u8, o: &Operand) {
        match &o.what {
            What::R8(r) | What::R16(r) => self.out.extend([op, 0xC0 | reg << 3 | r]),
            What::Mem { seg, rm, disp } => {
                if let Some(s) = seg { self.out.push(0x26 | s << 3) }
                self.out.push(op);
                let r = reg << 3;
                match rm {
                    None => {
                        self.out.push(r | 6);
                        self.word(*disp);
                    }
                    Some(m) if *disp as u16 == 0 && *m != 6 && *self.long & FAR == 0 => self.out.push(r | m),
                    Some(m) if self.fits(small(*disp), FAR) => self.out.extend([0x40 | r | m, *disp as u8]),
                    Some(m) => {
                        self.out.push(0x80 | r | m);
                        self.word(*disp);
                    }
                }
            }
            _ => unreachable!(),
        }
    }
    /// How far it is, from after an instruction this long.
    fn away(&self, v: i64, length: i64) -> i64 {
        (v - self.here - self.out.len() as i64 - length) as u16 as i16 as i64
    }
}

fn is_place(o: &Operand) -> bool {
    matches!(o.what, What::R8(_) | What::R16(_) | What::Mem { .. })
}

fn instruction(name: &str, list: &[Operand], c: &mut Coder) -> Result<(), String> {
    use What::*;
    let cannot = || format!("{} can’t be used that way.", name.to_uppercase());
    let none = Operand { what: Number(0), size: 0, far: false, short: false, near: false, text: String::new() };
    let a = list.first().unwrap_or(&none);
    let b = list.get(1).unwrap_or(&none);
    let count = list.len();
    if let Some(op) = find(&SIMPLE, name) {
        if count > 0 {
            return Err(format!("{} doesn’t have anything after it.", name.to_uppercase()));
        }
        c.out.push(op);
        return Ok(());
    }
    // How wide it is, if either says.
    let size = |least: usize| -> Result<bool, String> {
        let s = if a.size != 0 { a.size } else { b.size };
        if a.size != 0 && b.size != 0 && a.size != b.size && !matches!(b.what, Number(_)) {
            return Err("One’s a byte and the other’s a word.".into());
        }
        if s == 0 || count < least { Err(if count < least { cannot() } else { "Is it a byte or a word? Say “byte” or “word”.".into() }) } else { Ok(s != 1) }
    };
    if let Some(i) = ALU.iter().position(|n| *n == name) {
        let (i, w) = (i as u8, size(2)?);
        match (&a.what, &b.what) {
            (_, Number(v)) if is_place(a) => {
                let acc = matches!(a.what, R8(0) | R16(0));
                if w && (b.size == 1 || b.size != 2 && c.fits(small(*v), BIG)) {
                    c.with(0x83, i, a);
                    c.out.push(*v as u8);
                } else {
                    if acc { c.out.push(i << 3 | 4 | w as u8) } else { c.with(0x80 | w as u8, i, a) }
                    c.immediate(*v, w)?;
                }
            }
            (_, R8(r) | R16(r)) if is_place(a) => c.with(i << 3 | w as u8, *r, a),
            (R8(r) | R16(r), Mem { .. }) => c.with(i << 3 | 2 | w as u8, *r, b),
            _ => return Err(cannot()),
        }
        return Ok(());
    }
    if let Some(i) = SHIFTS.iter().position(|n| *n == name) {
        let i = if i == 8 { 4 } else { i as u8 };
        if !is_place(a) || a.size == 0 {
            return Err(if is_place(a) { "Is it a byte or a word? Say “byte” or “word”.".into() } else { cannot() });
        }
        let w = (a.size != 1) as u8;
        match b.what {
            R8(1) => c.with(0xD2 | w, i, a),
            Number(1) if count == 2 && b.size == 0 => c.with(0xD0 | w, i, a),
            Number(v) if count == 2 => {
                c.with(0xC0 | w, i, a);
                c.byte(v)?;
            }
            _ => return Err(cannot()),
        }
        return Ok(());
    }
    if let Some(op) = find(&JUMPS, name).map(|n| 0x70 | n).or(find(&LOOPS, name)) {
        let Number(v) = a.what else { return Err(cannot()) };
        let d = c.away(v, 2);
        if op >= 0xE0 || a.short || c.fits((-128..128).contains(&d), BIG) {
            if !c.guess && !(-128..128).contains(&d) {
                return Err(format!("That’s too far for {}: it’s {d} bytes away.", name.to_uppercase()));
            }
            c.out.extend([op, d as u8]);
        } else {
            // There's only a short one, so it goes round a long one.
            c.out.extend([op ^ 1, 3]);
            let d = c.away(v, 3);
            c.out.push(0xE9);
            c.word(d);
        }
        return Ok(());
    }
    match name {
        "mov" => match (&a.what, &b.what) {
            (Seg(s), R16(_) | Mem { .. }) => c.with(0x8E, *s, b),
            (R16(_) | Mem { .. }, Seg(s)) => c.with(0x8C, *s, a),
            (R8(0) | R16(0), Mem { seg, rm: None, disp }) | (Mem { seg, rm: None, disp }, R8(0) | R16(0)) => {
                let w = size(2)?;
                if let Some(s) = seg { c.out.push(0x26 | s << 3) }
                c.out.push(if matches!(b.what, Mem { .. }) { 0xA0 } else { 0xA2 } | w as u8);
                c.word(*disp);
            }
            (R8(r), Number(v)) => {
                c.out.push(0xB0 | r);
                c.byte(*v)?;
            }
            (R16(r), Number(v)) => {
                c.out.push(0xB8 | r);
                c.word(*v);
            }
            (Mem { .. }, Number(v)) => {
                let w = size(2)?;
                c.with(0xC6 | w as u8, 0, a);
                c.immediate(*v, w)?;
            }
            (_, R8(r) | R16(r)) if is_place(a) => c.with(0x88 | size(2)? as u8, *r, a),
            (R8(r) | R16(r), Mem { .. }) => c.with(0x8A | size(2)? as u8, *r, b),
            _ => return Err(cannot()),
        },
        "push" => match &a.what {
            R16(r) => c.out.push(0x50 | r),
            Seg(s) => c.out.push(6 | s << 3),
            Mem { .. } if a.size != 1 => c.with(0xFF, 6, a),
            Number(v) if count == 1 => {
                if a.size == 1 || a.size == 0 && c.fits(small(*v), BIG) { c.out.extend([0x6A, *v as u8]) } else {
                    c.out.push(0x68);
                    c.word(*v);
                }
            }
            _ => return Err(cannot()),
        },
        "pop" => match &a.what {
            R16(r) => c.out.push(0x58 | r),
            Seg(s) => c.out.push(7 | s << 3),
            Mem { .. } if a.size != 1 => c.with(0x8F, 0, a),
            _ => return Err(cannot()),
        },
        "xchg" | "test" => {
            let w = size(2)?;
            let op = if name == "test" { 0x84 } else { 0x86 };
            match (&a.what, &b.what) {
                (R16(0), R16(r)) | (R16(r), R16(0)) if op == 0x86 => c.out.push(0x90 | r),
                (_, Number(v)) if op == 0x84 && is_place(a) => {
                    if matches!(a.what, R8(0) | R16(0)) { c.out.push(0xA8 | w as u8) } else { c.with(0xF6 | w as u8, 0, a) }
                    c.immediate(*v, w)?;
                }
                (R8(r) | R16(r), Mem { .. }) => c.with(op | w as u8, *r, b),
                (R8(r) | R16(r), R8(_) | R16(_)) if op == 0x86 => c.with(op | w as u8, *r, b),
                (_, R8(r) | R16(r)) if is_place(a) => c.with(op | w as u8, *r, a),
                _ => return Err(cannot()),
            }
        }
        "inc" | "dec" => {
            let n = (name == "dec") as u8;
            if let R16(r) = a.what { c.out.push(0x40 | n << 3 | r) } else if is_place(a) { c.with(0xFE | size(1)? as u8, n, a) } else { return Err(cannot()) }
        }
        "not" | "neg" | "mul" | "div" | "idiv" | "imul" if count == 1 && is_place(a) => {
            let n = match name { "not" => 2, "neg" => 3, "mul" => 4, "imul" => 5, "div" => 6, _ => 7 };
            c.with(0xF6 | size(1)? as u8, n, a);
        }
        "imul" => {
            let (from, by) = if count == 2 { (a, b) } else { (b, list.get(2).ok_or_else(cannot)?) };
            let (R16(r), Number(v)) = (&a.what, &by.what) else { return Err(cannot()) };
            if !is_place(from) || from.size == 1 {
                return Err(cannot());
            }
            if by.size == 1 || by.size != 2 && c.fits(small(*v), BIG) {
                c.with(0x6B, *r, from);
                c.out.push(*v as u8);
            } else {
                c.with(0x69, *r, from);
                c.word(*v);
            }
        }
        "lea" | "les" | "lds" | "bound" => {
            // (LEA's brackets can be left off.)
            let b = &match b.what { Number(disp) if name == "lea" && count == 2 => Operand { what: Mem { seg: None, rm: None, disp }, ..b.clone() }, _ => b.clone() };
            let (R16(r), Mem { .. }) = (&a.what, &b.what) else { return Err(cannot()) };
            c.with(match name { "lea" => 0x8D, "les" => 0xC4, "lds" => 0xC5, _ => 0x62 }, *r, b);
        }
        "jmp" | "call" => {
            let call = name == "call";
            match &a.what {
                Far(s, o) => {
                    c.out.push(if call { 0x9A } else { 0xEA });
                    c.word(*o);
                    c.word(*s);
                }
                Mem { .. } => c.with(0xFF, if call { 2 } else { 4 } + (a.far || a.size == 4) as u8, a),
                R16(_) => c.with(0xFF, if call { 2 } else { 4 }, a),
                Number(v) if count == 1 => {
                    let d = c.away(*v, 2);
                    if !call && (a.short || !a.near && a.size != 2 && c.fits((-128..128).contains(&d), BIG)) {
                        if !c.guess && !(-128..128).contains(&d) {
                            return Err(format!("That’s too far for a short one: it’s {d} bytes away."));
                        }
                        c.out.extend([0xEB, d as u8]);
                    } else {
                        let d = c.away(*v, 3);
                        c.out.push(if call { 0xE8 } else { 0xE9 });
                        c.word(d);
                    }
                }
                _ => return Err(cannot()),
            }
        }
        "ret" | "retn" | "retf" | "retw" => {
            let op = if name == "retf" { 0xCA } else { 0xC2 };
            match a.what {
                Number(_) if count == 0 => c.out.push(op | 1),
                Number(v) => {
                    c.out.push(op);
                    c.word(v);
                }
                _ => return Err(cannot()),
            }
        }
        "int" => {
            let Number(v) = a.what else { return Err(cannot()) };
            c.out.push(0xCD);
            c.byte(v)?;
        }
        "in" | "out" => {
            let (port, data, op) = if name == "in" { (b, a, 0xE4) } else { (a, b, 0xE6) };
            let (R8(0) | R16(0)) = data.what else { return Err(format!("{} only works with AL or AX.", name.to_uppercase())) };
            let w = matches!(data.what, R16(_)) as u8;
            match port.what {
                R16(2) => c.out.push(op | 8 | w),
                Number(v) if count == 2 => {
                    c.out.push(op | w);
                    // (The debugger's names for ports are for where it keeps them.)
                    c.byte(if v >= crate::board::PORTS as i64 { v - crate::board::PORTS as i64 } else { v })?;
                }
                _ => return Err(cannot()),
            }
        }
        "aam" | "aad" => {
            let Number(v) = a.what else { return Err(cannot()) };
            c.out.push(if name == "aam" { 0xD4 } else { 0xD5 });
            c.byte(if count == 0 { 10 } else { v })?;
        }
        "enter" => {
            let (Number(n), Number(l)) = (&a.what, &b.what) else { return Err(cannot()) };
            c.out.push(0xC8);
            c.word(*n);
            c.byte(*l)?;
        }
        _ => return Err(format!("The V30MZ hasn’t got {}.", name.to_uppercase())),
    }
    Ok(())
}

/// The bytes of a list of strings and numbers, so many to each.
fn data(list: &[String], each: usize, l: &Labels) -> Result<Vec<u8>, String> {
    let mut bytes = vec![];
    for a in list {
        let q = a.chars().next().filter(|c| matches!(c, '"' | '\'' | '`'));
        match q {
            // (A character that's part of a sum is a number.)
            Some(q) if a.ends_with(q) && a.chars().count() > 1 && !a[1..a.len() - 1].contains(q) => {
                let text = &a[1..a.len() - 1];
                let from = bytes.len();
                if q == '`' { bytes.extend(text.replace("\\n", "\n").replace("\\0", "\0").bytes()) } else { bytes.extend(text.chars().map(|c| c as u32 as u8)) }
                while (bytes.len() - from) % each != 0 { bytes.push(0) }
            }
            _ => {
                let v = expr::eval(a, l)?;
                if each == 1 && !l.guess && !(-256..256).contains(&(v as i32)) {
                    return Err(format!("{} is too big for a byte.", v as i32));
                }
                bytes.extend(&(v as i32 as i64).to_le_bytes()[..each]);
            }
        }
    }
    Ok(bytes)
}

/// A file and all it includes.
pub fn assemble_file(path: &Path, outer: &dyn Scope) -> Result<Program, String> {
    let t = std::fs::read(path).map_err(|e| e.to_string())?;
    whole(&String::from_utf8_lossy(&t), Some(path), outer)
}
/// As if it were a file, but without one: what it includes is looked for in `path`'s folder.
pub fn assemble_text(text: &str, path: &Path, outer: &dyn Scope) -> Result<Program, String> {
    whole(text, Some(path), outer)
}
/// Something that's going to be at an address: a patch.
pub fn assemble(text: &str, at: u32, outer: &dyn Scope) -> Result<Program, String> {
    let mut p = build(text, None, at as i64, outer)?;
    let org = p.org;
    p.program.lines.iter_mut().for_each(|l| l.address = (l.address as i64 + org) as u32);
    Ok(p.program)
}

/// A whole program: what's assembled goes at the end of memory, which is where the machine starts.
fn whole(text: &str, path: Option<&Path>, outer: &dyn Scope) -> Result<Program, String> {
    let Built { mut program, org, places } = build(text, path, 0, outer)?;
    let p = &mut program;
    if p.image.is_empty() {
        return Err("There’s nothing in it.".into());
    }
    let has = |b: &[u8]| b.len() >= 1024 && b.len() % 1024 == 0 && b[b.len() - HEADER] == 0xEA;
    let mut base = 0x10_0000 - p.image.len() as i64;
    if !has(&p.image) {
        // It's only a program, so it needs somewhere to be and something to start it.
        let from = (org & 0xFFFF) as usize;
        if from + p.image.len() > BANK - HEADER {
            return Err("There’s no header at the end of it, and it’s too big for one to be made for it.".into());
        }
        let mut b = vec![0xFF; BANK];
        b[from..from + p.image.len()].copy_from_slice(&p.image);
        let start = p.labels.iter().find(|l| l.2 && matches!(l.0.as_str(), "start" | "_start" | "main")).map_or(from as u32, |l| l.1 & 0xFFFF);
        let color = p.pragmas.iter().any(|p| p.0 == "color" || p.0 == "colour") as u8;
        let upright = p.pragmas.iter().any(|p| p.0 == "vertical" || p.0 == "upright") as u8;
        b[BANK - HEADER..BANK - 2].copy_from_slice(&[0xEA, start as u8, (start >> 8) as u8, 0, 0xF0, 0, 0, color, 0, 0, 2, 0, 4 | upright, 0]);
        p.image = b;
        p.plain = true;
        base = 0xF_0000 + from as i64;
    }
    p.lines.iter_mut().for_each(|l| l.address = (l.address as i64 + base) as u32);
    for (name, value, _) in p.labels.iter_mut().filter(|l| l.2) {
        // (Where it is in memory, whatever it was told to think.)
        if let Some(Some(offset)) = places.get(name) { *value = (offset + base) as u32 }
    }
    p.labels.sort_by_key(|l| (l.1, l.0.clone()));
    // The sum of it all goes at the end, if it's been left for us to do.
    let n = p.image.len();
    if p.image[n - 2..] == [0, 0] || p.image[n - 2..] == [0xFF, 0xFF] {
        let sum = p.image[..n - 2].iter().fold(0u16, |s, v| s.wrapping_add(*v as u16));
        p.image[n - 2..].copy_from_slice(&sum.to_le_bytes());
    }
    Ok(program)
}

struct Built {
    /// (Its lines' addresses are how far into the image they are.)
    program: Program,
    org: i64,
    /// How far into the image each label is, for those that are in it.
    places: HashMap<String, Option<i64>>,
}

#[derive(Clone, Default, PartialEq)]
struct Section {
    name: String,
    start: Option<i64>,
    vstart: Option<i64>,
    follows: Option<String>,
    empty: bool,
    align: i64,
    size: i64,
    // Worked out from those: where it goes in the file, and what its labels start from.
    at: i64,
    base: i64,
}
impl Section {
    fn new(name: &str) -> Section {
        Section { name: name.into(), empty: name.starts_with(".bss"), align: 4, ..Section::default() }
    }
}

/// Puts them one after another, but for those that say where they are.
fn arrange(list: &mut [Section], org: i64) {
    let mut order: Vec<usize> = (0..list.len()).collect();
    order.sort_by_key(|&i| (list[i].empty, list[i].name != ".text"));
    let mut end = org;
    for i in order {
        let after = list[i].follows.as_ref().and_then(|f| list.iter().find(|s| s.name == *f)).map(|s| s.at + s.size);
        let s = &mut list[i];
        let from = after.unwrap_or(end);
        s.at = s.start.unwrap_or(if from == org { org } else { (from + s.align - 1) / s.align * s.align });
        s.base = s.vstart.unwrap_or(s.at);
        if !(s.empty && s.start.is_some()) { end = s.at + s.size }
    }
}

fn build(text: &str, path: Option<&Path>, at: i64, outer: &dyn Scope) -> Result<Built, String> {
    let (source, files, pragmas) = Preprocessor::new(&LIBRARY).run(text, path)?;
    let mut b = Builder { source: &source, files: &files, outer, org: at, labels: HashMap::new(), places: HashMap::new(), sections: vec![Section::new(".text")], long: HashMap::new(), found: HashMap::new() };
    let mut settled = false;
    for n in 0..40 {
        let before = (b.labels.clone(), b.sections.clone());
        b.pass(true, n)?;
        settled = before == (b.labels.clone(), b.sections.clone());
        if settled {
            break;
        }
    }
    let emitted = b.pass(false, 99)?;
    if !settled {
        return Err("The labels won’t settle: something depends on itself.".into());
    }
    let org = b.org;
    let last = b.sections.iter().filter(|s| !s.empty && s.size > 0).map(|s| s.at + s.size - org).max().unwrap_or(0);
    if !(0..=16 << 20).contains(&last) || b.sections.iter().any(|s| !s.empty && s.at < org) {
        return Err("A section starts before the ORG, or a very long way after it.".into());
    }
    let mut p = Program { image: vec![0; last as usize], pragmas, ..Program::default() };
    for (section, offset, line) in emitted {
        let s = &b.sections[section];
        if s.empty {
            continue;
        }
        let from = s.at - org + offset;
        p.image[from as usize..from as usize + line.bytes.len()].copy_from_slice(&line.bytes);
        p.lines.push(Line { address: from as u32, ..line });
    }
    p.lines.sort_by_key(|l| l.address);
    let mut places = HashMap::new();
    for (n, v) in &b.labels {
        if n.contains("..@") {
            continue;
        }
        let place = b.places.get(n);
        if let Some((s, o)) = place { places.insert(n.clone(), if b.sections[*s].empty { None } else { Some(b.sections[*s].at - org + o) }); }
        p.labels.push((n.clone(), *v as u32, place.is_some()));
    }
    p.labels.sort_by_key(|l| (l.1, l.0.clone()));
    p.files = files.clone();
    Ok(Built { program: p, org, places })
}

struct Builder<'a> {
    source: &'a [Source],
    files: &'a [String],
    outer: &'a dyn Scope,
    org: i64,
    labels: HashMap<String, i64>,
    /// Which section each one that's somewhere is in, and how far in.
    places: HashMap<String, (usize, i64)>,
    sections: Vec<Section>,
    /// Instructions that couldn't be short.
    long: HashMap<usize, u8>,
    /// What's been read for INCBIN.
    found: HashMap<PathBuf, Vec<u8>>,
}

impl Builder<'_> {
    fn pass(&mut self, guess: bool, number: u32) -> Result<Vec<(usize, i64, Line)>, String> {
        let mut out = vec![];
        let mut now = 0;
        let mut offsets = vec![0i64; self.sections.len()];
        let mut parent = String::new();
        let mut seen: HashSet<String> = HashSet::new();
        let mut last = (usize::MAX, 0);
        let mut total = 0;
        let mut id = 0;
        for s in self.source {
            let fail = |e: String| match Path::new(&self.files[s.file]).file_name() { Some(f) => format!("{}, line {}: {e}", f.to_string_lossy(), s.line), None => format!("Line {}: {e}", s.line) };
            let mut rest = s.text.trim();
            let mut labelled = false;
            // Labels first.
            loop {
                let n = rest.find(|c| !is_name(c)).unwrap_or(rest.len());
                let (word, after) = (&rest[..n], rest[n..].trim_start());
                if word.is_empty() || !word.starts_with(|c: char| c.is_ascii_alphabetic() || "_.?@".contains(c)) {
                    break;
                }
                let colon = after.starts_with(':');
                let (next, _) = first_word(after);
                let equ = next.eq_ignore_ascii_case("equ");
                if !colon && !equ && is_op(&word.to_lowercase()) {
                    break;
                }
                // (Something that isn't followed by anything known is a mistake.)
                if labelled || !(colon || equ || after.is_empty() || is_op(&next.to_lowercase())) {
                    return Err(fail(format!("There’s no instruction “{word}”.")));
                }
                labelled = true;
                let local = word.starts_with('.') && !word.starts_with("..");
                let key = if local { format!("{parent}{word}") } else { word.to_string() };
                if !seen.insert(key.clone()) {
                    return Err(fail(format!("“{word}” is there twice.")));
                }
                let here = self.sections[now].base + offsets[now];
                if equ {
                    let l = Labels { own: &self.labels, outer: self.outer, here, start: self.sections[now].base, parent: &parent, guess };
                    let v = expr::eval(&after[3..], &l).map_err(fail)? as i32 as i64;
                    self.labels.insert(key, v);
                    rest = "";
                    break;
                }
                if !word.starts_with('.') { parent = key.clone() }
                self.places.insert(key.clone(), (now, offsets[now]));
                self.labels.insert(key, here);
                rest = after.strip_prefix(':').unwrap_or(after).trim_start();
            }
            // `times` can be in front of anything, and changes as it goes.
            let mut times = 1;
            while first_word(rest).0.eq_ignore_ascii_case("times") {
                let r = first_word(rest).1;
                // The number goes on until there's something to do.
                let mut end = r.len();
                let mut depth = 0;
                for (i, c) in r.char_indices() {
                    depth += (c == '(') as i32 - (c == ')') as i32;
                    let starts = i > 0 && depth == 0 && r.as_bytes()[i - 1].is_ascii_whitespace() && c.is_ascii_alphabetic() || i > 0 && depth == 0 && r.as_bytes()[i - 1] == b')' && c.is_ascii_alphabetic();
                    if starts && is_op(&r[i..].split(|c| !is_name(c)).next().unwrap().to_lowercase()) {
                        end = i;
                        break;
                    }
                }
                let l = Labels { own: &self.labels, outer: self.outer, here: self.sections[now].base + offsets[now], start: self.sections[now].base, parent: &parent, guess };
                times = expr::eval(&r[..end], &l).map_err(fail)? as i32 as i64;
                if !(0..=16 << 20).contains(&times) {
                    if !guess {
                        return Err(fail(if times < 0 { format!("There’s {} bytes too much before this.", -times) } else { "That’s too many times.".into() }));
                    }
                    times = 0;
                }
                rest = r[end..].trim_start();
            }
            if rest.is_empty() {
                if labelled {
                    out.push((now, offsets[now], Line { address: 0, bytes: vec![], source: s.text.clone(), file: s.file, line: s.line }));
                    last = (s.file, s.line);
                }
                continue;
            }
            let (word, arguments) = first_word(rest);
            let lower = word.to_lowercase();
            match lower.as_str() {
                "org" => {
                    let l = Labels { own: &self.labels, outer: self.outer, here: 0, start: 0, parent: &parent, guess };
                    self.org = expr::eval(arguments, &l).map_err(fail)?;
                    arrange(&mut self.sections, self.org);
                    continue;
                }
                "section" | "segment" => {
                    let (name, how) = first_word(arguments);
                    now = self.sections.iter().position(|s| s.name == name).unwrap_or_else(|| {
                        self.sections.push(Section::new(name));
                        offsets.push(0);
                        self.sections.len() - 1
                    });
                    let l = Labels { own: &self.labels, outer: self.outer, here: 0, start: 0, parent: &parent, guess };
                    for part in how.replace("= ", "=").replace(" =", "=").split_whitespace() {
                        let (k, v) = part.split_once('=').unwrap_or((part, ""));
                        let section = &mut self.sections[now];
                        match k.to_lowercase().as_str() {
                            "start" => section.start = Some(expr::eval(v, &l).map_err(fail)?),
                            "vstart" => section.vstart = Some(expr::eval(v, &l).map_err(fail)?),
                            "align" => section.align = expr::eval(v, &l).map_err(fail)?.max(1),
                            "follows" => section.follows = Some(v.into()),
                            "nobits" => section.empty = true,
                            _ => {}
                        }
                    }
                    if self.sections[now].base == 0 { arrange(&mut self.sections, self.org) }
                    continue;
                }
                "cpu" | "bits" | "use16" | "global" | "extern" | "default" => {
                    if lower == "bits" && arguments.trim() != "16" {
                        return Err(fail("It can only do sixteen bits.".into()));
                    }
                    continue;
                }
                "end" => break,
                _ => {}
            }
            let mut bytes: Vec<u8> = vec![];
            let mut space = 0i64;
            let once = matches!(lower.as_str(), "db" | "nop") && !arguments.contains('$');
            let mut i = 0;
            while i < times {
                let here = self.sections[now].base + offsets[now] + bytes.len() as i64 + space;
                let l = Labels { own: &self.labels, outer: self.outer, here, start: self.sections[now].base, parent: &parent, guess };
                let value = |e: &str| expr::eval(e, &l).map_err(fail);
                let each = match lower.as_str() { "db" | "resb" => 1, "dw" | "resw" => 2, "dd" | "resd" => 4, "dq" => 8, _ => 0 };
                match lower.as_str() {
                    "db" | "dw" | "dd" | "dq" => bytes.extend(data(&split(arguments), each, &l).map_err(fail)?),
                    "resb" | "resw" | "resd" => space += value(arguments)? * each as i64,
                    "align" | "alignb" => {
                        let list = split(arguments);
                        let n = value(list.first().map_or("", |s| s))?.clamp(1, 1 << 20);
                        let gap = (n - (here - self.sections[now].base) % n) % n;
                        let fill = match list.get(1).map(|f| first_word(f)) { Some((d, v)) if d.eq_ignore_ascii_case("db") => value(v)? as u8, _ => if lower == "alignb" { 0 } else { 0x90 } };
                        if self.sections[now].empty { space += gap } else { bytes.resize(bytes.len() + gap as usize, fill) }
                    }
                    "incbin" => {
                        let list = split(arguments);
                        let name = list.first().map_or("", |s| s).trim_matches(['"', '\'']);
                        let p = beside(Some(Path::new(&self.files[s.file])), name);
                        let p = if p.exists() { p } else { beside(Some(Path::new(&self.files[0])), name) };
                        if !self.found.contains_key(&p) {
                            let b = std::fs::read(&p).map_err(|e| fail(format!("{name} can’t be read: {e}")))?;
                            self.found.insert(p.clone(), b);
                        }
                        let b = &self.found[&p];
                        let from = match list.get(1) { Some(e) => (value(e)?.max(0) as usize).min(b.len()), None => 0 };
                        let n = match list.get(2) { Some(e) => value(e)?.max(0) as usize, None => usize::MAX };
                        bytes.extend(&b[from..from + n.min(b.len() - from)]);
                    }
                    "absolute" => return Err(fail("Use SECTION .bss start= for that.".into())),
                    _ => {
                        let mut long = self.long.get(&id).copied().unwrap_or(0);
                        let mut c = Coder { here, guess, early: number == 0, long: &mut long, out: vec![] };
                        let (mut op, mut args) = (lower.clone(), arguments);
                        while let Some(p) = find(&PREFIXES, &op) {
                            c.out.push(p);
                            let (w, r) = first_word(args);
                            (op, args) = (w.to_lowercase(), r);
                            if op.is_empty() { break }
                        }
                        if !op.is_empty() {
                            if !is_op(&op) || DIRECTIVES.contains(&op.as_str()) {
                                return Err(fail(format!("There’s no instruction “{op}”.")));
                            }
                            let list = split(args).iter().map(|a| operand(a, &l)).collect::<Result<Vec<_>, _>>().map_err(fail)?;
                            instruction(&op, &list, &mut c).map_err(|e| fail(if list.iter().any(|o| o.text.is_empty()) { "Something’s missing between the commas.".into() } else { e }))?;
                        }
                        bytes.extend(c.out);
                        if long != 0 { self.long.insert(id, long); }
                    }
                }
                id += 1;
                i += 1;
                if once && bytes.len() == 1 && times > 1 {
                    bytes.resize(times as usize, bytes[0]);
                    break;
                }
                if bytes.len() as i64 + space > 32 << 20 {
                    return Err(fail("That’s too much.".into()));
                }
            }
            total += bytes.len();
            if total > 32 << 20 {
                return Err(fail("There’s more than fits on a cartridge.".into()));
            }
            let n = bytes.len() as i64 + space;
            if !guess || labelled {
                let new = last != (s.file, s.line);
                out.push((now, offsets[now], Line { address: 0, bytes, source: if new { s.text.clone() } else { String::new() }, file: s.file, line: s.line }));
                last = (s.file, s.line);
            }
            offsets[now] += n;
        }
        for (s, n) in self.sections.iter_mut().zip(offsets) { s.size = n }
        arrange(&mut self.sections, self.org);
        Ok(out)
    }
}
