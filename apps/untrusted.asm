[BITS 32]
[ORG 0x003FFFE0]
; ============================================================================
; ENTRY:UNTRUSTED.HXP - Quarantine Test Program
; Placed in ENTRY: (No-Exec Quarantine). Blocked until moved to SHELF:!
; ============================================================================

db "HOME"
dw 1
dw 0
dd 0
dd (code_end - payload_start)
dd (data_end - code_end)
dd 0
dd 0x00000000
dd 2                                ; Priority: NORMAL (2)

payload_start:
_start:
    mov eax, 3                      ; SYS_CLEAR
    int 0x80

    mov eax, 1
    mov ebx, msg_ok
    int 0x80

.wait:
    mov eax, 5                      ; SYS_GET_KEY
    int 0x80
    cmp al, 'q'
    je .exit
    cmp al, 'Q'
    je .exit
    cmp al, 27
    je .exit
    jmp .wait

.exit:
    mov eax, 0
    int 0x80
    jmp .exit

code_end:

msg_ok:
    db "=== QUARANTINE RELEASED! ===", 10
    db "This .HXP program started in ENTRY: (blocked) and was moved to an", 10
    db "executable Room! Running safely in Ring 3 at 0x00400000.", 10
    db "Press [Q] or [Esc] to exit.", 10, 0

data_end:
