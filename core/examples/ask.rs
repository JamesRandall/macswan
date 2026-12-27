//! Runs something and puts commands to it, one after another, with time between them:
//! `ask FILE SECONDS NAME[=JSON]…` where `run=SECONDS` runs on. BOOT is a boot ROM to use.

use swan_core::{board::HZ, session::Session, Stop};
use serde_json::{json, Value};

fn go(s: &mut Session, t: f64) {
    let end = s.console.board.now + (t * HZ as f64) as u64;
    while s.console.board.now < end && s.run(end - s.console.board.now) != Stop::Debugger {}
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let mut s = Session::new(&json!({"path": a[0], "boot": std::env::var("BOOT").ok()})).unwrap();
    go(&mut s, a[1].parse().unwrap());
    for c in &a[2..] {
        let (n, v) = c.split_once('=').unwrap_or((c, "null"));
        match n {
            "run" => go(&mut s, v.parse().unwrap()),
            _ => println!("{}", s.command(n, &serde_json::from_str::<Value>(v).unwrap()).map_or_else(|e| e, |v| v.to_string())),
        }
    }
}
