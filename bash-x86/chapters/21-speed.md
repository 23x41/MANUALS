# Why Your Loop Is Slow

You now know everything you need to make bash fast. This chapter puts numbers on it.

All times are the best of five runs on a Ryzen 7 3700X. Yours will differ. The *ratios* will look much the same.

## The price list

```bars
a simple syscall | 0.14 | 0.14 µs
`((1<2))` | 1.27 | 1.3 µs
`:` in a `for` loop | 1.28 | 1.3 µs
`[[ 1 -lt 2 ]]` | 1.61 | 1.6 µs
`[ 1 -lt 2 ]` | 2.37 | 2.4 µs
`x=${p##*/}` | 2.50 | 2.5 µs
calling a function | 3.06 | 3.1 µs
`x=${ echo hi; }` | 19.2 | 19 µs
`(:)` a subshell | 259.7 | 260 µs
`x=$(echo hi)` | 317.9 | 318 µs
`/usr/bin/true` | 518.6 | 519 µs
`x=$(basename /a/b/c)` | 759.8 | 760 µs
<code>echo hi &#124; cat</code> | 780.9 | 781 µs
```

(Each includes the loop around it, about 1.3 to 1.6 µs.)

There are two worlds here. Things that stay inside bash cost **1 to 4 µs**. Things that create a process cost **250 to 800 µs**. Between the two is a gap of about a hundred times.

So the first rule is nearly the only rule: **don't fork in a loop.**

## Rule 1: use what bash already has

| Instead of | Write | Faster by about |
|---|---|---|
| `$(basename "$p")` | `${p##*/}` | 300× |
| `$(dirname "$p")` | `${p%/*}` | 300× |
| <code>$(echo "$x" &#124; tr a-z A-Z)</code> | `${x^^}` | hundreds |
| <code>$(echo "$x" &#124; cut -d: -f1)</code> | `${x%%:*}` | hundreds |
| `$(cat file)` | `$(<file)` | skips the `execve` |
| `$(date +%s)` | `$EPOCHSECONDS` | hundreds |
| `$(seq 1 100)` | `{1..100}` | hundreds |
| `$(expr $a + 1)` | `$((a+1))` | hundreds |

The first row is measured: 759.8 µs against 2.5 µs. Look at what `basename` involves: a pipe, a fork, a page table copy, an `execve`, the loader resolving libc, the locale, one `write`, an exit, a signal and a `wait4`. All that to find the last slash in eight characters.

## Rule 2: let one program do all the lines

Add up 20,000 numbers in a file:

```bars
`while read -r l; do ((s+=l)); done < nums` | 83.13 | 83 ms
`awk '{s+=$1} END{print s}' nums` | 5.34 | 5 ms
```

`awk` pays for one fork and one `execve`, and then it's 15 times faster overall. One process for the *whole file* is a bargain. One process for *each line* is a disaster: 20,000 × 0.5 ms would be 10 seconds.

## Rule 3: know how `read` reads

Bash's `read` has a peculiar problem. It must take **exactly one line** and no more, because the next command might want the rest of the input.

If the input is a file, it can read a block and then move back:

```text
read(0, "ab\ncd\n", 4096)      = 6      got two lines, wanted one
lseek(0, -3, SEEK_CUR)         = 3      give three bytes back
read(0, "cd\n", 4096)          = 3      the next `read`
```

You can't move back in a pipe. So from a pipe it does this:

```text
read(0, "c", 1)                = 1
read(0, "d", 1)                = 1
read(0, "\n", 1)               = 1
```

**One syscall for each character.** At 0.14 µs or more each, long lines get expensive. Measured on 20,000 short lines:

```bars
`while read ...; done < nums` | 75.45 | 75 ms
<code>cat nums &#124; while read ...</code> | 92.39 | 92 ms
`mapfile -t a < nums`, then `for` | 31.00 | 31 ms
```

The gap between the first two grows with the length of the lines. `mapfile` (also called `readarray`) reads everything, so it never has to be careful about what comes after.

## Rule 4: prefer syntax to commands

`[[ ]]` and `(( ))` are understood by the parser. `[ ]` is an ordinary command whose words go through every stage of expansion. Counting instructions:

```bars
`((1<2))` | 8373 | 8,373
`[[ 1 -lt 2 ]]` | 14915 | 14,915
`[ 1 -lt 2 ]` | 26645 | 26,645
```

It won't save a slow script, but `[[ ]]` is also safer with empty variables and spaces. You get the speed for free.

## What the CPU sees

An empty `for ((...))` loop costs about 13,800 instructions per trip, and takes 1.6 µs. Over 1.6 µs at around 4 GHz that's roughly 6,400 cycles, so about **two instructions per cycle**. That isn't bad! Modern CPUs run several instructions at once, and bash does allow some of that.

So bash isn't slow because the CPU is struggling. It's slow because it's being asked to run 13,800 instructions where a compiled loop would need two or three. A few reasons why it isn't faster still:

- **Pointers to pointers.** Trees and linked lists mean that each step needs the previous load to finish before the next can start.
- **Jumps that are hard to guess.** The `switch` in the executor goes somewhere different almost every time. When the CPU guesses wrong, it throws away work, around 15 to 20 cycles.
- **Text everywhere.** Numbers are turned into text and back again.

:::deep Measure it yourself with `perf`
The estimate above divides instructions by time. If `perf` is allowed on your system, you can get the real numbers:

`perf stat -e cycles:u,instructions:u,branch-misses:u bash --norc -c 'for ((i=0;i<100000;i++)); do :; done'`

Many systems block this for normal users. `sudo` gets around it, or an administrator can lower `kernel.perf_event_paranoid`.
:::

## A real makeover

Before: one line of output per file, and about half a dozen processes to make each one.

```bash
for f in $(ls *.log); do
  name=$(echo "$f" | sed 's/\.log$//')
  lines=$(cat "$f" | wc -l)
  echo "$name $lines"
done
```

After: one `wc` for everything, and one subshell for the loop.

```bash
shopt -s nullglob
files=(*.log)
((${#files[@]})) && wc -l -- "${files[@]}" |
while read -r n f; do
  [[ $f == total ]] || printf '%s %s\n' "${f%.log}" "$n"
done
```

With 1,000 files, the first needs thousands of forks. The second needs two. It's also *correct* for file names with spaces, which the first one isn't. Fast bash and safe bash are often the same thing.

:::warn Don't overdo it
A script that runs once a day and takes 0.4 seconds is fine. Make it clear first. Come back to this chapter when you have a loop that runs thousands of times.
:::

:::recap
- Inside bash: a microsecond or three. With a new process: hundreds.
- `${x##*/}` beats `$(basename "$x")` by 300 times.
- Hand whole files to `awk`, `sort` or `grep`.
- `read` from a pipe makes one syscall per character.
:::

:::lab Find the forks
Run `strace -f -c -e trace=clone,execve ./yourscript` on one of your own scripts. How many `clone` calls are there? Where do they come from?
>>>
It depends on your script. If the count goes up with the size of the input, there's a fork inside a loop, and that's the place to start.
:::

:::lab Long lines
Make a file with one line of a million characters: `head -c 1000000 /dev/zero | tr '\0' a > big; echo >> big`. Compare `read -r x < big` with `cat big | { read -r x; }`.
>>>
The pipe version makes about a million `read` calls. Here it took 0.327 s. The file version needed 247 reads and 0.017 s.
:::

:::lab Race yourself
Count the words in a large text file in pure bash, then with `wc -w`. How big does the file have to be before `wc` wins?
>>>
Tiny. Starting `wc` costs about half a millisecond, which is the time bash needs for a few hundred simple commands. Past a hundred lines or so, `wc` is ahead for good.
:::
