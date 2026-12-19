# Pipes and Redirections

`>`, `<`, `|`, `2>&1`. They look like different features, but underneath they're all one syscall: `dup2`.

## File descriptors are array indexes

Every process has a table of open files. A **file descriptor** is just an index into it:

```stack
0 | stdin | the terminal | 2
1 | stdout | the terminal | 1
2 | stderr | the terminal | 3
3 | (free) | the next file you open lands here | 0
```

Programs write to number 1 without asking what it is. To redirect a program's output, change what slot 1 points to. That's what `dup2(old, new)` does: "make slot `new` point to the same thing as slot `old`".

## Redirecting a builtin

`echo hi > f`. Here, `echo` runs inside bash, so bash has to redirect *itself*, and then put everything back:

| Syscall | What it does |
|---|---|
| `openat("f", ..., 0666) = 3` | open the file: it gets slot 3 |
| `fcntl(1, F_DUPFD, 10) = 10` | save the real stdout in slot 10 |
| `fcntl(10, F_SETFD, FD_CLOEXEC)` | don't leak that to child programs |
| `dup2(3, 1)` | slot 1 is now the file |
| `close(3)` | slot 3 has done its job |
| `write(1, "hi\n", 3)` | `echo` runs, knowing nothing |
| `dup2(10, 1)` | put the real stdout back |
| `close(10)` | throw away the saved copy |

Bash always keeps its saved copies at 10 or above. That's why scripts should stick to 3 to 9 for their own descriptors.

With an external command there's nothing to undo. The child changes its own table and then becomes the program.

## One at a time, left to right

`do_redirections` goes through the list in order:

```asm src=sys fn=do_redirections from=0x60 to=0x98
60: a place to store an error detail
65: flags: really do it? keep an undo list?
67: this redirection
73: do one (a hidden static function)
7d: did it fail?
7f: then stop, and the command doesn't run
8e: `redirect = redirect->next`
91: any more?
94: round again
96: all done: 0
```

The order matters, and this catches everyone once:

| You write | Step 1 | Step 2 | Result |
|---|---|---|---|
| `cmd > f 2>&1` | 1 → file | 2 → wherever 1 goes: file | both in the file |
| `cmd 2>&1 > f` | 2 → wherever 1 goes: screen | 1 → file | errors on screen |

`2>&1` is `dup2(1, 2)`. It copies what slot 1 points to **at that moment**. It doesn't link them together.

## Building a pipeline

A pipe is a small buffer in the kernel with a write end and a read end. `pipe()` gives you a descriptor for each. This is the loop in `execute_pipeline`, trimmed:

```c
while (cmd->type == cm_connection && cmd->connector == '|') {
    pipe(fildes);                          /* [0] read end, [1] write end */
    fd_bitmap->bitmap[fildes[0]] = 1;      /* child must close this */
    execute_command_internal(cmd->first, async, prev, fildes[1], fd_bitmap);
    if (prev >= 0) close(prev);
    prev = fildes[0];                      /* next command reads here */
    close(fildes[1]);
    cmd = cmd->second;
}
execute_command_internal(cmd, async, prev, pipe_out, fds_to_close);
```

It walks from left to right and starts each command **without waiting**. They all run at the same time.

```dot
a[label="ls"];p1[label="pipe\n64 KB",fillcolor="#7a4a14"];b[label="sort"];p2[label="pipe\n64 KB",fillcolor="#7a4a14"];c[label="head"];a->p1[label="fd 1"];p1->b[label="fd 0"];b->p2[label="fd 1"];p2->c[label="fd 0"]
```

## `do_piping`: the moment of connection

In the child, this small function plugs in both ends. From the debug build:

```asm src=dbg fn=do_piping from=0x0 to=0x3a
7: `pipe_out`
9: is `pipe_in` -1, "no pipe"?
c: there is one: go and connect it, then come back
e: is `pipe_out` -1?
13: -2 is a special code for <code>|&</code>
18: 2nd argument: slot 1
1d: 1st argument: the pipe
1f: `dup2(pipe_out, 1)`
24: did it work?
33: the original number is spare now: close it
```

## The bug everyone makes: forgetting to close

A reader gets "end of file" only when **every** copy of the write end is closed. Not just the writer's. All of them.

After a fork, the parent *and* the child both have both ends. If anyone forgets to close a spare write end, the reader waits forever, because someone could still write.

That's the reason for the `fds_to_close` bitmap passed down through the executor. It's a list of pipe ends which the child has inherited but must not keep.

The other end matters as well. When every *read* end is closed, the writer gets a `SIGPIPE` signal and dies. That's how `yes | head -1` manages to stop: `head` exits, the pipe has no readers, and `yes` is killed by its next write.

## Here-strings and process substitution

`cat <<< hello` looks different, but:

```text
pipe2([3, 4], 0)                = 0
fcntl(4, F_GETPIPE_SZ)          = 65536
write(4, "hello\n", 6)          = 6
close(4)                        = 0
dup2(3, 0)                      = 0
execve("/usr/bin/cat", ["cat"], ...)
```

Bash asks how big the pipe is. If the text fits, it writes the text into a pipe that it made itself, with nobody reading yet. Then it plugs the read end into slot 0. If the text doesn't fit, it uses a temporary file, because writing to a full pipe with no reader would block forever.

And `cat <(echo hi)`:

```text
pipe2([3, 4], 0)                = 0
dup2(3, 63)                     = 63
clone(...)                      = 73003      runs `echo hi` into fd 4
execve("/usr/bin/cat", ["cat", "/dev/fd/63"], ...)
```

`<(...)` is replaced by a **file name**, `/dev/fd/63`. When `cat` opens it, the kernel hands back the pipe. So it works with any program that expects a file.

:::you See it
`echo <(:)` prints `/dev/fd/63`. No magic, just a path.
:::

:::recap
- A descriptor is an index into a table. `dup2` changes what an entry points to.
- For builtins, bash saves and restores its own table, using slots 10 and up.
- Redirections run from left to right.
- A pipeline starts every command at once.
- End-of-file arrives only when all write ends are closed.
:::

:::lab Order matters
Predict where each message goes, then test: `ls / /nope > out 2>&1` and `ls / /nope 2>&1 > out`.
>>>
The first puts the listing and the error in `out`. The second puts the listing in `out` and the error on the screen, because slot 2 was copied from slot 1 *before* slot 1 was changed.
:::

:::lab Swap them
How can you swap stdout and stderr for a command? (You need a third descriptor.)
>>>
`cmd 3>&1 1>&2 2>&3 3>&-`. It's the classic swap with a temporary variable: save 1 in 3, copy 2 to 1, copy 3 to 2, close 3.
:::

:::lab Fill the pipe
Run `(while :; do printf x; n=$((n+1)); echo $n >&2; done) | sleep 10`. At which number does it stop, and why?
>>>
At or very near 65536. `sleep` never reads, so the pipe's 64 KB buffer fills up and the next `write` goes to sleep. After 10 seconds `sleep` exits, and the writer is killed by `SIGPIPE`.
:::
