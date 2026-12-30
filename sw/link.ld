ENTRY(_start)
MEMORY { ram (rwx) : ORIGIN = 0x80000000, LENGTH = 128K }
SECTIONS
{
    .text   : { KEEP(*(.init)) *(.text*) *(.rodata*) *(.srodata*) } > ram
    .data   : { . = ALIGN(4); *(.data*) *(.sdata*) . = ALIGN(4); } > ram
    .bss (NOLOAD) : { . = ALIGN(4); _bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); _bss_end = .; } > ram
    _stack_top = ORIGIN(ram) + LENGTH(ram);
}
