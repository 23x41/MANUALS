# Builtins and Functions

You type a word. Bash has to decide what it means. Is it a function? A builtin? A program?

## The search order

For a normal command, `execute_simple_command` looks in this order:

1. If the word has a slash in it, it's a path. Skip the rest.
2. Is it a **function**?
3. Is it a **builtin**?
4. Search the **hash table** of commands already found.
5. Search every directory in **`PATH`**.

(Aliases aren't here. They're replaced much earlier, while the line is being read. `set -o posix` also moves a few special builtins ahead of functions.)

Because functions come first, you can replace anything: `cd() { builtin cd "$@" && ls; }`.

## Finding a builtin: binary search

There are 61 builtins enabled on this system. The table is sorted by name, so bash can use a binary search: look in the middle, then throw away half.

```asm src=sys fn=builtin_address_internal from=0x12 to=0x8e
12: how many builtins?
19: `high = count - 1`
23: the table
2a: `low = 0`
31: the first letter of what we're looking for
40: "too high": `high = mid - 1`
44: nothing left?
49: `low + high`
50: these four lines divide by 2, rounding
55: `mid = (low + high) / 2`
5a: `mid * 3`...
5e: ...`* 16`, so `mid * 48`
62: `r12 = &table[mid]`
65: its name
69: compare just the first letters
6f: different already? Skip `strcmp`
75: otherwise compare the whole names
7c: found it!
80: which half?
82: "too low": `low = mid + 1`
8b: not a builtin: return NULL
```

There's the multiply by 48 from Chapter 3: `sizeof(struct builtin)` is 48. Here's what is in each of those 48 bytes:

```text
offset  size   struct builtin
  0       8    char *name
  8       8    function pointer      <- the C function to call
 16       4    flags                 enabled? special?
 24       8    long_doc              text for `help`
 32       8    short_doc
 40       8    handle                for `enable -f` plugins
```

61 entries take at most 6 steps. Checking the first letter before calling `strcmp` makes most of those steps nearly free.

## What a builtin looks like

Every builtin is a C function that takes a list of words and returns a status. The simplest:

```asm src=sys fn=colon_builtin
4: return 0
```

And `true`? It's the *same function*. In the table, both names point to `colon_builtin`.

```text
{ ":",    colon_builtin, BUILTIN_ENABLED | STATIC_BUILTIN | SPECIAL_BUILTIN, ... }
{ "true", colon_builtin, BUILTIN_ENABLED | STATIC_BUILTIN | POSIX_BUILTIN,   ... }
```

Here is the start of a more typical one, `break`:

```asm src=sys fn=break_builtin from=0x17 to=0x4a
17: the argument list
1a: no arguments?
1f: the first word...
28: ...its text...
2b: ...does it start with `-` (0x2d)?
34: are we even inside a loop?
3a: 0 means no
46: not POSIX mode: print a complaint
48: but return 0 anyway
```

## Ten thousand instructions for nothing

Three instructions of `:` cost about 10,000 instructions to run. Measured with `icount`, minus the cost of starting bash:

```bars
`((1<2))` | 8373 | 8,373
`:` | 10215 | 10,215
`true` | 11295 | 11,295
`[[ 1 -lt 2 ]]` | 14915 | 14,915
`echo hello` | 17019 | 17,019
`x=hello` | 17504 | 17,504
`printf "%s\n" hello` | 24064 | 24,064
`[ 1 -lt 2 ]` | 26645 | 26,645
```

These count reading, parsing, running and freeing one command. Where does it go?

- The lexer and parser look at each character.
- `print_simple_command` rebuilds the command's text, for `$BASH_COMMAND` and job listings. You saw it at the top of `execute_simple_command`.
- The words are copied, then expanded, then copied again.
- Function lookup hashes the name. Builtin lookup searches the table.
- `$_` gets updated.
- `PIPESTATUS` gets updated. It's an *array*, so that means memory allocation.
- Everything is freed.

`[ ]` costs nearly twice as much as `[[ ]]`. `[` is an ordinary builtin: its arguments go through full expansion, splitting and globbing, and then the code has to work out what `1 -lt 2` means. `[[ ]]` is syntax, and the parser already understood it.

## Calling a function

Functions live in their own hash table, and the value is a `COMMAND` tree, ready to run. So calling one should be cheap, right? Look at this line from `execute_function`:

```src file=execute_cmd.c lines=5214-5214
```

**Bash copies the whole body of the function every time you call it.** Every node, every word. Then it runs the copy and frees it. It has to be safe, because a function could redefine *itself* while it's running.

After that, it:

1. Pushes a new variable scope, for `local`.
2. Adds to the `FUNCNAME`, `BASH_SOURCE` and `BASH_LINENO` arrays.
3. Replaces `$1`, `$2`, ... with the function's arguments.
4. Runs the copied tree.
5. Undoes all of the above.

Timed per call, loop included:

```bars
an empty loop | 1.605 | 1.6 µs
the loop, calling `f` | 3.058 | 3.1 µs
the loop, with `x=$(echo hi)` | 317.9 | 318 µs
```

So a function call is cheap next to a fork. Use functions freely. Just avoid calling them as `x=$(f)` in a hot loop.

:::tip Return values without a fork
In bash 5.3, `x=${ f; }` captures a function's output with no fork. In older versions, pass a variable *name* and use a nameref: `f() { local -n out=$1; out=result; }`, then `f x`.
:::

## Finding a program

If it's not a function or a builtin, bash searches `PATH`. Here's a failed search, in `strace`:

```text
newfstatat(AT_FDCWD, "/usr/local/sbin/nosuchcmd", ...) = -1 ENOENT
newfstatat(AT_FDCWD, "/usr/sbin/nosuchcmd", ...)       = -1 ENOENT
newfstatat(AT_FDCWD, "/usr/bin/nosuchcmd", ...)        = -1 ENOENT
...
clone(...) = 73010
[73010] write(2, "/bin/bash: line 1: nosuchcmd: co"..., 48)
[73010] exit_group(127)
```

One syscall for each directory. When a program is found, its path goes into a hash table, so the next time is instant. The `hash` command shows it:

```text
hits    command
   2    /usr/bin/ls
```

Now look at the end of that trace. Bash already knows the command doesn't exist, and **it forks anyway**. The child prints the error. A comment in the source explains it: "we want the error messages to be redirected". With `nosuchcmd 2> log`, the message must go into `log`, and redirections are done in the child.

:::recap
- Order: function, builtin, hash table, `PATH`.
- Builtins are found by binary search in a table of 48-byte entries.
- Even `:` costs about 10,000 instructions around its 3.
- Calling a function copies its body first.
- "command not found" costs a fork.
:::

:::lab Shadowing
Define `echo() { printf 'mine\n'; }`. What does `echo hi` print? How do you reach the builtin? And the program?
>>>
It prints `mine`. `builtin echo hi` skips functions. `/usr/bin/echo hi` or `env echo hi` runs the program. `unset -f echo` puts things back.
:::

:::lab A stale path
Run `ls` once, then `hash`. If someone moved `ls` to another directory on your `PATH`, what would happen? How would you fix it?
>>>
Bash would try the remembered path and fail with "No such file or directory". `hash -r` clears the table, and the search runs again. `shopt -s checkhash` makes bash double-check every time.
:::

:::lab Six steps
With 61 entries, why is 6 the most steps the binary search can need?
>>>
Each step rules out at least half. 61 → 30 → 15 → 7 → 3 → 1 → 0. That's 6 looks before nothing is left.
:::
