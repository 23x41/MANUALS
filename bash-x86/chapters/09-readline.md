# Keystrokes: Inside Readline

You're at the prompt and press the `l` key. How does it get on screen? Bash's line editor, **readline**, handles it. Readline is about the least understood part of bash, even though you use it all day.

## The terminal is put in a new mode

Normally the kernel collects a whole line before giving it to a program. It also handles backspace and shows what you type. Readline wants none of that help. It wants every key, at once.

So before each prompt, bash changes the terminal settings. Here's the trace, trimmed:

```text
ioctl(0, TCGETS2,  {c_iflag=ICRNL|IXON, c_lflag=ISIG|ICANON|ECHO|...})
ioctl(0, TCSETSW2, {c_iflag=IXON,       c_lflag=ISIG|ECHOE|ECHOK|...})
```

Two flags vanished from `c_lflag`:

- **`ICANON`** means "collect a full line first". Now off.
- **`ECHO`** means "show typed characters". Now off, so readline draws them itself.

`ISIG` stays on. That's why Ctrl-C still sends a signal and doesn't arrive as a character.

When you press Enter, bash puts the old settings back *before* running your command. Programs like `cat` expect a normal terminal. If you've ever crashed a full-screen program and found your typing invisible, those flags were never restored. `stty sane` fixes it.

## One key, one syscall

```text
read(0, "s", 1)                         = 1
read(0, "l", 1)                         = 1
read(0, "e", 1)                         = 1
read(0, "e", 1)                         = 1
read(0, "p", 1)                         = 1
read(0, " ", 1)                         = 1
read(0, "5", 1)                         = 1
read(0, "\r", 1)                        = 1
```

That's `sleep 5` being typed. Each key is a separate one-byte `read`. Between them bash is asleep, using no CPU at all.

The function is `rl_getc`. Before it reads, it waits for input in a way that can also be woken by signals:

```asm src=sys fn=rl_getc from=0x50 to=0x81
50: was a signal caught while we were busy?
57: read it again: the variable is `volatile`
5d: what is readline doing right now?
66: yes: go and handle the signal first
7b: are we in callback mode (used by other programs)?
```

`_rl_caught_signal` is loaded twice in a row. A normal compiler would drop the second load. The C code marks the variable `volatile`, meaning "this can change behind your back", because a signal handler can write to it between any two instructions.

## The keymap: 257 entries

So you pressed a key. What should happen? Readline looks it up in a table called a **keymap**. Each entry says what the key does:

```src file=lib/readline/keymaps.h lines=44-47
```

A `char`, then a pointer. Add the 7 bytes of padding and each entry is **16 bytes**. The lookup is pure arithmetic:

```asm src=sys fn=_rl_dispatch_subseq from=0x2b to=0x6a
2b: the key you pressed, as an index
2e: times 16, the size of an entry
32: plus the table's address: `&map[key]`
35: the entry's type
38: type 1: another keymap (Esc, Ctrl-X...)
40: type 2: a macro
48: type 0: a plain function
50: load the function pointer
54: is the key bound to anything?
57: no: nothing to run
```

Every plain letter points to `rl_insert`. Ctrl-A points to `rl_beg_of_line`. Tab points to a completion function. `bind -p` prints the whole table in readable form.

### Keys that are more than one byte

Press the up arrow. The terminal sends three bytes: `Esc`, `[`, `A`. Readline handles it with tables that point to tables:

```dot
e[label="Esc\n(type 1)"];b[label="[\n(type 1)"];a[label="A\nprevious-history",fillcolor="#15533a"];e->b[label="next map"];b->a[label="next map"]
```

That also explains why a lone Esc feels slow in vi mode. Readline has to wait a moment to see if more bytes are coming.

:::you See the bytes
Run `cat -v` and press some arrow keys and function keys. You'll see codes like `^[[A`. Press Ctrl-C to stop. In bash, Ctrl-V followed by a key does the same thing.
:::

## Drawing the line

After each key, `rl_redisplay` updates the screen. At 9,252 bytes it's the fourth-biggest function in bash, and it exists to do as *little* as possible. It keeps two copies of the line: what's on screen, and what should be. It compares them and sends only the difference. This mattered a lot at 300 bits per second. It still keeps slow SSH connections pleasant.

## From readline to the parser

When you press Enter, readline returns the line as one string. `yy_readline_get` then feeds it to the parser one character at a time. The parser has no idea there is a keyboard. It sees a stream of characters, the same as it would from a script file or from `-c`.

```dot
k[label="keyboard"];r[label="readline"];f[label="script file"];c[label="-c string"];g[label="shell_getc()",fillcolor="#4b3a80"];l[label="read_token()"];p[label="yyparse()",fillcolor="#15533a"];k->r->g;f->g;c->g;g->l->p
```

:::recap
- Bash turns off `ICANON` and `ECHO` at the prompt, then restores them before running your command.
- Each key is one `read` of one byte.
- A keymap is an array of 16-byte entries indexed by the key.
- Arrow keys are several bytes, handled by chained keymaps.
:::

:::lab Break the echo
Run `stty -echo` in bash, then `cat`, and type. Then exit `cat` and type at the bash prompt. Why does one hide your typing and the other not? Fix it with `stty echo`.
>>>
`cat` relies on the kernel to echo, and that's off. Readline draws your typing itself, so the prompt still looks normal.
:::

:::lab Find your function
Run `bind -p | grep '"\\C-'`. Which function is on Ctrl-T, and what does it do? Try it.
>>>
`transpose-chars`. It swaps the two characters around the cursor. It's handy for fixing `sl` when you meant `ls`.
:::

:::lab Table size
How many bytes is one keymap with 257 entries? Why 257 and not 256?
>>>
257 × 16 = 4,112 bytes. There are 256 possible byte values, plus one extra slot (called `ANYOTHERKEY`) that holds the action for a key sequence that starts to match but then doesn't.
:::
