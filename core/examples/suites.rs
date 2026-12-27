//! Runs other people's tests of the processor and the console, which aren't kept here: see the README for where they're from.
//!
//!   suites v30 FOLDER [NAME…]      SingleStepTests' V30 files, as .MOO.gz (v1/full/core: it can't do the others)
//!   suites rom FILE SECONDS OUT.png [buttons@seconds…]  [--model M]   runs something, and pictures it
//!   suites asm FILE OUT.ws         assembles something
//!                                  with TEXT=1, says what's on its screens too, if their tiles are letters

use std::io::Read;
use std::path::Path;
use std::sync::Arc;
use swan_core::cpu::{self, Bus, Cpu};
use swan_core::{cart::Cart, Console, Setup};

struct Flat {
    ram: Vec<u8>,
    touched: Vec<u32>,
}
impl Bus for Flat {
    fn read8(&mut self, a: u32) -> u8 { self.ram[a as usize] }
    fn read16(&mut self, a: u32) -> u16 { self.ram[a as usize] as u16 | (self.ram[(a as usize + 1) & 0xFFFFF] as u16) << 8 }
    fn write8(&mut self, a: u32, v: u8) { self.touched.push(a); self.ram[a as usize] = v }
    fn write16(&mut self, a: u32, v: u16) { self.write8(a, v as u8); self.write8((a + 1) & 0xFFFFF, (v >> 8) as u8) }
    fn fetch(&mut self, a: u32) -> u8 { self.ram[a as usize] }
    fn fetching(&self, _: u32) -> u32 { 1 }
    fn in8(&mut self, _: u16) -> u8 { 0xFF }
    fn in16(&mut self, _: u16) -> u16 { 0xFFFF }
    fn out8(&mut self, _: u16, _: u8) {}
    fn out16(&mut self, _: u16, _: u16) {}
    fn pass(&mut self, _: u32) {}
    fn used(&mut self) -> (u32, u32) { (0, 0) }
    fn wait(&mut self) {}
    fn irq(&self) -> bool { false }
    fn nmi(&self) -> bool { false }
    fn vector(&mut self) -> u8 { 0 }
}

const NAMES: [&str; 14] = ["ax", "bx", "cx", "dx", "cs", "ss", "ds", "es", "sp", "bp", "si", "di", "ip", "flags"];

fn u32_at(b: &[u8], i: usize) -> usize { u32::from_le_bytes(b[i..i + 4].try_into().unwrap()) as usize }
fn chunks(b: &[u8]) -> Vec<(&[u8], &[u8])> {
    let mut i = 0;
    let mut v = vec![];
    while i + 8 <= b.len() {
        let n = u32_at(b, i + 4);
        v.push((&b[i..i + 4], &b[i + 8..i + 8 + n]));
        i += 8 + n;
    }
    v
}
fn part<'a>(c: &[(&'a [u8], &'a [u8])], n: &[u8]) -> Option<&'a [u8]> { c.iter().find(|x| x.0 == n).map(|x| x.1) }
fn registers(b: &[u8], into: &mut [u16; 14]) {
    let which = u16::from_le_bytes([b[0], b[1]]);
    let mut at = 2;
    for (i, r) in into.iter_mut().enumerate() {
        if which >> i & 1 != 0 { *r = u16::from_le_bytes([b[at], b[at + 1]]); at += 2 }
    }
}
fn memory(b: &[u8]) -> Vec<(u32, u8)> { (0..u32_at(b, 0)).map(|i| (u32_at(b, 4 + i * 5) as u32, b[8 + i * 5])).collect() }

/// Where a V30 isn't a V30MZ: encodings it hasn't got, or does something else with. (What a V30MZ does there is what WSCpuTest checks.)
fn left_out(name: &str, bytes: &[u8], r: &[u16; 14]) -> Option<&'static str> {
    let at = bytes.iter().position(|b| !matches!(b, 0x26 | 0x2E | 0x36 | 0x3E | 0xF0 | 0xF2 | 0xF3 | 0x64 | 0x65)).unwrap_or(0);
    let last = bytes[bytes.len() - 1];
    let (al, cl) = (r[0] as u8, r[2] as u8);
    let group = name.split('.').next().unwrap();
    Some(match group {
        _ if name.starts_with("0F") => "0F and what follows it: the V30's own instructions",
        _ if bytes[..at].iter().any(|b| matches!(b, 0x64 | 0x65)) => "REPC and REPNC",
        "D6" => "D6: another XLAT on a V30, SALC on a V30MZ",
        "F6" | "F7" if name.ends_with(".1") => "F6 /1 and F7 /1: another TEST on a V30",
        "C0" | "C1" | "D0" | "D1" | "D2" | "D3" if name.ends_with(".6") => "shifts' /6: another SHL on a V30, and nothing left on a V30MZ",
        "C0" | "C1" | "D2" | "D3" if (if group < "D0" { last } else { cl }) & 0x1F == 0 || (if group < "D0" { last } else { cl }) > 31 => "shifts by none, or more than 31, which a V30 doesn't cut down",
        "D4" if last == 0 => "AAM 0: no exception on a V30",
        "D5" if last != 10 => "AAD by anything but 10, which a V30 takes no notice of",
        "27" | "2F" if (0x9A..=0x9F).contains(&al) && r[13] & 0x10 != 0 => "DAA and DAS of 9Ah to 9Fh with half a carry",
        _ => return None,
    })
}
/// Flags that nobody says what'll happen to.
fn undefined(name: &str) -> u16 {
    match name {
        "69" | "6B" | "F6.4" | "F6.5" | "F7.4" | "F7.5" => 0xD4,
        "F6.6" | "F6.7" | "F7.6" | "F7.7" | "D4" => 0x8D5,
        "D5" => 0x811,
        "37" | "3F" => 0x8C4,
        "27" | "2F" => 0x800,
        _ if name.starts_with("D0") || name.starts_with("D1") => 0x10,
        _ if name.starts_with(['C', 'D']) && name.contains('.') && !name.starts_with("C6") && !name.starts_with("C7") => 0x810,
        _ => 0,
    }
}

fn v30(folder: &Path, only: &[String]) {
    let mut files: Vec<_> = std::fs::read_dir(folder).unwrap().map(|f| f.unwrap().path()).filter(|p| p.to_string_lossy().ends_with(".MOO.gz")).collect();
    files.sort();
    let (mut passed, mut total) = (0, 0);
    let mut out: std::collections::BTreeMap<&str, u32> = Default::default();
    let mut flat = Flat { ram: vec![0; 1 << 20], touched: vec![] };
    for f in files {
        let name = f.file_name().unwrap().to_string_lossy().split('.').take_while(|p| *p != "MOO").collect::<Vec<_>>().join(".");
        if !only.is_empty() && !only.contains(&name) { continue }
        let mut b = vec![];
        flate2::read::GzDecoder::new(std::fs::File::open(&f).unwrap()).read_to_end(&mut b).unwrap();
        let all = chunks(&b);
        let mut mask = [0xFFFFu16; 14];
        if let Some(m) = part(&all, b"RMSK") { registers(m, &mut mask) }
        let (mut ok, mut n) = (0, 0);
        let mut first = String::new();
        let loose = undefined(&name);
        mask[13] &= !loose;
        for t in all.iter().filter(|c| c.0 == b"TEST") {
            let c = chunks(&t.1[4..]);
            let (init, last) = (chunks(part(&c, b"INIT").unwrap()), chunks(part(&c, b"FINA").unwrap()));
            let mut r = [0u16; 14];
            registers(part(&init, b"REGS").unwrap(), &mut r);
            let mut want = r;
            registers(part(&last, b"REGS").unwrap(), &mut want);
            if let Some(why) = left_out(&name, &part(&c, b"BYTS").unwrap()[4..], &r) {
                *out.entry(why).or_insert(0) += 1;
                continue;
            }
            let start = memory(part(&init, b"RAM ").unwrap());
            start.iter().for_each(|(a, v)| flat.ram[*a as usize] = *v);
            flat.touched.clear();
            let mut z = Cpu::default();
            (z.r, z.s, z.ip) = ([r[0], r[2], r[3], r[1], r[8], r[9], r[10], r[11]], [r[7], r[4], r[5], r[6]], r[12]);
            z.set_flags(r[13]);
            for _ in 0..200_000 {
                z.step(&mut flat);
                if !z.repeating { break }
            }
            let got = [z.r[0], z.r[3], z.r[1], z.r[2], z.s[1], z.s[2], z.s[3], z.s[0], z.r[4], z.r[5], z.r[6], z.r[7], z.ip, z.f];
            let end = memory(part(&last, b"RAM ").unwrap());
            let mut wrong = vec![];
            for i in 0..14 {
                if (got[i] ^ want[i]) & mask[i] != 0 { wrong.push(format!("{} {:04X} not {:04X}", NAMES[i], got[i], want[i])) }
            }
            // (Dividing by nothing leaves flags on the stack.)
            let pushed = if part(&c, b"EXCP").is_some() { (((want[5] as u32) << 4) + want[8].wrapping_add(4) as u32) & 0xFFFFF } else { !0 };
            for (a, v) in &end {
                let alike = if *a == pushed { !(loose as u8) } else if *a == pushed.wrapping_add(1) { !((loose >> 8) as u8) } else { 0xFF };
                if (flat.ram[*a as usize] ^ *v) & alike != 0 { wrong.push(format!("[{a:05X}] {:02X} not {v:02X}", flat.ram[*a as usize])) } }
            n += 1;
            if wrong.is_empty() { ok += 1 } else if first.is_empty() {
                first = format!("{} {:02X?} f={:04X}: {}", String::from_utf8_lossy(&part(&c, b"NAME").unwrap()[4..]), &part(&c, b"BYTS").unwrap()[4..], r[13], wrong.join(", "));
            }
            start.iter().for_each(|(a, _)| flat.ram[*a as usize] = 0);
            for a in flat.touched.drain(..) { flat.ram[a as usize] = 0 }
        }
        passed += ok;
        total += n;
        if ok < n { println!("{name:6} {ok}/{n}  {first}") }
    }
    println!("{passed} of {total}");
    for (why, n) in &out { println!("left out {n:7}: {why}") }
    println!("left out {:7} in all", out.values().sum::<u32>());
}

fn start(file: &str, model: &str) -> Console {
    let p = Path::new(file);
    let cart = if file.ends_with(".asm") { swan_core::asm::assemble_file(p, &swan_core::expr::Nothing).and_then(|p| p.cart()) } else { Cart::open(p) };
    let model = swan_core::console::MODELS.iter().find(|m| m.0 == model).unwrap().1;
    Console::new(Arc::new(cart.unwrap_or_else(|e| panic!("{e}"))), Setup { model, ..Setup::default() })
}

fn main() {
    let mut a: Vec<String> = std::env::args().skip(1).collect();
    let mut model = "auto".to_string();
    if let Some(i) = a.iter().position(|x| x == "--model") { model = a[i + 1].clone(); a.drain(i..i + 2); }
    match a[0].as_str() {
        "v30" => v30(Path::new(&a[1]), &a[2..]),
        // Where it is and what time it is, for so many instructions from a label.
        "trace" => {
            let p = swan_core::asm::assemble_file(Path::new(&a[1]), &swan_core::expr::Nothing).unwrap_or_else(|e| panic!("{e}"));
            let from = p.labels.iter().find(|l| l.0 == a[2]).unwrap().1;
            let mut c = Console::new(Arc::new(p.cart().unwrap()), Setup::default());
            while c.pc() != from { c.step() }
            let mut last = c.board.now;
            for _ in 0..a[3].parse::<usize>().unwrap() {
                let (pc, sp) = (c.pc(), c.cpu.r[4]);
                c.step();
                println!("{pc:05X} {:02X} {:02X}  sp {sp:04X}  +{}", c.board.peek8(pc), c.board.peek8(pc + 1), c.board.now - last);
                last = c.board.now;
            }
        }
        "asm" => {
            let p = swan_core::asm::assemble_file(Path::new(&a[1]), &swan_core::expr::Nothing).unwrap_or_else(|e| panic!("{e}"));
            std::fs::write(&a[2], &p.image).unwrap();
            println!("{} bytes, {} labels", p.image.len(), p.labels.len());
        }
        "rom" => {
            let mut c = start(&a[1], &model);
            let hz = swan_core::board::HZ as f64;
            let end = (a[2].parse::<f64>().unwrap() * hz) as u64;
            let keys: Vec<(u64, u64, u16)> = a[4..].iter().map(|k| {
                let (b, t) = k.split_once('@').unwrap();
                let (t, long) = t.split_once('+').unwrap_or((t, "0.1"));
                let t = t.parse::<f64>().unwrap();
                ((t * hz) as u64, ((t + long.parse::<f64>().unwrap()) * hz) as u64, swan_core::pads::named(&b.split('+').collect::<Vec<_>>(), c.board.turn).unwrap())
            }).collect();
            while c.board.now < end {
                c.board.pad.buttons = keys.iter().filter(|k| c.board.now >= k.0 && c.board.now < k.1).fold(0, |v, k| v | k.2);
                let to = c.board.now + 20_000;
                c.run(to.min(end));
            }
            c.compose();
            let (w, h, px) = c.picture();
            let _ = h;
            std::fs::write(&a[3], swan_core::png::encode(&px, w, 3, 3)).unwrap();
            println!("{} at {:05X}, {} instructions, {} interrupts, peak {}", c.board.model.name(), c.pc(), c.cpu.instructions, c.cpu.interrupts, c.board.sound.output.iter().map(|s| s.unsigned_abs()).max().unwrap_or(0));
            // What's written on it, for tests that use tiles that are letters' own numbers.
            if std::env::var("TEXT").is_ok() {
                let b = &c.board;
                for n in 0..2 {
                    if b.display.r[0] >> n & 1 == 0 { continue }
                    let (sx, sy) = (b.display.r[0x10 + n * 2] as usize / 8, b.display.r[0x11 + n * 2] as usize / 8);
                    for y in 0..18 {
                        let l: String = (0..28).map(|x| b.ram[b.display.screen(n) + ((y + sy) % 32) * 64 + (x + sx) % 32 * 2]).map(|v| if (32..127).contains(&v) { v as char } else { ' ' }).collect();
                        if !l.trim().is_empty() { println!("{n}|{}", l.trim_end()) }
                    }
                }
            }
            let _ = cpu::CF;
        }
        _ => panic!("v30, rom or asm"),
    }
}
