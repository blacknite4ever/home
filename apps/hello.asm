[BITS 32]
[ORG 0x003FFFE0]
; ============================================================================
; UTILITY:HELLO.HXP - Home Ring 3 .HXP Demonstration Program
; Header occupies 0x003FFFE0..0x003FFFFF (32 bytes); payload loads at 0x00400000
; RoomPermissions: DRAWER: (bit 3 = 0x08)
; ============================================================================

db "HOME"                           ; Magic ("HOME")
dw 1                                ; Version = 1
dw 0                                ; Flags = 0
dd 0                                ; EntryOffset = 0 (starts at 0x00400000)
dd (code_end - payload_start)       ; CodeSize
dd (data_end - code_end)            ; DataSize
dd 256                              ; BssSize (file read buffer)
dd 0x00000008                       ; RoomPermissions: DRAWER: only (bit 3)
dd 2                                ; Priority: NORMAL (2)

payload_start:
_start:
    ; SYS_CLEAR (3)
    mov eax, 3
    int 0x80

    ; Print greeting banner
    mov eax, 1
    mov ebx, msg_banner
    int 0x80

    ; Read DRAWER:README.TXT via SYS_READ_FILE (7)
    mov eax, 7
    mov ebx, path_readme
    mov ecx, read_buf
    mov edx, 240
    int 0x80

    cmp eax, 0
    jl .read_failed

    ; Null-terminate and print contents
    mov byte [read_buf + eax], 0
    mov eax, 1
    mov ebx, msg_file_hdr
    int 0x80

    mov eax, 1
    mov ebx, read_buf
    int 0x80

    mov eax, 1
    mov ebx, msg_nl
    int 0x80
    jmp .wait_key

.read_failed:
    mov eax, 1
    mov ebx, msg_err
    int 0x80

.wait_key:
    mov eax, 1
    mov ebx, msg_prompt
    int 0x80

.key_loop:
    mov eax, 5                      ; SYS_GET_KEY
    int 0x80
    cmp al, 'q'
    je .done
    cmp al, 'Q'
    je .done
    cmp al, 27                      ; Esc
    je .done
    jmp .key_loop

.done:
    mov eax, 0                      ; SYS_EXIT
    int 0x80
    jmp .done

code_end:

msg_banner:
    db "=== UTILITY:HELLO.HXP (Ring 3 User Space @ 0x00400000) ===", 10
    db "Isolated Page Directory active | RoomPermissions: DRAWER:", 10, 0
path_readme:
    db "DRAWER:README.TXT", 0
msg_file_hdr:
    db "--- Contents of DRAWER:README.TXT ---", 10, 0
msg_nl:
    db 10, 0
msg_err:
    db "[Denied or Missing: DRAWER:README.TXT]", 10, 0
msg_prompt:
    db "Press [Q] or [Esc] to exit cleanly, or [Alt+H] to return to Main>.", 10, 0

data_end:
read_buf equ 0x00400000 + (data_end - payload_start)
