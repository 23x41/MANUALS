# Write a Shell in Assembly

We've read bash's machine code for 22 chapters. Now we write our own. `nsh` is a working shell in 310 lines of NASM, with no libc and no C at all. It does external commands, arguments, pipes of any length, `<` and `>`, `cd` and `exit`.

```console build it and try it
$ cd labs && nasm -felf64 nsh.asm && ld -o nsh nsh.o && ./nsh
nsh> ls /usr/bin | wc -l
4788
nsh> echo a b c>zz
nsh> cat<zz|tr a-z A-Z
A B C
nsh> cd /
nsh> pwd
/
nsh> exit
```

Every idea in it comes from a chapter you've read. The whole file is in `labs/nsh.asm`. We'll go through the interesting parts.

## Starting up

There's no `main`, so nobody hands us `argc`. We take it from the stack layout in Chapter 8:

```file path=labs/nsh.asm lines=42-58 lang=nasm
```

`[rsp]` is `argc`. Skip that (8 bytes), skip `argc` pointers, skip a NULL (8 more), and you're at the environment. We only need it to pass on to `execve`.

Then the prompt, and a line of input. We write the prompt to fd **2**, so that redirecting the shell's output doesn't catch it. Bash does the same.

## The plan for registers

With no compiler, we have to do the juggling. I picked callee-saved registers for anything that has to last, out of habit, and because the `syscall` instruction destroys only `rax`, `rcx` and `r11`:

| Register | Holds |
|---|---|
| `rbx` | where we are in the input line |
| `r12d` | the read end of the previous pipe, or -1 |
| `r13d` | how many children to wait for |
| `r14d` | what ended this command: <code>&#124;</code> or 0 |

`r12d` is the same variable as `prev` in bash's `execute_pipeline`.

## The parser

Bash builds a tree. We cheat: parse one command, run it, then parse the next. There's no copying either. We write a 0 byte over the end of each word, *inside the input line*, and point `argv` straight at it:

```stack
line | e c h o ␣ a ␣ b \n | what was typed | 2
line | e c h o 0 a 0 b 0 | after parsing | 1
argv | &line[0], &line[5], &line[7], NULL | three pointers into it | 5
```

```file path=labs/nsh.asm lines=237-289 lang=nasm
```

The subtle part is `.cut`. In `cat<zz`, the `<` ends the word *and* means something itself. Once we've written a 0 over it, it's gone from memory. But its value is still in `eax`, so we jump to `.delim` and deal with it there.

`r8` is "where does the next word go?" It's normally 0, meaning "into `argv`". After a `<` or `>` it holds the address of `infile` or `outfile`.

## Running it

Here's the middle of the main loop:

```file path=labs/nsh.asm lines=73-106 lang=nasm
```

Compare that with Chapter 17. Make a pipe if there's another command coming. Fork. In the parent, close the old read end and the new write end, and keep the new read end for the next stage. When there are no more stages, wait for everyone.

Miss out one `close_fd` here and `ls | wc -l` hangs forever. Try it! (Lab 23.2.)

## The child

```file path=labs/nsh.asm lines=113-140 lang=nasm
```

Pipes first, then files, so that `<` and `>` win over the pipe, just as in bash. And there's 577, from Chapter 11: `O_WRONLY|O_CREAT|O_TRUNC`.

Next, find the program and become it:

```file path=labs/nsh.asm lines=141-176 lang=nasm
```

`lodsb` and `stosb` are old x86 string instructions. `lodsb` loads a byte from `[rsi]` and moves `rsi` along. `stosb` stores a byte at `[rdi]` and moves `rdi` along. They make a neat little `strcpy`.

After the `execve` there's no check for errors. If the next line runs at all, it failed.

## `cd` has to be a builtin

```file path=labs/nsh.asm lines=292-310 lang=nasm
```

The current directory belongs to a process. If `cd` were a separate program, it would change *its own* directory and then exit, and the shell would be exactly where it was. The same goes for `exit`.

`cmp dword [rdi], 'exit'` compares four characters in one instruction. NASM packs the letters into a number in the same little-endian order as memory.

## How does it compare?

Start it, give it `exit`, and time the whole thing:

```bars
bash `--norc` | 0.85 | 0.85 ms
nsh | 0.19 | 0.19 ms
```

Most of those 0.19 ms are the kernel creating and destroying a process. In user mode, the difference is absurd:

| | nsh | bash |
|---|---|---|
| Machine code | 918 bytes | 887,173 bytes |
| Instructions to start and quit | 174 | about 720,000 |
| Libraries | 0 | 2 |

That's not really a fair fight. `nsh` has no variables, no quotes, no globs, no loops, no job control, no history and no line editing. It only looks in `/usr/bin`. Those 720,000 instructions are paying for things you use every day.

But the *core* of a shell is the part they share: read, parse, fork, plug in the pipes, exec, wait. You've now seen it at both ends of the scale.

:::recap
- A shell is a loop around `fork`, `dup2`, `execve` and `wait4`.
- You can write one in 918 bytes of machine code.
- You can read all of it.
:::

:::lab Add a builtin
Make `nsh` support a `pid` command that... wait, printing a number needs a conversion routine. Start smaller: add `:`, which does nothing. Then try `pid`.
>>>
In `builtin`, before `.no`, compare `word [rdi]` with `':'` (the character and its 0 byte together make a 16-bit 0x003a), and jump to `.yes` if it matches. For `pid`, call syscall 39 (`getpid`), then divide by 10 again and again with `div`, storing `remainder + '0'` backwards into a buffer.
:::

:::lab Break a pipe
Comment out the two lines after `.fork` that close `[fds+4]` in the parent. Then run `ls | wc -l`. What happens? Use `ls -l /proc/PID/fd` from another terminal to see why.
>>>
`wc` never finishes. The shell itself still has the write end open, so `wc` never sees end-of-file, and the shell is waiting for `wc`. It's a deadlock. Press Ctrl-C to get out.
:::

:::lab Append
Add support for `>>`. Which `open` flag do you need instead of `O_TRUNC`?
>>>
`O_APPEND`, which is 1024 (octal 02000), so the flags become 1 + 64 + 1024 = 1089. In `.ot`, check whether the next byte is also `>`, skip it if so, and set a variable for the child to look at.
:::

:::lab Exit status
Make `nsh` remember the last exit status and quit with it, like bash does. Where is the status, and how do you unpack it?
>>>
`wait4` writes it to `[status]`. If the low 7 bits are 0, the exit code is `(status >> 8) & 0xff`. Otherwise use 128 + the low 7 bits. That's exactly what `process_exit_status` did in Chapter 18.
:::

## Where to go next

- **Read the source.** Start with `execute_cmd.c`. You know its shape now.
- **Try another shell.** `dash` is small, fast and well written.
- **Go down a level.** Read how Linux implements `execve`, in `fs/exec.c`.
- **Go up a level.** Run your own scripts under `strace -f` and see what they really do.

You started with a `$` and a blinking cursor. Now you know what's behind it.

```text
$ exit
```
