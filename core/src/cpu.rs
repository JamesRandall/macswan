//! The V30MZ: NEC's quick 80186, with what it does when it isn't supposed to
//! be asked. How long things take is NEC's figures, put right by what's been
//! measured on a console: see `Cost` for the parts that aren't in a table.

use crate::sync_fields;

pub const CF: u16 = 1;
pub const PF: u16 = 4;
pub const AF: u16 = 0x10;
pub const ZF: u16 = 0x40;
pub const SF: u16 = 0x80;
pub const TF: u16 = 0x100;
pub const IF: u16 = 0x200;
pub const DF: u16 = 0x400;
pub const OF: u16 = 0x800;
/// Always read as set.
pub const FIXED: u16 = 0xF002;
const REAL: u16 = 0xFD5;
const SIGNS: u16 = CF | PF | AF | ZF | SF | OF;

pub const AX: usize = 0;
pub const CX: usize = 1;
pub const DX: usize = 2;
pub const BX: usize = 3;
pub const SP: usize = 4;
pub const BP: usize = 5;
pub const SI: usize = 6;
pub const DI: usize = 7;
pub const ES: usize = 0;
pub const CS: usize = 1;
pub const SS: usize = 2;
pub const DS: usize = 3;

/// What an interrupt costs on top of the instruction that asked for it.
const ENTRY: u32 = 32;
/// How many bytes ahead it gets.
const QUEUE: u32 = 16;

/// What it's plugged into. Memory's addressed by where it is, not by segments.
pub trait Bus {
    fn read8(&mut self, a: u32) -> u8;
    fn read16(&mut self, a: u32) -> u16;
    fn write8(&mut self, a: u32, v: u8);
    fn write16(&mut self, a: u32, v: u16);
    /// A byte of an instruction. (Its time's counted by `fetching`.)
    fn fetch(&mut self, a: u32) -> u8;
    /// Cycles to fetch two bytes of an instruction from somewhere.
    fn fetching(&self, a: u32) -> u32;
    fn in8(&mut self, port: u16) -> u8;
    fn in16(&mut self, port: u16) -> u16;
    fn out8(&mut self, port: u16, v: u8);
    fn out16(&mut self, port: u16, v: u16);
    /// Time goes by.
    fn pass(&mut self, cycles: u32);
    /// Cycles data's had the bus for since this was last asked, and how many more that was than it would be from memory inside.
    fn used(&mut self) -> (u32, u32);
    /// Nothing happens until something does.
    fn wait(&mut self);
    fn irq(&self) -> bool;
    fn nmi(&self) -> bool;
    /// Which vector the interrupt that's asking has.
    fn vector(&mut self) -> u8;
}

#[derive(Clone, Default)]
pub struct Cpu {
    /// AX, CX, DX, BX, SP, BP, SI, DI.
    pub r: [u16; 8],
    /// ES, CS, SS, DS.
    pub s: [u16; 4],
    pub ip: u16,
    pub f: u16,
    /// It's an ASWAN's, which leaves zero clear after multiplying.
    pub mono: bool,
    pub halted: bool,
    /// Part of the way through a repeated instruction.
    pub repeating: bool,
    /// Interrupts and traps that have to wait for another instruction: 1 for any, 2 for the maskable, 4 for the trap.
    hold: u8,
    /// An NMI's been taken, and the pin hasn't gone down since.
    nmi_seen: bool,
    /// Whether the last multiplications, of bytes and of words, didn't fit: some of dividing's flags are left over from them.
    over: [bool; 2],

    // Fetching ahead.
    /// Bytes that are waiting.
    queue: u32,
    /// Cycles towards the next two.
    part: u32,
    /// Free cycles since it last went somewhere, up to 3.
    since: u32,
    /// The last instruction changed these registers, and this one has.
    was: u8,
    wrote: u8,

    // For the debugger.
    pub instructions: u64,
    pub interrupts: u64,
    /// The last interrupt's vector.
    pub last: u8,
    /// Which of them it was asked for by something outside.
    pub outside: bool,

    // One instruction's.
    start: u16,
    /// A segment to use instead of the usual one, and what's before the instruction.
    over_seg: u8,
    rep: u8,
    prefixes: u8,
    extra: u32,
    /// Free cycles that have been counted already.
    gone: u32,
    ran: bool,
}
sync_fields!(Cpu { r, s, ip, f, mono, halted, repeating, hold, nmi_seen, over, queue, part, since, was, wrote, instructions, interrupts, last, outside });

/// Either end of an instruction: a register, or somewhere in memory.
#[derive(Clone, Copy)]
enum At {
    Reg(usize),
    Mem(u16, u16),
}

const fn parities() -> [u8; 256] {
    let mut t = [0; 256];
    let mut i = 0;
    while i < 256 {
        t[i] = if (i as u8).count_ones() & 1 == 0 { PF as u8 } else { 0 };
        i += 1;
    }
    t
}
static PARITY: [u8; 256] = parities();

#[inline(always)]
fn at(seg: u16, off: u16) -> u32 {
    (((seg as u32) << 4) + off as u32) & 0xF_FFFF
}

impl Cpu {
    pub fn reset(&mut self) {
        *self = Cpu { mono: self.mono, instructions: self.instructions, interrupts: self.interrupts, ..Cpu::default() };
        self.s[CS] = 0xFFFF;
        self.f = FIXED;
    }
    /// Where the next instruction is.
    pub fn pc(&self) -> u32 {
        at(self.s[CS], self.ip)
    }
    /// It isn't at the start of an instruction, but in the middle of one, or stopped until something happens.
    pub fn busy(&self) -> bool {
        self.halted || self.repeating
    }
    /// It's been put somewhere else, so whatever it was in the middle of doesn't matter.
    pub fn moved(&mut self) {
        (self.halted, self.repeating) = (false, false);
        (self.queue, self.part, self.since) = (2, 0, 0);
    }

    // MARK: Registers

    #[inline(always)]
    fn get8(&self, n: usize) -> u8 {
        if n < 4 { self.r[n] as u8 } else { (self.r[n - 4] >> 8) as u8 }
    }
    #[inline(always)]
    fn set8(&mut self, n: usize, v: u8) {
        self.wrote |= 1 << (n & 3);
        if n < 4 { self.r[n] = self.r[n] & 0xFF00 | v as u16 } else { self.r[n - 4] = self.r[n - 4] & 0xFF | (v as u16) << 8 }
    }
    #[inline(always)]
    fn set16(&mut self, n: usize, v: u16) {
        self.wrote |= 1 << n;
        self.r[n] = v;
    }
    #[inline(always)]
    fn flag(&mut self, f: u16, on: bool) {
        self.f = if on { self.f | f } else { self.f & !f };
    }
    #[inline(always)]
    pub fn set_flags(&mut self, v: u16) {
        self.f = v & REAL | FIXED;
    }

    // MARK: Memory

    #[inline(always)]
    fn read(&mut self, b: &mut impl Bus, seg: u16, off: u16, w: bool) -> u16 {
        if !w {
            b.read8(at(seg, off)) as u16
        } else if off == 0xFFFF {
            b.read8(at(seg, off)) as u16 | (b.read8(at(seg, 0)) as u16) << 8
        } else {
            b.read16(at(seg, off))
        }
    }
    #[inline(always)]
    fn write(&mut self, b: &mut impl Bus, seg: u16, off: u16, v: u16, w: bool) {
        if !w {
            b.write8(at(seg, off), v as u8);
        } else if off == 0xFFFF {
            b.write8(at(seg, off), v as u8);
            b.write8(at(seg, 0), (v >> 8) as u8);
        } else {
            b.write16(at(seg, off), v);
        }
    }
    #[inline(always)]
    fn load(&mut self, b: &mut impl Bus, a: At, w: bool) -> u16 {
        match a {
            At::Reg(n) => if w { self.r[n] } else { self.get8(n) as u16 },
            At::Mem(s, o) => self.read(b, s, o, w),
        }
    }
    #[inline(always)]
    fn store(&mut self, b: &mut impl Bus, a: At, v: u16, w: bool) {
        match a {
            At::Reg(n) => if w { self.set16(n, v) } else { self.set8(n, v as u8) },
            At::Mem(s, o) => self.write(b, s, o, v, w),
        }
    }
    #[inline(always)]
    fn push(&mut self, b: &mut impl Bus, v: u16) {
        self.r[SP] = self.r[SP].wrapping_sub(2);
        self.write(b, self.s[SS], self.r[SP], v, true);
    }
    #[inline(always)]
    fn pop(&mut self, b: &mut impl Bus) -> u16 {
        let v = self.read(b, self.s[SS], self.r[SP], true);
        self.r[SP] = self.r[SP].wrapping_add(2);
        v
    }
    #[inline(always)]
    fn byte(&mut self, b: &mut impl Bus) -> u8 {
        let v = b.fetch(at(self.s[CS], self.ip));
        self.ip = self.ip.wrapping_add(1);
        v
    }
    #[inline(always)]
    fn word(&mut self, b: &mut impl Bus) -> u16 {
        self.byte(b) as u16 | (self.byte(b) as u16) << 8
    }
    #[inline(always)]
    fn imm(&mut self, b: &mut impl Bus, w: bool) -> u16 {
        if w { self.word(b) } else { self.byte(b) as u16 }
    }
    #[inline(always)]
    fn segment(&self, usual: usize) -> u16 {
        self.s[if self.over_seg < 4 { self.over_seg as usize } else { usual }]
    }

    /// The operand a ModR/M byte's for, and what working out where that is costs.
    #[inline(always)]
    fn operand(&mut self, b: &mut impl Bus, m: u8) -> At {
        if m >= 0xC0 { At::Reg(m as usize & 7) } else { self.address(b, m) }
    }
    fn address(&mut self, b: &mut impl Bus, m: u8) -> At {
        let r = &self.r;
        let rm = m & 7;
        if m >= 0xC0 {
            // (The ones that should be registers, for instructions that only go with memory, are more pairs.)
            let (x, y, s) = [(BX, AX, DS), (BX, CX, DS), (BP, DX, SS), (BP, BX, SS), (SI, SP, DS), (DI, BP, DS), (BP, SI, SS), (BX, DI, DS)][rm as usize];
            return At::Mem(self.segment(s), r[x].wrapping_add(r[y]));
        }
        let (base, s) = match rm {
            0 => (r[BX].wrapping_add(r[SI]), DS),
            1 => (r[BX].wrapping_add(r[DI]), DS),
            2 => (r[BP].wrapping_add(r[SI]), SS),
            3 => (r[BP].wrapping_add(r[DI]), SS),
            4 => (r[SI], DS),
            5 => (r[DI], DS),
            6 if m < 0x40 => (0, DS),
            6 => (r[BP], SS),
            _ => (r[BX], DS),
        };
        self.extra = match rm {
            0..=3 => 2,
            6 if m < 0x40 => 0,
            // It isn't ready if it's only just been changed.
            _ => (self.was >> [SI, DI, BP, BX][rm as usize - 4] & 1) as u32,
        };
        let by = match m >> 6 {
            0 if rm == 6 => self.word(b),
            0 => 0,
            1 => self.byte(b) as i8 as u16,
            _ => self.word(b),
        };
        At::Mem(self.segment(s), base.wrapping_add(by))
    }

    // MARK: Arithmetic

    #[inline(always)]
    fn szp(&self, v: u16, w: bool) -> u16 {
        PARITY[v as u8 as usize] as u16 | if v == 0 { ZF } else { 0 } | if v >> (if w { 15 } else { 7 }) & 1 != 0 { SF } else { 0 }
    }
    #[inline(always)]
    fn result(&mut self, v: u16, w: bool, more: u16) {
        self.f = self.f & !SIGNS | self.szp(v, w) | more;
    }
    #[inline(always)]
    fn add(&mut self, a: u16, c: u16, carry: u16, w: bool) -> u16 {
        let (bits, top) = if w { (0xFFFF, 0x8000) } else { (0xFF, 0x80) };
        let sum = a as u32 + c as u32 + carry as u32;
        let v = sum as u16 & bits;
        let more = if sum > bits as u32 { CF } else { 0 } | (a ^ c ^ v) & AF | if (a ^ v) & (c ^ v) & top != 0 { OF } else { 0 };
        self.result(v, w, more);
        v
    }
    #[inline(always)]
    fn sub(&mut self, a: u16, c: u16, borrow: u16, w: bool) -> u16 {
        let (bits, top) = if w { (0xFFFF, 0x8000) } else { (0xFF, 0x80) };
        let v = a.wrapping_sub(c).wrapping_sub(borrow) & bits;
        let more = if (a as u32) < c as u32 + borrow as u32 { CF } else { 0 } | (a ^ c ^ v) & AF | if (a ^ c) & (a ^ v) & top != 0 { OF } else { 0 };
        self.result(v, w, more);
        v
    }
    /// The eight there are most of: add, or, adc, sbb, and, sub, xor, cmp.
    #[inline(always)]
    fn alu(&mut self, op: u8, a: u16, c: u16, w: bool) -> u16 {
        let carry = self.f & CF;
        match op & 7 {
            0 => self.add(a, c, 0, w),
            2 => self.add(a, c, carry, w),
            3 => self.sub(a, c, carry, w),
            5 | 7 => self.sub(a, c, 0, w),
            o => {
                let v = match o { 1 => a | c, 4 => a & c, _ => a ^ c };
                self.result(v, w, 0);
                v
            }
        }
    }
    fn shift(&mut self, op: u8, v: u16, count: u8, w: bool) -> u16 {
        let n = (count & 0x1F) as u32;
        let bits: u32 = if w { 16 } else { 8 };
        let mask = if w { 0xFFFF } else { 0xFFu32 };
        let mut c = self.f & CF != 0;
        let mut x = v as u32;
        match op & 7 {
            0 => {
                x = (x << (n % bits) | x >> (bits - n % bits)) & mask;
                if n > 0 { c = x & 1 != 0 }
            }
            1 => {
                x = (x >> (n % bits) | x << (bits - n % bits)) & mask;
                if n > 0 { c = x >> (bits - 1) & 1 != 0 }
            }
            2 => for _ in 0..n {
                let out = x >> (bits - 1) & 1 != 0;
                x = (x << 1 | c as u32) & mask;
                c = out;
            },
            3 => for _ in 0..n {
                let out = x & 1 != 0;
                x = x >> 1 | (c as u32) << (bits - 1);
                c = out;
            },
            4 => if n > 0 {
                let all = (x as u64) << n;
                c = all >> bits & 1 != 0;
                x = all as u32 & mask;
            },
            5 => if n > 0 {
                c = (x as u64) >> (n - 1) & 1 != 0;
                x = ((x as u64) >> n) as u32;
            },
            // (This one ought to be another way to say 4, but it only clears it.)
            6 => {
                x = 0;
                c = false;
            }
            _ => if n > 0 {
                let s = if w { v as i16 as i32 } else { v as i8 as i32 };
                c = s >> (n - 1) & 1 != 0;
                x = (s >> n) as u32 & mask;
            },
        }
        let top = x >> (bits - 1) & 1 != 0;
        // Whether the sign changed, which it works out however many it moved by.
        let o = if matches!(op & 7, 0 | 2 | 4 | 6) { top != c } else { top != (x >> (bits - 2) & 1 != 0) };
        let v = x as u16;
        if op & 4 != 0 { self.result(v, w, 0) }
        self.flag(CF, c);
        self.flag(OF, o);
        v
    }
    fn multiplied(&mut self, v: u32, over: bool, w: bool, signed: bool) {
        self.over[w as usize] = over;
        // (Words' is worked out for bytes too, as if what comes of it had a sign; which matters to a later division.)
        if !w { self.over[1] = !signed && v >= 0x8000 }
        self.f = self.f & !SIGNS | if over { CF | OF } else { 0 } | if signed || !self.mono { ZF } else { 0 };
    }
    fn multiply(&mut self, a: u16, c: u16, w: bool, signed: bool) -> u32 {
        let v = match (w, signed) {
            (false, false) => a as u8 as u32 * c as u8 as u32,
            (false, true) => (a as i8 as i32 * c as i8 as i32) as u16 as u32,
            (true, false) => a as u32 * c as u32,
            (true, true) => (a as i16 as i32 * c as i16 as i32) as u32,
        };
        let over = match (w, signed) {
            (false, false) => v > 0xFF,
            (false, true) => v as u16 as i16 != v as u8 as i8 as i16,
            (true, false) => v > 0xFFFF,
            (true, true) => v as i32 != v as u16 as i16 as i32,
        };
        self.multiplied(v, over, w, signed);
        v
    }
    /// What's left in the flags by dividing: some from the last multiplication.
    fn divided(&mut self, zero: bool, w: bool) {
        self.f = self.f & !SIGNS | if self.over[w as usize] { CF | OF } else { 0 } | if zero { ZF } else { 0 };
    }
    /// Gives whether it could be.
    fn divide(&mut self, by: u16, w: bool, signed: bool) -> bool {
        if !w {
            let n = self.r[AX];
            let d = by as u8 as u16;
            if !signed {
                if (n >> 8) >= d {
                    let near = |k: u16| n.wrapping_add((0x100 - d).wrapping_mul(k) << 6) & 0xFFC0 == 0;
                    let zero = if d == 0 { n & 0x3FC0 == 0 } else { near(1) || near(3) };
                    self.divided(zero, false);
                    return false;
                }
                let (q, r) = (n / d, n % d);
                self.divided(r == 0 && q & 1 != 0, false);
                self.set16(AX, r << 8 | q);
                return true;
            }
            let size = (n as i16).unsigned_abs();
            let d = (by as i8).unsigned_abs() as u16;
            if d == 0 && n == 0x8000 {
                self.set16(AX, 0x81);
                self.result(0x81, false, 0);
                return true;
            }
            if size >= d << 7 {
                let high = size >> 4;
                let near = |k: u16| {
                    let left = high.wrapping_sub(d.wrapping_mul(k));
                    left == 0 || left == (16 - k) << 8
                };
                let zero = if d == 0 { size & 0xFF0 == 0 } else { near(9) || near(11) || near(13) || near(15) };
                self.divided(zero, false);
                return false;
            }
            let (q, r) = ((size / d) as u8, (size % d) as u8);
            let q = if (n >> 8 ^ by) & 0x80 != 0 { q.wrapping_neg() } else { q };
            let r = if n & 0x8000 != 0 { r.wrapping_neg() } else { r };
            self.set16(AX, (r as u16) << 8 | q as u16);
            self.result(q as u16, false, 0);
            return true;
        }
        let n = (self.r[DX] as u32) << 16 | self.r[AX] as u32;
        if !signed {
            let d = by as u32;
            if n >> 16 >= d {
                let near = |k: u32| n.wrapping_add((0x1_0000 - d).wrapping_mul(k) << 14) & 0xFFFF_C000 == 0;
                let zero = if d == 0 { n & 0x3FFF_C000 == 0 } else { near(1) || near(3) };
                self.divided(zero, true);
                return false;
            }
            let (q, r) = (n / d, n % d);
            self.divided(r == 0 && q & 1 != 0, true);
            self.set16(AX, q as u16);
            self.set16(DX, r as u16);
            return true;
        }
        let size = (n as i32).unsigned_abs();
        let d = (by as i16).unsigned_abs() as u32;
        let (q, r) = if d == 0 && n == 0x8000_0000 {
            (0x8001, 0)
        } else if size >= d << 15 {
            let near = |k: u32| {
                let to = d.wrapping_mul(k) << 12;
                size & 0xFFFF_F000 == to || size & 0xFFFF_F000 == to.wrapping_sub(k << 28)
            };
            let zero = if d == 0 { size & 0x0FFF_F000 == 0 } else { near(9) || near(11) || near(13) || near(15) };
            self.divided(zero, true);
            return false;
        } else {
            let (q, r) = ((size / d) as u16, (size % d) as u16);
            (if (n >> 16 ^ by as u32) & 0x8000 != 0 { q.wrapping_neg() } else { q }, if n >> 31 != 0 { r.wrapping_neg() } else { r })
        };
        self.divided(r == 0 && q & 1 != 0, true);
        self.set16(AX, q);
        self.set16(DX, r);
        true
    }
    /// DAA and DAS.
    fn adjust(&mut self, down: bool) {
        let old = self.r[AX] as u8;
        let mut v = old;
        let mut more = self.f & (CF | AF);
        if old > 0x99 { more |= CF }
        if old & 15 > 9 { more |= AF }
        let by = if more & CF != 0 { 0x60 } else { 0 } + if more & AF != 0 { 6u8 } else { 0 };
        v = if down { v.wrapping_sub(by) } else { v.wrapping_add(by) };
        if (if down { (old ^ by) & (old ^ v) } else { (old ^ v) & (by ^ v) }) & 0x80 != 0 { more |= OF }
        self.set8(0, v);
        self.result(v as u16, false, more);
    }
    /// AAA and AAS.
    fn unpack(&mut self, down: bool) {
        let a = self.r[AX];
        if a & 15 > 9 || self.f & AF != 0 {
            let (h, l) = ((a >> 8) as u8, a as u8);
            let (h, l) = if down { (h.wrapping_sub(1), l.wrapping_sub(6)) } else { (h.wrapping_add(1), l.wrapping_add(6)) };
            self.set16(AX, (h as u16) << 8 | l as u16 & 15);
            self.f = self.f & !SIGNS | PF | AF | CF | ZF;
        } else {
            self.set16(AX, a & 0xFF0F);
            self.f = self.f & !SIGNS | PF | SF;
        }
    }

    // MARK: Going places

    /// It's gone somewhere else: what was fetched ahead is no use.
    #[inline(always)]
    fn jumped(&mut self, b: &impl Bus) {
        // (If it's had long enough to fill up, letting go of it all takes one more.)
        self.extra += (self.since >= 3) as u32 + (self.ip & 1) as u32 + b.fetching(self.pc()) - 1;
        self.queue = 4 - (self.ip & 1) as u32;
        self.part = 0;
        self.since = 0;
        self.ran = true;
    }
    #[inline(always)]
    fn branch(&mut self, b: &mut impl Bus, when: bool) -> u32 {
        let by = self.byte(b) as i8 as u16;
        if when {
            self.ip = self.ip.wrapping_add(by);
            self.jumped(b);
            4
        } else {
            1
        }
    }
    #[inline(always)]
    fn condition(&self, n: u8) -> bool {
        let f = self.f;
        let yes = match n >> 1 & 7 {
            0 => f & OF != 0,
            1 => f & CF != 0,
            2 => f & ZF != 0,
            3 => f & (CF | ZF) != 0,
            4 => f & SF != 0,
            5 => f & PF != 0,
            6 => (f & SF != 0) != (f & OF != 0),
            _ => f & ZF != 0 || (f & SF != 0) != (f & OF != 0),
        };
        yes != (n & 1 != 0)
    }
    fn far(&mut self, b: &impl Bus, seg: u16, off: u16) {
        (self.s[CS], self.ip) = (seg, off);
        self.jumped(b);
    }
    /// Through a vector to a handler.
    fn interrupt(&mut self, b: &mut impl Bus, vector: u8, outside: bool) {
        // (Where it's going is looked at first, in case the stack's on top of it.)
        let ip = b.read16(vector as u32 * 4);
        let cs = b.read16(vector as u32 * 4 + 2);
        self.push(b, self.f);
        self.f &= !(TF | IF);
        self.push(b, self.s[CS]);
        self.push(b, self.ip);
        self.far(b, cs, ip);
        self.interrupts += 1;
        (self.last, self.outside) = (vector, outside);
        self.hold = 0;
    }
    /// Flags from the stack: what they've just turned on has to wait.
    fn pop_flags(&mut self, b: &mut impl Bus) {
        let was = self.f;
        let v = self.pop(b);
        self.set_flags(v);
        let on = self.f & !was;
        self.hold |= if on & IF != 0 { 2 } else { 0 } | if on & TF != 0 { 4 } else { 0 };
    }

    // MARK: Running

    /// One instruction, an interrupt, one round of a repeated instruction, or a while of being halted.
    #[inline(always)]
    pub fn step(&mut self, b: &mut impl Bus) {
        self.extra = 0;
        let hold = std::mem::take(&mut self.hold);
        if hold != 1 {
            if !b.nmi() { self.nmi_seen = false }
            let irq = b.irq();
            if self.f & TF != 0 && hold & 4 == 0 && !self.halted && !self.repeating {
                return self.asked(b, 1, 33);
            }
            if b.nmi() && !self.nmi_seen {
                self.nmi_seen = true;
                return self.asked(b, 2, 33);
            }
            if irq && self.f & IF != 0 && hold & 2 == 0 {
                let v = b.vector();
                return self.asked(b, v, 40);
            }
            if self.halted {
                if irq {
                    // It carries on, even if it's not to be interrupted.
                    self.halted = false;
                    b.pass(3);
                } else {
                    b.wait();
                }
                return;
            }
        }
        self.was = std::mem::take(&mut self.wrote);
        self.start = self.ip;
        self.ran = false;
        self.gone = 0;
        self.over_seg = 4;
        self.rep = 0;
        self.prefixes = 0;
        let was = self.repeating;
        let op = loop {
            let op = self.byte(b);
            match op {
                0x26 | 0x2E | 0x36 | 0x3E => self.over_seg = op >> 3 & 3,
                0xF0 => {}
                0xF2 | 0xF3 => self.rep = op,
                _ => break op,
            }
            // (They can go on for ever, but there's an end to how long it'll be before anything else gets a look in.)
            self.prefixes = self.prefixes.saturating_add(1);
            if self.prefixes == 255 { break 0x90 }
        };
        let cost = self.execute(b, op) + self.extra + (self.prefixes as u32).saturating_sub(1);
        if !self.repeating { self.instructions += 1 }
        let (used, more) = b.used();
        let mut total = cost + more;
        if !self.ran && !was {
            // What it's read has to have come from somewhere.
            let length = self.ip.wrapping_sub(self.start) as u32;
            if length > self.queue {
                let each = b.fetching(self.pc());
                let n = (length - self.queue).div_ceil(2);
                total += (n * each).saturating_sub(self.part);
                self.queue += n * 2;
                self.part = 0;
            }
            self.queue -= length;
            let free = total.saturating_sub(used) + self.gone;
            self.since = (self.since + free).min(3);
            if self.queue < QUEUE {
                let each = b.fetching(self.pc());
                self.part += free;
                self.queue = (self.queue + self.part / each * 2).min(QUEUE);
                self.part %= each;
            }
        }
        b.pass(total);
    }
    /// Something other than an instruction wants it.
    fn asked(&mut self, b: &mut impl Bus, vector: u8, cost: u32) {
        (self.halted, self.repeating) = (false, false);
        self.interrupt(b, vector, true);
        let (_, more) = b.used();
        b.pass(cost + self.extra + more);
    }
    /// Time that has to go by before a port's looked at.
    #[inline(always)]
    fn before(&mut self, b: &mut impl Bus, cycles: u32) {
        let (used, more) = b.used();
        self.gone = cycles + more - used;
        b.pass(cycles + more);
    }

    /// Repeats what's after a REP. Gives what this round of it costs.
    fn string(&mut self, b: &mut impl Bus, op: u8) -> u32 {
        let first = !self.repeating;
        if self.rep != 0 && self.r[CX] == 0 {
            self.repeating = false;
            return 5;
        }
        let w = op & 1 != 0;
        let by = if w { 2 } else { 1 } as u16;
        let by = if self.f & DF != 0 { by.wrapping_neg() } else { by };
        let (src, si, di, es) = (self.segment(DS), self.r[SI], self.r[DI], self.s[ES]);
        let mut compares = false;
        let (cost, more) = match op & 0xFE {
            0x6C => {
                self.before(b, 4);
                let v = if w { b.in16(self.r[DX]) } else { b.in8(self.r[DX]) as u16 };
                self.write(b, es, di, v, w);
                (1, 1)
            }
            0x6E => {
                let v = self.read(b, src, si, w);
                self.before(b, 4);
                if w { b.out16(self.r[DX], v) } else { b.out8(self.r[DX], v as u8) }
                (1, 1)
            }
            0xA4 => {
                let v = self.read(b, src, si, w);
                self.write(b, es, di, v, w);
                (5, 2)
            }
            0xA6 => {
                let v = self.read(b, src, si, w);
                let to = self.read(b, es, di, w);
                self.sub(v, to, 0, w);
                compares = true;
                (6, 4)
            }
            0xAA => {
                self.write(b, es, di, self.r[AX], w);
                (3, 3)
            }
            0xAC => {
                let v = self.read(b, src, si, w);
                if w { self.set16(AX, v) } else { self.set8(0, v as u8) }
                (3, 3)
            }
            _ => {
                let to = self.read(b, es, di, w);
                self.sub(self.r[AX] & if w { 0xFFFF } else { 0xFF }, to, 0, w);
                compares = true;
                (4, 5)
            }
        };
        if matches!(op & 0xFE, 0x6E | 0xA4 | 0xA6 | 0xAC) { self.r[SI] = si.wrapping_add(by) }
        if !matches!(op & 0xFE, 0x6E | 0xAC) { self.r[DI] = di.wrapping_add(by) }
        if self.rep == 0 {
            return cost;
        }
        self.r[CX] = self.r[CX].wrapping_sub(1);
        self.repeating = self.r[CX] != 0 && !(compares && (self.f & ZF != 0) != (self.rep == 0xF3));
        if self.repeating { self.ip = self.start }
        cost + more + if first { 5 } else { 0 }
    }

    /// Everything after the prefixes. Gives how long it takes, if all's well.
    #[inline(always)]
    fn execute(&mut self, b: &mut impl Bus, op: u8) -> u32 {
        let w = op & 1 != 0;
        match op {
            0x00..=0x3F if op & 7 < 4 => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                let reg = m as usize >> 3 & 7;
                let mem = m < 0xC0;
                let r = if w { self.r[reg] } else { self.get8(reg) as u16 };
                let v = self.load(b, to, w);
                let kind = op >> 3 & 7;
                if op & 2 == 0 {
                    let v = self.alu(kind, v, r, w);
                    if kind == 7 { return if mem { 2 } else { 1 } }
                    self.store(b, to, v, w);
                    if mem { 3 } else { 1 }
                } else {
                    let v = self.alu(kind, r, v, w);
                    if kind != 7 { self.store(b, At::Reg(reg), v, w) }
                    if mem { 2 } else { 1 }
                }
            }
            0x00..=0x3F if op & 7 < 6 => {
                let v = self.imm(b, w);
                let v = self.alu(op >> 3, self.r[AX] & if w { 0xFFFF } else { 0xFF }, v, w);
                if op >> 3 != 7 { self.store(b, At::Reg(0), v, w) }
                1
            }
            0x06 | 0x0E | 0x16 | 0x1E => {
                self.push(b, self.s[op as usize >> 3]);
                2
            }
            0x07 | 0x17 | 0x1F => {
                self.s[op as usize >> 3] = self.pop(b);
                if op == 0x17 { self.hold = 1 }
                3
            }
            0x27 | 0x2F => {
                self.adjust(op == 0x2F);
                if op == 0x2F { 11 } else { 10 }
            }
            0x37 | 0x3F => {
                self.unpack(op == 0x3F);
                9
            }
            0x40..=0x4F => {
                let n = op as usize & 7;
                let c = self.f & CF;
                let v = if op < 0x48 { self.add(self.r[n], 1, 0, true) } else { self.sub(self.r[n], 1, 0, true) };
                self.f = self.f & !CF | c;
                self.set16(n, v);
                1
            }
            0x50..=0x57 => {
                self.r[SP] = self.r[SP].wrapping_sub(2);
                // (SP goes on as it is after that.)
                self.write(b, self.s[SS], self.r[SP], self.r[op as usize & 7], true);
                1
            }
            0x58..=0x5F => {
                let v = self.pop(b);
                self.set16(op as usize & 7, v);
                1
            }
            0x60 => {
                let sp = self.r[SP];
                for n in 0..8 { self.push(b, if n == SP { sp } else { self.r[n] }) }
                9
            }
            0x61 => {
                for n in (0..8).rev() {
                    let v = self.pop(b);
                    if n != SP { self.r[n] = v }
                }
                9
            }
            0x62 => {
                let m = self.byte(b);
                let At::Mem(s, o) = self.address(b, m) else { return 1 };
                self.extra = 0;
                let v = self.r[m as usize >> 3 & 7] as i16;
                let (low, high) = (self.read(b, s, o, true) as i16, self.read(b, s, o.wrapping_add(2), true) as i16);
                if v < low || v > high {
                    self.interrupt(b, 5, false);
                    return 21 + ENTRY;
                }
                14
            }
            0x68 => {
                let v = self.word(b);
                self.push(b, v);
                1
            }
            0x6A => {
                let v = self.byte(b) as i8 as u16;
                self.push(b, v);
                1
            }
            0x69 | 0x6B => {
                let m = self.byte(b);
                let from = self.operand(b, m);
                let v = self.load(b, from, true);
                let by = if w && op == 0x69 { self.word(b) } else { self.byte(b) as i8 as u16 };
                let v = self.multiply(v, by, true, true);
                self.set16(m as usize >> 3 & 7, v as u16);
                if m < 0xC0 { 4 } else { 3 }
            }
            0x6C..=0x6F | 0xA4..=0xA7 | 0xAA..=0xAF => self.string(b, op),
            0x70..=0x7F => self.branch(b, self.condition(op)),
            0x80..=0x83 => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                let v = self.load(b, to, w);
                let by = if op == 0x81 { self.word(b) } else if w { self.byte(b) as i8 as u16 } else { self.byte(b) as u16 };
                let kind = m >> 3 & 7;
                let v = self.alu(kind, v, by, w);
                if kind != 7 { self.store(b, to, v, w) }
                if m >= 0xC0 { 1 } else if kind == 7 { 2 } else { 3 }
            }
            0x84 | 0x85 => {
                let m = self.byte(b);
                let from = self.operand(b, m);
                let v = self.load(b, from, w);
                let r = self.load(b, At::Reg(m as usize >> 3 & 7), w);
                self.result(v & r, w, 0);
                if m < 0xC0 { 2 } else { 1 }
            }
            0x86 | 0x87 => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                let reg = At::Reg(m as usize >> 3 & 7);
                let (v, r) = (self.load(b, to, w), self.load(b, reg, w));
                self.store(b, to, r, w);
                self.store(b, reg, v, w);
                if m < 0xC0 { 5 } else { 3 }
            }
            0x88 | 0x89 => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                let v = self.load(b, At::Reg(m as usize >> 3 & 7), w);
                self.store(b, to, v, w);
                1
            }
            0x8A | 0x8B => {
                let m = self.byte(b);
                let from = self.operand(b, m);
                let v = self.load(b, from, w);
                self.store(b, At::Reg(m as usize >> 3 & 7), v, w);
                1
            }
            0x8C => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                self.store(b, to, self.s[m as usize >> 3 & 3], true);
                if m < 0xC0 { 3 } else { 1 }
            }
            0x8D => {
                let m = self.byte(b);
                if let At::Mem(_, o) = self.address(b, m) { self.set16(m as usize >> 3 & 7, o) }
                self.extra = (m < 0xC0 && m & 4 == 0) as u32;
                1
            }
            0x8E => {
                let m = self.byte(b);
                let from = self.operand(b, m);
                let v = self.load(b, from, true);
                let n = m as usize >> 3 & 3;
                self.s[n] = v;
                if n == SS { self.hold = 1 }
                // (Nothing says it can't be CS.)
                if n == CS { self.jumped(b) }
                if m < 0xC0 { 3 } else { 2 }
            }
            0x8F => {
                let m = self.byte(b);
                let v = self.pop(b);
                let to = self.operand(b, m);
                self.extra = self.extra.min(1);
                self.store(b, to, v, true);
                if m < 0xC0 { 3 } else { 1 }
            }
            0x90 => 1,
            0x91..=0x97 => {
                let n = op as usize & 7;
                let (a, v) = (self.r[AX], self.r[n]);
                self.set16(n, a);
                self.set16(AX, v);
                3
            }
            0x98 => {
                self.set16(AX, self.r[AX] as i8 as u16);
                1
            }
            0x99 => {
                self.set16(DX, if self.r[AX] & 0x8000 != 0 { 0xFFFF } else { 0 });
                1
            }
            0x9A => {
                let (o, s) = (self.word(b), self.word(b));
                self.push(b, self.s[CS]);
                self.push(b, self.ip);
                self.far(b, s, o);
                10
            }
            0x9B => 10,
            0x9C => {
                self.push(b, self.f);
                2
            }
            0x9D => {
                self.pop_flags(b);
                3
            }
            0x9E => {
                self.f = self.f & !0xFF | self.r[AX] >> 8 & (REAL & 0xFF) | FIXED;
                4
            }
            0x9F => {
                self.set8(4, self.f as u8);
                2
            }
            0xA0..=0xA3 => {
                let o = self.word(b);
                let at = At::Mem(self.segment(DS), o);
                if op < 0xA2 {
                    let v = self.load(b, at, w);
                    self.store(b, At::Reg(0), v, w);
                } else {
                    self.store(b, at, self.r[AX], w);
                }
                1
            }
            0xA8 | 0xA9 => {
                let v = self.imm(b, w);
                self.result(v & self.r[AX], w, 0);
                1
            }
            0xB0..=0xB7 => {
                let v = self.byte(b);
                self.set8(op as usize & 7, v);
                1
            }
            0xB8..=0xBF => {
                let v = self.word(b);
                self.set16(op as usize & 7, v);
                1
            }
            0xC0 | 0xC1 | 0xD0..=0xD3 => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                let v = self.load(b, to, w);
                let (n, cost) = match op {
                    0xC0 | 0xC1 => (self.byte(b), 3),
                    0xD0 | 0xD1 => (1, 1),
                    _ => (self.r[CX] as u8, 3),
                };
                let v = self.shift(m >> 3, v, n, w);
                self.store(b, to, v, w);
                cost + if m < 0xC0 { 2 } else { 0 }
            }
            0xC2 | 0xC3 => {
                let more = if op == 0xC2 { self.word(b) } else { 0 };
                self.ip = self.pop(b);
                self.r[SP] = self.r[SP].wrapping_add(more);
                self.jumped(b);
                6
            }
            0xC4 | 0xC5 => {
                let m = self.byte(b);
                let At::Mem(s, o) = self.address(b, m) else { return 1 };
                self.extra = if m >= 0xC0 { 2 } else { self.extra.min(1) };
                let v = self.read(b, s, o, true);
                self.s[if op == 0xC4 { ES } else { DS }] = self.read(b, s, o.wrapping_add(2), true);
                self.set16(m as usize >> 3 & 7, v);
                6
            }
            0xC6 | 0xC7 => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                let v = self.imm(b, w);
                self.store(b, to, v, w);
                1
            }
            0xC8 => {
                let (size, deep) = (self.word(b), self.byte(b) & 31);
                self.push(b, self.r[BP]);
                let frame = self.r[SP];
                for _ in 1..deep {
                    self.r[BP] = self.r[BP].wrapping_sub(2);
                    let v = self.read(b, self.s[SS], self.r[BP], true);
                    self.push(b, v);
                }
                if deep > 0 { self.push(b, frame) }
                self.set16(BP, frame);
                self.r[SP] = self.r[SP].wrapping_sub(size);
                match deep { 0 => 8, 1 => 14, n => 15 + n as u32 * 4 }
            }
            0xC9 => {
                self.r[SP] = self.r[BP];
                let v = self.pop(b);
                self.set16(BP, v);
                3
            }
            0xCA | 0xCB => {
                let more = if op == 0xCA { self.word(b) } else { 0 };
                let o = self.pop(b);
                let s = self.pop(b);
                self.r[SP] = self.r[SP].wrapping_add(more);
                self.far(b, s, o);
                if op == 0xCA { 9 } else { 8 }
            }
            0xCC => {
                self.interrupt(b, 3, false);
                9 + ENTRY
            }
            0xCD => {
                let n = self.byte(b);
                self.interrupt(b, n, false);
                10 + ENTRY
            }
            0xCE => {
                if self.f & OF == 0 { return 6 }
                self.interrupt(b, 4, false);
                13 + ENTRY
            }
            0xCF => {
                let o = self.pop(b);
                let s = self.pop(b);
                self.pop_flags(b);
                self.far(b, s, o);
                10
            }
            0xD4 => {
                let by = self.byte(b);
                let v = self.r[AX] as u8;
                if by == 0 {
                    self.divided(v < 0x40, false);
                    self.interrupt(b, 0, false);
                    return 16 + ENTRY;
                }
                self.set16(AX, ((v / by) as u16) << 8 | (v % by) as u16);
                self.result((v % by) as u16, false, 0);
                16
            }
            0xD5 => {
                let by = self.byte(b);
                let v = (self.r[AX] >> 8) * by as u16;
                self.over[1] = v >= 0x8000;
                let v = self.add(v & 0xFF, self.r[AX] & 0xFF, 0, false);
                self.set16(AX, v);
                6
            }
            0xD6 => {
                self.set8(0, if self.f & CF != 0 { 0xFF } else { 0 });
                8
            }
            0xD7 => {
                let o = self.r[BX].wrapping_add(self.r[AX] & 0xFF);
                let v = self.read(b, self.segment(DS), o, false);
                self.set8(0, v as u8);
                5
            }
            // For a chip that isn't there.
            0xD8..=0xDF => {
                let m = self.byte(b);
                if m < 0xC0 { self.address(b, m); }
                self.extra = 0;
                1
            }
            0xE0..=0xE2 => {
                self.r[CX] = self.r[CX].wrapping_sub(1);
                let go = self.r[CX] != 0 && (op == 0xE2 || (self.f & ZF != 0) == (op == 0xE1));
                self.branch(b, go) + if op == 0xE2 { 1 } else { 2 }
            }
            0xE3 => self.branch(b, self.r[CX] == 0),
            0xE4..=0xE7 => {
                let port = self.byte(b) as u16;
                self.port(b, op, port, 6)
            }
            0xEC..=0xEF => {
                self.port(b, op, self.r[DX], 4)
            }
            0xE8 => {
                let by = self.word(b);
                self.push(b, self.ip);
                self.ip = self.ip.wrapping_add(by);
                self.jumped(b);
                5
            }
            0xE9 => {
                let by = self.word(b);
                self.ip = self.ip.wrapping_add(by);
                self.jumped(b);
                4
            }
            0xEA => {
                let (o, s) = (self.word(b), self.word(b));
                self.far(b, s, o);
                7
            }
            0xEB => self.branch(b, true),
            0xF4 => {
                self.halted = true;
                9
            }
            0xF5 => {
                self.f ^= CF;
                4
            }
            0xF6 | 0xF7 => {
                let m = self.byte(b);
                let to = self.operand(b, m);
                let mem = (m < 0xC0) as u32;
                let v = self.load(b, to, w);
                match m >> 3 & 7 {
                    0 => {
                        let by = self.imm(b, w);
                        self.result(v & by, w, 0);
                        1 + mem
                    }
                    // (Nobody's said what this is. It doesn't do anything.)
                    1 => {
                        self.extra = 0;
                        1
                    }
                    2 => {
                        self.store(b, to, !v, w);
                        1 + mem * 2
                    }
                    3 => {
                        let v = self.sub(0, v, 0, w);
                        self.store(b, to, v, w);
                        1 + mem * 2
                    }
                    k @ (4 | 5) => {
                        let v = self.multiply(self.r[AX], v, w, k == 5);
                        self.set16(AX, v as u16);
                        if w { self.set16(DX, (v >> 16) as u16) }
                        3 + mem
                    }
                    k => {
                        if !self.divide(v, w, k == 7) {
                            self.interrupt(b, 0, false);
                            return if k == 7 { 19 } else { 16 } + mem + ENTRY;
                        }
                        mem + match (k, w) { (6, false) => 15, (6, true) => 23, (_, false) => 17, _ => 24 }
                    }
                }
            }
            0xF8 | 0xF9 => {
                self.flag(CF, op == 0xF9);
                4
            }
            0xFA => {
                self.flag(IF, false);
                4
            }
            0xFB => {
                if self.f & IF == 0 { self.hold |= 2 }
                self.flag(IF, true);
                4
            }
            0xFC | 0xFD => {
                self.flag(DF, op == 0xFD);
                4
            }
            0xFE | 0xFF => {
                let m = self.byte(b);
                let mem = (m < 0xC0) as u32;
                match m >> 3 & 7 {
                    k @ (0 | 1) => {
                        let to = self.operand(b, m);
                        let v = self.load(b, to, w);
                        let c = self.f & CF;
                        let v = if k == 0 { self.add(v, 1, 0, w) } else { self.sub(v, 1, 0, w) };
                        self.f = self.f & !CF | c;
                        self.store(b, to, v, w);
                        1 + mem * 2
                    }
                    k @ (2 | 4) => {
                        let from = self.operand(b, m);
                        let to = self.load(b, from, true);
                        if k == 2 { self.push(b, self.ip) }
                        self.ip = to;
                        self.jumped(b);
                        if k == 2 { 5 + mem } else { 4 + mem * 2 }
                    }
                    k @ (3 | 5) => {
                        let At::Mem(s, o) = self.address(b, m) else { return 1 };
                        // (Where it's to come back to goes on the stack before where it's going's looked at: a V30 does it the other way round.)
                        if k == 3 {
                            self.push(b, self.s[CS]);
                            self.push(b, self.ip);
                        }
                        let ip = self.read(b, s, o, true);
                        let cs = self.read(b, s, o.wrapping_add(2), true);
                        self.far(b, cs, ip);
                        if k == 3 { 12 } else { 10 }
                    }
                    6 => {
                        let from = self.operand(b, m);
                        if let At::Reg(SP) = from {
                            self.r[SP] = self.r[SP].wrapping_sub(2);
                            self.write(b, self.s[SS], self.r[SP], self.r[SP], true);
                            return 1;
                        }
                        let v = self.load(b, from, true);
                        self.push(b, v);
                        1 + mem
                    }
                    _ => {
                        self.operand(b, m);
                        self.extra = 0;
                        1
                    }
                }
            }
            // Everything else does nothing, a byte at a time.
            _ => 1,
        }
    }
    /// IN and OUT, from the opcode.
    #[inline(always)]
    /// (It's looked at a cycle sooner than it's written to.) Gives what's left to go by.
    fn port(&mut self, b: &mut impl Bus, op: u8, port: u16, wait: u32) -> u32 {
        let reads = (op & 2 == 0) as u32;
        self.before(b, wait - reads);
        match op & 3 {
            0 => {
                let v = b.in8(port);
                self.set8(0, v);
            }
            1 => {
                let v = b.in16(port);
                self.set16(AX, v);
            }
            2 => b.out8(port, self.r[AX] as u8),
            _ => b.out16(port, self.r[AX]),
        }
        1 + reads
    }
}
