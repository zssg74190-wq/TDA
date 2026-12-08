; ============================================================================
; testboot.asm - test payload boot sector for QEMU verification of NZUSB.
; Chainloaded by stage2 from the RAM image. Verifies:
;   1. We are running (prints via INT 10h + COM1).
;   2. INT 13h is served from RAM: reads LBA 16 (ISO PVD) with AH=42 and
;      checks the 'CD001' signature. Also tests CHS read (AH=02).
; Build: nasm -f bin testboot.asm -o testboot.bin (512 bytes, padded)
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
    mov [drv], dl
    mov si, m_hello
    call print

    ; extended read: LBA 16 (PVD), 1 sector -> 0x0000:0x9000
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
    cmp dword [0x9001], 0x30304443      ; 'CD00'
    jne .fail
    cmp byte [0x9005], 0x31             ; '1'
    jne .fail
    mov si, m_ext
    call print

    ; CHS read of LBA 16 with HDD geometry 16 heads / 63 spt:
    ; lba16 -> cyl 0, head 0, sector 17
    mov dl, [drv]
    mov ah, 0x02
    mov al, 1
    mov ch, 0
    mov cl, 17
    mov dh, 0
    mov bx, 0x9800
    int 0x13
    jc .fail2
    cmp dword [0x9801], 0x30304443
    jne .fail2
    mov si, m_chs
    call print

    mov si, m_ok
    call print
    jmp halt
.fail:
    mov si, m_fext
    call print
    jmp halt
.fail2:
    mov si, m_fchs
    call print
    jmp halt
halt:
    cli
    hlt
    jmp halt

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
dap: dw 16, 0, 0, 0, 0
     dq 0
m_hello: db 'PAYBOOT ', 0
m_ext:   db 'EXT13-OK ', 0
m_chs:   db 'CHS13-OK ', 0
m_ok:    db 'NZUSB-TEST-PASS', 13, 10, 0
m_fext:  db 'E:ext13', 0
m_fchs:  db 'E:chs13', 0

times 510 - ($ - $$) db 0
dw 0xAA55
