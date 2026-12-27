//! Four voices that play waves out of memory, one of which can play samples,
//! one slide, and one make noise; and Hyper Voice, which plays more samples,
//! but only in headphones. It all comes out 24,000 times a second.

use crate::state::{State, Sync};
use std::sync::OnceLock;

/// Samples a second, as heard: two for each of the machine's.
pub const RATE: u64 = 48_000;
/// Cycles in each of the machine's.
pub const TICK: u64 = 128;
/// And in each step of the third voice's slide.
const SWEEP: u16 = 8192;

const TAPS: usize = 24;
/// For the sample that's halfway between two of the machine's.
fn between() -> &'static [i32; TAPS] {
    static F: OnceLock<[i32; TAPS]> = OnceLock::new();
    F.get_or_init(|| {
        let one = |i: usize| {
            let x = i as f64 - (TAPS as f64 - 1.0) / 2.0;
            let p = std::f64::consts::PI;
            let w = p * x / (TAPS as f64 / 2.0);
            (p * x).sin() / (p * x) * (0.42 + 0.5 * w.cos() + 0.08 * (2.0 * w).cos())
        };
        let total: f64 = (0..TAPS).map(one).sum();
        std::array::from_fn(|i| (one(i) / total * 32768.0).round() as i32)
    })
}

/// Bits of the noise's register that are mixed with its eighth, for each way it can be set.
const NOISE: [u8; 8] = [14, 10, 13, 4, 8, 6, 9, 11];

#[derive(Clone)]
pub struct Sound {
    /// Ports 80h to 9Fh, as they were written.
    pub r: [u8; 32],
    /// 64h to 6Bh.
    pub hyper: [u8; 8],
    now: u64,
    /// How far into the present sample each voice is, and which that is.
    pub count: [u32; 4],
    pub place: [u8; 4],
    pub noise: u16,
    /// Cycles towards the slide's next step, and how many of those are left before it moves.
    towards: u16,
    steps: u8,
    /// Hyper Voice's: what each side's going to be, which is next, and how long before it is.
    waiting: [i16; 2],
    right: bool,
    wait: u8,

    /// What each voice last put out, left and right.
    pub level: [[u8; 2]; 4],
    /// What came of them: as in ports 96h to 9Bh.
    pub out: [u16; 2],
    recent: [[i32; 2]; TAPS],
    at: u8,
    held: [i64; 2],

    // Not the machine's.
    pub headphones: bool,
    /// A bit for each voice, and one for Hyper Voice.
    pub muted: u16,
    /// Stereo, at `RATE`.
    pub output: Vec<i16>,
}

impl Sound {
    pub fn new(headphones: bool) -> Sound {
        Sound {
            r: [0; 32], hyper: [0; 8], now: 0, count: [0; 4], place: [0; 4], noise: 0, towards: 0, steps: 0, waiting: [0; 2], right: false, wait: 0, level: [[0; 2]; 4], out: [0; 2],
            recent: [[0; 2]; TAPS], at: 0, held: [0; 2], headphones, muted: 0, output: vec![],
        }
    }

    /// Plays everything up to a moment.
    pub fn run(&mut self, now: u64, ram: &[u8]) {
        while self.now < now {
            let end = (self.now / TICK + 1) * TICK;
            let to = end.min(now);
            self.advance((to - self.now) as u32);
            self.now = to;
            if to == end {
                self.tick(ram);
            }
        }
    }

    pub fn pitch(&self, v: usize) -> u16 {
        u16::from_le_bytes([self.r[v * 2], self.r[v * 2 + 1]])
    }
    fn advance(&mut self, cycles: u32) {
        let on = self.r[0x10];
        // (There's a test that has it slide a step every cycle.)
        if self.r[0x15] & 2 != 0 { self.slide(cycles) } else {
            self.towards += cycles as u16;
            if self.towards >= SWEEP {
                self.towards -= SWEEP;
                self.slide(1);
            }
        }
        for v in 0..4 {
            if on >> v & 1 == 0 {
                continue;
            }
            let each = 2048 - self.pitch(v) as u32;
            self.count[v] += cycles;
            while self.count[v] >= each {
                self.count[v] -= each;
                self.place[v] = (self.place[v] + 1) & 31;
                if v == 3 && self.r[0xE] & 0x10 != 0 {
                    let tap = NOISE[self.r[0xE] as usize & 7];
                    let new = !(self.noise >> 7 ^ self.noise >> tap) & 1;
                    self.noise = (self.noise << 1 | new) & 0x7FFF;
                }
            }
        }
    }
    fn slide(&mut self, steps: u32) {
        if self.r[0x10] & 0x44 != 0x44 {
            return;
        }
        for _ in 0..steps {
            if self.steps == 0 {
                self.steps = self.r[0xD] & 31;
                let v = self.pitch(2).wrapping_add(self.r[0xC] as i8 as u16) & 0x7FF;
                [self.r[4], self.r[5]] = v.to_le_bytes();
            } else {
                self.steps -= 1;
            }
        }
    }

    fn tick(&mut self, ram: &[u8]) {
        let (on, test) = (self.r[0x10], self.r[0x15]);
        let table = (self.r[0xF] as usize) << 6;
        for v in 0..4 {
            let volume = self.r[8 + v];
            self.level[v] = if v == 1 && on & 0x20 != 0 {
                let how = self.r[0x14];
                let part = |b: u8| if b & 1 != 0 { volume } else if b & 2 != 0 { volume >> 1 } else { 0 };
                [part(how >> 2), part(how)]
            } else if on >> v & 1 == 0 {
                [0, 0]
            } else {
                let sample = if v == 3 && on & 0x80 != 0 {
                    (self.noise as u8 & 1) * 15
                } else {
                    let wave = if test >> 6 != 0 { test as usize >> 6 } else { v };
                    ram[(table + wave * 16 + (self.place[v] as usize >> 1)) & 0xFFFF] >> ((self.place[v] & 1) * 4) & 15
                };
                [sample * (volume >> 4), sample * (volume & 15)]
            };
        }
        if test & 1 == 0 {
            for side in 0..2 {
                self.out[side] = (0..4).map(|v| self.level[v][side] as u16).sum();
            }
            if test & 0x20 != 0 {
                for side in 0..2 { self.out[side] = self.level[1][side] as u16 * 5 & 0x3FF }
            }
        }
        self.hyper_tick();
        self.put();
    }
    fn hyper_tick(&mut self) {
        if self.wait > 0 {
            self.wait -= 1;
            return;
        }
        self.wait = [1, 2, 3, 4, 5, 6, 8, 12][self.hyper[6] as usize >> 4 & 7] - 1;
        if self.hyper[6] & 0x80 != 0 {
            [self.hyper[0], self.hyper[1]] = self.waiting[0].to_le_bytes();
            [self.hyper[2], self.hyper[3]] = self.waiting[1].to_le_bytes();
        }
    }
    /// A sample for Hyper Voice, from a program or as it's fetched for it.
    pub fn speak(&mut self, v: u8, fetched: bool) {
        let how = self.hyper[6];
        let wide = (v as i32) << 8;
        let v = match how >> 2 & 3 {
            0 => wide >> (how & 3),
            1 => (wide | !0xFFFF) >> (how & 3),
            2 => (wide as i16 as i32) >> (how & 3),
            _ => wide,
        } as i16;
        match if fetched { self.hyper[7] >> 5 & 3 } else { 0 } {
            0 => {
                self.waiting[self.right as usize] = v;
                self.right = !self.right;
            }
            1 => self.waiting[0] = v,
            2 => self.waiting[1] = v,
            _ => self.waiting = [v; 2],
        }
    }

    fn put(&mut self) {
        let how = self.r[0x11];
        let heard = if self.muted == 0 {
            self.out
        } else {
            std::array::from_fn(|side| (0..4).filter(|v| self.muted >> v & 1 == 0).map(|v| self.level[v][side] as u16).sum())
        };
        let now: [i32; 2] = if self.headphones && how & 8 != 0 {
            std::array::from_fn(|i| {
                let hyper = if self.hyper[6] & 0x80 != 0 && self.muted & 0x10 == 0 { i16::from_le_bytes([self.hyper[i * 2], self.hyper[i * 2 + 1]]) } else { 0 };
                ((heard[i] << 5) as i16).wrapping_add(hyper) as i32
            })
        } else if how & 1 != 0 {
            // (Nothing stops it going round if it's too loud.)
            [(((heard[0] + heard[1]) >> (how >> 1 & 3) & 0xFF) as i32) << 6; 2]
        } else {
            [0; 2]
        };
        self.recent[self.at as usize] = now;
        self.at = (self.at + 1) % TAPS as u8;
        if self.output.len() >= RATE as usize * 8 {
            return;
        }
        let at = |i: usize| self.recent[(self.at as usize + i) % TAPS];
        let middle = at(TAPS / 2 - 1);
        let f = between();
        let mut half = [0i64; 2];
        for (i, k) in f.iter().enumerate() {
            let s = at(i);
            half[0] += s[0] as i64 * *k as i64;
            half[1] += s[1] as i64 * *k as i64;
        }
        for s in [[(middle[0] as i64) << 15, (middle[1] as i64) << 15], half] {
            for i in 0..2 {
                // There's a capacitor in the way, which only lets changes through.
                self.held[i] += (s[i] - self.held[i]) >> 10;
                self.output.push(((s[i] - self.held[i]) >> 15).clamp(-32768, 32767) as i16);
            }
        }
    }

    // MARK: Ports

    pub fn peek(&self, port: u16) -> u8 {
        let sum = self.out[0] + self.out[1];
        match port {
            0x80..=0x9F => match port & 31 {
                0x11 => self.r[0x11] & 0x0F | (self.headphones as u8) << 7,
                0x12 => self.noise as u8,
                0x13 => (self.noise >> 8) as u8,
                0x16 => self.out[1] as u8,
                0x17 => (self.out[1] >> 8) as u8,
                0x18 => self.out[0] as u8,
                0x19 => (self.out[0] >> 8) as u8,
                0x1A => sum as u8,
                0x1B => (sum >> 8) as u8,
                n => self.r[n as usize],
            },
            0x6A | 0x6B => self.hyper[port as usize - 0x64],
            _ => 0,
        }
    }
    /// (Everything before now has to have been played first.)
    pub fn write(&mut self, port: u16, v: u8) {
        const BITS: [u8; 32] = [
            0xFF, 7, 0xFF, 7, 0xFF, 7, 0xFF, 7, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x1F, 0x17, 0xFF, 0xEF, 0x0F, 0, 0, 0x0F, 0xFF, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0,
        ];
        match port {
            0x80..=0x9F => {
                let n = port as usize & 31;
                self.r[n] = v & BITS[n];
                if n == 0xD { (self.towards, self.steps) = (0, v & 31) }
                if n == 0xE && v & 8 != 0 { self.noise = 0 }
            }
            0x64..=0x67 => {
                let i = port as usize & 3;
                self.hyper[i] = v;
                let mut b = self.waiting[i >> 1].to_le_bytes();
                b[i & 1] = v;
                self.waiting[i >> 1] = i16::from_le_bytes(b);
            }
            0x69 => self.speak(v, false),
            0x6A => self.hyper[6] = v,
            0x6B => {
                if v & 0x10 != 0 { self.right = false }
                self.hyper[7] = v & 0x6F;
            }
            _ => {}
        }
    }
}

impl Sync for Sound {
    fn sync(&mut self, s: &mut State) {
        self.r.sync(s);
        self.hyper.sync(s);
        self.now.sync(s);
        self.count.sync(s);
        self.place.sync(s);
        self.noise.sync(s);
        self.towards.sync(s);
        self.steps.sync(s);
        self.waiting.sync(s);
        self.right.sync(s);
        self.wait.sync(s);
        self.level.sync(s);
        self.out.sync(s);
        self.recent.sync(s);
        self.at.sync(s);
        self.held.sync(s);
        if s.loading() && (self.at as usize >= TAPS || self.place.iter().any(|p| *p > 31)) {
            s.fail();
            (self.at, self.place) = (0, [0; 4]);
        }
    }
}
