; ============================================================================
; stage2.asm - NZUSB stage2 loader, legacy BIOS, real mode.
;
; What it does (this is the "USB bootloader" core):
;   1. Enables A20, checks RAM via E820.
;   2. Reads the WHOLE payload (ZealOS ISO) from the USB stick via BIOS INT 13h
;      in 32KB chunks and moves it to high RAM (default 16MB) via INT 15h 87h.
;   3. Writes a RAM-disk descriptor at physical 0x90000 for the HolyC kernel
;      module RamDisk.HC (magic 'NZRD', phys addr, size).
;   4. Parses El Torito (PVD -> boot catalog -> media type + boot image LBA).
;   5. Hooks INT 13h: serves the RAM copy as a virtual disk (DL=0xE0/0x80/0x00),
;      so the native ZealOS boot chain runs unchanged WITHOUT any USB driver.
;   6. Chainloads the native boot sector at 0x7C00.
;
; After the 64-bit kernel takes over, BIOS is gone: RamDisk.HC serves the same
; RAM image to the kernel (integration point documented in docs/USB-BOOT.md).
;
; Build: nasm -f bin stage2.asm -o stage2.bin   (padded to 63 sectors)
; Entry: DL = BIOS boot drive, SI = config block pointer (from stage1)
; ============================================================================
bits 16
org 0x8000

%define CFG        0x600      ; config copy: 8 dwords
%define GDT        0x500      ; GDT for INT 15h 87h moves
%define CHUNK_SEG  0x2000     ; 32KB chunk buffer at 0x20000
%define DESC_SEG   0x0070     ; RAM-disk descriptor at physical 0x700 (below kernel load area)

db 'NZS2'                       ; signature checked by stage1
jmp entry

entry:
    cld
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    mov [boot_drive], dl
    call serial_init
    ; Raw snapshots of the boot drive before and after the E820 memory scan.
    mov si, msg_dbg_entry_drive
    call print
    mov al, [boot_drive]
    mov dx, 0x3F8
    out dx, al
    ; Stage1 is loaded at 0000:7C00; config is expected at physical 0x7D80.
    ; Print the source magic bytes before copying to reveal address/layout faults.
    push si
    push cx
    mov si, 0x7D80
    mov cx, 4
dbg_cfg_magic:
    lodsb
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    mov dx, 0x3F8
    out dx, al
    loop dbg_cfg_magic
    pop cx
    pop si
    mov si, 0x7D80
    mov di, CFG
    mov cx, 16                  ; 32 bytes config
    rep movsw
    mov si, msg_s2
    call print
    cmp dword [CFG], 0x46435A4E ; 'NZCF'
    jne err_cfg

    call a20
    call check_ram
    call load_payload
    call write_desc
    call parse_eltorito
    call install_hook
    call chainload
    jmp halt

err_cfg:
    mov si, msg_ecfg
    call print
    jmp halt
err_ram:
    mov si, msg_eram
    call print
    jmp halt
err_read:
    mov si, msg_eread
    call print
    mov al, [bios_status]
    call print_hex8
    jmp halt
err_move:
    mov si, msg_emove
    call print
    jmp halt
halt:
    cli
    hlt
    jmp halt

; ---------------------------------------------------------------------------
; Initialize COM1 at 115200 8N1 for serial diagnostics.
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

; Print EAX as eight hexadecimal digits to VGA and COM1.
print_hex32:
    push eax
    push ebx
    mov ebx, eax
    mov eax, ebx
    shr eax, 24
    call print_hex8
    mov eax, ebx
    shr eax, 16
    call print_hex8
    mov eax, ebx
    shr eax, 8
    call print_hex8
    mov eax, ebx
    call print_hex8
    pop ebx
    pop eax
    ret

; Print AL as two hexadecimal digits to VGA and COM1.
print_hex8:
    push ax
    push bx
    mov [hex_byte], al
    shr al, 4
    call print_hex_nibble
    mov al, [hex_byte]
    and al, 0x0F
    call print_hex_nibble
    pop bx
    pop ax
    ret
print_hex_nibble:
    and al, 0x0F
    cmp al, 9
    jbe .digit
    add al, 'A' - 10
    jmp .emit
.digit:
    add al, '0'
.emit:
    ; Emit the diagnostic byte to UART before BIOS video services. Some
    ; INT 10h implementations modify AL, which would corrupt serial logs.
    mov dx, 0x3F8
    out dx, al
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    ret

; print: ASCIIZ DS:SI -> INT 10h + COM1 mirror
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

; ---------------------------------------------------------------------------
a20:
    in al, 0x92
    test al, 2
    jnz .done
    or al, 2
    and al, 0xFD
    out 0x92, al
    call .w
    mov al, 0xAD
    out 0x64, al
    call .w
    mov al, 0xD0
    out 0x64, al
    call .w2
    in al, 0x60
    push ax
    call .w
    mov al, 0xD1
    out 0x64, al
    call .w
    pop ax
    or al, 2
    out 0x60, al
    call .w
    mov al, 0xAE
    out 0x64, al
    call .w
.done:
    ret
.w:
    in al, 0x64
    test al, 2
    jnz .w
    ret
.w2:
    in al, 0x64
    test al, 1
    jz .w2
    ret

; ---------------------------------------------------------------------------
; check_ram: choose the highest usable E820 range for the RAM ISO.
; KStart16 trims that range at CFG.ram_target so the kernel allocator cannot
; overwrite the image after BIOS services disappear.
check_ram:
    pusha
    mov dword [best_target], 0
    xor ebx, ebx
    mov di, 0x1000
.loop:
    ; Re-establish real-mode segments around BIOS E820 calls. Some firmware
    ; does not reliably preserve DS/ES; both the map buffer and our globals
    ; are addressed through segment zero.
    push ds
    push es
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov di, 0x1000
    mov eax, 0xE820
    mov edx, 0x534D4150
    mov ecx, 24
    int 0x15
    pop es
    pop ds
    jc .done
    cmp eax, 0x534D4150
    jne .done
    cmp dword [di + 16], 1      ; usable memory only
    jne .next
    cmp dword [di + 4], 0       ; base must be below 4G
    jne .next
    cmp dword [di + 12], 0      ; region length must fit below 4G
    jne .next
    mov eax, [di]               ; region base
    mov edx, [di + 8]           ; region length
    add edx, eax                ; region end
    jc .next
    mov ecx, [CFG + 8]          ; payload sectors
    shl ecx, 9                  ; payload bytes
    sub edx, ecx                ; candidate payload start at region end
    jc .next
    and edx, 0xFFFFF000         ; 4K alignment
    cmp edx, eax
    jb .next                    ; this E820 range is too small
    cmp edx, [best_target]
    jbe .next
    mov [best_target], edx
.next:
    test ebx, ebx
    jnz .loop
.done:
    mov eax, [best_target]
    test eax, eax
    jz err_ram
    mov [CFG + 20], eax
    popa
    ret

; ---------------------------------------------------------------------------
; load_payload: chunked INT 13h reads + INT 15h 87h moves to high RAM
load_payload:
    pusha
    ; INT 15h E820 above is firmware code; normalize DS:ES before using the
    ; DAP and stage2 globals.
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov si, msg_dbg_post_e820_drive
    call print
    mov al, [boot_drive]
    mov dx, 0x3F8
    out dx, al

    ; Diagnostic: show BIOS drive, payload LBA/count, and EDD-reported size.
    mov si, msg_dbg_drive
    call print
    mov al, [boot_drive]
    call print_hex8
    mov si, msg_dbg_lba
    call print
    mov eax, [CFG + 4]
    call print_hex32
    mov si, msg_dbg_count
    call print
    mov eax, [CFG + 8]
    call print_hex32

    mov word [edd_params], 30
    push ds
    push es
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov si, edd_params
    mov dl, [boot_drive]
    mov ah, 0x48
    int 0x13
    pop es
    pop ds
    jc .edd_bad
    mov si, msg_dbg_edd
    call print
    mov eax, [edd_params + 16]
    call print_hex32
    jmp .edd_done
.edd_bad:
    mov si, msg_dbg_edd_err
    call print
    mov al, ah
    call print_hex8
.edd_done:
    ; Probe a known-good low LBA using the same DAP buffer and destination.
    mov word [dap + 2], 1
    mov dword [dap + 8], 1
    mov dword [dap + 12], 0
    mov word [dap + 4], 0
    mov word [dap + 6], CHUNK_SEG
    push ds
    push es
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov si, dap
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13
    pop es
    pop ds
    jc .probe_bad
    mov si, msg_dbg_probe_ok
    call print
    jmp .probe_done
.probe_bad:
    mov [bios_status], ah
    mov si, msg_dbg_probe_err
    call print
    mov al, [bios_status]
    call print_hex8
.probe_done:
    mov eax, [CFG + 4]
    mov [cur_lba], eax
    mov eax, [CFG + 20]
    mov [cur_dst], eax
    mov ebx, [CFG + 8]
    xor bp, bp
.loop:
    test ebx, ebx
    jz .done
    mov ecx, 63                  ; stay within conservative legacy BIOS USB transfer limit
    cmp ecx, ebx
    jbe .c1
    mov ecx, ebx
.c1:
    mov [dap + 2], cx
    mov eax, [cur_lba]
    mov [dap + 8], eax
    mov dword [dap + 12], 0
    mov word [dap + 4], 0
    mov word [dap + 6], CHUNK_SEG
    mov di, 3
.retry:
    ; Keep DS:SI pointed at the real-mode DAP and restore segments even if
    ; the BIOS disk service does not preserve them.
    push ds
    push es
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov si, dap
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13
    pop es
    pop ds
    jnc .ok
    mov [bios_status], ah
    dec di
    jz err_read
    push ds
    push es
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ah, 0x00
    mov dl, [boot_drive]
    int 0x13
    pop es
    pop ds
    jmp .retry
.ok:
    movzx ecx, word [dap + 2]
    shl ecx, 8                  ; words = sectors * 256
    mov eax, [cur_dst]
    mov edx, CHUNK_SEG * 16
    call gdt_move
    jc err_move
    movzx ecx, word [dap + 2]
    mov eax, [cur_lba]
    add eax, ecx
    mov [cur_lba], eax
    shl ecx, 9
    add [cur_dst], ecx
    movzx edx, word [dap + 2]
    sub ebx, edx
    inc bp
    test bp, 0xFF
    jnz .loop
    mov si, msg_dot
    call print
    jmp .loop
.done:
    mov si, msg_loaded
    call print
    popa
    ret

; ---------------------------------------------------------------------------
; gdt_move: EAX=destination linear, EDX=source linear, ECX=word count.
; The old INT 15h/87h copier only encoded 24-bit segment bases and silently
; truncated RAM addresses above 16 MiB. Use flat 4-GiB protected-mode segments
; for a bounded REP MOVSB, then return to real mode for the BIOS calls.
gdt_move:
    pushad
    push ds
    push es
    xor bx, bx
    mov ds, bx
    mov es, bx
    mov [copy_src], edx
    mov [copy_dst], eax
    mov [copy_words], ecx
    ; Keep the original 16-bit stack cache; do not promote SS:SP to a stale
    ; 32-bit ESP while the processor is in protected mode.
    mov dx, 0x3F8
    mov al, 'A'
    out dx, al
    cli
    lgdt [gdt_pointer]
    mov al, 'B'
    mov dx, 0x3F8
    out dx, al
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp 0x08:gdt_pm_entry

bits 32
gdt_pm_entry:
    mov dx, 0x3F8
    mov al, 'C'
    out dx, al
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov esi, [copy_src]
    mov edi, [copy_dst]
    mov ecx, [copy_words]
    shl ecx, 1                  ; words -> bytes
    cld
    rep movsb
    mov dx, 0x3F8
    mov al, 'D'
    out dx, al
    ; Switch to a 16-bit protected-mode code segment before clearing PE.
    jmp 0x18:gdt_pm16_exit

bits 16
gdt_pm16_exit:
    mov dx, 0x3F8
    mov al, 'E'
    out dx, al
    mov eax, cr0
    and eax, 0xFFFFFFFE
    mov cr0, eax
    jmp 0x0000:gdt_rm_entry

gdt_rm_entry:
    mov dx, 0x3F8
    mov al, 'F'
    out dx, al
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    pop es
    pop ds
    popad
    mov dx, 0x3F8
    mov al, 'G'
    out dx, al
    sti
    clc
    ret

; ---------------------------------------------------------------------------
; write_desc: NZRD RAM-image descriptor at physical 0x700, retained below ZealOS boot image
write_desc:
    push es
    mov ax, DESC_SEG
    mov es, ax
    mov dword [es:0], 0x44525A4E    ; 'NZRD'
    mov dword [es:4], 1             ; version
    mov eax, [CFG + 20]
    mov [es:8], eax                 ; payload phys lo
    mov dword [es:12], 0
    mov eax, [CFG + 8]
    shl eax, 9
    mov [es:16], eax                ; payload bytes lo
    mov dword [es:20], 0
    pop es
    ret

; ---------------------------------------------------------------------------
; parse_eltorito: PVD(LBA16) -> boot catalog -> media type + boot image LBA
parse_eltorito:
    pusha
    ; El Torito descriptors use 2048-byte logical blocks.
    ; Read the Boot Record Volume Descriptor at ISO LBA 17 (17 * 4 BIOS sectors).
    mov eax, [CFG + 4]
    add eax, 68
    mov [dap + 8], eax
    mov dword [dap + 12], 0
    mov word [dap + 2], 1
    mov word [dap + 4], 0
    mov word [dap + 6], CHUNK_SEG
    mov si, dap
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13
    jc .none
    push ds
    mov ax, CHUNK_SEG
    mov ds, ax
    cmp dword [1], 0x30304443       ; 'CD00'
    jne .none_ds
    cmp byte [5], 0x31              ; '1'
    jne .none_ds
    mov eax, [71]                   ; boot catalog LBA in 2048-byte ISO blocks
    shl eax, 2                      ; convert to 512-byte BIOS sectors
    pop ds
    add eax, [CFG + 4]
    mov [dap + 8], eax
    mov si, dap
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13
    jc .none
    push ds
    mov ax, CHUNK_SEG
    mov ds, ax
    cmp byte [32], 0x88             ; default entry indicator
    jne .none_ds
    movzx eax, byte [33]            ; media type
    mov [media_tmp], eax
    mov eax, [40]                   ; boot image LBA in 2048-byte ISO blocks
    shl eax, 2                      ; store as 512-byte sectors for INT 13h mapping
    pop ds
    mov [CFG + 24], eax
    mov eax, [media_tmp]
    mov [CFG + 28], eax
    jmp .done
.none_ds:
    pop ds
.none:
    mov dword [CFG + 24], 0
    mov dword [CFG + 28], 0
.done:
    push es
    mov ax, DESC_SEG
    mov es, ax
    mov eax, [CFG + 24]
    mov [es:24], eax
    mov eax, [CFG + 28]
    mov [es:28], eax
    pop es
    mov si, msg_elt
    call print
    popa
    ret

; ---------------------------------------------------------------------------
install_hook:
    pusha
    cli
    mov eax, [0x4C]
    mov [old_int13], eax
    mov word [0x4C], int13_handler
    mov word [0x4E], 0
    sti
    popa
    ret

; ---------------------------------------------------------------------------
; chainload: copy native boot sector (512B) from RAM image to 0x7C00, jump.
chainload:
    mov si, msg_dbg_chain
    call print
    mov eax, [CFG + 24]             ; El Torito boot image LBA in 512-byte units
    call print_hex32
    mov si, msg_dbg_ram
    call print
    mov eax, [CFG + 20]
    call print_hex32
    shl eax, 9
    ; Recompute source from the unmodified LBA (EAX was used only for trace).
    mov eax, [CFG + 24]
    shl eax, 9
    add eax, [CFG + 20]
    mov edx, eax                    ; src linear
    mov eax, 0x7C00
    mov ecx, 256                    ; 512 bytes
    call gdt_move
    jc err_move
    mov si, msg_dbg_copied
    call print
    mov eax, [0x7DFA]               ; expected 'NZTB' marker at boot-sector + 0x1FA
    call print_hex32
    cmp eax, 0x42545A4E
    jne .copy_bad
    mov si, msg_dbg_marker_ok
    call print
    mov si, msg_handoff
    call print
    ; El Torito media type 0 is valid No-Emulation and uses virtual CD DL=E0.
    ; Media type 4 is hard-disk emulation; floppy-emulation types use DL=00.
    mov dl, 0xE0
    cmp dword [CFG + 28], 4
    je .hdd
    cmp dword [CFG + 28], 0
    je .go
    mov dl, 0x00
    jmp .go
.hdd:
    mov dl, 0x80
.go:
    xor ax, ax
    mov ds, ax
    mov es, ax
    jmp 0x0000:0x7C00
.copy_bad:
    mov si, msg_dbg_marker_bad
    call print
    jmp halt

; ---------------------------------------------------------------------------
; calc_geom: fill g_heads/g_spt/g_cyls for drive DL (uses CFG media)
calc_geom:
    pusha
    mov byte [g_heads], 16
    mov byte [g_spt], 63
    cmp dl, 0x80
    jae .hdd
    mov al, [CFG + 28]
    cmp al, 1
    je .m12
    cmp al, 3
    je .m28
    mov byte [g_spt], 18
    jmp .fd
.m12:
    mov byte [g_spt], 15
    jmp .fd
.m28:
    mov byte [g_spt], 36
.fd:
    mov byte [g_heads], 2
.hdd:
    mov eax, [CFG + 8]
    xor edx, edx
    movzx ecx, byte [g_heads]
    movzx ebx, byte [g_spt]
    imul ecx, ebx
    test ecx, ecx
    jz .z
    div ecx
.z:
    mov [g_cyls], ax
    popa
    ret

; ---------------------------------------------------------------------------
; serve_calc: EAX=lba(relative), ECX=count -> EDX=src linear; CF=1 if OOB
serve_calc:
    push eax
    push ecx
    cmp dword [CFG + 28], 0
    je .nb
    add eax, [CFG + 24]
.nb:
    mov edx, eax
    add edx, ecx
    cmp edx, [CFG + 8]
    ja .bad
    shl eax, 9
    add eax, [CFG + 20]
    mov edx, eax
    clc
    pop ecx
    pop eax
    ret
.bad:
    stc
    pop ecx
    pop eax
    ret

; ---------------------------------------------------------------------------
; INT 13h hook: serve RAM image for DL=0xE0/0x80/0x00, chain the rest.
int13_handler:
    cmp dl, 0xE0
    je .ours
    cmp dl, 0x80
    je .ours
    test dl, dl
    jz .ours
    jmp far [old_int13]
.ours:
    cmp ah, 0x00
    je .reset
    cmp ah, 0x41
    je .extchk
    cmp ah, 0x08
    je .geom
    cmp ah, 0x02
    je .chs
    cmp ah, 0x42
    je .ext
    cmp ah, 0x15
    je .dtype
    mov ah, 0x01
    stc
    iret
.reset:
    xor ah, ah
    clc
    iret
.extchk:
    mov bx, 0xAA55
    mov cx, 0x0001
    xor ah, ah
    clc
    iret
.dtype:
    push eax
    mov eax, [CFG + 8]
    mov dx, ax
    shr eax, 16
    mov cx, ax
    pop eax
    mov ah, 0x03
    clc
    iret

.geom:
    pusha
    push ds
    push es
    xor ax, ax
    mov ds, ax
    mov es, ax
    call calc_geom
    pop es
    pop ds
    popa
    mov ax, [g_cyls]
    dec ax
    mov ch, al
    mov cl, byte [g_spt]
    and cl, 3Fh
    shr ax, 2
    and ax, 0C0h
    or cl, al
    mov dh, byte [g_heads]
    dec dh
    mov dl, 1
    xor ax, ax
    mov es, ax
    mov di, 0x580
    xor ah, ah
    clc
    iret

.chs:
    mov [cs:req_count], al
    mov [cs:req_cx], cx
    mov [cs:req_dx], dx
    pusha
    push ds
    push es
    xor eax, eax
    mov ax, es
    shl eax, 4
    movzx edx, bx
    add eax, edx
    mov [dst_lin], eax
    xor ax, ax
    mov ds, ax
    call calc_geom
    movzx ebx, byte [req_cx]        ; CH
    mov ax, [req_cx]
    shr ax, 14
    and ax, 3
    shl ax, 8
    or ebx, eax                     ; cylinder
    movzx eax, byte [req_dx + 1]    ; DH
    movzx edx, byte [g_heads]
    imul ebx, edx
    add ebx, eax
    movzx edx, byte [g_spt]
    imul ebx, edx
    movzx eax, byte [req_cx + 1]    ; CL
    and eax, 3Fh
    dec eax
    add ebx, eax                    ; LBA
    mov eax, ebx
    movzx ecx, byte [req_count]
    call serve_calc
    jc .chs_err
    mov eax, [dst_lin]
    movzx ecx, byte [req_count]
    shl ecx, 8
    call gdt_move
    jc .chs_err
    mov byte [res_ah], 0
    mov al, [req_count]
    mov [res_al], al
    mov byte [res_cf], 0
    jmp .chs_out
.chs_err:
    mov byte [res_ah], 04h
    mov byte [res_al], 0
    mov byte [res_cf], 1
.chs_out:
    pop es
    pop ds
    popa
    mov ah, [res_ah]
    mov al, [res_al]
    cmp byte [res_cf], 1
    je .chs_c
    clc
    iret
.chs_c:
    stc
    iret

.ext:
    ; Preserve BIOS drive number before EDX is reused to decode the DAP pointer.
    mov [cs:req_drive], dl
    pusha
    push ds
    push es
    xor eax, eax
    mov ax, ds
    shl eax, 4
    movzx edx, si
    add eax, edx                    ; DAP linear (assumed < 1MB)
    mov edx, eax
    shr edx, 4
    and eax, 0Fh
    mov ds, dx
    mov bx, ax
    mov cx, [bx + 2]
    mov [cs:req_count], cx
    mov eax, [bx + 8]
    mov [cs:req_lba], eax
    movzx edx, word [bx + 4]
    movzx edi, word [bx + 6]
    shl edi, 4
    add edi, edx
    mov [cs:dst_lin], edi
    xor ax, ax
    mov ds, ax
    mov eax, [req_lba]
    movzx ecx, word [req_count]
    ; El Torito no-emulation drives (DL=E0) expose 2048-byte ISO blocks.
    ; Translate their LBA/count to the 512-byte units used by the RAM image.
    cmp byte [req_drive], 0xE0
    jne .ext_units_ready
    shl eax, 2
    shl ecx, 2
.ext_units_ready:
    call serve_calc
    jc .ext_err
    mov eax, [dst_lin]
    movzx ecx, word [req_count]
    cmp byte [req_drive], 0xE0
    jne .ext_words_512
    shl ecx, 10                   ; 2048-byte blocks -> 1024 words each
    jmp .ext_words_ready
.ext_words_512:
    shl ecx, 8                    ; 512-byte sectors -> 256 words each
.ext_words_ready:
    call gdt_move
    jc .ext_err
    mov byte [res_ah], 0
    mov byte [res_cf], 0
    jmp .ext_out
.ext_err:
    mov byte [res_ah], 04h
    mov byte [res_cf], 1
.ext_out:
    pop es
    pop ds
    popa
    mov ah, [res_ah]
    cmp byte [res_cf], 1
    je .ext_c
    clc
    iret
.ext_c:
    stc
    iret

; ---------------------------------------------------------------------------
boot_drive: db 0
media_tmp:  dd 0
cat_lba:    dd 0
cur_lba:    dd 0
cur_dst:    dd 0
bios_status: db 0
hex_byte:   db 0
edd_params: dw 30
            times 28 db 0
copy_src:   dd 0
copy_dst:   dd 0
copy_words: dd 0
align 8
gdt_table:
    dq 0
    dq 0x00CF9A000000FFFF      ; 32-bit flat code
    dq 0x00CF92000000FFFF      ; flat data
    dq 0x00009A000000FFFF      ; 16-bit protected-mode exit code
gdt_end:
gdt_pointer:
    dw gdt_end - gdt_table - 1
    dd gdt_table
best_target: dd 0
old_int13:  dd 0
req_count:  dw 0
req_drive:  db 0
req_cx:     dw 0
req_dx:     dw 0
req_lba:    dd 0
dst_lin:    dd 0
g_heads:    db 0
g_spt:      db 0
g_cyls:     dw 0
res_ah:     db 0
res_al:     db 0
res_cf:     db 0
dap:
    dw 16, 0, 0, 0, 0
    dq 0
msg_s2:      db 'NZS2 ', 0
msg_dot:     db '.', 0
msg_loaded:  db ' RAM-OK ', 0
msg_elt:     db 'ELT-OK ', 0
msg_handoff: db 'HANDOFF', 13, 10, 0
msg_dbg_chain: db ' IMG=', 0
msg_dbg_ram: db ' BASE=', 0
msg_dbg_copied: db ' COPY=', 0
msg_dbg_marker_ok: db ' MARKER-OK', 0
msg_dbg_marker_bad: db ' MARKER-BAD', 0
msg_ecfg:    db 'E:cfg', 0
msg_eram:    db 'E:ram', 0
msg_eread:   db 'E:read', 0
msg_emove:   db 'E:move', 0
msg_dbg_drive:    db ' D=', 0
msg_dbg_lba:      db ' L=', 0
msg_dbg_count:    db ' N=', 0
msg_dbg_edd:      db ' EDD=', 0
msg_dbg_edd_err:  db ' EDDERR=', 0
msg_dbg_probe_ok: db ' P1OK', 0
msg_dbg_probe_err: db ' P1E=', 0
msg_dbg_entry_drive: db ' S2DL=', 0
msg_dbg_post_e820_drive: db ' RAMDL=', 0

times 63 * 512 - ($ - $$) db 0
