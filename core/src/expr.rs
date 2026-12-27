//! Expressions, as in breakpoint conditions, log points and "go to".
//!
//! Numbers (`42`, `0x2A`, `2Ah`, `$2A`, `101b`), registers (`ax`, `ds`, `pc`), symbols, C's
//! operators, and memory: `b[a]` a byte, `w[a]` or `[a]` a word. `F000:0123` and `ds:si` are
//! segments and offsets, as one number; and `$` alone is where the program is.

/// What names and memory mean where an expression's being worked out.
pub trait Scope {
    fn name(&self, n: &str) -> Option<i64>;
    fn read(&self, a: u32, bytes: u32) -> u32;
}

pub fn eval(text: &str, scope: &dyn Scope) -> Result<i64, String> {
    let mut p = Parser { s: text.as_bytes(), at: 0, scope, live: true, depth: 0 };
    let v = p.binary(0)?;
    p.space();
    if p.at < p.s.len() {
        return Err(format!("Didn’t expect “{}”.", String::from_utf8_lossy(&p.s[p.at..])));
    }
    Ok(v)
}

/// Fills in a log point's `{expressions}`. `{a:x}` is hex, `:d` signed decimal, `:c` a character, `:s` the string there.
pub fn format(text: &str, scope: &dyn Scope) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some(i) = rest.find('{') {
        out += &rest[..i];
        let Some(end) = rest[i..].find('}') else { break };
        let inner = &rest[i + 1..i + end];
        let (e, how) = match inner.rsplit_once(':') {
            Some((e, h)) if matches!(h, "x" | "d" | "c" | "s" | "b") => (e, h),
            _ => (inner, ""),
        };
        match eval(e, scope) {
            Ok(v) => out += &match how {
                "d" => (v as i32).to_string(),
                "c" => char::from(v as u8).to_string(),
                "b" => format!("{:b}", v as u32),
                "s" => (0..256).map(|i| scope.read((v as u32).wrapping_add(i), 1) as u8).take_while(|&c| c != 0).map(char::from).collect(),
                "x" => format!("${:X}", v as u32),
                _ if (-255..=255).contains(&(v as i32)) => (v as i32).to_string(),
                _ => format!("${:X}", v as u32),
            },
            Err(_) => out += &format!("{{{inner}?}}"),
        }
        rest = &rest[i + end + 1..];
    }
    out + rest
}

struct Parser<'a> {
    s: &'a [u8],
    at: usize,
    scope: &'a dyn Scope,
    /// Not on the far side of a decided && or ||.
    live: bool,
    depth: u32,
}

const OPS: [(&str, u8); 18] = [
    ("||", 1), ("&&", 2), ("==", 6), ("!=", 6), ("<<", 8), (">>", 8), ("<=", 7), (">=", 7), ("|", 3), ("^", 4), ("&", 5),
    ("<", 7), (">", 7), ("+", 9), ("-", 9), ("*", 10), ("/", 10), ("%", 10),
];

impl Parser<'_> {
    fn space(&mut self) {
        while self.s.get(self.at).is_some_and(|c| c.is_ascii_whitespace()) {
            self.at += 1;
        }
    }
    fn eat(&mut self, c: u8) -> bool {
        self.space();
        let yes = self.s.get(self.at) == Some(&c);
        self.at += yes as usize;
        yes
    }
    fn need(&mut self, c: u8) -> Result<(), String> {
        if self.eat(c) { Ok(()) } else { Err(format!("There’s a “{}” missing.", c as char)) }
    }

    fn binary(&mut self, min: u8) -> Result<i64, String> {
        self.depth += 1;
        if self.depth > 100 {
            return Err("That’s too deeply nested.".into());
        }
        let mut left = self.unary()?;
        // (A segment, and then how far into it.)
        if self.s.get(self.at) == Some(&b':') {
            self.at += 1;
            left = ((left as u32) << 4).wrapping_add(self.unary()? as u32 & 0xFFFF) as i64 & 0xF_FFFF;
        }
        loop {
            let a = left;
            self.space();
            let Some(&(op, p)) = OPS.iter().find(|(o, _)| self.s[self.at..].starts_with(o.as_bytes())) else { break };
            if p <= min {
                break;
            }
            self.at += op.len();
            let was = self.live;
            self.live &= !(op == "&&" && a == 0 || op == "||" && a != 0);
            let b = self.binary(p)?;
            self.live = was;
            let (x, y) = (a as i32, b as i32);
            let (ux, uy) = (a as u32, b as u32);
            left = match op {
                "||" => (a != 0 || b != 0) as i64,
                "&&" => (a != 0 && b != 0) as i64,
                "==" => (ux == uy) as i64,
                "!=" => (ux != uy) as i64,
                // (Registers are unsigned; a negative number written out makes a comparison signed.)
                "<" => (if a < 0 || b < 0 { x < y } else { ux < uy }) as i64,
                ">" => (if a < 0 || b < 0 { x > y } else { ux > uy }) as i64,
                "<=" => (if a < 0 || b < 0 { x <= y } else { ux <= uy }) as i64,
                ">=" => (if a < 0 || b < 0 { x >= y } else { ux >= uy }) as i64,
                "|" => (ux | uy) as i64,
                "^" => (ux ^ uy) as i64,
                "&" => (ux & uy) as i64,
                "<<" => ux.checked_shl(uy).unwrap_or(0) as i64,
                ">>" => ux.checked_shr(uy).unwrap_or(0) as i64,
                "+" => ux.wrapping_add(uy) as i64,
                "-" => ux.wrapping_sub(uy) as i64,
                "*" => ux.wrapping_mul(uy) as i64,
                _ if uy == 0 => {
                    if self.live {
                        return Err("That divides by zero.".into());
                    }
                    0
                }
                "/" => (ux / uy) as i64,
                _ => (ux % uy) as i64,
            };
        }
        self.depth -= 1;
        Ok(left)
    }

    fn unary(&mut self) -> Result<i64, String> {
        self.space();
        self.depth += 1;
        if self.depth > 100 {
            return Err("That’s too deeply nested.".into());
        }
        let v = match self.s.get(self.at) {
            Some(b'-') => {
                self.at += 1;
                -(self.unary()? as i32 as i64)
            }
            Some(b'~') => {
                self.at += 1;
                !(self.unary()? as u32) as i64
            }
            Some(b'!') => {
                self.at += 1;
                (self.unary()? == 0) as i64
            }
            Some(b'(') => {
                self.at += 1;
                let v = self.binary(0)?;
                self.need(b')')?;
                v
            }
            Some(b'[') => self.memory(2)?,
            Some(b'*') => {
                self.at += 1;
                self.scope.name("$").ok_or("“*” means nothing here.")?
            }
            Some(b'#' | b'$' | b'%') => self.prefixed()?,
            // Characters: the first's the lowest.
            Some(&q @ (b'"' | b'\'' | b'`')) => {
                let n = self.s[self.at + 1..].iter().position(|c| *c == q).filter(|n| (1..=4).contains(n)).ok_or("That isn’t a character.")?;
                let v = self.s[self.at + 1..self.at + 1 + n].iter().rev().fold(0, |v, c| v << 8 | *c as i64);
                self.at += n + 2;
                v
            }
            Some(c) if c.is_ascii_alphanumeric() || b"_.@".contains(c) => self.word()?,
            Some(&c) => return Err(format!("Didn’t expect “{}”.", c as char)),
            None => return Err("Something’s missing at the end.".into()),
        };
        self.depth -= 1;
        Ok(v)
    }

    fn memory(&mut self, bytes: u32) -> Result<i64, String> {
        self.need(b'[')?;
        let a = self.binary(0)?;
        self.need(b']')?;
        Ok(self.scope.read(a as u32, bytes) as i64)
    }

    /// $ before hex, and % before binary. (A # is let by.)
    fn prefixed(&mut self) -> Result<i64, String> {
        let c = self.s[self.at];
        self.at += 1;
        if c == b'#' {
            return self.unary();
        }
        if c == b'$' && !self.s.get(self.at).is_some_and(u8::is_ascii_hexdigit) {
            let n = if self.eat(b'$') { "$$" } else { "$" };
            return self.scope.name(n).ok_or(format!("“{n}” means nothing here."));
        }
        let radix = if c == b'%' { 2 } else { 16 };
        let from = self.at;
        while self.s.get(self.at).is_some_and(|c| (*c as char).is_digit(radix)) {
            self.at += 1;
        }
        if self.at == from {
            return Err(format!("There should be a number after the “{}”.", c as char));
        }
        let w = std::str::from_utf8(&self.s[from..self.at]).unwrap();
        u32::from_str_radix(w, radix).map(i64::from).map_err(|_| "That number’s too big.".into())
    }

    fn word(&mut self) -> Result<i64, String> {
        let from = self.at;
        while self.s.get(self.at).is_some_and(|c| c.is_ascii_alphanumeric() || b"_.@?".contains(c)) {
            self.at += 1;
        }
        let w = std::str::from_utf8(&self.s[from..self.at]).map_err(|_| "That isn’t plain text.")?;
        // (Four figures either side of a colon are an address, whatever they look like.)
        let hex = |b: &[u8]| b.len() == 4 && b.iter().all(u8::is_ascii_hexdigit);
        let after = &self.s[self.at..];
        if hex(w.as_bytes()) && after.len() >= 5 && after[0] == b':' && hex(&after[1..5]) && !after.get(5).is_some_and(|c| c.is_ascii_alphanumeric() || *c == b'_') {
            let half = |b: &[u8]| u32::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap();
            let v = (half(w.as_bytes()) << 4) + half(&after[1..5]);
            self.at += 5;
            return Ok((v & 0xF_FFFF) as i64);
        }
        if self.s.get(self.at) == Some(&b'[') {
            match w {
                "b" => return self.memory(1),
                "w" => return self.memory(2),
                _ => {}
            }
        }
        if let Some(v) = number(w) {
            return Ok(v);
        }
        let f = w.to_lowercase();
        if self.s.get(self.at) == Some(&b'(') && matches!(&f[..], "low" | "high") {
            let v = self.unary()?;
            return Ok(if f == "low" { v & 0xFF } else { v >> 8 & 0xFF });
        }
        // (E010 is plainly an address.)
        let bare = || if (4..=8).contains(&w.len()) && !w.starts_with("0x") { u32::from_str_radix(w, 16).ok().map(i64::from) } else { None };
        self.scope.name(w).or_else(bare).ok_or(format!("There’s no register or symbol called “{w}”."))
    }
}

pub fn number(w: &str) -> Option<i64> {
    let hex = |s: &str| if s.is_empty() || s.starts_with('+') { None } else { u32::from_str_radix(s, 16).ok().map(i64::from) };
    if let Some(h) = w.strip_prefix("0x").or(w.strip_prefix("0X")) {
        return hex(h);
    }
    if let Some(b) = w.strip_prefix("0b") {
        return u32::from_str_radix(b, 2).ok().map(i64::from);
    }
    if !w.starts_with(|c: char| c.is_ascii_digit()) {
        return None;
    }
    if let Some(h) = w.strip_suffix(['h', 'H']) {
        return hex(h);
    }
    if let Some(b) = w.strip_suffix(['b', 'B']) {
        return u32::from_str_radix(b, 2).ok().map(i64::from);
    }
    w.parse::<u32>().ok().map(i64::from)
}

/// Somewhere with no names, and nothing in memory.
pub struct Nothing;
impl Scope for Nothing {
    fn name(&self, _: &str) -> Option<i64> {
        None
    }
    fn read(&self, _: u32, _: u32) -> u32 {
        0
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    struct S;
    impl Scope for S {
        fn name(&self, n: &str) -> Option<i64> {
            match n { "d0" => Some(5), "main" => Some(0x8000), "$" => Some(0x4000), "$$" => Some(0x3000), "here" => Some(0x4120), "b" => Some(7), _ => None }
        }
        fn read(&self, a: u32, bytes: u32) -> u32 { a + bytes }
    }
    #[test]
    fn works() {
        for (e, v) in [
            ("1+2*3", 7), ("(1+2)*3", 9), ("d0 == 5 && d0 != 4", 1), ("main + 4", 0x8004), ("[$10]", 0x12), ("w[1+1]", 4), ("b[1]", 2), ("b", 7), ("DFF180", 0xDFF180), ("0FFh", 255), ("101b", 5), ("$+2", 0x4002), ("$-$$", 0x1000), ("F000:0123", 0xF0123), ("here:4", 0x41204), ("0040:0010 + 1", 0x411),
            ("0 && 1/0", 0), ("10 - 2 - 3", 5), ("-1 < 0", 1), ("~0", 0xFFFF_FFFF), ("1 << 4 | 1", 17), ("'A'", 65), ("$FF & $0F", 15), ("#$10", 16), ("$10+*", 0x4010), ("%101", 5), ("7 % 4", 3), ("*+2", 0x4002), ("'AB'", 0x4241), ("2 * 3", 6), ("high(here + 1) + low(here)", 0x61),
        ] {
            assert_eq!(eval(e, &S), Ok(v), "{e}");
        }
        for e in ["", "1+", "(1", "nope", "1/0", "1 2", "[1", "&", "$G"] {
            assert!(eval(e, &S).is_err(), "{e}");
        }
        assert_eq!(format("x={d0} m={main:x} {what}", &S), "x=5 m=$8000 {what?}");
    }
}
