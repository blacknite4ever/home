[BITS 16]
[ORG 0x7E00]

MEM_INFO_ADDR equ 0x5000
E820_BUF_ADDR equ 0x5020
E820_MAX_ENT  equ 64

stage2_start:
    mov [boot_drive], dl

    ; 1. Enable A20 Gate
    call enable_a20

    ; 1B. Discover Physical RAM (BIOS E820 -> Legacy INT 15h AH=0x88 fallback)
    call detect_memory

    ; 2. Load Kernel (384 sectors = 192 KB) from LBA 9..392 to 0x1000:0x0000 (0x00010000)
    ;    Use BIOS INT 13h LBA (AH=0x42) if supported on HDD, otherwise fall back to CHS (AH=0x02).
    cmp byte [boot_drive], 0x80
    jb .use_chs

    mov ah, 0x41
    mov bx, 0x55AA
    mov dl, [boot_drive]
    int 0x13
    jc .use_chs
    cmp bx, 0xAA55
    jne .use_chs
    test cx, 1
    jz .use_chs

    ; --- LBA Loader Path (INT 13h Extensions AH=0x42) ---
    mov byte [use_lba], 1
    mov word [dap_cnt], 1
    mov dword [dap_lba_lo], 9
    mov word  [dap_seg], 0x1000
    mov word  [sectors_left], 384

.lba_loop:
    cmp word [sectors_left], 0
    je .load_done

    mov ah, 0x42
    mov dl, [boot_drive]
    mov si, dap_packet
    int 0x13
    jc .use_chs                 ; Fallback to CHS if BIOS LBA read fails

    add word  [dap_seg], 0x20
    inc dword [dap_lba_lo]
    dec word  [sectors_left]
    jmp .lba_loop

    ; --- Legacy CHS Fallback Path (INT 13h AH=0x08 + AH=0x02) ---
.use_chs:
    mov word [chs_spt], 18      ; Safe default: 1.44 MB floppy geometry
    mov word [chs_heads], 2

    push es
    xor di, di
    mov es, di
    mov ah, 0x08
    mov dl, [boot_drive]
    int 0x13
    pop es
    jc .chs_geom_done

    and cl, 0x3F
    cmp cl, 0
    je .chs_geom_done
    xor ax, ax
    mov al, cl
    mov [chs_spt], ax

    xor ax, ax
    mov al, dh
    inc ax                      ; DH = max head index (0-based) -> head count
    mov [chs_heads], ax

.chs_geom_done:
    mov word [lba_cur], 9
    mov word [cur_seg], 0x1000
    mov word [sectors_left], 384

.chs_loop:
    cmp word [sectors_left], 0
    je .load_done

    mov byte [retry_cnt], 3
.chs_try:
    call lba_to_chs
    mov ax, [cur_seg]
    mov es, ax
    xor bx, bx
    mov ah, 0x02
    mov al, 1
    mov dl, [boot_drive]
    int 0x13
    jnc .chs_ok

    ; Reset disk controller and retry
    xor ah, ah
    mov dl, [boot_drive]
    int 0x13
    dec byte [retry_cnt]
    jnz .chs_try
    jmp .disk_err

.chs_ok:
    add word [cur_seg], 0x20
    inc word [lba_cur]
    dec word [sectors_left]
    jmp .chs_loop

.load_done:
    ; 2B. Auto-detect HOUSEFS1 RAM-disk at LBA 393 (floppy or USB-Live) & preload to 0x00200000
    call preload_ramdisk
    xor ax, ax
    mov ds, ax
    mov es, ax
    call enable_a20             ; BIOS INT 15h AH=0x87 can disable A20 on exit
.skip_ramdisk:
    ; 3. Set standard 80x25 16-color VGA text mode & copy 8x16 ROM font to 0x6000
    mov ax, 0x0003
    int 0x10

    push ds
    push es
    mov ax, 0x1130
    mov bh, 0x06                ; 8x16 ROM font pointer -> ES:BP
    int 0x10
    mov ax, es
    mov ds, ax
    mov si, bp
    xor ax, ax
    mov es, ax
    mov di, 0x6000
    mov cx, 2048                ; 2048 words = 4096 bytes (256 glyphs x 16)
    cld
    rep movsw
    pop es
    pop ds

    ; 4. Disable interrupts & load GDT
    cli
    lgdt [gdt_descriptor]

    ; 5. Enter 32-bit Protected Mode
    mov eax, cr0
    or eax, 1
    mov cr0, eax

    ; 6. Far jump to flush prefetch queue and load CS with 32-bit Code Selector (0x08)
    jmp dword 0x08:0x10000

.disk_err:
    mov si, err_kernel
.print:
    lodsb
    or al, al
    jz .halt
    mov ah, 0x0E
    int 0x10
    jmp .print
.halt:
    cli
    hlt
    jmp .halt

; ============================================================================
; detect_memory: Populate BootMemInfo at 0x00005000 (E820 -> INT 15h AH=0x88)
; ============================================================================
detect_memory:
    push es
    push di
    push bp
    xor ax, ax
    mov es, ax

    ; Zero 32-byte header at 0x5000
    mov di, MEM_INFO_ADDR
    mov cx, 16
    rep stosw

    mov dword [es:MEM_INFO_ADDR + 0], 0x4D454D48  ; Magic = "HMEM"
    xor eax, eax
    mov al, [boot_drive]
    mov dword [es:MEM_INFO_ADDR + 12], eax        ; BootDrive

    ; Attempt BIOS INT 15h, EAX=0xE820
    mov di, E820_BUF_ADDR
    xor ebx, ebx
    xor bp, bp

.e820_loop:
    mov dword [es:di + 20], 1   ; ACPI 3.0 default valid flag
    mov eax, 0x0000E820
    mov ecx, 24
    mov edx, 0x534D4150         ; "SMAP"
    int 0x15
    jc .e820_done
    cmp eax, 0x534D4150
    jne .e820_done

    jcxz .e820_next
    cmp cl, 20
    jbe .e820_check_len
    test byte [es:di + 20], 1   ; ACPI 3.0 ignore bit
    jz .e820_next

.e820_check_len:
    mov eax, [es:di + 8]
    or  eax, [es:di + 12]
    jz .e820_next               ; Skip 0-length entries

    add di, 24
    inc bp
    cmp bp, E820_MAX_ENT
    jae .e820_done

.e820_next:
    test ebx, ebx
    jnz .e820_loop

.e820_done:
    test bp, bp
    jz .try_int15_88

    mov dword [es:MEM_INFO_ADDR + 4], 1           ; Method = 1 (E820)
    xor eax, eax
    mov ax, bp
    mov dword [es:MEM_INFO_ADDR + 8], eax         ; EntryCount
    jmp .mem_done

.try_int15_88:
    clc
    mov ah, 0x88
    int 0x15
    jc .mem_done
    test ax, ax
    jz .mem_done

    mov dword [es:MEM_INFO_ADDR + 4], 2           ; Method = 2 (INT 15h AH=0x88)
    and eax, 0x0000FFFF
    mov dword [es:MEM_INFO_ADDR + 16], eax        ; ExtMemKb above 1 MB

.mem_done:
    pop bp
    pop di
    pop es
    ret

enable_a20:
    ; 1. Enable A20 Gate (Check -> BIOS INT 15h -> 8042 KBC -> Fast A20 0x92)
    call check_a20
    jnz .a20_done

    ; Method A: BIOS INT 15h AX=0x2401
    mov ax, 0x2401
    int 0x15
    call check_a20
    jnz .a20_done

    ; Method B: 8042 Keyboard Controller (required on many 486 clones)
    cli
    call kbc_wait_in
    mov al, 0xAD                ; Disable keyboard
    out 0x64, al
    call kbc_wait_in
    mov al, 0xD0                ; Read output port
    out 0x64, al
    call kbc_wait_out
    in al, 0x60
    push ax
    call kbc_wait_in
    mov al, 0xD1                ; Write output port
    out 0x64, al
    call kbc_wait_in
    pop ax
    or al, 2                    ; Set A20 bit
    out 0x60, al
    call kbc_wait_in
    mov al, 0xAE                ; Re-enable keyboard
    out 0x64, al
    call kbc_wait_in
    sti
    call check_a20
    jnz .a20_done

    ; Method C: Fast A20 via System Control Port A (0x92)
    in al, 0x92
    test al, 2
    jnz .a20_done
    or al, 2
    and al, 0xFE
    out 0x92, al
.a20_done:
    ret

; Returns AX=1 (ZF=0) if A20 is enabled, AX=0 (ZF=1) if wrapped
check_a20:
    push ds
    push es
    push di
    push si
    xor ax, ax
    mov ds, ax
    mov si, 0x0500
    mov ax, 0xFFFF
    mov es, ax
    mov di, 0x0510

    mov al, [ds:si]
    push ax
    mov al, [es:di]
    push ax

    mov byte [ds:si], 0x00
    mov byte [es:di], 0xFF
    cmp byte [ds:si], 0xFF

    pop ax
    mov [es:di], al
    pop ax
    mov [ds:si], al

    mov ax, 0
    je .a20_off
    mov ax, 1
.a20_off:
    pop si
    pop di
    pop es
    pop ds
    test ax, ax
    ret

kbc_wait_in:
    mov cx, 0xFFFF
.in_loop:
    in al, 0x64
    test al, 2
    jz .in_done
    loop .in_loop
.in_done:
    ret

kbc_wait_out:
    mov cx, 0xFFFF
.out_loop:
    in al, 0x64
    test al, 1
    jnz .out_done
    loop .out_loop
.out_done:
    ret

; Convert 16-bit [lba_cur] to CHS using [chs_spt] and [chs_heads]
lba_to_chs:
    xor dx, dx
    mov ax, [lba_cur]
    div word [chs_spt]
    mov cl, dl
    inc cl
    and cl, 0x3F

    xor dx, dx
    div word [chs_heads]
    mov dh, dl
    mov ch, al
    shl ah, 6
    or cl, ah
    ret


; ============================================================================
; preload_ramdisk: Probe LBA 393 for HOUSEFS1 (Floppy or USB-Live). If found,
; compute total sectors (Floor 0 + Floor 1) and copy to physical 0x00200000.
; Uses 16 KB (32-sector) LBA bursts when available, or 1-sector CHS fallback.
; ============================================================================
preload_ramdisk:
    ; Probe LBA 393 for Floor 0 superblock ("HOUSEFS1")
    mov dword [rd_lba], 393
    mov cx, 1
    call rd_read_sectors
    jc .rd_fail

    mov ax, 0x0900
    mov es, ax
    cmp dword [es:0], 0x53554F48        ; "HOUS"
    jne .rd_fail
    cmp dword [es:4], 0x31534645        ; "EFS1"
    jne .rd_fail

    mov eax, [es:12]                    ; Floor 0 TotalSectors
    add eax, 393                        ; Floor 1 StartLBA
    mov [rd_total_secs], eax

    ; Probe Floor 1 superblock right after Floor 0
    mov [rd_lba], eax
    mov cx, 1
    call rd_read_sectors
    jc .rd_have_total

    mov ax, 0x0900
    mov es, ax
    cmp dword [es:0], 0x53554F48
    jne .rd_have_total
    cmp dword [es:4], 0x31534645
    jne .rd_have_total
    mov eax, [es:12]                    ; Floor 1 TotalSectors
    add [rd_total_secs], eax

.rd_have_total:
    mov eax, [rd_total_secs]
    cmp eax, 65536                      ; Cap at 32 MB
    jbe .rd_cap_ok
    mov eax, 65536
    mov [rd_total_secs], eax
.rd_cap_ok:
    mov [rd_secs_left], eax
    mov dword [rd_lba], 0
    mov dword [rd_base_phys], 0x00200000
    mov byte [rd_use_unreal], 0
    cmp eax, 16384
    jbe .rd_base_ok
    mov dword [rd_base_phys], 0x01000000 ; Load > 8 MB images at 16 MB..48 MB
    mov byte [rd_use_unreal], 1
.rd_base_ok:
    mov eax, [rd_base_phys]
    mov [rd_dst_phys], eax

.rd_loop:
    mov eax, [rd_secs_left]
    test eax, eax
    jz .rd_done

    mov cx, 1
    cmp byte [use_lba], 0
    je .rd_chunk_ok
    cmp eax, 32                         ; 32 sectors = 16 KB bounce at 0x9000..0xCFFF
    jae .rd_use_32
    mov cx, ax
    jmp .rd_chunk_ok
.rd_use_32:
    mov cx, 32

.rd_chunk_ok:
    push cx
    call rd_read_sectors
    pop cx
    jc .rd_fail

    cmp byte [rd_use_unreal], 0
    jne .rd_copy_hi

    ; Patch 24-bit destination base in int15_gdt (entry 0x18)
    mov eax, [rd_dst_phys]
    mov word [int15_gdt + 0x1A], ax
    shr eax, 16
    mov byte [int15_gdt + 0x1C], al

    push cx
    shl cx, 8                           ; sectors * 256 = words to copy
    xor ax, ax
    mov es, ax
    mov si, int15_gdt
    mov ah, 0x87
    int 0x15
    pop cx
    jc .rd_fail
    jmp .rd_copy_done

.rd_copy_hi:
    call rd_copy_unreal
.rd_copy_done:

    movzx eax, cx
    add [rd_lba], eax
    sub [rd_secs_left], eax
    shl eax, 9                          ; sectors * 512 bytes
    add [rd_dst_phys], eax
    jmp .rd_loop

.rd_done:
    xor ax, ax
    mov es, ax
    mov eax, [rd_total_secs]
    mov dword [es:MEM_INFO_ADDR + 20], eax
    mov eax, [rd_base_phys]
    mov dword [es:MEM_INFO_ADDR + 24], eax
.rd_fail:
    ret

; Copy CX sectors from 0x00009000 to [rd_dst_phys] (>= 16 MB) via flat 4 GB cache
rd_copy_unreal:
    push cx
    push esi
    push edi
    push ds
    push es
    cli
    lgdt [gdt_descriptor]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp $+2
    mov bx, 0x10
    mov ds, bx
    mov es, bx
    and al, 0xFE
    mov cr0, eax
    jmp $+2
    xor bx, bx
    mov ds, bx
    mov es, bx
    mov esi, 0x00009000
    mov edi, [rd_dst_phys]
    movzx ecx, cx
    shl ecx, 7                          ; sectors * 128 dwords = sectors * 512 bytes
    cld
    a32 rep movsd
    sti
    pop es
    pop ds
    pop edi
    pop esi
    pop cx
    ret

; Read CX sectors from [rd_lba] into 0x0900:0x0000 (CF=0 ok, CF=1 fail)
rd_read_sectors:
    mov byte [retry_cnt], 3
    cmp byte [use_lba], 0
    je .rd_chs_try

.rd_lba_try:
    mov word [dap_cnt], cx
    mov word [dap_seg], 0x0900
    mov eax, [rd_lba]
    mov [dap_lba_lo], eax
    mov ah, 0x42
    mov dl, [boot_drive]
    mov si, dap_packet
    int 0x13
    jnc .rd_io_ok
    xor ah, ah
    mov dl, [boot_drive]
    int 0x13
    dec byte [retry_cnt]
    jnz .rd_lba_try
    stc
    ret

.rd_chs_try:
    mov ax, [rd_lba]
    mov [lba_cur], ax
    call lba_to_chs
    mov ax, 0x0900
    mov es, ax
    xor bx, bx
    mov ah, 0x02
    mov al, 1
    mov dl, [boot_drive]
    int 0x13
    jnc .rd_io_ok
    xor ah, ah
    mov dl, [boot_drive]
    int 0x13
    dec byte [retry_cnt]
    jnz .rd_chs_try
    stc
    ret

.rd_io_ok:
    clc
    ret

rd_dst_phys   dd 0x00200000
rd_base_phys  dd 0x00200000
rd_use_unreal db 0
rd_lba        dd 0
rd_total_secs dd 0
rd_secs_left  dd 0
use_lba       db 0

align 8
int15_gdt:
    dq 0x0000000000000000
    dq 0x0000000000000000
    dw 0xFFFF, 0x9000
    db 0x00, 0x93, 0x00, 0x00
    dw 0xFFFF, 0x0000
    db 0x20, 0x93, 0x00, 0x00
    dq 0x0000000000000000
    dq 0x0000000000000000

boot_drive   db 0
retry_cnt    db 0
sectors_left dw 0
lba_cur      dw 9
cur_seg      dw 0x1000
chs_spt      dw 18
chs_heads    dw 2
err_kernel   db "Stage 2: Failed loading kernel (LBA/CHS).", 13, 10, 0

align 4
dap_packet:
    db 0x10
    db 0x00
dap_cnt:
    dw 1
    dw 0x0000
dap_seg:
    dw 0x1000
dap_lba_lo:
    dd 9
    dd 0

align 8
gdt_start:
    dq 0x0000000000000000
    dw 0xFFFF, 0x0000
    db 0x00, 10011010b, 11001111b, 0x00
    dw 0xFFFF, 0x0000
    db 0x00, 10010010b, 11001111b, 0x00
gdt_end:

gdt_descriptor:
    dw gdt_end - gdt_start - 1
    dd gdt_start

times 4096 - ($ - $$) db 0
