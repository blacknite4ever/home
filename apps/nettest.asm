; ============================================================================
; Home Ring 3 Network Verification Tool (SHELF:NETTEST.HXP)
; Exercises INT 0x80 syscalls 22 (SYS_NET_INFO), 23 (SYS_NET_SEND), 24 (SYS_NET_RECV)
; Sends an ARP Who-Has 10.0.2.2 (QEMU SLIRP gateway) and polls for the ARP Reply.
; ============================================================================
[BITS 32]
[ORG 0x003FFFE0]

; --- 32-byte .HXP On-Disk Header ---
hxp_header:
    db "HOME"
    dw 1
    dw 0
    dd 0                        ; EntryOffset = 0 (0x00400000)
    dd app_end - app_start      ; CodeSize
    dd 0                        ; DataSize
    dd 0                        ; BssSize
    dd 0x000000FF               ; RoomPermissions
    dd 2                        ; Priority = NORMAL

app_start:
    ; Clear screen & print banner
    mov eax, 3                  ; SYS_CLEAR
    int 0x80
    mov eax, 1                  ; SYS_PRINT
    mov ebx, msg_banner
    int 0x80

    ; 1. Query active NIC via SYS_NET_INFO (22)
    mov eax, 22
    mov ebx, net_info
    int 0x80
    cmp eax, 0
    jne .no_nic
    cmp dword [net_info], 0
    je .no_nic

    mov eax, 1
    mov ebx, msg_nic
    int 0x80
    mov eax, 1
    mov ebx, net_info + 20      ; NameBuf
    int 0x80
    mov eax, 1
    mov ebx, msg_nl
    int 0x80

    ; 2. Populate Source MAC in Ethernet header (+6) and ARP SHA (+22)
    mov esi, net_info + 4
    mov edi, arp_tx + 6
    mov ecx, 6
    rep movsb
    mov esi, net_info + 4
    mov edi, arp_tx + 22
    mov ecx, 6
    rep movsb

    ; 3. Transmit 60-byte ARP Request via SYS_NET_SEND (23)
    mov eax, 1
    mov ebx, msg_tx
    int 0x80

    mov eax, 23
    mov ebx, arp_tx
    mov ecx, 60
    int 0x80
    cmp eax, -1
    je .tx_fail

    ; 4. Poll for RX frame via SYS_NET_RECV (24) for up to ~3 seconds (300 ticks)
    mov eax, 4                  ; SYS_GET_TICKS
    int 0x80
    mov [start_tick], eax

.poll_loop:
    mov eax, 24                 ; SYS_NET_RECV
    mov ebx, rx_buf
    mov ecx, 1518
    int 0x80
    cmp eax, 0
    jg .got_rx

    ; Check timeout (300 ticks = 3.0s @ 100 Hz)
    mov eax, 4
    int 0x80
    sub eax, [start_tick]
    cmp eax, 300
    jae .rx_timeout

    mov eax, 6                  ; SYS_YIELD
    int 0x80
    jmp .poll_loop

.got_rx:
    mov [rx_len], eax

    mov eax, 1
    mov ebx, msg_rx_ok
    int 0x80
    mov eax, 2                  ; SYS_PRINT_UINT
    mov ebx, [rx_len]
    int 0x80
    mov eax, 1
    mov ebx, msg_bytes
    int 0x80

    ; Check if EtherType == 0x0806 (ARP) and Opcode == 0x0002 (Reply)
    cmp byte [rx_buf + 12], 0x08
    jne .wait_key
    cmp byte [rx_buf + 13], 0x06
    jne .wait_key
    cmp byte [rx_buf + 20], 0x00
    jne .wait_key
    cmp byte [rx_buf + 21], 0x02
    jne .wait_key

    mov eax, 1
    mov ebx, msg_arp_ok
    int 0x80
    jmp .wait_key

.rx_timeout:
    mov eax, 1
    mov ebx, msg_timeout
    int 0x80
    jmp .wait_key

.tx_fail:
    mov eax, 1
    mov ebx, msg_tx_fail
    int 0x80
    jmp .wait_key

.no_nic:
    mov eax, 1
    mov ebx, msg_no_nic
    int 0x80

.wait_key:
    mov eax, 1
    mov ebx, msg_exit
    int 0x80
.kloop:
    mov eax, 5                  ; SYS_GET_KEY
    int 0x80
    test eax, eax
    jnz .do_exit
    mov eax, 6                  ; SYS_YIELD
    int 0x80
    jmp .kloop

.do_exit:
    mov eax, 0                  ; SYS_EXIT
    int 0x80

; --- Data ---
msg_banner  db "=== Home Milestone 8A: Ring 3 Raw Ethernet TX/RX Test ===", 10, 0
msg_nic     db "Active NIC: ", 0
msg_nl      db 10, 0
msg_tx      db "TX: Sending 60-byte ARP Who-Has 10.0.2.2 (from 10.0.2.15)...", 10, 0
msg_rx_ok   db "RX OK: Received Ethernet frame (", 0
msg_bytes   db " bytes)!", 10, 0
msg_arp_ok  db "VERIFIED: Valid ARP Reply (0x0806, op=2) received from gateway!", 10, 0
msg_timeout db "RX: Timed out (no reply in 3s; normal if no gateway on wire).", 10, 0
msg_tx_fail db "TX FAILED (SYS_NET_SEND returned -1).", 10, 0
msg_no_nic  db "No active NIC detected. Check PCI and DRIVERS.", 10, 0
msg_exit    db 10, "Press any key to exit...", 10, 0

start_tick  dd 0
rx_len      dd 0

; 60-byte ARP Request frame (Broadcast FF:FF:FF:FF:FF:FF, EtherType 0x0806)
arp_tx:
    db 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF   ; Dst MAC (broadcast)
    db 0, 0, 0, 0, 0, 0                     ; Src MAC (filled at runtime)
    db 0x08, 0x06                           ; EtherType: ARP
    db 0x00, 0x01                           ; HTYPE: Ethernet (1)
    db 0x08, 0x00                           ; PTYPE: IPv4 (0x0800)
    db 6, 4                                 ; HLEN=6, PLEN=4
    db 0x00, 0x01                           ; OPER: Request (1)
    db 0, 0, 0, 0, 0, 0                     ; SHA (filled at runtime)
    db 10, 0, 2, 15                         ; SPA: 10.0.2.15
    db 0, 0, 0, 0, 0, 0                     ; THA: 00:00:00:00:00:00
    db 10, 0, 2, 2                          ; TPA: 10.0.2.2 (QEMU gateway)
    times 18 db 0                           ; Pad to 60 bytes

net_info:
    times 36 db 0

rx_buf:
    times 1520 db 0

app_end:
