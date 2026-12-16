; ============================================================================
; apps/tcptest.asm -> SHELF:TCPTEST.HXP  (Home Milestone 8B, Pass 4)
; Ring 3 TCP verification utility. Exercises INT 0x80 syscalls 25..28:
;   25 SYS_TCP_OPEN  EBX=dst IPv4 (a | b<<8 | c<<16 | d<<24), ECX=port -> handle / -1
;   26 SYS_TCP_SEND  EBX=handle, ECX=buf, EDX=len (<=1024)             -> bytes / -1
;   27 SYS_TCP_RECV  EBX=handle, ECX=buf, EDX=max (<=1500)             -> bytes / 0 / -1 (EOF or error)
;   28 SYS_TCP_CLOSE EBX=handle                                         -> 0 / -1
;
; Usage (from Home shell):   RUN SHELF:TCPTEST.HXP [A.B.C.D [PORT]]
; Default target: 10.0.2.2 port 8080 (QEMU/SLiRP host gateway).
; Sends "GET / HTTP/1.0" and prints the (sanitised) reply until the peer closes.
;
; Assemble: nasm -f bin apps/tcptest.asm -o build/tcptest.hxp
; Freestanding Ring 3: no libc, no BIOS/DOS interrupts.
; ============================================================================

[BITS 32]
[ORG 0x003FFFE0]

SYS_EXIT        equ 0
SYS_PRINT       equ 1
SYS_PRINT_UINT  equ 2
SYS_GET_TICKS   equ 4
SYS_GET_KEY     equ 5
SYS_YIELD       equ 6
SYS_GET_ARGS    equ 12
SYS_TCP_OPEN    equ 25
SYS_TCP_SEND    equ 26
SYS_TCP_RECV    equ 27
SYS_TCP_CLOSE   equ 28

DISPLAY_CAP     equ 900         ; max reply bytes echoed to screen (rest is drained silently)
IDLE_TIMEOUT    equ 300         ; ticks (3 s) with no data -> give up

; --- 32-Byte On-Disk .HXP Header (NOT mapped in Ring 3) ---
hxp_header:
    db "HOME"
    dw 1                        ; Version
    dw 0                        ; Flags (80x25 console)
    dd 0                        ; EntryOffset
    dd (code_end - _start)      ; CodeSize
    dd (data_end - code_end)    ; DataSize
    dd 0                        ; BssSize
    dd 0x00000004               ; RoomPermissions (SHELF: only; no file I/O needed)
    dd 2                        ; Priority = Normal

_start:
    mov dword [dst_ip], 0x0202000A      ; 10.0.2.2
    mov dword [dst_port], 8080

    ; ---- parse optional "A.B.C.D [PORT]" ----
    mov eax, SYS_GET_ARGS
    mov ebx, args_buf
    mov ecx, 63
    int 0x80
    mov byte [args_buf + 63], 0
    call parse_args
    test eax, eax
    jnz .args_ok
    mov eax, SYS_PRINT
    mov ebx, msg_usage
    int 0x80
    mov ebx, 1
    jmp do_exit

.args_ok:
    mov eax, SYS_PRINT
    mov ebx, msg_banner
    int 0x80
    mov eax, SYS_PRINT
    mov ebx, msg_connect
    int 0x80
    call print_target
    mov eax, SYS_PRINT
    mov ebx, msg_nl
    int 0x80

    ; ---- 1. OPEN ----
    mov eax, SYS_TCP_OPEN
    mov ebx, [dst_ip]
    mov ecx, [dst_port]
    int 0x80
    cmp eax, -1
    jne .open_ok
    mov eax, SYS_PRINT
    mov ebx, msg_open_fail
    int 0x80
    mov ebx, 2
    jmp do_exit
.open_ok:
    mov [sock], eax
    mov eax, SYS_PRINT
    mov ebx, msg_open_ok
    int 0x80
    mov eax, SYS_PRINT_UINT
    mov ebx, [sock]
    int 0x80
    mov eax, SYS_PRINT
    mov ebx, msg_nl
    int 0x80

    ; ---- 2. SEND ----
    mov eax, SYS_TCP_SEND
    mov ebx, [sock]
    mov ecx, http_req
    mov edx, (http_req_end - http_req)
    int 0x80
    cmp eax, (http_req_end - http_req)
    je .send_ok
    mov eax, SYS_PRINT
    mov ebx, msg_send_fail
    int 0x80
    mov dword [result], 3
    jmp .close
.send_ok:
    mov eax, SYS_PRINT
    mov ebx, msg_send_ok
    int 0x80

    ; ---- 3. RECV until EOF / idle timeout / key ----
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [last_rx_tick], eax

.recv_loop:
    mov eax, SYS_TCP_RECV
    mov ebx, [sock]
    mov ecx, rx_buf
    mov edx, 512
    int 0x80
    cmp eax, -1
    je .peer_closed
    test eax, eax
    jz .idle

    ; got EAX bytes
    mov [last_n], eax
    add [total_rx], eax
    mov [flag_data], eax
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [last_rx_tick], eax

    cmp dword [printed], DISPLAY_CAP
    jae .recv_loop              ; already echoed enough: keep draining

    ; sanitise rx_buf -> out_buf (drop CR, non-printables become '.')
    mov esi, rx_buf
    mov edi, out_buf
    mov ecx, [last_n]
.san:
    mov al, [esi]
    inc esi
    cmp al, 13
    je .san_next
    cmp al, 10
    je .san_store
    cmp al, 32
    jb .san_dot
    cmp al, 126
    ja .san_dot
.san_store:
    mov [edi], al
    inc edi
    jmp .san_next
.san_dot:
    mov byte [edi], '.'
    inc edi
.san_next:
    dec ecx
    jnz .san
    mov byte [edi], 0
    mov eax, SYS_PRINT
    mov ebx, out_buf
    int 0x80
    mov eax, [last_n]
    add [printed], eax
    jmp .recv_loop

.idle:
    mov eax, SYS_GET_KEY
    int 0x80
    cmp al, 27
    je .user_abort
    cmp al, 'q'
    je .user_abort
    cmp al, 'Q'
    je .user_abort
    mov eax, SYS_GET_TICKS
    int 0x80
    sub eax, [last_rx_tick]
    cmp eax, IDLE_TIMEOUT
    jae .timeout
    mov eax, SYS_YIELD
    int 0x80
    jmp .recv_loop

.peer_closed:
    mov dword [peer_eof], 1
    jmp .report
.timeout:
    mov eax, SYS_PRINT
    mov ebx, msg_timeout
    int 0x80
    jmp .report
.user_abort:
    mov eax, SYS_PRINT
    mov ebx, msg_abort
    int 0x80

.report:
    mov eax, SYS_PRINT
    mov ebx, msg_nl
    int 0x80
    mov eax, SYS_PRINT
    mov ebx, msg_rx_total
    int 0x80
    mov eax, SYS_PRINT_UINT
    mov ebx, [total_rx]
    int 0x80
    mov eax, SYS_PRINT
    mov ebx, msg_bytes
    int 0x80
    cmp dword [peer_eof], 0
    je .no_eof_msg
    mov eax, SYS_PRINT
    mov ebx, msg_eof
    int 0x80
.no_eof_msg:
    mov eax, SYS_PRINT
    mov ebx, msg_nl
    int 0x80
    cmp dword [total_rx], 0
    jne .got_rx
    mov dword [result], 4       ; connected + sent, but no reply bytes
    jmp .close
.got_rx:
    mov dword [result], 0

    ; ---- 4. CLOSE ----
.close:
    mov eax, SYS_TCP_CLOSE
    mov ebx, [sock]
    int 0x80
    test eax, eax
    jz .close_ok
    mov eax, SYS_PRINT
    mov ebx, msg_close_fail
    int 0x80
    cmp dword [result], 0
    jne .verdict
    mov dword [result], 5
    jmp .verdict
.close_ok:
    mov eax, SYS_PRINT
    mov ebx, msg_close_ok
    int 0x80

.verdict:
    cmp dword [result], 0
    jne .fail
    mov eax, SYS_PRINT
    mov ebx, msg_pass
    int 0x80
    xor ebx, ebx
    jmp do_exit
.fail:
    mov eax, SYS_PRINT
    mov ebx, msg_fail
    int 0x80
    mov ebx, [result]

do_exit:
    push ebx
    mov eax, SYS_PRINT
    mov ebx, msg_anykey
    int 0x80
.wait_key:
    mov eax, SYS_GET_KEY
    int 0x80
    test eax, eax
    jnz .exit_now
    mov eax, SYS_YIELD
    int 0x80
    jmp .wait_key
.exit_now:
    pop ebx
    mov eax, SYS_EXIT
    int 0x80
.hang:
    jmp .hang

; ----------------------------------------------------------------------------
; print_target: prints "a.b.c.d:port"
; ----------------------------------------------------------------------------
print_target:
    mov esi, 0
.pt_loop:
    mov ecx, esi
    shl ecx, 3
    mov ebx, [dst_ip]
    shr ebx, cl
    and ebx, 0xFF
    mov eax, SYS_PRINT_UINT
    int 0x80
    inc esi
    cmp esi, 4
    je .pt_port
    mov eax, SYS_PRINT
    mov ebx, msg_dot
    int 0x80
    jmp .pt_loop
.pt_port:
    mov eax, SYS_PRINT
    mov ebx, msg_colon
    int 0x80
    mov eax, SYS_PRINT_UINT
    mov ebx, [dst_port]
    int 0x80
    ret

; ----------------------------------------------------------------------------
; parse_num: ESI -> decimal digits. Returns EAX = value, ECX = digit count
;            (ECX = 0 on "no digits" or overflow). Clobbers EDX. Advances ESI.
; ----------------------------------------------------------------------------
parse_num:
    xor eax, eax
    xor ecx, ecx
.pn_loop:
    movzx edx, byte [esi]
    sub edx, '0'
    cmp edx, 9
    ja .pn_done
    imul eax, eax, 10
    add eax, edx
    cmp eax, 100000
    ja .pn_bad
    inc esi
    inc ecx
    jmp .pn_loop
.pn_bad:
    xor ecx, ecx
.pn_done:
    ret

; ----------------------------------------------------------------------------
; parse_args: args_buf = "" (keep defaults) | "A.B.C.D" | "A.B.C.D PORT"
; Returns EAX = 1 ok, 0 malformed.
; ----------------------------------------------------------------------------
parse_args:
    mov esi, args_buf
.skip1:
    cmp byte [esi], ' '
    jne .chk_empty
    inc esi
    jmp .skip1
.chk_empty:
    cmp byte [esi], 0
    je .pa_ok
    xor edi, edi                ; accumulated IP
    xor ebx, ebx                ; octet index
.pa_oct:
    call parse_num
    test ecx, ecx
    jz .pa_bad
    cmp eax, 255
    ja .pa_bad
    mov cl, bl
    shl cl, 3
    shl eax, cl
    or edi, eax
    inc ebx
    cmp ebx, 4
    je .pa_ip_done
    cmp byte [esi], '.'
    jne .pa_bad
    inc esi
    jmp .pa_oct
.pa_ip_done:
    mov [dst_ip], edi
.skip2:
    cmp byte [esi], ' '
    jne .chk_port
    inc esi
    jmp .skip2
.chk_port:
    cmp byte [esi], 0
    je .pa_ok
    call parse_num
    test ecx, ecx
    jz .pa_bad
    test eax, eax
    jz .pa_bad
    cmp eax, 65535
    ja .pa_bad
    mov [dst_port], eax
.skip3:
    cmp byte [esi], ' '
    jne .chk_end
    inc esi
    jmp .skip3
.chk_end:
    cmp byte [esi], 0
    jne .pa_bad
.pa_ok:
    mov eax, 1
    ret
.pa_bad:
    xor eax, eax
    ret

code_end:

; ============================================================================
; Initialized data / zeroed scratch (kept in the on-disk image; BssSize = 0)
; ============================================================================
msg_banner    db "=== Home TCPTEST (Ring 3, INT 0x80 syscalls 25..28) ===", 10, 0
msg_usage     db "Usage: RUN SHELF:TCPTEST.HXP [A.B.C.D [PORT]]   (default 10.0.2.2 8080)", 10, 0
msg_connect   db "Connecting to ", 0
msg_open_ok   db "[1/4] TCP_OPEN ok, handle=", 0
msg_open_fail db "[1/4] TCP_OPEN FAILED (no NIC, ARP/SYN timeout, or port closed).", 10
              db "      Tip: start a host listener, e.g. 'python3 -m http.server 8080'.", 10, 0
msg_send_ok   db "[2/4] TCP_SEND ok. Reply:", 10, 0
msg_send_fail db "[2/4] TCP_SEND FAILED.", 10, 0
msg_timeout   db 10, "[3/4] TCP_RECV idle timeout.", 10, 0
msg_abort     db 10, "[3/4] Aborted by key.", 10, 0
msg_rx_total  db "[3/4] TCP_RECV total: ", 0
msg_bytes     db " bytes", 0
msg_eof       db " (peer closed: EOF)", 0
msg_close_ok  db "[4/4] TCP_CLOSE ok.", 10, 0
msg_close_fail db "[4/4] TCP_CLOSE FAILED.", 10, 0
msg_pass      db "TCPTEST: PASS", 10, 0
msg_fail      db "TCPTEST: FAIL", 10, 0
msg_dot       db ".", 0
msg_colon     db ":", 0
msg_nl        db 10, 0
msg_anykey    db 10, "Press any key to exit...", 10, 0

http_req      db "GET / HTTP/1.0", 13, 10, 13, 10
http_req_end:

dst_ip        dd 0
dst_port      dd 0
sock          dd 0
result        dd 0
total_rx      dd 0
printed       dd 0
last_n        dd 0
flag_data     dd 0
peer_eof      dd 0
last_rx_tick  dd 0
args_buf      times 64 db 0
rx_buf        times 512 db 0
out_buf       times 520 db 0
data_end:
