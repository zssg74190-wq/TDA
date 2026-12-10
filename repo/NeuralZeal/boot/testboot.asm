; QEMU smoke payload for the NeuralZil USB RAM-image loader.
; Loaded from an El Torito no-emulation entry. INT 13h DL=E0 reads 2048-byte ISO blocks.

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
    mov [drv], dl
    call serial_init

    mov si, m_hello
    call print

    ; Read ISO logical block 16 (PVD), one 2048-byte block.
    mov word [dap + 2], 1
    mov dword [dap + 8], 16
    mov dword [dap + 12], 0
    mov word [dap + 4], 0x9000
    mov word [dap + 6], 0
    mov si, dap
    mov dl, [drv]
    mov ah, 0x42
    int 0x13
    jc .fail
    cmp dword [0x9001], 0x30304443      ; "CD00"
    jne .fail
    cmp byte [0x9005], 0x31             ; "1"
    jne .fail

    mov si, m_ext
    call print
    mov si, m_ok
    call print
    jmp halt

.fail:
    mov si, m_fail
    call print
halt:
    cli
    hlt
    jmp halt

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
    mov dx, 0x3FA
    mov al, 0xC7
    out dx, al
    mov dx, 0x3FC
    mov al, 0x0B
    out dx, al
    ret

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

drv: db 0
dap:
    dw 16, 0, 0, 0, 0
    dq 0
m_hello: db 'PAYBOOT ', 0
m_ext:   db 'ELTORITO-2048-READ-OK ', 0
m_ok:    db 'NZUSB-TEST-PASS', 13, 10, 0
m_fail:  db 'E:cdread', 13, 10, 0

; Diagnostic marker checked by stage2 after it copies this boot image.
times 0x1FA - ($ - $$) db 0
db 'NZTB'
times 510 - ($ - $$) db 0
dw 0xAA55
