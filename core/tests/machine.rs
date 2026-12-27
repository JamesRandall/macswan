//! The whole machine, run from the programs that come with it and from small ones made here.

use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Arc;
use swan_core::cart::{Cart, Turn};
use swan_core::console::Model;
use swan_core::expr::Nothing;
use swan_core::session::{lone_command, Session};
use swan_core::{asm, Console, Setup, Stop};

fn program(n: &str) -> String {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../resources/programs").join(n).to_string_lossy().into()
}
fn session(n: &str) -> Session {
    Session::new(&json!({"path": program(n)})).unwrap()
}
#[track_caller]
fn ask(s: &mut Session, name: &str, a: Value) -> Value {
    s.command(name, &a).unwrap_or_else(|e| panic!("{name}: {e}"))
}
fn frames(s: &mut Session, n: u64) {
    let end = s.console.board.display.frame_number + n;
    while s.console.board.display.frame_number < end {
        s.run(10_000_000);
    }
}
#[track_caller]
fn value(s: &mut Session, e: &str) -> u64 {
    ask(s, "evaluate", json!({"expression": e}))["value"].as_u64().unwrap()
}
/// Runs until the debugger stops it, and says why.
#[track_caller]
fn until(s: &mut Session) -> Value {
    for _ in 0..900 {
        if s.run(10_000_000) == Stop::Debugger {
            return ask(s, "stop_reason", Value::Null);
        }
    }
    panic!("it never stopped");
}
const A: u16 = swan_core::pads::A;

// MARK: What's done over and over

#[test]
fn the_same_every_time() {
    for n in ["Hello.asm", "Moths.asm", "Cygnets.asm"] {
        let run = || {
            let mut s = session(n);
            for f in 0..400u64 {
                s.input(if f % 50 == 20 { A } else { 1 << (f / 30 % 8) });
                frames(&mut s, 1);
            }
            (s.console.save_state(), s.console.board.display.pixels.clone(), s.console.board.sound.output.clone())
        };
        assert!(run() == run(), "{n}");
    }
}

#[test]
fn states_go_back_to_where_they_were() {
    let mut s = session("Moths.asm");
    s.input(A);
    frames(&mut s, 45);
    let state = s.console.save_state();
    frames(&mut s, 30);
    let (after, picture) = (s.console.save_state(), s.console.board.display.pixels.clone());
    s.load_state(&state).unwrap();
    frames(&mut s, 30);
    assert!(s.console.save_state() == after && s.console.board.display.pixels == picture);
    // Partway through repeating something, too.
    let mut s = session("Moths.asm");
    while !s.console.cpu.repeating {
        s.console.step();
    }
    let state = s.console.save_state();
    let on = |s: &mut Session| {
        (0..50_000).for_each(|_| s.console.step());
        s.console.save_state()
    };
    let there = on(&mut s);
    s.load_state(&state).unwrap();
    assert!(on(&mut s) == there);

    // Ones that are no good are turned down, and nothing's changed.
    let mut bad = after.clone();
    bad.truncate(5000);
    let now = s.console.save_state();
    assert!(s.load_state(&bad).is_err() && s.console.save_state() == now);
    assert!(s.load_state(b"nonsense").is_err());
    let other = session("Hello.asm").console.save_state();
    assert!(s.load_state(&other).unwrap_err().contains("different game"));
    let mut crystal = Session::new(&json!({"path": program("Moths.asm"), "console": "crystal"})).unwrap();
    assert!(crystal.load_state(&after).unwrap_err().contains("different console"));
}

/// States that have been damaged in any way at all do no harm: they're turned down, or they run.
#[test]
fn damaged_states() {
    let mut s = session("Moths.asm");
    frames(&mut s, 30);
    let good = s.console.save_state();
    let mut seed = 12345u64;
    let mut chance = |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    for i in 0..400 {
        let mut b = good.clone();
        for _ in 0..1 + chance(8) {
            // (Half of them in what isn't just memory.)
            let from = [17, b.len() - 3000][i % 2];
            let at = from + chance(if i % 4 == 0 { 200 } else { b.len() - from });
            b[at] = chance(256) as u8;
        }
        if s.load_state(&b).is_ok() {
            (0..3).for_each(|_| { s.run(100_000); });
            for n in ["status", "hardware", "registers", "sprites", "call_stack"] {
                let _ = s.command(n, &Value::Null);
            }
        }
    }
    s.load_state(&good).unwrap();
    assert!(s.console.save_state() == good);
}

#[test]
fn going_back() {
    let mut s = session("Moths.asm");
    for f in 0..240u16 {
        s.input(if f == 20 { A } else { 1 << (f / 30 % 8) });
        frames(&mut s, 1);
    }
    let (now, state) = (s.console.board.now, s.console.save_state());
    let line = ask(&mut s, "timeline", Value::Null);
    assert!(line["snapshots"].as_array().unwrap().len() >= 6, "{line}");
    ask(&mut s, "rewind", json!({"seconds": 2}));
    assert!(s.console.seconds() < now as f64 / swan_core::board::HZ as f64 - 1.9);
    // And forward again: exactly, what was held and all.
    ask(&mut s, "go_to", json!({"at": now}));
    assert!(s.console.board.now == now && s.console.save_state() == state, "it's all as it was");

    // An instruction at a time.
    let ran = |s: &Session| s.console.cpu.instructions + s.console.cpu.interrupts;
    ask(&mut s, "step", json!({"kind": "to", "address": "Everything"}));
    until(&mut s);
    let before = ran(&s);
    ask(&mut s, "step", json!({"kind": "into", "count": 25}));
    until(&mut s);
    assert_eq!(ran(&s), before + 25);
    let regs = |s: &Session| (s.console.pc(), s.console.cpu.r, s.console.cpu.f);
    for _ in 0..30 {
        let there = (regs(&s), ran(&s));
        ask(&mut s, "step", json!({"kind": "into"}));
        until(&mut s);
        assert_eq!(ran(&s), there.1 + 1);
        ask(&mut s, "back", Value::Null);
        assert_eq!((regs(&s), ran(&s)), there);
        ask(&mut s, "step", json!({"kind": "into"}));
        until(&mut s);
    }

    // Back to when something was last written.
    let there = s.console.board.now;
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "Held"}));
    let r = ask(&mut s, "reverse_continue", Value::Null);
    assert!(r["reason"]["text"].as_str().unwrap().contains("to Held"), "{r}");
    assert!(s.console.board.now < there);
}

/// What's changed from outside is part of the past too.
#[test]
fn going_back_over_a_change() {
    let mut s = session("Hello.asm");
    frames(&mut s, 60);
    ask(&mut s, "assemble", json!({"address": "3000h", "source": " cli\n mov ax, 0\nagain: inc ax\n jmp again", "write": true}));
    for (name, value) in [("irqon", 0), ("cs", 0), ("pc", 0x3000)] {
        ask(&mut s, "set_register", json!({"name": name, "value": value}));
    }
    ask(&mut s, "step", json!({"kind": "into", "count": 21}));
    until(&mut s);
    assert_eq!((s.console.pc(), s.console.cpu.r[0]), (0x3005, 10));
    ask(&mut s, "back", json!({"count": 2}));
    assert_eq!((s.console.pc(), s.console.cpu.r[0]), (0x3005, 9));
    ask(&mut s, "back", json!({"count": 19}));
    assert_eq!(s.console.pc(), 0x3000);
}

// MARK: The debugger

#[test]
fn breakpoints() {
    let mut s = session("Moths.asm");
    // Its symbols and lines are known, from having been assembled.
    let b = ask(&mut s, "add_breakpoint", json!({"address": "Moth"}));
    assert!(b["file"].as_str().unwrap().ends_with("Moths.asm") && b["place"] == "Moth", "{b}");
    let r = until(&mut s);
    assert_eq!((r["breakpoint"].clone(), r["text"].clone()), (b["id"].clone(), json!("Reached Moth")));
    let calls = ask(&mut s, "call_stack", Value::Null);
    let names: Vec<&str> = calls.as_array().unwrap().iter().map(|c| c["name"].as_str().unwrap()).collect();
    assert_eq!(names[0], "Moth");
    assert!(names[1].starts_with("Title.wait"), "{names:?}");
    let clear = json!({"all": true});
    ask(&mut s, "delete_breakpoint", clear.clone());

    // Memory, and ports.
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "Time", "condition": "b[Time] > 3"}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains(" wrote "));
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "read", "address": "Flight"}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains("read "));
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "SPR_COUNT"}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains("SPR_COUNT"));
    ask(&mut s, "delete_breakpoint", clear.clone());

    // A log point doesn't stop it; ignoring lets it pass; a line of the picture; an interrupt.
    ask(&mut s, "add_breakpoint", json!({"address": "Moth", "log": "at {w[Time]} {ax:x}"}));
    ask(&mut s, "add_breakpoint", json!({"address": "Moth", "ignore": 3}));
    until(&mut s);
    assert_eq!(ask(&mut s, "log", Value::Null)["lines"].as_array().unwrap().len(), 4);
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "scanline", "address": 100}));
    until(&mut s);
    assert_eq!(s.console.board.display.line, 100);
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "interrupt", "source": "vblank"}));
    let r = until(&mut s);
    assert_eq!(s.symbols.describe(s.console.pc()).unwrap(), "Frame", "{r}");
    assert!(r["text"].as_str().unwrap().starts_with("The interrupt at the end of the picture"), "{r}");
    ask(&mut s, "delete_breakpoint", clear.clone());
    for bad in [json!({"address": "nowhere"}), json!({"address": "main", "condition": "ax +"}), json!({"kind": "odd"}), json!({"address": "KEYPAD"}), json!({"address": 0x200000}), json!({"kind": "interrupt", "source": "odd"})] {
        assert!(s.command("add_breakpoint", &bad).is_err(), "{bad}");
    }
    // Something gone wrong: dividing by nothing, and running where there's nothing.
    ask(&mut s, "add_breakpoint", json!({"kind": "crash"}));
    ask(&mut s, "set_register", json!({"name": "irqon", "value": 0}));
    ask(&mut s, "assemble", json!({"address": "3000h", "source": " xor bx, bx\n div bx", "write": true}));
    ask(&mut s, "set_register", json!({"name": "cs", "value": 0}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "3000h"}));
    let r = until(&mut s);
    assert!(r["text"].as_str().unwrap().starts_with("A division that couldn’t be done"), "{r}");
    let mut s = Session::new(&json!({"path": program("Cygnets.asm")})).unwrap();
    frames(&mut s, 10);
    ask(&mut s, "add_breakpoint", json!({"kind": "crash"}));
    ask(&mut s, "set_register", json!({"name": "cs", "value": 0x800}));
    let r = until(&mut s);
    assert!(r["text"].as_str().unwrap().contains("where there’s no memory"), "{r}");
}

#[test]
fn stepping() {
    let mut s = session("Hello.asm");
    ask(&mut s, "add_breakpoint", json!({"address": "main.again"}));
    until(&mut s);
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    let source = std::fs::read_to_string(program("Hello.asm")).unwrap();
    let call = source.lines().position(|l| l.contains("call DrawSwan")).unwrap() as u64 + 1;
    let mut step = |k: &str| {
        ask(&mut s, "step", json!({"kind": k}));
        until(&mut s);
        let v = ask(&mut s, "status", Value::Null);
        let pc = v["pc"].as_u64().unwrap();
        (v["place"].as_str().unwrap_or("").to_string(), ask(&mut s, "source_line", json!({"address": pc}))["line"].as_u64().unwrap_or(0), s.console.cpu.r[4])
    };
    // Over a call, and into and out of one.
    let mut at = step("over");
    let sp = at.2;
    while at.1 != call {
        at = step("line_over");
        assert_eq!(at.2, sp);
    }
    let (p, ..) = step("into");
    assert_eq!(p, "DrawSwan");
    let (p, l, s2) = step("out");
    assert!(p.starts_with("main.again+") && l == call + 1 && s2 == sp, "{p} {l}");
    ask(&mut s, "step", json!({"kind": "scanline", "line": 30}));
    until(&mut s);
    assert_eq!(s.console.board.display.line, 30);
    let f = s.console.board.display.frame_number;
    ask(&mut s, "step", json!({"kind": "frame"}));
    until(&mut s);
    assert_eq!(s.console.board.display.frame_number, f + 1);
    ask(&mut s, "step", json!({"kind": "to", "address": "Swim"}));
    until(&mut s);
    assert_eq!(s.symbols.describe(s.console.pc()).unwrap(), "Swim");
}

#[test]
fn looking_and_changing() {
    let mut s = session("Hello.asm");
    frames(&mut s, 60);
    let v = ask(&mut s, "disassemble", json!({"address": "Swim", "count": 4, "before": 2}));
    let v = v.as_array().unwrap();
    assert!(v.len() == 4 && v[2]["symbol"] == "Swim" && v[1]["text"] == "iret", "{v:?}");
    for n in ["registers", "hardware", "sprites", "status", "cartridge", "trace", "profile", "picture_log", "memories", "breakpoints", "timeline", "serial", "owner"] {
        ask(&mut s, n, Value::Null);
    }
    let h = ask(&mut s, "hardware", Value::Null);
    assert_eq!((h["timers"].as_array().unwrap().len(), h["sound"]["voices"].as_array().unwrap().len(), h["picture"]["lines"].as_u64()), (2, 5, Some(159)));
    let list = ask(&mut s, "sprites", Value::Null);
    assert!(list.as_array().unwrap().iter().filter(|x| x["visible"] == true).count() == 11 * 4 + 12, "{list}");
    ask(&mut s, "options", json!({"logPicture": true, "mutedVoices": 0x1F}));
    frames(&mut s, 60);
    s.console.board.sound.output.clear();
    frames(&mut s, 5);
    assert!(s.console.board.sound.output.iter().all(|v| v.abs() < 8), "it's silent");
    // The water's moved from side to side as each line of it starts.
    let l = ask(&mut s, "picture_log", Value::Null);
    let l: Vec<i64> = l["changes"].as_array().unwrap().iter().filter(|c| c["name"] == "SCR1_SCRL_X").filter_map(|c| c["y"].as_i64()).collect();
    assert!(l.len() > 15 && l.iter().all(|y| *y >= 90), "{l:?}");
    // All of its memories.
    for (space, at) in [("ports", 0x1Cu32), ("ram", 0x3000), ("cpu", 0x3100), ("rom", 0x800), ("own", 0x10), ("bootrom", 0x20)] {
        ask(&mut s, "poke", json!({"space": space, "address": at, "hex": "4601"}));
        assert_eq!(ask(&mut s, "peek", json!({"space": space, "address": at, "length": 2}))["hex"].as_str().unwrap(), "4601", "{space}");
    }
    assert!(s.command("poke", &json!({"space": "own", "address": 2047, "hex": "1234"})).is_err());
    assert!(s.command("poke", &json!({"space": "sram", "address": 0, "hex": "1234"})).is_err());
    let f = ask(&mut s, "search", json!({"hex": "4601"}));
    assert!(!f["addresses"].as_array().unwrap().is_empty());
    // A patch, and registers.
    ask(&mut s, "assemble", json!({"address": "3000h", "source": " mov al, 12h\nagain: jmp again", "write": true}));
    assert_eq!(value(&mut s, "w[3000h]"), 0x12B0);
    ask(&mut s, "set_register", json!({"name": "ch", "value": 0x42}));
    assert_eq!(s.console.cpu.r[1] >> 8, 0x42);
    // Profiling and tracing.
    ask(&mut s, "profile", json!({"on": true}));
    ask(&mut s, "trace", json!({"on": true}));
    frames(&mut s, 5);
    assert!(ask(&mut s, "profile", json!({"on": false}))["functions"].as_array().unwrap().iter().any(|f| f["name"].as_str().unwrap().starts_with("Line")));
    assert_eq!(ask(&mut s, "trace", json!({"on": false, "count": 10}))["lines"].as_array().unwrap().len(), 10);
    for what in ["screen", "tiles", "map", "palette", "sprites", "sprite"] {
        let p = swan_core::inspect::picture(&s.console, what, &Value::Null).unwrap();
        assert!(p.0 > 0 && p.2.len() == p.0 * p.1, "{what}");
    }
    assert!(s.command("nonsense", &Value::Null).is_err());
    assert_eq!(ask(&mut s, "owner", json!({"name": "Bo"}))["name"], "BO");
    // Something that can be run elsewhere.
    let d = std::env::temp_dir().join(format!("macswan-build-{}.ws", std::process::id()));
    lone_command("build", &json!({"path": program("Cygnets.asm"), "to": d})).unwrap();
    let v = lone_command("look", &json!({"path": d})).unwrap();
    std::fs::remove_file(&d).unwrap();
    assert_eq!((v["size"].as_u64(), v["turn"].as_str(), v["checksumOK"].as_bool(), v["ram"].as_u64()), (Some(65536), Some("left"), Some(true), Some(128)));
}

/// What's disassembled assembles to the same again.
#[test]
fn there_and_back() {
    for n in ["Hello.asm", "Moths.asm", "Cygnets.asm"] {
        let mut s = session(n);
        ask(&mut s, "clear_symbols", Value::Null);
        let p = asm::assemble_file(&PathBuf::from(program(n)), &Nothing).unwrap();
        frames(&mut s, 2);
        let nameless = |_: u32| None;
        let mut done = 0;
        for l in p.lines.iter().filter(|l| !l.bytes.is_empty() && !l.source.trim_start().starts_with(['d', '%']) && !l.source.contains("times") && l.bytes.len() <= 8) {
            // The last eleven bytes are what the cartridge says about itself, not code; and they end with a sum that could look like anything.
            if l.address >= 0xFFFF5 { continue }
            let c = &s.console;
            let i = swan_core::disasm::disassemble(l.address, &swan_core::disasm::Around { cpu: &c.cpu, read: &|a| c.board.peek8(a), label: &nameless });
            if i.bytes != l.bytes || i.target.is_some() || i.text.contains("+0") {
                // (Where a jump goes is only right where it is.)
                if i.target.is_some() || l.bytes.len() > i.bytes.len() { continue }
            }
            let again = asm::assemble(&i.text, l.address, &Nothing).unwrap_or_else(|e| panic!("{}: {e}", i.text));
            let bytes: Vec<u8> = again.lines.iter().flat_map(|l| l.bytes.clone()).collect();
            // (There's more than one way to write some of them; but they'd be read the same.)
            let c2 = |a: u32| bytes.get((a - l.address) as usize).copied().unwrap_or(0x90);
            let j = swan_core::disasm::disassemble(l.address, &swan_core::disasm::Around { cpu: &c.cpu, read: &c2, label: &nameless });
            assert_eq!(j.text, i.text, "{:02X?} {:02X?}", i.bytes, bytes);
            done += 1;
        }
        assert!(done > 100, "{n}: {done}");
    }
}

// MARK: The programs, played

/// Someone who's good at it: stands by the light, and blows at whatever's nearest to it.
fn guard(s: &mut Session, n: u32) {
    let at = |s: &Session, n: &str| s.symbols.address(n).unwrap() as usize;
    let (swarm, kx, ky) = (at(s, "Swarm"), at(s, "KeeperX") + 1, at(s, "KeeperY") + 1);
    for _ in 0..n {
        let r = |a: usize| s.console.board.ram[a] as i32;
        let (x, y) = (r(kx), r(ky));
        let nearest = (0..14).map(|i| swarm + i * 12).filter(|m| r(m + 8) == 1).map(|m| (r(m + 1), r(m + 3))).min_by_key(|(mx, my)| (mx - 104).pow(2) + (my - 58).pow(2));
        let mut held = 0;
        if let Some((mx, my)) = nearest {
            // In line with it one way or the other, whichever's nearer.
            let (dx, dy) = (mx - x, my - y);
            if dx.abs() < dy.abs() {
                held |= if dx > 4 { 2 } else if dx < -4 { 8 } else { 0 };
                if dy.abs() > 64 { held |= if dy > 0 { 4 } else { 1 } }
                if dx.abs() < 9 && dy.abs() < 80 { held |= if dy > 0 { 0x40 } else { 0x10 } }
            } else {
                held |= if dy > 4 { 4 } else if dy < -4 { 1 } else { 0 };
                if dx.abs() > 64 { held |= if dx > 0 { 2 } else { 8 } }
                if dy.abs() < 9 && dx.abs() < 80 { held |= if dx > 0 { 0x20 } else { 0x80 } }
            }
        }
        s.input(held);
        frames(s, 1);
    }
}
fn figures(s: &mut Session, n: &str) -> u64 {
    value(s, &format!("b[{n}] + b[{n}+1] * 10 + b[{n}+2] * 100 + b[{n}+3] * 1000"))
}

#[test]
fn moths_can_be_played_and_keeps_its_best() {
    let mut s = session("Moths.asm");
    frames(&mut s, 60);
    assert_eq!(figures(&mut s, "Best"), 0, "nothing's been kept yet");
    s.input(A);
    frames(&mut s, 5);
    guard(&mut s, 3000);
    let good = figures(&mut s, "Caught");
    assert!(good >= 12 && value(&mut s, "b[Light]") > 0, "{good}");
    // Then nobody's guarding it.
    s.input(0);
    for _ in 0..6000 {
        if value(&mut s, "b[Light]") == 0 { break }
        frames(&mut s, 1);
    }
    frames(&mut s, 30);
    let last = figures(&mut s, "Best");
    assert!(last >= good, "{last}");
    let saved = s.console.board.saved();
    assert_eq!((saved.len(), &saved[..2]), (32768, &b"Mo"[..]));
    // Turning it off doesn't lose it, and another console can have it.
    ask(&mut s, "power_cycle", Value::Null);
    frames(&mut s, 60);
    assert_eq!(figures(&mut s, "Best"), last);
    let mut t = session("Moths.asm");
    assert!(t.load_ram(&saved));
    frames(&mut t, 60);
    assert_eq!(figures(&mut t, "Best"), last);
    ask(&mut t, "clear_ram", Value::Null);
    frames(&mut t, 60);
    assert_eq!(figures(&mut t, "Best"), 0);
}

/// Someone else: keeps to the middle of the river, goes round rocks, and hops over any that it can't.
#[test]
fn cygnets_can_be_played() {
    let mut s = session("Cygnets.asm");
    assert_eq!(s.console.board.turn, Turn::Left);
    frames(&mut s, 30);
    s.input(A);
    frames(&mut s, 5);
    let at = |s: &Session, n: &str| s.symbols.address(n).unwrap() as usize;
    let (x, along, back) = (at(&s, "SwanX") + 1, at(&s, "Along"), 0x1800);
    let mut most = 0;
    for f in 0..2200 {
        let r = |a: usize| s.console.board.ram[a] as usize;
        let now = r(x) as i32;
        let start = r(along) | r(along + 1) << 8;
        // Which ways across are clear of everything for a bit ahead.
        let clear = |to: i32, far: usize| (0..far).all(|d| ((to - 3) / 8..=(to + 18) / 8).all(|row| {
            let col = (start + 58 + d * 8) / 8 % 32;
            let t = (r(back + row as usize * 64 + col * 2) | r(back + row as usize * 64 + col * 2 + 1) << 8) & 511;
            !(100..118).contains(&t)
        }));
        let best = (4..124).step_by(4).filter(|to| clear(*to, 8)).min_by_key(|to| (to - now).abs());
        let mut held = 4;
        if let Some(to) = best { held |= if to - now > 1 { 2 } else if to - now < -1 { 8 } else { 0 } }
        if !clear(now, 3) && f % 2 == 0 { held |= A }
        s.input(held);
        frames(&mut s, 1);
        most = most.max(value(&mut s, "b[Count]"));
        if value(&mut s, "b[Playing]") == 0 { break }
    }
    let score = figures(&mut s, "Points");
    assert!(score >= 20, "{score}, with {most} following");
    let v = ask(&mut s, "status", Value::Null);
    assert_eq!((v["width"].as_u64(), v["height"].as_u64(), v["turn"].as_str(), v["console"].as_str()), (Some(144), Some(224), Some("left"), Some("wonderswan")));
    // It keeps its best in the other sort of memory.
    s.input(0);
    for _ in 0..6000 {
        if value(&mut s, "b[Playing]") == 0 { break }
        frames(&mut s, 1);
    }
    frames(&mut s, 60);
    let best = figures(&mut s, "Best");
    assert!(best >= score);
    assert_eq!((s.console.board.saved().len(), &s.console.board.saved()[..2]), (128, &b"Cy"[..]));
    ask(&mut s, "power_cycle", Value::Null);
    frames(&mut s, 30);
    assert_eq!(figures(&mut s, "Best"), best);
}

// MARK: Which way up, and starting

#[test]
fn turned_pictures() {
    let first = |turn| {
        let mut s = Session::new(&json!({"path": program("Hello.asm"), "turn": turn})).unwrap();
        frames(&mut s, 30);
        let px = s.console.board.display.pixels.clone();
        let (w, h, p) = s.picture();
        let p = p.to_vec();
        let find = |x: usize, y: usize| px[y * 224 + x];
        match turn {
            "none" => assert!((w, h) == (224, 144) && p[5 * 224 + 60] == find(60, 5)),
            "over" => assert!((w, h) == (224, 144) && p[5 * 224 + 60] == find(163, 138)),
            "right" => assert!((w, h) == (144, 224) && p[60 * 144 + 5] == find(60, 138)),
            _ => assert!((w, h) == (144, 224) && p[60 * 144 + 5] == find(163, 5)),
        }
    };
    ["none", "over", "right", "left"].into_iter().for_each(first);
    assert!(Session::new(&json!({"path": program("Hello.asm"), "turn": "sideways"})).is_err());
}

#[test]
fn with_someones_own_boot_rom() {
    // One of ours, changed so it isn't: it's only used by the sort of console it came from.
    let d = std::env::temp_dir().join(format!("macswan-boot-{}.rom", std::process::id()));
    lone_command("save_system", &json!({"path": d, "colour": true})).unwrap();
    let mut b = std::fs::read(&d).unwrap();
    assert_eq!(b.len(), 8192);
    b[0x1F00] ^= 0x55;
    std::fs::write(&d, &b).unwrap();
    assert!(lone_command("system", &json!({"path": d})).unwrap()["valid"] == true);
    let mut s = Session::new(&json!({"path": program("Hello.asm"), "boot": [d]})).unwrap();
    frames(&mut s, 30);
    let v = ask(&mut s, "status", Value::Null);
    assert!(v["boot"]["ours"] == false && v["place"].as_str().is_some_and(|p| p.starts_with("NextFrame")), "{v}");
    let mut s = Session::new(&json!({"path": program("Cygnets.asm"), "boot": d})).unwrap();
    assert!(ask(&mut s, "status", Value::Null)["boot"]["ours"] == true);
    std::fs::write(&d, b"not one").unwrap();
    assert!(lone_command("system", &json!({"path": d})).unwrap()["valid"] == false);
    std::fs::remove_file(&d).unwrap();
}

/// Whatever's opened, however odd, it's either turned down or run.
#[test]
fn nonsense_does_no_harm() {
    let mut seed = 99u64;
    let mut chance = |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    for i in 0..60 {
        let mut b: Vec<u8> = (0..[8192, 16384, 24576, 1 << 17, 5000, 0x60000][i % 6]).map(|_| chance(256) as u8).collect();
        let n = b.len();
        if i % 2 == 0 {
            b[n - 16..n - 11].copy_from_slice(&[0xEA, 0, 0, 0, 0xF0]);
        }
        if let Ok(cart) = Cart::new(&b) {
            let model = [Model::First, Model::Color, Model::Crystal, Model::Challenge][i / 2 % 4];
            let mut c = Console::new(Arc::new(cart), Setup { model, ..Setup::default() });
            for _ in 0..5 {
                c.run(c.board.now + 1_000_000);
            }
            c.compose();
        }
    }
}
