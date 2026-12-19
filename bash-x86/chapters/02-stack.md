# The Stack and the Calling Convention

Functions call functions, which call more functions. Each one needs somewhere to put its local variables, and a note saying where to go back to. That place is **the stack**.

## A pile that grows downwards

The stack is just a region of memory. The register `rsp` always points to the top item. The odd part is that it grows *down*, towards lower addresses.

| Instruction | Really means |
|---|---|
| `push rbx` | `rsp -= 8`, then store `rbx` at `[rsp]` |
| `pop rbx` | load `rbx` from `[rsp]`, then `rsp += 8` |
| `call f` | push the address of the next instruction, then jump to `f` |
| `ret` | pop an address and jump to it |
| `sub rsp, 0x20` | make room for 32 bytes of locals |

`call` and `ret` are a matched pair. `call` leaves a note on the stack, and `ret` follows it back. There is no other magic to function calls.

## The deal between caller and callee

There are sixteen registers and thousands of functions. Who gets to use what? On Linux the answer is a written agreement called the **System V AMD64 ABI**. Here's the short version:

1. The first six arguments go in `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`. Any more go on the stack.
2. The return value comes back in `rax`.
3. A function may trash `rax`, `rcx`, `rdx`, `rsi`, `rdi` and `r8` to `r11`. These are **caller-saved**: if you care about them, save them before you call.
4. A function must give back `rbx`, `rbp` and `r12` to `r15` unchanged. These are **callee-saved**.
5. `rsp` must be a multiple of 16 at the moment of every `call`.

Rule 4 explains the most common sight in all of bash: a function that starts with a row of pushes and ends with the same row of pops, in reverse.

## A whole frame in 16 instructions

`xmalloc` is bash's wrapper around `malloc`. It's the same thing, except it never returns NULL: if memory runs out, bash prints an error and quits. In C:

```c
void *xmalloc(size_t bytes) {
    void *temp = malloc(bytes);
    if (temp == 0) allocerr("xmalloc", bytes);
    return temp;
}
```

And in your `/bin/bash`:

```asm src=sys fn=xmalloc
4: `rbx` belongs to our caller, so save it first
5: keep `bytes` somewhere a call can't trash it
8: room for a local, and it keeps `rsp` a multiple of 16
c: `rdi` still holds `bytes`, so just call
11: did we get NULL?
14: rare: go and deal with the failure
16: give the local space back
1a: restore the caller's `rbx`
1b: return; `rax` still holds malloc's pointer
1c: failure path: 2nd argument, the size
1f: 1st argument, the string `"xmalloc"`
26: save `rax` (it's 0) across the call
2b: prints "cannot allocate" and normally never returns
```

The compiler moved the failure path to the end, out of the way. The common case runs in a straight line, which the CPU likes.

Here's the stack at the moment `malloc` is called:

```stack
higher | ...caller's frame... | | 0
rsp+0x18 | return address | pushed by the `call` to xmalloc | 3
rsp+0x10 | saved rbx | pushed at `+4` | 1
rsp+0x08 | spare space | used only in the failure path | 2
rsp+0x00 | spare space | this is the top | 2
```

Why `sub rsp, 0x10` when only 8 bytes get used? Because of rule 5. On entry `rsp` is 8 off a multiple of 16, since `call` just pushed 8 bytes. One `push` fixes that. Subtracting 16 keeps it fixed; subtracting 8 would break it.

:::warn Alignment crashes are confusing
Break rule 5 and everything may still work, until some library function uses an instruction like `movaps` that demands 16-byte alignment. Then you crash deep inside libc, far from your mistake. If you write assembly that calls C, check alignment first.
:::

## The stack protector

Many bash functions contain this odd pair, reading from something called `fs:0x28`. Here's the start and end of `do_redirections`:

```asm src=sys fn=do_redirections from=0 to=0x1f
f: fetch a secret random number, the **canary**
18: park it just below the return address
```

```asm src=sys fn=do_redirections from=0x96 to=0xb1 title=do_redirections,~the~exit
96: return value 0
98: load the parked copy
9d: subtract the original
a6: if they differ, the stack was overwritten, so abort
a8: otherwise clean up and leave as normal
```

If a bug writes past the end of a local buffer, it has to trample the canary before it can reach the return address. The program notices and stops, instead of jumping wherever an attacker wants. `fs` points to a small per-thread area, and the kernel supplies fresh random bytes for the canary each time a program starts.

## Tail calls: the jump that is really a call

Sometimes a function ends with `jmp` instead of `call` and `ret`:

```asm src=sys fn=xfree
4: is the pointer NULL?
7: yes: nothing to do
9: **jump** to free; it will return straight to *our* caller
10: the NULL case lands here
```

`xfree` has nothing left to do after `free`, so it doesn't bother coming back. This is a **tail call**. It saves a little work, and it also means `xfree` won't appear in a debugger's backtrace.

## Reading a backtrace

A backtrace is the chain of return addresses on the stack, with names put on them. Here's one from the debug build, stopped just before it runs `/usr/bin/ls`, with arguments trimmed:

```text
#0  shell_execve              execute_cmd.c:6133
#1  execute_disk_command      execute_cmd.c
#2  execute_simple_command    execute_cmd.c
#3  execute_command_internal  execute_cmd.c
#4  execute_command           execute_cmd.c:456
#5  execute_connection        execute_cmd.c:2874
#6  execute_command_internal  execute_cmd.c
#7  parse_and_execute         evalstring.c:567
#8  run_one_command           shell.c:1483
#9  main                      shell.c:768
```

Read it from the bottom: main ran a command string, which was parsed, which turned out to be a list, whose first item was a simple command, which lives on disk. That list is a map of Part IV.

:::recap
- The stack grows down, and `rsp` points at the newest item.
- `call` pushes a return address. `ret` pops it.
- Pushes at the start of a function save registers that belong to the caller.
- `fs:0x28` is a canary that catches buffer overflows.
- A `jmp` to another function is a tail call.
:::

:::lab Count the pushes
`hash_search` begins with six pushes, then `sub rsp, 0x18`. Is `rsp` a multiple of 16 after that?
>>>
Yes. On entry it is 8 past a multiple of 16. Six pushes are 48 bytes, a multiple of 16, so we're still 8 off. Subtracting 0x18 (24) fixes it, because 8 + 24 = 32.
:::

:::lab Where am I going?
In `xmalloc`, what would happen if the function forgot `add rsp, 0x10` at `+16`?
>>>
`pop rbx` would load junk from the spare space, and `ret` would pop the next spare 8 bytes as though they were a return address. The CPU would jump to a garbage address and almost certainly crash with a segmentation fault.
:::
