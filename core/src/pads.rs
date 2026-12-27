//! The buttons: two lots of four, X and Y, down the left, and A, B and Start.
//! Held upright the two lots are side by side, and everything's a quarter
//! turn round.

use crate::cart::Turn;
use crate::sync_fields;

/// In the order of the bits in `Pad::buttons`: the way they point is on the picture, whichever way up the console is.
/// The first four are what steers: the X buttons, or held upright the Ys.
pub const BUTTONS: [&str; 11] = ["up", "right", "down", "left", "up2", "right2", "down2", "left2", "a", "b", "start"];
pub const A: u16 = 0x100;
pub const B: u16 = 0x200;
pub const START: u16 = 0x400;

/// What's printed on the console, clockwise from the top of each lot.
const PRINTED: [&str; 8] = ["x1", "x2", "x3", "x4", "y1", "y2", "y3", "y4"];

fn turns(t: Turn) -> u32 {
    match t { Turn::None => 0, Turn::Right => 1, Turn::Over => 2, Turn::Left => 3 }
}

/// Buttons by name: which way they point on the picture, or what's printed on them.
pub fn named(names: &[&str], turn: Turn) -> Result<u16, String> {
    names.iter().try_fold(0, |v, n| {
        let l = n.to_lowercase();
        let bit = BUTTONS.iter().position(|b| *b == l).or_else(|| PRINTED.iter().position(|b| *b == l).map(|i| {
            let (lot, way) = (i / 4 ^ turn.upright() as usize, (i as u32 + turns(turn)) % 4);
            lot * 4 + way as usize
        }));
        bit.map(|i| v | 1 << i).ok_or(format!("“{n}” isn’t a button. They’re: {}; or what’s printed on them, {}.", BUTTONS.join(", "), PRINTED.join(", ")))
    })
}

#[derive(Clone, Default)]
pub struct Pad {
    /// What's held, with the console the way up that its picture's shown.
    pub buttons: u16,
}
sync_fields!(Pad { buttons });

impl Pad {
    /// X and Y as they're printed: a bit for each, 1 to 4, X first.
    pub fn printed(&self, turn: Turn) -> [u8; 2] {
        let n = turns(turn);
        let one = |lot: u32| {
            let way = (self.buttons >> (lot * 4) & 15) as u32;
            ((way << (4 - n) | way >> n) & 15) as u8
        };
        let (first, second) = (one(0), one(1));
        if turn.upright() { [second, first] } else { [first, second] }
    }
    /// What's in each of three rows, if it's asked for.
    pub fn rows(&self, which: u8, turn: Turn, challenge: bool) -> u8 {
        let bit = |b: u16, to: u8| if self.buttons & b != 0 { to } else { 0 };
        let rows = if challenge {
            // A plain pad, and more buttons with names: Pass and Clear, Circle, View and Escape.
            [bit(A, 8) | bit(0x10, 4) | bit(B, 1) | 2, bit(2, 8) | bit(0x20, 4) | bit(START, 1) | 2, bit(1, 8) | bit(4, 4) | bit(8, 1) | 2]
        } else {
            let [x, y] = self.printed(turn);
            [y, x, bit(START, 2) | bit(A, 4) | bit(B, 8)]
        };
        // (One of its wires is always on, which is how a program can tell.)
        (0..3).filter(|i| which >> i & 1 != 0).fold(if challenge { 2 } else { 0 }, |v, i| v | rows[i])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_way_up() {
        let p = |b| Pad { buttons: b };
        // Level, what steers is X.
        assert_eq!([1, 2, 4, 8].map(|b| p(b).printed(Turn::None)), [[1, 0], [2, 0], [4, 0], [8, 0]]);
        // With the console turned anticlockwise, so that its left's at the bottom, Y1 points left and Y2 up.
        assert_eq!([1, 2, 4, 8].map(|b| p(b).printed(Turn::Left)), [[0, 2], [0, 4], [0, 8], [0, 1]]);
        for t in [Turn::None, Turn::Left, Turn::Right, Turn::Over] {
            for (i, n) in PRINTED.iter().enumerate() {
                let b = named(&[n], t).unwrap();
                let [x, y] = p(b).printed(t);
                assert_eq!(x as u32 | (y as u32) << 4, 1 << i, "{n} {t:?}");
            }
        }
        assert_eq!((p(A).rows(4, Turn::Left, false), p(B | START).rows(7, Turn::None, false), p(START).rows(3, Turn::None, false)), (4, 10, 0));
        assert!(named(&["pause"], Turn::None).is_err());
    }
}
