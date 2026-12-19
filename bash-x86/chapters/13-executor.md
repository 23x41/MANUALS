# The Executor: execute_command_internal

This is the biggest function in bash: 15,189 bytes, and you've already read bits of it. Every command you run goes through it. Pipelines, loops, `if`, one-word commands, all of them.

Its job is to look at a node in the tree and decide what to do with it. Often the answer is "call myself on the children".

## Five arguments

```src file=execute_cmd.c lines=624-628
```

| Argument | Register | Meaning |
|---|---|---|
| `command` | `rdi` | the node to run |
| `asynchronous` | `esi` | 1 if it ended with `&` |
| `pipe_in` | `edx` | fd to use as stdin, or -1 |
| `pipe_out` | `ecx` | fd to use as stdout, or -1 |
| `fds_to_close` | `r8` | pipe ends a child must not keep |

Pipes are passed **down the tree as numbers**. A loop in the middle of a pipeline doesn't know it's in a pipeline. It's just been told "your input is fd 3".

## The opening checks

```asm src=sys fn=execute_command_internal from=0x26 to=0x9d
26: are we in the middle of a `break`...
2c: ...or a `continue`? Check both with one OR
32: then do nothing and unwind
38: `bash -n`: read, but don't run
48: no command at all?
51: move all five arguments somewhere safe
53: `pipe_in`
56: `pipe_out`
59: `fds_to_close`
5c: `command` now lives in `r14`
5f: did a signal ask us to die?
6d: did someone press Ctrl-C?
7b: run any waiting traps
80: `command->flags`
8a: remember what we're running, for error messages
93: bit 2 is `CMD_INVERT_RETURN`, the `!` in `! cmd`
```

The first two checks explain how `break` works. It doesn't jump anywhere! The `break` builtin only sets a counter. Then every command that would have run next sees the counter and returns at once, until control gets back to the loop.

The check at `+6d` is why Ctrl-C works in a loop made purely of builtins. The signal handler just sets a variable. This line, run before *every* command, notices it.

## Does it need a subshell?

Now a question. In `while read x; do ...; done < f | sort`, the `while` is bash's own code, but it's part of a pipeline. It has to run in parallel with `sort`. So bash forks a copy of itself to run the loop.

Here's the C condition:

```src file=execute_cmd.c lines=683-686
```

And this is how the compiler tests "is it a shell control structure?":

```asm src=sys fn=execute_command_internal from=0xc3 to=0xfe
c3: `command->flags`
c7: bits 0 and 1: a subshell is wanted or forced
d0: is the type 12 or less?
d9: the magic list
de: look up bit number `type`
e2: not on the list
e4: copy `pipe_in`
ea: AND it with `pipe_out`
ed: -1 AND -1 is -1: so "are **both** -1?"
f0: no: there is a pipe, so go and fork
f6: or is it asynchronous?
f8: then fork too
```

Decode `0x1faf` using the types from Chapter 11:

```text
bit   12 11 10  9  8  7  6  5  4  3  2  1  0
       1  1  1  1  1  1  0  1  0  1  1  1  1
                        ^     ^
              connection      simple command
```

Every type is on the list *except* 4 (simple) and 6 (connection). Those two handle pipes themselves.

The test at `+ea` is neat too. `pipe_out != -1 || pipe_in != -1` should need two compares. But -1 is all ones in binary, and ANDing two numbers gives all ones only if both are. One compare.

:::warn The lost variable
`cat f | while read x; do n=$((n+1)); done; echo $n` prints nothing useful, and now you know why. The `while` is a control structure with a pipe, so it ran in a forked copy. The copy's `n` was counted correctly, and then the copy exited. Use `while ...; done < f` and there's no pipe, no fork, and `n` survives.
:::

## The big switch

If no subshell is needed, it's time to branch on the type. You saw this in Chapter 3:

```asm src=sys fn=execute_command_internal from=0x623 to=0x640
623: `command->type`
626: up to 12
636: look it up in the table
63d: off we go
```

Here's that table, decoded from your `/bin/bash`:

| Type | Command | Jumps to |
|---|---|---|
| 0 | `for` | `+b4d` |
| 1 | `case` | `+8c5` |
| 2 | `while` | `+89f` |
| 3 | `if` | `+108d` |
| 4 | simple | `+d3a` |
| 5 | `select` | `+110a` |
| 6 | connection | `+7f7` |
| 7, 10, 11 | function, `(( ))`, `[[ ]]` | `+640` |
| 8 | `until` | `+876` |
| 9 | group | `+835` |
| 12 | `for (( ))` | `+b71` |

Three types share one target. They have some common work to do first, and are separated later.

## How connections run

A connection joins two commands. What happens depends on the connector:

| Connector | Action |
|---|---|
| `;` | run the first, then run the second |
| `&&` | run the first; if it returned 0, run the second |
| <code>&#124;&#124;</code> | run the first; if it *didn't* return 0, run the second |
| `&` | run the first with `asynchronous = 1`, don't wait, run the second |
| <code>&#124;</code> | go to `execute_pipeline` (Chapter 17) |

There's no special machinery for `&&`. It's an `if` in C, looking at the number the first command returned.

## And loops?

`execute_while_or_until` is, at heart:

```c
while (1) {
    if (execute_command(while_command->test) != 0) break;
    execute_command(while_command->action);
    if (breaking)   { breaking--;   break; }
    if (continuing) { continuing--; if (continuing) break; }
}
```

(Simplified.) The same tree nodes are executed again and again. **The body isn't re-parsed**, which is good. But nothing is remembered either. Every trip re-expands every word, searches again for every variable, and checks for signals again. Bash is a *tree-walking interpreter*, the simplest kind there is and the slowest.

## Cleaning up after yourself

Look for calls to `begin_unwind_frame` and `add_unwind_protect` in any big bash function. Remember that `siglongjmp` can throw us out of anything at any moment. So before doing something that needs undoing, bash adds a note to a list: "if we get thrown out, call this function with this argument". It's a hand-made version of `finally`.

:::recap
- One recursive function walks the tree.
- `break` sets a counter. Commands check it and return.
- A loop or group in a pipe runs in a forked copy, and its variables die with it.
- `;`, `&&` and friends are simple C `if`s on an exit status.
:::

:::lab Decode the mask
If bash dropped `select` from the list, what would `0x1faf` become?
>>>
`select` is type 5, so clear bit 5 (value 0x20). `0x1faf - 0x20` is `0x1f8f`.
:::

:::lab Save the counter
Fix `printf 'a\nb\n' | while read x; do n=$((n+1)); done; echo $n` in two different ways.
>>>
(1) Process substitution: `while read x; do n=$((n+1)); done < <(printf 'a\nb\n')`. (2) `shopt -s lastpipe` in a script (it needs job control off), which makes bash run the last part of a pipeline in the current shell. Both print 2.
:::

:::lab Watch the recursion
In `gdb`, run `--norc -c 'if true; then { : ; }; fi'` with a breakpoint on `execute_command_internal`. How many times does it stop?
>>>
Four: `if`, then `true`, then the `{ }` group, then `:`. The builtin commands don't cause any forks.
:::
