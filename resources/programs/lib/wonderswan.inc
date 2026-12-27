; What the WonderSwan's ports are called (WSdev's names), and what every cartridge ends with.
; This is as NASM has things, so its programs can be assembled with that too.

    cpu 186
    bits 16

DISPLAY_CTRL    equ 00h     ; 1 screen 1, 2 screen 2, 4 sprites, 8 sprite window, 20h window for screen 2 (and 10h: outside it)
DISPLAY_BACK    equ 01h
CUR_LINE        equ 02h
LINE_CMP        equ 03h
SPR_BASE        equ 04h
SPR_FIRST       equ 05h
SPR_COUNT       equ 06h
SCR_BASE        equ 07h
SCR2_WIN_X1     equ 08h
SCR2_WIN_Y1     equ 09h
SCR2_WIN_X2     equ 0Ah
SCR2_WIN_Y2     equ 0Bh
SPR_WIN_X1      equ 0Ch
SPR_WIN_Y1      equ 0Dh
SPR_WIN_X2      equ 0Eh
SPR_WIN_Y2      equ 0Fh
SCR1_SCRL_X     equ 10h
SCR1_SCRL_Y     equ 11h
SCR2_SCRL_X     equ 12h
SCR2_SCRL_Y     equ 13h
LCD_CTRL        equ 14h
LCD_ICON        equ 15h
LCD_VTOTAL      equ 16h
LCD_SHADE_01    equ 1Ch
LCD_SHADE_23    equ 1Dh
LCD_SHADE_45    equ 1Eh
LCD_SHADE_67    equ 1Fh
SCR_PAL_0       equ 20h     ; a word for each of sixteen
SPR_PAL_0       equ 30h
GDMA_SOURCE_L   equ 40h
GDMA_SOURCE_H   equ 42h
GDMA_DEST       equ 44h
GDMA_LENGTH     equ 46h
GDMA_CTRL       equ 48h
SDMA_SOURCE_L   equ 4Ah
SDMA_SOURCE_H   equ 4Ch
SDMA_LENGTH_L   equ 4Eh
SDMA_LENGTH_H   equ 50h
SDMA_CTRL       equ 52h
SYSTEM_CTRL2    equ 60h
SYSTEM_CTRL3    equ 62h
HYPERV_CTRL     equ 6Ah
SOUND_FREQ_CH1  equ 80h
SOUND_FREQ_CH2  equ 82h
SOUND_FREQ_CH3  equ 84h
SOUND_FREQ_CH4  equ 86h
SOUND_VOL_CH1   equ 88h
SOUND_VOL_CH2   equ 89h
SOUND_VOL_CH3   equ 8Ah
SOUND_VOL_CH4   equ 8Bh
SOUND_SWEEP     equ 8Ch
SOUND_SWEEP_TIME equ 8Dh
SOUND_NOISE_CTRL equ 8Eh
SOUND_WAVE_BASE equ 8Fh
SOUND_CH_CTRL   equ 90h
SOUND_OUT_CTRL  equ 91h
SOUND_RANDOM    equ 92h
SOUND_VOICE_CTRL equ 94h
SYSTEM_CTRL1    equ 0A0h
TIMER_CTRL      equ 0A2h
HBL_TIMER       equ 0A4h
VBL_TIMER       equ 0A6h
INT_VECTOR      equ 0B0h
UART_DATA       equ 0B1h
INT_ENABLE      equ 0B2h
UART_CTRL       equ 0B3h
INT_STATUS      equ 0B4h
KEYPAD          equ 0B5h
INT_ACK         equ 0B6h
INT_NMI_CTRL    equ 0B7h
IEEP_DATA       equ 0BAh
IEEP_CMD        equ 0BCh
IEEP_CTRL       equ 0BEh
BANK_ROM_LINEAR equ 0C0h
BANK_RAM        equ 0C1h
BANK_ROM0       equ 0C2h
BANK_ROM1       equ 0C3h
CART_EEP_DATA   equ 0C4h
CART_EEP_CMD    equ 0C6h
CART_EEP_CTRL   equ 0C8h
CART_RTC_CTRL   equ 0CAh
CART_RTC_DATA   equ 0CBh

; Interrupts' bits in INT_ENABLE, INT_STATUS and INT_ACK.
INT_KEY         equ 2
INT_LINE        equ 10h
INT_VBL_T       equ 20h
INT_VBLANK      equ 40h
INT_HBL_T       equ 80h

; For the header.
FOR_MONO        equ 0
FOR_COLOR       equ 1
LEVEL           equ 4
UPRIGHT         equ 5
NO_SAVE         equ 0
SRAM_32K        equ 2
EEPROM_128      equ 10h
EEPROM_2K       equ 20h
NO_CLOCK        equ 0
WITH_CLOCK      equ 1

; `header start, FOR_COLOR, UPRIGHT, NO_SAVE, NO_CLOCK`, after everything else: fills a 64 KB bank and ends it.
; (MacSwan's assembler works out the sum that goes in the last two bytes.)
%macro header 5
    times 0FFF0h - ($ - $$) db 0FFh
    db 0EAh
    dw %1, 0F000h
    db 0, 0, %2, 0, 0, 2, %4, %3, %5
    dw 0
%endmacro
