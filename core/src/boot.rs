//! What happens before a cartridge does, when the boot ROM's ours: it's in
//! `resources/boot`, and assembled the first time it's wanted. And what a new
//! console remembers of who owns it.

use crate::asm;
use crate::eeprom::Eeprom;
use crate::expr::Nothing;
use std::sync::OnceLock;

pub fn rom(color: bool) -> &'static [u8] {
    static R: [OnceLock<Vec<u8>>; 2] = [OnceLock::new(), OnceLock::new()];
    R[color as usize].get_or_init(|| {
        let text = format!("{}{}", if color { "%define COLOR\n" } else { "" }, include_str!("../../resources/boot/Boot.asm"));
        asm::assemble(&text, 0, &Nothing).unwrap_or_else(|e| panic!("Boot.asm: {e}")).image
    })
}

/// The owner's name is in letters of its own: a space, then figures, then these.
const LETTERS: &str = " 0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ♥♪+-?.";
const NAME: usize = 0x60;

/// The console's own memory, as it is with somebody's name in it.
pub fn owner(mono: bool) -> Eeprom {
    let mut e = Eeprom::new(if mono { 128 } else { 2048 }, false);
    e.data.fill(0);
    set_name(&mut e.data, "MACSWAN");
    // A birthday: the day the first of them was on sale. And nothing about them besides.
    e.data[0x70..0x76].copy_from_slice(&[0x19, 0x99, 0x03, 0x04, 0, 0]);
    // As loud as it goes, and plenty of contrast.
    if !mono { e.data[0x83] = 0x43 }
    e
}
pub fn set_name(data: &mut [u8], name: &str) {
    data[NAME..NAME + 16].fill(0);
    for (i, c) in name.to_uppercase().chars().take(16).enumerate() {
        data[NAME + i] = LETTERS.chars().position(|l| l == c).unwrap_or(0) as u8;
    }
}
pub fn name(data: &[u8]) -> String {
    data[NAME..NAME + 16].iter().map(|b| LETTERS.chars().nth(*b as usize).unwrap_or(' ')).collect::<String>().trim_end().into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn whose() {
        assert_eq!([rom(false).len(), rom(true).len()], [4096, 8192]);
        let mut e = owner(true);
        assert_eq!(name(&e.data), "MACSWAN");
        set_name(&mut e.data, "Bo ♥ 7");
        assert_eq!((name(&e.data).as_str(), &e.data[0x60..0x66]), ("BO ♥ 7", &[12, 25, 0, 37, 0, 8][..]));
    }
}
