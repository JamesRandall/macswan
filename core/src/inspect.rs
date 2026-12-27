//! The machine described as JSON, for the debugger and for agents; and its pictures.

use crate::board::{Board, HZ, PORTS, SOURCES};
use crate::cart::{Boot, Cart};
use crate::console::{Console, Model, MODELS};
use crate::cpu::{self, CS, DS, ES, SS};
use crate::display::{rgba, Display, Mode, HEIGHT, LAYERS, WIDTH};
use crate::pads::BUTTONS;
use serde_json::{json, Value};

pub fn flags(f: u16) -> String {
    [('o', cpu::OF), ('d', cpu::DF), ('i', cpu::IF), ('t', cpu::TF), ('s', cpu::SF), ('z', cpu::ZF), ('a', cpu::AF), ('p', cpu::PF), ('c', cpu::CF)].iter().map(|(c, b)| if f & b != 0 { c.to_ascii_uppercase() } else { *c }).collect()
}
/// How the debugger writes an address.
pub fn written(a: u32) -> String {
    if a >= PORTS { format!("port {:02X}h", a - PORTS) } else { format!("0x{a:05X}") }
}

pub const GENERAL: [&str; 8] = ["AX", "CX", "DX", "BX", "SP", "BP", "SI", "DI"];

pub fn registers(c: &Console) -> Value {
    let z = &c.cpu;
    let r = |n: &str, v: u16| json!({"name": n, "value": v, "bits": 16});
    let main: Vec<Value> = [0, 3, 1, 2, 6, 7, 5, 4].iter().map(|i| r(GENERAL[*i], z.r[*i])).chain([r("CS", z.s[CS]), r("DS", z.s[DS]), r("ES", z.s[ES]), r("SS", z.s[SS]), r("IP", z.ip), r("PSW", z.f)]).collect();
    json!({
        "pc": c.pc(), "psw": z.f, "flags": flags(z.f), "halted": z.halted, "repeating": z.repeating, "stack": ((z.s[SS] as u32) << 4) + z.r[cpu::SP] as u32 & 0xF_FFFF, "instructions": z.instructions, "interrupts": z.interrupts, "main": main,
    })
}

pub const ICONS: [&str; 6] = ["sleep", "vertical", "horizontal", "dot1", "dot2", "dot3"];
pub fn icons(b: &Board) -> Vec<&'static str> {
    (0..6).filter(|i| b.icons() >> i & 1 != 0).map(|i| ICONS[i]).collect()
}
pub fn model(m: Model) -> &'static str {
    MODELS.iter().find(|x| x.1 == m).unwrap().0
}

const VOICES: [&str; 5] = ["Channel 1", "Channel 2", "Channel 3", "Channel 4", "Hyper Voice"];

fn voices(b: &Board) -> Value {
    let s = &b.sound;
    let on = s.r[0x10];
    let table = (s.r[0xF] as usize) << 6;
    (0..5).map(|i| {
        let muted = s.muted >> i & 1 != 0;
        if i == 4 {
            let v = [0, 1].map(|i| i16::from_le_bytes([s.hyper[i * 2], s.hyper[i * 2 + 1]]));
            let on = s.hyper[6] & 0x80 != 0;
            return json!({"voice": 4, "name": VOICES[4], "kind": "samples", "on": on, "level": if on { v[0].unsigned_abs().max(v[1].unsigned_abs()) >> 5 } else { 0 }, "volume": v, "hz": 24000 / [1, 2, 3, 4, 5, 6, 8, 12][s.hyper[6] as usize >> 4 & 7], "muted": muted});
        }
        let kind = match i { 1 if on & 0x20 != 0 => "voice", 2 if on & 0x40 != 0 => "slide", 3 if on & 0x80 != 0 => "noise", _ => "wave" };
        let is = on >> i & 1 != 0 || kind == "voice";
        let each = 2048 - s.pitch(i) as u32;
        let volume = s.r[8 + i];
        let level = if !is { 0 } else if kind == "voice" { s.level[i][0].max(s.level[i][1]) as u32 * 4 } else { (volume >> 4).max(volume & 15) as u32 * 68 };
        json!({
            "voice": i, "name": VOICES[i], "kind": kind, "on": is, "level": level, "volume": [volume >> 4, volume & 15], "pitch": s.pitch(i), "hz": if kind == "noise" { HZ as f64 / each as f64 } else { HZ as f64 / each as f64 / 32.0 }, "muted": muted,
            "wave": (0..32).map(|n| b.ram[(table + i * 16 + n / 2) & 0xFFFF] >> (n % 2 * 4) & 15).collect::<Vec<_>>(), "table": table + i * 16, "place": s.place[i],
        })
    }).collect()
}

pub fn hardware(c: &Console) -> Value {
    let b = &c.board;
    let d = &b.display;
    let r = &d.r;
    let color = d.mode.color();
    let screens: Vec<Value> = (0..2).map(|n| {
        let mut v = json!({"number": n + 1, "on": r[0] >> n & 1 != 0, "hidden": d.hidden >> (n + 1) & 1 != 0, "map": d.screen(n), "scroll": [r[0x10 + n * 2], r[0x11 + n * 2]]});
        if n == 1 { v["window"] = json!({"on": r[0] & 0x20 != 0, "outside": r[0] & 0x10 != 0, "x": [r[8], r[10]], "y": [r[9], r[11]]}) }
        v
    }).collect();
    let rgb = |v: u16| rgba(v | if color { 0x8000 } else { 0 });
    let picture = json!({
        "on": r[0x14] & 1 != 0, "mode": d.mode.name(), "colour": color, "line": d.line, "lines": d.lines(), "dot": b.now.saturating_sub(d.line_start), "row": d.row(), "frame": d.frame_number, "width": WIDTH, "height": HEIGHT, "refresh": b.refresh_rate(),
        "background": rgb(d.colour(&b.ram, if color { r[1] } else { 8 | r[1] & 7 })), "backgroundPen": r[1], "lineCompare": r[3], "tiles": d.mode.tiles().1, "hidden": d.hidden, "layers": LAYERS,
        "shades": if color { Value::Null } else { (0..8).map(|i| json!(r[0x1C + i / 2] >> (i % 2 * 4) & 15)).collect() }, "icons": icons(b), "turn": b.turn.name(),
    });
    let sprites = json!({"on": r[0] & 4 != 0, "hidden": d.hidden & 8 != 0, "table": (r[4] as usize & if color { 63 } else { 31 }) << 9, "first": r[5], "count": r[6], "window": {"on": r[0] & 8 != 0, "x": [r[12], r[14]], "y": [r[13], r[15]]}});
    let f = &b.fetcher;
    let dma = json!([
        {"channel": "general", "on": false, "from": b.copy.0, "to": b.copy.1, "count": b.copy.2, "down": b.copy.3 & 0x40 != 0, "available": b.color()},
        {"channel": "sound", "on": f.control & 0x80 != 0, "from": f.from, "to": if f.control & 0x10 != 0 { PORTS + 0x69 } else { PORTS + 0x89 }, "count": f.length, "down": f.control & 0x40 != 0, "repeats": f.control & 8 != 0, "holds": f.control & 4 != 0, "hz": ([4000, 6000, 12000, 24000][f.control as usize & 3]), "available": b.color()},
    ]);
    let timers: Vec<Value> = (0..2).map(|i| {
        let (t, k) = (&b.timers[i], b.timer_control >> (i * 2));
        let hz = if i == 0 { HZ as f64 / 256.0 } else { b.refresh_rate() };
        json!({"timer": i, "name": (["Line timer", "Frame timer"][i]), "on": k & 1 != 0, "repeats": k & 2 != 0, "count": t.count, "reload": t.reload, "hz": hz / t.reload.max(1) as f64})
    }).collect();
    let interrupts = json!({
        "off": c.cpu.f & cpu::IF == 0, "halted": c.cpu.halted, "base": b.base, "sources": SOURCES.iter().enumerate().map(|(i, n)| json!({"name": n, "vector": b.base as usize + i, "enabled": b.enable >> i & 1 != 0, "pending": b.status >> i & 1 != 0, "handler": handler(b, b.base as usize + i)})).collect::<Vec<_>>(),
    });
    let k = &b.banks;
    let bank = |n: u32| b.rom_at(n << 16) >> 16;
    json!({
        "console": model(b.model), "consoleName": b.model.name(), "off": b.off, "picture": picture, "screens": screens, "sprites": sprites, "palettes": palettes(b), "dma": dma, "timers": timers, "interrupts": interrupts,
        "pad": {"buttons": BUTTONS.iter().enumerate().filter(|(i, _)| b.pad.buttons >> i & 1 != 0).map(|x| *x.1).collect::<Vec<_>>()},
        "sound": {"voices": voices(b), "headphones": b.sound.headphones, "speaker": b.sound.r[0x11] & 1 != 0, "phones": b.sound.r[0x11] & 8 != 0, "shift": b.sound.r[0x11] >> 1 & 3, "table": (b.sound.r[0xF] as u32) << 6, "slide": {"step": b.sound.r[0xC] as i8, "time": b.sound.r[0xD]}, "noise": b.sound.r[0xE] & 7},
        "serial": {"on": b.serial & 0x80 != 0, "baud": if b.serial & 0x40 != 0 { 38400 } else { 9600 }, "sent": b.said.len(), "last": b.sending},
        "memory": {
            "ram": if b.color() { 0x1_0000 } else { 0x4000 }, "boot": b.system[0] & 1 == 0, "wide": b.system[0] & 4 != 0, "slow": b.system[0] & 8 != 0, "mapper": b.cart.mapper_name(), "linear": k.linear, "ramBank": k.ram, "romBanks": k.rom, "fileBanks": [bank(2), bank(3), bank(4)],
            "save": b.cart.save.name(), "clock": b.rtc.as_ref().map(|r| r.time(b.now)), "system": boot(&b.boot),
        },
    })
}
fn handler(b: &Board, vector: usize) -> u32 {
    let w = |a: usize| b.ram[a] as u32 | (b.ram[a + 1] as u32) << 8;
    (w(vector * 4 + 2) * 16 + w(vector * 4)) & 0xF_FFFF
}
/// Sixteen palettes' colours, as RGBA.
fn palettes(b: &Board) -> Vec<Vec<u32>> {
    let d = &b.display;
    let n = if matches!(d.mode, Mode::Planar | Mode::Packed) { 16 } else { 4 };
    (0..16u8).map(|p| (0..n).map(|c| rgba(d.colour(&b.ram, p << 4 | c) | if d.mode.color() { 0x8000 } else { 0 })).collect()).collect()
}

pub fn boot(b: &Boot) -> Value {
    json!({"name": b.name, "ours": b.ours, "colour": b.color(), "crc": format!("{:08x}", b.crc)})
}

pub fn cart(c: &Cart) -> Value {
    let save = c.save.size();
    json!({
        "title": c.title, "maker": c.maker, "kind": c.kind(), "size": c.size, "romSize": c.rom.len(), "turn": c.turn.name(), "colour": c.color, "challenge": c.challenge, "mapper": c.mapper_name(), "number": c.number, "version": c.version,
        "crc": format!("{:08x}", c.crc), "id": format!("{:08x}", c.id), "checksum": c.checksum.0, "checksumOK": c.checksum.0 == c.checksum.1, "save": c.save.name(), "ram": save, "battery": save > 0 || c.clock(), "clock": c.clock(), "header": c.header(),
    })
}

/// One of the 128 the console has room for.
fn sprite(b: &Board, n: usize) -> (u16, u8, u8) {
    let s = &b.display.sprites[n * 4..n * 4 + 4];
    (u16::from_le_bytes([s[0], s[1]]), s[3], s[2])
}
pub fn sprites(c: &Console) -> Value {
    let b = &c.board;
    let d = &b.display;
    (0..128usize).map(|n| {
        let (v, x, y) = sprite(b, n);
        let used = n.wrapping_sub(d.first_sprite as usize) & 127 < d.sprite_count as usize;
        let (size, at) = d.mode.tiles();
        json!({
            "number": n, "x": if x > 248 { x as i32 - 256 } else { x as i32 }, "y": if y > 248 { y as i32 - 256 } else { y as i32 }, "width": 8, "height": 8, "tile": v & 0x1FF, "address": at + (v as usize & 0x1FF) * size, "palette": 8 | v >> 9 & 7, "inside": v & 0x1000 == 0, "front": v & 0x2000 != 0,
            "flipX": v & 0x4000 != 0, "flipY": v & 0x8000 != 0, "used": used, "visible": used && (x < WIDTH as u8 || x > 248) && (y < HEIGHT as u8 || y > 248),
        })
    }).collect()
}

const CLEAR: u32 = 0;

/// Pictures of what's in memory: `screen`, `tiles`, `map`, `sprites`, `sprite` or `palette`. RGBA, clear where there's nothing.
pub fn picture(c: &Console, what: &str, a: &Value) -> Result<(usize, usize, Vec<u32>), String> {
    let b = &c.board;
    let d = &b.display;
    let number = |k: &str, or: u64| a[k].as_u64().unwrap_or(or) as usize;
    let deep = matches!(d.mode, Mode::Planar | Mode::Packed);
    // A dot, unless it's one that's see-through.
    let dot = |palette: u8, k: u8| if k == 0 && (deep || palette & 4 != 0) { CLEAR } else { rgba(d.colour(&b.ram, palette << 4 | k) | if d.mode.color() { 0x8000 } else { 0 }) };
    Ok(match what {
        "screen" => {
            // (The way the console has it, if that's asked for.)
            if a["turned"] == false {
                return Ok((WIDTH, HEIGHT, d.pixels.clone()));
            }
            let (w, h, px) = c.picture();
            (w, h, px.into_owned())
        }
        "palette" => (16, 16, (0..256).map(|i| if deep || i % 16 < 4 { rgba(d.colour(&b.ram, i as u8) | if d.mode.color() { 0x8000 } else { 0 }) } else { CLEAR }).collect()),
        "tiles" => {
            let palette = number("palette", 0) as u8 & 15;
            let columns = number("columns", 32).clamp(1, 64);
            let first = number("first", 0).min(1023);
            let rows = number("rows", (if d.mode.color() { 1024 } else { 512 } - first as u64).div_ceil(columns as u64)).clamp(1, 128);
            let w = columns * 8;
            (w, rows * 8, (0..w * rows * 8).map(|i| {
                let (x, y) = (i % w, i / w);
                let k = Display::row_of(d.mode, &b.ram, first + y / 8 * columns + x / 8, y % 8)[x % 8];
                // (Nothing's see-through if there's nothing for it to be in front of.)
                if a["solid"] == true { rgba(d.colour(&b.ram, palette << 4 | k) | if d.mode.color() { 0x8000 } else { 0 }) } else { dot(palette, k) }
            }).collect())
        }
        "map" => {
            let n = number("bg", 1);
            if !(1..=2).contains(&n) {
                return Err("There are only screens 1 and 2.".into());
            }
            let at = d.screen(n - 1);
            (256, 256, (0..0x1_0000).map(|i| {
                let (x, y) = (i % 256, i / 256);
                let e = at + (y / 8 * 32 + x / 8) * 2;
                let v = u16::from_le_bytes([b.ram[e], b.ram[e + 1]]) as usize;
                let tile = v & 0x1FF | if d.mode.color() { v >> 13 & 1 } else { 0 } << 9;
                let row = Display::row_of(d.mode, &b.ram, tile, if v & 0x8000 != 0 { 7 - y % 8 } else { y % 8 });
                dot((v >> 9 & 15) as u8, row[if v & 0x4000 != 0 { 7 - x % 8 } else { x % 8 }])
            }).collect())
        }
        "sprite" | "sprites" => {
            let one = |n: usize, x: usize, y: usize| {
                let (v, ..) = sprite(b, n);
                let row = Display::row_of(d.mode, &b.ram, v as usize & 0x1FF, if v & 0x8000 != 0 { 7 - y } else { y });
                dot(8 | (v >> 9 & 7) as u8, row[if v & 0x4000 != 0 { 7 - x } else { x }])
            };
            if what == "sprite" {
                let n = number("number", 0) & 127;
                (8, 8, (0..64).map(|i| one(n, i % 8, i / 8)).collect())
            } else {
                // All 128, sixteen to a row, with a gap between.
                (16 * 9, 8 * 9, (0..16 * 9 * 8 * 9).map(|i| {
                    let (x, y) = (i % 144, i / 144);
                    if x % 9 == 8 || y % 9 == 8 { CLEAR } else { one(y / 9 * 16 + x / 9, x % 9, y % 9) }
                }).collect())
            }
        }
        _ => return Err(format!("There’s no picture of “{what}”: it’s screen, tiles, map, sprites, sprite or palette.")),
    })
}
