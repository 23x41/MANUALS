# Syscalls: Asking the Kernel

Your program can't open a file. It can't print. It can't even exit on its own. The CPU itself stops it.

Programs run in **ring 3**, the restricted mode. The kernel runs in **ring 0**, where everything is allowed. The only polite way across is to ask, and the way to ask is one instruction: `syscall`.

## The rules for asking

| Put this | Here |
|---|---|
| which service you want | `rax` |
| arguments 1 to 6 | `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9` |
| the answer comes back in | `rax` |

It's almost the normal calling convention, with two differences:

- The 4th argument is in **`r10`**, not `rcx`. The `syscall` instruction overwrites `rcx` with your return address and `r11` with your flags.
- Errors come back as small negative numbers. `-2` means error 2, `ENOENT`, "no such file".

## Hello, with no library at all

```file path=labs/hello.asm lang=nasm
```

```console build and run it
$ nasm -felf64 hello.asm && ld -o hello hello.o && ./hello
hi from ring 3
```

There's no `main`, no `printf`, no libc. Two questions to the kernel, "write this" and "stop me", and that's a complete program.

## What libc adds

Normally you call `execve()` or `read()` in C and glibc does the `syscall` for you. Here is glibc's whole `execve`:

```asm src=libc fn=execve
0: 0x3b is 59, the number for `execve`
5: into the kernel we go
7: is the result in the range -4095 to -1?
d: then it's an error
f: otherwise return it. (For `execve`, this line is never reached!)
10: find where this thread's `errno` lives
17: turn -2 into 2
19: `errno = 2`
1c: and return -1, the C way
```

The arguments never move. The C function and the syscall use the same registers for the first three arguments, so libc has nothing to do but load the number.

That strange comparison at `+7` is an *unsigned* compare with -4095. As unsigned numbers, -1 to -4095 are the very largest values there are. One comparison covers all possible errors.

:::tip Why does `execve` never reach `ret`?
If it works, the program that called it no longer exists. Its memory has been replaced by the new program. `execve` only returns when it *fails*.
:::

## The syscalls a shell lives on

A shell needs surprisingly few. Nearly everything in Part IV is built from these:

| Number | Name | In bash, it's how you... |
|---|---|---|
| 0 | `read` | read what you typed, or a script |
| 1 | `write` | print with `echo` |
| 22 / 293 | `pipe` / `pipe2` | build <code>&#124;</code> |
| 33 | `dup2` | redirect anything |
| 56 | `clone` | make a child process (libc's `fork` uses it) |
| 59 | `execve` | become another program |
| 61 | `wait4` | find out how a command ended |
| 80 | `chdir` | `cd` |
| 109 | `setpgid` | put a job in its own group |
| 257 | `openat` | open the file after `>` |

## Watching it happen

`strace` prints every syscall a program makes. Here's the heart of `bash -c 'echo hi > f'`:

```text
openat(AT_FDCWD, "f", O_WRONLY|O_CREAT|O_TRUNC, 0666) = 3
fcntl(1, F_DUPFD, 10)                   = 10
fcntl(10, F_SETFD, FD_CLOEXEC)          = 0
dup2(3, 1)                              = 1
close(3)                                = 0
write(1, "hi\n", 3)                     = 3
dup2(10, 1)                             = 1
close(10)                               = 0
```

You can nearly read it as English. We'll explain every line in Chapter 17.

## What a syscall costs

Crossing into the kernel isn't free. The CPU has to switch modes, save your registers, and do some security work on the way. Here's the simplest syscall there is, `getppid`, timed a million times on this machine (`labs/forkcost.c`):

```text
getppid syscall      0.1403 us        503 ticks
```

About 140 nanoseconds. In that time, the CPU could have run over a thousand ordinary instructions. Keep that number in mind for the next time you see a program reading its input **one byte at a time**. Bash does exactly that in some loops, and Chapter 21 shows what it costs.

:::deep The vDSO: syscalls that aren't
Some questions are asked so often that the kernel puts the answer in your own memory. Every process has a small mapped region called `[vdso]` containing real code, provided by the kernel, that can read the clock without crossing into ring 0. You'll see it in the memory map in Chapter 6.
:::

:::recap
- `syscall` is the only normal door into the kernel.
- The number goes in `rax`; arguments go in `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9`.
- Negative results from -1 to -4095 are errors.
- One trip costs about 140 ns here.
:::

:::lab Exit with style
Change `hello.asm` to exit with status 42. Check it with `echo $?`.
>>>
Replace `xor edi, edi` with `mov edi, 42`. The exit status is the first argument of syscall 60.
:::

:::lab Break it on purpose
In `hello.asm`, change the file descriptor from 1 to 99 and run it under `strace`. What does `write` return, and what's in `rax`?
>>>
`strace` shows `write(99, ...) = -1 EBADF (Bad file descriptor)`. The register `rax` really holds -9, because `EBADF` is error 9. `strace` shows the friendlier C version.
:::

:::lab Which does more?
Compare `strace -c /bin/true` with `strace -c /bin/bash -c :`. Which syscall does bash make most often, and why would a shell start that way?
>>>
Here bash makes 99 calls. `rt_sigaction` (setting up signal handling) and `mmap` (loading libraries) tie for first place with 14 each, then `openat` with 13. Your counts may differ a little.
:::
