; ============================================================================
; Home Loadable Ring 0 Serial Mouse Driver (DRAWER:SERMOUSE.DRV)
; Slot: 0xD0030000 | ABI: HDRV v1 | Microsoft 2-btn ('M') + Logitech 3-btn ('M3')
; Probes COM1 (0x3F8, IRQ4), then COM2 (0x2F8, IRQ3) at 1200 baud, 7N1.
; ============================================================================

[BITS 32]
[ORG 0xD002FFE0]                    ; 0xD0030000 - 32-byte HDRV v1 header

COM1_BASE       equ 0x3F8
COM1_IRQ        equ 4
COM2_BASE       equ 0x2F8
COM2_IRQ        equ 3

API_REG_IRQ     equ 0x1C            ; +28: RegisterIrq(irq, fn)
API_INJ_MOUSE   equ 0x20            ; +32: InjectMouse(dx, dy, buttons)

PIT_CMD         equ 0x43
PIT_CH0         equ 0x40
; Mode 3 (0x36) at 100 Hz (divisor 11931) decrements by 2 per 1.193182 MHz clock
PIT_RELOAD      equ 11931
PIT_PER_MS      equ 2386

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
    dd 0xD0030000                   ; LoadBase

code_start:

; ============================================================================
; int cdecl drv_init(DrvKernelApi *api)
; Returns 1 if a serial mouse was detected and registered, 0 otherwise.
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

    ; Probe COM1 (0x3F8, IRQ4)
    mov edx, COM1_BASE
    mov ecx, COM1_IRQ
    call probe_serial_mouse
    test eax, eax
    jnz .ok

    ; Probe COM2 (0x2F8, IRQ3)
    mov edx, COM2_BASE
    mov ecx, COM2_IRQ
    call probe_serial_mouse
    test eax, eax
    jnz .ok

.fail:
    xor eax, eax
    jmp .done

.ok:
    mov eax, 1

.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int probe_serial_mouse(edx = com_base, ecx = irq_num)
; ============================================================================
probe_serial_mouse:
    push ebx
    push edi
    mov ebx, edx                    ; ebx = com_base (upper 16 bits zero)
    mov edi, ecx                    ; edi = irq_num

    ; Floating-bus check
    lea edx, [ebx + 5]              ; LSR
    in al, dx
    cmp al, 0xFF
    je .no_mouse

    ; Save IER, LCR, MCR for clean restore on failure
    lea edx, [ebx + 1]
    in al, dx
    mov [g_save_ier], al
    lea edx, [ebx + 3]
    in al, dx
    mov [g_save_lcr], al
    lea edx, [ebx + 4]
    in al, dx
    mov [g_save_mcr], al

    ; Ensure DLAB=0, disable interrupts, confirm IER accepts writes
    lea edx, [ebx + 3]
    and al, 0x7F
    mov al, [g_save_lcr]
    and al, 0x7F
    out dx, al
    lea edx, [ebx + 1]
    xor al, al
    out dx, al
    in al, dx
    test al, al
    jnz .restore_fail

    ; Configure 1200 baud (divisor 96 = 0x0060), 7N1, FIFO disabled
    lea edx, [ebx + 3]
    mov al, 0x80                    ; DLAB = 1
    out dx, al
    mov edx, ebx                    ; DLL = 0x60
    mov al, 0x60
    out dx, al
    lea edx, [ebx + 1]              ; DLM = 0x00
    xor al, al
    out dx, al
    lea edx, [ebx + 3]              ; DLAB = 0, 7N1 (0x02)
    mov al, 0x02
    out dx, al
    lea edx, [ebx + 2]              ; FCR = 0x00 (byte-by-byte IRQ; 8250-safe)
    xor al, al
    out dx, al

    ; Power-cycle mouse: drop DTR & RTS for ~25 ms
    lea edx, [ebx + 4]
    xor al, al
    out dx, al
    mov eax, 25
    call delay_ms

    call flush_rx

    ; Raise DTR & RTS (keep OUT2=0 during polled identification)
    lea edx, [ebx + 4]
    mov al, 0x03
    out dx, al

    ; Wait up to ~200 ms for Microsoft mouse 'M' (0x4D)
    mov eax, 200
    call read_byte_timeout
    cmp eax, 'M'
    jne .restore_fail

    ; Detected Microsoft-compatible mouse; check ~60 ms for Logitech '3'
    mov [g_com_base], bx
    mov byte [g_is_logitech], 0
    mov byte [g_cycle], 0
    mov byte [g_mid_btn], 0
    mov byte [g_last_lr], 0

    mov eax, 60
    call read_byte_timeout
    cmp eax, '3'
    jne .no_logitech
    mov byte [g_is_logitech], 1
.no_logitech:

    ; Clear pending status before hooking IRQ
    call flush_rx
    lea edx, [ebx + 2]
    in al, dx                       ; IIR
    lea edx, [ebx + 6]
    in al, dx                       ; MSR

    ; api->RegisterIrq(irq_num, sermouse_irq)
    push dword sermouse_irq
    push edi
    mov eax, [g_api_ptr]
    call [eax + API_REG_IRQ]
    add esp, 8
    test eax, eax
    jz .restore_fail

    ; Enable DTR + RTS + OUT2 and RX Data Available IRQ
    lea edx, [ebx + 4]
    mov al, 0x0B
    out dx, al
    lea edx, [ebx + 1]
    mov al, 0x01
    out dx, al

    mov eax, 1
    pop edi
    pop ebx
    ret

.restore_fail:
    ; DLAB is 0 here, so restore IER before LCR
    lea edx, [ebx + 1]
    mov al, [g_save_ier]
    out dx, al
    lea edx, [ebx + 4]
    mov al, [g_save_mcr]
    out dx, al
    lea edx, [ebx + 3]
    mov al, [g_save_lcr]
    out dx, al
.no_mouse:
    xor eax, eax
    pop edi
    pop ebx
    ret

; ============================================================================
; void cdecl sermouse_irq(uint32_t irq)
; ============================================================================
sermouse_irq:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    movzx ebx, word [g_com_base]
    test ebx, ebx
    jz .irq_done

.drain_loop:
    lea edx, [ebx + 5]              ; LSR
    in al, dx
    test al, 0x01                   ; Data Ready?
    jz .irq_done

    mov edx, ebx                    ; RBR
    in al, dx
    and al, 0x7F                    ; 7N1 strip bit 7

    ; Sync bit 6 (0x40) always starts byte 0
    test al, 0x40
    jz .not_byte0
    mov [g_pkt0], al
    mov byte [g_cycle], 1
    jmp .drain_loop

.not_byte0:
    movzx ecx, byte [g_cycle]
    cmp ecx, 1
    je .got_byte1
    cmp ecx, 2
    je .got_byte2
    cmp ecx, 3
    je .got_byte3
    jmp .drain_loop

.got_byte1:
    mov [g_pkt1], al
    mov byte [g_cycle], 2
    jmp .drain_loop

.got_byte2:
    mov [g_pkt2], al
    cmp byte [g_is_logitech], 0
    je .cycle_zero
    mov byte [g_cycle], 3
    jmp .emit_pkt
.cycle_zero:
    mov byte [g_cycle], 0

.emit_pkt:
    ; Signed 8-bit dx (+right): ((pkt0 & 0x03) << 6) | (pkt1 & 0x3F)
    movzx eax, byte [g_pkt0]
    mov ecx, eax
    shl eax, 6
    and eax, 0xC0
    movzx edx, byte [g_pkt1]
    and edx, 0x3F
    or eax, edx
    movsx esi, al

    ; Signed 8-bit dy (+down): ((pkt0 & 0x0C) << 4) | (pkt2 & 0x3F)
    mov eax, ecx
    shl eax, 4
    and eax, 0xC0
    movzx edx, byte [g_pkt2]
    and edx, 0x3F
    or eax, edx
    movsx edi, al

    ; Buttons: bit0=Left (pkt0 bit5), bit1=Right (pkt0 bit4), bit2=Middle
    xor eax, eax
    test cl, 0x20
    jz .no_l
    or eax, 0x01
.no_l:
    test cl, 0x10
    jz .no_r
    or eax, 0x02
.no_r:
    mov [g_last_lr], al
    or al, [g_mid_btn]

    push eax
    push edi
    push esi
    mov eax, [g_api_ptr]
    call [eax + API_INJ_MOUSE]
    add esp, 12
    jmp .drain_loop

.got_byte3:
    ; Optional Logitech 'M3' 4th byte: bit 5 = middle button
    mov byte [g_cycle], 0
    xor ecx, ecx
    test al, 0x20
    jz .mid_up
    mov cl, 0x04
.mid_up:
    mov [g_mid_btn], cl
    movzx eax, byte [g_last_lr]
    or eax, ecx

    push eax
    push dword 0
    push dword 0
    mov eax, [g_api_ptr]
    call [eax + API_INJ_MOUSE]
    add esp, 12
    jmp .drain_loop

.irq_done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; Polled UART & PIT Channel 0 Timing Helpers (IF=0 safe during init)
; ============================================================================
flush_rx:
    mov ecx, 32
.fl_loop:
    lea edx, [ebx + 5]
    in al, dx
    test al, 0x01
    jz .fl_done
    mov edx, ebx
    in al, dx
    dec ecx
    jnz .fl_loop
.fl_done:
    ret

pit_read_ch0:
    xor al, al
    out PIT_CMD, al
    in al, PIT_CH0
    mov ah, al
    in al, PIT_CH0
    xchg al, ah
    ret

delay_ms:
    push esi
    push edi
    mov ecx, PIT_PER_MS
    mul ecx
    mov esi, eax
    mov edi, 4000000

    call pit_read_ch0
    movzx ecx, ax

.d_loop:
    test esi, esi
    jle .d_done
    dec edi
    jz .d_done

    call pit_read_ch0
    movzx eax, ax
    cmp eax, ecx
    jbe .d_nowrap
    mov edx, ecx
    add edx, PIT_RELOAD
    sub edx, eax
    jmp .d_apply
.d_nowrap:
    mov edx, ecx
    sub edx, eax
.d_apply:
    mov ecx, eax
    cmp edx, PIT_RELOAD
    jbe .d_ok
    mov edx, 1
.d_ok:
    sub esi, edx
    jmp .d_loop

.d_done:
    pop edi
    pop esi
    ret

read_byte_timeout:
    push esi
    push edi
    mov ecx, PIT_PER_MS
    mul ecx
    mov esi, eax
    mov edi, 4000000

    call pit_read_ch0
    movzx ecx, ax

.r_loop:
    lea edx, [ebx + 5]
    in al, dx
    test al, 0x01
    jz .r_wait
    mov edx, ebx
    in al, dx
    and eax, 0x7F
    jmp .r_done

.r_wait:
    test esi, esi
    jle .r_timeout
    dec edi
    jz .r_timeout

    call pit_read_ch0
    movzx eax, ax
    cmp eax, ecx
    jbe .r_nowrap
    mov edx, ecx
    add edx, PIT_RELOAD
    sub edx, eax
    jmp .r_apply
.r_nowrap:
    mov edx, ecx
    sub edx, eax
.r_apply:
    mov ecx, eax
    cmp edx, PIT_RELOAD
    jbe .r_ok
    mov edx, 1
.r_ok:
    sub esi, edx
    jmp .r_loop

.r_timeout:
    mov eax, -1
.r_done:
    pop edi
    pop esi
    ret

align 4
code_end:

data_start:
data_end:

; Uninitialized BSS (zero-filled by kernel Pmm_AllocLowFrame)
g_api_ptr       equ data_end + 0    ; dd
g_com_base      equ data_end + 4    ; dw
g_save_ier      equ data_end + 6    ; db
g_save_lcr      equ data_end + 7    ; db
g_save_mcr      equ data_end + 8    ; db
g_is_logitech   equ data_end + 9    ; db
g_cycle         equ data_end + 10   ; db
g_pkt0          equ data_end + 11   ; db
g_pkt1          equ data_end + 12   ; db
g_pkt2          equ data_end + 13   ; db
g_mid_btn       equ data_end + 14   ; db
g_last_lr       equ data_end + 15   ; db
BSS_SIZE        equ 16
