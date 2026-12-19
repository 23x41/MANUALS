# Inside /bin/bash: the ELF File

`/bin/bash` is a file of about 1.4 million bytes. Before a single instruction runs, the kernel has to know which bytes are code, which are data, and where to start. That information is in the file itself, in a format called **ELF**.

## The first 64 bytes

```console
$ readelf -hW /bin/bash
  Magic:   7f 45 4c 46 02 01 01 00 00 00 00 00 00 00 00 00
  Class:                             ELF64
  Type:                              DYN (Position-Independent Executable file)
  Machine:                           Advanced Micro Devices X86-64
  Entry point address:               0x33820
  Number of program headers:         14
  Number of section headers:         29
```

`7f 45 4c 46` is the byte 0x7f followed by the letters `ELF`. When you run a file, the kernel reads the first few bytes to decide what to do. `\x7fELF` means a program. `#!` means a script. Anything else is refused, and Chapter 16 shows the sneaky thing bash does about that.

Two more lines matter here:

- **Entry point `0x33820`** is where execution begins. It isn't `main`. Chapter 8 goes there.
- **Position-Independent** means the file can be loaded at any address. All the addresses inside it are really offsets from wherever it lands.

## Two ways to slice the same file

ELF describes its contents twice. **Sections** are for tools like `objdump`. **Segments** are for the kernel, which only cares about what to map and with which permissions.

| Section | Size in bytes | What's in it |
|---|---|---|
| `.text` | 887,173 | the machine code |
| `.rodata` | 111,564 | constants: messages, jump tables |
| `.eh_frame` | 104,856 | how to unwind the stack |
| `.dynsym` + `.dynstr` | 108,277 | names of exported functions |
| `.rela.dyn` + `.rela.plt` | 64,704 | addresses to patch at load time |
| `.data.rel.ro` + `.got` | 13,720 | pointers, read-only after loading |
| `.data` | 34,980 | variables with a starting value |
| `.bss` | 47,088 | variables that start at zero |

:::tip `.bss` is free
`.bss` takes up no room in the file. Why store 47,000 zeros? The header just says "give me this much zeroed memory".
:::

The kernel sees four loadable segments:

```stack
0x000000 | R    headers, symbols | read only | 2
0x031000 | R E  code | read and **execute**, never write | 1
0x10b000 | R    constants | read only | 2
0x145850 | RW   data, bss | read and write, never execute | 4
```

Look at the permissions. No segment is both writable *and* executable. If an attacker manages to write bytes into memory, the CPU refuses to run them. This rule is called **W^X**, "write xor execute".

## The memory map of a running bash

Now load it. Here's the debug build's address space from `gdb`, tidied up:

```text
0x555555554000  r--p  bash        headers and symbols
0x555555585000  r-xp  bash        .text
0x55555565b000  r--p  bash        .rodata
0x555555692000  r--p  bash        .got and friends, now locked
0x555555696000  rw-p  bash        .data
0x55555569f000  rw-p              .bss
0x5555556ab000  rw-p  [heap]      malloc's territory

0x7ffff7d60000  r--p  libc.so.6
0x7ffff7d88000  r-xp  libc.so.6   the C library's code
0x7ffff7f56000  r--p  libtinfo.so.6.6
0x7ffff7fc4000  r-xp  [vdso]      code lent to us by the kernel
0x7ffff7fc7000  r-xp  ld-linux-x86-64.so.2
0x7ffffffdd000  rw-p  [stack]
```

Three things worth noticing:

1. **The heap sits just above bash's data.** Every word you type, every variable, every parsed command lives there.
2. **The stack is far away**, near the top of the lower half of the address space.
3. **You can recognise pointers by sight.** `0x5555...` is bash or its heap. `0x7ffff7...` is a library. `0x7fffffff...` is the stack. That works in `gdb`, which switches off address randomisation.

:::deep Why do addresses change every run?
Outside `gdb`, the kernel picks a new random base each time. This is **ASLR**. An attacker who wants to jump to a useful piece of bash has to know where it is first. Run `grep -m1 bash /proc/self/maps` in a few fresh shells, or `cat /proc/$$/maps`, and compare.
:::

## Only two libraries

```console
$ readelf -d /bin/bash | grep NEEDED
 Shared library: [libtinfo.so.6]
 Shared library: [libc.so.6]
```

That is the whole list, apart from the loader itself. `libtinfo` knows about terminals: how to move the cursor, how to clear a line. Everything else, including the line editor, is compiled into bash.

## How does bash find its own variables?

If bash can be loaded anywhere, how does the code know where the global `interactive` is? It can't contain a fixed address. Instead it uses the distance *from the current instruction*:

```text
mov eax, DWORD PTR [rip+0x11ced2]     # 151a70 <indirection_level>
```

Code and data keep the same distance apart wherever they land. This is **RIP-relative addressing**. The listings in this book replace the arithmetic with the variable's name.

:::recap
- ELF starts with `\x7fELF` and holds both sections (for tools) and segments (for the kernel).
- Code is read and execute. Data is read and write. Never both.
- `0x5555...` is bash, `0x7ffff...` is libraries and stack (in `gdb`).
- Globals are found by distance from `rip`.
:::

:::lab Walk your own shell
Run `cat /proc/$$/maps`. Which lines belong to bash itself, and which line is marked `x`?
>>>
You should see several lines ending in `/usr/bin/bash` (the same file as `/bin/bash`), with exactly one of them `r-xp`: the `.text` segment. If your login shell is zsh, start `bash` first, or you'll be looking at zsh.
:::

:::lab Find a string
Run `strings -t x /bin/bash | grep 'command not found'`. Which segment is that address in?
>>>
It's above `0x10b000` and below `0x145850`, so it is in the read-only constants segment, `.rodata`.
:::

:::lab A non-ELF
Run `printf 'echo surprise\n' > /tmp/x; chmod +x /tmp/x; bash -c '/tmp/x'`. The file has no `#!` and is not ELF. Why does it work?
>>>
The kernel refuses with `ENOEXEC`. Bash notices that error, checks that the file looks like text, and then runs it as a script itself. Chapter 16 has the code.
:::
