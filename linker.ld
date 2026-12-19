OUTPUT_FORMAT("binary")
ENTRY(_start)

KERNEL_VIRT_BASE = 0xC0000000;

SECTIONS
{
    /* Bootstrap code runs at physical 0x00010000 before paging is enabled */
    . = 0x00010000;

    .boot : ALIGN(16)
    {
        *(.text.boot)
    }

    /* Higher-Half Kernel starts at VMA 0xC0011000, LMA 0x00011000 */
    . = KERNEL_VIRT_BASE + 0x00011000;

    .text ALIGN(4096) : AT(ADDR(.text) - KERNEL_VIRT_BASE)
    {
        *(.text*)
    }

    .rodata ALIGN(16) : AT(ADDR(.rodata) - KERNEL_VIRT_BASE)
    {
        *(.rodata*)
    }

    .data ALIGN(16) : AT(ADDR(.data) - KERNEL_VIRT_BASE)
    {
        *(.data*)
    }

    /* Place .bss above the 0xA0000..0xFFFFF VGA/BIOS hole (physical 0x00100000+) */
    . = KERNEL_VIRT_BASE + 0x00100000;

    .bss (NOLOAD) : AT(ADDR(.bss) - KERNEL_VIRT_BASE)
    {
        _bss_start = .;
        *(COMMON)
        *(.bss*)
        _bss_end = .;
    }

    _kernel_end = .;

    /DISCARD/ :
    {
        *(.comment*)
        *(.note*)
        *(.eh_frame*)
        *(.fbctinf*)
        *(.ctors*)
        *(.dtors*)
        *(.gnu*)
    }
}
