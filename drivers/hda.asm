; ============================================================================
; Home Loadable Ring 0 Intel HD Audio Driver (DRAWER:HDA.DRV)
; Slot: 0xD0010000 | ABI: HDRV v1
; - Probes PCI Class 0x04 / SubClass 0x03 (Intel 6-Series 8086:1C20, QEMU ICH6)
; - CORB/RIRB codec discovery, D0 power-up, EAPD speaker enable & amp unmute
; - 4 KB 2-entry BDL cyclic DMA fed by a 32 KB Ring 0 IRQ ring buffer
; - Supports 44.1/48 kHz 16-bit stereo natively + auto-upconverts 8-bit/mono
; ============================================================================

[BITS 32]
[ORG 0xD000FFE0]                    ; 0xD0010000 - 32-byte HDRV v1 header

API_PCI_READ32  equ 0x04            ; +4
API_PCI_WRITE32 equ 0x08            ; +8
API_ALLOC_DMA   equ 0x0C            ; +12
API_FREE_DMA    equ 0x10            ; +16
API_REG_IRQ     equ 0x1C            ; +28
API_REG_AUDIO   equ 0x28            ; +40
API_MAP_MMIO    equ 0x30            ; +48

KERN_VIRT_BASE  equ 0xC0000000
HALF_BYTES      equ 2048
BUF_BYTES       equ 4096
RING_SIZE       equ 32768           ; 32 KB Ring 0 PCM ring buffer
RING_MASK       equ 32767

; HDA Controller MMIO Registers
HDA_GCAP        equ 0x00
HDA_GCTL        equ 0x08
HDA_STATESTS    equ 0x0E
HDA_INTCTL      equ 0x20
HDA_INTSTS      equ 0x24
HDA_SSYNC       equ 0x38
HDA_CORBLBASE   equ 0x40
HDA_CORBUBASE   equ 0x44
HDA_CORBWP      equ 0x48
HDA_CORBRP      equ 0x4A
HDA_CORBCTL     equ 0x4C
HDA_CORBSIZE    equ 0x4E
HDA_RIRBLBASE   equ 0x50
HDA_RIRBUBASE   equ 0x54
HDA_RIRBWP      equ 0x58
HDA_RINTCNT     equ 0x5A
HDA_RIRBCTL     equ 0x5C
HDA_RIRBSIZE    equ 0x5E

; Output Stream Descriptor (OSD0) offsets from g_osd_base
SD_CTL0         equ 0x00
SD_CTL2         equ 0x02
SD_STS          equ 0x03
SD_LPIB         equ 0x04
SD_CBL          equ 0x08
SD_LVI          equ 0x0C
SD_FMT          equ 0x12
SD_BDPL         equ 0x18
SD_BDPU         equ 0x1C

; --- 32-byte HDRV v1 Header ---
hdr_start:
    db "HDRV"
    dw 1                            ; Version = 1
    dw 0                            ; Flags = 0
    dd drv_init - code_start        ; EntryOffset
    dd code_end - code_start        ; CodeSize
    dd data_end - data_start        ; DataSize
    dd BSS_SIZE                     ; BssSize
    dd 1                            ; ApiVersion = 1
    dd 0xD0010000                   ; LoadBase

code_start:
    db "HDLG"
    dd g_hda_log

; ============================================================================
; int cdecl drv_init(DrvKernelApi *api)
; ============================================================================
drv_init:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov esi, [ebp + 8]
    test esi, esi
    jz .fail
    mov [g_api_ptr], esi

    ; Scan PCI buses 0..3, devs 0..31, funcs 0..7 for Class 0x04 / SubClass 0x03
    xor ebx, ebx                    ; bus
.bus_loop:
    xor esi, esi                    ; dev
.dev_loop:
    xor edi, edi                    ; func
.fn_loop:
    push dword 0
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    cmp ax, 0xFFFF
    je .next_fn_chk
    test ax, ax
    jz .next_fn_chk
    mov [g_pci_vid], ax

    push dword 0x08
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    shr eax, 16
    cmp ax, 0x0403                  ; Multimedia / HD Audio
    je .found_hda

.next_fn_chk:
    test edi, edi
    jnz .inc_fn
    push dword 0x0C
    push dword 0
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    test eax, 0x00800000            ; multi-function bit
    jz .next_dev
.inc_fn:
    inc edi
    cmp edi, 8
    jl .fn_loop
.next_dev:
    inc esi
    cmp esi, 32
    jl .dev_loop
    inc ebx
    cmp ebx, 4
    jl .bus_loop
    jmp .fail

.found_hda:
    mov [g_pci_bus], ebx
    mov [g_pci_dev], esi
    mov [g_pci_fn], edi

    ; Read BAR0 (MMIO)
    push dword 0x10
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    test eax, 1
    jnz .fail
    and eax, 0xFFFFFFF0
    test eax, eax
    jz .fail

    ; Map 16 KB (4 pages) of HDA MMIO uncacheable
    push dword 4
    push eax
    mov eax, [g_api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    test eax, eax
    jz .fail
    mov [g_mmio], eax

    ; Read IRQ line
    push dword 0x3C
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    mov [g_irq], al

    ; Enable PCI Memory Space (0x02) + Bus Master (0x04), clear INTx disable (0x400)
    push dword 0x04
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    or eax, 0x06
    and eax, 0xFFFFFBFF
    push eax
    push dword 0x04
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_WRITE32]
    add esp, 20

    ; On Intel PCH/ICH HDA, select TC0 in TCSEL (PCI 0x44 bits 2..0 = 0)
    cmp word [g_pci_vid], 0x8086
    jne .skip_tcsel
    push dword 0x44
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    and eax, 0xFFFFFFF8
    push eax
    push dword 0x44
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_WRITE32]
    add esp, 20
    ; Clear DEVC.NSEN (PCI 0x78 bit 11) so HDA DMA snoops coherently
    push dword 0x78
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ32]
    add esp, 16
    and eax, 0xFFFFF7FF
    push eax
    push dword 0x78
    push edi
    push esi
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_PCI_WRITE32]
    add esp, 20
.skip_tcsel:

    ; Allocate 2 low DMA pages & map uncacheable via MapMmio (+48)
    mov eax, [g_api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail
    mov [g_ctrl_phys], eax
    push dword 1
    push eax
    mov eax, [g_api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    test eax, eax
    jz .fail_free
    mov [g_ctrl_virt], eax

    mov eax, [g_api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail_free
    mov [g_dma_phys], eax
    push dword 1
    push eax
    mov eax, [g_api_ptr]
    call [eax + API_MAP_MMIO]
    add esp, 8
    test eax, eax
    jz .fail_free
    mov [g_dma_virt], eax

    ; Reset HDA Controller (GCTL.CRST = 0 -> wait -> 1 -> wait)
    mov edi, [g_mmio]
    mov dword [edi + HDA_INTCTL], 0
    mov eax, [edi + HDA_GCTL]
    and eax, 0xFFFFFFFE
    mov [edi + HDA_GCTL], eax
    mov ecx, 50000
.wait_rst0:
    test dword [edi + HDA_GCTL], 1
    jz .rst0_ok
    in al, 0x80
    dec ecx
    jnz .wait_rst0
    jmp .fail_free
.rst0_ok:
    mov ecx, 2000
.dly_rst:
    in al, 0x80
    dec ecx
    jnz .dly_rst

    mov eax, [edi + HDA_GCTL]
    or eax, 1
    mov [edi + HDA_GCTL], eax
    mov ecx, 50000
.wait_rst1:
    test dword [edi + HDA_GCTL], 1
    jnz .rst1_ok
    in al, 0x80
    dec ecx
    jnz .wait_rst1
    jmp .fail_free
.rst1_ok:
    ; Wait ~5 ms for codecs to enumerate and populate STATESTS
    mov ecx, 5000
.dly_codec:
    in al, 0x80
    dec ecx
    jnz .dly_codec

    ; Compute Output Stream 0 (OSD0) base: MMIO + 0x80 + (ISS * 0x20)
    movzx eax, word [edi + HDA_GCAP]
    shr eax, 8
    and eax, 0x0F
    mov [g_iss], al
    shl eax, 5
    add eax, 0x80
    add eax, edi
    mov [g_osd_base], eax

    ; Initialize CORB (at ctrl+0x000) & RIRB (at ctrl+0x400)
    call hda_init_corb_rirb
    test eax, eax
    jz .fail_free

    ; Initialize default state (44.1 kHz 16-bit stereo, 100% vol)
    mov dword [g_cur_fmt], 0x0003AC44
    mov word  [g_hda_fmt], 0x4011       ; 44.1 kHz, 16-bit, 2 ch
    mov word  [g_sample_rate], 44100
    mov byte  [g_is_16bit], 1
    mov byte  [g_is_stereo], 1
    mov byte  [g_vol], 31
    mov byte  [g_playing], 0
    mov byte  [g_play_half], 0
    mov byte  [g_had_data0], 0
    mov byte  [g_had_data1], 0
    mov dword [g_ring_head], 0
    mov dword [g_ring_tail], 0
    mov dword [g_ring_count], 0
    mov dword [g_dac_count], 0

    ; Enumerate codecs in STATESTS & enable audio output paths
    call hda_config_codecs
    cmp dword [g_dac_count], 0
    je .fail_free

    ; Populate 2-entry BDL at g_ctrl_virt + 0xC00 (each 2048 B, IOC=1)
    mov edi, [g_ctrl_virt]
    add edi, 0xC00
    mov eax, [g_dma_phys]
    mov dword [edi + 0], eax
    mov dword [edi + 4], 0
    mov dword [edi + 8], HALF_BYTES
    mov dword [edi + 12], 1             ; IOC = 1
    add eax, HALF_BYTES
    mov dword [edi + 16], eax
    mov dword [edi + 20], 0
    mov dword [edi + 24], HALF_BYTES
    mov dword [edi + 28], 1             ; IOC = 1

    ; Register PCI IRQ handler
    movzx eax, byte [g_irq]
    push dword hda_irq
    push eax
    mov eax, [g_api_ptr]
    call [eax + API_REG_IRQ]
    add esp, 8
    test eax, eax
    jz .fail_free

    ; Populate AudioOps (36 bytes) and register with kernel
    cld
    mov edi, g_audio_ops
    mov esi, drv_name
    mov ecx, 16
    rep movsb
    mov al, [g_irq]
    mov [g_audio_ops + 16], al
    mov byte [g_audio_ops + 17], 0
    mov word [g_audio_ops + 18], 0x0002 ; 16-bit capable
    mov dword [g_audio_ops + 20], hda_write_pcm
    mov dword [g_audio_ops + 24], hda_stop
    mov dword [g_audio_ops + 28], hda_fm_write
    mov dword [g_audio_ops + 32], hda_status

    push dword g_audio_ops
    mov eax, [g_api_ptr]
    call [eax + API_REG_AUDIO]
    add esp, 4
    test eax, eax
    jz .fail_free

    mov eax, 1
    jmp .done

.fail_free:
    mov eax, [g_dma_phys]
    test eax, eax
    jz .f_ctrl
    push eax
    mov eax, [g_api_ptr]
    call [eax + API_FREE_DMA]
    add esp, 4
.f_ctrl:
    mov eax, [g_ctrl_phys]
    test eax, eax
    jz .fail
    push eax
    mov eax, [g_api_ptr]
    call [eax + API_FREE_DMA]
    add esp, 4
.fail:
    xor eax, eax
.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int hda_init_corb_rirb(void)
; ============================================================================
hda_init_corb_rirb:
    push ebx
    push edi
    mov edi, [g_mmio]

    ; Stop CORB and RIRB
    mov byte [edi + HDA_CORBCTL], 0
    mov byte [edi + HDA_RIRBCTL], 0
    mov ecx, 10000
.w_stop:
    mov al, [edi + HDA_CORBCTL]
    or  al, [edi + HDA_RIRBCTL]
    test al, 0x02
    jz .stopped
    in al, 0x80
    dec ecx
    jnz .w_stop
    xor eax, eax
    jmp .cr_ret

.stopped:
    ; Program CORB base & 256-entry size
    mov eax, [g_ctrl_phys]
    mov [edi + HDA_CORBLBASE], eax
    mov dword [edi + HDA_CORBUBASE], 0
    mov al, [edi + HDA_CORBSIZE]
    mov bl, 0x02
    mov dword [g_corb_mask], 255
    test al, 0x40
    jnz .csz_ok
    mov bl, 0x01
    mov dword [g_corb_mask], 15
    test al, 0x20
    jnz .csz_ok
    xor bl, bl
    mov dword [g_corb_mask], 1
.csz_ok:
    mov [edi + HDA_CORBSIZE], bl

    ; Reset CORB read pointer
    mov word [edi + HDA_CORBRP], 0x8000
    mov ecx, 10000
.w_rp1:
    test word [edi + HDA_CORBRP], 0x8000
    jnz .rp1_ok
    in al, 0x80
    dec ecx
    jnz .w_rp1
.rp1_ok:
    mov word [edi + HDA_CORBRP], 0
    mov ecx, 10000
.w_rp0:
    test word [edi + HDA_CORBRP], 0x8000
    jz .rp0_ok
    in al, 0x80
    dec ecx
    jnz .w_rp0
.rp0_ok:
    mov word [edi + HDA_CORBWP], 0

    ; Program RIRB base (ctrl + 0x400) & 256-entry size
    mov eax, [g_ctrl_phys]
    add eax, 0x400
    mov [edi + HDA_RIRBLBASE], eax
    mov dword [edi + HDA_RIRBUBASE], 0
    mov al, [edi + HDA_RIRBSIZE]
    mov bl, 0x02
    mov dword [g_rirb_mask], 255
    test al, 0x40
    jnz .rsz_ok
    mov bl, 0x01
    mov dword [g_rirb_mask], 15
    test al, 0x20
    jnz .rsz_ok
    xor bl, bl
    mov dword [g_rirb_mask], 1
.rsz_ok:
    mov [edi + HDA_RIRBSIZE], bl
    mov word [edi + HDA_RIRBWP], 0x8000
    mov word [edi + HDA_RINTCNT], 1

    ; Start CORB & RIRB DMA
    mov byte [edi + HDA_CORBCTL], 0x02
    mov byte [edi + HDA_RIRBCTL], 0x02
    mov eax, 1

.cr_ret:
    pop edi
    pop ebx
    ret

; ============================================================================
; uint32_t corb_verb(eax = cad, edx = nid, ecx = verb20) -> eax = response
; ============================================================================
corb_verb:
    push ebx
    push esi
    push edi

    shl eax, 28
    shl edx, 20
    or eax, edx
    or eax, ecx                     ; eax = full 32-bit HDA command

    mov edi, [g_mmio]
    movzx ebx, word [edi + HDA_RIRBWP]
    and ebx, [g_rirb_mask]          ; ebx = old RIRB write pointer

    movzx edx, word [edi + HDA_CORBWP]
    inc edx
    and edx, [g_corb_mask]
    mov esi, [g_ctrl_virt]
    mov [esi + edx * 4], eax        ; write verb to CORB[wp]
    mov [edi + HDA_CORBWP], dx      ; ring CORB doorbell

    ; Wait for RIRBWP to advance
    mov ecx, 20000
.cv_wait:
    movzx eax, word [edi + HDA_RIRBWP]
    and eax, [g_rirb_mask]
    cmp eax, ebx
    jne .cv_got
    in al, 0x80
    dec ecx
    jnz .cv_wait
    xor eax, eax
    jmp .cv_done

.cv_got:
    mov esi, [g_ctrl_virt]
    add esi, 0x400
    mov eax, [esi + eax * 8]        ; low 32 bits of RIRB entry

.cv_done:
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; void hda_config_codecs(void)
; Walks STATESTS codecs, powers up Audio Function Groups, binds all DACs to
; Stream 1, unmutes mixers & output pins, and enables EAPD for HP speakers.
; ============================================================================
hda_config_codecs:
    push ebx
    push esi
    push edi

    mov edi, [g_mmio]
    movzx eax, word [edi + HDA_STATESTS]
    mov [g_statests], ax

    xor ebx, ebx                    ; ebx = codec address (cad 0..14)
.cad_loop:
    bt word [g_statests], bx
    jnc .next_cad

    ; Query Root Node (NID 0) subordinate node count (0xF0004)
    mov eax, ebx
    xor edx, edx
    mov ecx, 0xF0004
    call corb_verb
    movzx ecx, al                   ; count
    test ecx, ecx
    jz .next_cad
    shr eax, 16
    and eax, 0xFF                   ; start FG nid
    mov esi, eax
    add ecx, eax                    ; end FG nid
    mov [g_fg_end], ecx

.fg_loop:
    cmp esi, [g_fg_end]
    jge .next_cad

    ; Check Function Group Type (0xF0005): 0x01 = Audio Function Group
    mov eax, ebx
    mov edx, esi
    mov ecx, 0xF0005
    call corb_verb
    and eax, 0xFF
    cmp eax, 0x01
    jne .next_fg

    ; Power up AFG (D0 = 0x70500) & read default AFG Output Amp Caps (0xF0012)
    mov eax, ebx
    mov edx, esi
    mov ecx, 0x70500
    call corb_verb

    mov eax, ebx
    mov edx, esi
    mov ecx, 0xF0012
    call corb_verb
    shr eax, 8
    and eax, 0x7F
    mov [g_afg_out_gain], eax

    ; Log codec header: HDA CAD=XX ID=VVVVDDDD AFG=XX GP=XX GD=XX
    push esi
    mov esi, str_cad
    call log_str
    mov al, bl
    call log_hex8
    mov esi, str_id
    call log_str
    mov eax, ebx
    xor edx, edx
    mov ecx, 0xF0000                ; Vendor/Device ID
    call corb_verb
    call log_hex32
    pop esi
    push esi
    mov esi, str_afg
    call log_str
    pop esi
    mov eax, esi
    call log_hex8

    ; Inspect GPIO caps & preserve BIOS GPIO1..7 while clearing only GPIO0 (mute LED)
    mov eax, ebx
    mov edx, esi
    mov ecx, 0xF0011
    call corb_verb
    mov [g_gpio_cnt], eax
    push esi
    mov esi, str_gp
    call log_str
    pop esi
    mov eax, [g_gpio_cnt]
    call log_hex8

    mov eax, ebx
    mov edx, esi
    mov ecx, 0xF1500                ; Read initial GPIO Data
    call corb_verb
    mov [g_gpio_init], eax
    push esi
    mov esi, str_gd
    call log_str
    pop esi
    mov eax, [g_gpio_init]
    call log_hex8
    mov al, 10
    call log_char

    test byte [g_gpio_cnt], 0xFF
    jz .no_gpio
    mov [g_gpio_cad], ebx
    mov [g_gpio_nid], esi
    mov byte [g_has_gpio], 1
    ; Read-modify-write GPIO Enable/Dir/Data for bit 0 only (keep BIOS GPIO1..7)
    mov eax, ebx
    mov edx, esi
    mov ecx, 0xF1600
    call corb_verb
    or eax, 0x01
    and eax, 0xFF
    or eax, 0x71600
    mov ecx, eax
    mov eax, ebx
    mov edx, esi
    call corb_verb

    mov eax, ebx
    mov edx, esi
    mov ecx, 0xF1700
    call corb_verb
    or eax, 0x01
    and eax, 0xFF
    or eax, 0x71700
    mov ecx, eax
    mov eax, ebx
    mov edx, esi
    call corb_verb

    mov eax, [g_gpio_init]
    and eax, 0xFE                   ; Clear GPIO0 (mute LED white), keep bits 1..7
    mov [g_gpio_data], al
    or eax, 0x71500
    mov ecx, eax
    mov eax, ebx
    mov edx, esi
    call corb_verb
.no_gpio:

    ; Query AFG widget range (0xF0004)
    mov eax, ebx
    mov edx, esi
    mov ecx, 0xF0004
    call corb_verb
    movzx ecx, al
    test ecx, ecx
    jz .next_fg
    shr eax, 16
    and eax, 0xFF
    mov edi, eax                    ; edi = widget nid
    add ecx, eax
    mov [g_nid_end], ecx

.nid_loop:
    cmp edi, [g_nid_end]
    jge .next_fg

    ; Query Audio Widget Capabilities (0xF0009)
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF0009
    call corb_verb
    mov [g_wcap], eax
    shr eax, 20
    and eax, 0x0F                   ; widget type

    cmp eax, 0x00                   ; Audio Output (DAC)
    je .cfg_dac
    cmp eax, 0x02                   ; Audio Mixer
    je .cfg_mixer
    cmp eax, 0x03                   ; Audio Selector
    je .cfg_mixer
    cmp eax, 0x04                   ; Pin Complex
    je .cfg_pin
    cmp eax, 0x06                   ; Volume Knob
    je .cfg_vknob
    jmp .next_nid

.cfg_vknob:
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x70FFF                ; Direct=1, Max Volume
    call corb_verb
    jmp .next_nid

.cfg_dac:
    ; Power D0
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x70500
    call corb_verb
    ; Bind to Stream 1, Channel 0 (0x70610)
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x70610
    call corb_verb
    ; Set Stream Format = g_hda_fmt (0x20000 | fmt)
    movzx ecx, word [g_hda_fmt]
    or ecx, 0x20000
    mov eax, ebx
    mov edx, edi
    call corb_verb
    ; Unmute output amp at max gain
    call hda_unmute_out_amp
    ; Record (cad << 8) | nid for later format updates (up to 8 DACs)
    mov eax, [g_dac_count]
    cmp eax, 8
    jae .next_nid
    mov ecx, ebx
    shl ecx, 8
    or ecx, edi
    mov [g_dac_list + eax * 4], ecx
    inc dword [g_dac_count]
    push esi
    mov esi, str_dac
    call log_str
    mov eax, edi
    call log_hex8
    mov esi, str_w
    call log_str
    mov eax, [g_wcap]
    call log_hex32
    mov al, 10
    call log_char
    pop esi
    jmp .next_nid

.cfg_mixer:
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x70500
    call corb_verb
    call hda_unmute_out_amp
    ; Also unmute first 4 input amp indices if input amp present (bit 1 of wcap)
    test dword [g_wcap], 0x02
    jz .next_nid
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x37000
    call corb_verb
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x37100
    call corb_verb
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x37200
    call corb_verb
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x37300
    call corb_verb
    jmp .next_nid

.cfg_pin:
    ; Check Pin Capabilities (0xF000C): bit 4 = Output Capable
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF000C
    call corb_verb
    mov [g_pincap], eax
    test eax, 0x10
    jz .next_nid

    ; Skip physically unconnected pins (Config Default bits 31..30 == 1)
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF1C00
    call corb_verb
    shr eax, 30
    cmp eax, 1
    je .next_nid

    ; Power D0
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x70500
    call corb_verb
    ; Enable Pin Output (0x40) + Headphone Drive (0x80 if bit 3 of pincap set)
    mov ecx, 0x70740
    test dword [g_pincap], 0x08
    jz .pin_ctl_go
    mov ecx, 0x707C0
.pin_ctl_go:
    mov eax, ebx
    mov edx, edi
    call corb_verb

    ; Select connection index 0 and unmute input amp if present
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x70100
    call corb_verb
    test dword [g_wcap], 0x02
    jz .no_pin_inamp
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x37000
    call corb_verb
.no_pin_inamp:
    ; Assert EAPD unconditionally on output pins (required on HP IDT codecs)
    mov eax, ebx
    mov edx, edi
    mov ecx, 0x70C02
    call corb_verb
    call hda_unmute_out_amp

    push esi
    mov esi, str_pin
    call log_str
    mov eax, edi
    call log_hex8
    mov esi, str_cfg
    call log_str
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF1C00                ; Config Default
    call corb_verb
    call log_hex32
    mov esi, str_conn
    call log_str
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF0200                ; Connection List entries 0..3
    call corb_verb
    call log_hex32
    mov esi, str_pc
    call log_str
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF0700                ; Pin Control readback
    call corb_verb
    call log_hex8
    mov esi, str_ea
    call log_str
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF0C00                ; EAPD readback
    call corb_verb
    call log_hex8
    mov al, 10
    call log_char
    pop esi
    jmp .next_nid

.next_nid:
    inc edi
    jmp .nid_loop

.next_fg:
    inc esi
    jmp .fg_loop

.next_cad:
    inc ebx
    cmp ebx, 15
    jl .cad_loop

    pop edi
    pop esi
    pop ebx
    ret

; Unmute output amp on (ebx=cad, edi=nid) at its max gain step
hda_unmute_out_amp:
    test dword [g_wcap], 0x04       ; Out Amp Present?
    jz .ua_done
    mov eax, [g_afg_out_gain]
    test dword [g_wcap], 0x08       ; Amp Param Override?
    jz .ua_set
    mov eax, ebx
    mov edx, edi
    mov ecx, 0xF0012
    call corb_verb
    shr eax, 8
    and eax, 0x7F
.ua_set:
    or eax, 0x3B000                 ; Set Output Amp, Left+Right, Unmute, Gain=max
    mov ecx, eax
    mov eax, ebx
    mov edx, edi
    call corb_verb
.ua_done:
    ret

; Update all discovered DACs with current [g_hda_fmt]
hda_update_dac_fmt:
    push ebx
    push esi
    xor esi, esi
.df_loop:
    cmp esi, [g_dac_count]
    jae .df_done
    mov eax, [g_dac_list + esi * 4]
    mov edx, eax
    and edx, 0xFF
    shr eax, 8
    movzx ecx, word [g_hda_fmt]
    or ecx, 0x20000
    call corb_verb
    inc esi
    jmp .df_loop
.df_done:
    pop esi
    pop ebx
    ret

; ============================================================================
; void hda_fill_half_from_ring(eax = half_idx [0|1]) — caller holds IF=0
; Copies up to 2048 B from 32 KB ring into DMA half, applying software volume.
; ============================================================================
hda_fill_half_from_ring:
    push ebx
    push ecx
    push edx
    push esi
    push edi

    mov ebx, eax
    mov ecx, [g_ring_count]
    test ecx, ecx
    jz .ring_empty

    cmp ecx, HALF_BYTES
    jbe .take_ok
    mov ecx, HALF_BYTES
.take_ok:
    mov edx, ecx                    ; edx = bytes to copy

    mov edi, [g_dma_virt]
    test ebx, ebx
    jz .dst_h0
    add edi, HALF_BYTES
.dst_h0:

    ; Copy chunk 1 (tail -> end of ring)
    mov eax, RING_SIZE
    sub eax, [g_ring_tail]
    cmp eax, edx
    jbe .c1_ok
    mov eax, edx
.c1_ok:
    mov esi, g_ring_buf
    add esi, [g_ring_tail]
    mov ecx, eax
    cld
    rep movsb

    ; Copy wrapped chunk 2 if needed
    mov ecx, edx
    sub ecx, eax
    jz .no_wrap
    mov esi, g_ring_buf
    rep movsb
.no_wrap:

    ; Advance tail & decrement count
    mov eax, [g_ring_tail]
    add eax, edx
    and eax, RING_MASK
    mov [g_ring_tail], eax
    sub [g_ring_count], edx

    ; Pad remainder of half with 16-bit signed silence (0)
    mov ecx, HALF_BYTES
    sub ecx, edx
    jz .apply_vol
    xor al, al
    rep stosb

.apply_vol:
    ; Apply software volume if g_vol < 31 (0 = mute, 1..30 = scale)
    movzx ecx, byte [g_vol]
    cmp ecx, 31
    jae .mark_data
    mov edi, [g_dma_virt]
    test ebx, ebx
    jz .vol_h0
    add edi, HALF_BYTES
.vol_h0:
    test ecx, ecx
    jnz .vol_scale
    xor eax, eax
    mov ecx, HALF_BYTES / 4
    rep stosd
    jmp .mark_data
.vol_scale:
    push ebx
    mov ebx, ecx                    ; ebx = vol (1..30)
    mov ecx, HALF_BYTES / 2         ; 1024 signed 16-bit samples
.vs_loop:
    movsx eax, word [edi]
    imul eax, ebx
    sar eax, 5
    mov [edi], ax
    add edi, 2
    dec ecx
    jnz .vs_loop
    pop ebx

.mark_data:
    test ebx, ebx
    jz .md0
    mov byte [g_had_data1], 1
    jmp .fill_done
.md0:
    mov byte [g_had_data0], 1
    jmp .fill_done

.ring_empty:
    mov edi, [g_dma_virt]
    test ebx, ebx
    jz .se_h0
    add edi, HALF_BYTES
.se_h0:
    xor eax, eax
    mov ecx, HALF_BYTES / 4
    cld
    rep stosd
    test ebx, ebx
    jz .ce0
    mov byte [g_had_data1], 0
    jmp .fill_done
.ce0:
    mov byte [g_had_data0], 0

.fill_done:
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; ============================================================================
; int cdecl hda_write_pcm(const uint8_t *src, uint32_t len, uint32_t fmt)
; ============================================================================
hda_write_pcm:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov esi, [ebp + 8]
    mov ecx, [ebp + 12]
    mov eax, [ebp + 16]

    test esi, esi
    jz .ret_zero
    test ecx, ecx
    jz .ret_zero

    pushfd
    cli
    call hda_service_lpib

    ; Apply format change if fmt != 0 and differs from current
    test eax, eax
    jz .fmt_ok
    cmp eax, [g_cur_fmt]
    je .fmt_ok

    push eax
    push ecx
    push esi
    call hda_stop_unlocked
    pop esi
    pop ecx
    pop eax

    mov [g_cur_fmt], eax
    mov edx, eax
    and edx, 0xFFFF
    cmp edx, 4000
    jae .r_ok
    mov edx, 22050
.r_ok:
    mov [g_sample_rate], dx

    xor dl, dl
    test eax, 0x00010000
    jz .f_not16
    mov dl, 1
.f_not16:
    mov [g_is_16bit], dl

    xor dl, dl
    test eax, 0x00020000
    jz .f_notst
    mov dl, 1
.f_notst:
    mov [g_is_stereo], dl

    ; Select 48 kHz (0x0011) for 48000/24000 Hz, else 44.1 kHz (0x4011)
    mov dx, 0x4011
    cmp word [g_sample_rate], 48000
    je .use_48k
    cmp word [g_sample_rate], 24000
    je .use_48k
    jmp .set_hfmt
.use_48k:
    mov dx, 0x0011
.set_hfmt:
    cmp dx, [g_hda_fmt]
    je .fmt_ok
    mov [g_hda_fmt], dx
    push ecx
    push esi
    call hda_update_dac_fmt
    pop esi
    pop ecx

.fmt_ok:
    ; Fast path: 16-bit stereo at native 44.1/48 kHz
    cmp byte [g_is_16bit], 1
    jne .slow_conv
    cmp byte [g_is_stereo], 1
    jne .slow_conv
    cmp word [g_sample_rate], 32000
    jb .slow_conv

    mov ebx, RING_SIZE
    sub ebx, [g_ring_count]
    jz .copy_done
    cmp ebx, ecx
    jbe .take_set
    mov ebx, ecx
.take_set:
    mov eax, RING_SIZE
    sub eax, [g_ring_head]
    cmp eax, ebx
    jbe .w1_ok
    mov eax, ebx
.w1_ok:
    mov edi, g_ring_buf
    add edi, [g_ring_head]
    mov ecx, eax
    cld
    rep movsb

    mov ecx, ebx
    sub ecx, eax
    jz .w_nowrap
    mov edi, g_ring_buf
    rep movsb
.w_nowrap:
    mov eax, [g_ring_head]
    add eax, ebx
    and eax, RING_MASK
    mov [g_ring_head], eax
    add [g_ring_count], ebx
    jmp .copy_done

    ; Up-conversion path for 8-bit unsigned / mono / <= 24 kHz (e.g. SNDTEST)
.slow_conv:
    xor ebx, ebx                    ; ebx = input bytes consumed
    mov edx, [g_ring_head]
.sc_loop:
    cmp ebx, ecx
    jae .sc_done

    ; Need up to 8 bytes free in ring (2 stereo 16-bit frames)
    mov eax, RING_SIZE
    sub eax, [g_ring_count]
    cmp eax, 8
    jb .sc_done

    ; Read left & right 16-bit signed samples into ax (L) and di (R)
    cmp byte [g_is_16bit], 0
    jne .sc_16

    ; 8-bit unsigned -> 16-bit signed
    movzx eax, byte [esi + ebx]
    sub eax, 128
    shl eax, 8
    inc ebx
    mov edi, eax
    cmp byte [g_is_stereo], 0
    je .sc_emit
    cmp ebx, ecx
    jae .sc_emit
    movzx edi, byte [esi + ebx]
    sub edi, 128
    shl edi, 8
    inc ebx
    jmp .sc_emit

.sc_16:
    mov eax, ecx
    sub eax, ebx
    cmp eax, 2
    jb .sc_done
    movzx eax, word [esi + ebx]
    add ebx, 2
    mov edi, eax
    cmp byte [g_is_stereo], 0
    je .sc_emit
    mov eax, ecx
    sub eax, ebx
    cmp eax, 2
    jb .sc_emit
    movzx eax, word [esi + ebx - 2]
    movzx edi, word [esi + ebx]
    add ebx, 2

.sc_emit:
    ; Write 1 stereo frame (L, R = 4 bytes) into ring
    mov [g_ring_buf + edx], ax
    add edx, 2
    and edx, RING_MASK
    mov [g_ring_buf + edx], di
    add edx, 2
    and edx, RING_MASK
    add dword [g_ring_count], 4

    ; If input rate <= 24 kHz, duplicate frame once to match 44.1/48 kHz output
    cmp word [g_sample_rate], 24000
    ja .sc_loop
    mov [g_ring_buf + edx], ax
    add edx, 2
    and edx, RING_MASK
    mov [g_ring_buf + edx], di
    add edx, 2
    and edx, RING_MASK
    add dword [g_ring_count], 4
    jmp .sc_loop

.sc_done:
    mov [g_ring_head], edx

.copy_done:
    cmp byte [g_playing], 0
    jne .restore_ret
    cmp dword [g_ring_count], BUF_BYTES
    jb .restore_ret

    xor eax, eax
    call hda_fill_half_from_ring
    mov eax, 1
    call hda_fill_half_from_ring
    mov byte [g_play_half], 0
    call hda_start_hw

.restore_ret:
    popfd
    mov eax, ebx
    jmp .done

.ret_zero:
    xor eax, eax
.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; void hda_start_hw(void) — caller holds IF=0
; ============================================================================
hda_start_hw:
    push ebx
    push ecx
    push edi

    mov edi, [g_osd_base]

    ; Reset stream descriptor (SRST = 1 -> wait -> 0 -> wait)
    mov byte [edi + SD_CTL0], 0x01
    mov ecx, 10000
.sr1:
    test byte [edi + SD_CTL0], 0x01
    jnz .sr1_ok
    in al, 0x80
    dec ecx
    jnz .sr1
.sr1_ok:
    mov byte [edi + SD_CTL0], 0x00
    mov ecx, 10000
.sr0:
    test byte [edi + SD_CTL0], 0x01
    jz .sr0_ok
    in al, 0x80
    dec ecx
    jnz .sr0
.sr0_ok:

    mov byte [edi + SD_STS], 0x1C       ; clear BCIS | FIFOE | DESE
    mov dword [edi + SD_CBL], BUF_BYTES
    mov word [edi + SD_LVI], 1          ; 2 BDL entries (0 and 1)
    mov ax, [g_hda_fmt]
    mov [edi + SD_FMT], ax
    mov eax, [g_ctrl_phys]
    add eax, 0xC00
    mov [edi + SD_BDPL], eax
    mov dword [edi + SD_BDPU], 0
    mov byte [edi + SD_CTL2], 0x10      ; Stream Number = 1

    ; Enable GIE (bit 31) + OSD0 interrupt (bit g_iss) in INTCTL
    movzx ecx, byte [g_iss]
    mov eax, 1
    shl eax, cl
    or eax, 0x80000000
    mov ebx, [g_mmio]
    mov [ebx + HDA_INTCTL], eax

    mov dword [ebx + HDA_SSYNC], 0
    ; Start DMA + Interrupt on Completion Enable (RUN=0x02 | IOCE=0x04)
    mov byte [edi + SD_CTL0], 0x06
    mov byte [g_playing], 1

    pop edi
    pop ecx
    pop ebx
    ret

; ============================================================================
; void cdecl hda_stop(void)
; ============================================================================
hda_stop:
    pushfd
    cli
    call hda_stop_unlocked
    popfd
    ret

hda_stop_unlocked:
    push ecx
    push edi
    cmp byte [g_playing], 0
    je .st_reset

    mov edi, [g_osd_base]
    mov byte [edi + SD_CTL0], 0x00
    mov ecx, 5000
.w_halt:
    test byte [edi + SD_CTL0], 0x02
    jz .halted
    in al, 0x80
    dec ecx
    jnz .w_halt
.halted:
    mov byte [edi + SD_STS], 0x1C

.st_reset:
    mov byte [g_playing], 0
    mov byte [g_play_half], 0
    mov byte [g_had_data0], 0
    mov byte [g_had_data1], 0
    mov dword [g_ring_head], 0
    mov dword [g_ring_tail], 0
    mov dword [g_ring_count], 0
    pop edi
    pop ecx
    ret

; ============================================================================
; void cdecl hda_irq(uint32_t irq)
; ============================================================================
hda_irq:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov edi, [g_mmio]
    mov eax, [edi + HDA_INTSTS]
    movzx ecx, byte [g_iss]
    bt eax, ecx
    jnc .irq_exit

    mov edi, [g_osd_base]
    mov al, [edi + SD_STS]
    test al, 0x04                   ; BCIS (Buffer Completion Interrupt)
    jz .irq_exit
    mov byte [edi + SD_STS], 0x1C   ; acknowledge interrupt

    call hda_service_lpib

.irq_exit:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; void hda_service_lpib(void) — caller holds IF=0
; Tracks live hardware SD_LPIB half so DMA refills even if PCI IRQ is masked.
; ============================================================================
hda_service_lpib:
    push eax
    push ecx
    push edx
    push ebx
    push esi
    push edi

    cmp byte [g_playing], 0
    je .lp_done

    mov edi, [g_osd_base]
    mov eax, [edi + SD_LPIB]
    xor ebx, ebx
    cmp eax, HALF_BYTES
    jb .lp_half_ok
    mov ebx, 1
.lp_half_ok:
    movzx esi, byte [g_play_half]
    cmp ebx, esi
    je .lp_done

    ; Hardware crossed into the other half: refill the just-finished half (esi)
    mov [g_play_half], bl
    mov eax, esi
    call hda_fill_half_from_ring

    cmp byte [g_had_data0], 0
    jne .lp_done
    cmp byte [g_had_data1], 0
    jne .lp_done
    call hda_stop_unlocked

.lp_done:
    pop edi
    pop esi
    pop ebx
    pop edx
    pop ecx
    pop eax
    ret

; ============================================================================
; void cdecl hda_fm_write(uint32_t reg, uint8_t val)
; Reg 0x1FF: set software output volume (0..31) for PLAY.HXP +/-/M controls.
; ============================================================================
hda_fm_write:
    push ebp
    mov ebp, esp
    cmp dword [ebp + 8], 0x1FF
    jne .fm_done
    mov al, [ebp + 12]
    cmp al, 31
    jbe .vol_ok
    mov al, 31
.vol_ok:
    mov [g_vol], al
    cmp byte [g_has_gpio], 0
    je .fm_done
    movzx ecx, byte [g_gpio_data]
    and ecx, 0xFE
    test al, al
    jnz .gpio_unm
    or ecx, 0x01
.gpio_unm:
    or ecx, 0x71500
.gpio_go:
    mov eax, [g_gpio_cad]
    mov edx, [g_gpio_nid]
    call corb_verb
.fm_done:
    pop ebp
    ret

; ============================================================================
; uint32_t cdecl hda_status(void)
; bit0=present, bit1=playing, bit2=play_half, bit3=0(no OPL3), bit4=ring_ready
; bits 8..15=IRQ, bits 16..23=0, bits 24..31=16 (reports 16-bit DMA capable)
; ============================================================================
hda_status:
    pushfd
    cli
    call hda_service_lpib
    popfd
    mov eax, 1
    cmp byte [g_playing], 0
    je .st_np
    or eax, 0x02
.st_np:
    cmp byte [g_play_half], 0
    je .st_h0
    or eax, 0x04
.st_h0:
    mov ecx, RING_SIZE
    sub ecx, [g_ring_count]
    cmp ecx, HALF_BYTES
    jb .st_full
    or eax, 0x10
.st_full:
    movzx ecx, byte [g_irq]
    shl ecx, 8
    or eax, ecx
    or eax, 0x10000000              ; DMA16 field != 0 so SNDTEST runs 16-bit test
    ret


; ============================================================================
; Compact Boot-Time Codec Diagnostic Logger (displayed by Main> DRIVERS)
; ============================================================================
log_char:
    push edx
    mov edx, [g_log_pos]
    cmp edx, 1980
    jae .lc_done
    mov [g_hda_log + edx], al
    inc edx
    mov byte [g_hda_log + edx], 0
    mov [g_log_pos], edx
.lc_done:
    pop edx
    ret

log_str:
    push eax
    push esi
.ls_loop:
    mov al, [esi]
    test al, al
    jz .ls_done
    call log_char
    inc esi
    jmp .ls_loop
.ls_done:
    pop esi
    pop eax
    ret

log_hex4:
    push eax
    and al, 0x0F
    cmp al, 10
    jb .lh4_num
    add al, 55
    jmp .lh4_out
.lh4_num:
    add al, 48
.lh4_out:
    call log_char
    pop eax
    ret

log_hex8:
    push eax
    shr al, 4
    call log_hex4
    pop eax
    call log_hex4
    ret

log_hex32:
    push eax
    push ecx
    mov ecx, 8
.lh32_loop:
    rol eax, 4
    call log_hex4
    dec ecx
    jnz .lh32_loop
    pop ecx
    pop eax
    ret

align 4
code_end:

data_start:
drv_name:       db "HDA", 0
                times 12 db 0
str_cad:        db "      CAD=", 0
str_id:         db " ID=", 0
str_afg:        db " AFG=", 0
str_gp:         db " GP=", 0
str_gd:         db " GD=", 0
str_dac:        db "      DAC ", 0
str_w:          db " W=", 0
str_pin:        db "      PIN ", 0
str_cfg:        db " CFG=", 0
str_conn:       db " C=", 0
str_pc:         db " P=", 0
str_ea:         db " E=", 0
data_end:

; Uninitialized BSS (zeroed by kernel Pmm_AllocLowFrame)
g_api_ptr       equ data_end + 0    ; dd
g_mmio          equ data_end + 4    ; dd
g_osd_base      equ data_end + 8    ; dd
g_ctrl_phys     equ data_end + 12   ; dd
g_ctrl_virt     equ data_end + 16   ; dd
g_dma_phys      equ data_end + 20   ; dd
g_dma_virt      equ data_end + 24   ; dd
g_pci_bus       equ data_end + 28   ; dd
g_pci_dev       equ data_end + 32   ; dd
g_pci_fn        equ data_end + 36   ; dd
g_corb_mask     equ data_end + 40   ; dd
g_rirb_mask     equ data_end + 44   ; dd
g_cur_fmt       equ data_end + 48   ; dd
g_fg_end        equ data_end + 52   ; dd
g_nid_end       equ data_end + 56   ; dd
g_wcap          equ data_end + 60   ; dd
g_pincap        equ data_end + 64   ; dd
g_afg_out_gain  equ data_end + 68   ; dd
g_dac_count     equ data_end + 72   ; dd
g_ring_head     equ data_end + 76   ; dd
g_ring_tail     equ data_end + 80   ; dd
g_ring_count    equ data_end + 84   ; dd
g_pci_vid       equ data_end + 88   ; dw
g_statests      equ data_end + 90   ; dw
g_hda_fmt       equ data_end + 92   ; dw
g_sample_rate   equ data_end + 94   ; dw
g_irq           equ data_end + 96   ; db
g_iss           equ data_end + 97   ; db
g_is_16bit      equ data_end + 98   ; db
g_is_stereo     equ data_end + 99   ; db
g_vol           equ data_end + 100  ; db
g_playing       equ data_end + 101  ; db
g_play_half     equ data_end + 102  ; db
g_had_data0     equ data_end + 103  ; db
g_had_data1     equ data_end + 104  ; db
g_has_gpio      equ data_end + 105  ; db
g_gpio_data     equ data_end + 106  ; db
g_gpio_cad      equ data_end + 108  ; dd
g_gpio_nid      equ data_end + 112  ; dd
g_gpio_cnt      equ data_end + 116  ; dd
g_gpio_init     equ data_end + 120  ; dd
g_log_pos       equ data_end + 124  ; dd
g_dac_list      equ data_end + 128  ; 8 x dd = 32 B
g_audio_ops     equ data_end + 160  ; 36 B AudioOps
g_ring_buf      equ data_end + 196  ; 32768 B Ring 0 PCM ring buffer
g_hda_log       equ data_end + 196 + RING_SIZE ; 2048 B codec dump
BSS_SIZE        equ 196 + RING_SIZE + 2048
