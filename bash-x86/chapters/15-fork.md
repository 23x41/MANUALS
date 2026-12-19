# Fork: One Bash Becomes Two

To run `ls`, bash first makes a complete copy of itself. Then the copy turns into `ls`. This sounds mad the first time you hear it. It turns out to be the best idea in Unix.

## Why copy yourself?

Between copying and becoming `ls`, there's a moment when the child is *still bash*, running bash's own code. In that moment it can change its own file descriptors, signal settings and process group, with no effect on the parent. That gap is where all redirections happen.

```dot dir=TB
p[label="bash (parent)"];f[label="fork()",fillcolor="#7a2459"];p2[label="bash (parent)\nwaits"];c[label="bash (child)\nstill bash! sets up\npipes, files, signals",fillcolor="#4b3a80"];e[label="execve()",fillcolor="#7a2459"];l[label="ls",fillcolor="#15533a"];p->f;f->p2;f->c;c->e->l;l->p2[label="exit status",style=dashed]
```

## `make_child`

All of bash's forks go through one function. First it blocks three signals:

```asm src=sys fn=make_child from=0x67 to=0xba
67: an empty set of signals
71: 0x11 is 17: `SIGCHLD`, "a child has finished"
7b: add it
80: 2: `SIGINT`, Ctrl-C
8f: 15: `SIGTERM`, "please quit"
99: add it
a6: an empty set to hold the old mask
ae: the set to block
b3: `SIG_BLOCK` is 0
b5: from now on, these three have to wait
```

Why? Imagine the child finishes so fast that `SIGCHLD` arrives *before* the parent has written down the child's number. The handler would be told about a process that bash has never heard of. Blocking the signal closes that window.

Then comes the fork itself:

```asm src=sys fn=make_child from=0xe5 to=0x12e
e5: are we reading a script through a buffer?
fb: then move the file position back to what we've really used
100: **one process goes in, two come out**
105: up to 5 tries left
10a: the first wait is 1 second
110: save the result
112: negative?
114: no: it worked
11a: yes: what went wrong?
122: 0xb is 11: `EAGAIN`, "too many processes"
125: any other error is fatal
12b: one fewer try
```

If the system is out of processes, bash waits 1 second, then 2, then 4, then 8 before giving up. That's the "fork: retry: Resource temporarily unavailable" message.

The value in `eax` after `fork` is how the two copies tell themselves apart:

| `eax` | You are |
|---|---|
| 0 | the child |
| positive | the parent, and this is the child's process ID |
| negative | still alone: it failed |

Same code, same registers, same stack, one different number.

:::tip The line at `+fb`
When bash reads a script, it reads a big chunk at a time. If a child shares that file and reads from it, it would start from the wrong place. So bash moves the position back with `lseek` before forking. It's the reason `ssh` in a `while read` loop can eat the rest of your input file: the child shares the parent's position in it.
:::

## There is no `fork` syscall any more

Well, there is, but glibc doesn't use it:

```asm src=libc fn=_Fork from=0x1c to=0x79
2c: the flags (decoded below)
31: where the child should store its thread ID
38: 0x38 is 56: the syscall `clone`
3d: **the split happens here**
3f: an error?
49: am I the parent?
4b: yes, go that way
4d: the child carries on from here
72: 0x111 is 273: `set_robust_list`
77: some housekeeping for locks in the child
```

`clone` can create anything from a thread to a full process, depending on the flags. `0x1200011` is:

| Bits | Name | Meaning |
|---|---|---|
| `0x01000000` | `CLONE_CHILD_SETTID` | write the child's ID into its memory |
| `0x00200000` | `CLONE_CHILD_CLEARTID` | clear it when the child exits |
| `0x11` (17) | `SIGCHLD` | send the parent this signal at the end |

What's *missing* matters more. There's no `CLONE_VM`, so memory isn't shared. No `CLONE_FILES`, so each has its own table of file descriptors. That's what makes it a process and not a thread.

## The copy that isn't a copy

Bash uses about 3.6 MB of memory. Does `fork` copy all of that? No. It cheats, beautifully.

Memory is divided into 4,096-byte **pages**. Each process has a **page table** saying where its pages really are. `fork` copies only the *table*. Both processes now point at the same physical pages, all marked read-only.

```stack
parent: page 7 | physical page A | shared, read-only | 2
child: page 7 | physical page A | the same memory! | 2
```

Reading is fine. When either one *writes*, the CPU refuses and raises a **page fault**. The kernel sees what's going on, copies that single page, and lets the write go ahead:

```stack
parent: page 7 | physical page A | writable again | 1
child: page 7 | physical page B | its own private copy | 3
```

This is **copy-on-write**. Pages that nobody writes to are never copied. If the child runs `execve` a moment later, nearly all the copying has been avoided.

## What it costs

`labs/forkcost.c` measures it. First it fills some memory, then it times `fork` plus an immediate exit in the child:

```bars
0 MB in use | 165.3 | 165 µs
1 MB | 233.0 | 233 µs
4 MB | 297.4 | 297 µs
16 MB | 346.3 | 346 µs
64 MB | 438.1 | 438 µs
`fork` + `execve` + wait | 505.1 | 505 µs
```

The data is never copied, but the page *table* is, and bigger processes have bigger tables. So **a bash script that has loaded a lot of data forks more slowly** than one that hasn't.

How much more slowly? Here are 500 trips round `for i in {1..500}; do (:); done`, before and after loading an array of a million elements:

```bars
small bash | 0.178 | 0.18 s
after `a=({1..1000000})` | 6.195 | 6.2 s
```

**Thirty-five times slower**, and the loop never touches the array. Each new child has to be given a page table for all that memory, and then it has to be torn down again. If your script gets slower and slower as it collects data, this is the first thing to suspect.

Compare 165 µs for a fork with 0.14 µs for a simple syscall: over a thousand times more. Creating a process is the most expensive thing a shell does, and it does it all the time.

## The child's first moments

Back in `make_child`, `eax` is 0 and the child runs this:

```src file=jobs.c lines=2344-2365
```

It puts itself in the right process group, restores the signal mask, and returns 0 to whoever called `make_child`. Meanwhile the parent notes the new process ID in its job table and unblocks its signals.

:::deep Who calls `setpgid`?
Both do. The parent and the child each try to put the child in its process group, because there's no telling which will run first. Whoever is second changes nothing. Chapter 18's trace shows the two calls next to each other.
:::

:::recap
- `fork` returns twice: 0 in the child, the process ID in the parent.
- Signals are blocked around it to avoid a race.
- glibc uses the `clone` syscall.
- Memory is shared until someone writes, one 4 KB page at a time.
- A fork costs hundreds of microseconds here, over 1,000 simple syscalls.
:::

:::lab See the sharing
In a script, run `grep -E 'Shared_Clean|Private_Dirty' /proc/$$/smaps_rollup`. Which number is the memory that truly belongs only to this bash?
>>>
`Private_Dirty`: pages this process has written to. On this machine it's 288 kB, while `Shared_Clean` is 2,272 kB: code shared with every other bash and libc user.
:::

:::lab Heavier forks
Time `for i in {1..500}; do (:); done` on its own, and then after `a=({1..1000000})`. What changed?
>>>
Enormously slower. Here it went from 0.18 to 6.2 seconds. A million array elements fill a lot of pages, so there's a bigger page table to copy at each fork. (Time only the loop, not the creation of the array.)
:::

:::lab Who am I?
Why does `echo $$ $BASHPID; (echo $$ $BASHPID)` print the same `$$` twice but a different `$BASHPID`?
>>>
`$$` was stored when the shell started, and the child got a copy of that memory. `$BASHPID` asks the kernel afresh each time, so it shows the child's own number.
:::
