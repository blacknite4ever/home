; ============================================================================
; Home Ring 3 .HXP Freestanding Startup Stub & INT 0x80 Bridge (Milestone 6)
; Links with freestanding FreeBASIC (-arch 486 -c) via apps/hxp.ld
; ============================================================================
[BITS 32]

extern _hxp_code_size
extern _hxp_data_size
extern _hxp_bss_size
extern _bss_start
extern _bss_end
extern hxp_main

; --- 32-Byte On-Disk .HXP Header (Consumed by Loader; NOT Mapped in Ring 3) ---
section .hxp_header
hxp_header:
    db "HOME"                       ; 0x00: Magic signature
    dw 1                            ; 0x04: Version = 1
    dw 0                            ; 0x06: Flags = 0 (80x25 virtual console)
    dd 0                            ; 0x08: EntryOffset = 0 (_start at 0x00400000)
    dd _hxp_code_size               ; 0x0C: CodeSize
    dd _hxp_data_size               ; 0x10: DataSize
    dd _hxp_bss_size                ; 0x14: BssSize
    dd 0x000000FF                   ; 0x18: RoomPermissions (8 base rooms)
    dd 2                            ; 0x1C: Priority = 2 (Normal)

; --- Ring 3 Entry Point (Mapped at Virtual 0x00400000) ---
section .text.start
global _start
_start:
    ; Zero .bss cleanly
    mov edi, _bss_start
    mov ecx, _bss_end
    sub ecx, edi
    xor eax, eax
    rep stosb

    ; Enter FreeBASIC freestanding utility
    call hxp_main

    ; Fallback SYS_EXIT(0) if hxp_main returns
    mov eax, 0
    xor ebx, ebx
    int 0x80
.hang:
    jmp .hang

; --- Generic cdecl INT 0x80 Syscall Wrapper ---
; int hxp_syscall3(uint32 num, uint32 arg1, uint32 arg2, uint32 arg3)
section .text
global hxp_syscall3
hxp_syscall3:
    push ebx
    mov eax, [esp + 8]              ; syscall number
    mov ebx, [esp + 12]             ; arg1 (EBX)
    mov ecx, [esp + 16]             ; arg2 (ECX)
    mov edx, [esp + 20]             ; arg3 (EDX)
    int 0x80
    pop ebx
    ret
