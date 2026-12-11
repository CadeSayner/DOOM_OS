BITS 32
GLOBAL _start
EXTERN main
EXTERN exit

SECTION .text
_start:
    mov eax, [esp]
    lea edx, [esp+4]
    and esp, -16
    sub esp, 8
    push edx
    push eax
    call main
    add esp, 16
    sub esp, 12
    push eax
    call exit
