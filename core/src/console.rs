//! The whole machine.

use crate::board::{Board, HZ};
use crate::cart::{Boot, Cart, Turn};
use crate::cpu::{Bus, Cpu};
use crate::state::{State, Sync};
use std::sync::Arc;

/// Why the machine stopped running.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Stop {
    /// It ran as long as it was asked to.
    Done,
    /// A frame finished.
    Frame,
    /// The debugger stopped it.
    Debugger,
}

/// Which console it is.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Model {
    /// The first, or the Color for what says it wants colour.
    #[default]
    Auto,
    /// The first: eight greys at a time.
    First,
    Color,
    /// The Color with a better panel, and some of its insides changed.
    Crystal,
    /// Benesse's Pocket Challenge V2: the first, for schoolwork.
    Challenge,
}
pub const MODELS: [(&str, Model); 5] = [("auto", Model::Auto), ("wonderswan", Model::First), ("color", Model::Color), ("crystal", Model::Crystal), ("pcv2", Model::Challenge)];
impl Model {
    pub fn mono(self) -> bool {
        matches!(self, Model::First | Model::Challenge)
    }
    pub fn name(self) -> &'static str {
        match self { Model::Color => "WonderSwan Color", Model::Crystal => "SwanCrystal", Model::Challenge => "Pocket Challenge V2", _ => "WonderSwan" }
    }
}

/// 2001-01-01: what time it is, if nobody says.
pub const TIME: i64 = 978_307_200;

/// How the console's set up.
#[derive(Clone)]
pub struct Setup {
    pub model: Model,
    /// How to turn its picture, or as the cartridge says.
    pub turn: Option<Turn>,
    /// Someone's own boot ROMs, for whichever console's to use instead of ours.
    pub boots: Vec<Arc<Boot>>,
    /// Whether it's got headphones in, for stereo and Hyper Voice.
    pub headphones: bool,
    /// What the time is when it's switched on, in seconds since 1970, where the user is.
    pub time: i64,
}
impl Default for Setup {
    fn default() -> Setup {
        Setup { model: Model::Auto, turn: None, boots: vec![], headphones: true, time: TIME }
    }
}

pub struct Console {
    pub cpu: Cpu,
    pub board: Board,
    pub setup: Setup,
}

const MAGIC: &[u8; 8] = b"MACSWAN\x01";
/// The magic, what it was running, and its boot ROM.
const HEAD: usize = 16;

impl Console {
    pub fn new(cart: Arc<Cart>, setup: Setup) -> Console {
        let mut c = Console { cpu: Cpu::default(), board: Self::board(&cart, &setup), setup };
        c.start();
        c
    }
    fn board(cart: &Arc<Cart>, s: &Setup) -> Board {
        let model = match s.model { Model::Auto => if cart.challenge { Model::Challenge } else if cart.color { Model::Color } else { Model::First }, m => m };
        let boot = s.boots.iter().find(|b| b.color() != model.mono()).cloned().unwrap_or_else(|| Arc::new(Boot::ours(!model.mono())));
        Board::new(cart.clone(), boot, model, s.turn.unwrap_or(cart.turn), s.headphones, s.time)
    }
    fn start(&mut self) {
        self.cpu.mono = self.board.mono();
        self.cpu.reset();
    }

    /// Off and on again. Saved games stay, and so do the buttons.
    pub fn power_cycle(&mut self) {
        let old = &mut self.board;
        // (The clock's gone on in the meantime.)
        let mut b = Self::board(&old.cart, &Setup { time: old.time + (old.now / HZ) as i64, ..self.setup.clone() });
        b.load_saved(&old.saved());
        b.written = old.written;
        b.own.data.copy_from_slice(&old.own.data);
        b.own.changed = old.own.changed;
        b.pad = old.pad.clone();
        b.sound.muted = old.sound.muted;
        b.display.hidden = old.display.hidden;
        b.display.log_changes = old.display.log_changes;
        self.board = b;
        self.start();
    }

    /// Starts from the beginning, with memory as it was: for whatever starts it to clear, if it does.
    pub fn reset(&mut self) {
        let ram = std::mem::take(&mut self.board.ram);
        self.power_cycle();
        self.board.ram = ram;
    }

    pub fn seconds(&self) -> f64 {
        self.board.now as f64 / HZ as f64
    }

    // MARK: Running

    /// One instruction, or an interrupt, or once round one that repeats.
    #[inline(always)]
    pub fn step(&mut self) {
        // (It can switch itself off, but only a person can switch it on.)
        if self.board.off { self.board.wait() } else { self.cpu.step(&mut self.board) }
    }

    /// Runs until `target`, in cycles since it was switched on, or until a frame finishes.
    pub fn run(&mut self, target: u64) -> Stop {
        while self.board.now < target {
            self.step();
            if self.board.display.frame_ready {
                self.board.display.frame_ready = false;
                return Stop::Frame;
            }
        }
        Stop::Done
    }

    /// Brings everything up to now, so the sound's all there to be taken.
    pub fn settle(&mut self) {
        self.board.settle();
    }
    /// Makes the picture be as it is this moment, for when it's stopped partway down one.
    pub fn compose(&mut self) {
        self.board.settle();
        self.board.display.finish();
    }
    pub fn take_audio(&mut self, into: &mut Vec<i16>) {
        into.append(&mut self.board.sound.output);
    }
    pub fn pc(&self) -> u32 {
        self.cpu.pc()
    }

    /// The picture, the right way up: how wide, how high, and its dots.
    pub fn picture(&self) -> (usize, usize, std::borrow::Cow<'_, [u32]>) {
        let (w, h, f) = (crate::display::WIDTH, crate::display::HEIGHT, &self.board.display.pixels);
        let at = |x: usize, y: usize| f[y * w + x];
        match self.board.turn {
            Turn::None => (w, h, f.as_slice().into()),
            Turn::Over => (w, h, f.iter().rev().copied().collect::<Vec<_>>().into()),
            Turn::Right => (h, w, (0..w * h).map(|i| at(i / h, h - 1 - i % h)).collect::<Vec<_>>().into()),
            Turn::Left => (h, w, (0..w * h).map(|i| at(w - 1 - i / h, i % h)).collect::<Vec<_>>().into()),
        }
    }

    // MARK: Save states

    fn sync(&mut self, s: &mut State) {
        self.cpu.sync(s);
        self.board.sync(s);
    }

    /// Everything but what's on the cartridge.
    pub fn save_state(&mut self) -> Vec<u8> {
        let mut s = State::saver();
        s.bytes(&mut MAGIC.clone());
        let mut ids = [self.board.cart.id, self.board.boot.crc];
        ids.sync(&mut s);
        self.shape().sync(&mut s);
        self.sync(&mut s);
        s.finish()
    }
    /// Which console it is, which a state only fits if it was the same.
    fn shape(&self) -> u8 {
        self.board.model as u8
    }

    /// Goes back to a saved state. If it can't, the machine's as it was.
    pub fn load_state(&mut self, data: &[u8]) -> Result<(), String> {
        let mut magic = [0u8; 8];
        let mut ids = [0u32; 2];
        let mut shape = 0u8;
        let mut s = State::loader(data);
        s.bytes(&mut magic);
        ids.sync(&mut s);
        shape.sync(&mut s);
        if &magic != MAGIC {
            return Err(if magic[..7] == MAGIC[..7] { "This state is from a different version of MacSwan.".into() } else { "This isn’t a MacSwan state.".into() });
        }
        if ids[0] != self.board.cart.id {
            return Err("This state was saved with a different game.".into());
        }
        if ids[1] != self.board.boot.crc {
            return Err("This state was saved with a different boot ROM.".into());
        }
        if shape != self.shape() {
            return Err("This state was saved on a different console.".into());
        }
        let before = self.save_state();
        self.sync(&mut s);
        if !s.complete() {
            let mut b = State::loader(&before[HEAD + 1..]);
            self.sync(&mut b);
            return Err("This state is damaged.".into());
        }
        self.board.display.finish();
        Ok(())
    }
}
