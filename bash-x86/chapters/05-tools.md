# Your Toolbox

You need four tools: `readelf` and `objdump` look at the file while it's asleep. `strace` and `gdb` watch it while it's awake.

| Question | Tool |
|---|---|
| What's inside this binary? | `readelf` |
| What does this function's code look like? | `objdump` |
| What is it asking the kernel? | `strace` |
| What's in memory *right now*? | `gdb` |

## `objdump`: reading code

```bash
objdump -d -M intel --no-show-raw-insn --disassemble=xmalloc /bin/bash
```

- `-d` means disassemble.
- `-M intel` picks Intel syntax. The default is AT&T, with its operands the other way round.
- `--disassemble=NAME` shows just one function.

That works on your stripped `/bin/bash`. Why? Because bash can load plugins (`enable -f`), and plugins need to find bash's functions by name. So about 1,760 functions are listed in the *dynamic* symbol table, which can't be stripped.

:::warn A stripped binary will lie to you
Functions marked `static` in C are **not** exported. When `objdump` meets one, it names it after the nearest symbol *before* it. In Chapter 2 you saw `do_redirections`. Look at what it calls in its loop:

`call a57f0 <redirection_error+0x340>`

That isn't inside `redirection_error`. It's a private function called `do_redirection_internal` that happens to sit after it. If you see a call to `name+0xsomething`, distrust the name.
:::

## `readelf`: reading structure

```bash
readelf -hW /bin/bash        # the header: what kind of file is this?
readelf -lW /bin/bash        # segments: what gets loaded where
readelf -SW /bin/bash        # sections: code, strings, data
readelf --dyn-syms -W /bin/bash | grep ' hash_'
```

Chapter 6 uses all of these.

## `strace`: reading conversations

```bash
strace -f -e trace=process bash -c 'ls | wc -l'
```

- `-f` follows children. With a shell, you **always** want it.
- `-e trace=...` filters. Handy groups are `process`, `file`, `desc` and `signal`.
- `-o file` writes to a file so the trace doesn't mix with the program's own output.
- `-y` shows what each file descriptor points to.

When two processes run at once, their lines interleave, and you'll see `<unfinished ...>` and `resumed`. That isn't an error. It's two processes talking over each other.

## `gdb`: stopping time

`gdb` is the big one. This is all you need for the book:

| Type | To |
|---|---|
| `break NAME` | stop when a function is entered |
| `run ARGS` | start the program |
| `bt` | show how we got here |
| `stepi` / `nexti` | run one instruction (nexti steps over calls) |
| `info registers` | show the registers |
| `x/8gx $rsp` | show 8 eight-byte values in hex, at `rsp` |
| `x/s ADDR` | show a string |
| `x/10i $rip` | show the next 10 instructions |
| `p *command` | print a C struct (debug build only) |
| `ptype /o struct command` | show the offset of every field |
| `finish` | run until this function returns |

### A first session

Use the debug build. From the project folder:

```console a first look at a live bash
$ gdb -q ./vendor/bash-5.3/bash
(gdb) set disassembly-flavor intel
(gdb) break execute_command_internal
(gdb) run --norc -c 'ls -l | wc -l > out'
Breakpoint 1, execute_command_internal (command=0x5555556bd1e0, ...)
(gdb) info registers rdi rsi rdx
rdi            0x5555556bd1e0
rsi            0x0
rdx            0xffffffff
(gdb) p command->type
$1 = cm_connection
```

There's the calling convention, live. `rdi` is the first argument, `command`. `rsi` is the second, `asynchronous`, which is 0. And `rdx` is `pipe_in`, which is -1, bash's way of saying "no pipe".

### Following forks

When bash forks, `gdb` has to pick a process to follow. It stays with the parent by default. Tell it otherwise:

```text
set follow-fork-mode child        follow the child
set detach-on-fork off            keep hold of both
```

## `icount`: a tool we made

Sometimes you want one exact number: how many instructions did that take? The file `labs/icount.c` is 30 lines long. It runs a program **one instruction at a time** with `ptrace` and counts.

```c
while (!WIFEXITED(st) && !WIFSIGNALED(st)) {
    int sig = WSTOPSIG(st);
    if (sig == SIGTRAP) sig = 0;         /* ours: do not deliver */
    if (ptrace(PTRACE_SINGLESTEP, pid, 0, sig) < 0) break;
    n++;
    waitpid(pid, &st, 0);
}
```

It's very slow, but the count covers every instruction the process runs in user mode. Try it:

```text
:                  723405 instructions
:; :               733620 instructions
:; : ; :           743608 instructions
```

So starting bash and doing nothing takes about 723,000 instructions. Each extra `:` adds about 10,000. Yet you saw in the preface that `:` is *three* instructions long. Where do the other ten thousand go? That question is Parts III and IV of this book.

:::deep What about `perf`?
`perf` reads counters inside the CPU, and is much faster than `icount`. Many systems, including this one, block it for normal users through `/proc/sys/kernel/perf_event_paranoid`. `icount` needs no special permission. If you do have access, `perf stat -e instructions:u bash -c :` should land in the same region as `icount`.
:::

:::recap
- `objdump` for code, `readelf` for layout, `strace` for syscalls, `gdb` for everything live.
- A symbol like `name+0x340` as a call target usually means a hidden `static` function.
- Use `strace -f` with shells, always.
:::

:::lab Find the biggest
Which five exported functions in `/bin/bash` are the largest? Try `readelf --dyn-syms -W /bin/bash | sort -k3 -n | tail`.
>>>
On bash 5.3.9 here: `execute_command_internal` (15,189 bytes), `yyparse` (11,576), `printf_builtin` (10,172), `rl_redisplay` (9,252) and `history_expand` (8,952). Executing, parsing, printf, redrawing your line, and `!!`.
:::

:::lab Catch an echo
In `gdb` with the debug build, break on `echo_builtin` and run `--norc -c 'echo one two'`. Print `list->word->word` and `list->next->word->word`.
>>>
You get `"one"` and `"two"`. The builtin is handed its arguments as a linked list, without its own name. Chapter 11 shows these structs in detail.
:::
