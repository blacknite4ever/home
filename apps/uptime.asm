[BITS 32]
[ORG 0x003FFFE0]
; ============================================================================
; SHELF:UPTIME.HXP - Ring 3 Live Uptime Ticker
; RoomPermissions: None (0x00)
; ============================================================================

db "HOME"
dw 1
dw 0
dd 0
dd (code_end - payload_start)
dd (data_end - code_end)
dd 0
dd 0x00000000
dd 1                                ; Priority: LOW (1)

payload_start:
_start:
    mov eax, 3                      ; SYS_CLEAR
    int 0x80

    mov eax, 1
    mov ebx, msg_hdr
    int 0x80

    mov dword [last_sec], 0xFFFFFFFF

.loop:
    mov eax, 5                      ; SYS_GET_KEY
    int 0x80
    cmp al, 'q'
    je .exit
    cmp al, 'Q'
    je .exit
    cmp al, 27
    je .exit

    mov eax, 4                      ; SYS_GET_TICKS
    int 0x80
    xor edx, edx
    mov ecx, 100
    div ecx                         ; EAX = seconds

    cmp eax, [last_sec]
    je .loop
    mov [last_sec], eax

    push eax
    mov eax, 1
    mov ebx, msg_tick
    int 0x80

    pop ebx
    mov eax, 2                      ; SYS_PRINT_UINT
    int 0x80

    mov eax, 1
    mov ebx, msg_sec
    int 0x80
    jmp .loop

.exit:
    mov eax, 0                      ; SYS_EXIT
    int 0x80
    jmp .exit

code_end:

last_sec dd 0
msg_hdr:
    db "=== SHELF:UPTIME.HXP (Ring 3 Live Monitor @ 0x00400000) ===", 10
    db "Press [Q]/[Esc] to exit, [Alt+H] for Main>, [Alt+T] for Task Manager.", 10, 0
msg_tick:
    db "[RING3 UPTIME] ", 0
msg_sec:
    db " seconds elapsed", 10, 0

data_end:
