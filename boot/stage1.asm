[BITS 16]
[ORG 0x7C00]

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti

    mov [boot_drive], dl        ; Save BIOS boot drive number (0x80 for IDE HDD)

    ; Reset disk controller
    xor ah, ah
    int 0x13
    jc disk_error

    ; Load Stage 2 (8 sectors = 4 KB) from LBA 1..8 (CHS: C=0, H=0, S=2..9) to 0x0000:0x7E00
    mov ah, 0x02
    mov al, 8
    mov ch, 0
    mov cl, 2
    mov dh, 0
    mov dl, [boot_drive]
    xor bx, bx
    mov es, bx
    mov bx, 0x7E00
    int 0x13
    jc disk_error

    ; Jump to Stage 2, passing boot_drive in DL
    mov dl, [boot_drive]
    jmp 0x0000:0x7E00

disk_error:
    mov si, err_msg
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

boot_drive db 0
err_msg    db "Home MBR: Disk read error.", 13, 10, 0

; Pad boot code to byte 446 (0x1BE) so the 64-byte MBR Partition Table is preserved
times 446 - ($ - $$) db 0
partition_table:
times 64 db 0
dw 0xAA55
