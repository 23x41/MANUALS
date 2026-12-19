# One Pipeline, End to End

Time to put everything together. One line, followed from the first character to the last syscall:

```bash
ls | wc -l > out; :
```

(The `:` at the end is there in case bash takes shortcuts with the last command. Does it? Lab 22.2 finds out.) Each step names the chapter that explains it.

## Act 1: understanding

**1. Wake up.** The kernel maps bash and the loader. The loader fills in 229 function addresses. `_start` calls `main`. Environment variables become shell variables. *(Chapters 6, 7, 8)*

**2. Split into tokens.** `read_token` turns the characters into `WORD(ls)`, `|`, `WORD(wc)`, `WORD(-l)`, `>`, `WORD(out)`, `;`, `WORD(:)`. *(Chapter 10)*

**3. Build the tree.** `yyparse` shifts and reduces, and leaves this behind: *(Chapter 11)*

```dot dir=TB
a[label="connection ';'"];b[label="connection '|'",fillcolor="#7a2459"];c[label="simple  :",fillcolor="#15533a"];d[label="simple  ls",fillcolor="#15533a"];e[label="simple  wc -l",fillcolor="#15533a"];f[label="fd 1 > out",fillcolor="#7a4a14"];a->b;a->c;b->d;b->e;e->f
```

**4. Walk the tree.** `execute_command_internal` sees type 6 with `;`. It calls itself on the left side, which is type 6 with `|`, so off to `execute_pipeline`. *(Chapters 13, 17)*

Up to now, nothing in the outside world has changed. It has all been thinking.

## Act 2: action

Here's the real trace. I've put it in order and dropped signal bookkeeping. **P** is the parent, bash. **L** will become `ls`. **W** will become `wc`.

```text
P  pipe2([3, 4], 0)                    3 = read end, 4 = write end
P  clone(...)                          L is born
P  close(4)                            parent doesn't write
P  clone(...)                          W is born
P  close(3)                            parent doesn't read either
P  wait4(-1, ...                       parent goes to sleep
```

Six lines, and bash's own work is nearly done. From here the two children run at the same time, on different CPU cores if there are any free.

```text
L  close(3)                            ls won't read from the pipe
L  dup2(4, 1)                          stdout = the pipe
L  close(4)                            tidy up the spare
L  execve("/usr/bin/ls", ["ls"], ...)  bash becomes ls

W  dup2(3, 0)                          stdin = the pipe
W  close(3)
W  openat("out", O_WRONLY|O_CREAT|O_TRUNC, 0666) = 3
W  dup2(3, 1)                          stdout = the file
W  close(3)
W  execve("/usr/bin/wc", ["wc", "-l"], ...)
```

Look at W's order. The pipe goes in first, then the redirection. That's why `cmd1 | cmd2 < file` reads from the file: the `<` comes second, and replaces the pipe.

`L close(3)` is the `fds_to_close` bitmap at work. Fd 3 was nothing to do with `ls`, but it was inherited, so it has to go.

## Act 3: the handover

```text
W  read(0, ...                         wc is ready first. Sleeps.
L  write(1, "f\nframe.gdb\nout\n..."  ls writes its list to the pipe
W  ...) = 28                           wc wakes up with 28 bytes
W  read(0, ...                         asks for more. Sleeps again.
L  exit_group(0)                       ls ends; its fd 1 closes
W  ...) = 0                            no writers left: end of file!
W  write(1, "5\n", 2)                  five lines, into `out`
W  exit_group(0)
P  ...) = [WEXITSTATUS == 0]           parent wakes: ls has finished
P  wait4(-1) = [WEXITSTATUS == 0]      and wc
```

There's the rule from Chapter 17, live. `wc` got its end-of-file only because *everyone* had closed the write end: the parent did it straight after the fork, `wc` never had it, and `ls` did it by exiting.

Then bash runs `:`, finds no more input, and exits.

:::tip `ls` prints one name per line here
At the prompt, `ls` prints in columns. Into a pipe, it prints one per line. Bash doesn't tell it which to do. `ls` asks the kernel whether fd 1 is a terminal, finds it isn't, and changes its format. `ls | cat` shows the same thing.
:::

## The bill

How much did it cost to count some files?

| Process | Lines of `strace` |
|---|---|
| bash (the parent) | 144 |
| the child that became `ls` | 178 |
| the child that became `wc` | 154 |
| **Total** | **476** |

(Interrupted calls take two lines, so the number of syscalls is a little lower.)

Of those hundreds, only about **a dozen** are the pipeline itself. Nearly all the rest is *starting things*: mapping libraries, reading locale files, setting up signals. That's the fixed cost of a process, and it's what Chapter 21 is all about avoiding.

```bash
files=(*); echo "${#files[@]}" > out
```

The same answer, with no forks.

## Every layer at once

| Level | What "ls <code>&#124;</code> wc -l > out" is |
|---|---|
| You | a question |
| The lexer | 6 tokens |
| The parser | a tree of about a dozen structs |
| The executor | a few recursive calls |
| The kernel | 1 pipe, 2 clones, 3 `dup2`s, 2 `execve`s |
| The CPU | `mov`, `cmp`, `jne`, `call`, `syscall`, over and over |

None of these layers is magic. Each is a fairly simple machine, sitting on another fairly simple machine.

:::lab Do it yourself
Run `strace -f -o t.txt bash --norc -c 'ls | wc -l > out; :'`, and find every line of Acts 2 and 3 in `t.txt`.
>>>
Search for `pipe2` to find the start. Your process IDs will differ, and the order of lines between L and W may too. They really do run at the same time.
:::

:::lab Why the colon?
Remove the final `; :` and trace again. What changes?
>>>
The number of `clone` calls stays at two. A single last command can skip its fork (Chapter 16), but here both halves of the pipe have to run at once, and bash makes a child for each. The colon turned out not to matter. Checking a guess like that takes ten seconds with `strace -c`.
:::

:::lab Prove the rule
In `(sleep 3 &) | cat`, the subshell exits at once. Why does `cat` wait for 3 seconds?
>>>
`sleep` inherited the write end of the pipe as its stdout. `cat` doesn't get its end-of-file until `sleep` exits and the last copy is closed. This is a common cause of mysterious hangs: a background process holding a pipe open. `sleep 3 >/dev/null &` fixes it.
:::
