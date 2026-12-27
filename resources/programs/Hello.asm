; Hello: an evening on a lake, for a WonderSwan Color. The buttons light up as they're pressed: the X ones steer the swan,
; A stops and starts the tune, and B's a honk.
;
; It's one picture, 28 tiles across and 18 down, on screen 1. The sky behind it changes colour on every line, and the water's
; moved a little to one side or the other on every line, by an interrupt that comes as each one starts.

    %pragma macswan title "Hello"
    %define COLOUR
    %include "lib/start.inc"

SHORE   equ 90              ; the first line of the water
B_SPRITES equ 128           ; which tiles are the buttons
S_SPRITES equ B_SPRITES + 8 ; and the swan

    section .bss
Across:     resw 1          ; where the swan is, in 256ths of a dot
Going:      resw 1          ; and how fast it's going
Leftward:   resb 1          ; which way it faces
Time:       resw 1
    section .text

main:
    ; The tiles: the picture's are the second 512, as sprites can't use those.
    mov si, Lake
    mov di, TILES + 512 * TILE
    mov cx, 28 * 18 * TILE / 2
    cs rep movsw
    mov si, Buttons
    mov di, TILES + B_SPRITES * TILE
    mov cx, (8 + 12) * TILE / 2
    cs rep movsw

    ; The picture's just each of them in turn. (A tile over 511 has bit 13 set.)
    mov di, BACK
    mov ax, 2000h
    mov dx, 18
.row:
    mov cx, 28
.column:
    stosw
    inc ax
    loop .column
    ; (What's just past each side is seen when a line's moved.)
    mov [di+6], ax
    sub word [di+6], 28
    dec ax
    mov [di], ax
    inc ax
    add di, (32 - 28) * 2
    dec dx
    jnz .row

    mov si, Colours
    mov di, PALETTES
    mov cx, 16
    cs rep movsw
    mov si, SwanColours         ; the sprites' first palette
    mov di, PALETTES + 8 * 32
    mov cx, 32
    cs rep movsw

    print 4, 6, 0, Says
    song Evening
    mov word [Across], 90 << 8

    ; An interrupt for each line, as well as for the end of the picture.
    mov word [80h + 4 * 4], Line
    xor al, al
    out LINE_CMP, al
    mov al, INT_VBLANK | INT_LINE
    out INT_ENABLE, al
    mov al, 1
    out LCD_CTRL, al

.again:
    call NextFrame
    mov al, 7                   ; both screens, and sprites
    out DISPLAY_CTRL, al
    inc word [Time]
    call Swim
    call NewSprites
    call DrawButtons
    call DrawSwan
    call ShowSprites

    test word [Pressed], B_A
    jz .tune
    cmp byte [Quiet], 0
    jne .play
    song 0
    jmp .tune
.play:
    song Evening
.tune:
    test word [Pressed], B_B
    jz .again
    sound Honk
    jmp .again

; As each line starts. (Moving the water's quick enough to do as it's drawn; and nobody minds where on the line it happens.)
Line:
    push ax
    push bx
    in al, CUR_LINE
    cmp al, 144
    jae .over
    mov bl, al
    mov bh, 0
    cmp al, SHORE
    jb .sky
    add bl, [Time]
    and bx, 31
    mov bl, [cs:Ripples+bx]
    mov ah, al
    mov al, bl
    out SCR1_SCRL_X, al
    mov al, ah
    jmp .next
.next:
    inc ax
    cmp al, 144
    jb .set
.over:
    xor al, al                  ; back to the top
    out SCR1_SCRL_X, al
.set:
    out LINE_CMP, al
    mov al, INT_LINE
    out INT_ACK, al
    pop bx
    pop ax
    iret
.sky:
    ; Everything's drawn a line after it's looked up, so this is for the next one. It's changed when this one's all drawn: there
    ; are 32 cycles between them.
    add bx, bx
    mov bx, [cs:Sky+bx]
    inc ax
    out LINE_CMP, al
    mov al, INT_LINE
    out INT_ACK, al
    mov al, 24
.wait:
    dec al
    jnz .wait
    mov [PALETTES], bx
.done:
    pop bx
    pop ax
    iret

; The swan's got some weight to it: it's pushed, and slows down.
Swim:
    mov ax, [Going]
    mov bx, ax
    sar bx, 5
    sub ax, bx
    test byte [Held], B_LEFT
    jz .right
    sub ax, 12
    mov byte [Leftward], 1
.right:
    test byte [Held], B_RIGHT
    jz .going
    add ax, 12
    mov byte [Leftward], 0
.going:
    ; (Left to itself, it drifts.)
    test word [Held], B_LEFT | B_RIGHT
    jnz .move
    cmp byte [Leftward], 0
    jne .drift
    add ax, 2
    jmp .move
.drift:
    sub ax, 2
.move:
    mov [Going], ax
    add ax, [Across]
    cmp ah, 224 - 32
    jbe .there
    ; It's got to an end: it turns round.
    xor byte [Leftward], 1
    neg word [Going]
    ret
.there:
    mov [Across], ax
    ret

; Thirty-two dots by twenty-four, in four tiles by three. It faces left in the picture, so it's turned over for right.
DrawSwan:
    mov bl, [Across+1]
    mov ax, [Time]              ; up and down a little
    shr ax, 5
    and al, 1
    add al, SHORE - 14
    mov bh, al
    mov ax, S_SPRITES | 2000h
    mov dx, 8
    cmp byte [Leftward], 0
    jne .rows
    or ax, 4000h
    add bl, 24
    mov dx, -8
.rows:
    mov cx, 3
.row:
    push cx
    push bx
    mov cx, 4
.tile:
    call Sprite
    inc ax
    add bl, dl
    loop .tile
    pop bx
    add bh, 8
    pop cx
    loop .row
    ret

; The buttons, where they are on the console more or less.
DrawButtons:
    mov si, Places
    mov cx, 11
.button:
    cs lodsw                    ; where it is
    mov bx, ax
    cs lodsw                    ; which bit it is
    test ax, [Held]
    mov ax, B_SPRITES | 9 << 9 | 2000h
    jz .draw
    add ax, 4
.draw:
    call FourSprites
    loop .button
    ret

; Across, down, and which.
Places:
    db 30, 98
    dw 1
    db 44, 112
    dw 2
    db 30, 126
    dw 4
    db 16, 112
    dw 8
    db 90, 98
    dw 10h
    db 104, 112
    dw 20h
    db 90, 126
    dw 40h
    db 76, 112
    dw 80h
    db 140, 122
    dw B_START
    db 170, 118
    dw B_B
    db 192, 106
    dw B_A

Says:   db "from a Mac, and a swan", 0
Ripples:
    db 0, 0, 0, 1, 1, 1, 0, 0, 0, 0, -1, -1, 0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, -1, -1, 0, 0, 0, 1, 1, 0, 0
Honk:
    dw 1500, 99h, 1560, 0CCh, 1600, 0DDh, 1610, 0DDh, 1600, 0CCh, 1580, 0BBh, 1540, 99h, 1480, 66h, 1420, 33h
    dw 1500, 0, 1500, 0, 1540, 99h, 1600, 0CCh, 1620, 0DDh, 1610, 0CCh, 1590, 0BBh, 1560, 99h, 1500, 55h, 0

    %include "lib/hello.inc"

    header start, FOR_COLOR, LEVEL, NO_SAVE, NO_CLOCK
