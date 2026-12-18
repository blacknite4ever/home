; ============================================================================
; Home Loadable Ring 0 Sound Blaster 16 Driver (DRAWER:SB16.DRV)
; Slot: 0xD0010000 | ABI: HDRV v1
; - Probes DSP at 0x220, then 0x240 (requires DSP v4.xx / SB16+)
; - 8-bit/16-bit Auto-Init ISA DMA double-buffered PCM (4 KB = 2 x 2048 B)
; - OPL2/OPL3 FM synth at 0x388..0x38B (with ISA-paced register delays)
; ============================================================================

[BITS 32]
[ORG 0xD000FFE0]                    ; 0xD0010000 - 32-byte HDRV v1 header

API_ALLOC_DMA   equ 0x0C            ; +12: AllocDmaPage() -> phys
API_FREE_DMA    equ 0x10            ; +16: FreeDmaPage(phys)
API_REG_IRQ     equ 0x1C            ; +28: RegisterIrq(irq, fn)
API_REG_AUDIO   equ 0x28            ; +40: RegisterAudio(AudioOps*)

KERN_VIRT_BASE  equ 0xC0000000
ISA_DMA_LIMIT   equ 0x01000000      ; 16 MB (24-bit ISA DMA ceiling)
HALF_BYTES      equ 2048
BUF_BYTES       equ 4096

OPL_ADDR0       equ 0x388
OPL_DATA0       equ 0x389
OPL_ADDR1       equ 0x38A
OPL_DATA1       equ 0x38B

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

    ; Probe SB16 DSP at 0x220, then 0x240
    mov dx, 0x220
    call probe_sb16
    test eax, eax
    jnz .dsp_ok

    mov dx, 0x240
    call probe_sb16
    test eax, eax
    jnz .dsp_ok
    jmp .fail

.dsp_ok:
    ; Detect IRQ from Mixer reg 0x80 (prefer 5, then 7, then 10; skip IRQ 2)
    mov bl, 0x80
    call mixer_read
    test al, 0x02
    jnz .irq_5
    test al, 0x04
    jnz .irq_7
    test al, 0x08
    jnz .irq_10
    ; Default to IRQ 5 and program Mixer 0x80
    mov bl, 0x80
    mov bh, 0x02
    call mixer_write
.irq_5:
    mov byte [g_irq], 5
    jmp .irq_done
.irq_7:
    mov byte [g_irq], 7
    jmp .irq_done
.irq_10:
    mov byte [g_irq], 10
.irq_done:

    ; Detect DMA8 (1, 3, 0) & DMA16 (5, 6, 7) from Mixer reg 0x81
    mov bl, 0x81
    call mixer_read
    mov cl, al

    mov byte [g_dma8], 1
    test cl, 0x02
    jnz .d8_done
    test cl, 0x08
    jnz .d8_3
    test cl, 0x01
    jnz .d8_0
    jmp .d8_done
.d8_3:
    mov byte [g_dma8], 3
    jmp .d8_done
.d8_0:
    mov byte [g_dma8], 0
.d8_done:

    mov byte [g_dma16], 0
    test cl, 0x20
    jnz .d16_5
    test cl, 0x40
    jnz .d16_6
    test cl, 0x80
    jnz .d16_7
    jmp .d16_done
.d16_5:
    mov byte [g_dma16], 5
    jmp .d16_done
.d16_6:
    mov byte [g_dma16], 6
    jmp .d16_done
.d16_7:
    mov byte [g_dma16], 7
.d16_done:

    ; Allocate one 4 KB DMA page strictly below 16 MB
    mov eax, [g_api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail
    cmp eax, ISA_DMA_LIMIT
    jae .fail_free_dma

    mov [g_dma_phys], eax
    add eax, KERN_VIRT_BASE
    mov [g_dma_virt], eax

    ; Initialize buffer/playback state
    mov dword [g_cur_fmt], 22050
    mov word [g_sample_rate], 22050
    mov byte [g_playing], 0
    mov byte [g_is_16bit], 0
    mov byte [g_is_stereo], 0
    mov byte [g_play_half], 0
    mov byte [g_write_half], 0
    mov byte [g_free_mask], 0x03
    mov byte [g_had_data0], 0
    mov byte [g_had_data1], 0
    mov dword [g_write_off], 0

    ; Set audible mixer defaults (Master, Voice, FM) & enable speaker
    mov bl, 0x22
    mov bh, 0xEE
    call mixer_write
    mov bl, 0x04
    mov bh, 0xEE
    call mixer_write
    mov bl, 0x26
    mov bh, 0xCC
    call mixer_write
    mov bl, 0xD1                    ; DSP Speaker ON
    call dsp_write

    ; Probe OPL2/OPL3 FM synth at 0x388
    call detect_opl3

    ; Register IRQ handler (last hardware step before RegisterAudio)
    movzx eax, byte [g_irq]
    push dword sb16_irq
    push eax
    mov eax, [g_api_ptr]
    call [eax + API_REG_IRQ]
    add esp, 8
    test eax, eax
    jz .fail_free_dma

    ; Populate AudioOps (36 bytes) and register with kernel
    cld
    mov edi, g_audio_ops
    mov esi, drv_name
    mov ecx, 16
    rep movsb

    mov al, [g_irq]
    mov [g_audio_ops + 16], al
    mov al, [g_dma8]
    mov [g_audio_ops + 17], al
    xor ax, ax
    cmp byte [g_opl3_present], 0
    je .no_opl_flg
    or ax, 0x01                     ; bit 0 = OPL3 present
.no_opl_flg:
    cmp byte [g_dma16], 0
    je .no_16_flg
    or ax, 0x02                     ; bit 1 = 16-bit DMA capable
.no_16_flg:
    mov [g_audio_ops + 18], ax
    mov dword [g_audio_ops + 20], sb16_write_pcm
    mov dword [g_audio_ops + 24], sb16_stop
    mov dword [g_audio_ops + 28], sb16_fm_write
    mov dword [g_audio_ops + 32], sb16_status

    push dword g_audio_ops
    mov eax, [g_api_ptr]
    call [eax + API_REG_AUDIO]
    add esp, 4
    test eax, eax
    jz .fail_free_dma

    mov eax, 1
    jmp .done

.fail_free_dma:
    mov eax, [g_dma_phys]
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
; int probe_sb16(dx = base_port)
; Returns 1 if SB16 DSP (v4.xx+) responded to reset, else 0.
; ============================================================================
probe_sb16:
    push ebx
    mov [g_dsp_base], dx
    call dsp_reset
    test eax, eax
    jz .no_sb

    ; Query DSP version (command 0xE1 -> major, minor)
    mov bl, 0xE1
    call dsp_write
    call dsp_read
    cmp eax, 4
    jl .no_sb
    call dsp_read                   ; discard minor version
    mov eax, 1
    pop ebx
    ret

.no_sb:
    xor eax, eax
    pop ebx
    ret

; ============================================================================
; void detect_opl3(void)
; Classic Yamaha Timer 1 overflow check on 0x388/0x389.
; ============================================================================
detect_opl3:
    mov byte [g_opl3_present], 0

    mov eax, 0x04
    mov cl, 0x60                    ; mask & reset timers 1 & 2
    call opl_write_raw
    mov eax, 0x04
    mov cl, 0x80                    ; reset IRQ flags
    call opl_write_raw

    mov dx, OPL_ADDR0
    in al, dx
    and al, 0xE0
    test al, al
    jnz .opl_done

    mov eax, 0x02                   ; Timer 1 = 0xFF
    mov cl, 0xFF
    call opl_write_raw
    mov eax, 0x04                   ; start Timer 1
    mov cl, 0x21
    call opl_write_raw

    ; Wait ~120 ISA bus reads (> 80 us Timer 1 overflow)
    mov ecx, 120
    mov dx, OPL_ADDR0
.opl_wait:
    in al, dx
    dec ecx
    jnz .opl_wait

    mov bl, al                      ; save raw status byte
    mov eax, 0x04
    mov cl, 0x60
    call opl_write_raw
    mov eax, 0x04
    mov cl, 0x80
    call opl_write_raw

    and bl, 0xE6
    cmp bl, 0xC0                    ; Timer 1 + IRQ set, bits 1..2 clear (OPL3)
    je .opl3_found
    and bl, 0xE0
    cmp bl, 0xC0                    ; OPL2 fallback
    jne .opl_done
    mov byte [g_opl3_present], 1
    jmp .opl_done

.opl3_found:
    mov byte [g_opl3_present], 1
    ; Enable OPL3 extension mode (Bank 1 reg 0x05 = 0x01)
    mov eax, 0x105
    mov cl, 0x01
    call opl_write_raw

.opl_done:
    ret

; ============================================================================
; int cdecl sb16_write_pcm(const uint8_t *src, uint32_t len, uint32_t fmt)
; fmt: bits 0..15 = sampleRate (0 = keep current), bit16 = 16-bit, bit17 = stereo
; Returns number of bytes copied into the DMA ring buffer.
; ============================================================================
sb16_write_pcm:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov esi, [ebp + 8]              ; src
    mov ecx, [ebp + 12]             ; remaining bytes
    mov eax, [ebp + 16]             ; fmt

    test esi, esi
    jz .ret_zero
    test ecx, ecx
    jz .ret_zero

    pushfd
    cli

    ; Apply format change if fmt != 0 and differs from current
    test eax, eax
    jz .fmt_ok
    cmp eax, [g_cur_fmt]
    je .fmt_ok

    push eax
    push ecx
    push esi
    call sb16_stop_unlocked
    pop esi
    pop ecx
    pop eax

    mov [g_cur_fmt], eax
    mov edx, eax
    and edx, 0xFFFF
    cmp edx, 4000
    jae .rate_lo_ok
    mov edx, 22050
.rate_lo_ok:
    cmp edx, 44100
    jbe .rate_hi_ok
    mov edx, 44100
.rate_hi_ok:
    mov [g_sample_rate], dx

    xor dl, dl
    test eax, 0x00010000
    jz .not_16
    cmp byte [g_dma16], 0
    je .not_16
    mov dl, 1
.not_16:
    mov [g_is_16bit], dl

    xor dl, dl
    test eax, 0x00020000
    jz .not_st
    mov dl, 1
.not_st:
    mov [g_is_stereo], dl

.fmt_ok:
    ; If stopped, pre-silence both halves so short writes don't play garbage
    cmp byte [g_playing], 0
    jne .copy_init
    xor eax, eax
    call sb16_silence_half
    mov eax, 1
    call sb16_silence_half
    mov byte [g_play_half], 0
    mov byte [g_write_half], 0
    mov byte [g_free_mask], 0x03
    mov byte [g_had_data0], 0
    mov byte [g_had_data1], 0
    mov dword [g_write_off], 0

.copy_init:
    xor ebx, ebx                    ; ebx = total bytes written

.copy_loop:
    test ecx, ecx
    jz .copy_done

    ; Check if g_write_half is free to accept data
    movzx edx, byte [g_write_half]
    mov eax, 1
    push ecx
    mov cl, dl
    shl eax, cl
    pop ecx
    test al, [g_free_mask]
    jz .copy_done                   ; both halves full

    ; edi = g_dma_virt + (half * 2048) + g_write_off
    mov edi, [g_dma_virt]
    test edx, edx
    jz .h0_off
    add edi, HALF_BYTES
.h0_off:
    add edi, [g_write_off]

    ; take = min(ecx, HALF_BYTES - g_write_off)
    mov eax, HALF_BYTES
    sub eax, [g_write_off]
    cmp eax, ecx
    jbe .take_ok
    mov eax, ecx
.take_ok:
    push ecx
    push eax
    mov ecx, eax
    cld
    rep movsb
    pop eax
    pop ecx

    ; Mark half as containing fresh audio
    test edx, edx
    jz .mark0
    mov byte [g_had_data1], 1
    jmp .mark_done
.mark0:
    mov byte [g_had_data0], 1
.mark_done:
    add ebx, eax
    sub ecx, eax
    add [g_write_off], eax

    ; If half is full, clear its free bit and advance to other half
    cmp dword [g_write_off], HALF_BYTES
    jb .copy_loop

    mov al, 1
    push ecx
    mov cl, dl
    shl al, cl
    pop ecx
    not al
    and [g_free_mask], al
    xor dl, 1
    mov [g_write_half], dl
    mov dword [g_write_off], 0
    jmp .copy_loop

.copy_done:
    test ebx, ebx
    jz .restore_ret
    cmp byte [g_playing], 0
    jne .restore_ret
    call sb16_start_hw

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
; void sb16_start_hw(void) — caller holds IF=0
; Programs 8237A auto-init DMA & SB16 DSP output.
; ============================================================================
sb16_start_hw:
    push ebx
    push esi
    push edi

    cmp byte [g_is_16bit], 0
    jne .dma_16

    ; --- 8-bit ISA DMA (channels 0..3) ---
    movzx esi, byte [g_dma8]
    mov al, 0x04
    or al, byte [g_dma8]
    out 0x0A, al                    ; mask channel
    xor al, al
    out 0x0C, al                    ; clear flip-flop
    mov al, 0x58
    or al, byte [g_dma8]
    out 0x0B, al                    ; single, auto-init, mem->dev

    mov eax, [g_dma_phys]
    mov dx, [dma8_addr_tbl + esi * 2]
    out dx, al
    mov al, ah
    out dx, al

    mov eax, [g_dma_phys]
    shr eax, 16
    mov dx, [dma8_page_tbl + esi * 2]
    out dx, al

    mov dx, [dma8_cnt_tbl + esi * 2]
    mov al, (BUF_BYTES - 1) & 0xFF
    out dx, al
    mov al, ((BUF_BYTES - 1) >> 8) & 0xFF
    out dx, al

    mov al, [g_dma8]
    out 0x0A, al                    ; unmask channel
    jmp .prog_dsp

.dma_16:
    ; --- 16-bit ISA DMA (channels 5..7) ---
    movzx esi, byte [g_dma16]
    sub esi, 4                      ; 1..3
    mov eax, esi
    or al, 0x04
    out 0xD4, al                    ; mask channel
    xor al, al
    out 0xD8, al                    ; clear flip-flop
    mov eax, esi
    or al, 0x58
    out 0xD6, al                    ; single, auto-init, mem->dev

    mov eax, [g_dma_phys]
    shr eax, 1                      ; 16-bit word address
    mov dx, [dma16_addr_tbl + esi * 2]
    out dx, al
    mov al, ah
    out dx, al

    mov eax, [g_dma_phys]
    shr eax, 16
    and al, 0xFE
    mov dx, [dma16_page_tbl + esi * 2]
    out dx, al

    ; Count in 16-bit words minus 1 (4096 B = 2048 words -> 2047)
    mov dx, [dma16_cnt_tbl + esi * 2]
    mov al, ((BUF_BYTES / 2) - 1) & 0xFF
    out dx, al
    mov al, (((BUF_BYTES / 2) - 1) >> 8) & 0xFF
    out dx, al

    mov eax, esi
    out 0xD4, al                    ; unmask channel

.prog_dsp:
    ; Set output sample rate (command 0x41, hi, lo)
    mov bl, 0x41
    call dsp_write
    mov ax, [g_sample_rate]
    mov bl, ah
    call dsp_write
    mov ax, [g_sample_rate]
    mov bl, al
    call dsp_write

    cmp byte [g_is_16bit], 0
    jne .dsp_16

    ; 8-bit auto-init output (0xC6): unsigned mono (0x00) / stereo (0x20)
    mov bl, 0xC6
    call dsp_write
    xor bl, bl
    cmp byte [g_is_stereo], 0
    je .dsp8_mode
    mov bl, 0x20
.dsp8_mode:
    call dsp_write
    mov bl, (HALF_BYTES - 1) & 0xFF
    call dsp_write
    mov bl, ((HALF_BYTES - 1) >> 8) & 0xFF
    call dsp_write
    jmp .started

.dsp_16:
    ; 16-bit auto-init output (0xB6): signed mono (0x10) / stereo (0x30)
    mov bl, 0xB6
    call dsp_write
    mov bl, 0x10
    cmp byte [g_is_stereo], 0
    je .dsp16_mode
    mov bl, 0x30
.dsp16_mode:
    call dsp_write
    mov bl, ((HALF_BYTES / 2) - 1) & 0xFF
    call dsp_write
    mov bl, (((HALF_BYTES / 2) - 1) >> 8) & 0xFF
    call dsp_write

.started:
    mov byte [g_playing], 1
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; void cdecl sb16_stop(void)
; ============================================================================
sb16_stop:
    pushfd
    cli
    call sb16_stop_unlocked
    popfd
    ret

sb16_stop_unlocked:
    push ebx
    cmp byte [g_playing], 0
    je .reset_state

    cmp byte [g_is_16bit], 0
    jne .stop_16
    mov bl, 0xD0                    ; pause 8-bit DMA
    call dsp_write
    mov bl, 0xDA                    ; exit 8-bit auto-init
    call dsp_write
    mov al, 0x04
    or al, [g_dma8]
    out 0x0A, al
    jmp .reset_state

.stop_16:
    mov bl, 0xD5                    ; pause 16-bit DMA
    call dsp_write
    mov bl, 0xD9                    ; exit 16-bit auto-init
    call dsp_write
    mov al, [g_dma16]
    sub al, 4
    or al, 0x04
    out 0xD4, al

.reset_state:
    mov byte [g_playing], 0
    mov byte [g_play_half], 0
    mov byte [g_write_half], 0
    mov byte [g_free_mask], 0x03
    mov byte [g_had_data0], 0
    mov byte [g_had_data1], 0
    mov dword [g_write_off], 0
    pop ebx
    ret

; ============================================================================
; void cdecl sb16_irq(uint32_t irq)
; ============================================================================
sb16_irq:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    ; Read Mixer 0x82 to identify & acknowledge 8-bit / 16-bit IRQ
    mov bl, 0x82
    call mixer_read
    mov cl, al
    test cl, 0x03
    jz .irq_exit

    movzx edx, word [g_dsp_base]
    test cl, 0x01
    jz .no_ack8
    push edx
    add dx, 0x0E
    in al, dx
    pop edx
.no_ack8:
    test cl, 0x02
    jz .no_ack16
    add dx, 0x0F
    in al, dx
.no_ack16:

    cmp byte [g_playing], 0
    je .irq_exit

    ; finished = g_play_half; g_play_half ^= 1
    movzx esi, byte [g_play_half]
    mov eax, esi
    xor eax, 1
    mov [g_play_half], al

    ; Do not wipe half if producer is mid-way through a partial write into it
    movzx edx, byte [g_write_half]
    cmp edx, esi
    jne .wipe_finished
    cmp dword [g_write_off], 0
    jne .skip_wipe

.wipe_finished:
    mov eax, esi
    call sb16_silence_half
    mov al, 1
    mov ecx, esi
    shl al, cl
    or [g_free_mask], al

.skip_wipe:
    ; Mark finished half consumed; auto-stop when both halves are silent
    test esi, esi
    jz .clr_hd0
    mov byte [g_had_data1], 0
    jmp .chk_idle
.clr_hd0:
    mov byte [g_had_data0], 0
.chk_idle:
    cmp byte [g_had_data0], 0
    jne .irq_exit
    cmp byte [g_had_data1], 0
    jne .irq_exit
    call sb16_stop_unlocked

.irq_exit:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; void cdecl sb16_fm_write(uint32_t reg, uint8_t val)
; bit 8 of reg selects OPL3 Bank 1 (0x38A/0x38B).
; ============================================================================
sb16_fm_write:
    push ebp
    mov ebp, esp
    cmp byte [g_opl3_present], 0
    je .fm_done
    mov eax, [ebp + 8]
    mov cl, [ebp + 12]
    call opl_write_raw
.fm_done:
    pop ebp
    ret

; Internal: eax = reg (0..0x1FF), cl = val
opl_write_raw:
    mov dx, OPL_ADDR0
    test eax, 0x100
    jz .bank0
    mov dx, OPL_ADDR1
.bank0:
    out dx, al
    push ecx
    mov ecx, 6
    push edx
    mov dx, OPL_ADDR0
.w1:
    in al, dx
    dec ecx
    jnz .w1
    pop edx
    pop ecx

    inc dx                          ; data port = addr + 1
    mov al, cl
    out dx, al
    mov ecx, 35
    mov dx, OPL_ADDR0
.w2:
    in al, dx
    dec ecx
    jnz .w2
    ret

; ============================================================================
; uint32_t cdecl sb16_status(void)
; bit0=present, bit1=playing, bit2=play_half, bit3=opl3, bit4=half_free
; bits 8..15=IRQ, bits 16..23=DMA8, bits 24..31=DMA16
; ============================================================================
sb16_status:
    mov eax, 1
    cmp byte [g_playing], 0
    je .st_not_play
    or eax, 0x02
.st_not_play:
    cmp byte [g_play_half], 0
    je .st_h0
    or eax, 0x04
.st_h0:
    cmp byte [g_opl3_present], 0
    je .st_no_opl
    or eax, 0x08
.st_no_opl:
    cmp byte [g_free_mask], 0
    je .st_full
    or eax, 0x10
.st_full:
    movzx ecx, byte [g_irq]
    shl ecx, 8
    or eax, ecx
    movzx ecx, byte [g_dma8]
    shl ecx, 16
    or eax, ecx
    movzx ecx, byte [g_dma16]
    shl ecx, 24
    or eax, ecx
    ret

; ============================================================================
; Low-Level DSP, Mixer & Buffer Helpers
; ============================================================================
sb16_silence_half:
    push ecx
    push edi
    mov edi, [g_dma_virt]
    test eax, eax
    jz .s_h0
    add edi, HALF_BYTES
.s_h0:
    mov eax, 0x80808080             ; 8-bit unsigned silence
    cmp byte [g_is_16bit], 0
    je .s_fill
    xor eax, eax                    ; 16-bit signed silence
.s_fill:
    mov ecx, HALF_BYTES / 4
    cld
    rep stosd
    pop edi
    pop ecx
    ret

dsp_reset:
    movzx edx, word [g_dsp_base]
    add dx, 0x06
    mov al, 1
    out dx, al
    mov ecx, 16
.rst_wait:
    in al, 0x80
    dec ecx
    jnz .rst_wait
    xor al, al
    out dx, al

    mov ecx, 65535
.rst_poll:
    movzx edx, word [g_dsp_base]
    add dx, 0x0E
    in al, dx
    test al, 0x80
    jz .rst_next
    sub dx, 4                       ; base + 0x0A
    in al, dx
    cmp al, 0xAA
    je .rst_ok
.rst_next:
    dec ecx
    jnz .rst_poll
    xor eax, eax
    ret
.rst_ok:
    mov eax, 1
    ret

dsp_write:
    movzx edx, word [g_dsp_base]
    add dx, 0x0C
    mov ecx, 65535
.dw_wait:
    in al, dx
    test al, 0x80
    jz .dw_send
    dec ecx
    jnz .dw_wait
    ret
.dw_send:
    mov al, bl
    out dx, al
    ret

dsp_read:
    movzx edx, word [g_dsp_base]
    add dx, 0x0E
    mov ecx, 65535
.dr_wait:
    in al, dx
    test al, 0x80
    jnz .dr_get
    dec ecx
    jnz .dr_wait
    mov eax, -1
    ret
.dr_get:
    sub dx, 4                       ; base + 0x0A
    in al, dx
    movzx eax, al
    ret

mixer_write:
    movzx edx, word [g_dsp_base]
    add dx, 0x04
    mov al, bl
    out dx, al
    inc dx
    mov al, bh
    out dx, al
    ret

mixer_read:
    movzx edx, word [g_dsp_base]
    add dx, 0x04
    mov al, bl
    out dx, al
    inc dx
    in al, dx
    ret

align 4
code_end:

data_start:
drv_name:       db "SB16", 0
                times 11 db 0
dma8_addr_tbl:  dw 0x00, 0x02, 0x04, 0x06
dma8_cnt_tbl:   dw 0x01, 0x03, 0x05, 0x07
dma8_page_tbl:  dw 0x87, 0x83, 0x81, 0x82
dma16_addr_tbl: dw 0x00, 0xC4, 0xC8, 0xCC
dma16_cnt_tbl:  dw 0x00, 0xC6, 0xCA, 0xCE
dma16_page_tbl: dw 0x00, 0x8B, 0x89, 0x8A
data_end:

; Uninitialized BSS (zeroed by kernel Pmm_AllocLowFrame)
g_api_ptr       equ data_end + 0    ; dd
g_dma_phys      equ data_end + 4    ; dd
g_dma_virt      equ data_end + 8    ; dd
g_cur_fmt       equ data_end + 12   ; dd
g_sample_rate   equ data_end + 16   ; dw
g_dsp_base      equ data_end + 18   ; dw
g_irq           equ data_end + 20   ; db
g_dma8          equ data_end + 21   ; db
g_dma16         equ data_end + 22   ; db
g_opl3_present  equ data_end + 23   ; db
g_playing       equ data_end + 24   ; db
g_is_16bit      equ data_end + 25   ; db
g_is_stereo     equ data_end + 26   ; db
g_play_half     equ data_end + 27   ; db
g_write_half    equ data_end + 28   ; db
g_free_mask     equ data_end + 29   ; db
g_had_data0     equ data_end + 30   ; db
g_had_data1     equ data_end + 31   ; db
g_write_off     equ data_end + 32   ; dd
g_audio_ops     equ data_end + 36   ; 36 B AudioOps
BSS_SIZE        equ 72
