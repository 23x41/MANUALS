# The Loader, the PLT and the GOT

When you run bash, bash isn't the first thing that runs. A small program called `ld-linux-x86-64.so.2`, the **dynamic loader**, goes first. Its job is to find libc and wire bash up to it.

## Who asked for it?

Bash did. The file contains a request:

```text
INTERP   [Requesting program interpreter: /lib64/ld-linux-x86-64.so.2]
```

So when the kernel runs `/bin/bash`, it maps *two* files, bash and the loader, and starts the loader. In `strace` you can watch the loader open `/etc/ld.so.cache` (a list of where libraries live), then map `libtinfo` and `libc`.

## The wiring problem

Bash calls `fork`. But `fork` lives in libc, and libc lands at a random address. When bash was compiled, nobody knew that address.

The answer uses two tables:

- **The GOT** (Global Offset Table) is an array of addresses, in writable memory. The loader fills it in.
- **The PLT** (Procedure Linkage Table) is a row of tiny code stubs. Each one jumps to whatever address is in its GOT slot.

```dot
call[label="make_child\ncall fork@plt"];plt[label="PLT stub\njmp [GOT slot]"];got[label="GOT slot\n0x7f...",fillcolor="#4b3a80"];libc[label="libc\nfork()",fillcolor="#15533a"];call->plt->libc;plt->got[style=dashed,label="reads"];{rank=same;plt;got}
```

Here's the real stub for `fork` in your bash:

```asm src=sys fn=0x31de0 from=0 to=0x10 title=fork@plt
0: jump to the address stored in `fork`'s GOT slot
6: leftover from lazy binding: "I am import number 0xdb"
b: leftover: go and ask the loader to look it up
```

One memory read and one jump. That's the whole price of calling into a library.

## Lazy or eager?

Those last two lines are history. Once, the loader filled GOT slots *lazily*: the first call to `fork` went the long way round and looked up the name, and later calls went straight there. It made programs start faster.

Debian builds bash differently:

```text
FLAGS     BIND_NOW
FLAGS_1   Flags: NOW PIE
GNU_RELRO 0x145850
```

`BIND_NOW` means "fill in every slot before starting". `RELRO` means "then make that memory read-only". So the two leftover instructions never run.

:::tip Why give up the faster start?
A writable table of code addresses is a gift to an attacker. Overwrite `free`'s slot, and the next `free()` runs *your* code. With everything resolved up front, the table can be locked before `main` begins. You saw the locked region in Chapter 6's memory map: `r--p`, just below `.data`.
:::

## How much work is it?

Bash's file lists what needs fixing up:

| Type of fix | Count | Meaning |
|---|---|---|
| `RELATIVE` | 2,455 | a pointer inside bash: just add the load address |
| `JUMP_SLOT` | 229 | a libc function: look the name up |
| `COPY` + `GLOB_DAT` | 12 | shared variables such as `stdout` |

`RELATIVE` fixes are simple additions. Each `JUMP_SLOT` needs a search by name through the libraries' symbol tables. And the loader can time itself:

```console
$ LD_DEBUG=statistics bash --norc -c :
  total startup time in dynamic loader: 134974 cycles
            time needed for relocation: 41054 cycles (30.4%)
                 number of relocations: 536
        number of relative relocations: 3958
           time needed to load objects: 35704 cycles (26.4%)
```

(That counts all the libraries, not just bash.) 135,000 ticks is under 40 microseconds on this machine. It's a small cost, but **every program you run from a script pays its own version of it**.

## The list of 229

The functions bash imports are a good summary of what a shell *is*. A taste:

| Theme | Imports |
|---|---|
| Processes | `fork`, `execve`, `waitpid`, `kill`, `setpgid` |
| Plumbing | `pipe`, `dup2`, `close`, `open` |
| Signals | `sigaction`, `sigprocmask`, `killpg` |
| Terminal | `tcsetpgrp`, `tcgetattr`, `tcsetattr`, `ioctl` |
| Memory | `malloc`, `realloc`, `free` |
| Text | `strcmp`, `strlen`, `mbrtowc`, `iswctype` |

`malloc` is on that list. That's worth knowing: bash ships with its own `malloc`, but Debian's build uses glibc's instead. More in Chapter 20.

:::recap
- The loader runs before bash, finds the libraries and fills in the GOT.
- A library call is `call stub`, then `jmp [slot]`.
- Debian resolves everything at startup, then locks the table.
- Every external command a script runs pays the loader's cost again.
:::

:::lab Print the wiring
Run `LD_DEBUG=bindings bash --norc -c : 2>&1 | grep fork`. Which file is bound to which?
>>>
You'll see a line like `binding file bash [0] to .../libc.so.6 [0]: normal symbol` followed by the name `fork. That's the loader filling in the slot we looked at.
:::

:::lab Follow the slot
In `gdb` on `/bin/bash`, use `break main`, `run --norc -c :`, then `x/i 'fork@plt'`. Take the address in the comment and print it with `x/a ADDRESS`. Where does it point?
>>>
Into libc, at `fork`. It's filled in before `main`, because of `BIND_NOW`.
:::

:::lab Who needs libtinfo?
Run `readelf --dyn-syms -W /bin/bash | grep -E ' UND .*(tget|tput)'`. What do those functions do, and which part of bash calls them?
>>>
`tgetent`, `tgetstr`, `tgoto`, `tputs` and friends look up and send terminal control codes: move the cursor, clear to the end of the line. Readline, the line editor, uses them.
:::
