; What every program here starts with, and does over and over: the console set up, a frame at a time, buttons, letters,
; numbers, tunes and noises. Include it first: it begins at `start`, and goes to `main`.
;
; %define COLOUR first for sixteen colours to a tile (it's four shades otherwise), and TALL for a console held upright.
; Everything's in one 64 KB bank of ROM, at F0000h, and is read with cs. ds, es and ss are all memory, at 0.

%include "wonderswan.inc"

    org 0

; Where things are in memory.
VARS    equ 400h        ; this file's, then the program's, as section .bss goes on
STACK   equ 0DC0h
WAVES   equ 0DC0h       ; four shapes of thirty-two steps
SPRITES equ 0E00h
WORDS   equ 1000h       ; screen 2, which is in front
BACK    equ 1800h       ; and screen 1
%ifdef COLOUR
TILES   equ 4000h
TILE    equ 32
BLANK   equ 0
PALETTES equ 0FE00h     ; sixteen of sixteen colours; the last eight are the sprites'
%else
TILES   equ 2000h
TILE    equ 16
BLANK   equ 4 << 9          ; (the first four palettes of greys aren't clear anywhere)
%endif

; Buttons, as they are in Held and Pressed.
%ifdef TALL
; (Held upright, the Ys are under a left thumb, and what was left is down.)
B_LEFT  equ 10h
B_UP    equ 20h
B_RIGHT equ 40h
B_DOWN  equ 80h
%else
B_UP    equ 1
B_RIGHT equ 2
B_DOWN  equ 4
B_LEFT  equ 8
%endif
B_UP2   equ 10h
B_RIGHT2 equ 20h
B_DOWN2 equ 40h
B_LEFT2 equ 80h
B_START equ 200h
B_A     equ 400h
B_B     equ 800h
B_ANY   equ 0E00h

; What's kept for each of the four parts of a tune.
P_AT    equ 0           ; where it's got to
P_TOP   equ 2           ; where it goes back to
P_LEFT  equ 4           ; frames until the next note
P_AGE   equ 5           ; and since this one
P_NOTE  equ 6
P_SIZE  equ 8

    section .bss start=VARS
Tick:       resb 1      ; a frame's gone by
Tempo:      resb 1
Held:       resw 1
Pressed:    resw 1      ; the ones that weren't held last time
Seed:       resw 1
Parts:      resb P_SIZE * 4
Effect:     resw 2      ; a noise being made on channel 3, and one on channel 4
Quiet:      resb 1      ; no tune
NextSprite: resw 1
    section .text

start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, STACK
    out DISPLAY_CTRL, al
; The icon beside the picture that says which way to hold it.
%ifdef TALL
    mov al, 2
%else
    mov al, 4
%endif
    out LCD_ICON, al
%ifdef COLOUR
    mov al, 0E0h            ; colour, with sixteen to a tile, two dots to a byte
    out SYSTEM_CTRL2, al
%else
    mov ax, 7530h           ; eight of the sixteen shades there are, from white to black
    out LCD_SHADE_01, ax
    mov ax, 0FDB9h
    out LCD_SHADE_45, ax
%endif
    xor ax, ax
    mov di, VARS
    mov cx, (2000h - VARS) / 2
    rep stosw
    mov word [Seed], 7A35h

    mov si, Font
    mov di, TILES
    mov cx, 91 * TILE / 2
    cs rep movsw

    ; Interrupts: eight of them, starting from 80h in memory, and only the end of the picture's wanted.
    mov di, 80h
    mov cx, 8
.vector:
    mov ax, Nothing
    stosw
    mov ax, cs
    stosw
    loop .vector
    mov word [80h + 6 * 4], Frame
    mov al, 20h
    out INT_VECTOR, al
    mov al, INT_VBLANK
    out INT_ENABLE, al
    mov al, 0FFh
    out INT_ACK, al

    ; The sound: four shapes, and it comes out of the speaker and the headphones.
    mov si, Shapes
    mov di, WAVES
    mov cx, 32
    cs rep movsw
    mov al, WAVES >> 6
    out SOUND_WAVE_BASE, al
    xor ax, ax
    out SOUND_VOL_CH1, ax
    out SOUND_VOL_CH3, ax
    mov al, 8Fh             ; all four on, and the last's noise
    out SOUND_CH_CTRL, al
    mov al, 0Bh
    out SOUND_OUT_CTRL, al
    mov al, 18h
    out SOUND_NOISE_CTRL, al

    mov al, SPRITES >> 9
    out SPR_BASE, al
    mov al, (WORDS >> 11) << 4 | BACK >> 11
    out SCR_BASE, al
    xor ax, ax
    out SCR1_SCRL_X, ax
    out SCR2_SCRL_X, ax
    out SPR_FIRST, ax
    sti
    jmp main

Nothing:
    push ax
    mov al, 0FFh
    out INT_ACK, al
    pop ax
    iret

; The end of the picture.
Frame:
    pusha
    mov al, INT_VBLANK
    out INT_ACK, al
    mov byte [Tick], 1
    call Tunes
    popa
    iret

; Waits for the end of the picture, and sees what's pressed.
NextFrame:
    hlt
    cmp byte [Tick], 0
    je NextFrame
    mov byte [Tick], 0
    mov al, 20h             ; the X buttons
    out KEYPAD, al
    in al, KEYPAD           ; (twice, as it takes a moment)
    in al, KEYPAD
    and al, 15
    mov bl, al
    mov al, 10h             ; the Ys
    out KEYPAD, al
    in al, KEYPAD
    in al, KEYPAD
    shl al, 4
    or bl, al
    mov al, 40h             ; and the rest
    out KEYPAD, al
    in al, KEYPAD
    in al, KEYPAD
    and al, 0Eh
    mov bh, al
    mov ax, [Held]
    not ax
    and ax, bx
    mov [Held], bx
    mov [Pressed], ax
    add [Seed], bx          ; (Nobody presses things at the same time twice.)
    ret

; A number that can't be guessed, in ax.
Random:
    push dx
    mov ax, [Seed]
    mov dx, ax
    shl dx, 7
    xor ax, dx
    mov dx, ax
    shr dx, 9
    xor ax, dx
    mov dx, ax
    shl dx, 8
    xor ax, dx
    jnz .is
    inc ax
.is:
    mov [Seed], ax
    pop dx
    ret
; One that's less than cl, in al.
RandomTo:
    call Random
    mov ah, 0
    div cl
    mov al, ah
    ret

; Letters: `print across, down, palette, Label` puts words that end with a 0 on screen 2.
%ifdef TALL
%define PLACE(x, y) (WORDS + (x) * 64 + (27 - (y)) * 2)
ACROSS  equ 64
%else
%define PLACE(x, y) (WORDS + (y) * 64 + (x) * 2)
ACROSS  equ 2
%endif
%macro print 4
    mov di, PLACE(%1, %2)
    mov ah, (%3) << 1
    mov si, %4
    call Print
%endmacro
Print:
    cs lodsb
    or al, al
    jz .done
    sub al, ' '
    mov [di], ax
    add di, ACROSS
    jmp Print
.done:
    ret
; As many figures as cx says, from bytes at si in memory, with the first at the end; and noughts in front left out.
; (That's how `Add` keeps them.)
Figures:
    mov bx, cx
    mov dl, 0
.next:
    dec bx
    mov al, [si+bx]
    or dl, al
    jnz .is
    or bx, bx
    jz .is
    mov al, ' ' - '0'
.is:
    add al, '0' - ' '
    mov [di], ax
    add di, ACROSS
    loop .next
    ret
; Adds al to a number like that, of cx figures, at si.
Add:
    add al, [si]
    mov ah, 0
    mov bl, 10
    div bl
    mov [si], ah
    inc si
    or al, al
    loopnz Add
    ret
; Empties a map: di says which.
Clear:
    mov ax, BLANK
    mov cx, 400h
    rep stosw
    ret

; Sprites: NewSprites, then as many Sprites as there are, then ShowSprites.
NewSprites:
    mov word [NextSprite], SPRITES
    ret
; One tile at bl across and bh down: ax says which, with its palette, and which way round.
Sprite:
    mov di, [NextSprite]
    cmp di, SPRITES + 512
    jae .full
    mov [di], ax
    mov [di+2], bh
    mov [di+3], bl
    add word [NextSprite], 4
.full:
    ret
; Four together, sixteen dots square, from ax on. The first's top left, and they go across and then down.
FourSprites:
    test ax, 4000h
    jnz .turned
    call Sprite
    inc ax
    add bl, 8
    call Sprite
    inc ax
    sub bl, 8
    add bh, 8
    call Sprite
    inc ax
    add bl, 8
    jmp Sprite
.turned:
    add bl, 8
    call Sprite
    inc ax
    sub bl, 8
    call Sprite
    inc ax
    add bl, 8
    add bh, 8
    call Sprite
    inc ax
    sub bl, 8
    jmp Sprite
ShowSprites:
    mov ax, [NextSprite]
    sub ax, SPRITES
    shr ax, 2
    out SPR_COUNT, al
    ret

; `song Name` starts one, or `song 0` stops them.
%macro song 1
    mov si, %1
    call PlaySong
%endmacro
PlaySong:
    cli
    mov byte [Quiet], 1
    xor ax, ax
    out SOUND_VOL_CH1, ax
    out SOUND_VOL_CH3, ax
    or si, si
    jz .done
    cs lodsb
    mov [Tempo], al
    mov di, Parts
    mov cx, 4
.part:
    cs lodsw
    stosw                   ; where it is, and where it starts
    stosw
    mov ax, 1
    stosw                   ; the first note's due at once
    dec ax
    stosw
    loop .part
    mov byte [Quiet], 0
.done:
    sti
    ret

; `sound Label` makes a noise: words that end with a 0, a frame each, as how high and how loud (for the third channel), or
; `hiss Label` for one from the fourth.
%macro sound 1
    mov word [Effect], %1
%endmacro
%macro hiss 1
    mov word [Effect+2], %1
%endmacro

; What the tune and the noises do each frame.
Tunes:
    cmp byte [Quiet], 0
    jne .effects
    mov bp, 0               ; which part
.part:
    mov si, bp
    shl si, 3
    add si, Parts
    mov bx, [si+P_AT]
    or bx, bx
    jz .next
    inc byte [si+P_AGE]
    dec byte [si+P_LEFT]
    jnz .same
.fetch:
    mov ax, [cs:bx]
    cmp al, 0FFh
    jne .note
    mov bx, [si+P_TOP]
    jmp .fetch
.note:
    add bx, 2
    mov [si+P_AT], bx
    mov [si+P_NOTE], al
    mov byte [si+P_AGE], 0
    mov al, ah
    mul byte [Tempo]
    mov [si+P_LEFT], al
    cmp bp, 3
    je .same
    mov bl, [si+P_NOTE]
    mov bh, 0
    or bl, bl
    jz .same
    add bx, bx
    mov ax, [cs:Pitches+bx-2]
    mov dx, bp
    add dx, dx
    add dx, SOUND_FREQ_CH1
    out dx, ax
.same:
    ; How loud: each part starts loud and settles, and stops just before the next.
    xor ax, ax
    cmp byte [si+P_NOTE], 0
    je .loud
    cmp byte [si+P_LEFT], 2
    jbe .loud
    cmp bp, 3
    je .drum
    mov al, [si+P_AGE]
    shr al, 2
    mov bx, bp
    add bx, bx
    mov ah, [cs:Louds+bx]
    sub ah, al
    jc .least
    cmp ah, [cs:Louds+bx+1]
    ja .settling
.least:
    mov ah, [cs:Louds+bx+1]
.settling:
    mov al, ah
    shl al, 4
    or al, ah
    jmp .loud
.drum:
    mov bl, [si+P_NOTE]
    mov bh, 0
    shl bx, 2
    mov al, [si+P_AGE]
    mul byte [cs:Drums+bx-1]
    mov cl, al
    mov ax, [cs:Drums+bx-4]
    cmp word [Effect+2], 0  ; (a noise comes before the drums)
    jne .next
    out SOUND_FREQ_CH4, ax
    mov al, [cs:Drums+bx-2]
    sub al, cl
    jnc .loud
    mov al, 0
.loud:
    cmp bp, 2
    jb .set
    mov bx, bp
    add bx, bx
    cmp word [Effect+bx-4], 0
    jne .next
.set:
    mov dx, bp
    add dx, SOUND_VOL_CH1
    out dx, al
.next:
    inc bp
    cmp bp, 4
    jb .part
.effects:
    mov cx, SOUND_FREQ_CH3
    mov di, Effect
    call .effect
    mov cx, SOUND_FREQ_CH4
    mov di, Effect + 2
.effect:
    mov si, [di]
    or si, si
    jz .end
    mov dx, cx
    cs lodsw
    or ax, ax
    jz .over
    out dx, ax
    cs lodsw
    mov [di], si
    jmp .volume
.over:
    mov [di], ax
.volume:
    shr dx, 1
    add dx, SOUND_VOL_CH1 - (SOUND_FREQ_CH1 >> 1)
    out dx, al
.end:
    ret

; For each part: how loud it starts, and what it settles to.
Louds:  db 11, 4,  7, 2,  12, 7
; Hat, snare and kick: how high, how loud, and how fast that goes.
Drums:
    dw 2000
    db 33h, 11h
    dw 1900
    db 88h, 0Bh
    dw 1200
    db 99h, 11h

; Four waves, a nibble a step: something like a flute, a plucked string and a bass; and the last's for a noise.
Shapes:
    db 098h, 0CBh, 0EDh, 0FEh, 0EFh, 0CDh, 0ABh, 089h, 078h, 056h, 034h, 012h, 000h, 021h, 043h, 065h
    db 0F8h, 0EFh, 0CDh, 0ABh, 0CDh, 0BCh, 09Ah, 078h, 056h, 034h, 054h, 043h, 032h, 021h, 010h, 031h
    db 0A8h, 0DCh, 0FEh, 0FFh, 0FFh, 0EEh, 0CDh, 09Bh, 068h, 034h, 012h, 000h, 000h, 011h, 032h, 054h
    db 0FFh, 0FFh, 0FFh, 0FFh, 0FFh, 0FFh, 0FFh, 0FFh, 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h

; How high each note is, from the C two below the middle one: 2048 less 96000 over how many times a second.
Pitches:
    dw  580,  663,  740,  814,  883,  948, 1010, 1068, 1123, 1175, 1224, 1270
    dw 1314, 1355, 1394, 1431, 1466, 1498, 1529, 1558, 1586, 1612, 1636, 1659
    dw 1681, 1702, 1721, 1739, 1757, 1773, 1789, 1803, 1817, 1830, 1842, 1854
    dw 1865, 1875, 1885, 1894, 1902, 1911, 1918, 1926, 1932, 1939, 1945, 1951
