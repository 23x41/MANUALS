# Expansion: The Great Rewriting

You typed `echo $HOME/*.txt`. The program `echo` never sees a `$` or a `*`. By the time it runs, bash has rewritten the command. This stage is called **expansion**, and it's where most shell bugs are born.

`subst.c`, the file that does it, is 13,279 lines long. It's the biggest file in bash.

## The order is everything

Here's the real function, trimmed only at the ends:

```src file=subst.c lines=13246-13268
```

So the order is:

1. **Brace expansion**: `{a,b}` becomes `a b`.
2. **Tilde, parameter, command and arithmetic expansion**: `~`, `$x`, `$(cmd)`, `$((1+2))`, all in one pass from left to right.
3. **Word splitting**: the results are cut at spaces.
4. **Globbing**: `*.txt` becomes file names.
5. **Quote removal.**

Each step works on the result of the one before. This order explains puzzles that otherwise look like bugs.

:::you Why doesn't this work?
`n=3; echo {1..$n}` prints `{1..3}`. Braces are expanded *first*, when the word still says `$n`. Bash can't make sense of `1..$n` as a range, so it leaves it alone. Then `$n` becomes 3, but the brace step is already over.
:::

## One word becomes a list

Expansion takes a list of words and gives back another list, maybe longer, maybe shorter. With files `a.txt` and `b.txt` and `x="one two"`:

| Word | After `$` | After splitting | After globbing |
|---|---|---|---|
| `echo` | `echo` | `echo` | `echo` |
| `$x` | `one two` | `one`, `two` | `one`, `two` |
| `"$x"` | `one two` | `one two` (not split) | `one two` |
| `*.txt` | `*.txt` | `*.txt` | `a.txt`, `b.txt` |

How does bash know that the quoted one must not be split? Because of the flags from Chapter 11. Quotes are gone from the text quite early on, but `W_QUOTED` stays on the word, and quoted characters inside are marked with an invisible byte, `\001`.

:::warn Quote your variables
`rm $file` with `file="my notes.txt"` runs `rm` with *two* arguments, `my` and `notes.txt`. At machine level, the list just grew an extra node. `rm "$file"` keeps it to one.
:::

## Where does `$x` come from?

From a hash table lookup, which is Chapter 19's subject. For now, here's the entry point:

```asm src=sys fn=find_variable from=0x1f to=0x46
21: are we in the middle of a temporary assignment?
31: argument 1: the name
34: the real search, through every scope
39: not found?
3e: is it a *nameref* (`declare -n`)? One bit in `attributes`
42: then follow it to the real variable
44: otherwise return it
```

That `test BYTE PTR [rax+0x29], 0x8` is a nice little puzzle. `attributes` is at offset 40, which is 0x28. Offset 0x29 is its *second* byte. Bit 3 of byte 2 is bit 11 overall: `0x800`, which is `att_nameref`. The compiler tested just one byte, because that instruction is shorter.

## `$(cmd)`: a whole process for a string

Command substitution is the most expensive expansion by far. Here's `x=$(echo hi)` under `strace`, with the two processes separated:

```text
parent:  pipe2([3, 4], 0)               a pipe to carry the answer
parent:  clone(...) = 72977             a copy of bash
parent:  close(4)                       parent only reads
 child:  dup2(4, 1)                     child's stdout goes into the pipe
 child:  close(4)  close(3)
 child:  write(1, "hi\n", 3)            echo runs, here in the child
parent:  read(3, "hi\n", 4096) = 3
 child:  exit_group(0)
parent:  read(3, "", 4096) = 0          end of file: child is finished
parent:  wait4(-1, ...) = 72977
```

Then bash strips the trailing newline and puts the rest into the word. All that for two letters!

### The new way: `${ cmd; }`

Bash 5.3 added a version that runs in the *current* shell:

```text
memfd_create("anonopen", ...) = 3       a file that lives only in memory
dup2(1, 255)                            remember the real stdout
dup2(3, 1)                              stdout goes to that file
write(1, "hi\n", 3)
lseek(3, 0, SEEK_SET)                   rewind
read(3, "hi\n", 4096) = 3               read it back
dup2(255, 1)                            restore stdout
```

No `clone`. No second process. The measured difference:

```bars
`x=$(echo hi)` | 317.9 | 318 µs
`x=${ echo hi; }` | 19.2 | 19 µs
```

More than **16 times faster**. Note the space after `${` and the `;` before `}`: both are needed. Because it isn't a subshell, any variables the command sets will stick.

## Globbing: reading the directory

`echo *` needs a list of files, so bash has to ask for one:

```text
openat(AT_FDCWD, ".", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 3
getdents64(3, /* 3 entries */, 32768) = 72
getdents64(3, /* 0 entries */, 32768) = 0
```

`getdents64` returns the directory's entries. Bash checks each name against the pattern, sorts the matches, and turns each one into a node in the word list.

If *nothing* matches, the pattern is left as it was. That's why `ls *.xyz` complains about a file literally named `*.xyz`. `shopt -s nullglob` makes it vanish instead, and `shopt -s failglob` makes it an error.

:::deep "Argument list too long"
That error doesn't come from bash. The word list in bash's heap can be as long as you like. The limit is in the kernel: `execve` has to copy all the arguments into the new process, and it gives up with `E2BIG`. So `echo *` works in a directory with a million files (it's a builtin, no `execve`), while `ls *` fails.
:::

:::recap
- Braces, then `$` things, then splitting, then globs, then quote removal.
- Unquoted results get split and globbed. Quoted ones don't.
- `$(cmd)` costs a fork. `${ cmd; }` in bash 5.3 doesn't.
- Globs are expanded by bash, not by the command.
:::

:::lab Count the arguments
Predict what each prints, then run it: `set -- $x; echo $#` and `set -- "$x"; echo $#`, with `x="a  b  c"`.
>>>
3, then 1. The unquoted version is split at the spaces (a run of spaces counts as one break). The quoted version stays in one piece.
:::

:::lab A variable with a star
Try `v='*'; echo $v; echo "$v"` in a directory with files. Why are they different?
>>>
`$v` becomes `*`, and globbing happens *after* parameter expansion, so it turns into your file names. Quoting switches globbing off for that text, so the second one prints `*`.
:::

:::lab Does it stick?
Compare `n=0; x=$(n=5); echo $n` with `n=0; x=${ n=5; }; echo $n`. Explain using processes.
>>>
0, then 5. The first ran in a child process with its own copy of memory, and the child's `n` died with it. The second ran in the same process.
:::
