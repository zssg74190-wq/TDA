; ============================================================================
; stage1.asm - NZUSB MBR boot sector (512 bytes), legacy BIOS, USB flash boot.
; Loads stage2 (LBA 1..63) to 0x0000:0x8000 via INT 13h extensions (BIOS reads
; the USB stick for us), then jumps to it. Config block at offset 0x180 is
; patched by make_usb.sh (payload LBA/size, RAM target).
; Build: nasm -f bin stage1.asm -o stage1.bin
; ============================================================================
bits 16
org 0x7C00

start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti
    mov [boot_drive], dl
    call serial_init
    mov si, msg_hello
    call print
    ; Snapshot DL before any BIOS disk services.
    mov al, [boot_drive]
    mov dx, 0x3F8
    out dx, al

    ; reset the boot disk (USB stick via BIOS)
    mov ah, 0x00
    mov dl, [boot_drive]
    int 0x13

    ; require INT 13h extensions (present on all USB-boot BIOSes)
    mov ah, 0x41
    mov bx, 0x55AA
    mov dl, [boot_drive]
    int 0x13
    jc .noext
    cmp bx, 0xAA55
    jne .noext

    ; read stage2: 63 sectors from LBA 1 -> 0x0000:0x8000
    mov word [dap + 2], 63
    mov dword [dap + 8], 1
    mov dword [dap + 12], 0
    mov word [dap + 4], 0x8000
    mov word [dap + 6], 0
    mov cx, 3
.retry:
    push cx
    mov si, dap
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13
    pop cx
    jnc .loaded
    push cx
    mov ah, 0x00
    mov dl, [boot_drive]
    int 0x13
    pop cx
    loop .retry
    mov si, msg_err
    call print
    jmp halt

.loaded:
    cmp dword [0x8000], 0x32535A4E      ; 'NZS2'
    jne .badimg
    ; Mark and snapshot the exact DL handed to stage2.
    mov dx, 0x3F8
    mov al, '>'
    out dx, al
    mov al, [boot_drive]
    out dx, al
    mov si, cfg                ; config pointer for stage2
    mov dl, [boot_drive]
    jmp 0x0000:0x8004      ; skip the 4-byte NZS2 signature; execute the jump-to-entry stub

.badimg:
    mov si, msg_bad
    call print
    jmp halt
.noext:
    mov si, msg_noext
    call print
    jmp halt

halt:
    cli
    hlt
    jmp halt

; Configure COM1 at 115200 8N1 for serial boot diagnostics.
serial_init:
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 0x80
    out dx, al
    mov dx, 0x3F8
    mov al, 1
    out dx, al
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 3
    out dx, al
    ret

; print: ASCIIZ at DS:SI -> INT 10h teletype + COM1 mirror (for QEMU -serial)
print:
    pusha
.loop:
    lodsb
    test al, al
    jz .done
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    mov dx, 0x3F8
    out dx, al
    jmp .loop
.done:
    popa
    ret

boot_drive: db 0
dap:
    dw 16, 0, 0, 0, 0
    dq 0
msg_hello: db 'NZUSB1 ', 0
msg_err:   db 'E:read', 0
msg_bad:   db 'E:s2magic', 0
msg_noext: db 'E:noext', 0

; ---- pad code area up to config block at 0x180 ----
times 0x180 - ($ - $$) db 0

; config block (patched by make_usb.sh), 7 dwords
cfg:
    dd 0x46435A4E          ; 'NZCF'
    dd 2048                ; payload_lba
    dd 0                   ; payload_sectors (patched)
    dd 1                   ; stage2_lba
    dd 63                  ; stage2_sectors
    dd 0x01000000          ; ram_target (16 MB)
    dd 0                   ; boot_image_lba (filled by stage2)

; ---- partition table at 0x1BE (one active entry; patched by builder) ----
times 0x1BE - ($ - $$) db 0
    db 0x80                ; active
    db 0xFE, 0xFF, 0xFF    ; CHS start (dummy, LBA used)
    db 0x83                ; type: Linux/native
    db 0xFE, 0xFF, 0xFF    ; CHS end (dummy)
    dd 2048                ; partition start LBA (patched)
    dd 0                   ; partition sectors (patched)
    times 48 db 0          ; entries 2..4 empty
    dw 0xAA55
