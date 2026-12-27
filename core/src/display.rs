//! The picture: two screens of tiles, and 128 sprites, a line at a time. Each
//! line's put together while the one before it is on its way to the panel, so
//! the first screen's fetched in the first quarter of it, the second in the
//! next, and the sprites after that; and colours are looked up a line later.

use crate::state::{State, Sync};

pub const WIDTH: usize = 224;
pub const HEIGHT: usize = 144;
/// Cycles in a line.
pub const LINE: u64 = 256;
/// When the second screen's fetched, and the sprites.
const SECOND: u64 = 66;
const SPRITES: u64 = 158;

/// See-through.
const NONE: u8 = 0xFF;
/// Which it came from, for the debugger to leave some out.
pub const LAYERS: [&str; 4] = ["background", "screen1", "screen2", "sprites"];

#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Mode {
    /// As on the first console.
    #[default]
    Mono,
    /// Four colours to a tile, from the lot.
    Color2,
    /// Sixteen, in planes.
    Planar,
    /// Sixteen, two dots to a byte.
    Packed,
}
impl Mode {
    pub fn name(self) -> &'static str {
        match self { Mode::Mono => "4 shades", Mode::Color2 => "4 colours", Mode::Planar => "16 colours, in planes", Mode::Packed => "16 colours, packed" }
    }
    /// Bytes to a tile, and where the first is.
    pub fn tiles(self) -> (usize, usize) {
        if matches!(self, Mode::Mono | Mode::Color2) { (16, 0x2000) } else { (32, 0x4000) }
    }
    pub fn color(self) -> bool {
        self != Mode::Mono
    }
}

#[derive(Clone)]
pub struct Display {
    /// Ports 00h to 3Fh.
    pub r: [u8; 64],
    pub mode: Mode,
    pub line: u8,
    pub line_start: u64,
    pub frame_number: u64,
    /// How far through the line everything's got to.
    cycle: u16,
    cells: [u8; 2],
    fetched: bool,
    shown: u16,
    /// What's been fetched for this line: palettes and which of each's colours. The first few are off the edge.
    first: [u8; 264],
    second: [u8; 264],
    objects: [u8; WIDTH],
    /// Whether each of those goes in front of the second screen.
    front: [bool; WIDTH],
    /// The one before, all put together, on its way out.
    ready: [u8; WIDTH],
    /// Sprites, as they were copied when the last picture finished, and which of them there are.
    pub sprites: Vec<u8>,
    pub first_sprite: u8,
    pub sprite_count: u8,

    /// The picture: sixteen bits a dot, colours or shades.
    pub dots: Vec<u16>,
    pub frame_ready: bool,

    // Not the machine's.
    /// The last whole picture, RGBA.
    pub pixels: Vec<u32>,
    /// Layers that aren't to be shown.
    pub hidden: u8,
    pub log_changes: bool,
    /// Lines, how far through, ports and what was written to them: this picture's so far, and all the last one's.
    pub changes: Vec<(u8, u16, u8, u8)>,
    pub last_changes: Vec<(u8, u16, u8, u8)>,
}

impl Display {
    pub fn new() -> Display {
        Display {
            r: [0; 64], mode: Mode::Mono, line: 0, line_start: 0, frame_number: 0, cycle: 0, cells: [0; 2], fetched: false, shown: 0, first: [NONE; 264], second: [NONE; 264],
            objects: [NONE; WIDTH], front: [false; WIDTH], ready: [0; WIDTH], sprites: vec![0; 512], first_sprite: 0, sprite_count: 0, dots: vec![0; WIDTH * HEIGHT], frame_ready: false,
            pixels: vec![0xFFFF_FFFF; WIDTH * HEIGHT], hidden: 0, log_changes: false, changes: vec![], last_changes: vec![],
        }
    }
    /// Lines in a frame.
    pub fn lines(&self) -> u32 {
        self.r[0x16] as u32 + 1
    }
    /// The row being fetched, if it's one that's shown.
    pub fn row(&self) -> Option<usize> {
        Some(self.line as usize).filter(|l| *l < HEIGHT)
    }

    // MARK: Fetching

    /// Where a screen starts.
    pub fn screen(&self, n: usize) -> usize {
        ((self.r[7] >> (n * 4)) as usize & if self.mode.color() { 15 } else { 7 }) << 11
    }
    /// One row of one tile, as eight numbers of colours, left to right.
    #[inline(always)]
    pub fn row_of(mode: Mode, ram: &[u8], tile: usize, y: usize) -> [u8; 8] {
        let (size, at) = mode.tiles();
        let a = at + tile * size + y * (size / 8);
        let mut out = [0; 8];
        match mode {
            Mode::Mono | Mode::Color2 => {
                let (l, h) = (ram[a & 0xFFFF], ram[(a + 1) & 0xFFFF]);
                for (x, o) in out.iter_mut().enumerate() { *o = l >> (7 - x) & 1 | (h >> (7 - x) & 1) << 1 }
            }
            Mode::Planar => {
                let b: [u8; 4] = std::array::from_fn(|i| ram[(a + i) & 0xFFFF]);
                for (x, o) in out.iter_mut().enumerate() { *o = (0..4).fold(0, |v, i| v | (b[i] >> (7 - x) & 1) << i) }
            }
            Mode::Packed => for (x, o) in out.iter_mut().enumerate() { *o = ram[(a + x / 2) & 0xFFFF] >> (4 - x % 2 * 4) & 15 },
        }
        out
    }
    /// The first of a palette's colours is nothing at all, for some of them.
    #[inline(always)]
    fn clear(&self, palette: u8) -> bool {
        matches!(self.mode, Mode::Planar | Mode::Packed) || palette & 4 != 0
    }

    fn cell(&mut self, ram: &[u8], n: usize, i: usize) {
        let (sx, sy) = (self.r[0x10 + n * 2], self.r[0x11 + n * 2]);
        let y = self.line.wrapping_add(sy) as usize;
        let x = ((sx >> 3) as usize + i) & 31;
        let a = self.screen(n) + (y >> 3) * 64 + x * 2;
        let v = u16::from_le_bytes([ram[a], ram[a + 1]]);
        let tile = (v & 0x1FF) as usize | if self.mode.color() { (v >> 13 & 1) as usize * 512 } else { 0 };
        let palette = (v >> 9 & 15) as u8;
        let row = Self::row_of(self.mode, ram, tile, if v & 0x8000 != 0 { 7 - (y & 7) } else { y & 7 });
        let clear = self.clear(palette);
        let to = &mut if n == 0 { &mut self.first } else { &mut self.second }[i * 8..i * 8 + 8];
        for (x, o) in to.iter_mut().enumerate() {
            let c = row[if v & 0x4000 != 0 { 7 - x } else { x }];
            *o = if c == 0 && clear { NONE } else { palette << 4 | c };
        }
    }
    fn fetch_sprites(&mut self, ram: &[u8]) {
        self.objects = [NONE; WIDTH];
        let control = self.r[0];
        if control & 4 == 0 {
            return;
        }
        let window = control & 8 != 0;
        let (l, t, r, b) = (self.r[0xC], self.r[0xD], self.r[0xE], self.r[0xF]);
        let between = self.line >= t && self.line <= b;
        let mut room = 32;
        for i in 0..self.sprite_count as usize {
            let a = ((self.first_sprite as usize + i) & 127) * 4;
            let (v, y, x) = (u16::from_le_bytes([self.sprites[a], self.sprites[a + 1]]), self.sprites[a + 2], self.sprites[a + 3]);
            let down = self.line.wrapping_sub(y);
            if down > 7 {
                continue;
            }
            // (Whether it can be seen or not, it's one of the thirty-two.)
            let palette = 8 | (v >> 9 & 7) as u8;
            let row = Self::row_of(self.mode, ram, (v & 0x1FF) as usize, if v & 0x8000 != 0 { 7 - down } else { down } as usize);
            for (n, _) in row.iter().enumerate() {
                let at = x.wrapping_add(n as u8);
                let c = row[if v & 0x4000 != 0 { 7 - n } else { n }];
                if at as usize >= WIDTH || self.objects[at as usize] != NONE || c == 0 && self.clear(palette) {
                    continue;
                }
                if window && (between && at >= l && at <= r) == (v & 0x1000 != 0) {
                    continue;
                }
                self.objects[at as usize] = palette << 4 | c;
                self.front[at as usize] = v & 0x2000 != 0;
            }
            room -= 1;
            if room == 0 {
                break;
            }
        }
    }

    /// Everything that's been fetched, one on another.
    fn combine(&mut self) {
        let control = self.r[0];
        let back = if self.mode.color() { self.r[1] } else { self.r[1] & 7 };
        let on = |bit: u8, layer: u8| control & bit != 0 && self.hidden >> layer & 1 == 0;
        let (one, two, objects) = (on(1, 1), on(2, 2), on(4, 3));
        let window = control >> 4 & 3;
        let (l, t, r, b) = (self.r[8], self.r[9], self.r[0xA], self.r[0xB]);
        let between = self.line >= t && self.line <= b;
        let (fine1, fine2) = ((self.r[0x10] & 7) as usize, (self.r[0x12] & 7) as usize);
        for x in 0..WIDTH {
            // (On the first console what's behind it all is a shade straight from the list, not from a palette.)
            let mut v = back;
            let mut plain = true;
            let mut put = |c: u8| if c != NONE { (v, plain) = (c, false) };
            if one { put(self.first[x + fine1]) }
            let sprite = if objects { self.objects[x] } else { NONE };
            if !self.front[x] { put(sprite) }
            if two && !(window & 2 != 0 && (between && x as u8 >= l && x as u8 <= r) == (window & 1 != 0)) {
                put(self.second[x + fine2]);
            }
            if self.front[x] { put(sprite) }
            // Those with a palette have no colour above 3, so there's room to say which it is.
            self.ready[x] = if plain && !self.mode.color() { 8 | v } else { v };
        }
    }

    // MARK: Showing

    /// What colour or shade one of those is now.
    pub fn colour(&self, ram: &[u8], v: u8) -> u16 {
        if self.mode.color() {
            let a = 0xFE00 | (v as usize) << 1;
            return u16::from_le_bytes([ram[a], ram[a + 1]]) & 0xFFF;
        }
        let shade = if v & 8 != 0 { v & 7 } else { self.r[0x20 + (v >> 4) as usize * 2 + (v as usize >> 1 & 1)] >> ((v & 1) * 4) & 7 };
        (self.r[0x1C + (shade >> 1) as usize] >> ((shade & 1) * 4) & 15) as u16
    }
    fn show(&mut self, ram: &[u8], to: usize) {
        let from = self.shown as usize;
        self.shown = to as u16;
        // (It's the line before this one.)
        let Some(row) = (self.line as usize).checked_sub(1).filter(|r| *r < HEIGHT) else { return };
        let on = self.r[0x14] & 1 != 0;
        for x in from..to {
            self.dots[row * WIDTH + x] = if on { self.colour(ram, self.ready[x]) | if self.mode.color() { 0x8000 } else { 0 } } else { 0x4000 };
        }
    }

    /// Does everything up to so many cycles into the line.
    pub fn run(&mut self, ram: &[u8], cycle: u64) {
        let cycle = cycle.min(LINE);
        if cycle <= self.cycle as u64 {
            return;
        }
        let to = (cycle as usize).min(WIDTH);
        if to > self.shown as usize { self.show(ram, to) }
        if (self.line as usize) < HEIGHT {
            for n in 0..2 {
                let from = n as u64 * SECOND;
                if self.r[0] >> n & 1 == 0 && cycle < LINE { continue }
                while cycle > from + self.cells[n] as u64 * 2 && self.cells[n] < 33 {
                    let i = self.cells[n] as usize;
                    if self.r[0] >> n & 1 != 0 { self.cell(ram, n, i) }
                    self.cells[n] += 1;
                }
            }
            if cycle > SPRITES && !self.fetched {
                self.fetched = true;
                self.fetch_sprites(ram);
            }
        }
        self.cycle = cycle as u16;
    }
    /// On to the next line. Gives whether that's the start of another picture.
    pub fn next(&mut self, ram: &[u8]) -> bool {
        self.run(ram, LINE);
        if (self.line as usize) < HEIGHT { self.combine() }
        self.line_start += LINE;
        (self.cycle, self.cells, self.fetched, self.shown) = (0, [0; 2], false, 0);
        let over = self.line == self.r[0x16];
        self.line = if over { 0 } else { self.line.wrapping_add(1) };
        if self.line == HEIGHT as u8 {
            let from = (self.r[4] as usize & if self.mode.color() { 63 } else { 31 }) << 9;
            self.sprites.copy_from_slice(&ram[from..from + 512]);
            (self.first_sprite, self.sprite_count) = (self.r[5], self.r[6].min(128));
        }
        if over {
            self.frame_number += 1;
            self.frame_ready = true;
            self.last_changes = std::mem::take(&mut self.changes);
            self.finish();
        }
        over
    }

    /// Makes the picture be what it is this moment.
    pub fn finish(&mut self) {
        for (p, d) in self.pixels.iter_mut().zip(&self.dots) {
            *p = rgba(*d);
        }
    }

    pub fn write(&mut self, port: u16, v: u8, color: bool, mono: bool, crystal: bool) {
        const BITS: [u8; 32] = [
            0x3F, 0xFF, 0, 0xFF, 0x3F, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xF3, 0x3F, 0xFF, 0xFF, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF,
        ];
        let n = port as usize & 63;
        let bits = match n {
            1 if !color => 7,
            4 if !color => 0x1F,
            7 if !color => 0x77,
            0x14 if mono => 0xF1,
            0x14 if crystal => 1,
            0x17 if crystal => 0,
            0x20.. => if n & 9 == 8 { 0x70 } else { 0x77 },
            _ => BITS[n],
        };
        if self.log_changes && self.r[n] != v & bits && self.changes.len() < 100_000 {
            self.changes.push((self.line, self.cycle, n as u8, v & bits));
        }
        self.r[n] = v & bits;
    }
}

/// A dot as RGBA. Shades are greys, from white: how grey a real one looks is for whoever's showing it.
pub fn rgba(d: u16) -> u32 {
    let (r, g, b) = if d & 0x8000 != 0 {
        ((d >> 8 & 15) as u32, (d >> 4 & 15) as u32, (d & 15) as u32)
    } else {
        // (With the panel off there's nothing dark on it.)
        let v = if d & 0x4000 != 0 { 15 } else { 15 - (d & 15) as u32 };
        (v, v, v)
    };
    0xFF00_0000 | (b * 17) << 16 | (g * 17) << 8 | r * 17
}

impl Default for Display {
    fn default() -> Self {
        Self::new()
    }
}

impl Sync for Display {
    fn sync(&mut self, s: &mut State) {
        let mut mode = self.mode as u8;
        mode.sync(s);
        self.mode = [Mode::Mono, Mode::Color2, Mode::Planar, Mode::Packed][mode as usize & 3];
        self.r.sync(s);
        self.line.sync(s);
        self.line_start.sync(s);
        self.frame_number.sync(s);
        self.cycle.sync(s);
        self.cells.sync(s);
        self.fetched.sync(s);
        self.shown.sync(s);
        s.bytes(&mut self.first);
        s.bytes(&mut self.second);
        s.bytes(&mut self.objects);
        self.front.sync(s);
        s.bytes(&mut self.ready);
        s.bytes(&mut self.sprites);
        self.first_sprite.sync(s);
        self.sprite_count.sync(s);
        self.dots.iter_mut().for_each(|d| d.sync(s));
        self.frame_ready.sync(s);
        if s.loading() {
            self.shown = self.shown.min(WIDTH as u16);
            self.cells = self.cells.map(|c| c.min(33));
        }
    }
}
