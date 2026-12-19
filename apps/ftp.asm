; ============================================================================
; apps/ftp.asm -> UTILITY:FTP.HXP  (Home Milestone 9, Pass 2)
; Ring 3 Passive-Mode FTP Client (INT 0x80 syscalls 8, 25..29)
; Routes all downloaded files strictly into ENTRY: quarantine.
;
; Usage: FTP <host|a.b.c.d> [port]   (default port 21)
; Assemble: nasm -f bin apps/ftp.asm -o build/ftp.hxp
; Freestanding Ring 3: zero libc, zero BIOS/DOS interrupts.
; ============================================================================

[BITS 32]
[ORG 0x003FFFE0]

SYS_EXIT        equ 0
SYS_PRINT       equ 1
SYS_PRINT_UINT  equ 2
SYS_GET_TICKS   equ 4
SYS_GET_KEY     equ 5
SYS_YIELD       equ 6
SYS_READ_FILE   equ 7
SYS_WRITE_FILE  equ 8
SYS_GET_ARGS    equ 12
SYS_TCP_OPEN    equ 25
SYS_TCP_SEND    equ 26
SYS_TCP_RECV    equ 27
SYS_TCP_CLOSE   equ 28
SYS_DNS_RESOLVE equ 29
SYS_FILE_OPEN   equ 34
SYS_FILE_READ   equ 35
SYS_FILE_WRITE  equ 36
SYS_FILE_CLOSE  equ 38

STREAM_CHUNK    equ 1024        ; Ring 3 streaming chunk (no 16 KB staging cap)
CTRL_TIMEOUT    equ 500         ; 5.0s @ 100 Hz
DATA_TIMEOUT    equ 300         ; 3.0s @ 100 Hz

; --- 32-Byte On-Disk .HXP Header (NOT mapped in Ring 3) ---
hxp_header:
    db "HOME"
    dw 1                        ; Version
    dw 0                        ; Flags (80x25 console)
    dd 0                        ; EntryOffset (_start at 0x00400000)
    dd (code_end - _start)      ; CodeSize
    dd (data_end - code_end)    ; DataSize
    dd (bss_end - data_end)     ; BssSize (zeroed by kernel loader)
    dd 0x000000FF               ; RoomPermissions: Read Rooms for PUT; GET hardcoded to ENTRY:
    dd 2                        ; Priority = Normal

_start:
    mov dword [dst_port], 21
    mov dword [ctrl_sock], -1
    mov dword [data_sock], -1

    mov eax, SYS_GET_ARGS
    mov ebx, args_buf
    mov ecx, 63
    int 0x80
    mov byte [args_buf + 63], 0

    call parse_args
    test eax, eax
    jnz .args_ok

    mov ebx, msg_usage
    call print_str
    mov ebx, 1
    jmp do_exit

.args_ok:
    mov ebx, msg_banner
    call print_str

    ; 1. Resolve hostname or IPv4 literal
    mov ebx, msg_resolving
    call print_str
    mov ebx, host_buf
    call print_str
    mov ebx, msg_dots
    call print_str

    mov eax, SYS_DNS_RESOLVE
    mov ebx, host_buf
    int 0x80
    test eax, eax
    jnz .dns_ok

    mov ebx, msg_dns_fail
    call print_str
    mov ebx, 2
    jmp do_exit

.dns_ok:
    mov [dst_ip], eax

    ; 2. Open TCP control connection
    mov ebx, msg_connect
    call print_str
    mov eax, [dst_ip]
    mov edx, [dst_port]
    call print_ip_port
    mov ebx, msg_nl
    call print_str

    mov eax, SYS_TCP_OPEN
    mov ebx, [dst_ip]
    mov ecx, [dst_port]
    int 0x80
    cmp eax, -1
    jne .open_ok

    mov ebx, msg_open_fail
    call print_str
    mov ebx, 3
    jmp do_exit

.open_ok:
    mov [ctrl_sock], eax

    ; 3. Read initial 220 server greeting
    call ftp_read_reply
    cmp eax, 220
    je .do_login
    cmp eax, 120
    jne .login_abort
    call ftp_read_reply
    cmp eax, 220
    jne .login_abort

.do_login:
    ; Prompt for username (default: anonymous)
    mov ebx, msg_user_prompt
    mov edi, user_buf
    mov ecx, 60
    call read_line
    cmp eax, -1
    je .cmd_quit
    cmp byte [user_buf], 0
    jne .send_user
    mov esi, def_user
    mov edi, user_buf
    call strcpy_z

.send_user:
    mov esi, cmd_user_pfx
    mov edx, user_buf
    call ftp_send_cmd_arg
    test eax, eax
    jz .conn_lost
    call ftp_read_reply
    cmp eax, 230
    je .login_ok
    cmp eax, 331
    jne .login_abort

    ; Prompt for password (default: home@)
    mov ebx, msg_pass_prompt
    mov edi, pass_buf
    mov ecx, 60
    call read_line
    cmp eax, -1
    je .cmd_quit
    cmp byte [pass_buf], 0
    jne .send_pass
    mov esi, def_pass
    mov edi, pass_buf
    call strcpy_z

.send_pass:
    mov esi, cmd_pass_pfx
    mov edx, pass_buf
    call ftp_send_cmd_arg
    test eax, eax
    jz .conn_lost
    call ftp_read_reply
    cmp eax, 230
    jne .login_abort

.login_ok:
    ; Switch to binary (Image) mode so text and .HXP binaries transfer byte-exact
    mov esi, cmd_type_i
    call ftp_send_raw
    call ftp_read_reply

    mov ebx, msg_ready
    call print_str

    ; 4. Interactive FTP command loop
.cmd_loop:
    mov ebx, msg_prompt
    mov edi, cmd_buf
    mov ecx, 120
    call read_line
    cmp eax, -1
    je .cmd_quit

    ; Skip leading spaces
    mov esi, cmd_buf
.trim_cmd:
    cmp byte [esi], ' '
    jne .dispatch
    inc esi
    jmp .trim_cmd

.dispatch:
    cmp byte [esi], 0
    je .cmd_loop

    ; quit / bye / exit
    mov edi, kw_quit
    call match_word
    test eax, eax
    jnz .cmd_quit
    mov edi, kw_bye
    call match_word
    test eax, eax
    jnz .cmd_quit
    mov edi, kw_exit
    call match_word
    test eax, eax
    jnz .cmd_quit

    ; help / ?
    mov edi, kw_help
    call match_word
    test eax, eax
    jnz .cmd_help
    cmp byte [esi], '?'
    jne .chk_pwd
    cmp byte [esi + 1], 0
    je .cmd_help

.chk_pwd:
    mov edi, kw_pwd
    call match_word
    test eax, eax
    jnz .cmd_pwd

    mov edi, kw_ls
    call match_word
    test eax, eax
    jnz .cmd_ls
    mov edi, kw_dir
    call match_word
    test eax, eax
    jnz .cmd_ls

    mov edi, kw_cd
    call match_word
    test eax, eax
    jnz .cmd_cd

    mov edi, kw_get
    call match_word
    test eax, eax
    jnz .cmd_get

    mov edi, kw_put
    call match_word
    test eax, eax
    jnz .cmd_put

    mov ebx, msg_unknown
    call print_str
    jmp .cmd_loop

.cmd_help:
    mov ebx, msg_help
    call print_str
    jmp .cmd_loop

.cmd_pwd:
    mov esi, cmd_pwd_raw
    call ftp_send_raw
    test eax, eax
    jz .conn_lost
    call ftp_read_reply
    cmp eax, -1
    je .conn_lost
    jmp .cmd_loop

.cmd_cd:
    ; EAX points past keyword from match_word -> skip spaces
    mov esi, eax
    call skip_spaces
    cmp byte [esi], 0
    jne .cd_has_arg
    mov ebx, msg_cd_usage
    call print_str
    jmp .cmd_loop
.cd_has_arg:
    mov edx, esi
    mov esi, cmd_cwd_pfx
    call ftp_send_cmd_arg
    test eax, eax
    jz .conn_lost
    call ftp_read_reply
    cmp eax, -1
    je .conn_lost
    jmp .cmd_loop

.cmd_ls:
    call do_list
    cmp eax, -1
    je .conn_lost
    jmp .cmd_loop

.cmd_get:
    mov esi, eax
    call skip_spaces
    cmp byte [esi], 0
    jne .get_has_arg
    mov ebx, msg_get_usage
    call print_str
    jmp .cmd_loop
.get_has_arg:
    call do_get
    cmp eax, -1
    je .conn_lost
    jmp .cmd_loop

.cmd_put:
    mov esi, eax
    call skip_spaces
    cmp byte [esi], 0
    jne .put_has_arg
    mov ebx, msg_put_usage
    call print_str
    jmp .cmd_loop
.put_has_arg:
    call do_put
    cmp eax, -1
    je .conn_lost
    jmp .cmd_loop

.login_abort:
    mov ebx, msg_login_fail
    call print_str
    jmp .close_and_exit

.conn_lost:
    mov ebx, msg_conn_lost
    call print_str
    jmp .close_and_exit

.cmd_quit:
    cmp dword [ctrl_sock], -1
    je .close_and_exit
    mov esi, cmd_quit_raw
    call ftp_send_raw
    call ftp_read_reply

.close_and_exit:
    cmp dword [data_sock], -1
    je .no_dclose
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1
.no_dclose:
    cmp dword [ctrl_sock], -1
    je .no_cclose
    mov eax, SYS_TCP_CLOSE
    mov ebx, [ctrl_sock]
    int 0x80
    mov dword [ctrl_sock], -1
.no_cclose:
    xor ebx, ebx

do_exit:
    push ebx
    mov ebx, msg_anykey
    call print_str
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

; ============================================================================
; Passive Mode Helper: sends PASV, parses 227 (h1,h2,h3,h4,p1,p2), opens data_sock
; Returns EAX = 1 ok, 0 failed, -1 control connection lost
; ============================================================================
ftp_open_pasv:
    mov esi, cmd_pasv_raw
    call ftp_send_raw
    test eax, eax
    jz .pasv_lost

    call ftp_read_reply
    cmp eax, -1
    je .pasv_lost
    cmp eax, 227
    jne .pasv_fail

    call parse_pasv
    test eax, eax
    jz .pasv_fail

    mov eax, SYS_TCP_OPEN
    mov ebx, [pasv_ip]
    mov ecx, [pasv_port]
    int 0x80
    cmp eax, -1
    je .pasv_open_err

    mov [data_sock], eax
    mov eax, 1
    ret

.pasv_open_err:
    mov ebx, msg_data_fail
    call print_str
.pasv_fail:
    xor eax, eax
    ret
.pasv_lost:
    mov eax, -1
    ret

; ============================================================================
; LIST command over PASV data socket
; ============================================================================
do_list:
    call ftp_open_pasv
    cmp eax, 1
    jne .ls_ret

    mov esi, cmd_list_raw
    call ftp_send_raw
    test eax, eax
    jz .ls_lost

    call ftp_read_reply
    cmp eax, -1
    je .ls_lost
    cmp eax, 100
    jb .ls_close_data
    cmp eax, 200
    jae .ls_close_data

    ; Drain data socket and print sanitised listing
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [last_rx_tick], eax

.ls_rx_loop:
    mov eax, SYS_TCP_RECV
    mov ebx, [data_sock]
    mov ecx, data_rx_buf
    mov edx, 512
    int 0x80
    cmp eax, -1
    je .ls_rx_done
    test eax, eax
    jz .ls_rx_idle

    ; Got EAX bytes -> sanitise & print
    push eax
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [last_rx_tick], eax
    pop ecx

    mov esi, data_rx_buf
    mov edi, out_buf
.ls_san:
    mov al, [esi]
    inc esi
    cmp al, 13
    je .ls_san_next
    cmp al, 10
    je .ls_san_store
    cmp al, 32
    jb .ls_san_next
    cmp al, 126
    ja .ls_san_next
.ls_san_store:
    mov [edi], al
    inc edi
.ls_san_next:
    dec ecx
    jnz .ls_san
    mov byte [edi], 0
    mov ebx, out_buf
    call print_str
    jmp .ls_rx_loop

.ls_rx_idle:
    mov eax, SYS_GET_KEY
    int 0x80
    cmp al, 27
    je .ls_rx_done
    cmp al, 3
    je .ls_rx_done
    mov eax, SYS_GET_TICKS
    int 0x80
    sub eax, [last_rx_tick]
    cmp eax, DATA_TIMEOUT
    jae .ls_rx_done
    mov eax, SYS_YIELD
    int 0x80
    jmp .ls_rx_loop

.ls_rx_done:
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1

    ; Read 226 transfer complete reply
    call ftp_read_reply
    cmp eax, -1
    je .ls_lost
    mov eax, 1
    ret

.ls_close_data:
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1
    xor eax, eax
    ret

.ls_lost:
    cmp dword [data_sock], -1
    je .ls_lost_done
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1
.ls_lost_done:
    mov eax, -1
.ls_ret:
    ret

; ============================================================================
; GET <remote> [local] -> downloads into dl_buf and writes strictly to ENTRY:
; Input: ESI = pointer to "<remote> [local]"
; ============================================================================
do_get:
    ; Split remote filename into remote_name, optional local name into local_name
    mov edi, remote_name
    xor ecx, ecx
.g_rem:
    mov al, [esi]
    cmp al, 0
    je .g_rem_done
    cmp al, ' '
    je .g_rem_done
    cmp ecx, 60
    jae .g_rem_done
    mov [edi], al
    inc esi
    inc edi
    inc ecx
    jmp .g_rem
.g_rem_done:
    mov byte [edi], 0

    call skip_spaces
    mov edi, local_name
    xor ecx, ecx
    cmp byte [esi], 0
    je .g_use_remote
.g_loc:
    mov al, [esi]
    cmp al, 0
    je .g_loc_done
    cmp al, ' '
    je .g_loc_done
    cmp ecx, 31
    jae .g_loc_done
    mov [edi], al
    inc esi
    inc edi
    inc ecx
    jmp .g_loc
.g_loc_done:
    mov byte [edi], 0
    jmp .g_build_path

.g_use_remote:
    mov esi, remote_name
    mov edi, local_name
    call strcpy_z

.g_build_path:
    mov esi, local_name
    call build_entry_path
    test eax, eax
    jnz .g_open_pasv
    mov ebx, msg_bad_name
    call print_str
    xor eax, eax
    ret

.g_open_pasv:
    call ftp_open_pasv
    cmp eax, 1
    jne .g_ret

    mov esi, cmd_retr_pfx
    mov edx, remote_name
    call ftp_send_cmd_arg
    test eax, eax
    jz .g_lost

    call ftp_read_reply
    cmp eax, -1
    je .g_lost
    cmp eax, 100
    jb .g_close_abort
    cmp eax, 200
    jae .g_close_abort

    ; Open ENTRY: quarantine file for streaming write (mode=2)
    mov eax, SYS_FILE_OPEN
    mov ebx, entry_path
    mov ecx, 2
    xor edx, edx
    int 0x80
    cmp eax, -1
    je .g_write_fail
    mov [file_fd], eax

    mov dword [dl_len], 0
    mov dword [dl_trunc], 0
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [last_rx_tick], eax

.g_rx_loop:
    mov eax, SYS_TCP_RECV
    mov ebx, [data_sock]
    mov ecx, data_rx_buf
    mov edx, 512
    int 0x80
    cmp eax, -1
    jne .g_not_eof
    mov dword [dl_exit_why], 1
    mov [dl_last_err], eax
    jmp .g_rx_done
.g_not_eof:
    test eax, eax
    jz .g_rx_idle

    mov [last_n], eax
    mov eax, SYS_GET_TICKS
    int 0x80
    mov [last_rx_tick], eax

    mov eax, SYS_FILE_WRITE
    mov ebx, [file_fd]
    mov ecx, data_rx_buf
    mov edx, [last_n]
    int 0x80
    cmp eax, -1
    jne .g_wrote_ok
    mov dword [dl_exit_why], 5
    mov [dl_last_err], eax
    jmp .g_rx_done
.g_wrote_ok:
    add [dl_len], eax
    jmp .g_rx_loop

.g_rx_idle:
    mov eax, SYS_GET_KEY
    int 0x80
    cmp al, 27
    jne .g_chk_c
    mov dword [dl_exit_why], 2
    jmp .g_rx_done
.g_chk_c:
    cmp al, 3
    jne .g_chk_to
    mov dword [dl_exit_why], 3
    jmp .g_rx_done
.g_chk_to:
    mov eax, SYS_GET_TICKS
    int 0x80
    sub eax, [last_rx_tick]
    cmp eax, DATA_TIMEOUT
    jb .g_yield
    mov dword [dl_exit_why], 4
    jmp .g_rx_done
.g_yield:
    mov eax, SYS_YIELD
    int 0x80
    jmp .g_rx_loop

.g_rx_done:
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1

    cmp dword [file_fd], 0
    jle .g_skip_fclose
    mov eax, SYS_FILE_CLOSE
    mov ebx, [file_fd]
    int 0x80
    mov dword [file_fd], -1
.g_skip_fclose:

    mov eax, SYS_FILE_CLOSE
    mov ebx, [file_fd]
    int 0x80
    mov dword [file_fd], -1

    ; Read 226 transfer complete reply
    call ftp_read_reply
    cmp eax, -1
    je .g_lost
    mov ebx, msg_dbg_why
    call print_str
    mov eax, SYS_PRINT_UINT
    mov ebx, [dl_exit_why]
    int 0x80
    mov ebx, msg_dbg_err
    call print_str
    mov eax, SYS_PRINT_UINT
    mov ebx, [dl_last_err]
    int 0x80
    mov ebx, msg_nl
    call print_str

    mov ebx, msg_saved
    call print_str
    mov eax, SYS_PRINT_UINT
    mov ebx, [dl_len]
    int 0x80
    mov ebx, msg_saved_to
    call print_str
    mov ebx, entry_path
    call print_str
    mov ebx, msg_quar_tag
    call print_str

    cmp dword [dl_trunc], 0
    je .g_ok
    mov ebx, msg_trunc
    call print_str
.g_ok:
    mov eax, 1
    ret

.g_write_fail:
    mov ebx, msg_write_fail
    call print_str
    xor eax, eax
    ret

.g_close_abort:
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1
    xor eax, eax
    ret

.g_lost:
    cmp dword [data_sock], -1
    je .g_lost_done
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1
.g_lost_done:
    mov eax, -1
.g_ret:
    ret


; ============================================================================
; PUT <ROOM:FILE> [remote] -> reads local HouseFS file and uploads via STOR
; Input: ESI = pointer to "<ROOM:FILE> [remote]"
; ============================================================================
do_put:
    ; Extract local_path
    mov edi, local_path
    xor ecx, ecx
.p_loc:
    mov al, [esi]
    cmp al, 0
    je .p_loc_done
    cmp al, ' '
    je .p_loc_done
    cmp ecx, 60
    jae .p_loc_done
    mov [edi], al
    inc esi
    inc edi
    inc ecx
    jmp .p_loc
.p_loc_done:
    mov byte [edi], 0

    ; Extract optional remote_name (default: basename after ':' or '/')
    call skip_spaces
    mov edi, remote_name
    xor ecx, ecx
    cmp byte [esi], 0
    je .p_default_rem
.p_rem:
    mov al, [esi]
    cmp al, 0
    je .p_rem_done
    cmp al, ' '
    je .p_rem_done
    cmp ecx, 60
    jae .p_rem_done
    mov [edi], al
    inc esi
    inc edi
    inc ecx
    jmp .p_rem
.p_rem_done:
    mov byte [edi], 0
    jmp .p_read_file

.p_default_rem:
    mov esi, local_path
    mov edx, esi
.p_base_scan:
    mov al, [esi]
    test al, al
    jz .p_base_copy
    cmp al, ':'
    je .p_base_mark
    cmp al, '/'
    je .p_base_mark
    cmp al, '\'
    jne .p_base_next
.p_base_mark:
    lea edx, [esi + 1]
.p_base_next:
    inc esi
    jmp .p_base_scan
.p_base_copy:
    mov esi, edx
    mov edi, remote_name
    call strcpy_z

.p_read_file:
    cmp byte [remote_name], 0
    jne .p_do_read
    mov ebx, msg_bad_name
    call print_str
    xor eax, eax
    ret

.p_do_read:
    mov eax, SYS_FILE_OPEN
    mov ebx, local_path
    mov ecx, 1
    xor edx, edx
    int 0x80
    cmp eax, -1
    jne .p_open_ok
    mov ebx, msg_read_fail
    call print_str
    xor eax, eax
    ret

.p_open_ok:
    mov [file_fd], eax
    mov dword [dl_len], 0

    call ftp_open_pasv
    cmp eax, 1
    jne .p_close_file_ret

    mov esi, cmd_stor_pfx
    mov edx, remote_name
    call ftp_send_cmd_arg
    test eax, eax
    jz .p_lost

    call ftp_read_reply
    cmp eax, -1
    je .p_lost
    cmp eax, 100
    jb .p_close_abort
    cmp eax, 200
    jae .p_close_abort

.p_tx_loop:
    mov eax, SYS_FILE_READ
    mov ebx, [file_fd]
    mov ecx, stream_buf
    mov edx, STREAM_CHUNK
    int 0x80
    cmp eax, -1
    je .p_tx_fail
    test eax, eax
    jz .p_tx_done

    mov [last_n], eax
    mov dword [ul_pos], 0
.p_tx_chunk:
    mov eax, [ul_pos]
    mov edx, [last_n]
    sub edx, eax
    jz .p_tx_loop
    mov ecx, stream_buf
    add ecx, eax
    push edx
    mov eax, SYS_TCP_SEND
    mov ebx, [data_sock]
    int 0x80
    pop edx
    cmp eax, edx
    jne .p_tx_fail
    add [ul_pos], eax
    add [dl_len], eax
    jmp .p_tx_chunk

.p_close_file_ret:
    push eax
    mov eax, SYS_FILE_CLOSE
    mov ebx, [file_fd]
    int 0x80
    mov dword [file_fd], -1
    pop eax
    jmp .p_ret
.p_tx_fail:
    mov ebx, msg_ul_fail
    call print_str
    jmp .p_close_abort

.p_tx_done:
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80

    mov eax, SYS_FILE_CLOSE
    mov ebx, [file_fd]
    int 0x80
    mov dword [file_fd], -1
    mov dword [data_sock], -1

    ; Read 226 transfer complete reply
    call ftp_read_reply
    cmp eax, -1
    je .p_lost

    mov ebx, msg_uploaded
    call print_str
    mov eax, SYS_PRINT_UINT
    mov ebx, [dl_len]
    int 0x80
    mov ebx, msg_ul_to
    call print_str
    mov ebx, remote_name
    call print_str
    mov ebx, msg_nl
    call print_str
    mov eax, 1
    ret

.p_close_abort:
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1
    xor eax, eax
    ret

.p_lost:
    cmp dword [data_sock], -1
    je .p_lost_done
    mov eax, SYS_TCP_CLOSE
    mov ebx, [data_sock]
    int 0x80
    mov dword [data_sock], -1
.p_lost_done:
    mov eax, -1
.p_ret:
    ret

; ============================================================================
; Control Socket Buffered Reader & RFC 959 Reply Parser
; ============================================================================
; ctrl_getc: returns next byte (0..255) in EAX, or -1 on EOF/timeout
ctrl_getc:
    mov eax, [ctrl_rx_pos]
    cmp eax, [ctrl_rx_len]
    jb .cg_have

    mov eax, SYS_GET_TICKS
    int 0x80
    mov [ctrl_wait_tick], eax

.cg_poll:
    mov eax, SYS_TCP_RECV
    mov ebx, [ctrl_sock]
    mov ecx, ctrl_rx_buf
    mov edx, 512
    int 0x80
    cmp eax, -1
    je .cg_eof
    test eax, eax
    jnz .cg_got

    mov eax, SYS_GET_KEY
    int 0x80
    cmp al, 17                  ; Ctrl+Q
    je .cg_eof
    mov eax, SYS_GET_TICKS
    int 0x80
    sub eax, [ctrl_wait_tick]
    cmp eax, CTRL_TIMEOUT
    jae .cg_eof
    mov eax, SYS_YIELD
    int 0x80
    jmp .cg_poll

.cg_got:
    mov [ctrl_rx_len], eax
    mov dword [ctrl_rx_pos], 0
    xor eax, eax

.cg_have:
    movzx edx, byte [ctrl_rx_buf + eax]
    inc eax
    mov [ctrl_rx_pos], eax
    mov eax, edx
    ret

.cg_eof:
    mov eax, -1
    ret

; ctrl_read_line: reads one line (up to 250 chars) into line_buf, stripping CR/LF
; Returns EAX = length (>= 0), or -1 on EOF/timeout
ctrl_read_line:
    mov edi, line_buf
    xor ecx, ecx
.rl_loop:
    push ecx
    push edi
    call ctrl_getc
    pop edi
    pop ecx
    cmp eax, -1
    je .rl_eof
    cmp al, 13
    je .rl_loop
    cmp al, 10
    je .rl_done
    cmp ecx, 250
    jae .rl_loop
    cmp al, 32
    jb .rl_loop
    cmp al, 126
    ja .rl_loop
    mov [edi], al
    inc edi
    inc ecx
    jmp .rl_loop
.rl_eof:
    test ecx, ecx
    jnz .rl_done
    mov eax, -1
    ret
.rl_done:
    mov byte [edi], 0
    mov eax, ecx
    ret

; ftp_read_reply: reads single or multi-line FTP reply, prints lines,
; saves final line in last_reply, returns 3-digit code in EAX (or -1).
ftp_read_reply:
    mov dword [multi_code], 0
.rep_next:
    call ctrl_read_line
    cmp eax, -1
    je .rep_err

    ; Echo server reply line
    mov ebx, line_buf
    call print_str
    mov ebx, msg_nl
    call print_str

    ; Check for 3 leading ASCII digits
    movzx eax, byte [line_buf]
    sub eax, '0'
    cmp eax, 9
    ja .rep_next
    imul eax, eax, 100
    movzx edx, byte [line_buf + 1]
    sub edx, '0'
    cmp edx, 9
    ja .rep_next
    imul edx, edx, 10
    add eax, edx
    movzx edx, byte [line_buf + 2]
    sub edx, '0'
    cmp edx, 9
    ja .rep_next
    add eax, edx                ; EAX = 3-digit code

    mov dl, [line_buf + 3]
    cmp dword [multi_code], 0
    jne .rep_in_multi

    cmp dl, '-'
    jne .rep_check_final
    mov [multi_code], eax
    jmp .rep_next

.rep_in_multi:
    cmp eax, [multi_code]
    jne .rep_next

.rep_check_final:
    cmp dl, ' '
    je .rep_done
    cmp dl, 0
    jne .rep_next

.rep_done:
    push eax
    mov esi, line_buf
    mov edi, last_reply
    call strcpy_z
    pop eax
    ret

.rep_err:
    mov eax, -1
    ret

; ============================================================================
; Control Socket Send Helpers
; ============================================================================
; ftp_send_raw: ESI = null-terminated command (including \r\n). EAX=1 ok, 0 err
ftp_send_raw:
    mov ecx, esi
    xor edx, edx
.sr_len:
    cmp byte [esi + edx], 0
    je .sr_go
    inc edx
    jmp .sr_len
.sr_go:
    mov eax, SYS_TCP_SEND
    mov ebx, [ctrl_sock]
    int 0x80
    cmp eax, edx
    je .sr_ok
    xor eax, eax
    ret
.sr_ok:
    mov eax, 1
    ret

; ftp_send_cmd_arg: ESI = prefix (e.g. "RETR "), EDX = arg -> builds "PREFIXarg\r\n"
ftp_send_cmd_arg:
    mov edi, tx_cmd
.ca_pfx:
    mov al, [esi]
    test al, al
    jz .ca_arg
    mov [edi], al
    inc esi
    inc edi
    jmp .ca_pfx
.ca_arg:
    mov esi, edx
    xor ecx, ecx
.ca_arg_lp:
    mov al, [esi]
    test al, al
    jz .ca_crlf
    cmp ecx, 120
    jae .ca_crlf
    mov [edi], al
    inc esi
    inc edi
    inc ecx
    jmp .ca_arg_lp
.ca_crlf:
    mov byte [edi], 13
    mov byte [edi + 1], 10
    mov byte [edi + 2], 0
    mov esi, tx_cmd
    jmp ftp_send_raw

; ============================================================================
; PASV Parser & ENTRY: Path Builder
; ============================================================================
; parse_pasv: parses "(h1,h2,h3,h4,p1,p2)" from last_reply
parse_pasv:
    mov esi, last_reply
.pp_find:
    mov al, [esi]
    test al, al
    jz .pp_bad
    cmp al, '('
    je .pp_found
    inc esi
    jmp .pp_find
.pp_found:
    inc esi
    xor edi, edi                ; packed IP
    xor ebx, ebx                ; octet 0..3
.pp_ip:
    call parse_num
    test ecx, ecx
    jz .pp_bad
    cmp eax, 255
    ja .pp_bad
    mov cl, bl
    shl cl, 3
    shl eax, cl
    or edi, eax
    cmp byte [esi], ','
    jne .pp_bad
    inc esi
    inc ebx
    cmp ebx, 4
    jb .pp_ip

    ; If server advertised 0.0.0.0 or 127.x.x.x (local NAT/SLiRP), use control IP
    test edi, edi
    jz .pp_use_ctrl
    mov eax, edi
    and eax, 0xFF
    cmp eax, 127
    jne .pp_ip_ok
.pp_use_ctrl:
    mov edi, [dst_ip]
.pp_ip_ok:
    mov [pasv_ip], edi

    ; Parse p1, p2
    call parse_num
    test ecx, ecx
    jz .pp_bad
    cmp eax, 255
    ja .pp_bad
    shl eax, 8
    mov ebx, eax
    cmp byte [esi], ','
    jne .pp_bad
    inc esi
    call parse_num
    test ecx, ecx
    jz .pp_bad
    cmp eax, 255
    ja .pp_bad
    or ebx, eax
    test ebx, ebx
    jz .pp_bad
    mov [pasv_port], ebx
    mov eax, 1
    ret
.pp_bad:
    xor eax, eax
    ret

; build_entry_path: ESI = raw name -> writes "ENTRY:<BASENAME>" into entry_path
; Returns EAX = 1 ok, 0 invalid
build_entry_path:
    ; Find basename after last '/', '\', or ':'
    mov edx, esi
.be_scan:
    mov al, [esi]
    test al, al
    jz .be_copy
    cmp al, '/'
    je .be_mark
    cmp al, '\'
    je .be_mark
    cmp al, ':'
    jne .be_next
.be_mark:
    lea edx, [esi + 1]
.be_next:
    inc esi
    jmp .be_scan

.be_copy:
    mov esi, edx
    mov edi, entry_path
    mov dword [edi], 'ENTR'
    mov word [edi + 4], 'Y:'
    add edi, 6
    xor ecx, ecx
.be_ch:
    mov al, [esi]
    test al, al
    jz .be_done
    cmp al, ' '
    je .be_done
    cmp ecx, 31
    jae .be_done
    cmp al, 'a'
    jb .be_chk_ok
    cmp al, 'z'
    ja .be_chk_ok
    sub al, 32
.be_chk_ok:
    cmp al, 33
    jb .be_skip
    cmp al, 126
    ja .be_skip
    mov [edi], al
    inc edi
    inc ecx
.be_skip:
    inc esi
    jmp .be_ch
.be_done:
    mov byte [edi], 0
    test ecx, ecx
    jz .be_bad
    mov eax, 1
    ret
.be_bad:
    xor eax, eax
    ret

; ============================================================================
; Console Line Input & String/Parse Helpers
; ============================================================================
; read_line: EBX = prompt, EDI = dst buf, ECX = max len. Returns EAX = len or -1 (Ctrl+Q)
read_line:
    mov [rl_prompt], ebx
    mov [rl_buf], edi
    mov [rl_max], ecx
    mov dword [rl_len], 0
    mov byte [edi], 0

    call print_str

.rl_wait:
    mov eax, SYS_GET_KEY
    int 0x80
    test eax, eax
    jnz .rl_key
    mov eax, SYS_YIELD
    int 0x80
    jmp .rl_wait

.rl_key:
    cmp al, 17                  ; Ctrl+Q -> quit
    je .rl_quit
    cmp al, 3                   ; Ctrl+C -> clear line
    je .rl_cancel
    cmp al, 10                  ; Enter
    je .rl_enter
    cmp al, 8                   ; Backspace
    je .rl_bs
    cmp al, 32
    jb .rl_wait
    cmp al, 126
    ja .rl_wait

    mov edx, [rl_len]
    cmp edx, [rl_max]
    jae .rl_wait
    mov edi, [rl_buf]
    mov [edi + edx], al
    inc edx
    mov byte [edi + edx], 0
    mov [rl_len], edx
    mov [ch_tmp], al
    mov byte [ch_tmp + 1], 0
    mov ebx, ch_tmp
    call print_str
    jmp .rl_wait

.rl_bs:
    mov edx, [rl_len]
    test edx, edx
    jz .rl_wait
    dec edx
    mov [rl_len], edx
    mov edi, [rl_buf]
    mov byte [edi + edx], 0
    ; Redraw Row 24 line cleanly using CR (\r)
    mov ebx, msg_cr
    call print_str
    mov ebx, [rl_prompt]
    call print_str
    mov ebx, [rl_buf]
    call print_str
    mov ebx, msg_sp_cr
    call print_str
    mov ebx, [rl_prompt]
    call print_str
    mov ebx, [rl_buf]
    call print_str
    jmp .rl_wait

.rl_cancel:
    mov edi, [rl_buf]
    mov byte [edi], 0
    mov ebx, msg_nl
    call print_str
    xor eax, eax
    ret

.rl_enter:
    mov ebx, msg_nl
    call print_str
    mov eax, [rl_len]
    ret

.rl_quit:
    mov ebx, msg_nl
    call print_str
    mov eax, -1
    ret

; match_word: case-insensitive prefix word match. ESI = input, EDI = lowercase keyword.
; Returns EAX = pointer past matched word in ESI, or 0 if no match.
match_word:
    push esi
    push edi
.mw_lp:
    mov bl, [edi]
    test bl, bl
    jz .mw_end
    mov al, [esi]
    cmp al, 'A'
    jb .mw_cmp
    cmp al, 'Z'
    ja .mw_cmp
    add al, 32
.mw_cmp:
    cmp al, bl
    jne .mw_no
    inc esi
    inc edi
    jmp .mw_lp
.mw_end:
    mov al, [esi]
    cmp al, 0
    je .mw_yes
    cmp al, ' '
    jne .mw_no
.mw_yes:
    mov eax, esi
    pop edi
    pop esi
    ret
.mw_no:
    xor eax, eax
    pop edi
    pop esi
    ret

skip_spaces:
    cmp byte [esi], ' '
    jne .ss_done
    inc esi
    jmp skip_spaces
.ss_done:
    ret

strcpy_z:
    mov al, [esi]
    mov [edi], al
    inc esi
    inc edi
    test al, al
    jnz strcpy_z
    ret

print_str:
    mov eax, SYS_PRINT
    int 0x80
    ret

; print_ip_port: EAX = packed IPv4, EDX = port
print_ip_port:
    push edx
    push eax
    mov esi, 0
.pip_lp:
    mov ecx, esi
    shl ecx, 3
    mov ebx, [esp]
    shr ebx, cl
    and ebx, 0xFF
    mov eax, SYS_PRINT_UINT
    int 0x80
    inc esi
    cmp esi, 4
    je .pip_port
    mov ebx, msg_dot
    call print_str
    jmp .pip_lp
.pip_port:
    pop eax
    mov ebx, msg_colon
    call print_str
    pop ebx
    mov eax, SYS_PRINT_UINT
    int 0x80
    ret

parse_num:
    xor eax, eax
    xor ecx, ecx
.pn_lp:
    movzx edx, byte [esi]
    sub edx, '0'
    cmp edx, 9
    ja .pn_done
    imul eax, eax, 10
    add eax, edx
    cmp eax, 65535
    ja .pn_bad
    inc esi
    inc ecx
    jmp .pn_lp
.pn_bad:
    xor ecx, ecx
.pn_done:
    ret

parse_args:
    mov esi, args_buf
    call skip_spaces
    cmp byte [esi], 0
    je .pa_bad
    mov edi, host_buf
    xor ecx, ecx
.pa_host:
    mov al, [esi]
    cmp al, 0
    je .pa_hd
    cmp al, ' '
    je .pa_hd
    cmp ecx, 62
    jae .pa_bad
    mov [edi], al
    inc esi
    inc edi
    inc ecx
    jmp .pa_host
.pa_hd:
    mov byte [edi], 0
    call skip_spaces
    cmp byte [esi], 0
    je .pa_ok
    call parse_num
    test ecx, ecx
    jz .pa_bad
    test eax, eax
    jz .pa_bad
    mov [dst_port], eax
    call skip_spaces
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
; Initialized Data (.data)
; ============================================================================
msg_banner      db "=== Home FTP (ENTRY: Quarantine Enforced) ===", 10, 0
msg_usage       db "Usage: FTP <host|a.b.c.d> [port]   (e.g. FTP 10.0.2.2 2121)", 10, 0
msg_resolving   db "Resolving ", 0
msg_dots        db "...", 10, 0
msg_dns_fail    db "DNS resolution failed.", 10, 0
msg_connect     db "Connecting to ", 0
msg_open_fail   db "Control connection failed.", 10, 0
msg_user_prompt db "User [anonymous]: ", 0
msg_pass_prompt db "Pass [home@]: ", 0
msg_login_fail  db "Login failed or rejected by server.", 10, 0
msg_ready       db "Logged in (binary mode). Commands: ls, cd, pwd, get, put, help, quit", 10, 0
msg_prompt      db "ftp> ", 0
msg_unknown     db "Unknown command. Type 'help' for commands.", 10, 0
msg_help        db "Commands:", 10
                db "  ls / dir            List remote directory (PASV)", 10
                db "  cd <dir>            Change remote directory", 10
                db "  pwd                 Print remote directory", 10
                db "  get <file> [local]  Download file strictly into ENTRY: quarantine", 10
                db "  put <ROOM:FILE> [r] Upload local HouseFS file to remote server", 10
                db "  quit                Disconnect and exit (or Ctrl+Q)", 10, 0
msg_cd_usage    db "Usage: cd <remote_dir>", 10, 0
msg_get_usage   db "Usage: get <remote_file> [local_name]", 10, 0
msg_put_usage   db "Usage: put <ROOM:FILE> [remote_name]", 10, 0
msg_read_fail   db "ERROR: Could not read local file (use ROOM:FILE).", 10, 0
msg_ul_fail     db "ERROR: TCP send failed during upload.", 10, 0
msg_uploaded    db "Uploaded ", 0
msg_ul_to       db " bytes -> ", 0
msg_bad_name    db "Invalid local filename.", 10, 0
msg_data_fail   db "Failed to open PASV data socket.", 10, 0
msg_conn_lost   db "Control connection closed by remote host.", 10, 0
msg_saved       db "Saved ", 0
msg_saved_to    db " bytes to ", 0
msg_quar_tag    db " (quarantined).", 10, 0
msg_trunc       db "[WARN] File exceeded 16 KB HouseFS limit; truncated to 16384 B.", 10, 0
msg_dbg_why     db "[DBG] rx exit=", 0
msg_dbg_err     db " last=", 0
msg_write_fail  db "ERROR: Failed writing file to ENTRY: (Floor full or denied).", 10, 0
msg_anykey      db "Press any key to exit...", 10, 0
msg_dot         db ".", 0
msg_colon       db ":", 0
msg_nl          db 10, 0
msg_cr          db 13, 0
msg_sp_cr       db " ", 13, 0

def_user        db "anonymous", 0
def_pass        db "home@", 0

cmd_user_pfx    db "USER ", 0
cmd_pass_pfx    db "PASS ", 0
cmd_cwd_pfx     db "CWD ", 0
cmd_retr_pfx    db "RETR ", 0
cmd_stor_pfx    db "STOR ", 0
cmd_type_i      db "TYPE I", 13, 10, 0
cmd_pwd_raw     db "PWD", 13, 10, 0
cmd_pasv_raw    db "PASV", 13, 10, 0
cmd_list_raw    db "LIST", 13, 10, 0
cmd_quit_raw    db "QUIT", 13, 10, 0

kw_quit         db "quit", 0
kw_bye          db "bye", 0
kw_exit         db "exit", 0
kw_help         db "help", 0
kw_pwd          db "pwd", 0
kw_ls           db "ls", 0
kw_dir          db "dir", 0
kw_cd           db "cd", 0
kw_get          db "get", 0
kw_put          db "put", 0

data_end:

; ============================================================================
; Uninitialized BSS (Allocated & Zeroed by Kernel Loader, 0 Bytes on Disk)
; ============================================================================
absolute data_end
dst_ip          resd 1
dst_port        resd 1
pasv_ip         resd 1
pasv_port       resd 1
ctrl_sock       resd 1
data_sock       resd 1
ctrl_rx_pos     resd 1
ctrl_rx_len     resd 1
ctrl_wait_tick  resd 1
last_rx_tick    resd 1
multi_code      resd 1
dl_len          resd 1
ul_pos          resd 1
dl_trunc        resd 1
dl_exit_why     resd 1
dl_last_err     resd 1
last_n          resd 1
rl_prompt       resd 1
rl_buf          resd 1
rl_max          resd 1
rl_len          resd 1
ch_tmp          resb 4

args_buf        resb 64
host_buf        resb 64
user_buf        resb 64
pass_buf        resb 64
remote_name     resb 64
local_path      resb 64
local_name      resb 36
entry_path      resb 48
cmd_buf         resb 128
tx_cmd          resb 160
line_buf        resb 256
last_reply      resb 256
ctrl_rx_buf     resb 512
data_rx_buf     resb 512
out_buf         resb 520
file_fd         resd 1
stream_buf      resb STREAM_CHUNK
bss_end:
