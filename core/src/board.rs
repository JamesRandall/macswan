//! Everything the processor's plugged into: memory, the ports, what's in the
//! cartridge, and how long it all takes. Time's counted in the processor's
//! cycles, a quarter of the crystal's.

use crate::cart::{Boot, Cart, Mapper, Save, Turn};
use crate::console::Model;
use crate::cpu;
use crate::display::{Display, Mode, LINE};
use crate::eeprom::Eeprom;
use crate::pads::Pad;
use crate::rtc::Rtc;
use crate::sound::{Sound, TICK};
use crate::state::{State, Sync};
use std::sync::Arc;

pub const HZ: u64 = 3_072_000;
/// What's read from where there's nothing, on the first console and those pretending to be it.
const OPEN: u8 = 0x90;
/// When in each of the sound's samples one's fetched for it.
const FETCH: u64 = 117;

/// What asks for interrupts, by the bit each has.
pub const SOURCES: [&str; 8] = ["serial send", "key", "cartridge", "serial receive", "line", "vblank timer", "vblank", "hblank timer"];
const SEND: u8 = 1;
const KEY: u8 = 2;
const CART: u8 = 4;
const RECEIVE: u8 = 8;
const MATCH: u8 = 0x10;
const FRAMES: u8 = 0x20;
const VBLANK: u8 = 0x40;
const LINES: u8 = 0x80;

/// A stretch of memory, or of the ports, the debugger's interested in.
pub struct Watch {
    pub id: u32,
    pub from: u32,
    pub length: u32,
    pub read: bool,
    pub write: bool,
}
/// Something that touched it.
pub struct Seen {
    pub id: u32,
    pub address: u32,
    pub was: u8,
    pub value: u8,
    pub write: bool,
}
/// Where the ports are, for the debugger: past the end of memory.
pub const PORTS: u32 = 0x10_0000;

/// What the chip in the cartridge has been told.
#[derive(Clone, Default)]
pub struct Banks {
    /// Which megabyte the top of memory is, and which 64Ks of RAM and ROM show below it.
    pub linear: u8,
    pub ram: u16,
    pub rom: [u16; 2],
    /// Four pins nothing's plugged into, and whether ROM shows where the RAM would.
    pub pins: [u8; 2],
    pub flash: u8,
    // KARNAK's timer, and what makes sound out of nibbles.
    pub timer: u8,
    due: u64,
    asked: bool,
    level: i32,
    step: u8,
    low: bool,
}
crate::sync_fields!(Banks { linear, ram, rom, pins, flash, timer, due, asked, level, step, low });

/// How far each nibble moves it, for each of the sixteen steps it can be on; and how many steps that moves it.
const MOVES: [[i32; 8]; 16] = [
    [0, 0, 1, 2, 3, 5, 7, 10], [0, 1, 2, 3, 4, 6, 8, 13], [0, 1, 2, 4, 5, 7, 10, 15], [0, 1, 3, 4, 6, 9, 13, 19],
    [0, 2, 3, 5, 8, 11, 15, 23], [0, 2, 4, 7, 10, 14, 19, 29], [0, 3, 5, 8, 12, 16, 22, 33], [1, 4, 7, 10, 15, 20, 29, 43],
    [1, 4, 8, 13, 18, 25, 35, 53], [1, 6, 10, 16, 22, 31, 43, 64], [2, 7, 12, 19, 27, 37, 51, 76], [2, 9, 16, 24, 34, 46, 64, 96],
    [3, 11, 19, 29, 41, 57, 79, 117], [4, 13, 24, 36, 50, 69, 96, 143], [4, 16, 29, 44, 62, 85, 118, 175], [6, 20, 36, 54, 76, 104, 144, 214],
];
const STEPS: [i8; 8] = [-1, -1, 0, 0, 1, 2, 2, 3];

/// One of the two timers.
#[derive(Clone, Default)]
pub struct Timer {
    pub reload: u16,
    pub count: u16,
}
crate::sync_fields!(Timer { reload, count });
impl Timer {
    /// It always counts, but only keeps it if it's on. Gives whether it got to the end.
    fn tick(&mut self, on: bool, again: bool) -> bool {
        if self.count == 0 {
            return false;
        }
        let v = self.count - 1;
        if on { self.count = if v == 0 && again { self.reload } else { v } }
        v == 0
    }
}

/// What's fetched for the sound without the processor doing it.
#[derive(Clone, Default)]
pub struct Fetcher {
    pub from: u32,
    pub length: u32,
    /// What they go back to.
    shadow: (u32, u32),
    pub control: u8,
    /// How many of the sound's samples until the next.
    wait: u8,
}
crate::sync_fields!(Fetcher { from, length, shadow, control, wait });

pub struct Board {
    pub cart: Arc<Cart>,
    pub boot: Arc<Boot>,
    pub model: Model,
    pub ram: Vec<u8>,
    /// The cartridge's own.
    pub sram: Vec<u8>,
    pub chip: Option<Eeprom>,
    pub rtc: Option<Rtc>,
    /// The console's own memory of who owns it.
    pub own: Eeprom,
    pub banks: Banks,
    pub display: Display,
    pub sound: Sound,
    pub pad: Pad,
    /// How the picture's turned to be the right way up.
    pub turn: Turn,

    pub now: u64,
    /// When there's next something to do.
    event: u64,
    /// The three system registers: A0h, 60h and 62h.
    pub system: [u8; 3],
    // Interrupts: where their vectors start, which are wanted, and which have been asked for.
    pub base: u8,
    pub enable: u8,
    pub status: u8,
    pub nmi: u8,
    pub timers: [Timer; 2],
    pub timer_control: u8,
    test: u8,
    // The serial port.
    pub serial: u8,
    pub sending: u8,
    sent: u64,
    keys: u8,
    held: u8,
    /// The copier's: where from, where to, how much and which way.
    pub copy: (u32, u16, u16, u8),
    pub fetcher: Fetcher,
    panel: [u8; 8],
    pub off: bool,
    /// Until when the picture of a cartridge shows.
    pub icon: u64,

    // What this instruction's data has cost.
    used: u32,
    more: u32,

    // Not the machine's.
    /// What time it was when it was switched on: seconds since 1970, where the user is.
    pub time: i64,
    /// Something's been written to the cartridge since this was last looked at.
    pub written: bool,
    /// What's been sent out of the serial port.
    pub said: Vec<u8>,
    pub watches: Vec<Watch>,
    pub seen: Vec<Seen>,
}

impl Board {
    pub fn new(cart: Arc<Cart>, boot: Arc<Boot>, model: Model, turn: Turn, headphones: bool, time: i64) -> Board {
        let (sram, chip) = match cart.save {
            Save::Sram(n) => (vec![0xFF; n], None),
            Save::Eeprom(n) => (vec![], Some(Eeprom::new(n, true))),
            // (The mapper that can have a chip that isn't there still answers for it.)
            Save::None => (vec![], (cart.mapper == Mapper::Luxsor).then(|| Eeprom::new(0, true))),
        };
        let mono = model.mono();
        let mut display = Display::new();
        (display.r[0x16], display.r[0x17]) = if mono { (0x9C, 0x92) } else { (0x9E, 0x9B) };
        let mut b = Board {
            sram, chip, rtc: cart.clock().then(|| Rtc::new(time)), own: crate::boot::owner(mono), banks: Banks { linear: 0xFF, ram: 0xFF, rom: [0xFF; 2], level: 0x100, ..Banks::default() }, cart, boot, model,
            ram: vec![0; 0x1_0000], display, sound: Sound::new(headphones), pad: Pad::default(), turn, now: 0, event: 0, system: [if mono { 0x84 } else { 0x86 }, 0x0A, if model == Model::Crystal { 0x80 } else { 0 }],
            base: 0, enable: 0, status: 0, nmi: 0, timers: Default::default(), timer_control: 0, test: 0, serial: 0, sending: 0, sent: 0, keys: 0, held: 0, copy: (0, 0, 0, 0), fetcher: Fetcher::default(),
            panel: [0; 8], off: false, icon: 0, used: 0, more: 0, time, written: false, said: vec![], watches: vec![], seen: vec![],
        };
        b.display.r[0x14] = 0;
        b.plan();
        b
    }

    pub fn mono(&self) -> bool {
        self.model.mono()
    }
    /// It's got the later consoles' extras switched on.
    #[inline(always)]
    pub fn color(&self) -> bool {
        self.system[1] & 0x80 != 0
    }
    pub fn refresh_rate(&self) -> f64 {
        HZ as f64 / (LINE * self.display.lines() as u64) as f64
    }

    // MARK: Time

    #[inline(always)]
    fn go(&mut self, cycles: u64) {
        self.now += cycles;
        if self.now >= self.event {
            self.catch_up();
        }
    }
    /// Works out when the next thing happens.
    fn plan(&mut self) {
        let into = self.now.saturating_sub(self.display.line_start);
        let part = match into { 0..=65 => 66, 66..=132 => 133, 133..=158 => 159, _ => LINE };
        let mut next = self.display.line_start + part;
        if self.fetcher.control & 0x80 != 0 { next = next.min(self.next_fetch()) }
        if self.sent != 0 { next = next.min(self.sent) }
        if self.banks.timer & 0x80 != 0 { next = next.min(self.banks.due) }
        self.event = next;
    }
    fn next_fetch(&self) -> u64 {
        // (Every one, even if it's only to count until there's one that's wanted.)
        (self.now + TICK - 1 - FETCH) / TICK * TICK + FETCH
    }
    fn catch_up(&mut self) {
        // Whatever's due, in the order it was.
        while self.now >= self.event {
            let at = self.event;
            let end = self.display.line_start + LINE;
            if self.banks.timer & 0x80 != 0 && at >= self.banks.due {
                self.banks.due += self.period();
                self.banks.asked = true;
                self.ask(CART);
            }
            if self.sent != 0 && at >= self.sent {
                self.sent = 0;
                // (Only what's been said lately.)
                if self.said.len() >= 0x1_0000 { self.said.drain(..0x8000); }
                self.said.push(self.sending);
                self.levels();
            }
            if self.fetcher.control & 0x80 != 0 && at % TICK == FETCH && at < end { self.fetch_sound() }
            self.display.run(&self.ram, at - self.display.line_start);
            if at >= end { self.end_line() }
            let now = std::mem::replace(&mut self.now, at + 1);
            self.plan();
            self.now = now;
        }
    }
    fn end_line(&mut self) {
        let end = self.display.line_start + LINE;
        self.sound.run(end, &self.ram);
        self.display.next(&self.ram);
        let line = self.display.line;
        if line == self.display.r[3] { self.ask(MATCH) }
        let c = self.timer_control;
        if self.timers[0].tick(c & 1 != 0, c & 2 != 0) { self.ask(LINES) }
        if line == crate::display::HEIGHT as u8 {
            if self.timers[1].tick(c & 4 != 0, c & 8 != 0) { self.ask(FRAMES) }
            self.ask(VBLANK);
            // It looks at the buttons once a picture, for new ones.
            let held = self.pressed();
            if held & !self.held != 0 { self.ask(KEY) }
            self.held = held;
        }
        self.levels();
    }
    /// Brings everything up to now.
    pub fn settle(&mut self) {
        self.see();
        self.sound.run(self.now, &self.ram);
    }
    #[inline(always)]
    fn see(&mut self) {
        self.display.run(&self.ram, self.now - self.display.line_start);
    }

    // MARK: Interrupts

    #[inline(always)]
    fn ask(&mut self, which: u8) {
        self.status |= which & self.enable;
    }
    /// Those that go on asking for as long as there's a reason to.
    fn levels(&mut self) {
        let mut on = 0;
        if self.serial & 0x80 != 0 && self.sent == 0 { on |= SEND }
        // (There's never anything on the other end of the serial port.)
        let _ = RECEIVE;
        let now = self.now;
        if self.rtc.as_mut().is_some_and(|r| r.asks(now)) { on |= CART }
        self.ask(on);
    }

    // MARK: Memory

    fn width(&self) -> (bool, bool) {
        (self.system[0] & 4 != 0, self.system[0] & 8 != 0)
    }
    /// How many cycles it takes to get so many bytes.
    #[inline(always)]
    fn cost(&self, a: u32, bytes: u32) -> u32 {
        match a >> 16 {
            0 => 1,
            1 => bytes * (1 + (self.system[1] >> 1 & 1) as u32),
            _ => {
                let (wide, slow) = self.width();
                (if wide { 1 } else { bytes }) * (1 + slow as u32)
            }
        }
    }
    #[inline(always)]
    fn charge(&mut self, cost: u32) {
        self.used += cost;
        self.more += cost - 1;
    }
    /// Which byte of the cartridge's ROM shows somewhere past 20000h.
    #[inline(always)]
    pub fn rom_at(&self, a: u32) -> usize {
        let at = match a >> 16 {
            1 => (self.banks.ram as usize) << 16 | a as usize & 0xFFFF,
            n @ (2 | 3) => (self.banks.rom[n as usize - 2] as usize) << 16 | a as usize & 0xFFFF,
            _ => (self.banks.linear as usize) << 20 | a as usize,
        };
        at & (self.cart.rom.len() - 1)
    }
    pub fn sram_at(&self, a: u32) -> Option<usize> {
        if self.sram.is_empty() { None } else { Some(((self.banks.ram as usize) << 16 | a as usize & 0xFFFF) & (self.sram.len() - 1)) }
    }
    pub fn boot_at(&self, a: u32) -> Option<usize> {
        let from = 0x10_0000 - self.boot.rom.len() as u32;
        (self.system[0] & 1 == 0 && a >= from).then(|| (a - from) as usize)
    }
    /// What's at an address, without anything noticing.
    #[inline(always)]
    pub fn peek8(&self, a: u32) -> u8 {
        if a < 0x4000 || a < 0x1_0000 && self.color() {
            return self.ram[a as usize];
        }
        self.peek_far(a)
    }
    fn peek_far(&self, a: u32) -> u8 {
        if a >= PORTS {
            return self.peek_port((a - PORTS) as u16);
        }
        match a >> 16 {
            0 => OPEN,
            1 if self.banks.flash & 1 == 0 => self.sram_at(a).map_or(0xFF, |i| self.sram[i]),
            _ => match self.boot_at(a) {
                Some(i) => self.boot.rom[i],
                None => self.cart.rom[self.rom_at(a)],
            },
        }
    }
    #[inline(always)]
    fn put(&mut self, a: u32, v: u8) {
        if a < 0x1_0000 {
            if a < 0x4000 || self.color() {
                if a >= 0xFE00 { self.see() }
                if a & !63 == (self.sound.r[0xF] as u32) << 6 { self.sound.run(self.now, &self.ram) }
                self.ram[a as usize] = v;
            }
        } else if a < 0x2_0000 && self.banks.flash & 1 == 0 {
            if let Some(i) = self.sram_at(a) {
                self.sram[i] = v;
                self.written = true;
            }
        }
    }

    // MARK: Ports

    fn mask_mode(&mut self) {
        let v = self.system[1];
        self.display.mode = match v & 0xE0 { 0xE0 => Mode::Packed, 0xC0 => Mode::Planar, 0x80 | 0xA0 => Mode::Color2, _ => Mode::Mono };
    }
    /// The buttons in the rows it's been told to look at.
    fn pressed(&self) -> u8 {
        self.pad.rows(self.keys >> 4, self.turn, self.model == Model::Challenge)
    }
    pub fn icons(&self) -> u8 {
        self.display.r[0x15]
    }

    fn route(port: u16) -> Option<u16> {
        match port {
            0xB8..=0xFF => Some(port),
            p if p & 0x1FF < 0xB8 => Some(p & 0x1FF),
            _ => None,
        }
    }
    /// What a port says, without anything noticing.
    pub fn peek_port(&self, port: u16) -> u8 {
        let open = if self.color() { 0 } else { OPEN };
        let Some(p) = Self::route(port) else { return open };
        let mono = self.mono();
        let none = if mono { OPEN } else { 0 };
        let (c, w) = (&self.copy, &self.fetcher);
        let byte = |v: u32, n: u16| (v >> (n * 8)) as u8;
        match p {
            2 => self.display.line,
            0x17 if self.model == Model::Crystal => 0,
            0x18 | 0x19 => none,
            0x1A => ((self.now < self.icon) as u8) << 5 | self.display.r[0x1A] & 1,
            0x1B => 0,
            0..=0x3F => self.display.r[p as usize],
            0x40..=0x7F if mono => OPEN,
            0x60 => self.system[1],
            0x62 => self.system[2],
            0x6A | 0x6B => self.sound.peek(p),
            0x70..=0x77 if self.model == Model::Crystal => self.panel[p as usize & 7],
            0x40..=0x52 if !self.color() => 0,
            0x40..=0x42 => byte(c.0, p - 0x40),
            0x44 | 0x45 => byte(c.1 as u32, p - 0x44),
            0x46 | 0x47 => byte(c.2 as u32, p - 0x46),
            0x48 => c.3,
            0x4A..=0x4C => byte(w.from, p - 0x4A),
            0x4E..=0x50 => byte(w.length, p - 0x4E),
            0x52 => w.control,
            0x40..=0x7F => 0,
            0x9E | 0x9F if mono => OPEN,
            0x80..=0x9F => self.sound.peek(p),
            0xA0 => self.system[0],
            0xA2 => self.timer_control,
            0xA3 => self.test,
            0xA4 | 0xA5 => byte(self.timers[0].reload as u32, p - 0xA4),
            0xA6 | 0xA7 => byte(self.timers[1].reload as u32, p - 0xA6),
            0xA8 | 0xA9 => byte(self.timers[0].count as u32, p - 0xA8),
            0xAA | 0xAB => byte(self.timers[1].count as u32, p - 0xAA),
            0xB0 => self.base | if self.status == 0 { 0 } else { 7 - self.status.leading_zeros() as u8 },
            0xB1 => 0,
            0xB2 => self.enable,
            0xB3 => self.serial & 0xC0 | if self.serial & 0x80 != 0 && self.sent == 0 { 4 } else { 0 },
            0xB4 => self.status,
            0xB5 => self.keys | self.pressed(),
            0xB6 => 0,
            0xB7 => self.nmi,
            0xB8 | 0xB9 => none,
            0xBA..=0xBF => if self.model == Model::Challenge { OPEN } else { self.own.read(p - 0xBA, self.now) },
            0xC0..=0xFF => self.peek_cart(p),
            _ => none,
        }
    }
    fn peek_cart(&self, p: u16) -> u8 {
        let b = &self.banks;
        let byte = |v: u16| if p & 1 == 0 { v as u8 } else { (v >> 8) as u8 };
        let more = self.cart.mapper != Mapper::Luxsor;
        match p {
            0xC0 => b.linear,
            0xC1 => b.ram as u8,
            0xC2 | 0xC3 => b.rom[p as usize & 1] as u8,
            0xC4..=0xC9 => self.chip.as_ref().map_or(OPEN, |c| c.read(p - 0xC4, self.now)),
            0xCA | 0xCB => self.rtc.as_ref().map_or(OPEN, |r| r.peek(p)),
            _ if !more => OPEN,
            0xCC | 0xCD => b.pins[p as usize & 1],
            0xCE => b.flash,
            0xCF => b.linear,
            0xD0 | 0xD1 => byte(b.ram),
            0xD2..=0xD5 => byte(b.rom[(p as usize - 0xD2) >> 1]),
            0xD6 if self.cart.mapper == Mapper::Karnak => b.timer,
            0xD9 if self.cart.mapper == Mapper::Karnak => match b.level & 0x3FF { 0x200..=0x2FF => 0xFF, 0x300.. => 0, v => (v >> 1) as u8 },
            _ => OPEN,
        }
    }

    fn read_port(&mut self, port: u16) -> u8 {
        let v = match Self::route(port) {
            Some(p @ (0x64..=0x6B | 0x80..=0x9F)) => {
                self.sound.run(self.now, &self.ram);
                self.peek_port(p)
            }
            Some(p @ (0xCA | 0xCB)) => {
                let now = self.now;
                self.rtc.as_mut().map_or(OPEN, |r| r.read(p, now))
            }
            _ => self.peek_port(port),
        };
        if !self.watches.is_empty() { self.watch(PORTS + port as u32, v, false) }
        v
    }

    /// A write to a port, when it takes effect.
    pub fn write_port(&mut self, port: u16, v: u8) {
        let Some(p) = Self::route(port) else { return };
        let mono = self.mono();
        let set = |x: &mut u32, n: u16, v: u8| *x = *x & !(0xFF << (n * 8)) | (v as u32) << (n * 8);
        let word = |x: &mut u16, n: u16, v: u8| *x = *x & !(0xFF << (n * 8)) | (v as u16) << (n * 8);
        match p {
            0x1A => self.display.r[0x1A] = v & 1,
            0x18 => {
                self.see();
                self.display.line = v;
            }
            0..=0x3F => {
                self.see();
                self.display.write(p, v, self.color(), mono, self.model == Model::Crystal);
            }
            0x40..=0x7F if mono => {}
            0x60 => {
                self.settle();
                self.system[1] = v & 0xEF;
                self.mask_mode();
            }
            0x62 => {
                self.system[2] = self.system[2] & 0x80 | v & 1;
                self.off |= v & 1 != 0;
            }
            0x64..=0x6B => {
                self.sound.run(self.now, &self.ram);
                self.sound.write(p, v);
            }
            0x70..=0x77 if self.system[0] & 1 == 0 => self.panel[p as usize & 7] = v,
            0x40..=0x52 if !self.color() => {}
            0x40..=0x42 => {
                set(&mut self.copy.0, p - 0x40, v);
                self.copy.0 &= 0xF_FFFE;
            }
            0x44 | 0x45 => {
                word(&mut self.copy.1, p - 0x44, v);
                self.copy.1 &= 0xFFFE;
            }
            0x46 | 0x47 => {
                word(&mut self.copy.2, p - 0x46, v);
                self.copy.2 &= 0xFFFE;
            }
            0x48 => {
                self.copy.3 = v & 0x40;
                if v & 0x80 != 0 { self.copy_now() }
            }
            0x4A..=0x4C => {
                let f = &mut self.fetcher;
                set(&mut f.from, p - 0x4A, v);
                set(&mut f.shadow.0, p - 0x4A, v);
                (f.from, f.shadow.0) = (f.from & 0xF_FFFF, f.shadow.0 & 0xF_FFFF);
            }
            0x4E..=0x50 => {
                let f = &mut self.fetcher;
                set(&mut f.length, p - 0x4E, v);
                set(&mut f.shadow.1, p - 0x4E, v);
                (f.length, f.shadow.1) = (f.length & 0xF_FFFF, f.shadow.1 & 0xF_FFFF);
            }
            0x52 => {
                let was = self.fetcher.control;
                self.fetcher.control = v & if self.fetcher.length == 0 { 0x5F } else { 0xDF };
                if was & 0x80 == 0 { self.fetcher.wait = 0 }
                self.plan();
            }
            0x9E | 0x9F if mono => {}
            0x80..=0x9F => {
                self.sound.run(self.now, &self.ram);
                self.sound.write(p, v);
            }
            // (Once the boot ROM's gone it's gone; and it is what it is.)
            0xA0 => self.system[0] = self.system[0] & 0x83 | v & 0x0D,
            0xA2 => self.timer_control = v & 15,
            0xA3 => self.test = v & 15,
            0xA4..=0xA7 => {
                let t = &mut self.timers[(p as usize - 0xA4) >> 1];
                word(&mut t.reload, p & 1, v);
                t.count = t.reload;
            }
            0xB0 => self.base = v & 0xF8,
            0xB1 => {
                if self.serial & 0x80 != 0 && self.sent == 0 {
                    self.sending = v;
                    // A bit to start, eight, and one to stop.
                    self.sent = self.now + HZ / if self.test & 8 != 0 { 192_000 } else if self.serial & 0x40 != 0 { 38_400 } else { 9600 } * 10;
                    self.plan();
                }
            }
            0xB2 => {
                self.enable = v;
                self.levels();
            }
            0xB3 => {
                self.serial = v & 0xC0;
                if v & 0x80 == 0 { self.sent = 0 }
                self.levels();
            }
            0xB5 => self.keys = v & 0x70,
            0xB6 => {
                self.status &= !v;
                self.banks.asked = false;
                self.levels();
            }
            0xB7 => self.nmi = v & 0x10,
            0xBA..=0xBF if self.model != Model::Challenge => {
                // Pretending to be the first console, it pretends to have its chip.
                let size = if self.color() { self.own.data.len() } else { 128 };
                self.own.write(p - 0xBA, v, self.now, size);
            }
            0xC0..=0xFF => self.write_cart(p, v),
            _ => {}
        }
    }
    fn write_cart(&mut self, p: u16, v: u8) {
        let now = self.now;
        let more = self.cart.mapper != Mapper::Luxsor;
        let b = &mut self.banks;
        match p {
            0xC0 => b.linear = v & 0x3F | if more { 0 } else { v & 0xC0 },
            0xC1 => b.ram = b.ram & 0x300 | v as u16,
            0xC2 | 0xC3 => {
                let r = &mut b.rom[p as usize & 1];
                *r = *r & 0x300 | v as u16;
            }
            0xC4..=0xC9 => if let Some(c) = &mut self.chip {
                let size = c.data.len();
                c.write(p - 0xC4, v, now, size.max(128));
                self.written |= std::mem::take(&mut c.changed);
            },
            0xCA | 0xCB => if let Some(r) = &mut self.rtc {
                r.write(p, v, now);
                self.levels();
            },
            _ if !more => {}
            0xCC | 0xCD => b.pins[p as usize & 1] = v & 15,
            0xCE => b.flash = v & 1,
            0xCF => b.linear = v & 0x3F,
            0xD0 => b.ram = b.ram & 0x300 | v as u16,
            0xD1 => b.ram = b.ram & 0xFF | (v as u16 & 3) << 8,
            0xD2..=0xD5 => {
                let r = &mut b.rom[(p as usize - 0xD2) >> 1];
                *r = if p & 1 == 0 { *r & 0x300 | v as u16 } else { *r & 0xFF | (v as u16 & 3) << 8 };
            }
            0xD6 if self.cart.mapper == Mapper::Karnak => {
                if b.timer == v {
                    return;
                }
                b.timer = v;
                (b.level, b.step, b.low) = (0x100, 0, false);
                b.due = now + ((v & 0x7F) as u64 + 1) * 16;
                self.plan();
            }
            0xD8 if self.cart.mapper == Mapper::Karnak && b.timer & 0x80 != 0 => {
                let n = if b.low { v & 15 } else { v >> 4 };
                b.low = !b.low;
                let by = MOVES[b.step as usize][n as usize & 7];
                b.level = (b.level + if n & 8 != 0 { -by } else { by }) & 0x3FF;
                b.step = (b.step as i8 + STEPS[n as usize & 7]).clamp(0, 15) as u8;
            }
            _ => {}
        }
    }
    fn period(&self) -> u64 {
        ((self.banks.timer & 0x7F) as u64 + 1) * 2 * 8
    }

    // MARK: Copying

    /// It does it all at once, with the processor waiting.
    fn copy_now(&mut self) {
        self.settle();
        let (_, _, _, way) = self.copy;
        let by = |a: u32| if way & 0x40 != 0 { a.wrapping_sub(2) } else { a.wrapping_add(2) };
        let (wide, slow) = self.width();
        let mut n = 0;
        while self.copy.2 > 0 {
            let from = self.copy.0;
            if from >> 16 == 1 || from >> 16 > 1 && (!wide || slow) {
                break;
            }
            let v = [self.peek8(from), self.peek8(from | 1)];
            let to = self.copy.1 as usize;
            self.ram[to] = v[0];
            self.ram[to | 1] = v[1];
            self.copy.0 = by(from) & 0xF_FFFE;
            self.copy.1 = by(self.copy.1 as u32) as u16;
            self.copy.2 -= 2;
            n += 1;
        }
        if n > 0 { self.go(5 + 2 * n) }
    }
    fn fetch_sound(&mut self) {
        if self.fetcher.wait > 0 {
            self.fetcher.wait -= 1;
            return;
        }
        let f = self.fetcher.clone();
        self.fetcher.wait = [5, 3, 1, 0][f.control as usize & 3];
        let v = if f.control & 4 != 0 { 0 } else { self.peek8(f.from) };
        self.now += 6 + self.cost(f.from, 1) as u64;
        self.sound.run(self.event, &self.ram);
        if f.control & 0x10 != 0 { self.sound.speak(v, true) } else { self.sound.write(0x89, v) }
        if f.control & 4 != 0 {
            return;
        }
        let f = &mut self.fetcher;
        f.from = (if f.control & 0x40 != 0 { f.from.wrapping_sub(1) } else { f.from + 1 }) & 0xF_FFFF;
        f.length = f.length.saturating_sub(1);
        if f.length == 0 {
            if f.control & 8 != 0 { (f.from, f.length) = f.shadow } else { f.control &= 0x7F }
        }
    }

    // MARK: Saved games

    /// What the cartridge would remember; and how far out its clock is, if it has one.
    pub fn saved(&self) -> Vec<u8> {
        let mut v = match &self.chip { Some(c) => c.data.clone(), None => self.sram.clone() };
        if let Some(r) = &self.rtc { v.extend(r.save(self.time)) }
        v
    }
    pub fn load_saved(&mut self, b: &[u8]) {
        let to = match &mut self.chip { Some(c) => &mut c.data, None => &mut self.sram };
        let n = to.len().min(b.len());
        to[..n].copy_from_slice(&b[..n]);
        // (Other emulators' files stop there.)
        if let (Some(r), Some(more)) = (&mut self.rtc, b.get(to.len()..to.len() + 12)) { r.load(more, self.time) }
        self.written = false;
    }

    // MARK: For debuggers

    pub fn is_memory(&self, a: u32) -> bool {
        a < 0x4000 || a < 0x1_0000 && self.color() || (0x2_0000..PORTS).contains(&a) || (0x1_0000..0x2_0000).contains(&a) && !self.sram.is_empty()
    }
    pub fn is_rom(&self, a: u32) -> bool {
        (0x2_0000..PORTS).contains(&a)
    }
    /// Puts a byte in memory, or in ROM for as long as it's in, or writes one to a port.
    pub fn poke8(&mut self, a: u32, v: u8) -> bool {
        if a >= PORTS {
            self.write_port((a - PORTS) as u16, v);
        } else if a >= 0x2_0000 {
            match self.boot_at(a) {
                Some(i) => Arc::make_mut(&mut self.boot).rom[i] = v,
                None => {
                    let i = self.rom_at(a);
                    Arc::make_mut(&mut self.cart).rom[i] = v;
                }
            }
        } else {
            self.put(a, v);
        }
        true
    }

    /// Tells the debugger about an access to something it's watching. Writes come here before they happen.
    #[cold]
    fn watch(&mut self, a: u32, v: u8, write: bool) {
        for n in 0..self.watches.len() {
            let w = &self.watches[n];
            if (if write { w.write } else { w.read }) && a.wrapping_sub(w.from) < w.length {
                self.seen.push(Seen { id: w.id, address: a, was: self.peek8(a), value: v, write });
            }
        }
    }
    #[cold]
    fn watch2(&mut self, a: u32, v: u16, write: bool) {
        self.watch(a, v as u8, write);
        self.watch((a + 1) & 0xF_FFFF, (v >> 8) as u8, write);
    }
    /// What a port costs, past the first cycle.
    fn port_wait(&self, port: u16, bytes: u32) -> u32 {
        let odd = (bytes == 2 && port & 1 != 0) as u32;
        if (0xC0..=0xFF).contains(&port) { bytes * (1 + (self.system[1] >> 3 & 1) as u32) - 1 } else { odd }
    }
}

impl cpu::Bus for Board {
    #[inline(always)]
    fn read8(&mut self, a: u32) -> u8 {
        self.charge(self.cost(a, 1));
        let v = self.peek8(a);
        if !self.watches.is_empty() { self.watch(a, v, false) }
        v
    }
    #[inline(always)]
    fn read16(&mut self, a: u32) -> u16 {
        // (From an odd address it takes two goes.)
        let cost = if a & 1 == 0 { self.cost(a, 2) } else { self.cost(a, 1) * 2 };
        self.charge(cost);
        let v = if a < 0x3FFF { u16::from_le_bytes([self.ram[a as usize], self.ram[a as usize + 1]]) } else { self.peek8(a) as u16 | (self.peek8((a + 1) & 0xF_FFFF) as u16) << 8 };
        if !self.watches.is_empty() { self.watch2(a, v, false) }
        v
    }
    #[inline(always)]
    fn write8(&mut self, a: u32, v: u8) {
        self.charge(self.cost(a, 1));
        if !self.watches.is_empty() { self.watch(a, v as u8, true) }
        self.put(a, v);
    }
    #[inline(always)]
    fn write16(&mut self, a: u32, v: u16) {
        let cost = if a & 1 == 0 { self.cost(a, 2) } else { self.cost(a, 1) * 2 };
        self.charge(cost);
        if !self.watches.is_empty() { self.watch2(a, v, true) }
        self.put(a, v as u8);
        self.put((a + 1) & 0xF_FFFF, (v >> 8) as u8);
    }
    #[inline(always)]
    fn fetch(&mut self, a: u32) -> u8 {
        if a >= 0x4_0000 && self.system[0] & 1 != 0 { self.cart.rom[self.rom_at(a)] } else { self.peek8(a) }
    }
    #[inline(always)]
    fn fetching(&self, a: u32) -> u32 {
        self.cost(a, 2)
    }
    fn in8(&mut self, port: u16) -> u8 {
        let more = self.port_wait(port, 1);
        self.charge(1 + more);
        self.read_port(port)
    }
    fn in16(&mut self, port: u16) -> u16 {
        let more = self.port_wait(port, 2);
        self.charge(1 + more);
        self.read_port(port) as u16 | (self.read_port(port.wrapping_add(1)) as u16) << 8
    }
    fn out8(&mut self, port: u16, v: u8) {
        let more = self.port_wait(port, 1);
        self.charge(1 + more);
        if !self.watches.is_empty() { self.watch(PORTS + port as u32, v, true) }
        self.write_port(port, v);
    }
    fn out16(&mut self, port: u16, v: u16) {
        self.charge(1 + self.port_wait(port, 2));
        for (i, v) in v.to_le_bytes().into_iter().enumerate() {
            let p = port.wrapping_add(i as u16);
            if !self.watches.is_empty() { self.watch(PORTS + p as u32, v, true) }
            // (Its test bits only take a byte.)
            if !(p == 0xA3 && i == 1) { self.write_port(p, v) }
        }
    }
    #[inline(always)]
    fn pass(&mut self, cycles: u32) {
        self.go(cycles as u64);
    }
    #[inline(always)]
    fn used(&mut self) -> (u32, u32) {
        (std::mem::take(&mut self.used), std::mem::take(&mut self.more))
    }
    fn wait(&mut self) {
        self.go(self.event.saturating_sub(self.now).max(1));
    }
    #[inline(always)]
    fn irq(&self) -> bool {
        self.status != 0
    }
    #[inline(always)]
    fn nmi(&self) -> bool {
        // (The batteries never run down.)
        false
    }
    fn vector(&mut self) -> u8 {
        self.base | 7 - self.status.leading_zeros() as u8
    }
}

impl Sync for Board {
    fn sync(&mut self, s: &mut State) {
        s.bytes(&mut self.ram);
        s.bytes(&mut self.sram);
        if let Some(c) = &mut self.chip { c.sync(s) }
        if let Some(r) = &mut self.rtc { r.sync(s) }
        self.own.sync(s);
        self.banks.sync(s);
        self.now.sync(s);
        self.system.sync(s);
        self.base.sync(s);
        self.enable.sync(s);
        self.status.sync(s);
        self.nmi.sync(s);
        self.timers.sync(s);
        self.timer_control.sync(s);
        self.test.sync(s);
        self.serial.sync(s);
        self.sending.sync(s);
        self.sent.sync(s);
        self.keys.sync(s);
        self.held.sync(s);
        self.copy.sync(s);
        self.fetcher.sync(s);
        self.panel.sync(s);
        self.off.sync(s);
        self.icon.sync(s);
        self.event.sync(s);
        self.pad.sync(s);
        self.display.sync(s);
        self.sound.sync(s);
        if s.loading() {
            // (So that a damaged one can't send it anywhere there isn't.)
            self.banks.step &= 15;
            if self.display.line_start > self.now || self.now - self.display.line_start > 100_000 { s.fail() }
        }
    }
}
