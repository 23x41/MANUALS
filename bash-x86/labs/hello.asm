; hello.asm - talk to the kernel with no libc at all
global _start
section .rodata
msg:    db  "hi from ring 3", 10
len     equ $ - msg
section .text
_start:
        mov     eax, 1          ; syscall 1 = write
        mov     edi, 1          ; fd 1 = stdout
        lea     rsi, [rel msg]  ; buffer
        mov     edx, len        ; byte count
        syscall
        mov     eax, 60         ; syscall 60 = exit
        xor     edi, edi        ; status 0
        syscall
