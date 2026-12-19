# The Command Tree in Memory

The parser is done. What exactly did it make? Let's stop bash and look at the bytes. This chapter is a treasure hunt through memory, and everything in it came out of a live `gdb` session.

The command is:

```bash
ls -l | wc -l > out
```

## One struct to rule them all

Every command, of any kind, is a `COMMAND`:

```text
offset   size   struct command
  0       4     enum command_type type
  4       4     int flags
  8       4     int line
 12       4     (hole)
 16       8     REDIRECT *redirects
 24       8     union { ...pointer to the details... } value
                total: 32 bytes
```

The `type` says what kind of command it is:

| Type | Command | Type | Command |
|---|---|---|---|
| 0 | `for` | 8 | `until` |
| 1 | `case` | 9 | `{ ...; }` |
| 2 | `while` | 10 | `(( ))` |
| 3 | `if` | 11 | `[[ ]]` |
| 4 | a simple command | 12 | `for (( ))` |
| 5 | `select` | 13 | `( ... )` |
| 6 | a connection: <code>&#124;</code> `;` `&&` `&` | 14 | `coproc` |
| 7 | a function definition | | |

The `value` is a union: one 8-byte pointer, whose meaning depends on `type`. In the C source there are fourteen names for it. In machine code there's just `[r10+0x18]`.

## Digging in

Stop at `execute_command_internal`. The first argument, in `rdi`, points to the tree:

```text
(gdb) x/4gx command
0x5555556bd1e0:  0x0000000000000006   0x0000000000000000
0x5555556bd1f0:  0x0000000000000000   0x00005555556bd1b0
```

Decode it by hand, with the offsets above:

- Offset 0: `type` = **6**, a connection.
- Offset 4: `flags` = 0.
- Offset 16: `redirects` = NULL. The `> out` belongs to `wc`, not to the whole pipeline.
- Offset 24: `value` = `0x5555556bd1b0`. Follow it.

```text
(gdb) p *command->value.Connection
  first     = 0x5555556bcf90
  second    = 0x5555556bd0a0
  connector = 124
```

124 is the ASCII code for `|`. There's our pipe. `first` and `second` are each another `COMMAND`.

Follow `first`. It has type 4, simple, and leads to a `SIMPLE_COM` with a list of words:

```text
(gdb) x/2gx ...->words
0x5555556bcfe0:  0x00005555556bd000   0x00005555556bcf10
                 next item            the word itself
(gdb) p *...->words->word
  word  = 0x5555556bcf30 "ls"
  flags = 0
```

A `WORD_LIST` is a linked list. Each node has a `next` and a `word`, 8 bytes each. And the `WORD_DESC` has a pointer to the text, plus flags saying things like "contains a `$`" or "was quoted".

## The whole picture

```dot dir=TB
c[label="COMMAND\ntype 6: connection"];n[label="CONNECTION\nconnector '|'",fillcolor="#7a2459"];a[label="COMMAND\ntype 4: simple"];b[label="COMMAND\ntype 4: simple"];s1[label="SIMPLE_COM"];s2[label="SIMPLE_COM"];w1[label="\"ls\"",fillcolor="#15533a"];w2[label="\"-l\"",fillcolor="#15533a"];w3[label="\"wc\"",fillcolor="#15533a"];w4[label="\"-l\"",fillcolor="#15533a"];r[label="REDIRECT\nfd 1 > \"out\"",fillcolor="#7a4a14"];c->n;n->a[label="first"];n->b[label="second"];a->s1;b->s2;s1->w1[label="words"];w1->w2[label="next"];s2->w3[label="words"];w3->w4[label="next"];s2->r[label="redirects"];{rank=same;w1;w2};{rank=same;w3;w4}
```

## The redirection

```text
(gdb) p *...->second->value.Simple->redirects
  next        = 0x0
  redirector  = 1                      which fd to change
  flags       = 577                    flags for open()
  instruction = r_output_direction     what kind: >
  redirectee  = "out"                  the file
```

577 looks odd until you write it in octal, 01101:

| Bits | Name | Meaning |
|---|---|---|
| 01 | `O_WRONLY` | open for writing |
| 0100 | `O_CREAT` | create it if it's missing |
| 01000 | `O_TRUNC` | empty it first |

So the parser already worked out the exact argument for the `open` syscall. When the time comes, the executor just passes it on. **The file isn't opened yet.** Nothing has run. This is only a plan.

:::tip The same number, twice
Chapter 23's assembly shell contains the line `mov esi, 577`. Now you know why.
:::

## Building a list backwards

Where do the nodes come from? From `make_word_list`, and it has a trick:

```asm src=sys fn=make_word_list
4: how many nodes are in our spare pile?
c: none: go and ask malloc
e: the pile itself
15: take one off the top
20: there's our node
24: `node->word = word`
28: `node->next = next`
2b: done: a dozen instructions, no malloc
30: the slow path: save our arguments
38: we need 16 bytes
42: ask the allocator
50: `node->word = word`
54: `node->next = next`
```

The shell creates and frees these 16-byte nodes constantly, so bash keeps a pile of used ones. Taking one off the pile is much quicker than calling `malloc`.

The list also gets built *backwards*. Each new word is put at the front, because adding to the front of a linked list is instant. When the command is complete, bash reverses the list once.

:::deep How freed nodes get poisoned
When `dispose_words` returns a node to the pile, it fills it with a junk pattern. If some buggy code keeps using the freed node, it follows a ridiculous pointer and crashes at once, which is much easier to find than silent corruption. You can see the junk being loaded into `xmm0` in that function's disassembly.
:::

## How big is a command?

Count the structs for `ls -l | wc -l > out`: three `COMMAND`s (32 bytes each), one `CONNECTION` (32), two `SIMPLE_COM`s (24), four words (16 for the node, 16 for the descriptor, plus the text), and one `REDIRECT` (48) with its filename. Around 400 bytes, before malloc's own overhead. Every one of them will be walked by the executor, and then freed.

:::recap
- A `COMMAND` is a type, some flags and a pointer to the details.
- Words are linked lists of 16-byte nodes.
- Redirections are stored as a plan, complete with `open` flags.
- Bash keeps piles of used nodes to avoid calling `malloc`.
:::

:::lab Read a tree
In `gdb`, break on `execute_command_internal`, then run `--norc -c 'true && echo hi; echo bye'`. What is the `type` at the top, and what is its `connector`?
>>>
Type 6, a connection, with connector 59, which is the ASCII code for `;`. Its `first` is another connection for `&&`. The connector there isn't a character: it's 288, the parser's token number for `AND_AND`.
:::

:::lab Print it back
Bash can turn a tree back into text. Define `f() { ls -l|wc -l>out; }` and run `declare -f f`. What changed, and why?
>>>
The spacing and line breaks are now bash's own style, because the original text is gone. Bash walked the tree and printed it fresh. Comments disappear for the same reason.
:::

:::lab Find the flag
`W_QUOTED` is bit 1 (value 2) and `W_HASDOLLAR` is bit 0 (value 1). What `flags` would you expect for `"$x"`? Check with `gdb`.
>>>
3: it has a dollar sign and it's quoted. Use `--norc -c 'echo "$x"'` and print `command->value.Simple->words->next->word->flags`.
:::
