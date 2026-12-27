//! The processor and what's round it, by small programs made here. (The public suites are run by `examples/suites.rs`.)

use std::sync::Arc;
use swan_core::board::HZ;
use swan_core::console::Model;
use swan_core::expr::Nothing;
use swan_core::{asm, Console, Setup, Stop};

/// Something that runs and then stays where it is; with ds, es and ss at 0.
fn small(source: &str, header: &str, setup: Setup) -> Console {
    let text = format!("%include \"wonderswan.inc\"\n org 0\nstart:\n cli\n cld\n xor ax, ax\n mov ds, ax\n mov es, ax\n mov ss, ax\n mov sp, 2000h\n{source}\nstay: jmp stay\n header start, {header}\n");
    let p = asm::assemble_text(&text, std::path::Path::new("small.asm"), &Nothing).unwrap_or_else(|e| panic!("{e}"));
    let mut c = Console::new(Arc::new(p.cart().unwrap()), setup);
    // As far as it being the program's: what started it's been in memory, too.
    while c.board.system[0] & 1 == 0 || c.pc() < 0xF_0000 { c.step() }
    c.board.ram[0x400..0x500].fill(0);
    c
}
const MONO: &str = "FOR_MONO, LEVEL, NO_SAVE, NO_CLOCK";
const COLOR: &str = "FOR_COLOR, LEVEL, NO_SAVE, NO_CLOCK";
fn go(c: &mut Console, frames: u32) {
    for _ in 0..frames {
        while c.run(u64::MAX) != Stop::Frame {}
    }
    c.settle();
}
fn ran(source: &str, header: &str, frames: u32) -> Console {
    let mut c = small(source, header, Setup::default());
    go(&mut c, frames);
    c
}
fn word(c: &Console, a: usize) -> u16 {
    u16::from_le_bytes([c.board.ram[a], c.board.ram[a + 1]])
}

#[test]
fn sums() {
    let c = ran("
        mov ax, 7FFFh
        add ax, 1
        pushf
        pop word [400h]
        mov ax, 1234h
        mov bx, 56h
        mul bx
        mov [402h], ax
        mov [404h], dx
        mov ax, -1000
        cwd
        mov bx, 7
        idiv bx
        mov [406h], ax
        mov [408h], dx
        mov al, 38h
        add al, 45h
        daa
        mov [40Ah], al
        mov ax, 4C73h
        mov cl, 36          ; it only goes by the lowest five bits
        shl ax, cl
        mov [40Ch], ax
        mov al, 93
        aam
        mov [40Eh], ax
        mov si, 500h
        mov di, 600h
        mov word [si], 0BEEFh
        mov cx, 3
        rep movsb
        mov [410h], si
        mov [412h], cx
        enter 10, 0
        mov [414h], sp
        leave
        mov [416h], sp", MONO, 2);
    assert_eq!(word(&c, 0x400) & 0x8D5, 0x894, "overflow, sign, half and parity");
    assert_eq!((word(&c, 0x402) as u32 | (word(&c, 0x404) as u32) << 16, word(&c, 0x406) as i16, word(&c, 0x408) as i16), (0x1234 * 0x56, -142, -6));
    assert_eq!((c.board.ram[0x40A], word(&c, 0x40C), word(&c, 0x40E)), (0x83, 0xC730, 0x0903));
    assert_eq!((word(&c, 0x600), word(&c, 0x410), word(&c, 0x412), word(&c, 0x414), word(&c, 0x416)), (0xBEEF, 0x503, 0, 0x2000 - 12, 0x2000));
}

/// A V30MZ's own ways: what it does with instructions that aren't, and how long some of them take.
#[test]
fn its_own_ways() {
    let c = ran("
        stc
        db 0D6h             ; SALC: al is all carry
        mov [400h], al
        mov word [20h*4], 0
        mov bx, 1234h
        mov cx, 1
        db 0D1h, 0F3h       ; a shift that isn't one leaves nothing
        mov [402h], bx
        mov word [0], over  ; dividing by nothing
        mov [2], cs
        mov ax, 5
        xor bl, bl
        div bl
over:   pop ax
        mov [404h], ax
        mov word [406h], over", MONO, 2);
    assert_eq!((c.board.ram[0x400], word(&c, 0x402)), (0xFF, 0));
    assert_eq!(word(&c, 0x404), word(&c, 0x406), "it goes on from after it");
    // A thousand turns of a loop of one: five cycles each, and a fetch now and then.
    let mut c = small("mov cx, 1000\n mov al, 0\n out DISPLAY_CTRL, al\nagain: loop again\n mov byte [400h], 1", MONO, Setup::default());
    while c.cpu.r[1] != 1000 { c.step() }
    let from = c.board.now;
    while c.board.ram[0x400] == 0 { c.step() }
    let each = (c.board.now - from) as f64 / 1000.0;
    assert!((5.0..6.1).contains(&each), "{each}");
}

/// Interrupts come when they should: on a line, and from both timers.
#[test]
fn interrupts_and_timers() {
    let c = ran("
        mov word [80h+4*4], line
        mov [82h+4*4], cs
        mov word [80h+5*4], frames
        mov [82h+5*4], cs
        mov word [80h+7*4], lines
        mov [82h+7*4], cs
        mov al, 20h
        out INT_VECTOR, al
        mov al, 100
        out LINE_CMP, al
        mov ax, 10
        out HBL_TIMER, ax
        mov ax, 2
        out VBL_TIMER, ax
        mov al, 0Fh
        out TIMER_CTRL, al
        mov al, INT_LINE | INT_VBL_T | INT_HBL_T
        out INT_ENABLE, al
        sti
wait:   hlt
        jmp wait
line:   push ax
        in al, CUR_LINE
        mov [400h], al
        inc byte [401h]
        mov al, INT_LINE
        jmp done
frames: push ax
        inc byte [402h]
        mov al, INT_VBL_T
        jmp done
lines:  push ax
        inc word [404h]
        mov al, INT_HBL_T
done:   out INT_ACK, al
        pop ax
        iret", MONO, 62);
    assert_eq!(c.board.ram[0x400], 100);
    let (line, frames, lines) = (c.board.ram[0x401], c.board.ram[0x402], word(&c, 0x404));
    assert!((60..=62).contains(&line) && (29..=31).contains(&frames), "{line} {frames}");
    let want = 62.0 * c.board.display.lines() as f64 / 10.0;
    assert!((lines as f64 - want).abs() < 25.0, "{lines} {want}");
}

/// Colours, both ways of keeping tiles, windows and what's in front.
#[test]
fn the_picture() {
    let set = "
        mov al, 0E0h
        out SYSTEM_CTRL2, al
        mov word [0FE00h], 0123h
        mov word [0FE02h], 0F00h
        mov word [0FE20h+4], 00F0h
        mov word [0FF00h+6], 000Fh
        mov al, 32h
        out SCR_BASE, al            ; screen 1 at 1000h, and 2 at 1800h
        mov di, 4020h               ; tile 1 is all 1s, 2 is 2s, 3 is 3s
        mov ax, 1111h
        mov cx, 16
        rep stosw
        mov ax, 2222h
        mov cx, 16
        rep stosw
        mov ax, 3333h
        mov cx, 16
        rep stosw
        mov word [1000h], 1
        mov word [1002h], 1
        mov word [1802h], 2 | 1 << 9
        mov word [1804h], 2 | 1 << 9
        mov word [0E00h], 3         ; a sprite behind screen 2, over the last of screen 1 and past it
        mov word [0E02h], 1000h | 0
        mov word [0E04h], 3 | 2000h ; and one in front
        mov word [0E06h], 1800h | 0
        mov al, 7
        out SPR_BASE, al
        mov ax, 0200h
        out SPR_FIRST, ax
        mov al, 1
        out LCD_CTRL, al
";
    let row = |c: &Console| [0, 8, 12, 16, 20, 24, 28, 40].map(|x| c.board.display.pixels[x] & 0xFF_FFFF);
    let (back, red, green, blue) = (0x33_2211, 0xFF, 0xFF00, 0xFF_0000);
    let c = ran(&format!("{set} mov al, 7\n out DISPLAY_CTRL, al"), COLOR, 4);
    assert_eq!(row(&c), [red, green, green, green, green, blue, blue, back]);
    // Screen 2 only inside its window, and then only outside it.
    let window = "mov ax, 0\n out SCR2_WIN_X1, ax\n mov ax, 080Bh\n out SCR2_WIN_X2, ax\n";
    let c = ran(&format!("{set}{window} mov al, 23h\n out DISPLAY_CTRL, al"), COLOR, 4);
    assert_eq!(row(&c), [red, green, red, back, back, back, back, back]);
    let c = ran(&format!("{set}{window} mov al, 33h\n out DISPLAY_CTRL, al"), COLOR, 4);
    assert_eq!(row(&c), [red, red, green, green, green, back, back, back]);
    // Thirty-two to a line, and no more.
    let c = ran(&format!("{set}
        mov di, 0E00h
        mov cx, 40
        mov dl, 0
more:   mov ax, 3 | 2000h
        stosw
        mov ax, 0
        mov ah, dl
        stosw
        add dl, 5
        loop more
        mov ax, 2800h
        out SPR_FIRST, ax
        mov al, 4
        out DISPLAY_CTRL, al"), COLOR, 4);
    let p = |x: usize| c.board.display.pixels[x] & 0xFF_FFFF;
    assert_eq!((p(0), p(31 * 5 + 7), p(31 * 5 + 8)), (blue, blue, back));
    // Greys, on the first: pools of shades, and palettes of those.
    let c = ran("
        mov ax, 7530h
        out LCD_SHADE_01, ax
        mov ax, 0FDB9h
        out LCD_SHADE_45, ax
        mov ax, 0070h
        out SCR_PAL_0, ax
        mov al, 32h
        out SCR_BASE, al
        mov di, 2010h
        mov ax, 00FFh
        mov cx, 8
        rep stosw
        mov word [1000h], 1
        mov al, 1
        out DISPLAY_CTRL, al
        out LCD_CTRL, al", MONO, 4);
    assert_eq!([c.board.display.pixels[0], c.board.display.pixels[8]].map(|p| p & 255), [0, 255]);
}

/// How often what's heard on each side goes up through its middle in a second, and how loud it is.
fn heard(c: &mut Console, n: u32) -> [(f64, f64); 2] {
    go(c, 10);
    c.board.sound.output.clear();
    go(c, n);
    let out = std::mem::take(&mut c.board.sound.output);
    [0, 1].map(|side| {
        let v: Vec<f64> = out.iter().skip(side).step_by(2).map(|s| *s as f64).collect();
        let mean = v.iter().sum::<f64>() / v.len() as f64;
        let loud = (v.iter().map(|x| (x - mean).powi(2)).sum::<f64>() / v.len() as f64).sqrt();
        let (mut up, mut n) = (false, 0);
        for x in &v {
            if !up && x - mean > loud / 3.0 {
                up = true;
                n += 1;
            } else if x - mean < -loud / 3.0 {
                up = false;
            }
        }
        (n as f64 * 48000.0 / v.len() as f64, loud)
    })
}
const TONE: &str = "
        mov di, 0DC0h
        mov ax, 0FFFFh
        mov cx, 4
        rep stosw
        xor ax, ax
        mov cx, 28
        rep stosw
        mov al, 37h
        out SOUND_WAVE_BASE, al
        mov ax, 2048 - 218          ; 96000 over 218 is 440
        out SOUND_FREQ_CH1, ax
        mov al, 0F5h
        out SOUND_VOL_CH1, al
        mov al, 9
        out SOUND_OUT_CTRL, al
        mov al, 1
        out SOUND_CH_CTRL, al
";
#[test]
fn tones() {
    let [l, r] = heard(&mut small(TONE, MONO, Setup::default()), 60);
    assert!((l.0 - 440.4).abs() < 2.0 && (l.1 / r.1 - 3.0).abs() < 0.05, "{l:?} {r:?}");
    // Its own speaker's only one, and has them both.
    let [a, b] = heard(&mut small(TONE, MONO, Setup { headphones: false, ..Setup::default() }), 60);
    assert!(a == b && (a.0 - l.0).abs() < 2.0 && a.1 > 100.0, "{a:?} {b:?}");
    let [n, _] = heard(&mut small(&format!("{TONE} mov al, 0\n out SOUND_CH_CTRL, al"), MONO, Setup::default()), 20);
    assert!(n.1 < 1.0);
}

/// The Color's copiers: one that stops everything, and one that feeds the sound.
#[test]
fn copiers() {
    let copy = "
        mov word [500h], 1234h
        mov word [502h], 5678h
        mov ax, 500h
        out GDMA_SOURCE_L, ax
        xor ax, ax
        out GDMA_SOURCE_H, ax
        mov ax, 700h
        out GDMA_DEST, ax
        mov ax, 4
        out GDMA_LENGTH, ax
        mov al, 80h
        out GDMA_CTRL, al
        in ax, GDMA_DEST
        mov [400h], ax";
    let color = "mov al, 80h\n out SYSTEM_CTRL2, al\n";
    let c = ran(&format!("{color}{copy}"), COLOR, 2);
    assert_eq!((word(&c, 0x700), word(&c, 0x702), word(&c, 0x400)), (0x1234, 0x5678, 0x704));
    let c = ran(copy, MONO, 2);
    assert_eq!(word(&c, 0x700), 0, "the first hasn't one");
    // A square wave as samples: 32 of them, 12000 a second, over and over.
    let mut c = small(&format!("{color}
        mov di, 600h
        mov ax, 0F0F0h
        mov cx, 8
        rep stosw
        mov ax, 1010h
        mov cx, 8
        rep stosw
        mov ax, 600h
        out SDMA_SOURCE_L, ax
        mov ax, 32
        out SDMA_LENGTH_L, ax
        xor ax, ax
        out SDMA_SOURCE_H, al
        out SDMA_LENGTH_H, al
        mov al, 0Fh
        out SOUND_VOICE_CTRL, al
        mov al, 9
        out SOUND_OUT_CTRL, al
        mov al, 22h
        out SOUND_CH_CTRL, al
        mov al, 8Ah
        out SDMA_CTRL, al"), COLOR, Setup::default());
    let [l, _] = heard(&mut c, 60);
    assert!((l.0 - 375.0).abs() < 3.0 && l.1 > 100.0, "{l:?}");
}

/// Which console it is can be told by the programs on it.
#[test]
fn which_console() {
    let source = "
        in al, SYSTEM_CTRL1
        mov [400h], al
        mov al, 80h
        out SYSTEM_CTRL2, al
        mov ax, 0F00h
        mov ds, ax
        mov byte [0], 77h           ; at F000h, which the first has nothing at
        xor ax, ax
        mov ds, ax";
    let on = |model| {
        let mut c = small(source, MONO, Setup { model, ..Setup::default() });
        go(&mut c, 2);
        (c.board.ram[0x400] & 2 != 0, c.board.color(), c.board.peek8(0xF000) == 0x77)
    };
    assert_eq!([Model::Auto, Model::First, Model::Color, Model::Crystal].map(on), [(false, false, false), (false, false, false), (true, true, true), (true, true, true)]);
}

/// The buttons as programs read them, and the interrupt when one's pressed.
#[test]
fn buttons() {
    let mut c = small("
        mov word [80h+4], pressed
        mov [82h+4], cs
        mov al, 20h
        out INT_VECTOR, al
        mov al, INT_KEY
        out INT_ENABLE, al
        mov al, 70h
        out KEYPAD, al
        sti
wait:   hlt
        jmp wait
pressed:
        inc byte [400h]
        mov al, 40h
        out KEYPAD, al
        in al, KEYPAD
        mov [401h], al
        mov al, 70h
        out KEYPAD, al
        mov al, INT_KEY
        out INT_ACK, al
        iret", MONO, Setup::default());
    go(&mut c, 3);
    assert_eq!(c.board.ram[0x400], 0);
    c.board.pad.buttons = swan_core::pads::A | swan_core::pads::START;
    go(&mut c, 3);
    assert_eq!((c.board.ram[0x400] > 0, c.board.ram[0x401] & 15), (true, 6));
}

/// A chip with a clock in it goes on while it's off.
#[test]
fn the_clock() {
    // 2026-12-27 13:45:10
    let time = 1_798_379_110;
    let source = "
        mov al, 15h                 ; what time is it?
        out CART_RTC_CTRL, al
        mov di, 400h
        mov cx, 7
next:   in al, CART_RTC_CTRL
        test al, 80h
        jz next
        in al, CART_RTC_DATA
        stosb
        loop next";
    let mut c = small(source, "FOR_MONO, LEVEL, SRAM_32K, WITH_CLOCK", Setup { time, ..Setup::default() });
    go(&mut c, 20);
    assert_eq!(c.board.ram[0x400..0x406].iter().map(|b| b & 0x7F).collect::<Vec<_>>(), [0x26, 0x12, 0x27, 0, 0x13 | 0, 0x45], "{:02X?}", &c.board.ram[0x400..0x407]);
    assert_eq!(c.board.saved().len(), 32768 + 12);
    assert!((HZ as f64 / 256.0 / c.board.display.lines() as f64 - c.board.refresh_rate()).abs() < 0.01);
}
