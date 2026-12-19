; ============================================================================
; Home Ring 0 NIC Driver: Realtek RTL8029AS PCI (DRAWER:RTL8029.DRV)
; Slot: 0xD0000000 | ABI: HDRV v1 (on-disk header at 0xCFFFFFE0)
; PCI ID: 10EC:8029 (DP8390-compatible Remote DMA in BAR0 I/O space)
; ============================================================================
[BITS 32]
[ORG 0xCFFFFFE0]

; --- 32-byte HDRV v1 On-Disk Header ---
drv_header:
    db "HDRV"
    dw 1                        ; Version = 1
    dw 0                        ; Flags = 0
    dd 0                        ; EntryOffset = 0 (drv_init at 0xD0000000)
    dd drv_end - drv_init       ; CodeSize
    dd 0                        ; DataSize
    dd 0                        ; BssSize
    dd 1                        ; ApiVersion = 1
    dd 0xD0000000               ; LoadBase (NIC slot)

; DP8390 / RTL8029 Ring Pages (16 KB SRAM window: 0x40..0x80)
%define NE_PSTART 0x46
%define NE_PSTOP  0x80
%define NE_TXPAGE 0x40

; ============================================================================
; int cdecl drv_init(DrvKernelApi *api)  @ 0xD0000000
; ============================================================================
drv_init:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov eax, [ebp + 8]
    test eax, eax
    jz .not_found
    mov [api_ptr], eax

    ; 1. Scan PCI Bus 0..3, Dev 0..31, Func 0 for RTL8029AS (10EC:8029)
    xor ebx, ebx                ; bus = 0
.bus_loop:
    xor esi, esi                ; dev = 0
.dev_loop:
    push dword 0                ; reg 0x00 (VID/DID)
    push dword 0                ; fn 0
    push esi                    ; dev
    push ebx                    ; bus
    mov eax, [api_ptr]
    call [eax + 4]              ; PciRead32
    add esp, 16

    cmp eax, 0x802910EC
    je .found_pci

    inc esi
    cmp esi, 32
    jl .dev_loop
    inc ebx
    cmp ebx, 4
    jl .bus_loop
    jmp .not_found

.found_pci:
    mov [pci_bus], ebx
    mov [pci_dev], esi

    ; Read BAR0 (I/O Base) at reg 0x10
    push dword 0x10
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16
    test eax, 1
    jz .not_found
    and eax, 0xFFFFFFFC
    test eax, eax
    jz .not_found
    mov [io_base], ax

    ; Read IRQ Line at reg 0x3C
    push dword 0x3C
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16
    mov [nic_ops + 22], al

    ; Enable PCI I/O Space (bit 0) + Bus Mastering (bit 2) in Command (0x04)
    push dword 0x04
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16
    or eax, 0x05
    push eax
    push dword 0x04
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 8]              ; PciWrite32
    add esp, 20

    ; 2. Hardware reset via io_base + 0x1F
    mov dx, [io_base]
    add dx, 0x1F
    in al, dx
    out dx, al

    ; Wait for ISR.RST (bit 7)
    mov dx, [io_base]
    add dx, 0x07
    mov ecx, 50000
.rst_wait:
    in al, dx
    test al, 0x80
    jnz .rst_ok
    loop .rst_wait
    jmp .not_found
.rst_ok:
    mov al, 0xFF
    out dx, al

    ; Stop NIC, Page 0, No DMA (CR = 0x21)
    mov dx, [io_base]
    mov al, 0x21
    out dx, al

    ; DCR = 0x49 (16-bit word DMA, normal mode, 8-byte FIFO)
    mov dx, [io_base]
    add dx, 0x0E
    mov al, 0x49
    out dx, al

    ; Clear RBCR0/1, IMR, ISR, RCR=0x20 (monitor), TCR=0x02 (loopback)
    mov dx, [io_base]
    add dx, 0x0A
    xor al, al
    out dx, al
    inc dx
    out dx, al

    mov dx, [io_base]
    add dx, 0x0F
    xor al, al
    out dx, al

    mov dx, [io_base]
    add dx, 0x07
    mov al, 0xFF
    out dx, al

    mov dx, [io_base]
    add dx, 0x0C
    mov al, 0x20
    out dx, al
    inc dx
    mov al, 0x02
    out dx, al

    ; Read 6-byte MAC address from PROM via Remote DMA (1 byte per word)
    mov dx, [io_base]
    add dx, 0x0A
    mov al, 12
    out dx, al
    inc dx
    xor al, al
    out dx, al

    mov dx, [io_base]
    add dx, 0x08
    xor al, al
    out dx, al
    inc dx
    out dx, al

    mov dx, [io_base]
    mov al, 0x0A
    out dx, al

    mov dx, [io_base]
    add dx, 0x10
    mov edi, nic_ops + 16
    mov ecx, 6
.prom_loop:
    in ax, dx
    stosb
    loop .prom_loop

    ; Configure RX ring: PSTART=0x46, PSTOP=0x80, BNRY=0x46, TPSR=0x40
    mov dx, [io_base]
    add dx, 0x01
    mov al, NE_PSTART
    out dx, al
    inc dx
    mov al, NE_PSTOP
    out dx, al
    inc dx
    mov al, NE_PSTART
    out dx, al
    inc dx
    mov al, NE_TXPAGE
    out dx, al

    ; Switch to Page 1 (CR = 0x61) to program PAR0..5, CURR, MAR0..7
    mov dx, [io_base]
    mov al, 0x61
    out dx, al

    mov dx, [io_base]
    inc dx
    mov esi, nic_ops + 16
    mov ecx, 6
.par_loop:
    lodsb
    out dx, al
    inc dx
    loop .par_loop

    mov dx, [io_base]
    add dx, 0x07
    mov al, NE_PSTART + 1
    out dx, al
    mov byte [next_pkt], NE_PSTART + 1

    mov dx, [io_base]
    add dx, 0x08
    mov al, 0xFF
    mov ecx, 8
.mar_loop:
    out dx, al
    inc dx
    loop .mar_loop

    ; Back to Page 0, clear ISR, enable Broadcast RX, normal TX, Start NIC
    mov dx, [io_base]
    mov al, 0x21
    out dx, al
    add dx, 0x07
    mov al, 0xFF
    out dx, al
    mov dx, [io_base]
    add dx, 0x0C
    mov al, 0x04                ; RCR = Accept Broadcast
    out dx, al
    inc dx
    xor al, al                  ; TCR = Normal
    out dx, al
    mov dx, [io_base]
    mov al, 0x22                ; Start NIC
    out dx, al

    push dword nic_ops
    mov eax, [api_ptr]
    call [eax + 20]             ; RegisterNic
    add esp, 4
    jmp .done

.not_found:
    xor eax, eax
.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int cdecl rtl8029_send(uint8_t *buf, uint32_t len)
; ============================================================================
rtl8029_send:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov esi, [ebp + 8]
    mov ecx, [ebp + 12]
    cmp ecx, 14
    jb .s_err
    cmp ecx, 1518
    ja .s_err

    mov ebx, ecx
    cmp ebx, 60
    jae .len_ok
    mov ebx, 60
.len_ok:
    mov eax, ebx
    inc eax
    and eax, 0xFFFFFFFE
    mov [tx_dma_len], eax

    ; Page 0, clear RDC bit in ISR
    mov dx, [io_base]
    mov al, 0x22
    out dx, al
    add dx, 0x07
    mov al, 0x40
    out dx, al

    ; Set RBCR0/1 = tx_dma_len, RSAR0/1 = NE_TXPAGE:00
    mov dx, [io_base]
    add dx, 0x0A
    mov eax, [tx_dma_len]
    out dx, al
    inc dx
    mov al, ah
    out dx, al
    mov dx, [io_base]
    add dx, 0x08
    xor al, al
    out dx, al
    inc dx
    mov al, NE_TXPAGE
    out dx, al

    ; Start Remote DMA Write (CR = 0x12)
    mov dx, [io_base]
    mov al, 0x12
    out dx, al

    ; Write words to data port (io_base + 0x10), zero-padding if len < 60
    mov dx, [io_base]
    add dx, 0x10
    xor edi, edi
.w_loop:
    cmp edi, [tx_dma_len]
    jae .w_done
    xor ax, ax
    cmp edi, ecx
    jae .lo_zero
    mov al, [esi + edi]
.lo_zero:
    inc edi
    cmp edi, ecx
    jae .hi_zero
    mov ah, [esi + edi]
.hi_zero:
    inc edi
    out dx, ax
    jmp .w_loop
.w_done:

    ; Program TPSR, TBCR0/1, and trigger Transmit (CR = 0x26)
    mov dx, [io_base]
    add dx, 0x04
    mov al, NE_TXPAGE
    out dx, al
    inc dx
    mov al, bl
    out dx, al
    inc dx
    mov al, bh
    out dx, al
    mov dx, [io_base]
    mov al, 0x26
    out dx, al

    mov eax, ebx
    jmp .s_done

.s_err:
    mov eax, -1
.s_done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int cdecl rtl8029_poll(uint8_t *outBuf, uint32_t maxLen)
; ============================================================================
rtl8029_poll:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    ; Read CURR from Page 1
    mov dx, [io_base]
    mov al, 0x62
    out dx, al
    add dx, 0x07
    in al, dx
    mov bl, al

    ; Return to Page 0
    mov dx, [io_base]
    mov al, 0x22
    out dx, al

    cmp bl, [next_pkt]
    je .p_empty

    ; Read 4-byte DP8390 header at (next_pkt << 8)
    mov dx, [io_base]
    add dx, 0x0A
    mov al, 4
    out dx, al
    inc dx
    xor al, al
    out dx, al
    mov dx, [io_base]
    add dx, 0x08
    xor al, al
    out dx, al
    inc dx
    mov al, [next_pkt]
    out dx, al
    mov dx, [io_base]
    mov al, 0x0A
    out dx, al

    mov dx, [io_base]
    add dx, 0x10
    in ax, dx
    mov [hdr_next], ah
    in ax, dx
    movzx ecx, ax
    cmp ecx, 8
    jbe .p_skip
    sub ecx, 8
    mov eax, [ebp + 12]
    cmp ecx, eax
    jbe .p_len_ok
    mov ecx, eax
.p_len_ok:
    mov ebx, ecx
    inc ecx
    and ecx, 0xFFFFFFFE

    ; Read payload starting at (next_pkt << 8) + 4
    mov dx, [io_base]
    add dx, 0x0A
    mov al, cl
    out dx, al
    inc dx
    mov al, ch
    out dx, al
    mov dx, [io_base]
    add dx, 0x08
    mov al, 4
    out dx, al
    inc dx
    mov al, [next_pkt]
    out dx, al
    mov dx, [io_base]
    mov al, 0x0A
    out dx, al

    mov dx, [io_base]
    add dx, 0x10
    mov edi, [ebp + 8]
    shr ecx, 1
.r_loop:
    in ax, dx
    stosw
    loop .r_loop
    jmp .p_advance

.p_skip:
    xor ebx, ebx
.p_advance:
    mov al, [hdr_next]
    mov [next_pkt], al
    dec al
    cmp al, NE_PSTART
    jae .bnry_ok
    mov al, NE_PSTOP - 1
.bnry_ok:
    mov dx, [io_base]
    add dx, 0x03
    out dx, al

    mov eax, ebx
    jmp .p_done

.p_empty:
    xor eax, eax
.p_done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; --- Driver Data ---
api_ptr    dd 0
pci_bus    dd 0
pci_dev    dd 0
io_base    dw 0
           dw 0
next_pkt   db NE_PSTART + 1
hdr_next   db 0
           dw 0
tx_dma_len dd 0

nic_ops:
    db "RTL8029", 0, 0, 0, 0, 0, 0, 0, 0, 0   ; NameBuf (16 B)
    db 0, 0, 0, 0, 0, 0                       ; Mac (6 B)
    db 0                                      ; IrqLine
    db 0                                      ; Flags
    dd rtl8029_send                           ; SendFn
    dd rtl8029_poll                           ; PollFn

drv_end:
