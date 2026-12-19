; ============================================================================
; Home Graphics & Scancode ABI Test (UTILITY:GFXTEST.HXP)
; Freestanding 32-bit NASM (Zero libc/libfb, Pure INT 0x80 ABI)
; Stage 1: Mode 13h (320x200x8) custom palette + animated gradient + sprite
; Stage 2: VBE 640x480x32 TrueColor gradient + sprite
; Controls: Arrows or WASD (raw key-down/key-up), SPACE = next mode, ESC = exit
; ============================================================================

[BITS 32]
[ORG 0x003FFFE0]                    ; USER_LOAD_BASE (0x00400000) - 32 B header

SYS_EXIT            equ 0
SYS_PRINT           equ 1
SYS_GET_TICKS       equ 4
SYS_YIELD           equ 6
SYS_GFX_SET_MODE    equ 44
SYS_GFX_BLIT        equ 45
SYS_GFX_PALETTE     equ 46
SYS_GET_SCANCODE    equ 47

; --- 32-byte HOME .HXP Header ---
hdr_start:
    db "HOME"
    dw 1                            ; Version = 1
    dw 0                            ; Flags = 0
    dd hxp_entry - code_start       ; EntryOffset
    dd code_end - code_start        ; CodeSize
    dd data_end - data_start        ; DataSize
    dd BSS_SIZE                     ; BssSize (~1.23 MB for 640x480x32 buffer)
    dd 0x000000FF                   ; RoomPermissions
    dd 2                            ; Priority = PRI_NORMAL

code_start:
hxp_entry:
    cld
    mov dword [g_phase], 0
    mov dword [g_key_u], 0
    mov dword [g_key_d], 0
    mov dword [g_key_l], 0
    mov dword [g_key_r], 0

    ; ------------------------------------------------------------------------
    ; Stage 1: Mode 13h (320x200x8)
    ; ------------------------------------------------------------------------
    mov ebx, 1
    mov eax, SYS_GFX_SET_MODE
    int 0x80
    test eax, eax
    jnz .fail_m13

    ; Build smooth 256-color RGB palette (0..254 rainbow/blue-cyan-gold, 255=white)
    mov edi, pal_buf
    xor ecx, ecx
.pal_loop:
    mov eax, ecx
    and eax, 0xFF
    mov [edi + 0], al               ; R
    mov edx, eax
    add edx, 85
    and edx, 0xFF
    mov [edi + 1], dl               ; G
    mov edx, eax
    add edx, 170
    and edx, 0xFF
    mov [edi + 2], dl               ; B
    add edi, 3
    inc ecx
    cmp ecx, 255
    jl .pal_loop
    mov byte [edi + 0], 255         ; Index 255 = pure white
    mov byte [edi + 1], 255
    mov byte [edi + 2], 255

    mov ebx, 0
    mov ecx, 256
    mov edx, pal_buf
    mov eax, SYS_GFX_PALETTE
    int 0x80

    mov dword [g_px], 152
    mov dword [g_py], 92

.m13_loop:
    call poll_scancodes
    cmp eax, 1                      ; ESC
    je .done_ok
    cmp eax, 2                      ; SPACE -> Stage 2
    je .start_640

    ; Apply held-key movement (clamped to 320x200 with 16x16 sprite)
    cmp dword [g_key_l], 0
    je .m13_no_l
    sub dword [g_px], 3
    jns .m13_no_l
    mov dword [g_px], 0
.m13_no_l:
    cmp dword [g_key_r], 0
    je .m13_no_r
    add dword [g_px], 3
    cmp dword [g_px], 304
    jle .m13_no_r
    mov dword [g_px], 304
.m13_no_r:
    cmp dword [g_key_u], 0
    je .m13_no_u
    sub dword [g_py], 3
    jns .m13_no_u
    mov dword [g_py], 0
.m13_no_u:
    cmp dword [g_key_d], 0
    je .m13_no_d
    add dword [g_py], 3
    cmp dword [g_py], 184
    jle .m13_no_d
    mov dword [g_py], 184
.m13_no_d:

    ; Render 320x200x8 animated plasma gradient
    mov edi, fb_buf
    xor edx, edx                    ; y = 0..199
.m13_row:
    xor ecx, ecx                    ; x = 0..319
.m13_col:
    mov eax, ecx
    add eax, edx
    add eax, [g_phase]
    and eax, 0xFE                   ; keep 0..254 so 255 stays sprite white
    mov [edi], al
    inc edi
    inc ecx
    cmp ecx, 320
    jl .m13_col
    inc edx
    cmp edx, 200
    jl .m13_row

    ; Draw 16x16 white sprite at (g_px, g_py)
    mov edx, 0
.m13_sp_y:
    mov eax, [g_py]
    add eax, edx
    imul eax, 320
    add eax, [g_px]
    lea edi, [fb_buf + eax]
    mov al, 255
    mov ecx, 16
    rep stosb
    inc edx
    cmp edx, 16
    jl .m13_sp_y

    ; Blit with vsync (ECX = 1)
    mov ebx, fb_buf
    mov ecx, 1
    mov eax, SYS_GFX_BLIT
    int 0x80

    inc dword [g_phase]
    mov eax, SYS_YIELD
    int 0x80
    jmp .m13_loop

    ; ------------------------------------------------------------------------
    ; Stage 2: VBE 640x480x32 TrueColor
    ; ------------------------------------------------------------------------
.start_640:
    mov dword [g_key_u], 0
    mov dword [g_key_d], 0
    mov dword [g_key_l], 0
    mov dword [g_key_r], 0

    mov ebx, 2
    mov eax, SYS_GFX_SET_MODE
    int 0x80
    test eax, eax
    jnz .fail_640

    mov dword [g_px], 304
    mov dword [g_py], 224

.m640_loop:
    call poll_scancodes
    cmp eax, 1                      ; ESC
    je .done_ok
    cmp eax, 2                      ; SPACE -> exit cleanly
    je .done_ok

    cmp dword [g_key_l], 0
    je .m640_no_l
    sub dword [g_px], 6
    jns .m640_no_l
    mov dword [g_px], 0
.m640_no_l:
    cmp dword [g_key_r], 0
    je .m640_no_r
    add dword [g_px], 6
    cmp dword [g_px], 608
    jle .m640_no_r
    mov dword [g_px], 608
.m640_no_r:
    cmp dword [g_key_u], 0
    je .m640_no_u
    sub dword [g_py], 6
    jns .m640_no_u
    mov dword [g_py], 0
.m640_no_u:
    cmp dword [g_key_d], 0
    je .m640_no_d
    add dword [g_py], 6
    cmp dword [g_py], 448
    jle .m640_no_d
    mov dword [g_py], 448
.m640_no_d:

    ; Render 640x480x32 smooth TrueColor gradient (0x00RRGGBB)
    mov edi, fb_buf
    xor edx, edx                    ; y = 0..479
.m640_row:
    mov ebx, edx
    shr ebx, 1                      ; G = y / 2 (0..239)
    shl ebx, 8
    mov esi, [g_phase]
    shl esi, 2
    and esi, 0xFF                   ; B = animated phase
    or  ebx, esi                    ; EBX = 0x0000GGBB
    xor ecx, ecx                    ; x = 0..639
.m640_col:
    mov eax, ecx
    imul eax, 255
    shr eax, 9                      ; R ~= x * 255 / 512
    and eax, 0xFF
    shl eax, 16
    or  eax, ebx
    mov [edi], eax
    add edi, 4
    inc ecx
    cmp ecx, 640
    jl .m640_col
    inc edx
    cmp edx, 480
    jl .m640_row

    ; Draw 32x32 bright gold sprite at (g_px, g_py)
    mov edx, 0
.m640_sp_y:
    mov eax, [g_py]
    add eax, edx
    imul eax, 640
    add eax, [g_px]
    lea edi, [fb_buf + eax * 4]
    mov eax, 0x00FFFF40
    mov ecx, 32
    rep stosd
    inc edx
    cmp edx, 32
    jl .m640_sp_y

    mov ebx, fb_buf
    mov ecx, 1
    mov eax, SYS_GFX_BLIT
    int 0x80

    inc dword [g_phase]
    mov eax, SYS_YIELD
    int 0x80
    jmp .m640_loop

.done_ok:
    mov ebx, 0
    mov eax, SYS_GFX_SET_MODE
    int 0x80
    mov ebx, msg_ok
    mov eax, SYS_PRINT
    int 0x80
    xor ebx, ebx
    mov eax, SYS_EXIT
    int 0x80

.fail_m13:
    mov ebx, msg_fail13
    mov eax, SYS_PRINT
    int 0x80
    mov ebx, 1
    mov eax, SYS_EXIT
    int 0x80

.fail_640:
    mov ebx, 0
    mov eax, SYS_GFX_SET_MODE
    int 0x80
    mov ebx, msg_fail640
    mov eax, SYS_PRINT
    int 0x80
    mov ebx, 1
    mov eax, SYS_EXIT
    int 0x80

; ============================================================================
; poll_scancodes: drains SYS_GET_SCANCODE queue, updates g_key_u/d/l/r
; Returns: EAX = 0 (continue), 1 (ESC pressed), 2 (SPACE pressed)
; ============================================================================
poll_scancodes:
    xor ebx, ebx                    ; return code
.ps_loop:
    mov eax, SYS_GET_SCANCODE
    int 0x80
    test eax, eax
    jz .ps_done

    mov edx, eax
    and edx, 0x80                   ; 0 = down, 0x80 = up
    mov ecx, eax
    and ecx, 0x17F                  ; scancode + bit 8 (extended)

    ; Determine state = 1 (down) or 0 (up)
    xor esi, esi
    test edx, edx
    jnz .is_up
    mov esi, 1
.is_up:
    ; ESC (0x01) down -> exit
    cmp ecx, 0x01
    jne .chk_space
    test esi, esi
    jz .ps_loop
    mov ebx, 1
    jmp .ps_loop
.chk_space:
    ; SPACE (0x39) down -> next stage
    cmp ecx, 0x39
    jne .chk_up
    test esi, esi
    jz .ps_loop
    cmp ebx, 1
    je .ps_loop
    mov ebx, 2
    jmp .ps_loop
.chk_up:
    cmp ecx, 0x11                   ; W
    je .set_up
    cmp ecx, 0x148                  ; Up Arrow (E0 48)
    jne .chk_down
.set_up:
    mov [g_key_u], esi
    jmp .ps_loop
.chk_down:
    cmp ecx, 0x1F                   ; S
    je .set_down
    cmp ecx, 0x150                  ; Down Arrow (E0 50)
    jne .chk_left
.set_down:
    mov [g_key_d], esi
    jmp .ps_loop
.chk_left:
    cmp ecx, 0x1E                   ; A
    je .set_left
    cmp ecx, 0x14B                  ; Left Arrow (E0 4B)
    jne .chk_right
.set_left:
    mov [g_key_l], esi
    jmp .ps_loop
.chk_right:
    cmp ecx, 0x20                   ; D
    je .set_right
    cmp ecx, 0x14D                  ; Right Arrow (E0 4D)
    jne .ps_loop
.set_right:
    mov [g_key_r], esi
    jmp .ps_loop

.ps_done:
    mov eax, ebx
    ret

align 4
code_end:

data_start:
msg_ok:      db "GFXTEST: Mode 13h + VBE 640x480x32 + Raw Scancodes OK.", 10, 0
msg_fail13:  db "GFXTEST: Mode 13h failed.", 10, 0
msg_fail640: db "GFXTEST: VBE 640x480x32 not available on this video BIOS.", 10, 0
align 4
data_end:

; Uninitialized BSS (zero-filled by kernel page allocator)
g_phase     equ data_end + 0        ; dd
g_px        equ data_end + 4        ; dd
g_py        equ data_end + 8        ; dd
g_key_u     equ data_end + 12       ; dd
g_key_d     equ data_end + 16       ; dd
g_key_l     equ data_end + 20       ; dd
g_key_r     equ data_end + 24       ; dd
pal_buf     equ data_end + 28       ; 768 B
fb_buf      equ data_end + 800      ; 1,228,800 B (640 * 480 * 4)
BSS_SIZE    equ 1229600
