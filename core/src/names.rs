//! What the ports are called, as WSdev has them.

use crate::board::PORTS;

pub const REGISTERS: [(u8, &str); 129] = [
    (0x00, "DISPLAY_CTRL"), (0x01, "DISPLAY_BACK"), (0x02, "CUR_LINE"), (0x03, "LINE_CMP"), (0x04, "SPR_BASE"), (0x05, "SPR_FIRST"), (0x06, "SPR_COUNT"), (0x07, "SCR_BASE"),
    (0x08, "SCR2_WIN_X1"), (0x09, "SCR2_WIN_Y1"), (0x0A, "SCR2_WIN_X2"), (0x0B, "SCR2_WIN_Y2"), (0x0C, "SPR_WIN_X1"), (0x0D, "SPR_WIN_Y1"), (0x0E, "SPR_WIN_X2"), (0x0F, "SPR_WIN_Y2"),
    (0x10, "SCR1_SCRL_X"), (0x11, "SCR1_SCRL_Y"), (0x12, "SCR2_SCRL_X"), (0x13, "SCR2_SCRL_Y"), (0x14, "LCD_CTRL"), (0x15, "LCD_ICON"), (0x16, "LCD_VTOTAL"), (0x17, "LCD_VSYNC"),
    (0x1A, "LCD_STATUS"), (0x1C, "LCD_SHADE_01"), (0x1D, "LCD_SHADE_23"), (0x1E, "LCD_SHADE_45"), (0x1F, "LCD_SHADE_67"), (0x20, "SCR_PAL_0"), (0x22, "SCR_PAL_1"), (0x24, "SCR_PAL_2"),
    (0x26, "SCR_PAL_3"), (0x28, "SCR_PAL_4"), (0x2A, "SCR_PAL_5"), (0x2C, "SCR_PAL_6"), (0x2E, "SCR_PAL_7"), (0x30, "SPR_PAL_0"), (0x32, "SPR_PAL_1"), (0x34, "SPR_PAL_2"),
    (0x36, "SPR_PAL_3"), (0x38, "SPR_PAL_4"), (0x3A, "SPR_PAL_5"), (0x3C, "SPR_PAL_6"), (0x3E, "SPR_PAL_7"), (0x40, "GDMA_SOURCE_L"), (0x42, "GDMA_SOURCE_H"), (0x44, "GDMA_DEST"),
    (0x46, "GDMA_LENGTH"), (0x48, "GDMA_CTRL"), (0x4A, "SDMA_SOURCE_L"), (0x4C, "SDMA_SOURCE_H"), (0x4E, "SDMA_LENGTH_L"), (0x50, "SDMA_LENGTH_H"), (0x52, "SDMA_CTRL"), (0x60, "SYSTEM_CTRL2"),
    (0x62, "SYSTEM_CTRL3"), (0x64, "HYPERV_OUT_L"), (0x66, "HYPERV_OUT_R"), (0x68, "HYPERV_SHADOW"), (0x69, "HYPERV_DATA"), (0x6A, "HYPERV_CTRL"), (0x6B, "HYPERV_CTRL2"), (0x70, "LCD_PANEL_0"),
    (0x71, "LCD_PANEL_1"), (0x72, "LCD_PANEL_2"), (0x73, "LCD_PANEL_3"), (0x74, "LCD_PANEL_4"), (0x75, "LCD_PANEL_5"), (0x76, "LCD_PANEL_6"), (0x77, "LCD_PANEL_7"), (0x80, "SOUND_FREQ_CH1"),
    (0x82, "SOUND_FREQ_CH2"), (0x84, "SOUND_FREQ_CH3"), (0x86, "SOUND_FREQ_CH4"), (0x88, "SOUND_VOL_CH1"), (0x89, "SOUND_VOL_CH2"), (0x8A, "SOUND_VOL_CH3"), (0x8B, "SOUND_VOL_CH4"), (0x8C, "SOUND_SWEEP"),
    (0x8D, "SOUND_SWEEP_TIME"), (0x8E, "SOUND_NOISE_CTRL"), (0x8F, "SOUND_WAVE_BASE"), (0x90, "SOUND_CH_CTRL"), (0x91, "SOUND_OUT_CTRL"), (0x92, "SOUND_RANDOM"), (0x94, "SOUND_VOICE_CTRL"), (0x95, "SOUND_TEST"),
    (0x96, "SOUND_OUT_R"), (0x98, "SOUND_OUT_L"), (0x9A, "SOUND_OUT_M"), (0x9E, "SOUND_VOLUME"), (0xA0, "SYSTEM_CTRL1"), (0xA2, "TIMER_CTRL"), (0xA3, "TIMER_TEST"), (0xA4, "HBL_TIMER"),
    (0xA6, "VBL_TIMER"), (0xA8, "HBL_COUNTER"), (0xAA, "VBL_COUNTER"), (0xB0, "INT_VECTOR"), (0xB1, "UART_DATA"), (0xB2, "INT_ENABLE"), (0xB3, "UART_CTRL"), (0xB4, "INT_STATUS"),
    (0xB5, "KEYPAD"), (0xB6, "INT_ACK"), (0xB7, "INT_NMI_CTRL"), (0xBA, "IEEP_DATA"), (0xBC, "IEEP_CMD"), (0xBE, "IEEP_CTRL"), (0xC0, "BANK_ROM_LINEAR"), (0xC1, "BANK_RAM"),
    (0xC2, "BANK_ROM0"), (0xC3, "BANK_ROM1"), (0xC4, "CART_EEP_DATA"), (0xC6, "CART_EEP_CMD"), (0xC8, "CART_EEP_CTRL"), (0xCA, "CART_RTC_CTRL"), (0xCB, "CART_RTC_DATA"), (0xCC, "CART_PINS_DIR"),
    (0xCD, "CART_PINS"), (0xCE, "CART_FLASH"), (0xCF, "BANK2_ROM_LINEAR"), (0xD0, "BANK2_RAM"), (0xD2, "BANK2_ROM0"), (0xD4, "BANK2_ROM1"), (0xD6, "KARNAK_TIMER"), (0xD8, "KARNAK_IN"),
    (0xD9, "KARNAK_OUT"),
];

/// Ports that are two together, by the first: the second's the same with an H.
fn wide(p: u8) -> bool {
    matches!(p, 0x20..=0x3F | 0x40..=0x47 | 0x4A | 0x4E | 0x64..=0x67 | 0x80..=0x87 | 0x92 | 0x96..=0x9B | 0xA4..=0xAB | 0xBA..=0xBF | 0xC4..=0xC9 | 0xD0..=0xD5)
}
/// A port's name, for somewhere that's among the ports.
pub fn hardware(a: u32) -> Option<String> {
    let p = u8::try_from(a.checked_sub(PORTS)?).ok()?;
    let own = REGISTERS.iter().find(|r| r.0 == p).map(|r| r.1.to_string());
    own.or_else(|| REGISTERS.iter().find(|r| p > 0 && r.0 == p - 1 && wide(p)).map(|r| format!("{}+1", r.1)))
}
/// Where something with a name of its own is.
pub fn address(n: &str) -> Option<u32> {
    REGISTERS.iter().find(|r| r.1.eq_ignore_ascii_case(n)).map(|r| PORTS + r.0 as u32)
}
pub fn all() -> impl Iterator<Item = (String, u32)> {
    REGISTERS.iter().map(|r| (r.1.to_string(), PORTS + r.0 as u32))
}
