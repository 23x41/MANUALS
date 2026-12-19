; nsh.asm - a tiny shell in pure x86-64 assembly. No libc.
;   nasm -felf64 nsh.asm && ld -o nsh nsh.o && ./nsh
; Supports: external commands, args, pipes, < and > redirection, cd, exit.
; Commands without a slash are looked up in /usr/bin.
default rel
global _start

SYS_read    equ 0
SYS_write   equ 1
SYS_open    equ 2
SYS_close   equ 3
SYS_pipe    equ 22
SYS_dup2    equ 33
SYS_fork    equ 57
SYS_execve  equ 59
SYS_exit    equ 60
SYS_wait4   equ 61
SYS_chdir   equ 80
LINE_MAX    equ 4096
ARG_MAX     equ 64

section .rodata
prompt: db  "nsh> "
plen    equ $ - prompt
bindir: db  "/usr/bin/", 0
enoent: db  "nsh: command not found", 10
elen    equ $ - enoent
eopen:  db  "nsh: cannot open file", 10
olen    equ $ - eopen

section .bss
line:   resb LINE_MAX
path:   resb LINE_MAX + 16
argv:   resq ARG_MAX + 1
infile: resq 1
outfile:resq 1
envp:   resq 1
fds:    resd 2
status: resd 1

section .text
_start:
        mov     rax, [rsp]              ; argc
        lea     rax, [rsp + rax*8 + 16] ; skip argc, argv[], NULL
        mov     [envp], rax

; ---- the read-parse-execute loop ------------------------------------
repl:
        mov     eax, SYS_write
        mov     edi, 2
        lea     rsi, [prompt]
        mov     edx, plen
        syscall
        call    read_line               ; rax = length, 0 on EOF
        test    rax, rax
        jz      quit
        lea     rbx, [line]             ; rbx = parse cursor
        mov     r12d, -1                ; r12 = read end of previous pipe
        xor     r13d, r13d              ; r13 = children to wait for

.stage: call    parse                   ; fills argv; eax = the delimiter
        mov     r14d, eax               ; '|' or 0
        cmp     qword [argv], 0
        je      .reap                   ; empty stage: stop here
        cmp     r14d, '|'
        je      .spawn
        test    r13d, r13d
        jnz     .spawn                  ; builtins only when not in a pipe
        call    builtin                 ; eax = 1 if it handled it
        test    eax, eax
        jnz     .reap

.spawn: mov     dword [fds+4], -1
        cmp     r14d, '|'
        jne     .fork
        mov     eax, SYS_pipe
        lea     rdi, [fds]
        syscall
.fork:  mov     eax, SYS_fork
        syscall
        test    eax, eax
        js      .reap
        jz      child
        inc     r13d
        mov     edi, r12d               ; parent: drop the old read end
        call    close_fd
        mov     edi, [fds+4]            ; ...and the new write end
        call    close_fd
        mov     r12d, -1
        cmp     r14d, '|'
        jne     .reap
        mov     r12d, [fds]             ; next stage reads from here
        jmp     .stage

.reap:  mov     edi, r12d
        call    close_fd
.wait:  test    r13d, r13d
        jz      repl
        mov     eax, SYS_wait4
        mov     rdi, -1
        lea     rsi, [status]
        xor     edx, edx
        xor     r10d, r10d
        syscall
        dec     r13d
        jmp     .wait

quit:   xor     edi, edi
exit:   mov     eax, SYS_exit
        syscall

; ---- child: wire up fds 0 and 1, then become the program ------------
child:
        cmp     r12d, -1
        je      .out
        mov     edi, r12d
        xor     esi, esi
        call    move_fd
.out:   cmp     r14d, '|'
        jne     .files
        mov     edi, [fds]
        call    close_fd
        mov     edi, [fds+4]
        mov     esi, 1
        call    move_fd
.files: mov     rdi, [infile]
        test    rdi, rdi
        jz      .o2
        xor     esi, esi                ; O_RDONLY
        xor     edx, edx
        xor     r15d, r15d              ; target fd 0
        call    open_to
.o2:    mov     rdi, [outfile]
        test    rdi, rdi
        jz      .exec
        mov     esi, 577                ; O_WRONLY|O_CREAT|O_TRUNC
        mov     edx, 0o666
        mov     r15d, 1                 ; target fd 1
        call    open_to

.exec:  mov     rsi, [argv]
        mov     rdi, rsi
.slash: mov     al, [rdi]               ; does the name contain '/'?
        inc     rdi
        cmp     al, '/'
        je      .direct
        test    al, al
        jnz     .slash
        lea     rdi, [path]             ; no: build /usr/bin/NAME
        lea     rcx, [bindir]
.cp1:   mov     al, [rcx]
        test    al, al
        jz      .cp2
        mov     [rdi], al
        inc     rcx
        inc     rdi
        jmp     .cp1
.cp2:   lodsb                           ; al = [rsi], rsi++
        stosb                           ; [rdi] = al, rdi++
        test    al, al
        jnz     .cp2
        lea     rdi, [path]
        jmp     .go
.direct:mov     rdi, rsi
.go:    lea     rsi, [argv]
        mov     rdx, [envp]
        mov     eax, SYS_execve
        syscall                         ; returns only on failure
        mov     eax, SYS_write
        mov     edi, 2
        lea     rsi, [enoent]
        mov     edx, elen
        syscall
        mov     edi, 127
        jmp     exit

; open rdi with flags esi, mode edx; install it as fd r15d
open_to:
        mov     eax, SYS_open
        syscall
        test    eax, eax
        js      .bad
        mov     edi, eax
        mov     esi, r15d
        jmp     move_fd
.bad:   mov     eax, SYS_write
        mov     edi, 2
        lea     rsi, [eopen]
        mov     edx, olen
        syscall
        mov     edi, 1
        jmp     exit

; dup2(edi, esi) then close(edi). No-op if they are already equal.
move_fd:
        cmp     edi, esi
        je      .done
        mov     eax, SYS_dup2
        syscall
        jmp     close_fd                ; rdi survives a syscall
.done:  ret

; close(edi) unless it is -1
close_fd:
        cmp     edi, -1
        je      .done
        mov     eax, SYS_close
        syscall
.done:  ret

; ---- read one line, a byte at a time, NUL-terminated ----------------
read_line:
        push    rbx
        lea     rbx, [line]
.next:  xor     eax, eax                ; SYS_read
        xor     edi, edi
        mov     rsi, rbx
        mov     edx, 1
        syscall
        cmp     rax, 1
        jne     .end
        inc     rbx
        cmp     byte [rbx-1], 10
        je      .end
        lea     rax, [line + LINE_MAX - 1]
        cmp     rbx, rax
        jb      .next
.end:   mov     byte [rbx], 0
        lea     rax, [line]
        sub     rbx, rax
        mov     rax, rbx
        pop     rbx
        ret

; ---- parse one pipeline stage from rbx ------------------------------
; Fills argv/infile/outfile, advances rbx, returns delimiter in eax.
parse:
        xor     ecx, ecx                ; argument count
        xor     r8d, r8d                ; where the next word goes
        mov     [infile], r8
        mov     [outfile], r8
.skip:  movzx   eax, byte [rbx]
        test    eax, eax
        jz      .done
        inc     rbx
        cmp     eax, ' '
        jbe     .skip
.delim: cmp     eax, '|'                ; rbx is already past this byte
        je      .done
        cmp     eax, '<'
        je      .in
        cmp     eax, '>'
        je      .ot
        lea     r9, [rbx-1]             ; a word starts here
        test    r8, r8
        jnz     .redir
        cmp     ecx, ARG_MAX
        jae     .scan
        lea     rdx, [argv]
        mov     [rdx + rcx*8], r9
        inc     ecx
        jmp     .scan
.redir: mov     [r8], r9
        xor     r8d, r8d
.scan:  movzx   eax, byte [rbx]         ; find the end of the word
        cmp     eax, ' '
        jbe     .cut
        cmp     eax, '|'
        je      .cut
        cmp     eax, '<'
        je      .cut
        cmp     eax, '>'
        je      .cut
        inc     rbx
        jmp     .scan
.cut:   mov     byte [rbx], 0           ; terminate the word in place
        test    eax, eax
        jz      .done
        inc     rbx
        cmp     eax, ' '
        jbe     .skip
        jmp     .delim                  ; the byte we overwrote matters
.in:    lea     r8, [infile]
        jmp     .skip
.ot:    lea     r8, [outfile]
        jmp     .skip
.done:  lea     rdx, [argv]
        mov     qword [rdx + rcx*8], 0
        ret

; ---- cd and exit: must run in the shell itself ----------------------
builtin:
        mov     rdi, [argv]
        cmp     dword [rdi], 'exit'
        jne     .cd
        cmp     byte [rdi+4], 0
        je      quit
.cd:    cmp     word [rdi], 'cd'
        jne     .no
        cmp     byte [rdi+2], 0
        jne     .no
        mov     rdi, [argv+8]
        test    rdi, rdi
        jz      .yes
        mov     eax, SYS_chdir
        syscall
.yes:   mov     eax, 1
        ret
.no:    xor     eax, eax
        ret
