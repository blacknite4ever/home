[BITS 32]
section .text

global idt_load
global get_stub_addr
global get_syscall_stub_addr
global get_cr2
global get_cr3
global load_cr3
global invlpg_addr
extern isr_handler
extern irq_handler
extern syscall_handler

; void idt_load(uint32_t idtr_ptr)
idt_load:
    mov eax, [esp + 4]
    lidt [eax]
    ret

; uint32_t get_stub_addr(uint32_t index) [0..47]
get_stub_addr:
    mov eax, [esp + 4]
    mov eax, [idt_stub_table + eax * 4]
    ret

; uint32_t get_syscall_stub_addr(void) - Returns INT 0x80 handler address
get_syscall_stub_addr:
    mov eax, isr128
    ret

; uint32_t get_cr2(void)
get_cr2:
    mov eax, cr2
    ret

; uint32_t get_cr3(void)
get_cr3:
    mov eax, cr3
    ret

; void load_cr3(uint32_t pd_phys)
load_cr3:
    mov eax, [esp + 4]
    mov cr3, eax
    ret

; void invlpg_addr(uint32_t virt_addr)
invlpg_addr:
    mov eax, [esp + 4]
    invlpg [eax]
    ret

%macro ISR_NOERRCODE 1
isr%1:
    push dword 0
    push dword %1
    jmp isr_common_stub
%endmacro

%macro ISR_ERRCODE 1
isr%1:
    push dword %1
    jmp isr_common_stub
%endmacro

%macro IRQ_STUB 2
irq%1:
    push dword 0
    push dword %2
    jmp irq_common_stub
%endmacro

; CPU Exceptions 0..31
ISR_NOERRCODE 0
ISR_NOERRCODE 1
ISR_NOERRCODE 2
ISR_NOERRCODE 3
ISR_NOERRCODE 4
ISR_NOERRCODE 5
ISR_NOERRCODE 6
ISR_NOERRCODE 7
ISR_ERRCODE   8
ISR_NOERRCODE 9
ISR_ERRCODE   10
ISR_ERRCODE   11
ISR_ERRCODE   12
ISR_ERRCODE   13
ISR_ERRCODE   14
ISR_NOERRCODE 15
ISR_NOERRCODE 16
ISR_ERRCODE   17
ISR_NOERRCODE 18
ISR_NOERRCODE 19
ISR_NOERRCODE 20
ISR_NOERRCODE 21
ISR_NOERRCODE 22
ISR_NOERRCODE 23
ISR_NOERRCODE 24
ISR_NOERRCODE 25
ISR_NOERRCODE 26
ISR_NOERRCODE 27
ISR_NOERRCODE 28
ISR_NOERRCODE 29
ISR_NOERRCODE 30
ISR_NOERRCODE 31

; Hardware IRQs 0..15 (Remapped to IDT 32..47)
IRQ_STUB 0,  32
IRQ_STUB 1,  33
IRQ_STUB 2,  34
IRQ_STUB 3,  35
IRQ_STUB 4,  36
IRQ_STUB 5,  37
IRQ_STUB 6,  38
IRQ_STUB 7,  39
IRQ_STUB 8,  40
IRQ_STUB 9,  41
IRQ_STUB 10, 42
IRQ_STUB 11, 43
IRQ_STUB 12, 44
IRQ_STUB 13, 45
IRQ_STUB 14, 46
IRQ_STUB 15, 47

; Software Syscall Gate (INT 0x80 -> Vector 128)
isr128:
    push dword 0
    push dword 128
    jmp syscall_common_stub

; Common CPU Exception Dispatcher (supports Ring 3 fault recovery via returned ESP)
isr_common_stub:
    pusha
    push ds
    push es
    push fs
    push gs

    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    push esp
    call isr_handler
    add esp, 4

    mov esp, eax

    pop gs
    pop fs
    pop es
    pop ds
    popa
    add esp, 8
    iret

; Common Hardware IRQ Dispatcher with Preemptive Context Switch
irq_common_stub:
    pusha
    push ds
    push es
    push fs
    push gs

    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    push esp
    call irq_handler
    add esp, 4

    mov esp, eax

    pop gs
    pop fs
    pop es
    pop ds
    popa
    add esp, 8
    iret

; Common Ring 3 Syscall Dispatcher (INT 0x80)
syscall_common_stub:
    pusha
    push ds
    push es
    push fs
    push gs

    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    push esp
    call syscall_handler
    add esp, 4

    mov esp, eax

    pop gs
    pop fs
    pop es
    pop ds
    popa
    add esp, 8
    iret

section .rodata
align 4
idt_stub_table:
    dd isr0,  isr1,  isr2,  isr3,  isr4,  isr5,  isr6,  isr7
    dd isr8,  isr9,  isr10, isr11, isr12, isr13, isr14, isr15
    dd isr16, isr17, isr18, isr19, isr20, isr21, isr22, isr23
    dd isr24, isr25, isr26, isr27, isr28, isr29, isr30, isr31
    dd irq0,  irq1,  irq2,  irq3,  irq4,  irq5,  irq6,  irq7
    dd irq8,  irq9,  irq10, irq11, irq12, irq13, irq14, irq15
