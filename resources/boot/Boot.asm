; What starts the console when it hasn't got Bandai's own: puts everything the way a cartridge expects to
; find it, and goes to it. It shows nothing, and changes none of the owner's settings.
; Assembled twice: 4 KB for the first console, and 8 for the later ones, with COLOR defined.

    cpu 186
    bits 16
%ifdef COLOR
SIZE    equ 2000h
%else
SIZE    equ 1000h
%endif

    org 0
start:
    cli
    cld
%ifndef COLOR
    ; A Pocket Challenge V2 has a button wired on, and goes straight to its cartridge.
    in al, 0B5h
    test al, 2
    jz console
    xor ax, ax
    mov ss, ax
    mov sp, 2000h
    mov di, 400h
    mov es, ax
    mov si, strapped    ; from memory, as the ROM goes as soon as it's told to
    mov cx, strapped_end - strapped
    push cs
    pop ds
    rep movsb
    mov al, 85h
    jmp 0000h:0400h
strapped:
    out 0A0h, al
    jmp 4000h:0000h
strapped_end:
console:
%endif
    xor ax, ax
    mov es, ax
    mov ss, ax
    mov sp, 2000h

    ; Memory's cleared; but for the colours, which start white.
%ifdef COLOR
    mov al, 8Ah
    out 60h, al
    mov al, 0
    xor di, di
    mov cx, 7F00h
    rep stosw
    dec ax
    mov cx, 100h
    rep stosw
    inc ax
%else
    xor di, di
    mov cx, 2000h
    rep stosw
%endif

    ; The last of this goes in memory, since the ROM won't be there by then.
    mov si, leave_it
    mov di, 400h
    mov cx, leave_end - leave_it
    push cs
    pop ds
    rep movsb

    ; Ports, from a list: which, and what.
    mov si, ports
.port:
    lodsw
    mov dl, al
    mov dh, 0
    mov al, ah
    out dx, al
    cmp dl, 0B6h
    jne .port
    jmp 0000h:0400h

ports:
    db 07h, 0, 10h, 0, 11h, 0, 12h, 0, 13h, 0, 14h, 1
%ifdef COLOR
    db 60h, 0Ah
%endif
    db 80h, 0, 81h, 0, 82h, 0, 83h, 0, 84h, 0, 85h, 0, 86h, 0, 87h, 0, 88h, 0, 89h, 0, 8Ah, 0, 8Bh, 0, 8Ch, 0, 8Fh, 0, 90h, 0, 91h, 0, 94h, 0
%ifdef COLOR
    db 9Eh, 3
%endif
    db 0B0h, 0, 0B2h, 0, 0C0h, 0FFh, 0C1h, 0FFh, 0C2h, 0FFh, 0C3h, 0FFh, 0B5h, 40h, 0B6h, 0FFh

    ; This is what runs from memory. Once the ROM's gone it can look at the cartridge's header, for how
    ; wide it is and how slow; and then it goes to it.
leave_it:
    in al, 0A0h
    or al, 1
    out 0A0h, al
    mov ax, 0FFFFh
    mov ds, ax
    mov ah, [0Ch]
    and ah, 0Ch
    in al, 0A0h
    and al, 0F3h
    or al, ah
    out 0A0h, al
%ifdef COLOR
    mov ax, 0FE00h
    mov ds, ax
    mov ax, 0FF87h
    mov bx, 43h
    mov si, 457h
    mov di, 40Bh
%else
    mov ax, 0FF00h
    mov ds, ax
    mov ax, 0FF85h
    mov bx, 40h
    mov si, 23Dh
    mov di, 40Dh
%endif
    xor cx, cx
    xor dx, dx
    xor bp, bp
    push word 0F082h
    popf
    jmp 0FFFFh:0000h
leave_end:

    times SIZE - 16 - ($ - $$) db 0FFh
    jmp (10000h - (SIZE >> 4)):start
    times SIZE - ($ - $$) db 0FFh
