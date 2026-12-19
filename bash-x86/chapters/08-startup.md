# Waking Up: From _start to the Prompt

The loader has finished. It jumps to the address in the ELF header, `0x33820`. These are the first instructions of bash itself.

## `_start`: twelve instructions

```asm src=sys fn=_start
0: mark the outermost stack frame: nothing called us
2: the loader left a cleanup function in `rdx`
5: `argc` is on top of the stack; pop it into argument 2
6: now `rsp` points at `argv`: argument 3
9: force `rsp` to a multiple of 16
d: padding to keep it aligned
e: pass the stack address along
f: these two used to be init and fini functions
14: argument 1: the address of `main`
1b: call through the GOT; libc takes over
21: if that ever returns, crash on purpose
```

The kernel doesn't *call* a program. It just sets `rsp` and `rip`. So there are no argument registers to read and no return address, only a stack with everything laid out on it:

```stack
higher | strings: "bash", "-c", "SHELL=..." | the actual text | 0
 | auxiliary vector | notes from the kernel | 5
 | NULL |  | 0
 | envp[0], envp[1], ... | the environment | 2
 | NULL |  | 0
 | argv[0], argv[1], ... | pointers to your arguments | 1
rsp | argc | how many arguments | 3
```

`__libc_start_main` sets up the C library, calls `main(argc, argv, envp)`, and passes whatever it returns to `exit`.

:::tip You'll meet this stack again
The shell we write in Chapter 23 has no libc. It reads `argc` and the environment from this layout by hand.
:::

## `main`: first, pack a parachute

```asm src=sys fn=main from=0 to=0x62
4: save everything the rules say we must
15: keep `argc` on the stack
19: 1st argument: a buffer called `top_level`
20: keep `argv`
25: keep `env`
2a: a canary, as usual
3b: 2nd argument = 0: don't save the signal mask
3d: take a snapshot of the CPU's registers
42: **execution can arrive here twice!**
46: is this the snapshot, or a landing?
48: a landing: quit with status 2
4a: carry on starting up
54: a debugging hook: "am I a login shell being debugged?"
```

The very first thing `main` does is call `sigsetjmp`. This function is odd: it can return more than once. The first time, it saves the registers in `top_level` and returns 0. Later, anywhere in bash, `siglongjmp(top_level, code)` loads those registers back. Execution reappears at `+42`, as if `sigsetjmp` had returned again, but now with `code` in `eax`.

It's C's version of an exception. When you press Ctrl-C deep inside a nested loop, this is how bash gets back to the prompt without unwinding fifty functions one at a time.

:::deep That `endbr64` after the call
`endbr64` marks places where an indirect jump is allowed to land. `siglongjmp` is an indirect jump, so there must be a marker right after the `sigsetjmp` call. On CPUs with this feature switched on, jumping anywhere else is an error.
:::

## What happens before the prompt

`main` is 6,296 bytes of setup. In order, it roughly does this:

1. Sets the locale, so bash knows what a "letter" is in your language.
2. Reads the options: `-c`, `-i`, `--norc` and so on.
3. Decides: am I interactive? Am I a login shell?
4. Sets up signal handlers.
5. Turns every environment variable into a shell variable.
6. Sets up job control, if interactive.
7. Reads `~/.bashrc`, or the login files.
8. Enters the main loop.

Step 5 is easy to catch in the act. With `gdb` stopped at the first hash table lookup:

```text
#0  hash_search (string="COLORFGBG", ...)        hashlib.c:244
#1  hash_lookup (name="COLORFGBG", ...)          variables.c:1933
#2  bind_variable_internal (value="15;0", ...)   variables.c:3059
#3  bind_variable (name="COLORFGBG", ...)        variables.c:3289
```

`COLORFGBG=15;0` is just the first variable in that terminal's environment. Bash is copying it into its own table. So if your environment holds 75 variables, every `bash` you start does this 75 times.

How much work is the whole thing? Using `icount` with a nearly empty environment:

```text
bash --norc -c ':'      723405 instructions
```

About 0.8 milliseconds from start to finish. That's the *floor* for `bash script.sh`.

## The main loop

Here is the shape of `reader_loop`, the function bash spends its life in:

```src file=eval.c lines=147-157
```

Read a command. If it parsed, take it. A few lines later:

```src file=eval.c lines=178-192
```

Run it. Throw the tree away. Go round again.

```dot
read[label="read_command()\nreads and parses"];ex[label="execute_command()",fillcolor="#15533a"];dis[label="dispose_command()"];read->ex->dis;dis->read[label="until EOF"]
```

That's the entire shell. Everything else is detail. Here's the same loop in machine code, starting with the parachute:

```asm src=sys fn=reader_loop from=0x35 to=0xda
35: the loop test: while not EOF
45: the snapshot buffer again
4c: a fresh snapshot for every command
55: keep the code in `ebx`
6a: normal path: code is 0
6c: go and read a command
78: otherwise: *why* did we land here?
7d: a `switch`, through a jump table
8d: errors, `exit`, Ctrl-C...
c9: **read and parse one command**
ce: 0 means it parsed
d0: so go and run it
```

Spot the `switch` pattern from Chapter 3 at `+78` to `+8d`. The cases are the reasons for an emergency landing: `exit` was called, a `set -e` failure, or "throw away this command", which is what Ctrl-C uses.

:::recap
- The kernel hands over `argc`, `argv` and the environment on the stack.
- `main` saves a snapshot with `sigsetjmp`, so errors can jump home.
- Starting bash costs about 720,000 instructions, before your script does anything.
- The shell is a loop: read, execute, dispose.
:::

:::lab Make it heavier
Compare `time bash --norc -c :` with `time bash -ic exit`. Where does the extra time go?
>>>
`-i` makes it interactive, so bash reads your `~/.bashrc` and sets up the terminal, job control and history. If the gap is large, something in your `.bashrc` is slow, often completion scripts or a command that runs other programs.
:::

:::lab See the stack for yourself
In `gdb` on the debug build: `starti --norc -c :`, then `x/gx $rsp` and `x/s *(char**)($rsp+8)`. What are they?
>>>
The first is `argc`, 4 in this case. The second is the string `argv[0]`, the path to bash. `starti` stops at the very first instruction, inside the loader, when the stack is exactly as the kernel left it.
:::

:::lab Count your baggage
Time `bash --norc -c :` normally, and then under `env -i`. Do it 1,000 times each in a loop. What's the difference?
>>>
`env -i` starts with an empty environment, so there's less to import and no locale to look up. It should be a little faster. The difference grows with the size of your environment.
:::
