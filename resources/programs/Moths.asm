; Moths: a game for a WonderSwan Color, and for two thumbs. There's a lantern in the middle of a garden, and every moth for
; miles wants to put it out. The X buttons walk its keeper about; the Ys blow a puff of air, whichever way they point. Each
; moth that gets to the lantern takes some of its light, and the garden gets darker. Now and then there's a firefly: catch
; it, and it helps.
;
; The garden's one picture, on screen 1, with the lantern on screen 2 along with the words. How dark it is is only which of
; six sets of colours it has.

    %pragma macswan title "Moths"
    %define COLOUR
    %include "lib/start.inc"

T_LAMP  equ 96              ; which tiles things are
T_THINGS equ 128
T_KEEPER equ T_THINGS | 2000h
T_MOTH  equ T_THINGS + 8 | 1 << 9 | 2000h
T_PUFF  equ T_THINGS + 16 | 3 << 9 | 2000h
T_STARS equ T_THINGS + 17 | 3 << 9 | 2000h
T_FIREFLY equ T_THINGS + 18 | 4 << 9 | 2000h
T_FLAME equ T_THINGS + 19 | 5 << 9 | 2000h
FLIP    equ 4000h

MOTHS   equ 14
PUFFS   equ 5
FULL    equ 5               ; as bright as the lantern gets
LAMPX   equ 112             ; the middle of its flame
LAMPY   equ 66

; What's kept for each moth. (Places are in 256ths of a dot, from the picture's top left.)
M_X     equ 0
M_Y     equ 2
M_DX    equ 4
M_DY    equ 6
M_STATE equ 8               ; 0 none, 1 coming, or how much longer it'll be tumbling, from 2
M_BEAT  equ 9
M_KIND  equ 10              ; the second sort takes two puffs
M_LEFT  equ 11              ; how many it's still to have
M_SIZE  equ 12
; And for each puff.
F_X     equ 0
F_Y     equ 1
F_WAY   equ 2               ; as an offset into Ways
F_LEFT  equ 3               ; how many frames it's got
F_SIZE  equ 4

    section .bss
KeeperX:    resw 1
KeeperY:    resw 1
Facing:     resb 1
Steps:      resb 1
Breath:     resb 1          ; frames until there's another puff
Light:      resb 1
Shown:      resb 1          ; the light the garden's got now, going on for that
Time:       resw 1
Caught:     resb 4          ; in figures, the last one first
Best:       resb 4
Due:        resw 1          ; frames until the next moth
Between:    resw 1          ; and between one and the next
Flight:     resw 1          ; and how many it takes to get here
FireX:      resw 1          ; a firefly, if FireLeft isn't 0
FireY:      resw 1
FireLeft:   resw 1
FireDue:    resw 1
Shake:      resb 1
TouchX:     resb 1
TouchY:     resb 1
Swarm:      resb MOTHS * M_SIZE
Air:        resb PUFFS * F_SIZE
    section .text

main:
    mov si, Garden
    mov di, TILES + 512 * TILE
    mov cx, 28 * 18 * TILE / 2
    cs rep movsw
    mov si, Lamp
    mov di, TILES + T_LAMP * TILE
    mov cx, 6 * TILE / 2
    cs rep movsw
    mov si, Things
    mov di, TILES + T_THINGS * TILE
    mov cx, 20 * TILE / 2
    cs rep movsw
    mov di, BACK
    mov ax, 2000h
    mov dx, 18
.row:
    mov cx, 28
.column:
    stosw
    inc ax
    loop .column
    add di, 8
    dec dx
    jnz .row
    mov si, LampColours
    mov di, PALETTES + 32
    mov cx, 16
    cs rep movsw
    mov si, KeeperColours
    mov di, PALETTES + 8 * 32
    mov cx, 6 * 16
    cs rep movsw
    mov byte [Shown], FULL
    call Brightness

    ; The best there's been, from the cartridge's memory: its first two bytes say whether it's ever been written.
    mov ax, 1000h
    mov es, ax
    cmp word [es:0], 'Mo'
    jne .never
    mov ax, [es:2]
    mov [Best], ax
    mov ax, [es:4]
    mov [Best+2], ax
.never:
    xor ax, ax
    mov es, ax
    mov al, 1
    out LCD_CTRL, al

Title:
    mov di, WORDS
    call Clear
    call DrawLamp
    print 11, 2, 0, Name
    print 4, 12, 0, How1
    print 4, 13, 0, How2
    print 7, 15, 0, Press
    call NewGame
    song Garden_
.wait:
    call NextFrame
    call Everything
    mov al, 7
    out DISPLAY_CTRL, al
    call Moth               ; (they come even while nobody's playing; but do no harm)
    mov byte [Light], FULL
    test word [Pressed], B_ANY
    jz .wait

    mov di, WORDS
    call Clear
    call DrawLamp
    call NewGame

Play:
    call NextFrame
    call Everything
    call Keeper_
    call Moth
    call Firefly
    call Score
    test word [Pressed], B_START
    jz .on
    call Pause
.on:
    cmp byte [Light], 0
    jne Play

; It's gone out.
    song Dark
    sound Out
    mov si, Best + 4
    mov di, Caught + 4
    mov cx, 4
.compare:                   ; the most important figure first
    dec si
    dec di
    mov al, [di]
    cmp al, [si]
    ja .better
    jb .worse
    loop .compare
.worse:
    print 8, 8, 0, Gone
    jmp .over
.better:
    mov ax, [Caught]
    mov dx, [Caught+2]
    mov [Best], ax
    mov [Best+2], dx
    mov bx, 1000h
    mov es, bx
    mov word [es:0], 'Mo'
    mov [es:2], ax
    mov [es:4], dx
    xor ax, ax
    mov es, ax
    print 6, 8, 0, Better
.over:
    mov cx, 100             ; (so it isn't skipped by someone who's still busy)
.pause:
    push cx
    call NextFrame
    call Everything
    pop cx
    loop .pause
.press:
    call NextFrame
    call Everything
    test word [Pressed], B_ANY
    jz .press
    jmp Title

NewGame:
    mov di, KeeperX
    mov cx, Swarm - KeeperX + MOTHS * M_SIZE + PUFFS * F_SIZE
    mov al, [Shown]
    mov bx, [Best]
    mov dx, [Best+2]
    push ax
    xor al, al
    rep stosb
    pop ax
    mov [Shown], al
    mov [Best], bx
    mov [Best+2], dx
    mov byte [Light], FULL
    mov word [KeeperX], 80 << 8
    mov word [KeeperY], 80 << 8
    mov word [Between], 130
    mov word [Flight], 420
    mov word [Due], 40
    mov word [FireDue], 900
    ret

Pause:
    print 11, 8, 0, Paused
    mov byte [Quiet], 1
    xor ax, ax
    out SOUND_VOL_CH1, ax
    out SOUND_VOL_CH3, ax
.wait:
    call NextFrame
    test word [Pressed], B_START
    jz .wait
    mov byte [Quiet], 0
    print 11, 8, 0, Blank
    ret

; The lantern: two tiles across and three down, in the middle, in front of the garden.
DrawLamp:
    mov di, PLACE(13, 8)
    mov ax, T_LAMP | 1 << 9
    mov cx, 3
.row:
    stosw
    inc ax
    stosw
    inc ax
    add di, 60
    loop .row
    ret

Score:
    mov di, PLACE(1, 0)
    mov si, Caught
    mov cx, 4
    mov ah, 0
    call Figures
    mov di, PLACE(23, 0)
    mov si, Best
    mov cx, 4
    mov ah, 0
    jmp Figures

; The garden's colours, for how bright it is.
Brightness:
    mov al, [Shown]
    mov ah, 0
    shl ax, 5
    add ax, GardenColours
    mov si, ax
    mov di, PALETTES
    mov cx, 16
    cs rep movsw
    ; And the lantern's glass.
    mov si, Glass
    cmp byte [Shown], 0
    jne .lit
    add si, 6
.lit:
    mov di, PALETTES + 32 + 12
    mov cx, 3
    cs rep movsw
    ret

; ---- What's drawn, every frame

Everything:
    inc word [Time]
    test byte [Time], 7
    jnz .bright
    mov al, [Shown]
    cmp al, [Light]
    je .bright
    ja .less
    add al, 2
.less:
    dec al
    mov [Shown], al
    call Brightness
.bright:
    ; Everything shakes when a moth gets there.
    xor ax, ax
    cmp byte [Shake], 0
    je .still
    dec byte [Shake]
    mov al, [Shake]
    and al, 2
    dec al
.still:
    out SCR1_SCRL_X, al
    call NewSprites

    ; The flame, which is smaller the less there is.
    cmp byte [Light], 0
    je .dark
    mov ax, T_FLAME
    test byte [Time], 8
    jz .lit
    or ax, FLIP
.lit:
    mov bl, LAMPX - 4
    mov bh, LAMPY - 6
    call Sprite
.dark:

    ; Puffs.
    mov si, Air
    mov cx, PUFFS
.puff:
    cmp byte [si+F_LEFT], 0
    je .nopuff
    mov bx, [si+F_X]
    mov ax, T_PUFF
    call Sprite
.nopuff:
    add si, F_SIZE
    loop .puff

    ; The keeper.
    cmp word [KeeperX], 0
    je .nobody
    mov bl, [KeeperX+1]
    mov bh, [KeeperY+1]
    mov ax, T_KEEPER
    test byte [Steps], 8
    jz .standing
    add ax, 4
.standing:
    cmp byte [Facing], 0
    je .facing
    or ax, FLIP
.facing:
    call FourSprites
.nobody:

    mov si, Swarm
    mov cx, MOTHS
.moth:
    push cx
    call DrawMoth
    pop cx
    add si, M_SIZE
    loop .moth

    cmp word [FireLeft], 0
    je .nofire
    ; (It comes and goes, and more so towards the end.)
    mov ax, [Time]
    and al, 15
    cmp word [FireLeft], 200
    ja .steady
    and al, 7
.steady:
    cmp al, 3
    jb .nofire
    mov bl, [FireX+1]
    mov bh, [FireY+1]
    mov ax, T_FIREFLY
    call Sprite
.nofire:
    jmp ShowSprites

DrawMoth:
    mov al, [si+M_STATE]
    or al, al
    jz .none
    mov bl, [si+M_X+1]
    mov bh, [si+M_Y+1]
    cmp al, 1
    jne .tumbling
    call Flutter
    mov ax, T_MOTH
    cmp byte [si+M_KIND], 0
    je .kind
    add ax, 1 << 9
.kind:
    mov cl, [si+M_BEAT]
    test cl, 4
    jz .wings
    add ax, 4
.wings:
    jmp FourSprites
.tumbling:
    ; Head over heels, and then stars.
    cmp al, 10
    jb .stars
    mov cl, al
    and cx, 0Ch
    shl cx, 12              ; either way round, or either way up
    mov ax, T_MOTH + 4
    cmp byte [si+M_KIND], 0
    je .round
    add ax, 1 << 9
.round:
    test cx, 8000h
    jz FourSprites
    ; (Upside down, the bottom two come first.)
    or ax, 8000h
    add bh, 8
    call Sprite
    inc ax
    add bl, 8
    call Sprite
    inc ax
    sub bx, 0808h
    call Sprite
    inc ax
    add bl, 8
    jmp Sprite
.stars:
    add bx, 0404h
    mov ax, T_STARS
    jmp Sprite
.none:
    ret

; Moves bl and bh to where a moth seems to be: it doesn't fly straight.
Flutter:
    push si
    mov al, [si+M_BEAT]
    shr al, 1
    and ax, 31
    mov di, ax
    add bl, [cs:Sines+di]
    add di, 11
    and di, 31
    add bh, [cs:Sines+di]
    pop si
    ret

; ---- The keeper

Keeper_:
    mov ax, [KeeperX]
    mov bx, [KeeperY]
    mov dx, [Held]
    test dl, 15
    jz .stopped
    inc byte [Steps]
.stopped:
    ; Slower if it's both ways at once.
    mov cx, 1A0h
    test dl, B_UP | B_DOWN
    jz .speed
    test dl, B_LEFT | B_RIGHT
    jz .speed
    mov cx, 126h
.speed:
    test dl, B_LEFT
    jz .right
    sub ax, cx
    mov byte [Facing], 1
.right:
    test dl, B_RIGHT
    jz .up
    add ax, cx
    mov byte [Facing], 0
.up:
    test dl, B_UP
    jz .down
    sub bx, cx
.down:
    test dl, B_DOWN
    jz .moved
    add bx, cx
.moved:
    ; The hedge.
    cmp ah, 10
    jb .nox
    cmp ah, 224 - 26
    ja .nox
    mov cx, [KeeperY]
    call Lampost
    jc .nox
    mov [KeeperX], ax
.nox:
    cmp bh, 12
    jb .noy
    cmp bh, 144 - 27
    ja .noy
    mov ax, [KeeperX]
    mov cx, bx
    call Lampost
    jc .noy
    mov [KeeperY], bx
.noy:

    ; Blowing.
    cmp byte [Breath], 0
    je .ready
    dec byte [Breath]
    jmp .fly
.ready:
    mov al, [Held]
    shr al, 4
    jz .fly
    mov bx, 0
.which:
    shr al, 1
    jc .blow
    add bx, 2
    jmp .which
.blow:
    mov si, Air
    mov cx, PUFFS
.find:
    cmp byte [si+F_LEFT], 0
    je .found
    add si, F_SIZE
    loop .find
    jmp .fly
.found:
    mov al, [KeeperX+1]
    add al, 4
    mov [si+F_X], al
    mov al, [KeeperY+1]
    add al, 5
    mov [si+F_Y], al
    mov [si+F_WAY], bl
    mov byte [si+F_LEFT], 22
    mov byte [Breath], 13
    hiss Blow
.fly:
    mov si, Air
    mov cx, PUFFS
.puff:
    cmp byte [si+F_LEFT], 0
    je .nopuff
    dec byte [si+F_LEFT]
    mov bl, [si+F_WAY]
    mov bh, 0
    mov ax, [cs:Ways+bx]
    ; (It slows down.)
    cmp byte [si+F_LEFT], 10
    ja .fast
    sar al, 1
    sar ah, 1
.fast:
    add [si+F_X], al
    add [si+F_Y], ah
    cmp byte [si+F_X], 220
    ja .gone
    cmp byte [si+F_Y], 140
    jbe .nopuff
.gone:
    mov byte [si+F_LEFT], 0
.nopuff:
    add si, F_SIZE
    loop .puff
    ret

; Carry if the keeper would be standing in the lantern, with ax across and cx down.
Lampost:
    push ax
    push cx
    mov al, ah
    sub al, LAMPX - 8 - 13
    cmp al, 26
    jae .clear
    sub ch, LAMPY - 2
    cmp ch, 18
    jae .clear
    pop cx
    pop ax
    stc
    ret
.clear:
    pop cx
    pop ax
    clc
    ret

; ---- Moths

Moth:
    dec word [Due]
    jnz .fly
    ; Another. Each comes sooner than the last, and flies faster, up to a point.
    mov ax, [Between]
    cmp ax, 26
    jbe .most
    mov bx, ax
    shr bx, 6
    sub ax, bx
    dec ax
    mov [Between], ax
.most:
    mov [Due], ax
    cmp word [Flight], 170
    jbe .quick
    sub word [Flight], 3
.quick:
    mov si, Swarm
    mov cx, MOTHS
.find:
    cmp byte [si+M_STATE], 0
    je .new
    add si, M_SIZE
    loop .find
    jmp .fly
.new:
    ; From somewhere along one of the four sides.
    call Random
    mov bl, al
    and bl, 3
    mov cl, 208
    push bx
    call RandomTo
    mov dl, al              ; across
    mov cl, 120
    push dx
    call RandomTo
    pop dx
    pop bx
    mov dh, al
    cmp bl, 1
    ja .sides
    mov dh, 0
    je .placed
    mov dh, 128
    jmp .placed
.sides:
    mov dl, 0
    cmp bl, 2
    je .placed
    mov dl, 208
.placed:
    mov al, 0
    mov ah, dl
    mov [si+M_X], ax
    mov ah, dh
    mov [si+M_Y], ax
    ; How far it goes each frame is all of the way there, over how many frames it takes.
    push dx
    mov ah, 0
    mov al, dl
    neg ax
    add ax, LAMPX - 8
    call .share
    mov [si+M_DX], ax
    pop dx
    mov ah, 0
    mov al, dh
    neg ax
    add ax, LAMPY - 8
    call .share
    mov [si+M_DY], ax
    mov byte [si+M_STATE], 1
    ; One in four's of the sort that takes two, once there have been a few.
    xor ax, ax
    cmp word [Between], 100
    ja .plain
    call Random
    and al, 3
    jz .tough
    mov al, 0
    jmp .plain
.tough:
    mov al, 1
.plain:
    mov [si+M_KIND], al
    mov [si+M_LEFT], al

.fly:
    mov si, Swarm
    mov cx, MOTHS
.moth:
    push cx
    call One
    pop cx
    add si, M_SIZE
    loop .moth
    ret
.share:
    mov dx, ax
    sar dx, 8               ; dx:ax is 256 times as much
    mov ah, al
    mov al, 0
    idiv word [Flight]
    ret

One:
    mov al, [si+M_STATE]
    or al, al
    jz .none
    inc byte [si+M_BEAT]
    cmp al, 1
    je .coming
    ; Tumbling away.
    dec al
    cmp al, 1
    jne .still
    mov al, 0
.still:
    mov [si+M_STATE], al
    cmp al, 10
    jb .none
    call .move
    ; (Not off the picture.)
    cmp byte [si+M_X+1], 208
    ja .stars
    cmp byte [si+M_Y+1], 128
    jbe .none
.stars:
    mov byte [si+M_STATE], 9
    mov word [si+M_X], 0F000h
    ret
.move:
    mov ax, [si+M_DX]
    add [si+M_X], ax
    mov ax, [si+M_DY]
    add [si+M_Y], ax
.none:
    ret
.coming:
    call .move
    mov bl, [si+M_X+1]
    mov bh, [si+M_Y+1]
    mov ax, bx
    sub al, LAMPX - 8 - 5
    sub ah, LAMPY - 8 - 5
    cmp al, 10
    ja .notyet
    cmp ah, 10
    ja .notyet
    ; It's there.
    mov byte [si+M_STATE], 0
    mov byte [Shake], 12
    cmp byte [Light], 0
    je .none
    dec byte [Light]
    hiss Thud
    sound Dim
    ret
.notyet:
    call Flutter
    mov [TouchX], bl
    mov [TouchY], bh
    ; Is there a puff on it?
    mov di, Air
    mov cx, PUFFS
.puff:
    cmp byte [di+F_LEFT], 0
    je .next
    mov al, [di+F_X]
    sub al, [TouchX]
    add al, 6
    cmp al, 20
    ja .next
    mov al, [di+F_Y]
    sub al, [TouchY]
    add al, 6
    cmp al, 20
    ja .next
    ; Yes: it goes the way that was going.
    mov byte [di+F_LEFT], 0
    mov bl, [di+F_WAY]
    mov bh, 0
    cmp byte [si+M_LEFT], 0
    je .away
    ; (This sort's only knocked back, the first time.)
    dec byte [si+M_LEFT]
    mov ax, [cs:Ways+bx]
    shl al, 2
    shl ah, 2
    add [si+M_X+1], al
    add [si+M_Y+1], ah
    cmp byte [si+M_X+1], 208
    ja .away
    cmp byte [si+M_Y+1], 128
    ja .away
    sound Tap
    ret
.away:
    mov byte [si+M_STATE], 34
    mov ax, [cs:Ways+bx]
    mov cl, al              ; three quarters as fast as the puff
    mov al, 0
    sar ax, 1
    mov [si+M_DY], ax
    mov ah, cl
    mov al, 0
    sar ax, 1
    mov [si+M_DX], ax
    sound Hit
    mov al, 1
    add al, [si+M_KIND]
    push si
    mov si, Caught
    mov cx, 4
    call Add
    pop si
    ret
.next:
    add di, F_SIZE
    dec cx
    jnz .puff
    ret

; ---- A firefly, every now and then, for whoever catches it

Firefly:
    cmp word [FireLeft], 0
    jne .here
    dec word [FireDue]
    jnz .none
    mov word [FireDue], 1100
    mov word [FireLeft], 560
    mov cl, 180
    call RandomTo
    add al, 18
    mov [FireX+1], al
    mov cl, 100
    call RandomTo
    add al, 20
    mov [FireY+1], al
    sound Twinkle
.none:
    ret
.here:
    dec word [FireLeft]
    mov ax, [Time]
    shr ax, 1
    mov bx, ax
    and bx, 31
    mov al, [cs:Sines+bx]
    cbw
    shl ax, 4
    add [FireX], ax
    mov ax, [Time]
    shr ax, 2
    mov bx, ax
    and bx, 31
    mov al, [cs:Sines+bx]
    cbw
    shl ax, 4
    add [FireY], ax
    mov al, [FireX+1]
    sub al, [KeeperX+1]
    add al, 4
    cmp al, 16
    ja .none
    mov al, [FireY+1]
    sub al, [KeeperY+1]
    add al, 4
    cmp al, 18
    ja .none
    mov word [FireLeft], 0
    sound Lit
    cmp byte [Light], FULL
    jae .points
    inc byte [Light]
    ret
.points:
    mov al, 5               ; (there's no more room for it)
    mov si, Caught
    mov cx, 4
    jmp Add

; ---- Words, noises and numbers

Name:   db "MOTHS", 0
How1:   db "X walks, Y blows air:", 0
How2:   db "keep them off the light", 0
Press:  db "Press A to play", 0
Paused: db "PAUSED", 0
Blank:  db "      ", 0
Gone:   db "The light's out", 0
Better: db "Out; but the best yet!", 0

; What a puff adds, across and down, for up, right, down and left.
Ways:   db 0, -4,  4, 0,  0, 4,  -4, 0
Glass:  dw 532h, 0C83h, 0FC6h,  112h, 223h, 224h
Sines:  db 0, 1, 2, 3, 4, 5, 6, 6, 6, 6, 6, 5, 4, 3, 2, 1, 0, -1, -2, -3, -4, -5, -6, -6, -6, -6, -6, -5, -4, -3, -2, -1

Blow:   dw 1850, 33h, 1900, 77h, 1930, 88h, 1940, 66h, 1945, 55h, 1950, 33h, 1950, 22h, 1950, 11h, 0
Thud:   dw 1000, 0FFh, 900, 0DDh, 800, 0BBh, 700, 99h, 600, 77h, 500, 55h, 400, 33h, 300, 22h, 0
Dim:    dw 1700, 0CCh, 1680, 0CCh, 1660, 0BBh, 1640, 0BBh, 1610, 0AAh, 1580, 0AAh, 1550, 99h, 1510, 88h, 1470, 77h, 1420, 55h, 1370, 33h, 0
Tap:    dw 1800, 0AAh, 1830, 88h, 1850, 55h, 0
Hit:    dw 1780, 0CCh, 1830, 0CCh, 1870, 0BBh, 1900, 0AAh, 1870, 88h, 1900, 66h, 1920, 44h, 0
Twinkle: dw 1942, 66h, 1942, 55h, 1957, 66h, 1957, 55h, 1942, 44h, 1942, 33h, 1957, 33h, 1957, 22h, 0
Lit:    dw 1786, 0BBh, 1786, 0AAh, 1786, 99h, 1839, 0BBh, 1839, 0AAh, 1839, 99h, 1873, 0BBh, 1873, 0AAh, 1873, 99h, 1917, 0BBh, 1917, 0AAh, 1917, 88h, 1917, 66h, 1917, 44h, 1917, 22h, 0
Out:    dw 1600, 0CCh, 1580, 0CCh, 1550, 0BBh, 1510, 0BBh, 1460, 0AAh, 1400, 0AAh, 1330, 99h, 1250, 88h, 1160, 77h, 1060, 66h, 950, 55h, 830, 33h, 0

    %include "lib/moths.inc"

    header start, FOR_COLOR, LEVEL, SRAM_32K, NO_CLOCK
