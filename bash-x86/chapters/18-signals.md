# Signals, Traps and Job Control

You press Ctrl-Z. `sleep 100` freezes, and the prompt comes back. Nothing about that is simple. It takes the keyboard driver, the kernel, two processes and a careful handover of the terminal.

## What a signal does to the CPU

A signal is a tap on the shoulder from the kernel. When it arrives, the kernel:

1. Stops the process between two instructions.
2. Saves *every register* onto the process's stack.
3. Sets `rdi` to the signal number and `rip` to the handler.

The handler runs as if someone had called it. When it returns, a tiny bit of libc code makes the `rt_sigreturn` syscall, and the kernel puts every register back. The program carries on and never knows it was interrupted.

## The golden rule: do almost nothing

A signal can arrive anywhere, even in the middle of `malloc`, with the heap half updated. If the handler called `malloc` too, the heap would be wrecked. So a good handler writes down that it happened, and leaves.

When you run `trap 'echo caught' USR1`, this function is at the heart of what bash does when the signal arrives:

```asm src=sys fn=set_trap_state
4: an array with a counter per signal
b: the signal number
e: remember which one came last
14: `pending_traps[sig]++`
18: raise a flag: "there's something to do"
22: that's all!
```

It doesn't run your `echo`. It can't, safely. It leaves a note. Later, *between commands*, bash calls `run_pending_traps`:

```asm src=sys fn=run_pending_traps from=0x0 to=0x2f
c: the flag
26: is there anything to do?
29: normally not, so leave
```

Remember that call at `+7b` of the executor? This is what it was for. And `strace` shows the gap:

```text
kill(73026, SIGUSR1)                    = 0
--- SIGUSR1 {si_signo=SIGUSR1, si_code=SI_USER, ...} ---
rt_sigreturn({mask=[]})                 = 0      handler is finished
write(1, "caught\n", 7)                 = 7      NOW your trap runs
```

:::warn Why your trap is late
`trap 'echo hi' USR1; sleep 1000`. Send `USR1`, and nothing happens until `sleep` ends! Bash got the signal at once, but traps only run between commands, and it's still waiting for `sleep`. The fix is `sleep 1000 & wait $!`, because the `wait` builtin does get interrupted.
:::

## Installing a handler

Every handler goes through this function:

```asm src=sys fn=set_signal_handler from=0x4 to=0x67
6: 0x10000000 is `SA_RESTART`
25: the signal number
27: 17 is `SIGCHLD`: use `SA_RESTART`
2c: 28 is `SIGWINCH`, "window resized": the same
2f: anything else: decide elsewhere
36: the handler's address
3a: the flags
5e: which signal
60: tell the kernel
```

`SA_RESTART` means "if this signal interrupts a slow syscall, start the syscall again". You want that for `SIGCHLD`: a background job finishing shouldn't break the line you're typing. You don't want it for Ctrl-C, where breaking in is the whole point.

## Exit statuses, decoded

When a child ends, `wait4` gives bash a 16-bit number with several facts packed in. This is the unpacking, from the debug build:

```asm src=dbg fn=process_exit_status from=0x0 to=0x2a
2: the low 7 bits: the signal that killed it
5: a trick to test for "killed by a signal"
a: yes, it was killed
10: 0x7f means stopped, not finished
14: `ah` is bits 8 to 15: **the exit code**
17: if it's only stopped, use 0
1a: return it
20: killed: take the signal number...
23: ...and add 128
```

So that's where the famous numbers come from:

| `$?` | Meaning |
|---|---|
| 0 to 125 | the program's own exit code |
| 126, 127 | couldn't run it, couldn't find it (Chapter 16) |
| 130 | 128 + 2: killed by Ctrl-C |
| 137 | 128 + 9: `kill -9`, or out of memory |
| 139 | 128 + 11: segmentation fault |
| 143 | 128 + 15: a polite `kill` |

Only 8 bits are kept, so `exit 256` is the same as `exit 0`.

## Job control: who owns the keyboard?

Several programs can be running in one terminal. Who gets Ctrl-C? The answer is **process groups**:

- Every pipeline gets its own process group.
- The terminal remembers one **foreground group**.
- Ctrl-C and Ctrl-Z send a signal to *everyone in that group*, and nobody else.

So a shell does job control by changing which group is in front. Here's a real session, from `strace`. Bash is process 72330:

**You type `sleep 5`:**

```text
72330 clone(...) = 72341
72330 setpgid(72341, 72341)             parent: put it in its own group
72341 setpgid(72341, 72341)             child: the same, in case I'm first
72341 ioctl(255, TIOCSPGRP, [72341])    child: give my group the terminal
72341 execve("/usr/bin/sleep", ["sleep", "5"], ...)
```

**You press Ctrl-Z:**

```text
72341 --- SIGTSTP {si_signo=SIGTSTP, si_code=SI_KERNEL} ---
72341 --- stopped by SIGTSTP ---
72330 wait4(...) = [{WIFSTOPPED(s) && WSTOPSIG(s) == SIGTSTP}]
72330 ioctl(255, TIOCSPGRP, [72330])    bash takes the terminal back
```

`si_code=SI_KERNEL` proves that the keyboard driver sent it. Bash didn't. It was asleep in `wait4`, and found out when that returned.

**You type `bg`:**

```text
72330 kill(-72341, SIGCONT)             wake the whole group
```

A negative number means "the group". The program runs again, but the terminal stays with bash.

**You type `fg`:** it's the same wake-up call, with the terminal handed over and a `wait4`.

Descriptor 255 is bash's private connection to the terminal, kept out of the way of your redirections.

## Giving away the terminal

```asm src=sys fn=give_terminal_to from=0x5b to=0xf4
65: 0x16 is 22: `SIGTTOU`
74: 21: `SIGTTIN`
83: 20: `SIGTSTP`
92: 17: `SIGCHLD`
bd: block all four
c2: the terminal, fd 255
c8: the new owner
cb: hand it over
d2: did it fail?
e3: remember who has it
ea: put the signals back
```

Why block signals first? If a *background* process tries to change the terminal, the kernel stops it with `SIGTTOU`. The child calls this function while it's still technically in the background. Without the blocking, it would freeze itself.

:::recap
- A signal handler should only leave a note. Bash acts on it between commands.
- A killed process gives status 128 + the signal number.
- Ctrl-C and Ctrl-Z go to the terminal's foreground process group.
- Job control is `setpgid`, plus handing the terminal back and forth.
:::

:::lab Crack the code
A command ends with status 141. What happened?
>>>
141 - 128 = 13, which is `SIGPIPE`: it was writing to a pipe that nobody was reading any more. Try `yes | head -1; echo ${PIPESTATUS[0]}`. `kill -l 141` translates it for you.
:::

:::lab Responsive traps
Write a script that prints `tick` on `SIGUSR1` *immediately*, even while waiting for `sleep 60`.
>>>
```bash
trap 'echo tick' USR1
sleep 60 & pid=$!
while kill -0 "$pid" 2>/dev/null; do wait "$pid"; done
```
`wait` is interrupted by the signal and the trap runs. The loop goes back to waiting until `sleep` is really finished.
:::

:::lab The untouchables
Try `trap 'echo no' KILL`. Why can't it work, whatever bash does?
>>>
The kernel refuses `sigaction` for `SIGKILL` and `SIGSTOP`. They have to work on any program, however broken. Bash accepts the `trap` command, but the handler is never installed.
:::
