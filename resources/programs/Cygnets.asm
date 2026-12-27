; Cygnets: a game in greys, for the first WonderSwan, held upright. A swan's going down a river, looking for its young.
; Left and right steer it; up and down hurry it and hold it back. Any cygnet it touches follows on behind, and the more
; there are the faster the score goes up. A rock or the bank scatters half of them, and without any it's all over. A
; button gets it off the water for a moment, over whatever's there; then its wings need a rest.
;
; The console's on its side, so its picture is too: across the river is down the screen, and up the river's along it to
; the right. The console can move screen 1 along by itself, so all there is to do is draw what's just about to be seen.
; X and Y below are as they look to the player, 144 across and 224 down.

    %pragma macswan title "Cygnets"
    %define TALL
    %include "lib/start.inc"

T_RIVER equ 96              ; which tiles things are
T_GRASS equ T_RIVER + 4
T_LEFT  equ T_RIVER + 8     ; the banks: straight, then the two that go further in, then the two that go further out
T_RIGHT equ T_RIVER + 13
T_ROCK  equ T_RIVER + 18
T_LILY  equ T_RIVER + 22
T_SWAN  equ T_RIVER + 23 | 4 << 9 | 2000h
T_YOUNG equ T_RIVER + 31 | 5 << 9 | 2000h
T_SPLASH equ T_RIVER + 33 | 6 << 9 | 2000h
P_WATER equ 1 << 9
P_ROCK  equ 2 << 9
P_LILY  equ 3 << 9

SWANY   equ 150             ; how far down the picture the swan stays
AHEAD   equ 208 - SWANY     ; and so how far along the screen it's drawn
MOST    equ 6               ; how many can follow it
STRAYS  equ 4
NOWHERE     equ 8000h           ; a stray that isn't there

    section .bss
SwanX:      resw 1          ; in 256ths of a dot
Drift:      resw 1
Along:      resw 1          ; how far down the river, in dots; and
Part:       resb 1          ; 256ths of one
Speed:      resw 1          ; 256ths of a dot a frame
Made:       resw 1          ; how many rows of the river there've been
Left:       resb 1          ; where its banks are
Right:      resb 1
Narrow:     resb 1          ; the least there is between them
Rock:       resb 1          ; where the other half of a rock goes, or 0
Clearing:   resb 1          ; rows until there can be another
Count:      resb 1          ; following
Height:     resb 1          ; frames until it's back on the water
Rest:       resb 1          ; and until it can do that again
Safe:       resb 1          ; frames until it can be hurt again
Playing:    resb 1
Time:       resw 1
Points:     resb 5
Best:       resb 5
Paid:       resw 1          ; where the river was when the score last went up
SplashX:    resb 1
SplashY:    resw 1
SplashFor:  resb 1
StrayX:     resb STRAYS
StrayY:     resw STRAYS     ; as far down the river as `Along`
Middle:     resb 32         ; of the river, for each row that's on the map
Trail:      resb 128        ; where the swan was, for each dot down the river
    section .text

main:
    mov si, River
    mov di, TILES + T_RIVER * TILE
    mov cx, (23 + 11) * TILE / 2
    cs rep movsw
    ; Four of the eight shades for each palette, the first in the lowest four bits: 0's white, and 7 black.
    mov ax, 0631h           ; grass
    out SCR_PAL_0, ax
    out SCR_PAL_0 + 6, ax   ; and lilies
    mov ax, 0521h           ; water
    out SCR_PAL_0 + 2, ax
    mov ax, 0741h           ; rocks
    out SCR_PAL_0 + 4, ax
    mov ax, 0070h           ; letters
    out SCR_PAL_0 + 8, ax
    mov ax, 0370h           ; a swan
    out SPR_PAL_0 + 8, ax
    mov ax, 2470h           ; its young
    out SPR_PAL_0 + 10, ax
    mov ax, 0200h           ; and a splash
    out SPR_PAL_0 + 12, ax

    ; The best there's been. (Its first word says whether it's ever been written.)
    xor bx, bx
    call Recall
    cmp ax, 'Cy'
    jne .never
    inc bx
    call Recall
    mov [Best], ax
    inc bx
    call Recall
    mov [Best+2], ax
    inc bx
    call Recall
    mov [Best+4], al
.never:
    mov al, 1
    out LCD_CTRL, al

Title:
    mov byte [Playing], 0
    call NewRiver
    mov di, WORDS
    call Clear
    print 5, 3, 4, Name
    print 1, 6, 4, How1
    print 1, 7, 4, How2
    print 1, 24, 4, Press
    song Stream
.wait:
    call NextFrame
    mov al, 7
    out DISPLAY_CTRL, al
    ; It finds its own way.
    mov bx, [Along]
    add bx, AHEAD + 24
    shr bx, 3
    and bx, 31
    mov ah, [Middle+bx]
    sub ah, 8
    mov al, 0
    sub ax, [SwanX]
    sar ax, 5
    add [SwanX], ax
    mov word [Speed], 0C0h
    call Flow
    call Draw
    test word [Pressed], B_ANY
    jz .wait

    call NewRiver
    mov byte [Playing], 1
    mov di, WORDS
    call Clear
Play:
    call NextFrame
    call Steer
    call Flow
    call Meet
    call Draw
    call Score
    test word [Pressed], B_START
    jz .on
    call Pause
.on:
    cmp byte [Playing], 0
    jne Play

    song Still
    hiss Crash
    mov byte [Safe], 0
    mov si, Best + 5
    mov di, Points + 5
    mov cx, 5
.compare:                   ; the most important figure first
    dec si
    dec di
    mov al, [di]
    cmp al, [si]
    ja .better
    jb .worse
    loop .compare
.worse:
    print 4, 10, 4, Over
    jmp .over
.better:
    mov si, Points
    mov di, Best
    mov cx, 5
    rep movsb
    print 4, 10, 4, Better
    call Unlock
    xor bx, bx
    mov ax, 'Cy'
    call Remember
    inc bx
    mov ax, [Best]
    call Remember
    inc bx
    mov ax, [Best+2]
    call Remember
    inc bx
    mov al, [Best+4]
    call Remember
.over:
    mov cx, 90
.pause:
    push cx
    call NextFrame
    call Draw
    pop cx
    loop .pause
.press:
    call NextFrame
    call Draw
    test word [Pressed], B_ANY
    jz .press
    jmp Title

Pause:
    print 6, 10, 4, Paused
    mov byte [Quiet], 1
    xor ax, ax
    out SOUND_VOL_CH1, ax
    out SOUND_VOL_CH3, ax
.wait:
    call NextFrame
    test word [Pressed], B_START
    jz .wait
    mov byte [Quiet], 0
    print 6, 10, 4, Blank
    ret

Score:
    mov di, PLACE(1, 0)
    mov si, Points
    mov cx, 5
    mov ah, 4 << 1
    call Figures
    mov di, PLACE(12, 0)
    mov si, Best
    mov cx, 5
    mov ah, 4 << 1
    jmp Figures

; ---- The river

NewRiver:
    xor ax, ax
    mov [Along], ax
    mov [Made], ax
    mov [Rock], al
    mov [Count], al
    mov [Height], al
    mov [Rest], al
    mov [Drift], ax
    mov [Paid], ax
    mov [SplashFor], al
    mov byte [Clearing], 24
    mov byte [Safe], 0
    mov byte [Left], 3
    mov byte [Right], 14
    mov byte [Narrow], 9
    mov word [SwanX], 64 << 8
    mov word [Speed], 0C0h
    mov di, Points
    mov cx, 5
    rep stosb
    mov di, StrayY
    mov ax, NOWHERE
    mov cx, STRAYS
    rep stosw
    mov di, Trail
    mov al, 64
    mov cx, 128
    rep stosb
    ; (Then as much of it as can be seen.)
Banks:
    mov ax, [Along]
    shr ax, 3
    add ax, 30
    sub ax, [Made]
    and ax, 1FFFh
    jz .done
    cmp ax, 40
    ja .done
    call Row
    jmp Banks
.done:
    ret

; One more row of the river, which is a column of the map: across it from the left is down that.
Row:
    mov ax, [Made]
    inc word [Made]
    and word [Made], 1FFFh
    and ax, 31
    mov bx, ax
    mov dl, [Left]
    add dl, [Right]
    shl dl, 2
    add dl, 4
    mov [Middle+bx], dl
    add bx, bx
    lea di, [BACK+bx]

    ; Grass, water, then grass again.
    mov cx, 18
    mov dh, 0
.across:
    call Random
    and ax, 0F03h
    mov dl, [Left]
    cmp dh, dl
    jb .grass
    cmp dh, [Right]
    ja .grass
    ; (Most of the water's plain.)
    cmp ah, 6
    jb .ripples
    mov al, 0
.ripples:
    mov ah, 0
    add ax, T_RIVER | P_WATER
    jmp .put
.grass:
    mov ah, 0
    add ax, T_GRASS
.put:
    mov [di], ax
    add di, 64
    inc dh
    loop .across

    ; The banks, each of which goes on as it was, or a step further in or out.
    mov dl, [Left]
    mov dh, 0
    lea di, [BACK+bx]
    mov al, dl
    mov ah, 0
    shl ax, 6
    add di, ax
    call Random
    and al, 7
    cmp al, 2
    jb .leftin
    cmp al, 5
    ja .leftout
.leftsame:
    mov word [di], T_LEFT
    jmp .rightbank
.leftin:
    mov al, [Right]
    sub al, dl
    cmp al, [Narrow]
    jbe .leftsame
    mov word [di], T_LEFT + 1
    mov word [di+64], T_LEFT + 2
    inc byte [Left]
    jmp .rightbank
.leftout:
    cmp dl, 1
    jbe .leftsame
    mov word [di], T_LEFT + 3
    mov word [di-64], T_LEFT + 4
    dec byte [Left]
.rightbank:
    mov dl, [Right]
    lea di, [BACK+bx]
    mov al, dl
    mov ah, 0
    shl ax, 6
    add di, ax
    call Random
    and al, 7
    cmp al, 2
    jb .rightin
    cmp al, 5
    ja .rightout
.rightsame:
    mov word [di], T_RIGHT
    jmp .things
.rightin:
    mov al, dl
    sub al, [Left]
    cmp al, [Narrow]
    jbe .rightsame
    mov word [di], T_RIGHT + 1
    mov word [di-64], T_RIGHT + 2
    dec byte [Right]
    jmp .things
.rightout:
    cmp dl, 16
    jae .rightsame
    mov word [di], T_RIGHT + 3
    mov word [di+64], T_RIGHT + 4
    inc byte [Right]

.things:
    ; The far half of a rock that's been started.
    mov al, [Rock]
    or al, al
    jz .norock
    mov byte [Rock], 0
    mov ah, 0
    shl ax, 6
    lea di, [BACK+bx]
    add di, ax
    mov word [di], T_ROCK + 1 | P_ROCK
    mov word [di+64], T_ROCK + 3 | P_ROCK
    ret
.norock:
    cmp byte [Clearing], 0
    je .maybe
    dec byte [Clearing]
    ret
.maybe:
    ; Somewhere in the water, with room on both sides.
    mov cl, [Right]
    sub cl, [Left]
    sub cl, 5
    jbe .none
    call RandomTo
    add al, [Left]
    add al, 2
    mov dl, al
    mov dh, 0
    mov di, dx
    shl di, 6
    add di, BACK
    add di, bx
    call Random
    and al, 15
    cmp al, 7
    jb .rock
    cmp al, 9
    jb .lily
    cmp al, 11
    jae .none
    ; A stray.
    mov si, 0
.find:
    mov ax, [StrayY+si]
    cmp ax, NOWHERE
    je .found
    add si, 2
    cmp si, STRAYS * 2
    jb .find
.none:
    ret
.found:
    mov ax, [Made]
    dec ax
    shl ax, 3
    mov [StrayY+si], ax
    shr si, 1
    mov al, dl
    shl al, 3
    mov [StrayX+si], al
    mov byte [Clearing], 2
    ret
.lily:
    mov word [di], T_LILY | P_LILY
    ret
.rock:
    mov word [di], T_ROCK | P_ROCK
    mov word [di+64], T_ROCK + 2 | P_ROCK
    mov [Rock], dl
    mov byte [Clearing], 4
    ret

; On down the river.
Flow:
    inc word [Time]
    mov ax, [Speed]
    add [Part], al
    mov al, ah
    mov ah, 0
    adc ax, 0
    mov cx, ax
    jz .still
.dot:
    inc word [Along]
    mov bx, [Along]
    and bx, 127
    mov al, [SwanX+1]
    mov [Trail+bx], al
    loop .dot
.still:
    mov al, [Along]
    out SCR1_SCRL_X, al
    ; What's gone past is forgotten.
    mov si, 0
.stray:
    mov ax, [StrayY+si]
    cmp ax, NOWHERE
    je .next
    sub ax, [Along]
    add ax, 8
    jns .next
    mov word [StrayY+si], NOWHERE
.next:
    add si, 2
    cmp si, STRAYS * 2
    jb .stray
    jmp Banks

; ---- The swan

Steer:
    mov ax, [Drift]
    mov bx, ax
    sar bx, 3
    sub ax, bx
    test byte [Held], B_LEFT
    jz .right
    sub ax, 48
.right:
    test byte [Held], B_RIGHT
    jz .move
    add ax, 48
.move:
    mov [Drift], ax
    add ax, [SwanX]
    cmp ah, 128
    ja .edge
    mov [SwanX], ax
.edge:
    ; It gets faster all the time; and more so, or less, for whoever asks.
    mov ax, [Along]
    shr ax, 6
    add ax, 0C0h
    cmp ax, 1C0h
    jbe .speed
    mov ax, 1C0h
.speed:
    ; (The river's narrower further down, too.)
    cmp ax, 100h
    jb .wide
    mov byte [Narrow], 8
    cmp ax, 160h
    jb .wide
    mov byte [Narrow], 7
.wide:
    mov bx, ax
    shr bx, 1
    test byte [Held], B_UP
    jz .slower
    add ax, bx
.slower:
    test byte [Held], B_DOWN
    jz .set
    sub ax, bx
    shr bx, 2
    add ax, bx
.set:
    mov [Speed], ax

    cmp byte [Rest], 0
    je .rested
    dec byte [Rest]
.rested:
    cmp byte [Height], 0
    je .onwater
    dec byte [Height]
    jnz .end
    mov al, [SwanX+1]
    add al, 4
    call Splash
    hiss Down
    ret
.onwater:
    test word [Pressed], B_A | B_B
    jz .end
    cmp byte [Rest], 0
    jne .end
    mov byte [Height], 44
    mov byte [Rest], 170
    hiss Wings
.end:
    ret

; Rings on the water, al across, where the swan is.
Splash:
    mov [SplashX], al
    mov ax, [Along]
    add ax, AHEAD + 4
    mov [SplashY], ax
    mov byte [SplashFor], 24
    ret

; What the swan's touching.
Meet:
    ; The score goes up every 32 dots, by one and one more for each that's following.
    mov ax, [Along]
    sub ax, [Paid]
    cmp ax, 32
    jb .unpaid
    add word [Paid], 32
    mov al, [Count]
    inc al
    mov si, Points
    mov cx, 5
    call Add
.unpaid:
    ; Strays.
    mov si, 0
.stray:
    mov bx, si
    shr bx, 1
    mov ax, [StrayY+si]
    cmp ax, NOWHERE
    je .next
    sub ax, [Along]
    sub ax, AHEAD - 8
    cmp ax, 24
    jae .next
    mov al, [StrayX+bx]
    sub al, [SwanX+1]
    add al, 8
    cmp al, 24
    jae .next
    mov word [StrayY+si], NOWHERE
    sound Cheep
    cmp byte [Count], MOST
    jae .full
    inc byte [Count]
.full:
    mov al, 5
    push si
    mov si, Points
    mov cx, 5
    call Add
    pop si
.next:
    add si, 2
    cmp si, STRAYS * 2
    jb .stray

    ; Rocks and banks, unless it's above them.
    cmp byte [Height], 0
    jne .fine
    cmp byte [Safe], 0
    je .look
    dec byte [Safe]
.fine:
    ret
.look:
    mov bh, [SwanX+1]
    add bh, 8               ; its head, and then both sides
    mov bl, AHEAD + 14
    call Solid
    jc .hurt
    sub bh, 5
    mov bl, AHEAD + 7
    call Solid
    jc .hurt
    add bh, 10
    call Solid
    jnc .fine
.hurt:
    mov al, [SwanX+1]
    add al, 4
    call Splash
    cmp byte [Count], 0
    jne .scatter
    mov byte [Playing], 0
    ret
.scatter:
    shr byte [Count], 1
    mov byte [Safe], 110
    hiss Crash
    sound Lost
    ret

; Carry if there's anything but water bl along the screen and bh down it.
Solid:
    push bx
    mov al, bl
    add al, [Along]
    mov cl, al
    and cl, 7
    shr al, 3
    mov ah, 0
    add ax, ax
    mov si, ax              ; which column of the map
    mov al, bh
    and al, 0F8h
    mov ah, 0
    shl ax, 3
    add si, ax
    mov si, [BACK+si]
    and si, 1FFh
    cmp si, T_GRASS
    jb .water
    cmp si, T_LILY
    jae .water
    ; That tile's own dot: it's water if it's 0.
    shl si, 4
    mov bl, bh
    and bx, 7
    add bx, bx
    mov ax, [TILES+si+bx]
    or al, ah
    shl al, cl
    test al, 80h
    jz .water
    pop bx
    stc
    ret
.water:
    pop bx
    clc
    ret

; ---- What's drawn, every frame

Draw:
    call NewSprites
    ; The swan's first, so it's in front. It comes and goes when it's just been hurt.
    test byte [Safe], 4
    jnz .young
    mov bl, AHEAD
    mov bh, [SwanX+1]
    mov ax, T_SWAN
    cmp byte [Height], 0
    je .water
    add ax, 4
.water:
    call FourSprites
.young:
    ; Each that's following is where the swan was, a bit further back.
    mov cl, [Count]
    mov ch, 0
    jcxz .none
    mov dx, 12
.follow:
    mov bx, [Along]
    sub bx, dx
    and bx, 127
    mov bh, [Trail+bx]
    add bh, 4
    mov bl, AHEAD + 8
    sub bl, dl
    jc .gone
    mov ax, [Time]
    shr ax, 3
    add ax, cx
    and ax, 1
    add ax, T_YOUNG
    call Sprite
.gone:
    add dx, 11
    loop .follow
.none:
    mov si, 0
.stray:
    mov ax, [StrayY+si]
    cmp ax, NOWHERE
    je .next
    sub ax, [Along]
    cmp ax, 224
    jge .next
    mov cx, si
    shr cx, 1
    mov bx, cx
    mov bh, [StrayX+bx]
    mov bl, al
    mov ax, [Time]
    shr ax, 4
    add ax, cx
    and ax, 1
    add ax, T_YOUNG
    call Sprite
.next:
    add si, 2
    cmp si, STRAYS * 2
    jb .stray

    cmp byte [SplashFor], 0
    je .calm
    dec byte [SplashFor]
    mov ax, [SplashY]
    sub ax, [Along]
    mov bl, al
    mov bh, [SplashX]
    mov ax, T_SPLASH
    call Sprite
.calm:
    jmp ShowSprites

; ---- The cartridge's memory: a chip with 64 words, which takes its orders a bit at a time

; The word at bx, in ax.
Recall:
    mov ax, bx
    or ax, 180h             ; read
    out CART_EEP_CMD, ax
    mov al, 10h
    out CART_EEP_CTRL, al
.wait:
    in al, CART_EEP_CTRL
    test al, 1
    jz .wait
    in ax, CART_EEP_DATA
    ret
; It won't be written to until it's been told it's all right.
Unlock:
    mov ax, 130h
    out CART_EEP_CMD, ax
    mov al, 40h
    out CART_EEP_CTRL, al
    ret
; Puts ax at bx.
Remember:
    out CART_EEP_DATA, ax
    mov ax, bx
    or ax, 140h             ; write
    out CART_EEP_CMD, ax
    mov al, 20h
    out CART_EEP_CTRL, al
.wait:
    in al, CART_EEP_CTRL
    test al, 2
    jz .wait
    ret

; ---- Words and noises

Name:   db "CYGNETS", 0
How1:   db "Find your young.", 0
How2:   db "A: over a rock", 0
Press:  db "Press A to start", 0
Paused: db "PAUSED", 0
Blank:  db "      ", 0
Over:   db "ALL ALONE", 0
Better: db "BEST YET!", 0

Cheep:  dw 1900, 0AAh, 1930, 0CCh, 1955, 0BBh, 1955, 0, 1930, 0AAh, 1950, 0BBh, 1965, 0AAh, 1970, 66h, 0
Lost:   dw 1930, 0AAh, 1910, 0AAh, 1890, 99h, 1860, 99h, 1820, 88h, 1780, 77h, 1730, 66h, 1670, 44h, 0
Wings:  dw 1500, 55h, 1600, 77h, 1650, 88h, 1600, 55h, 1500, 22h, 1400, 0, 1400, 0, 1500, 55h, 1600, 77h, 1650, 77h, 1600, 44h, 1500, 22h, 1400, 0, 1400, 0, 1550, 44h, 1600, 55h, 1500, 22h, 0
Down:   dw 1900, 88h, 1850, 99h, 1800, 88h, 1700, 77h, 1600, 66h, 1500, 44h, 1400, 33h, 1300, 11h, 0
Crash:  dw 1300, 0EEh, 1200, 0EEh, 1100, 0CCh, 1000, 0BBh, 1100, 99h, 1000, 88h, 900, 77h, 800, 55h, 700, 44h, 600, 33h, 500, 22h, 0

    %include "lib/cygnets.inc"

    header start, FOR_MONO, UPRIGHT, EEPROM_128, NO_CLOCK
