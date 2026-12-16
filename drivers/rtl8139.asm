; ============================================================================
; Home Ring 0 NIC Driver: Realtek RTL8139 (DRAWER:RTL8139.DRV)
; ABI: HDRV v1 (loaded by kernel at 0xD0000000, on-disk header at 0xCFFFFFE0)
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
    dd 0                        ; Reserved

; ============================================================================
; int cdecl drv_init(DrvKernelApi *api)  @ 0xD0000000
; ============================================================================
drv_init:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov eax, [ebp + 8]          ; api pointer
    mov [api_ptr], eax

    ; Scan PCI Bus 0..3, Dev 0..31, Func 0 for RTL8139 (VID=0x10EC, DID=0x8139)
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

    cmp eax, 0x813910EC
    je .found_rtl

    inc esi
    cmp esi, 32
    jl .dev_loop
    inc ebx
    cmp ebx, 4
    jl .bus_loop

    xor eax, eax                ; Not found -> return 0 (kernel rolls back)
    jmp .done

.found_rtl:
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
    and eax, 0xFFFFFFFC
    mov [io_base], ax

    ; Read IRQ Line at reg 0x3C
    push dword 0x3C
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16
    mov [nic_ops + 22], al      ; IrqLine

    ; Enable PCI I/O Space (bit 0) + Bus Mastering (bit 2) in Command Reg (0x04)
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

    ; Allocate 3 contiguous 4 KB DMA pages (12 KB) for 8 KB+WRAP RX ring
    mov eax, [api_ptr]
    call [eax + 12]             ; AllocDmaPage (page 0)
    test eax, eax
    jz .fail
    mov [rx_phys], eax
    add eax, 0xC0000000
    mov [rx_virt], eax

    mov eax, [api_ptr]
    call [eax + 12]             ; page 1
    test eax, eax
    jz .fail
    mov eax, [api_ptr]
    call [eax + 12]             ; page 2
    test eax, eax
    jz .fail

    ; Allocate 1 4 KB DMA page for TX bounce buffer
    mov eax, [api_ptr]
    call [eax + 12]
    test eax, eax
    jz .fail
    mov [tx_phys], eax
    add eax, 0xC0000000
    mov [tx_virt], eax

    ; Power on RTL8139 (CONFIG1 = 0x00)
    mov dx, [io_base]
    add dx, 0x52
    xor al, al
    out dx, al

    ; Software Reset (CMD = 0x10) and wait for RST bit to clear
    mov dx, [io_base]
    add dx, 0x37
    mov al, 0x10
    out dx, al
    mov ecx, 100000
.rst_wait:
    in al, dx
    test al, 0x10
    jz .rst_done
    loop .rst_wait
.rst_done:

    ; Read 6-byte MAC address from io_base + 0x00..0x05
    mov dx, [io_base]
    mov edi, nic_ops + 16
    mov ecx, 6
.mac_loop:
    in al, dx
    stosb
    inc dx
    loop .mac_loop

    ; Set RBSTART (io_base + 0x30) = rx_phys
    mov dx, [io_base]
    add dx, 0x30
    mov eax, [rx_phys]
    out dx, eax

    ; Disable NIC IRQs (polling mode: IMR = 0x0000, clear ISR = 0xFFFF)
    mov dx, [io_base]
    add dx, 0x3C
    xor ax, ax
    out dx, ax
    mov dx, [io_base]
    add dx, 0x3E
    mov ax, 0xFFFF
    out dx, ax

    ; Configure RCR (io_base + 0x44): AB|AM|APM|AAP|WRAP (8K ring)
    mov dx, [io_base]
    add dx, 0x44
    mov eax, 0x0000008F
    out dx, eax

    ; Enable RX + TX (CMD = 0x0C)
    mov dx, [io_base]
    add dx, 0x37
    mov al, 0x0C
    out dx, al

    mov dword [rx_off], 0
    mov dword [tx_cur], 0

    ; Register NIC with kernel
    push dword nic_ops
    mov eax, [api_ptr]
    call [eax + 20]             ; RegisterNic
    add esp, 4
    jmp .done

.fail:
    xor eax, eax
.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int cdecl rtl_send(uint8_t *buf, uint32_t len)
; ============================================================================
rtl_send:
    push ebp
    mov ebp, esp
    push esi
    push edi

    mov esi, [ebp + 8]          ; src buf
    mov ecx, [ebp + 12]         ; len
    cmp ecx, 14
    jb .s_err
    cmp ecx, 1518
    ja .s_err

    ; Copy frame into TX DMA page
    mov edi, [tx_virt]
    push ecx
    rep movsb
    pop ecx

    ; Pad to minimum Ethernet frame size (60 bytes)
    cmp ecx, 60
    jae .no_pad
    mov eax, 60
    sub eax, ecx
    mov ecx, eax
    xor al, al
    rep stosb
    mov ecx, 60
.no_pad:

    ; Write TSAD[tx_cur] = tx_phys
    mov eax, [tx_cur]
    shl eax, 2
    mov dx, [io_base]
    add dx, 0x20
    add dx, ax
    mov eax, [tx_phys]
    out dx, eax

    ; Write TSD[tx_cur] = length (starts DMA transmission)
    mov eax, [tx_cur]
    shl eax, 2
    mov dx, [io_base]
    add dx, 0x10
    add dx, ax
    mov eax, ecx
    out dx, eax

    ; Advance tx_cur = (tx_cur + 1) & 3
    mov eax, [tx_cur]
    inc eax
    and eax, 3
    mov [tx_cur], eax

    mov eax, ecx
    jmp .s_done

.s_err:
    mov eax, -1
.s_done:
    pop edi
    pop esi
    pop ebp
    ret

; ============================================================================
; int cdecl rtl_poll(uint8_t *outBuf, uint32_t maxLen)
; ============================================================================
rtl_poll:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    ; Check CMD.BUFE (bit 0): 1 = RX buffer empty
    mov dx, [io_base]
    add dx, 0x37
    in al, dx
    test al, 0x01
    jnz .p_empty

    ; Read 4-byte RTL8139 RX header at rx_virt + rx_off
    mov esi, [rx_virt]
    add esi, [rx_off]
    movzx eax, word [esi]       ; status
    movzx ebx, word [esi + 2]   ; packet length (includes 4-byte CRC)
    test eax, 0x0001            ; ROK bit
    jz .p_advance

    mov ecx, ebx
    cmp ecx, 4
    jbe .p_advance
    sub ecx, 4                  ; strip 4-byte Ethernet CRC
    mov eax, [ebp + 12]         ; maxLen
    cmp ecx, eax
    jbe .len_ok
    mov ecx, eax
.len_ok:
    push ecx
    add esi, 4                  ; payload starts after 4-byte RX header
    mov edi, [ebp + 8]          ; outBuf
    rep movsb
    pop eax                     ; return copied length
    jmp .p_update

.p_advance:
    xor eax, eax
.p_update:
    push eax
    ; Advance rx_off = (rx_off + pkt_len + 4 + 3) & ~3, wrap at 8192
    mov ecx, [rx_off]
    add ecx, ebx
    add ecx, 7
    and ecx, 0xFFFFFFFC
    and ecx, 0x1FFF             ; mod 8192
    mov [rx_off], ecx

    ; Update CAPR (io_base + 0x38) = rx_off - 16
    mov ax, cx
    sub ax, 16
    mov dx, [io_base]
    add dx, 0x38
    out dx, ax

    ; Clear ISR ROK/TOK bits
    mov dx, [io_base]
    add dx, 0x3E
    mov ax, 0x0005
    out dx, ax

    pop eax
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
api_ptr  dd 0
pci_bus  dd 0
pci_dev  dd 0
io_base  dw 0
         dw 0
rx_phys  dd 0
rx_virt  dd 0
tx_phys  dd 0
tx_virt  dd 0
rx_off   dd 0
tx_cur   dd 0

nic_ops:
    db "RTL8139", 0, 0, 0, 0, 0, 0, 0, 0, 0   ; NameBuf (16 B)
    db 0, 0, 0, 0, 0, 0                       ; Mac (6 B)
    db 0                                      ; IrqLine
    db 0                                      ; Flags
    dd rtl_send                               ; SendFn
    dd rtl_poll                               ; PollFn

drv_end:
