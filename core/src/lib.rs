//! A WonderSwan, in any of its colours: no windows, clocks or threads. The
//! same things done to it at the same times always have the same results.

#![allow(clippy::precedence)]

pub mod asm;
pub mod board;
pub mod boot;
pub mod cart;
pub mod console;
pub mod cpu;
pub mod debug;
pub mod disasm;
pub mod display;
pub mod eeprom;
pub mod elf;
pub mod expr;
pub mod inspect;
pub mod names;
pub mod pads;
pub mod png;
pub mod preprocess;
pub mod rewind;
pub mod rtc;
pub mod session;
pub mod sound;
pub mod state;
pub mod symbols;

pub use console::{Console, Setup, Stop};
pub use session::Session;
