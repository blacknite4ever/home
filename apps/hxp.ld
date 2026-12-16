OUTPUT_FORMAT("binary")
ENTRY(_start)

SECTIONS
{
    /* 32-byte on-disk header immediately precedes 0x00400000 in the flat binary */
    . = 0x003FFFE0;
    .hxp_header :
    {
        KEEP(*(.hxp_header))
    }

    /* Ring 3 payload mapped at virtual 0x00400000 */
    . = 0x00400000;
    _code_start = .;

    .text : ALIGN(16)
    {
        *(.text.start)
        *(.text*)
    }
    _code_end = .;

    .rodata : ALIGN(16)
    {
        *(.rodata*)
    }

    .data : ALIGN(16)
    {
        *(.data*)
    }
    _data_end = .;

    .bss (NOLOAD) : ALIGN(16)
    {
        _bss_start = .;
        *(COMMON)
        *(.bss*)
        _bss_end = .;
    }

    _hxp_code_size = _code_end - _code_start;
    _hxp_data_size = _data_end - _code_end;
    _hxp_bss_size  = _bss_end - _data_end;
}
