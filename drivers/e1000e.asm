; ============================================================================
; Home Ring 0 NIC Driver: Intel E1000E (82579LM 8086:1502 / 82579V / 82574L)
; Slot: 0xD0000000 | ABI: HDRV v1 (on-disk header at 0xCFFFFFE0)
; ============================================================================
[BITS 32]
[ORG 0xCFFFFFE0]

drv_header:
    db "HDRV"
    dw 1
    dw 0
    dd drv_init - code_start
    dd drv_end - code_start
    dd 0
    dd 0
    dd 1
    dd 0xD0000000

; DrvKernelApi offsets
%define API_PCI_READ32    4
%define API_PCI_WRITE32   8
%define API_ALLOC_DMA     12
%define API_REG_NIC       20
%define API_MAP_MMIO      48

; E1000E MMIO Registers (128 KB BAR0)
%define REG_CTRL          0x0000
%define REG_STATUS        0x0008
%define REG_CTRL_EXT      0x0018
%define REG_ICR           0x00C0
%define REG_IMC           0x00D8
%define REG_RCTL          0x0100
%define REG_TCTL          0x0400
%define REG_TIPG          0x0410
%define REG_RDBAL         0x2800
%define REG_RDBAH         0x2804
%define REG_RDLEN         0x2808
%define REG_RDH           0x2810
%define REG_RDT           0x2818
%define REG_RDTR          0x2820
%define REG_RXDCTL        0x2828
%define REG_RADV          0x282C
%define REG_TDBAL         0x3800
%define REG_TDBAH         0x3804
%define REG_TDLEN         0x3808
%define REG_TDH           0x3810
%define REG_TDT           0x3818
%define REG_TXDCTL0       0x3828
%define REG_TARC0         0x3840
%define REG_TXDCTL1       0x3928
%define REG_TARC1         0x3940
%define REG_GPTC          0x4080
%define REG_TPT           0x40D4
%define REG_MTA           0x5200
%define REG_RAL0          0x5400
%define REG_RAH0          0x5404
%define REG_FWSM          0x5B54

%define NUM_RX_DESC       32
%define NUM_TX_DESC       64
%define RX_BUF_PAGES      16        ; 32 x 2 KB buffers
%define TX_BUF_PAGES      8         ; 16 x 2 KB buffers

code_start:
    db "HDLG"
    dd e1000e_log

drv_init:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov eax, [ebp + 8]
    test eax, eax
    jz .fail
    mov [api_ptr], eax

    ; Scan PCI buses 0..3, devices 0..31 (func 0) for Intel E1000E
    xor ebx, ebx
.bus_loop:
    xor esi, esi
.dev_loop:
    push dword 0
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16

    cmp eax, 0x15028086             ; Intel 82579LM (HP EliteBook 8560w)
    je .found_nic
    cmp eax, 0x15038086             ; Intel 82579V
    je .found_nic
    cmp eax, 0x10D38086             ; Intel 82574L (QEMU -device e1000e)
    je .found_nic

    inc esi
    cmp esi, 32
    jl .dev_loop
    inc ebx
    cmp ebx, 4
    jl .bus_loop

    xor eax, eax
    jmp .done

.found_nic:
    mov [pci_bus], ebx
    mov [pci_dev], esi

    ; Read BAR0 (MMIO base, must have bit 0 = 0)
    push dword 0x10
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    test eax, 1
    jnz .fail
    and eax, 0xFFFFFFF0
    test eax, eax
    jz .fail

    ; Map 128 KB (32 pages) of MMIO uncacheable via kernel MapMmio(+48)
    push dword 32
    push eax
    mov eax, [api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    test eax, eax
    jz .fail
    mov [mmio_virt], eax

    ; Read PCI IRQ line
    push dword 0x3C
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    mov [nic_ops + 22], al

    ; Enable PCI Memory Space (0x02) + Bus Mastering (0x04)
    push dword 0x04
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    or eax, 0x06
    push eax
    push dword 0x04
    push dword 0
    push esi
    push ebx
    mov eax, [api_ptr]
    call [eax + API_PCI_WRITE32]
    add esp, 20

    ; Allocate & map RX descriptor ring uncacheable via MapMmio
    mov eax, [api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail
    mov [rx_desc_phys], eax
    push dword 1
    push eax
    mov eax, [api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    test eax, eax
    jz .fail
    mov [rx_desc_virt], eax

    xor ecx, ecx
.alloc_rx_bufs:
    push ecx
    mov eax, [api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail_pop
    mov ebx, eax
    push dword 1
    push ebx
    mov eax, [api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    pop ecx
    test eax, eax
    jz .fail
    mov [rx_buf_phys + ecx * 4], ebx
    mov [rx_buf_virt + ecx * 4], eax
    inc ecx
    cmp ecx, RX_BUF_PAGES
    jl .alloc_rx_bufs

    ; Allocate & map TX descriptor ring uncacheable via MapMmio
    mov eax, [api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail
    mov [tx_desc_phys], eax
    push dword 1
    push eax
    mov eax, [api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    test eax, eax
    jz .fail
    mov [tx_desc_virt], eax

    xor ecx, ecx
.alloc_tx_bufs:
    push ecx
    mov eax, [api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail_pop
    mov ebx, eax
    push dword 1
    push ebx
    mov eax, [api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    pop ecx
    test eax, eax
    jz .fail
    mov [tx_buf_phys + ecx * 4], ebx
    mov [tx_buf_virt + ecx * 4], eax
    inc ecx
    cmp ecx, TX_BUF_PAGES
    jl .alloc_tx_bufs

    ; Save station MAC from RAL0 / RAH0 before MAC reset
    mov edi, [mmio_virt]
    mov eax, [edi + REG_RAL0]
    mov [saved_ral0], eax
    mov eax, [edi + REG_RAH0]
    mov [saved_rah0], eax

    ; Mask interrupts, halt RX/TX, then perform MAC-only reset (keep PHY link up)
    mov dword [edi + REG_IMC], 0xFFFFFFFF
    mov dword [edi + REG_RCTL], 0
    mov dword [edi + REG_TCTL], 0
    mov eax, [edi + REG_STATUS]

    mov eax, [edi + REG_CTRL]
    or eax, 0x04000000              ; CTRL.RST (bit 26)
    and eax, 0x7FFFFFFF             ; keep PHY_RST (bit 31) = 0
    mov [edi + REG_CTRL], eax

    ; Wait ~20 ms via ISA port 0x80 for MAC reset & NVM reload
    mov ecx, 20000
.rst_wait:
    in al, 0x80
    dec ecx
    jnz .rst_wait

    ; Re-mask interrupts, clear ICR, assert CTRL_EXT.DRV_LOAD
    mov dword [edi + REG_IMC], 0xFFFFFFFF
    mov eax, [edi + REG_ICR]

    mov eax, [edi + REG_CTRL_EXT]
    or eax, 0x10000000              ; DRV_LOAD (bit 28)
    mov [edi + REG_CTRL_EXT], eax

    ; Set FD | SLU, clear VME | TFCE | RFCE so flow control cannot pause TX
    mov eax, [edi + REG_CTRL]
    or eax, 0x00000041              ; SLU (bit 6) | FD (bit 0)
    and eax, 0xA7FFFFFF             ; clear VME (30), TFCE (28), RFCE (27)
    mov [edi + REG_CTRL], eax

    ; Check RAL0/RAH0 after reset; restore saved BIOS/NVM MAC if cleared
    mov eax, [edi + REG_RAL0]
    test eax, eax
    jnz .mac_ready
    mov eax, [saved_ral0]
    mov [edi + REG_RAL0], eax
    mov eax, [saved_rah0]
    and eax, 0x0000FFFF
    or eax, 0x80000000
    mov [edi + REG_RAH0], eax
    mov eax, [edi + REG_RAL0]
.mac_ready:
    mov [nic_ops + 16], eax
    mov eax, [edi + REG_RAH0]
    mov [nic_ops + 20], ax
    or eax, 0x80000000
    mov [edi + REG_RAH0], eax

    ; Clear Multicast Table Array (128 dwords at 0x5200)
    xor ecx, ecx
.clear_mta:
    mov dword [edi + REG_MTA + ecx * 4], 0
    inc ecx
    cmp ecx, 128
    jl .clear_mta

    ; Setup RX descriptors (32 x 16 B, 2 x 2 KB buffers per 4 KB page)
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
    mov [edi + REG_RDBAL], eax
    mov dword [edi + REG_RDBAH], 0
    mov dword [edi + REG_RDLEN], NUM_RX_DESC * 16
    mov dword [edi + REG_RDH], 0
    mov dword [edi + REG_RDT], NUM_RX_DESC - 1
    mov dword [edi + REG_RDTR], 0
    mov dword [edi + REG_RADV], 0
    mov dword [edi + REG_RXDCTL], 0x01010000    ; GRAN=1 | WTHRESH=1
    mov dword [edi + REG_RCTL], 0x04008002      ; EN | BAM | SECRC (2 KB buffers)

    ; Setup TX descriptors (64 x 16 B = 1024 B, wrapping across 16 x 2 KB buffers)
    mov esi, [tx_desc_virt]
    xor ecx, ecx
.init_tx_d:
    mov edx, ecx
    and edx, 15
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
    mov dword [esi + edx + 12], 0x01
    inc ecx
    cmp ecx, NUM_TX_DESC
    jl .init_tx_d

    mov eax, [tx_desc_phys]
    mov [edi + REG_TDBAL], eax
    mov dword [edi + REG_TDBAH], 0
    mov dword [edi + REG_TDLEN], NUM_TX_DESC * 16
    mov dword [edi + REG_TDH], 0
    mov dword [edi + REG_TDT], 0
    mov dword [edi + REG_TIPG], 0x0060200A      ; Copper Gigabit IPG (82579LM)

    ; PCH2 / 82579LM: set PTHRESH=0x1F, HTHRESH=1, WTHRESH=1, BIT22=1, GRAN=1
    mov eax, [edi + REG_TXDCTL0]
    and eax, 0xFFC0C0C0
    or eax, 0x0141011F
    mov [edi + REG_TXDCTL0], eax
    mov [edi + REG_TXDCTL1], eax

    ; PCH2 / 82579LM mandatory TARC(0) and TARC(1) transmit arbitration bits
    mov eax, [edi + REG_TARC0]
    or eax, 0x0D800401              ; BIT(27|26|24|23) | Q0_EN(10) | COUNT>=1
    mov [edi + REG_TARC0], eax
    mov eax, [edi + REG_TARC1]
    and eax, 0xEFFFFFFF             ; Clear BIT(28) when TCTL.MULR is set
    or eax, 0x4D000001              ; BIT(30|27|26|24) | COUNT>=1
    mov [edi + REG_TARC1], eax

    ; Re-zero TDH/TDT after TXDCTL/TARC0 per 82579LM init sequence, then enable TX
    mov dword [edi + REG_TDH], 0
    mov dword [edi + REG_TDT], 0
    mov eax, [edi + REG_TXDCTL0]    ; flush posted MMIO writes
    mov dword [edi + REG_TCTL], 0x310400FA
    mov eax, [edi + REG_TCTL]

    mov dword [rx_cur], 0
    mov dword [tx_cur], 0
    mov dword [last_tx_sta], 0
    call e1000e_snapshot_log

    push dword nic_ops
    mov eax, [api_ptr]
    call [eax + API_REG_NIC]
    add esp, 4
    jmp .done

.fail_pop:
    pop ecx
.fail:
    xor eax, eax
.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int cdecl e1000e_send(const uint8_t *buf, uint32_t len)
; ============================================================================
e1000e_send:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi
    pushfd
    cli

    mov esi, [ebp + 8]
    mov ecx, [ebp + 12]
    cmp ecx, 14
    jb .s_err
    cmp ecx, 1518
    ja .s_err

    mov ebx, [tx_cur]
    mov edx, ebx
    and edx, 15
    shr edx, 1
    mov edi, [tx_buf_virt + edx * 4]
    test ebx, 1
    jz .tx_dst_ok
    add edi, 2048
.tx_dst_ok:
    cld
    push ecx
    rep movsb
    pop ecx

    mov esi, [tx_desc_virt]
    mov eax, ebx
    shl eax, 4
    lea edi, [esi + eax]
    mov word [edi + 8], cx
    mov byte [edi + 10], 0
    mov byte [edi + 11], 0x0B       ; EOP | IFCS | RS
    mov dword [edi + 12], 0

    inc ebx
    and ebx, NUM_TX_DESC - 1
    mov [tx_cur], ebx

    mov edx, [mmio_virt]
    mov [edx + REG_TDT], ebx

    ; Wait up to ~20 ms for hardware DD (bit 0) OR TDH == tx_cur
    mov esi, 100000
.tx_wait_dd:
    mov eax, [edi + 12]
    mov [last_tx_sta], eax
    test al, 0x01
    jnz .tx_hw_ok
    cmp [edx + REG_TDH], ebx
    je .tx_hw_ok
    in al, 0x80
    dec esi
    jnz .tx_wait_dd
    call e1000e_snapshot_log
    jmp .s_err

.tx_hw_ok:
    mov eax, ecx
    jmp .s_done

.s_err:
    mov eax, -1
.s_done:
    popfd
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int cdecl e1000e_poll(uint8_t *out_buf, uint32_t max_len)
; ============================================================================
e1000e_poll:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi
    pushfd
    cli

    mov ebx, [rx_cur]
    mov esi, [rx_desc_virt]
    mov eax, ebx
    shl eax, 4
    lea edi, [esi + eax]
    mov al, [edi + 12]              ; status
    test al, 0x01                   ; DD (Descriptor Done)
    jz .p_empty

    movzx ecx, word [edi + 8]       ; length (CRC stripped by RCTL.SECRC)
    test ecx, ecx
    jz .p_rel
    mov eax, [ebp + 12]
    cmp ecx, eax
    jbe .p_len_ok
    mov ecx, eax
.p_len_ok:
    cld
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
    mov dword [esi + eax + 8], 0
    mov dword [esi + eax + 12], 0
    mov edx, [mmio_virt]
    mov [edx + REG_RDT], ebx
    inc ebx
    and ebx, NUM_RX_DESC - 1
    mov [rx_cur], ebx
    pop eax
    jmp .p_done

.p_empty:
    xor eax, eax
.p_done:
    popfd
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; Live MMIO register snapshot (printed by Main> DRIVERS via HDLG header)
; ============================================================================
e1000e_snapshot_log:
    push eax
    push ebx
    push ecx
    push edx
    push esi
    push edi

    mov dword [log_pos], 0
    mov edi, [mmio_virt]

    mov esi, s_ctrl
    call lg_str
    mov eax, [edi + REG_CTRL]
    call lg_hex32

    mov esi, s_st
    call lg_str
    mov eax, [edi + REG_STATUS]
    call lg_hex32

    mov esi, s_tctl
    call lg_str
    mov eax, [edi + REG_TCTL]
    call lg_hex32

    mov esi, s_txd
    call lg_str
    mov eax, [edi + REG_TXDCTL0]
    call lg_hex32
    mov al, 10
    call lg_char

    mov esi, s_tdh
    call lg_str
    mov eax, [edi + REG_TDH]
    call lg_hex8

    mov esi, s_tdt
    call lg_str
    mov eax, [edi + REG_TDT]
    call lg_hex8

    mov esi, s_tpt
    call lg_str
    mov eax, [edi + REG_TPT]
    call lg_hex32

    mov esi, s_sta
    call lg_str
    mov eax, [last_tx_sta]
    call lg_hex8
    mov al, 10
    call lg_char

    mov esi, s_tdb
    call lg_str
    mov eax, [edi + REG_TDBAL]
    call lg_hex32

    mov esi, s_tdl
    call lg_str
    mov eax, [edi + REG_TDLEN]
    call lg_hex32

    mov esi, s_tarc
    call lg_str
    mov eax, [edi + REG_TARC0]
    call lg_hex32

    mov esi, s_fwsm
    call lg_str
    mov eax, [edi + REG_FWSM]
    call lg_hex32
    mov al, 10
    call lg_char

    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

lg_char:
    push edx
    mov edx, [log_pos]
    cmp edx, 240
    jae .lgc_done
    mov [e1000e_log + edx], al
    inc edx
    mov byte [e1000e_log + edx], 0
    mov [log_pos], edx
.lgc_done:
    pop edx
    ret

lg_str:
    push eax
    push esi
.lgs_lp:
    mov al, [esi]
    test al, al
    jz .lgs_dn
    call lg_char
    inc esi
    jmp .lgs_lp
.lgs_dn:
    pop esi
    pop eax
    ret

lg_hex4:
    push eax
    and al, 0x0F
    cmp al, 10
    jb .lgh_n
    add al, 55
    jmp .lgh_o
.lgh_n:
    add al, 48
.lgh_o:
    call lg_char
    pop eax
    ret

lg_hex8:
    push eax
    shr al, 4
    call lg_hex4
    pop eax
    call lg_hex4
    ret

lg_hex32:
    push eax
    push ecx
    mov ecx, 8
.lgh32:
    rol eax, 4
    call lg_hex4
    dec ecx
    jnz .lgh32
    pop ecx
    pop eax
    ret

s_ctrl:      db "      CTRL=", 0
s_st:        db " ST=", 0
s_tctl:      db " TCTL=", 0
s_txd:       db " TXD=", 0
s_tdh:       db "      TDH=", 0
s_tdt:       db " TDT=", 0
s_tpt:       db " TPT=", 0
s_sta:       db " STA=", 0
s_tdb:       db "      TDB=", 0
s_tdl:       db " TDL=", 0
s_tarc:      db " TRC=", 0
s_fwsm:      db " FW=", 0

api_ptr      dd 0
pci_bus      dd 0
pci_dev      dd 0
mmio_virt    dd 0
saved_ral0   dd 0
saved_rah0   dd 0
rx_desc_phys dd 0
rx_desc_virt dd 0
tx_desc_phys dd 0
tx_desc_virt dd 0
rx_cur       dd 0
tx_cur       dd 0
last_tx_sta  dd 0
log_pos      dd 0

rx_buf_phys:
    times RX_BUF_PAGES dd 0
rx_buf_virt:
    times RX_BUF_PAGES dd 0
tx_buf_phys:
    times TX_BUF_PAGES dd 0
tx_buf_virt:
    times TX_BUF_PAGES dd 0

nic_ops:
    db "E1000E", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0
    db 0
    db 0
    dd e1000e_send
    dd e1000e_poll

e1000e_log:
    times 256 db 0

drv_end:
