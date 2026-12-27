//! The chips that remember things a word at a time: the one inside the
//! console, and the ones in some cartridges. Programs talk to both through
//! something that sends the command they've written, a bit at a time.

use crate::state::{State, Sync};

/// Cycles for each bit of a command: the cartridge's clock.
const BIT: u64 = 8;
/// And how long it takes to write a word.
const WRITING: u64 = 6000;

#[derive(Clone, Default)]
pub struct Eeprom {
    pub data: Vec<u8>,
    /// What's been written to its ports, and what it's read.
    pub command: u16,
    pub out: u16,
    pub got: u16,
    /// It takes no notice of writes until it's told to.
    can_write: bool,
    /// The console's own can be told to keep all but the first 96 bytes as they are.
    pub protected: bool,
    /// When it'll have finished, and whether something's been read since it was last told to.
    ready: u64,
    done: bool,
    /// The mapper that has a fault in when it says it's done.
    pub buggy: bool,
    /// Something's been written since this was last looked at.
    pub changed: bool,
}

impl Eeprom {
    pub fn new(size: usize, buggy: bool) -> Eeprom {
        Eeprom { data: vec![0xFF; size], buggy, done: true, ..Default::default() }
    }
    /// Bits in an address, for one so big.
    fn address(size: usize) -> u32 {
        match size { 0..=128 => 6, 129..=512 => 8, _ => 10 }
    }

    pub fn status(&self, now: u64) -> u8 {
        let ready = now >= self.ready;
        (self.done && (ready || self.buggy)) as u8 | (ready as u8) << 1 | (self.protected as u8) << 7
    }
    pub fn read(&self, port: u16, now: u64) -> u8 {
        match port & 7 {
            0 => self.got as u8,
            1 => (self.got >> 8) as u8,
            2 => self.command as u8,
            3 => (self.command >> 8) as u8,
            4 => self.status(now),
            _ => 0,
        }
    }
    /// `size` is how big it's pretending to be.
    pub fn write(&mut self, port: u16, v: u8, now: u64, size: usize) {
        match port & 7 {
            0 => self.out = self.out & 0xFF00 | v as u16,
            1 => self.out = self.out & 0xFF | (v as u16) << 8,
            2 => self.command = self.command & 0xFF00 | v as u16,
            3 => self.command = self.command & 0xFF | (v as u16) << 8,
            4 => self.go(v, now, size),
            _ => return,
        }
        if self.buggy && port & 7 < 4 {
            self.done = false;
        }
    }

    fn go(&mut self, v: u8, now: u64, size: usize) {
        // (It can only be told one thing at a time; and to be left alone is one of them.)
        if (v & 0xF0).count_ones() != 1 || self.data.is_empty() {
            return;
        }
        if v & 0x80 != 0 {
            self.protected |= !self.buggy;
            return;
        }
        let bits = Self::address(size);
        // It hears nothing until there's a 1, and then what to do and where.
        let lead = self.command.leading_zeros();
        let sent = (self.command as u32) << 16 | if v & 0x20 != 0 { self.out as u32 } else { 0 };
        let rest = if lead >= 16 { 0 } else { sent << (lead + 1) };
        let (kind, a) = (rest >> 30, (rest << 2 >> (32 - bits)) as usize);
        let at = a * 2 % size;
        match (v & 0x70, kind) {
            (0x10, k) => {
                if k == 2 {
                    self.got = u16::from_le_bytes([self.data[at], self.data[at + 1]]);
                }
                self.done = true;
                self.ready = now + 34 * BIT;
            }
            (0x20, 1) => {
                self.put(at, self.out, 2);
                self.ready = now + 32 * BIT + WRITING;
            }
            (0x20, 0) if a >> (bits - 2) == 1 => {
                self.put(0, self.out, size);
                self.ready = now + 32 * BIT + WRITING;
            }
            (0x40, 3) => {
                self.put(at, 0xFFFF, 2);
                self.ready = now + 16 * BIT + WRITING;
            }
            (0x40, 0) => {
                match a >> (bits - 2) {
                    0 => self.can_write = false,
                    2 => self.put(0, 0xFFFF, size),
                    3 => self.can_write = true,
                    _ => {}
                }
                self.ready = now + 16 * BIT;
            }
            _ => self.ready = now + 16 * BIT,
        }
        if self.buggy && v & 0x60 != 0 {
            self.done = false;
        }
    }
    fn put(&mut self, at: usize, v: u16, bytes: usize) {
        if !self.can_write {
            return;
        }
        for i in (at..at + bytes).step_by(2) {
            if !(self.protected && i >= 0x60) {
                self.data[i..i + 2].copy_from_slice(&v.to_le_bytes());
                self.changed = true;
            }
        }
    }
}

impl Sync for Eeprom {
    fn sync(&mut self, s: &mut State) {
        s.bytes(&mut self.data);
        self.command.sync(s);
        self.out.sync(s);
        self.got.sync(s);
        self.can_write.sync(s);
        self.protected.sync(s);
        self.ready.sync(s);
        self.done.sync(s);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words() {
        let mut e = Eeprom::new(128, false);
        let word = |e: &mut Eeprom, port: u16, v: u16, at: u64| {
            e.write(port, v as u8, at, 128);
            e.write(port + 1, (v >> 8) as u8, at, 128);
        };
        let write = |e: &mut Eeprom, a: u16, v: u16, at: u64| {
            word(e, 0, v, at);
            word(e, 2, 0x140 | a, at);
            e.write(4, 0x20, at, 128);
        };
        write(&mut e, 5, 0xBEEF, 0);
        assert_eq!(e.data[10], 0xFF, "it hasn’t been told it can");
        word(&mut e, 2, 0x130, 10_000);
        e.write(4, 0x40, 10_000, 128);
        write(&mut e, 5, 0xBEEF, 20_000);
        assert_eq!((&e.data[10..12], e.status(20_001) & 2, e.status(40_000)), (&[0xEF, 0xBE][..], 0, 3));
        word(&mut e, 2, 0x185, 40_000);
        e.write(4, 0x10, 40_000, 128);
        assert_eq!((e.status(40_001), e.status(41_000), e.got), (0, 3, 0xBEEF));
        // Once it's protected, only the start of it changes.
        e.write(4, 0x90, 41_000, 128);
        assert!(!e.protected);
        e.write(4, 0x80, 41_000, 128);
        write(&mut e, 0x30, 1, 50_000);
        write(&mut e, 0x2F, 1, 60_000);
        assert_eq!((e.data[0x60], e.data[0x5E]), (0xFF, 1));
    }
}
