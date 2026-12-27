//! Names for addresses: programs' own, symbol files', the hardware's, and where source lines are.

use crate::names;
use std::collections::{BTreeMap, HashMap};
use std::path::Path;

#[derive(Default)]
pub struct Symbols {
    /// The last named wins.
    by_address: BTreeMap<u32, String>,
    by_name: HashMap<String, u32>,
    pub files: Vec<String>,
    /// Address, file and line, in order. Line 0 ends some code.
    lines: Vec<(u32, u32, u32)>,
}

impl Symbols {
    pub fn len(&self) -> usize {
        self.by_name.len()
    }
    pub fn is_empty(&self) -> bool {
        self.by_name.is_empty()
    }
    pub fn clear(&mut self) {
        *self = Symbols::default();
    }
    pub fn add(&mut self, name: &str, address: u32) {
        self.by_name.insert(name.to_lowercase(), address);
        self.by_address.insert(address, name.into());
    }
    pub fn address(&self, name: &str) -> Option<u32> {
        // (Programs have a port's name for its number: what's wanted is where the debugger has it.)
        names::address(name).or_else(|| self.by_name.get(&name.to_lowercase()).copied())
    }
    pub fn exact(&self, a: u32) -> Option<&str> {
        self.by_address.get(&a).map(|s| s.as_str())
    }
    /// A name of its own, or the hardware's.
    pub fn label(&self, a: u32) -> Option<String> {
        self.exact(a).map(String::from).or_else(|| names::hardware(a))
    }
    /// The symbol an address is in, where that is, and how far in.
    pub fn at(&self, a: u32) -> Option<(&str, u32, u32)> {
        let (from, n) = self.by_address.range(..=a).next_back()?;
        // (Nothing goes on for long in memory. And ports are never part of something else.)
        let most = if a < 0x1_0000 { 0x200 } else { 0x1000 };
        (a < crate::board::PORTS && a - from < most).then_some((n.as_str(), *from, a - from))
    }
    /// "main", "main+14h".
    pub fn describe(&self, a: u32) -> Option<String> {
        names::hardware(a).or_else(|| self.at(a).map(|(s, _, off)| if off == 0 { s.into() } else { format!("{s}+{off:X}h") }))
    }
    pub fn name(&self, a: u32) -> String {
        self.describe(a).unwrap_or_else(|| crate::inspect::written(a))
    }

    pub fn search(&self, text: &str, max: usize) -> Vec<(String, u32)> {
        let t = text.to_lowercase();
        let mut v: Vec<(String, u32)> = self.by_address.iter().map(|(a, n)| (n.clone(), *a)).chain(names::all()).filter(|s| s.0.to_lowercase().contains(&t)).collect();
        v.sort_by_key(|s| (s.0.to_lowercase() != t, !s.0.to_lowercase().starts_with(&t), s.1));
        v.truncate(max);
        v
    }

    pub fn line(&self, a: u32) -> Option<(&str, u32)> {
        let i = self.lines.partition_point(|l| l.0 <= a);
        let l = self.lines[..i].last()?;
        (l.2 != 0).then(|| (self.files[l.1 as usize].as_str(), l.2))
    }
    /// The first address of a line, or the next with any code.
    pub fn line_address(&self, file: &str, line: u32) -> Option<(u32, u32)> {
        let tail = |p: &str| p.rsplit(['/', '\\']).next().unwrap_or(p).to_lowercase();
        let exact: Vec<u32> = (0..self.files.len() as u32).filter(|&i| self.files[i as usize] == file).collect();
        let files = if exact.is_empty() { (0..self.files.len() as u32).filter(|&i| tail(&self.files[i as usize]) == tail(file)).collect() } else { exact };
        self.lines.iter().filter(|l| files.contains(&l.1) && l.2 >= line && l.2 < line + 20).min_by_key(|l| (l.2, l.0)).map(|l| (l.0, l.2))
    }

    /// Lines of source: where each is, how long, its file, and its number.
    fn take_lines(&mut self, mut v: Vec<(u32, u32, u32, u32)>) {
        v.sort();
        let mut end = None;
        for (at, length, file, line) in v {
            if let Some(e) = end.filter(|e| *e < at) {
                self.lines.push((e, 0, 0));
            }
            self.lines.push((at, file, line));
            end = Some(at + length);
        }
        if let Some(e) = end {
            self.lines.push((e, 0, 0));
        }
        self.lines.sort_by_key(|l| (l.0, l.2 != 0));
    }

    /// Takes in what's known of a program that's been assembled here.
    pub fn take(&mut self, p: &crate::asm::Program) {
        // (A constant has a value but isn't the name of a place. If they're called the same but for capitals, it's the place that's wanted.)
        p.labels.iter().filter(|l| !l.2).for_each(|(n, a, _)| { self.by_name.insert(n.to_lowercase(), *a); });
        p.labels.iter().filter(|l| l.2).for_each(|(n, a, _)| self.add(n, *a));
        let base = self.files.len() as u32;
        self.files.extend(p.files.iter().cloned());
        self.take_lines(p.lines.iter().filter(|l| l.line > 0 && !l.bytes.is_empty()).map(|l| (l.address, l.bytes.len() as u32, base + l.file as u32, l.line)).collect());
    }

    /// Reads a symbol file: an ELF, with its lines too if it has them; or a name and an address to a line, however it's put.
    /// Says how many names and lines there were.
    pub fn load(&mut self, path: &Path) -> Result<(usize, usize), String> {
        let b = std::fs::read(path).map_err(|e| e.to_string())?;
        let before = (self.len(), self.lines.len());
        if b.starts_with(b"\x7FELF") { self.elf(&b)? } else { self.plain(&String::from_utf8_lossy(&b)) }
        if (self.len(), self.lines.len()) == before && before.0 == 0 {
            return Err("There are no symbols in it.".into());
        }
        Ok((self.len() - before.0, self.lines.len() - before.1))
    }

    fn plain(&mut self, t: &str) {
        for (n, a) in t.lines().filter_map(|l| parse(l.split(';').next().unwrap().trim())) {
            self.add(&n, a);
        }
    }

    fn elf(&mut self, b: &[u8]) -> Result<(), String> {
        let e = crate::elf::parse(b)?;
        for n in e.names {
            if n.place { self.add(&n.name, n.address) } else { self.by_name.insert(n.name.to_lowercase(), n.address); }
        }
        let base = self.files.len() as u32;
        self.files.extend(e.files);
        self.lines.extend(e.lines.iter().map(|l| (l.0, if l.2 == 0 { 0 } else { base + l.1 }, l.2)));
        self.lines.sort_by_key(|l| (l.0, l.2 != 0));
        Ok(())
    }
}

/// A line with a name and an address, whichever way round.
fn parse(l: &str) -> Option<(String, u32)> {
    let w: Vec<&str> = l.split([' ', '\t', '=', ',']).filter(|w| !w.is_empty()).collect();
    let hex = |h: &str| if h.is_empty() || h.len() > 8 { None } else { u32::from_str_radix(h, 16).ok() };
    let named = |w: &str| {
        let n = w.trim_end_matches(':');
        (n.starts_with(|c: char| c.is_ascii_alphabetic() || "_@.!?".contains(c)) && n.len() > 1 && !n.eq_ignore_ascii_case("equ")).then(|| n.to_string())
    };
    let inside = |a: &u32| *a <= 0xF_FFFF;
    // "F000:0123", "$F0123", "0xF0123", "0F0123h"
    let marked = |w: &str| match w.split_once(':') {
        Some((s, o)) if s.len() == 4 && o.len() == 4 => Some(((hex(s)? << 4) + hex(o)?) & 0xF_FFFF),
        _ => hex(w.strip_prefix('$').or(w.strip_prefix("0x")).or(w.strip_suffix(['h', 'H']).filter(|w| w.starts_with(|c: char| c.is_ascii_digit())))?.trim_end_matches(':')).filter(inside),
    };
    let bare = |w: &str| if (4..=8).contains(&w.len()) { hex(w).filter(inside) } else { None };
    let i = w.iter().position(|w| marked(w).is_some()).or_else(|| w.iter().position(|w| bare(w).is_some() && w.starts_with(|c: char| c.is_ascii_digit()))).or_else(|| w.iter().rposition(|w| bare(w).is_some()))?;
    let a = marked(w[i]).or_else(|| bare(w[i]))?;
    let n = w.iter().enumerate().filter(|(k, _)| *k != i).find_map(|(_, w)| named(w))?;
    Some((n, a))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lines_of_symbols() {
        for (l, n, a) in [("$F0400 main", "main", 0xF0400), ("main = 0xFC080", "main", 0xFC080), ("F000:0410 player_x", "player_x", 0xF0410), ("0001E010 loop", "loop", 0x1E010), ("Reset FE0FF", "Reset", 0xFE0FF), ("score EQU 0120h", "score", 0x120)] {
            assert_eq!(parse(l), Some((n.into(), a)), "{l}");
        }
        assert_eq!(parse("nothing here"), None);
        let mut s = Symbols::default();
        s.plain("F0100 start\n; a comment\n00200 lives\n");
        assert_eq!((s.describe(0xF0112).as_deref(), s.address("LIVES"), s.describe(0x1000B5).as_deref(), s.name(0x400)), (Some("start+12h"), Some(0x200), Some("KEYPAD"), "0x00400".into()));
    }
}
