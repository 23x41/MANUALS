# Memory: malloc and Strings

Bash never stops asking for memory. Every word, every node, every variable and every expansion is a small block from `malloc`. So what is `malloc`, and why are some ways of building a string so much slower than others?

## Whose malloc?

Bash comes with its own `malloc`, in `lib/malloc/malloc.c`. But the binary on your system doesn't use it:

```console
$ readelf --dyn-syms -W /bin/bash | grep ' malloc@'
   ... UND malloc@GLIBC_2.2.5
```

`UND` means "undefined here, find it elsewhere". Debian builds bash to use glibc's. It's better tested against attacks and shares memory pages with everything else on the system. The debug build in this book was made the same way, so that the two behave alike.

## How glibc's malloc works, in one page

`malloc` can't ask the kernel each time. That would be a syscall for every word you type. It gets big pieces (with `brk`, which extends the heap, or `mmap`) and cuts them up.

Each block has a hidden header in front:

```stack
p - 8 | size, plus some flag bits | the header | 3
p | your bytes | what malloc returns | 1
p + 8 | your bytes |  | 1
```

You can see one in the Chapter 11 dump. Straight after the 32-byte `COMMAND`, there it was:

```text
0x5555556bd200:  0x0000000000000000   0x0000000000000021
```

`0x21` is the header of the *next* block: size 32, with the lowest bit meaning "the block before me is in use".

Sizes are rounded up to a multiple of 16, with the header included. Ask for 1 byte and you use 32. So the two-letter word `ls` costs 32 bytes of heap for its text alone.

`free` doesn't give anything back to the kernel. It puts the block on a list of free blocks of that size. The next `malloc` of the same size takes it straight off the list. For small sizes that takes a couple of dozen instructions, and no syscall.

## Bash's extra layer

Even that is too slow for the two kinds of node bash uses the most. You met `wlcache` in Chapter 11. Here is its twin, for word descriptors:

```asm src=sys fn=alloc_word_desc
4: how many are in the pile?
c: none: use malloc
e: the pile
15: take the top one
20: here it is
24: `flags = 0`
2b: `word = NULL`
32: done
38: the slow way
3c: 16 bytes
41: ask `xmalloc`
46: `flags = 0`
4d: `word = NULL`
```

It's the same idea as malloc's own lists, but with no function call, no header to check and no choice of size.

## Copying: the real cost

This small idiom is all over bash's source:

```c
#define savestring(x) (char *)strcpy (xmalloc (1 + strlen (x)), (x))
```

Measure the string, allocate, copy. C strings don't know their own length, so `strlen` has to look at every byte to find the end. Then `strcpy` goes over them all again.

Now think about `$x` in `echo $x`. The value is copied out of the variable, into an expansion buffer, perhaps into another for splitting, then into a new word. For a short string that's nothing. For a 1 MB string it adds up.

## Two ways to grow a string

```bash
s=$s"x"        # A: expand s, build a new string, assign it
s+=x           # B: append
```

They give the same result. Here's the time per step:

```bars
A: `s=$s"x"`, 20,000 times | 26.9 | 26.9 µs
B: `s+=x`, 100,000 times | 1.8 | 1.8 µs
```

A is fifteen times slower, and it gets *worse* as the string grows. Each step copies the entire string, several times over. Step 1 copies 1 byte. Step 20,000 copies 20,000 bytes. Add it all up and the work grows with the **square** of the length. Double the string, and the time goes up four times.

B doesn't escape completely. It still needs the string's length each time. But it can extend the block it already has with `realloc`, rather than building everything anew.

:::tip For big jobs, use an array or one `printf`
Collect pieces with `parts+=("$x")`, then join them once at the end: `printf -v s '%s' "${parts[@]}"`. Each piece gets copied a fixed number of times.
:::

## Where the memory goes

```console
$ grep -E 'Rss|Shared_Clean|Private' /proc/$$/smaps_rollup
Rss:                3608 kB      everything in physical memory
Shared_Clean:       2272 kB      code, shared with other processes
Private_Clean:      1048 kB
Private_Dirty:       288 kB      truly this bash's own
```

`ps` says 3.6 MB, but only 288 KB of that was actually written by this process. Ten shells don't cost ten times as much. Their code pages are the same physical memory.

:::recap
- Debian's bash uses glibc's `malloc`.
- Each block has an 8-byte header, and the smallest takes 32 bytes.
- `free` keeps blocks for reuse, so the second `malloc` is fast.
- Use `s+=x`, never `s=$s"x"`, in a loop.
:::

:::lab See the square
Time `s=; for ((i=0;i<N;i++)); do s=$s"x"; done` with N = 10000, 20000 and 40000. What does doubling N do?
>>>
About four times the time, not two. On this machine: 0.146 s, then 0.542 s, then 2.090 s.
:::

:::lab Read a header
In `gdb`, after `p command` at a breakpoint, run `x/gx (char*)command - 8`. What size is it, and why isn't it 32?
>>>
`0x31`: 48 bytes, plus the "previous block in use" bit. The struct needs 32 and the header 8, which makes 40, rounded up to a multiple of 16.
:::

:::lab Does it shrink?
In a fresh bash, look at `Rss` in `/proc/$$/smaps_rollup`, then run `x=$(head -c 50000000 /dev/zero | tr '\0' a)`, look again, then `unset x` and look once more.
>>>
It jumps by about 49 MB (here, from 3,636 kB to 52,596 kB), then drops back to 3,764 kB after `unset`. Very large blocks come straight from `mmap`, so `free` can return them to the kernel at once. Thousands of small blocks would mostly stay with the process.
:::
