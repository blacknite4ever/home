; ============================================================================
; Home Ring 0 NIC Driver: Intel PRO/1000 (8254x / 8086:100E) - Optional .DRV
; ABI: HDRV v1 (loaded at 0xD0000000, on-disk header at 0xCFFFFFE0)
; ============================================================================
[BITS 32]
[ORG 0xCFFFFFE0]

drv_header:
    db "HDRV"
    dw 1
    dw 0
    dd 0
    dd drv_end - drv_init
    dd 0
    dd 0
    dd 1
    dd 0

%define E1000_CTRL    0x0000
%define E1000_STATUS  0x0008
%define E1000_ICR     0x00C0
%define E1000_IMS     0x00D0
%define E1000_IMC     0x00D8
%define E1000_RCTL    0x0100
%define E1000_RDBAL   0x2800
%define E1000_RDBAH   0x2804
%define E1000_RDLEN   0x2808
%define E1000_RDH     0x2810
%define E1000_RDT     0x2818
%define E1000_TCTL    0x0400
%define E1000_TDBAL   0x3800
%define E1000_TDBAH   0x3804
%define E1000_TDLEN   0x3808
%define E1000_TDH     0x3810
%define E1000_TDT     0x3818
%define E1000_RAL0    0x5400
%define E1000_RAH0    0x5404

%define NUM_RX_DESC   16
%define NUM_TX_DESC   8

drv_init:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov eax, [ebp + 8]
    mov [api_ptr], eax

    xor ebx, ebx
.bus_loop:
    xor esi, esi
.dev_loop:
    push dword 0
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16

    cmp eax, 0x100E8086
    je .found_e1000

    inc esi
    cmp esi, 32
    jl .dev_loop
    inc ebx
    cmp ebx, 4
    jl .bus_loop

    xor eax, eax
    jmp .done

.found_e1000:
    mov [pci_bus], ebx
    mov [pci_dev], esi

    ; Read BAR0 (MMIO base)
    push dword 0x10
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16
    test eax, 1
    jnz .fail
    and eax, 0xFFFFFFF0
    test eax, eax
    jz .fail
    add eax, 0xC0000000
    mov [mmio_virt], eax

    ; Read IRQ
    push dword 0x3C
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16
    mov [nic_ops + 22], al

    ; Enable PCI Memory Space + Bus Mastering
    push dword 0x04
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 4]
    add esp, 16
    or eax, 0x06
    push eax
    push dword 0x04
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + 8]
    add esp, 20

    ; Allocate DMA pages for RX descriptors + 16 x 2KB RX buffers (9 pages total)
    mov eax, [api_ptr]
    call [eax + 12]
    test eax, eax
    jz .fail
    mov [rx_desc_phys], eax
    add eax, 0xC0000000
    mov [rx_desc_virt], eax

    xor ecx, ecx
.alloc_rx_bufs:
    push ecx
    mov eax, [api_ptr]
    call [eax + 12]
    pop ecx
    test eax, eax
    jz .fail
    mov [rx_buf_phys + ecx * 4], eax
    add eax, 0xC0000000
    mov [rx_buf_virt + ecx * 4], eax
    inc ecx
    cmp ecx, 8
    jl .alloc_rx_bufs

    ; Allocate DMA pages for TX descriptors + 8 x 2KB TX buffers (5 pages total)
    mov eax, [api_ptr]
    call [eax + 12]
    test eax, eax
    jz .fail
    mov [tx_desc_phys], eax
    add eax, 0xC0000000
    mov [tx_desc_virt], eax

    xor ecx, ecx
.alloc_tx_bufs:
    push ecx
    mov eax, [api_ptr]
    call [eax + 12]
    pop ecx
    test eax, eax
    jz .fail
    mov [tx_buf_phys + ecx * 4], eax
    add eax, 0xC0000000
    mov [tx_buf_virt + ecx * 4], eax
    inc ecx
    cmp ecx, 4
    jl .alloc_tx_bufs

    ; Reset & set link up
    mov edi, [mmio_virt]
    mov dword [edi + E1000_IMC], 0xFFFFFFFF
    mov eax, [edi + E1000_CTRL]
    or eax, 0x04000040          ; SLU | RST
    mov [edi + E1000_CTRL], eax
    mov ecx, 50000
.rst_wait:
    nop
    loop .rst_wait
    mov dword [edi + E1000_IMC], 0xFFFFFFFF
    mov eax, [edi + E1000_CTRL]
    or eax, 0x00000040          ; SLU
    mov [edi + E1000_CTRL], eax

    ; Read MAC from RAL0 / RAH0
    mov eax, [edi + E1000_RAL0]
    mov [nic_ops + 16], eax
    mov eax, [edi + E1000_RAH0]
    mov [nic_ops + 20], ax

    ; Setup RX descriptors (16 x 16 = 256 bytes, using 2 x 2KB slots per 4KB page)
    mov esi, [rx_desc_virt]
    xor ecx, ecx
.init_rx_d:
    mov edx, ecx
    shr edx, 1
    mov eax, [rx_buf_phys + edx * 4]
    test ecx, 1
    jz .rx_lo_half
    add eax, 2048
.rx_lo_half:
    mov edx, ecx
    shl edx, 4
    mov [esi + edx + 0], eax
    mov dword [esi + edx + 4], 0
    mov dword [esi + edx + 8], 0
    mov dword [esi + edx + 12], 0
    inc ecx
    cmp ecx, NUM_RX_DESC
    jl .init_rx_d

    mov eax, [rx_desc_phys]
    mov [edi + E1000_RDBAL], eax
    mov dword [edi + E1000_RDBAH], 0
    mov dword [edi + E1000_RDLEN], NUM_RX_DESC * 16
    mov dword [edi + E1000_RDH], 0
    mov dword [edi + E1000_RDT], NUM_RX_DESC - 1
    mov dword [edi + E1000_RCTL], 0x8002  ; EN | BAM (2KB buffers)

    ; Setup TX descriptors (8 x 16 = 128 bytes, using 2 x 2KB slots per 4KB page)
    mov esi, [tx_desc_virt]
    xor ecx, ecx
.init_tx_d:
    mov edx, ecx
    shr edx, 1
    mov eax, [tx_buf_phys + edx * 4]
    test ecx, 1
    jz .tx_lo_half
    add eax, 2048
.tx_lo_half:
    mov edx, ecx
    shl edx, 4
    mov [esi + edx + 0], eax
    mov dword [esi + edx + 4], 0
    mov dword [esi + edx + 8], 0
    mov dword [esi + edx + 12], 0
    inc ecx
    cmp ecx, NUM_TX_DESC
    jl .init_tx_d

    mov eax, [tx_desc_phys]
    mov [edi + E1000_TDBAL], eax
    mov dword [edi + E1000_TDBAH], 0
    mov dword [edi + E1000_TDLEN], NUM_TX_DESC * 16
    mov dword [edi + E1000_TDH], 0
    mov dword [edi + E1000_TDT], 0
    mov dword [edi + E1000_TCTL], 0x0004000A ; EN | PSP

    mov dword [rx_cur], 0
    mov dword [tx_cur], 0

    push dword nic_ops
    mov eax, [api_ptr]
    call [eax + 20]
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

e1000_send:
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

    mov ebx, [tx_cur]
    mov edx, ebx
    shr edx, 1
    mov edi, [tx_buf_virt + edx * 4]
    test ebx, 1
    jz .tx_dst_ok
    add edi, 2048
.tx_dst_ok:
    push ecx
    rep movsb
    pop ecx

    mov esi, [tx_desc_virt]
    mov eax, ebx
    shl eax, 4
    lea edi, [esi + eax]
    mov word [edi + 8], cx
    mov byte [edi + 10], 0
    mov byte [edi + 11], 0x03       ; EOP | IFCS

    inc ebx
    and ebx, NUM_TX_DESC - 1
    mov [tx_cur], ebx

    mov edx, [mmio_virt]
    mov [edx + E1000_TDT], ebx

    mov eax, ecx
    jmp .s_done

.s_err:
    mov eax, -1
.s_done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

e1000_poll:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov ebx, [rx_cur]
    mov esi, [rx_desc_virt]
    mov eax, ebx
    shl eax, 4
    lea edi, [esi + eax]
    mov al, [edi + 12]              ; status
    test al, 0x01                   ; DD bit
    jz .p_empty

    movzx ecx, word [edi + 8]       ; length
    cmp ecx, 4
    jbe .p_rel
    sub ecx, 4                      ; strip FCS
    mov eax, [ebp + 12]
    cmp ecx, eax
    jbe .p_len_ok
    mov ecx, eax
.p_len_ok:
    push ecx
    mov edx, ebx
    shr edx, 1
    mov esi, [rx_buf_virt + edx * 4]
    test ebx, 1
    jz .rx_src_ok
    add esi, 2048
.rx_src_ok:
    mov edi, [ebp + 8]
    rep movsb
    pop eax
    jmp .p_advance

.p_rel:
    xor eax, eax
.p_advance:
    push eax
    mov esi, [rx_desc_virt]
    mov eax, ebx
    shl eax, 4
    mov dword [esi + eax + 12], 0
    mov edx, [mmio_virt]
    mov [edx + E1000_RDT], ebx
    inc ebx
    and ebx, NUM_RX_DESC - 1
    mov [rx_cur], ebx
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

api_ptr      dd 0
pci_bus      dd 0
pci_dev      dd 0
mmio_virt    dd 0
rx_desc_phys dd 0
rx_desc_virt dd 0
tx_desc_phys dd 0
tx_desc_virt dd 0
rx_cur       dd 0
tx_cur       dd 0

rx_buf_phys:
    times 8 dd 0
rx_buf_virt:
    times 8 dd 0
tx_buf_phys:
    times 4 dd 0
tx_buf_virt:
    times 4 dd 0

nic_ops:
    db "E1000", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0
    db 0
    db 0
    dd e1000_send
    dd e1000_poll

drv_end:
