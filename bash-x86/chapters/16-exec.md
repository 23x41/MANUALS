# Exec: Becoming Another Program

The child exists, and its files are in place. One syscall remains. `execve` throws away everything the process is and replaces it with a new program.

## The call

```src file=execute_cmd.c lines=6126-6136
```

And in `/bin/bash`:

```asm src=sys fn=shell_execve from=0x0 to=0x67
8: keep `args`
f: keep `command`
2a: keep `env`
2d: **goodbye** (if it works, nothing below ever runs)
32: still here? Then it failed. Why?
37: `errno`
4a: 8 is `ENOEXEC`: "I don't know this file format"
4d: that one can be rescued
53: `eax = 0`
55: is it 2, `ENOENT`, "no such file"?
5b: 1 if yes, 0 if no
5e: add 126
61: that's `$?`
```

The last few lines are a lovely trick. A missing file should give exit status 127, and any other failure 126. Instead of an `if`, the compiler works out `126 + (errno == 2)`.

Nothing has to be moved into registers before the call at `+2d`. `shell_execve(command, args, env)` takes its three arguments in exactly the order that `execve(path, argv, envp)` needs.

## Freeze frame

Here's the debug build, stopped right at that line, after forking for `ls /`:

```text
command  = "/usr/bin/ls"
args     = { "ls", "/", NULL }
env[0]   = "SHELL=/usr/bin/zsh"

rdi  0x5555556c10e0     the path
rsi  0x5555556c1990     the array of arguments
rdx  0x5555556bcde0     the array of environment strings
```

Notice that the program's *path* and its *name* are separate. `argv[0]` is only a convention. `exec -a pretender sleep 5` runs `sleep`, but `ps` will show `pretender`.

## What the kernel does

1. Opens the file and reads the first bytes. ELF? `#!`?
2. Checks permissions.
3. **Destroys the old address space.** Bash's code, its heap, its stack: gone.
4. Maps the new program's segments, and its loader.
5. Builds a new stack, with `argc`, `argv`, `envp` (the one from Chapter 8).
6. Resets any signal handlers to their defaults. The handler functions no longer exist!
7. Closes every fd marked `FD_CLOEXEC`.
8. Sets `rip` to the loader's entry point.

Some things **survive**, and this list is why shells work at all:

| Survives | So... |
|---|---|
| process ID | the parent can still wait for it |
| open file descriptors | redirections and pipes keep working |
| current directory | `ls` lists the right place |
| *ignored* signals | `nohup` works |
| user, limits, process group | permissions and job control carry on |

`ls` writes to fd 1. It has no idea whether that's a screen, a file or a pipe. Bash arranged it before `ls` existed.

## The rescue: files with no `#!`

Say the file is executable, but it isn't ELF and doesn't start with `#!`. The kernel returns `ENOEXEC`. Many shells and languages would give up there. Bash does this:

1. Reads the beginning of the file.
2. Checks if it looks like binary. If so: "cannot execute binary file", status 126.
3. Otherwise decides it must be a shell script, resets itself, and runs it.

How does step 3 get back to a fresh start? With a `longjmp`:

```src file=execute_cmd.c lines=6284-6284
```

The child bash jumps all the way back into `main` and starts again, with the script as its argument. No second `execve` is needed.

## `bad interpreter` and the invisible `\r`

When a script's `#!` line names a program that isn't there, the kernel says `ENOENT`: "no such file". That's confusing, since the script clearly *does* exist. So bash opens the file itself and reads the `#!` line, to give a better message.

There's even code for a classic problem: a script saved on Windows has `\r` at the end of each line, so the interpreter's name is `/bin/bash\r`. Bash spots the `\r` and prints it as `^M`, so you can see it. `sed -i 's/\r$//' script` fixes the file.

## Skipping the fork

Compare two commands under `strace`:

```text
$ bash -c 'ls'                          $ bash -c 'ls; :'
execve("/usr/bin/ls", ["ls"], ...)      clone(...) = 73042
                                        [73042] execve("/usr/bin/ls", ...)
```

On the left there's **no fork at all**. Bash knows that `ls` is the last thing it has to do. There's nothing to come back for, so why make a copy? It becomes `ls` directly. On the right, `:` still has to run afterwards, so a child is needed.

In the source this is the `CMD_NO_FORK` flag:

```src file=execute_cmd.c lines=5829-5835
```

You can ask for it yourself with `exec`. A wrapper script that ends with `exec realprogram "$@"` saves a process, and signals go straight to the real program.

:::recap
- `execve` replaces the program, but keeps the process ID and open files.
- It only returns if it fails: status 127 for "not found", 126 for other problems.
- A text file with no `#!` is run by bash itself.
- The last command of `bash -c` runs without a fork.
:::

:::lab 126 or 127
Predict the exit status: (a) `./missing`, (b) a file without execute permission, (c) `/tmp` as a command.
>>>
127, 126, 126. Only a missing file gives 127. The other two exist but can't be run.
:::

:::lab Survivors
Run `(trap '' TERM; exec sleep 100) &` then `kill $!`. Is `sleep` still running? Why? Clean up with `kill -9 $!`.
>>>
Yes, it's still there. *Ignored* signals stay ignored through `execve`, and `sleep` never changes that setting. `SIGKILL` can't be ignored.
:::

:::lab A false name
Run `exec -a pretender sleep 60 &`, then `ps -f`. What do you see, and which argument of `execve` made it happen?
>>>
`ps` shows `pretender 60`. That's `argv[0]`, in the second argument (`rsi`). The path, in `rdi`, was still `/usr/bin/sleep`.
:::
