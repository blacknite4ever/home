[BITS 32]

KERNEL_VIRT_BASE equ 0xC0000000

; ============================================================================
; Physical Bootstrap Section (.text.boot at physical 0x00010000)
; ============================================================================
section .text.boot

global _start
extern _bss_start
extern _bss_end
extern kernel_main

_start:
    cli
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    mov esp, 0x90000

    ; 1. Zero out entire .bss section using physical addresses
    mov edi, _bss_start - KERNEL_VIRT_BASE
    mov ecx, _bss_end - KERNEL_VIRT_BASE
    sub ecx, edi
    xor eax, eax
    rep stosb

    ; 2. Populate 8 Page Tables (8 * 1024 = 8192 entries = 32 MB physical RAM)
    mov edi, boot_page_tables - KERNEL_VIRT_BASE
    mov eax, 0x00000003
    mov ecx, 8192
.fill_pt:
    mov [edi], eax
    add eax, 0x1000
    add edi, 4
    loop .fill_pt

    ; 3. Populate Page Directory (PDE 0 temp identity + PDE 768..775 higher-half)
    mov edi, boot_page_dir - KERNEL_VIRT_BASE
    mov eax, boot_page_tables - KERNEL_VIRT_BASE
    or  eax, 0x03
    mov [edi], eax

    mov ecx, 8
    mov ebx, 768 * 4
.fill_pd:
    mov [edi + ebx], eax
    add eax, 0x1000
    add ebx, 4
    loop .fill_pd

    ; 4. Enable 4 KB Paging
    mov eax, boot_page_dir - KERNEL_VIRT_BASE
    mov cr3, eax

    mov eax, cr0
    or  eax, 0x80000000
    mov cr0, eax

    ; 5. Jump to higher-half virtual address
    lea eax, [higher_half_entry]
    jmp eax

; ============================================================================
; Higher-Half Kernel Entry (.text at 0xC0011000+)
; ============================================================================
section .text

global tss_init
global tss_set_esp0
global get_boot_kstack_top
global get_kernel_end_phys
global get_boot_pt_virt
global bios_int10
global bios_int13

higher_half_entry:
    ; Load higher-half GDT (includes Ring 3 + TSS slot 0x28)
    lgdt [kernel_gdt_desc]
    jmp dword 0x08:.gdt_reloaded

.gdt_reloaded:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    ; Unmap 0x00000000..0x003FFFFF (4 MB null-pointer guard) and flush TLB
    mov dword [boot_page_dir], 0
    mov eax, cr3
    mov cr3, eax

    ; Switch to higher-half 16 KB kernel stack
    mov esp, kernel_stack_top
    mov ebp, esp

    ; Enter FreeBASIC freestanding kernel
    call kernel_main

.hang:
    cli
    hlt
    jmp .hang

; void tss_init(void) - Populate TSS descriptor (0x28) and load TR
tss_init:
    mov dword [kernel_tss + 4], kernel_stack_top   ; ESP0
    mov dword [kernel_tss + 8], 0x10               ; SS0 (Ring 0 Data)
    mov word  [kernel_tss + 102], 104              ; I/O Map Base = sizeof(TSS)

    mov eax, kernel_tss
    mov word [gdt_tss_desc + 0], 103               ; Limit 0..15
    mov word [gdt_tss_desc + 2], ax                ; Base 0..15
    shr eax, 16
    mov byte [gdt_tss_desc + 4], al                ; Base 16..23
    mov byte [gdt_tss_desc + 5], 0x89              ; Present, Ring 0, 32-bit TSS
    mov byte [gdt_tss_desc + 6], 0x00              ; Granularity=0, Limit 16..19=0
    mov byte [gdt_tss_desc + 7], ah                ; Base 24..31

    mov ax, 0x28
    ltr ax
    ret

; void tss_set_esp0(uint32_t esp0)
tss_set_esp0:
    mov eax, [esp + 4]
    mov [kernel_tss + 4], eax
    ret

; uint32_t get_boot_kstack_top(void)
get_boot_kstack_top:
    mov eax, kernel_stack_top
    ret

; uint32_t get_kernel_end_phys(void)
get_kernel_end_phys:
    mov eax, _bss_end - KERNEL_VIRT_BASE
    ret

; uint32_t get_boot_pt_virt(void)
get_boot_pt_virt:
    mov eax, boot_page_tables
    ret

; ============================================================================
; void bios_int10(BiosRegs* regs)
; Executes a 16-bit Real-Mode BIOS INT 0x10 call via low-RAM thunk at 0x7000
; BiosRegs layout (28 bytes): eax, ebx, ecx, edx, esi, edi (dd), es, ds (dw)
; ============================================================================
RM_THUNK_PHYS equ 0x7000
RM_REGS_PHYS  equ 0x7300
RM_GDT_PHYS   equ 0x7340

bios_int10:
    pushfd
    cli
    pushad

    mov esi, [esp + 40]             ; BiosRegs* regs (after pushfd + pushad + ret)
    mov [saved_regs_ptr], esi

    ; Save and mask all 8259A PIC IRQs before entering Real Mode
    in  al, 0x21
    mov [saved_pic1], al
    in  al, 0xA1
    mov [saved_pic2], al
    mov al, 0xFF
    out 0x21, al
    out 0xA1, al
    mov [saved_esp], esp
    sgdt [saved_gdtr]
    sidt [saved_idtr]
    mov eax, cr3
    mov [saved_cr3], eax

    ; Switch to boot_page_dir & temporarily identity-map PDE 0 (0x00000000..0x003FFFFF)
    mov eax, boot_page_dir - KERNEL_VIRT_BASE
    mov cr3, eax
    mov eax, boot_page_tables - KERNEL_VIRT_BASE
    or  eax, 0x03
    mov [boot_page_dir], eax
    mov eax, cr3
    mov cr3, eax

    ; Copy BiosRegs (28 bytes) to low RAM 0x7300
    mov edi, RM_REGS_PHYS
    mov ecx, 7
    cld
    rep movsd

    ; Copy 32-bit/16-bit thunk to physical 0x7000
    mov esi, rm_thunk_start
    mov edi, RM_THUNK_PHYS
    mov ecx, rm_thunk_end - rm_thunk_start
    rep movsb

    ; Build low-memory GDT at 0x7340 (0x08/0x10 32-bit + 0x30/0x38 16-bit)
    ; Must be loaded BEFORE disabling paging so GDTR.base is valid physical RAM!
    mov edi, RM_GDT_PHYS
    xor eax, eax
    mov ecx, 16
    rep stosd
    mov edi, RM_GDT_PHYS
    mov dword [edi + 8],  0x0000FFFF    ; 0x08: Code32
    mov dword [edi + 12], 0x00CF9A00
    mov dword [edi + 16], 0x0000FFFF    ; 0x10: Data32
    mov dword [edi + 20], 0x00CF9200
    mov dword [edi + 48], 0x0000FFFF    ; 0x30: Code16 (Base=0, Limit=64KB)
    mov dword [edi + 52], 0x00009A00
    mov dword [edi + 56], 0x0000FFFF    ; 0x38: Data16 (Base=0, Limit=64KB)
    mov dword [edi + 60], 0x00009200
    mov word  [edi + 64], 63
    mov dword [edi + 66], RM_GDT_PHYS

    lgdt [RM_GDT_PHYS + 64]

    ; Jump into identity-mapped thunk at 0x7000
    mov eax, RM_THUNK_PHYS
    jmp eax

.back_in_higher_half:
    ; Reload higher-half GDT, IDT, stack, and restore CR3 + unmap PDE 0
    lgdt [saved_gdtr]
    jmp dword 0x08:.hh_cs_ok
.hh_cs_ok:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, [saved_esp]
    lidt [saved_idtr]

    ; Clear TSS busy bit and reload TR for Ring 3 interrupts
    mov byte [gdt_tss_desc + 5], 0x89
    mov ax, 0x28
    ltr ax

    ; Clear any latched PIC EOI and restore original IRQ masks
    mov al, 0x20
    out 0xA0, al
    out 0x20, al
    mov al, [saved_pic2]
    out 0xA1, al
    mov al, [saved_pic1]
    out 0x21, al

    ; Copy updated BiosRegs back to caller before unmapping PDE 0
    mov esi, RM_REGS_PHYS
    mov edi, [saved_regs_ptr]
    mov ecx, 7
    cld
    rep movsd

    mov dword [boot_page_dir], 0
    mov eax, [saved_cr3]
    mov cr3, eax

    popad
    popfd
    ret

; --- Self-Contained Low-Memory Thunk (copied to 0x7000) ---
rm_thunk_start:
    [BITS 32]
    ; Disable Paging
    mov eax, cr0
    and eax, 0x7FFFFFFF
    mov cr0, eax
    xor eax, eax
    mov cr3, eax

    ; Enter 16-bit Protected Mode (selector 0x30)
    jmp dword 0x30:(RM_THUNK_PHYS + (.pm16 - rm_thunk_start))

.pm16:
    [BITS 16]
    mov ax, 0x38
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    ; Disable Protected Mode (CR0.PE = 0)
    mov eax, cr0
    and al, 0xFE
    mov cr0, eax

    ; Far jump into 16-bit Real Mode
    jmp word 0x0000:(RM_THUNK_PHYS + (.rm16 - rm_thunk_start))

.rm16:
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov sp, 0x9000

    lidt [RM_THUNK_PHYS + (.rm_idtr - rm_thunk_start)]

    ; Load BIOS call registers from 0x7300
    mov eax, [RM_REGS_PHYS + 0]
    mov ebx, [RM_REGS_PHYS + 4]
    mov ecx, [RM_REGS_PHYS + 8]
    mov edx, [RM_REGS_PHYS + 12]
    mov esi, [RM_REGS_PHYS + 16]
    mov edi, [RM_REGS_PHYS + 20]
    mov es,  [RM_REGS_PHYS + 24]
    mov ds,  [RM_REGS_PHYS + 26]

    int 0x10
    cli

    ; Save output registers back to 0x7300 (using SS: since DS may have changed)
    mov [ss:RM_REGS_PHYS + 0],  eax
    mov [ss:RM_REGS_PHYS + 4],  ebx
    mov [ss:RM_REGS_PHYS + 8],  ecx
    mov [ss:RM_REGS_PHYS + 12], edx
    mov [ss:RM_REGS_PHYS + 16], esi
    mov [ss:RM_REGS_PHYS + 20], edi
    mov [ss:RM_REGS_PHYS + 24], es
    mov [ss:RM_REGS_PHYS + 26], ds

    xor ax, ax
    mov ds, ax
    mov es, ax

    ; Re-enter 32-bit Protected Mode using low-memory GDT at 0x7340
    lgdt [RM_GDT_PHYS + 64]
    mov eax, cr0
    or  al, 1
    mov cr0, eax
    jmp dword 0x08:(RM_THUNK_PHYS + (.pm32_ret - rm_thunk_start))

.pm32_ret:
    [BITS 32]
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    ; Re-enable 4 KB Paging and jump back to higher-half kernel
    mov eax, boot_page_dir - KERNEL_VIRT_BASE
    mov cr3, eax
    mov eax, cr0
    or  eax, 0x80000000
    mov cr0, eax
    mov eax, bios_int10.back_in_higher_half
    jmp eax

.rm_idtr:
    dw 0x03FF
    dd 0x00000000
rm_thunk_end:

; ============================================================================
; int bios_int13(Bios13Regs* regs)
; Executes a 16-bit Real-Mode BIOS INT 0x13 call via low-RAM thunk at 0x7000.
; Temporarily restores BIOS PIC vectors (0x08/0x70) + IRQ6 for floppy I/O.
; Returns 0 if CF=0 (success), 1 if CF=1 (error).
; ============================================================================
RM_PIC_PHYS   equ 0x7320

bios_int13:
    pushfd
    cli
    pushad

    mov esi, [esp + 40]             ; Bios13Regs* regs
    mov [saved_regs_ptr], esi
    mov [saved_esp], esp
    sgdt [saved_gdtr]
    sidt [saved_idtr]
    mov eax, cr3
    mov [saved_cr3], eax

    ; Temporarily identity-map PDE 0 (0x00000000..0x003FFFFF)
    mov eax, boot_page_dir - KERNEL_VIRT_BASE
    mov cr3, eax
    mov eax, boot_page_tables - KERNEL_VIRT_BASE
    or  eax, 0x03
    mov [boot_page_dir], eax
    mov eax, cr3
    mov cr3, eax

    ; Copy Bios13Regs (28 bytes) to 0x7300
    mov edi, RM_REGS_PHYS
    mov ecx, 7
    cld
    rep movsd

    ; Copy 32-bit/16-bit INT 13h thunk to physical 0x7000
    mov esi, rm_thunk13_start
    mov edi, RM_THUNK_PHYS
    mov ecx, rm_thunk13_end - rm_thunk13_start
    rep movsb

    ; Build low-memory GDT at 0x7340 (Null, 0x08 Code32, 0x10 Data32)
    mov edi, RM_GDT_PHYS
    mov dword [edi + 0],  0
    mov dword [edi + 4],  0
    mov dword [edi + 8],  0x0000FFFF
    mov dword [edi + 12], 0x00CF9A00
    mov dword [edi + 16], 0x0000FFFF
    mov dword [edi + 20], 0x00CF9200
    mov word  [edi + 24], 23
    mov dword [edi + 26], RM_GDT_PHYS

    mov eax, RM_THUNK_PHYS
    jmp eax

.back_in_higher_half:
    lgdt [saved_gdtr]
    jmp dword 0x08:.hh13_cs_ok
.hh13_cs_ok:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, [saved_esp]
    lidt [saved_idtr]

    ; Copy updated Bios13Regs back and latch Carry Flag
    mov esi, RM_REGS_PHYS
    mov edi, [saved_regs_ptr]
    mov ecx, 7
    cld
    rep movsd
    movzx eax, byte [RM_PIC_PHYS + 2]
    mov [saved_int13_cf], eax

    mov dword [boot_page_dir], 0
    mov eax, [saved_cr3]
    mov cr3, eax

    popad
    mov eax, [saved_int13_cf]
    popfd
    ret

rm_thunk13_start:
    [BITS 32]
    mov eax, cr0
    and eax, 0x7FFFFFFF
    mov cr0, eax
    xor eax, eax
    mov cr3, eax

    jmp dword 0x30:(RM_THUNK_PHYS + (.pm16 - rm_thunk13_start))

.pm16:
    [BITS 16]
    mov ax, 0x38
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    mov eax, cr0
    and al, 0xFE
    mov cr0, eax

    jmp word 0x0000:(RM_THUNK_PHYS + (.rm16 - rm_thunk13_start))

.rm16:
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov sp, 0x7C00

    lidt [RM_THUNK_PHYS + (.rm_idtr - rm_thunk13_start)]

    ; Save Home PIC masks, flush EOI, and remap PIC1->0x08, PIC2->0x70 with I/O waits
    in al, 0x21
    mov [RM_PIC_PHYS + 0], al
    in al, 0xA1
    mov [RM_PIC_PHYS + 1], al

    mov al, 0x20
    out 0xA0, al
    out 0x80, al
    out 0x20, al
    out 0x80, al

    mov al, 0x11
    out 0x20, al
    out 0x80, al
    out 0xA0, al
    out 0x80, al
    mov al, 0x08
    out 0x21, al
    out 0x80, al
    mov al, 0x70
    out 0xA1, al
    out 0x80, al
    mov al, 0x04
    out 0x21, al
    out 0x80, al
    mov al, 0x02
    out 0xA1, al
    out 0x80, al
    mov al, 0x01
    out 0x21, al
    out 0x80, al
    out 0xA1, al
    out 0x80, al

    ; Unmask ONLY IRQ0 (PIT) and IRQ6 (Floppy) — keep IRQ1 (KBD) masked!
    mov al, 0xBA
    out 0x21, al
    out 0x80, al
    mov al, 0xFF
    out 0xA1, al
    out 0x80, al

    ; Load BIOS call registers from 0x7300
    mov eax, [RM_REGS_PHYS + 0]
    mov ebx, [RM_REGS_PHYS + 4]
    mov ecx, [RM_REGS_PHYS + 8]
    mov edx, [RM_REGS_PHYS + 12]
    mov esi, [RM_REGS_PHYS + 16]
    mov edi, [RM_REGS_PHYS + 20]
    mov es,  [RM_REGS_PHYS + 24]
    mov ds,  [RM_REGS_PHYS + 26]

    sti
    int 0x13
    pushf
    cli
    pop bp

    mov [ss:RM_REGS_PHYS + 0],  eax
    mov [ss:RM_REGS_PHYS + 4],  ebx
    mov [ss:RM_REGS_PHYS + 8],  ecx
    mov [ss:RM_REGS_PHYS + 12], edx
    mov [ss:RM_REGS_PHYS + 16], esi
    mov [ss:RM_REGS_PHYS + 20], edi
    mov [ss:RM_REGS_PHYS + 24], es
    mov [ss:RM_REGS_PHYS + 26], ds
    and bp, 1
    mov ax, bp
    mov [ss:RM_PIC_PHYS + 2], al

    xor ax, ax
    mov ds, ax
    mov es, ax

    ; Flush EOI and restore Home PIC vectors (0x20/0x28) + saved masks with I/O waits
    mov al, 0x20
    out 0xA0, al
    out 0x80, al
    out 0x20, al
    out 0x80, al

    mov al, 0x11
    out 0x20, al
    out 0x80, al
    out 0xA0, al
    out 0x80, al
    mov al, 0x20
    out 0x21, al
    out 0x80, al
    mov al, 0x28
    out 0xA1, al
    out 0x80, al
    mov al, 0x04
    out 0x21, al
    out 0x80, al
    mov al, 0x02
    out 0xA1, al
    out 0x80, al
    mov al, 0x01
    out 0x21, al
    out 0x80, al
    out 0xA1, al
    out 0x80, al

    mov al, [RM_PIC_PHYS + 0]
    out 0x21, al
    out 0x80, al
    mov al, [RM_PIC_PHYS + 1]
    out 0xA1, al
    out 0x80, al

    ; Guarantee A20 stays enabled before returning to Protected Mode
    in al, 0x92
    or al, 2
    and al, 0xFE
    out 0x92, al

    ; Re-enter 32-bit Protected Mode
    lgdt [RM_GDT_PHYS + 24]
    mov eax, cr0
    or  al, 1
    mov cr0, eax
    jmp dword 0x08:(RM_THUNK_PHYS + (.pm32_ret - rm_thunk13_start))

.pm32_ret:
    [BITS 32]
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    mov eax, boot_page_dir - KERNEL_VIRT_BASE
    mov cr3, eax
    mov eax, cr0
    or  eax, 0x80000000
    mov cr0, eax
    mov eax, bios_int13.back_in_higher_half
    jmp eax

.rm_idtr:
    dw 0x03FF
    dd 0x00000000
rm_thunk13_end:



; ============================================================================
; Higher-Half GDT (.data so TSS base can be written cleanly at runtime)
; ============================================================================
section .data
alignb 8
kernel_gdt_start:
    dq 0x0000000000000000           ; 0x00: Null
    ; 0x08: Ring 0 Code (Base=0, Limit=4GB, 32-bit, RX)
    dw 0xFFFF, 0x0000
    db 0x00, 10011010b, 11001111b, 0x00
    ; 0x10: Ring 0 Data (Base=0, Limit=4GB, 32-bit, RW)
    dw 0xFFFF, 0x0000
    db 0x00, 10010010b, 11001111b, 0x00
    ; 0x18: Ring 3 Code (Base=0, Limit=4GB, 32-bit, RX, DPL=3)
    dw 0xFFFF, 0x0000
    db 0x00, 11111010b, 11001111b, 0x00
    ; 0x20: Ring 3 Data (Base=0, Limit=4GB, 32-bit, RW, DPL=3)
    dw 0xFFFF, 0x0000
    db 0x00, 11110010b, 11001111b, 0x00
    ; 0x28: 32-bit TSS Descriptor (filled by tss_init)
gdt_tss_desc:
    dq 0x0000000000000000
    ; 0x30: 16-bit Code (Base=0, Limit=64KB, RX) for Real-Mode BIOS Thunk
    dw 0xFFFF, 0x0000
    db 0x00, 10011010b, 00000000b, 0x00
    ; 0x38: 16-bit Data (Base=0, Limit=64KB, RW) for Real-Mode BIOS Thunk
    dw 0xFFFF, 0x0000
    db 0x00, 10010010b, 00000000b, 0x00
kernel_gdt_end:

kernel_gdt_desc:
    dw kernel_gdt_end - kernel_gdt_start - 1
    dd kernel_gdt_start

; ============================================================================
; Page-Aligned Boot Page Directory, 8 Page Tables, TSS, and Kernel Stack
; ============================================================================
section .bss
global boot_page_dir
alignb 4096
boot_page_dir:
    resb 4096

alignb 4096
boot_page_tables:
    resb 32768                      ; 8 * 4096 bytes = covers 32 MB RAM

alignb 16
kernel_tss:
    resb 104                        ; 32-bit Task State Segment

alignb 16
kernel_stack_bottom:
    resb 16384                      ; 16 KB higher-half kernel stack
kernel_stack_top:

saved_esp:      resd 1
saved_cr3:      resd 1
saved_regs_ptr: resd 1
saved_gdtr:     resb 6
saved_idtr:     resb 6
saved_int13_cf: resd 1
saved_pic1:     resb 1
saved_pic2:     resb 1
