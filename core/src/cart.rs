//! What there is to run: cartridges, in whatever files of them come wrapped
//! in, and what the last sixteen bytes of each say about it.

use std::io::Read;
use std::path::Path;

/// Which way up the console's held, by how its picture has to be turned to be the right way up.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Turn {
    #[default]
    None,
    /// Clockwise.
    Right,
    Left,
    Over,
}
pub const TURNS: [(&str, Turn); 4] = [("none", Turn::None), ("right", Turn::Right), ("left", Turn::Left), ("over", Turn::Over)];
impl Turn {
    pub fn name(self) -> &'static str {
        TURNS.iter().find(|t| t.1 == self).unwrap().0
    }
    pub fn upright(self) -> bool {
        matches!(self, Turn::Left | Turn::Right)
    }
}

/// The chip on the cartridge that says which part of it shows where.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Mapper {
    /// Bandai's 2001, which can have an EEPROM.
    Luxsor,
    /// Bandai's 2003, which can have a clock, and more ROM.
    Luxsor2,
    /// The one in some of the Pocket Challenge's, with a timer and something that turns nibbles into sound.
    Karnak,
}

/// What a cartridge keeps saved games in.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Save {
    None,
    Sram(usize),
    Eeprom(usize),
}
impl Save {
    fn from_header(v: u8) -> Save {
        match v {
            1 | 2 => Save::Sram(32 << 10),
            3 => Save::Sram(128 << 10),
            4 => Save::Sram(256 << 10),
            5 => Save::Sram(512 << 10),
            0x10 => Save::Eeprom(128),
            0x20 => Save::Eeprom(2048),
            0x50 => Save::Eeprom(1024),
            _ => Save::None,
        }
    }
    pub fn size(self) -> usize {
        match self { Save::None => 0, Save::Sram(n) | Save::Eeprom(n) => n }
    }
    pub fn name(self) -> String {
        match self {
            Save::None => String::new(),
            Save::Sram(n) => format!("{} KB of SRAM", n >> 10),
            Save::Eeprom(n) if n < 1024 => format!("{n}-byte EEPROM"),
            Save::Eeprom(n) => format!("{} KB EEPROM", n >> 10),
        }
    }
}

const BIGGEST: usize = 64 << 20;
/// How big one of the pieces it's divided into is, and so the least there can be of one.
pub const BANK: usize = 0x1_0000;
pub const HEADER: usize = 16;

/// Who made it, by the number in its header, for those that have been seen: from WSdev's list.
const MAKERS: [(u8, &str); 44] = [
    (0x01, "Bandai"), (0x02, "Taito"), (0x03, "Tomy"), (0x04, "Koei"), (0x05, "Data East"), (0x06, "Asmik Ace"), (0x07, "Media Entertainment"), (0x08, "Nichibutsu"), (0x0A, "Coconuts Japan"), (0x0B, "Sammy"),
    (0x0C, "Sunsoft"), (0x0D, "Mebius"), (0x0E, "Banpresto"), (0x10, "Jaleco"), (0x11, "Imagineer"), (0x12, "Konami"), (0x16, "Kobunsha"), (0x17, "Bottom Up"), (0x18, "Kaga Tech"), (0x19, "Sunrise"),
    (0x1A, "Cyber Front"), (0x1B, "Megahouse"), (0x1D, "Interbec"), (0x1E, "Nihon Application"), (0x1F, "Bandai Visual"), (0x20, "Athena"), (0x21, "KID"), (0x22, "HAL Corporation"), (0x23, "Yuki Enterprise"), (0x24, "Omega Micott"),
    (0x25, "Layup"), (0x26, "Kadokawa Shoten"), (0x27, "Shall Luck"), (0x28, "Squaresoft"), (0x2B, "Tom Create"), (0x2D, "Namco"), (0x2E, "Soeishinsha"), (0x2F, "Hearty Robin"), (0x31, "Vanguard"), (0x32, "Megatron"),
    (0x33, "Wiz"), (0x35, "Tanita"), (0x36, "Capcom"), (0x2A, "SCC"),
];

#[derive(Clone)]
pub struct Cart {
    /// As much as a power of two holds, with whatever it's short of at the start.
    pub rom: Vec<u8>,
    /// How much there was in the file.
    pub size: usize,
    pub title: String,
    /// What its header says.
    pub maker: &'static str,
    pub color: bool,
    pub turn: Turn,
    pub mapper: Mapper,
    pub save: Save,
    pub version: u8,
    pub number: u8,
    /// The checksum in it, and what it ought to be.
    pub checksum: (u16, u16),
    /// For a Pocket Challenge V2, which starts differently.
    pub challenge: bool,
    pub crc: u32,
    pub id: u32,
}

pub fn crc(b: &[u8]) -> u32 {
    let mut c = flate2::Crc::new();
    c.update(b);
    c.sum()
}
fn name(p: &Path) -> String {
    p.file_name().unwrap_or_default().to_string_lossy().into()
}

impl Cart {
    pub fn open(path: &Path) -> Result<Cart, String> {
        let b = std::fs::read(path).map_err(|e| format!("“{}” can’t be read: {e}.", name(path)))?;
        Cart::named(&b, &name(path))
    }
    /// From a file's bytes, and what it's called: which says what it's for, if it isn't in a ZIP that has a better name.
    pub fn named(b: &[u8], file: &str) -> Result<Cart, String> {
        let (b, inner) = unwrap(b)?;
        let inner = if inner.is_empty() { file } else { &inner };
        let mut c = Cart::new(&b)?;
        c.challenge = ends(inner, &[".pc2", ".pcv2"]);
        if c.challenge && c.mapper == Mapper::Luxsor {
            c.mapper = Mapper::Karnak;
        }
        c.title = title(file.rsplit('/').next().unwrap_or(file));
        Ok(c)
    }

    /// Nothing at all.
    pub fn empty() -> Cart {
        let mut rom = vec![0xFF; BANK];
        // (JMP to itself, for a processor that's got to be somewhere.)
        rom[0xFFF0..0xFFF2].copy_from_slice(&[0xEB, 0xFE]);
        Cart { rom, size: 0, title: String::new(), maker: "", color: false, turn: Turn::None, mapper: Mapper::Luxsor, save: Save::None, version: 0, number: 0, checksum: (0, 0), challenge: false, crc: 0, id: 0 }
    }

    /// From a file's bytes: a cartridge, or a ZIP or gzip with one in.
    pub fn new(b: &[u8]) -> Result<Cart, String> {
        let (b, _) = unwrap(b)?;
        if b.starts_with(b"#!ws") {
            return Err("It’s for a WonderWitch, which needs that cartridge’s own system to run it. There isn’t one here.".into());
        }
        if b.len() > BIGGEST {
            return Err("It’s too big to be a WonderSwan cartridge.".into());
        }
        // (A jump to where it starts is how every one begins; but it's at the end.)
        let h = b.len().checked_sub(HEADER).map(|n| &b[n..]).filter(|h| h[0] == 0xEA && b.len() >= 1024 && b.len() % 1024 == 0);
        let Some(h) = h else {
            return Err("It doesn’t look like anything for a WonderSwan: there’s no header at the end of it.".into());
        };
        let whole = b.len().next_power_of_two().max(BANK);
        let mut rom = vec![0xFF; whole - b.len()];
        rom.extend_from_slice(&b);
        let sum = b[..b.len() - 2].iter().fold(0u16, |s, v| s.wrapping_add(*v as u16));
        let id = crc(&b);
        Ok(Cart {
            rom, size: b.len(), title: String::new(), maker: MAKERS.iter().find(|m| m.0 == h[6]).map_or("", |m| m.1), color: h[7] & 1 != 0,
            turn: if h[12] & 1 != 0 { Turn::Left } else { Turn::None }, mapper: if h[13] == 1 { Mapper::Luxsor2 } else { Mapper::Luxsor }, save: Save::from_header(h[11]), version: h[9], number: h[8],
            checksum: (u16::from_le_bytes([h[14], h[15]]), sum), challenge: false, crc: id, id,
        })
    }

    pub fn header(&self) -> &[u8] {
        &self.rom[self.rom.len() - HEADER..]
    }
    /// How a console that starts it sets up the bus: whether it's sixteen bits wide, and whether it's slow.
    pub fn bus(&self) -> (bool, bool) {
        let f = self.header()[12];
        (f & 4 != 0, f & 8 != 0)
    }
    /// There's a clock: the header doesn't say, but it's what that mapper's for.
    pub fn clock(&self) -> bool {
        self.mapper == Mapper::Luxsor2
    }
    pub fn kind(&self) -> &'static str {
        match (self.size, self.challenge, self.color) { (0, ..) => "Nothing", (_, true, _) => "Pocket Challenge V2 cartridge", (.., true) => "WonderSwan Color cartridge", _ => "WonderSwan cartridge" }
    }
    pub fn mapper_name(&self) -> &'static str {
        match self.mapper { Mapper::Luxsor => "Bandai 2001", Mapper::Luxsor2 => "Bandai 2003", Mapper::Karnak => "KARNAK" }
    }
}

/// A boot ROM: what the console does before a cartridge gets a look in.
#[derive(Clone)]
pub struct Boot {
    pub rom: Vec<u8>,
    pub name: String,
    pub crc: u32,
    /// It's the one that comes with MacSwan.
    pub ours: bool,
}
impl Boot {
    pub const MONO: usize = 0x1000;
    pub const COLOR: usize = 0x2000;
    pub fn ours(color: bool) -> Boot {
        let rom = crate::boot::rom(color).to_vec();
        Boot { crc: crc(&rom), rom, name: "MacSwan’s own".into(), ours: true }
    }
    pub fn open(path: &Path) -> Result<Boot, String> {
        let b = std::fs::read(path).map_err(|e| format!("“{}” can’t be read: {e}.", name(path)))?;
        Boot::new(&b).map_err(|_| format!("“{}” isn’t a WonderSwan’s boot ROM: they’re 4 or 8 KB long, and start with a jump at the end.", name(path)))
    }
    pub fn new(b: &[u8]) -> Result<Boot, String> {
        let (b, _) = unwrap(b)?;
        // Where the processor starts is sixteen bytes from the end, and there's only room for a jump.
        if !matches!(b.len(), Boot::MONO | Boot::COLOR) || !matches!(b[b.len() - 16], 0xEA | 0xE9 | 0xEB) {
            return Err("It isn’t a WonderSwan’s boot ROM.".into());
        }
        Ok(Boot { name: if b.len() == Boot::MONO { "WonderSwan" } else { "WonderSwan Color or SwanCrystal" }.into(), crc: crc(&b), rom: b.into_owned(), ours: false })
    }
    pub fn color(&self) -> bool {
        self.rom.len() == Boot::COLOR
    }
}

/// What a file's called, without its extension.
fn title(n: &str) -> String {
    n.rsplit_once('.').map_or(n, |x| x.0).trim().to_string()
}
fn ends(n: &str, with: &[&str]) -> bool {
    let l = n.to_lowercase();
    with.iter().any(|e| l.ends_with(e))
}
/// Whether a file's name is one something for a WonderSwan might have.
pub fn is_rom_name(n: &str) -> bool {
    ends(n, &[".ws", ".wsc", ".pc2", ".pcv2", ".bin", ".rom"])
}

/// What was in a file, and what that was called.
fn unwrap(b: &[u8]) -> Result<(std::borrow::Cow<'_, [u8]>, String), String> {
    if b.starts_with(&[0x1F, 0x8B]) {
        let mut out = vec![];
        flate2::read::GzDecoder::new(b).take(BIGGEST as u64 + 1).read_to_end(&mut out).map_err(|_| "It’s compressed, but damaged.")?;
        return Ok((out.into(), String::new()));
    }
    if b.starts_with(b"PK\x03\x04") {
        return unzip(b).map(|x| (x.0.into(), x.1));
    }
    if b.starts_with(b"7z\xBC\xAF") {
        return Err("It’s a 7-Zip archive: take the ROM out of it first.".into());
    }
    Ok((b.into(), String::new()))
}

/// The ROM in a ZIP: the first file that's called one, or else the biggest.
fn unzip(b: &[u8]) -> Result<(Vec<u8>, String), String> {
    let bad = || "The ZIP’s damaged.".to_string();
    let le = |at: usize, n: usize| b.get(at..at + n).map(|b| b.iter().rev().fold(0usize, |v, b| v << 8 | *b as usize)).ok_or_else(bad);
    let end = (0..=b.len().saturating_sub(22)).rev().take(70_000).find(|i| b[*i..].starts_with(b"PK\x05\x06")).ok_or_else(bad)?;
    let (n, mut at) = (le(end + 10, 2)?, le(end + 16, 4)?);
    let mut best: Option<(bool, usize, usize, usize, usize, String)> = None;
    for _ in 0..n {
        if b.get(at..at + 4) != Some(b"PK\x01\x02") {
            return Err(bad());
        }
        let (method, packed, size, name, local) = (le(at + 10, 2)?, le(at + 20, 4)?, le(at + 24, 4)?, le(at + 28, 2)?, le(at + 42, 4)?);
        let text = String::from_utf8_lossy(b.get(at + 46..at + 46 + name).ok_or_else(bad)?).to_string();
        at += 46 + name + le(at + 30, 2)? + le(at + 32, 2)?;
        let is = is_rom_name(&text);
        if !text.ends_with('/') && best.as_ref().is_none_or(|x| (is, size) > (x.0, x.2)) {
            best = Some((is, packed, size, method, local, text));
        }
    }
    let (_, packed, size, method, local, text) = best.ok_or("There’s nothing in the ZIP.")?;
    let from = local + 30 + le(local + 26, 2)? + le(local + 28, 2)?;
    let d = b.get(from..from + packed).ok_or_else(bad)?;
    match method {
        0 => Ok((d.to_vec(), text)),
        8 => {
            let mut v = vec![];
            flate2::read::DeflateDecoder::new(d).take(size.min(BIGGEST + 1) as u64).read_to_end(&mut v).map_err(|_| bad())?;
            Ok((v, text))
        }
        _ => Err("The ZIP’s compressed in a way that isn’t supported.".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wrappings() {
        let mut rom: Vec<u8> = (0..0x3_0000u32).map(|i| (i >> 9) as u8).collect();
        let n = rom.len();
        rom[n - 16..].copy_from_slice(&[0xEA, 0, 0, 0, 0xF0, 0, 0x2D, 1, 9, 0, 1, 0x10, 5, 1, 0, 0]);
        let c = Cart::named(&rom, "A Game (Japan).wsc").unwrap();
        assert_eq!((c.title.as_str(), c.turn, c.save, c.color, c.mapper, c.maker, c.bus()), ("A Game (Japan)", Turn::Left, Save::Eeprom(128), true, Mapper::Luxsor2, "Namco", (true, false)));
        // What's missing is at the start.
        assert_eq!((c.rom.len(), c.rom[0], c.rom[0x1_0000 + 512], c.size), (0x4_0000, 0xFF, 1, n));
        assert!(Cart::new(b"hello").is_err());
        assert!(Cart::new(&rom[..n - 1024]).is_err());
        use std::io::Write;
        let mut z = flate2::write::GzEncoder::new(vec![], flate2::Compression::fast());
        z.write_all(&rom).unwrap();
        assert_eq!(Cart::new(&z.finish().unwrap()).unwrap().id, c.id);
        assert!(Cart::named(&rom, "x.pc2").unwrap().challenge);
    }
}
