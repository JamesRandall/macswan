//! The clock some cartridges have, a Seiko S-3511A, and how the mapper that
//! goes with it passes things back and forth. It keeps the machine's time: so
//! many seconds past whatever time it was told it was.

use crate::board::HZ;
use crate::sync_fields;

/// Cycles for each byte that goes between them: eight of the cartridge's clock.
const BYTE: u64 = 64;
/// How many bytes each command has, from 10h.
const LENGTHS: [u8; 12] = [0, 0, 1, 1, 7, 7, 3, 3, 2, 2, 2, 2];

#[derive(Clone, Default)]
pub struct Rtc {
    /// What time it was when the machine was switched on, in seconds since 1970, where the user is.
    pub base: i64,
    pub status: u8,
    pub alarm: [u8; 2],
    command: u8,
    data: u8,
    bytes: [u8; 7],
    at: u8,
    /// When the byte that's on its way gets there.
    due: u64,
    moving: bool,
    ready: bool,
    /// Something's gone by that it told the program about, until it's told it knows.
    told: bool,
    /// The minute it last was.
    minute: i64,
}
sync_fields!(Rtc { base, status, alarm, command, data, bytes, at, due, moving, ready, told, minute });

pub fn bcd(v: u32) -> u8 {
    (v / 10 << 4 | v % 10) as u8
}
/// What a pair of digits says, if it's one of what it can be.
fn plain(v: u8, from: i64, to: i64) -> i64 {
    let n = (v >> 4) as i64 * 10 + (v & 15) as i64;
    if v & 15 > 9 || n < from || n > to { from } else { n }
}
/// Days since 1970 as a year, a month and a day; and back.
pub fn date(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let d = z.rem_euclid(146_097);
    let y = (d - d / 1460 + d / 36_524 - d / 146_096) / 365;
    let n = d - (365 * y + y / 4 - y / 100);
    let m = (5 * n + 2) / 153;
    let month = if m < 10 { m + 3 } else { m - 9 };
    (y + era * 400 + (month <= 2) as i64, month as u32, (n - (153 * m + 2) / 5 + 1) as u32)
}
fn days(y: i64, m: i64, d: i64) -> i64 {
    let y = y - (m <= 2) as i64;
    let n = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
    let e = y.rem_euclid(400);
    y.div_euclid(400) * 146_097 + e * 365 + e / 4 - e / 100 + n - 719_468
}

impl Rtc {
    pub fn new(base: i64) -> Rtc {
        Rtc { base, status: 0x40, minute: i64::MIN, ..Rtc::default() }
    }
    fn seconds(&self, now: u64) -> i64 {
        self.base + (now / HZ) as i64
    }
    pub fn time(&self, now: u64) -> [u8; 7] {
        let t = self.seconds(now);
        let (day, s) = (t.div_euclid(86_400), t.rem_euclid(86_400) as u32);
        let (y, m, d) = date(day);
        let hour = s / 3600;
        // (The top bit's the afternoon, on either sort of clock.)
        let h = if self.status & 0x40 != 0 { bcd(hour) } else { bcd(hour % 12) } | if hour >= 12 { 0x80 } else { 0 };
        [bcd(y.rem_euclid(100) as u32), bcd(m), bcd(d), (day + 4).rem_euclid(7) as u8, h, bcd(s / 60 % 60), bcd(s % 60)]
    }
    fn set(&mut self, now: u64, from: usize) {
        let mut v = self.time(now);
        v[from..].copy_from_slice(&self.bytes[..7 - from]);
        let hour = if self.status & 0x40 != 0 { plain(v[4] & 0x3F, 0, 23) } else { plain(v[4] & 0x1F, 0, 11) + if v[4] & 0x80 != 0 { 12 } else { 0 } };
        let day = days(2000 + plain(v[0], 0, 99), plain(v[1], 1, 12), plain(v[2], 1, 31));
        self.base = day * 86_400 + hour * 3600 + plain(v[5], 0, 59) * 60 + plain(v[6], 0, 59) - (now / HZ) as i64;
        self.minute = i64::MIN;
    }

    // MARK: The mapper's side

    pub fn read(&mut self, port: u16, now: u64) -> u8 {
        self.run(now);
        if port & 1 == 0 {
            return self.command | (self.ready as u8) << 7;
        }
        let v = self.data;
        self.ready = false;
        if self.command & 0x11 == 0x11 {
            self.next(now);
        }
        v
    }
    pub fn peek(&self, port: u16) -> u8 {
        if port & 1 == 0 { self.command | (self.ready as u8) << 7 } else { self.data }
    }
    pub fn write(&mut self, port: u16, v: u8, now: u64) {
        self.run(now);
        if port & 1 != 0 {
            self.data = v;
            self.ready = false;
            if self.command & 0x11 == 0x10 {
                self.next(now);
            }
            return;
        }
        self.command = v & 0x1F;
        self.ready = false;
        self.moving = false;
        let Some(length) = LENGTHS.get((self.command as usize).wrapping_sub(16)) else { return };
        self.at = 0;
        match self.command {
            0x13 => self.bytes[0] = self.status,
            0x15 => self.bytes = self.time(now),
            0x17 => {
                let t = self.time(now);
                self.bytes[..3].copy_from_slice(&t[4..]);
            }
            0x19 | 0x1B => self.bytes = [0xFF; 7],
            _ => {}
        }
        // (The command itself has to go first.)
        self.moving = true;
        self.due = now + BYTE * if *length > 0 { 2 } else { 1 };
    }
    /// Another byte's on its way, if there's one to come.
    fn next(&mut self, now: u64) {
        if !self.moving {
            self.moving = true;
            self.due = now + BYTE;
        }
    }
    fn run(&mut self, now: u64) {
        if !self.moving || now < self.due {
            return;
        }
        self.moving = false;
        self.ready = true;
        let n = LENGTHS[(self.command & 15) as usize % 12];
        if n > 0 {
            let i = (self.at as usize).min(6);
            if self.command & 1 != 0 { self.data = self.bytes[i] } else { self.bytes[i] = self.data }
            self.at += 1;
        }
        if self.at < n {
            return;
        }
        match self.command {
            0x10 | 0x11 => {
                self.status = 0;
                self.alarm = [0, 0];
                self.told = false;
                self.base = days(2000, 1, 1) * 86_400 - (now / HZ) as i64;
            }
            0x12 => {
                self.status = self.bytes[0] & 0x6A;
                self.told = false;
                self.minute = i64::MIN;
            }
            0x14 => self.set(now, 0),
            0x16 => self.set(now, 4),
            0x18 => self.alarm = [self.bytes[0], self.bytes[1]],
            0x19 => self.alarm = [0xFF; 2],
            _ => {}
        }
        // Finished.
        self.command &= 15;
    }

    /// Whether it wants the program's attention, as of now.
    pub fn asks(&mut self, now: u64) -> bool {
        let (a, m, f) = (self.status & 0x20 != 0, self.status & 8 != 0, self.status & 2 != 0);
        let t = self.seconds(now);
        let minute = t.div_euclid(60);
        let new = minute != self.minute && self.minute != i64::MIN;
        self.minute = minute;
        match (a, m, f) {
            (true, false, false) => {
                let v = self.time(now);
                self.told |= v[4] == self.alarm[0] && v[5] == self.alarm[1] & 0x7F;
                self.told
            }
            (_, false, true) => {
                // Bits of how far into the second it is, whichever of them it's been told to look at.
                let part = (now % HZ * 32768 / HZ) as u16;
                let bits = u16::from_le_bytes(self.alarm);
                !part & bits & 0x7FFF == 0
            }
            (_, true, false) => {
                self.told |= new;
                self.told
            }
            (true, true, true) => t.rem_euclid(60) < 30,
            _ => false,
        }
    }

    /// What's kept with a saved game: how far out the clock is, and how it's set up.
    pub fn save(&self, time: i64) -> [u8; 12] {
        let mut v = [0; 12];
        v[..8].copy_from_slice(&(self.base - time).to_le_bytes());
        v[8] = self.status;
        v[9..11].copy_from_slice(&self.alarm);
        v
    }
    pub fn load(&mut self, v: &[u8], time: i64) {
        // (No clock's out by more than a couple of centuries.)
        self.base = time + i64::from_le_bytes(v[..8].try_into().unwrap()).clamp(-6_400_000_000, 6_400_000_000);
        self.status = v[8] & 0x6A;
        self.alarm = [v[9], v[10]];
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dates() {
        for (n, y, m, d) in [(0, 1970, 1, 1), (11_016, 2000, 2, 29), (11_017, 2000, 3, 1), (20_814, 2026, 12, 27)] {
            assert_eq!((date(n), days(y, m as i64, d as i64)), ((y, m, d), n));
        }
        let mut r = Rtc::new(11_016 * 86_400 + 13 * 3600 + 5 * 60 + 9);
        assert_eq!(r.time(0), [0, 2, 0x29, 2, 0x93, 5, 9]);
        // As a program does it: the first byte before the command, and the rest as they're wanted.
        let mut now = 1000;
        let set = [0x21, 0x12, 0x31, 5, 0x23, 0x59, 0x58];
        r.write(1, set[0], now);
        r.write(0, 0x14, now);
        for v in &set[1..] {
            while r.read(0, now) & 0x80 == 0 { now += 10 }
            assert_eq!(r.read(0, now) & 0x10, 0x10);
            r.write(1, *v, now);
        }
        while r.read(0, now) & 0x10 != 0 { now += 10 }
        assert_eq!(r.time(now + 2 * HZ), [0x22, 1, 1, 6, 0x00, 0, 0]);
        // And back.
        r.write(0, 0x17, now);
        let mut got = vec![];
        while r.read(0, now) & 0x90 != 0 && got.len() < 9 {
            if r.read(0, now) & 0x80 != 0 { got.push(r.read(1, now)) }
            now += 10;
        }
        assert_eq!(got, [0xA3, 0x59, 0x58]);
    }
}
