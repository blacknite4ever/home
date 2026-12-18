; ============================================================================
; Home Ring 3 Sound Blaster 16 Smoke Test (UTILITY:SNDTEST.HXP)
; Freestanding 32-bit NASM (Zero libc/libfb, Pure INT 0x80 ABI)
; Tests SYS_AUDIO_STATUS (43), 8-bit & 16-bit PCM DMA (40/41), OPL3 FM (42)
; ============================================================================

[BITS 32]
[ORG 0x003FFFE0]                    ; USER_LOAD_BASE (0x00400000) - 32 B header

SYS_EXIT            equ 0
SYS_PRINT           equ 1
SYS_PRINT_UINT      equ 2
SYS_GET_TICKS       equ 4
SYS_GET_KEY         equ 5
SYS_YIELD           equ 6
SYS_AUDIO_WRITE     equ 40
SYS_AUDIO_STOP      equ 41
SYS_AUDIO_FM        equ 42
SYS_AUDIO_STATUS    equ 43

HALF_BYTES          equ 2048
FMT_8U_22050        equ 22050       ; 22050 Hz, 8-bit unsigned, mono
FMT_16S_22050       equ 0x00015622  ; 22050 Hz | bit16 (16-bit signed LE mono)
TIMEOUT_TICKS       equ 200         ; 2 seconds @ 100 Hz

; --- 32-byte HOME .HXP Header ---
hdr_start:
    db "HOME"
    dw 1                            ; Version = 1
    dw 0                            ; Flags = 0
    dd hxp_entry - code_start       ; EntryOffset
    dd code_end - code_start        ; CodeSize
    dd data_end - data_start        ; DataSize
    dd BSS_SIZE                     ; BssSize
    dd 0x000000FF                   ; RoomPermissions
    dd 2                            ; Priority = PRI_NORMAL

code_start:
hxp_entry:
    cld
    mov dword [g_fails], 0

    mov ebx, msg_banner
    call print_str

    ; 1. Query SYS_AUDIO_STATUS
    mov eax, SYS_AUDIO_STATUS
    int 0x80
    mov [g_status], eax
    test eax, 0x01
    jnz .have_audio

    mov ebx, msg_nodrv
    call print_str
    inc dword [g_fails]
    jmp .wait_exit

.have_audio:
    mov ebx, msg_irq
    call print_str
    mov ebx, [g_status]
    shr ebx, 8
    and ebx, 0xFF
    call print_uint

    mov ebx, msg_dma8
    call print_str
    mov ebx, [g_status]
    shr ebx, 16
    and ebx, 0xFF
    call print_uint

    mov ebx, msg_dma16
    call print_str
    mov ebx, [g_status]
    shr ebx, 24
    and ebx, 0xFF
    call print_uint

    mov ebx, msg_opl
    call print_str
    test dword [g_status], 0x08
    jz .opl_no
    mov ebx, msg_yes
    jmp .opl_out
.opl_no:
    mov ebx, msg_no
.opl_out:
    call print_str

    ; 2. Test 1: 8-bit unsigned mono PCM (~345 Hz square wave, 6 x 2048 B)
    mov ebx, msg_t1
    call print_str
    call fill_8bit_square
    mov ebx, FMT_8U_22050
    mov ecx, 6
    call stream_pcm
    test eax, eax
    jnz .t1_ok
    inc dword [g_fails]
    mov ebx, msg_fail_irq
    call print_str
    jmp .test2
.t1_ok:
    mov ebx, msg_ok
    call print_str

.test2:
    ; 3. Test 2: 16-bit signed mono PCM (~689 Hz square wave, 10 x 2048 B)
    mov eax, [g_status]
    shr eax, 24
    and eax, 0xFF
    test eax, eax
    jz .t2_skip

    mov ebx, msg_t2
    call print_str
    call fill_16bit_square
    mov ebx, FMT_16S_22050
    mov ecx, 10
    call stream_pcm
    test eax, eax
    jnz .t2_ok
    inc dword [g_fails]
    mov ebx, msg_fail_irq
    call print_str
    jmp .test3
.t2_ok:
    mov ebx, msg_ok
    call print_str
    jmp .test3
.t2_skip:
    mov ebx, msg_t2_skip
    call print_str

.test3:
    ; 4. Test 3: OPL2/OPL3 FM synth (440 Hz sine on Ch 0, ~0.6 s)
    test dword [g_status], 0x08
    jz .t3_skip

    mov ebx, msg_t3
    call print_str
    call play_opl_tone
    mov ebx, msg_ok
    call print_str
    jmp .summary
.t3_skip:
    mov ebx, msg_t3_skip
    call print_str

.summary:
    mov eax, SYS_AUDIO_STOP
    int 0x80
    cmp dword [g_fails], 0
    jne .res_fail
    mov ebx, msg_pass
    call print_str
    jmp .wait_exit
.res_fail:
    mov ebx, msg_fail_end
    call print_str

.wait_exit:
    mov ebx, msg_anykey
    call print_str
.wk_loop:
    mov eax, SYS_GET_KEY
    int 0x80
    test eax, eax
    jnz .do_exit
    mov eax, SYS_YIELD
    int 0x80
    jmp .wk_loop
.do_exit:
    mov ebx, [g_fails]
    mov eax, SYS_EXIT
    int 0x80

; ============================================================================
; fill_8bit_square: 32 exact cycles (32x 0xC8 + 32x 0x38 = 2048 B -> ~345 Hz)
; ============================================================================
fill_8bit_square:
    push edi
    mov edi, pcm_buf
    mov edx, 32
.c8_loop:
    mov al, 0xC8
    mov ecx, 32
    rep stosb
    mov al, 0x38
    mov ecx, 32
    rep stosb
    dec edx
    jnz .c8_loop
    pop edi
    ret

; ============================================================================
; fill_16bit_square: 32 exact cycles (16x +8192 + 16x -8192 = 2048 B -> ~689 Hz)
; ============================================================================
fill_16bit_square:
    push edi
    mov edi, pcm_buf
    mov edx, 32
.c16_loop:
    mov ax, 0x2000
    mov ecx, 16
    rep stosw
    mov ax, 0xE000
    mov ecx, 16
    rep stosw
    dec edx
    jnz .c16_loop
    pop edi
    ret

; ============================================================================
; int stream_pcm(ebx = fmt, ecx = chunk_count)
; Returns 1 if all chunks played and DMA auto-stopped, 0 on error/IRQ timeout.
; ============================================================================
stream_pcm:
    push esi
    push edi
    mov edi, ebx                    ; fmt
    mov esi, ecx                    ; remaining chunks

.chunk_loop:
    test esi, esi
    jz .wait_drain
    mov dword [g_off], 0
    mov dword [g_rem], HALF_BYTES
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [g_t0], eax

.write_retry:
    mov ebx, pcm_buf
    add ebx, [g_off]
    mov ecx, [g_rem]
    mov edx, edi
    mov eax, SYS_AUDIO_WRITE
    int 0x80
    cmp eax, 0
    jl .sp_fail
    jz .sp_wait

    add [g_off], eax
    sub [g_rem], eax
    cmp dword [g_rem], 0
    je .chunk_done
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [g_t0], eax
    jmp .write_retry

.sp_wait:
    mov eax, SYS_GET_TICKS
    int 0x80
    sub eax, [g_t0]
    cmp eax, TIMEOUT_TICKS
    jae .sp_fail
    mov eax, SYS_YIELD
    int 0x80
    jmp .write_retry

.chunk_done:
    dec esi
    jmp .chunk_loop

.wait_drain:
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [g_t0], eax
.drain_loop:
    mov eax, SYS_AUDIO_STATUS
    int 0x80
    test eax, 0x02                  ; bit 1 = playing
    jz .sp_ok
    mov eax, SYS_GET_TICKS
    int 0x80
    sub eax, [g_t0]
    cmp eax, TIMEOUT_TICKS
    jae .sp_fail
    mov eax, SYS_YIELD
    int 0x80
    jmp .drain_loop

.sp_fail:
    mov eax, SYS_AUDIO_STOP
    int 0x80
    xor eax, eax
    jmp .sp_ret
.sp_ok:
    mov eax, 1
.sp_ret:
    pop edi
    pop esi
    ret

; ============================================================================
; play_opl_tone: 440 Hz sine wave on OPL2/OPL3 Channel 0 (~0.6 s)
; ============================================================================
play_opl_tone:
    mov ebx, 0x01
    mov ecx, 0x20
    call fm_wr  ; enable waveforms
    ; Modulator (slot 0x00): MULT=1, TL=0x3F (muted -> pure sine carrier)
    mov ebx, 0x20
    mov ecx, 0x01
    call fm_wr
    mov ebx, 0x40
    mov ecx, 0x3F
    call fm_wr
    mov ebx, 0x60
    mov ecx, 0xF0
    call fm_wr
    mov ebx, 0x80
    mov ecx, 0x0F
    call fm_wr
    mov ebx, 0xE0
    mov ecx, 0x00
    call fm_wr
    ; Carrier (slot 0x03): MULT=1, TL=0x08 (audible), fast attack
    mov ebx, 0x23
    mov ecx, 0x01
    call fm_wr
    mov ebx, 0x43
    mov ecx, 0x08
    call fm_wr
    mov ebx, 0x63
    mov ecx, 0xF0
    call fm_wr
    mov ebx, 0x83
    mov ecx, 0x77
    call fm_wr
    mov ebx, 0xE3
    mov ecx, 0x00
    call fm_wr
    ; Feedback/Connection: L+R on OPL3 (0x30), FM mode (0x00)
    mov ebx, 0xC0
    mov ecx, 0x30
    call fm_wr
    ; 440 Hz: Block 4, F-Num 0x0244 -> Key-On (0x20 | 0x10 | 0x02 = 0x32)
    mov ebx, 0xA0
    mov ecx, 0x44
    call fm_wr
    mov ebx, 0xB0
    mov ecx, 0x32
    call fm_wr

    mov ebx, 60
    call sleep_ticks

    ; Key-Off
    mov ebx, 0xB0
    mov ecx, 0x12
    call fm_wr
    mov ebx, 10
    call sleep_ticks
    ret

fm_wr:
    mov eax, SYS_AUDIO_FM
    int 0x80
    ret

sleep_ticks:
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [g_t0], eax
.sl_loop:
    mov eax, SYS_GET_TICKS
    int 0x80
    sub eax, [g_t0]
    cmp eax, ebx
    jae .sl_done
    mov eax, SYS_YIELD
    int 0x80
    jmp .sl_loop
.sl_done:
    ret

print_str:
    mov eax, SYS_PRINT
    int 0x80
    ret

print_uint:
    mov eax, SYS_PRINT_UINT
    int 0x80
    ret

align 4
code_end:

data_start:
msg_banner:   db "=== HOME SB16 Smoke Test (UTILITY:SNDTEST.HXP) ===", 10, 0
msg_nodrv:    db "[FAIL] No audio .DRV loaded (check DRIVERS / BLUEPRNT.TXT).", 10, 0
msg_irq:      db "Audio: SB16 | IRQ=", 0
msg_dma8:     db " | DMA8=", 0
msg_dma16:    db " | DMA16=", 0
msg_opl:      db " | OPL3=", 0
msg_yes:      db "YES", 10, 0
msg_no:       db "NO", 10, 0
msg_t1:       db "[1/3] 8-bit PCM (~345 Hz)... ", 0
msg_t2:       db "[2/3] 16-bit PCM (~689 Hz)... ", 0
msg_t2_skip:  db "[2/3] 16-bit PCM... SKIP (no DMA16)", 10, 0
msg_t3:       db "[3/3] OPL3 FM (~440 Hz)... ", 0
msg_t3_skip:  db "[3/3] OPL3 FM... SKIP (no OPL at 0x388)", 10, 0
msg_ok:       db "OK", 10, 0
msg_fail_irq: db "FAIL (IRQ/DMA timeout)", 10, 0
msg_pass:     db 10, "SNDTEST: PASS", 10, 0
msg_fail_end: db 10, "SNDTEST: FAIL", 10, 0
msg_anykey:   db "Press any key to exit...", 10, 0
align 4
data_end:

; Uninitialized BSS (zero-filled by kernel page allocator)
pcm_buf     equ data_end + 0        ; 2048 B
g_status    equ data_end + 2048     ; dd
g_fails     equ data_end + 2052     ; dd
g_off       equ data_end + 2056     ; dd
g_rem       equ data_end + 2060     ; dd
g_t0        equ data_end + 2064     ; dd
BSS_SIZE    equ 2068
