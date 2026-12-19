# Parsing: From Characters to Meaning

The parser's job is to turn the characters `ls -l | wc -l > out` into a tree that says "a pipe, with these two commands". It works in two layers. The **lexer** groups characters into words. The **parser** groups words into commands.

## Layer 1: the lexer

The lexer chops input into **tokens**:

```text
ls -l | wc -l > out

WORD  WORD  '|'  WORD  WORD  '>'  WORD  '\n'
"ls"  "-l"       "wc"  "-l"       "out"
```

Bash's lexer is `read_token`. It's handwritten, and much trickier than most, because shell syntax depends so much on context. Is `if` a keyword? In `if true`, yes. In `echo if`, no. Is `a=(1 2)` an assignment or a syntax error? That depends on where it is.

So the lexer keeps a set of state flags called `parser_state`, with names like `PST_CASEPAT` ("in a `case` pattern") and `PST_CONDCMD` ("inside `[[ ]]`").

### A fast table for characters

For each character, the lexer has to ask: is this special? Is it a blank? A quote? Rather than a chain of comparisons, bash has an array called `sh_syntaxtab` with one entry of bit flags for each possible byte.

```nasm
movzx  eax, al                     ; the character, 0..255
mov    eax, [sh_syntaxtab + rax*4] ; its flags
test   eax, FLAG                   ; one bit per question
```

One load answers about fifteen different yes/no questions at once. (This snippet shows the idea. It isn't copied from bash.)

## Layer 2: the parser

The grammar lives in `parse.y`. It's written as rules, and a tool called **bison** turns them into C. A simplified rule looks like this:

```text
pipeline:  pipeline '|' newline_list pipeline
              { $$ = command_connect ($1, $4, '|'); }
         | command
              { $$ = $1; }
```

"A pipeline is a pipeline, a bar and another pipeline, or just a command." The part in braces is C code that runs when the rule matches. `$1` is whatever the first item produced.

### The table machine

Bison doesn't write an `if` for every rule. It generates a small engine and several big tables. `yyparse` is that engine, and it's the second-largest function in bash. Its numbers:

| Constant | Value | Meaning |
|---|---|---|
| `YYNSTATES` | 358 | how many states the machine can be in |
| `YYNRULES` | 180 | how many grammar rules |
| `YYNTOKENS` | 63 | how many kinds of token |
| `YYINITDEPTH` | 200 | the starting stack depth |
| `YYMAXDEPTH` | 10000 | the deepest nesting allowed |

The machine has a stack of states, and only two real moves:

- **Shift**: push this token, and go to a new state.
- **Reduce**: a rule is complete. Pop its pieces, run its code, push the result.

Follow `ls | wc`:

| Stack | Next token | Move |
|---|---|---|
| *(empty)* | `ls` | shift |
| `ls` | <code>&#124;</code> | reduce: word → command → pipeline |
| pipeline | <code>&#124;</code> | shift |
| pipeline <code>&#124;</code> | `wc` | shift |
| pipeline <code>&#124;</code> `wc` | newline | reduce: word → command → pipeline |
| pipeline <code>&#124;</code> pipeline | newline | reduce: connect them! |
| pipeline | newline | done |

### The engine in machine code

This is the heart of it, the code that decides between shift and reduce:

```asm src=sys fn=yyparse from=0x14e to=0x1cd
14e: state 128 is special: it means "accept"
15b: the current state
15e: `yypact[state]`: what could happen here?
166: -215 means "don't even look, just use the default"
173: do we already have a token waiting?
179: -2 means "no"
17c: then go and call the lexer
1a0: add the token number to get a table index
1a9: is it outside the table?
1c0: `yycheck[index]`: is this entry really for our token?
1c5: if not, use the default action
```

Four tables, a handful of compares, no text in sight. The whole grammar of the shell has become arrays of small numbers.

When a rule is complete, its C code has to run. There are 180 rules, so bison made a `switch`, and you know what the compiler does with those:

```asm src=sys fn=yyparse from=0x23a to=0x265
24a: rule numbers go up to 180 (0xb4)
252: the jump table
25b: `table[rule]`
262: run that rule's code
```

:::tip Why so many tables?
They're compressed. A plain table would need 358 states × 63 tokens = 22,554 entries, mostly empty. Bison overlaps the rows so that the gaps in one hold the entries of another. `yycheck` records who owns each slot.
:::

## The frame is huge

Look at the start of `yyparse`:

```asm src=sys fn=yyparse from=0x19 to=0x48
19: start in state 0
1e: 3,736 bytes of locals!
25: the canary
38: the first 200 values live here, on the stack
40: the current capacity, 200
```

The state and value stacks begin as plain arrays in the function's own frame. Nest deeper than 200 and `yyparse` moves them to the heap with `malloc`, doubling each time up to 10,000. Nearly every command you'll ever type fits in the fast version.

## Why `$(...)` is hard

What does the lexer do with `echo $(ls | wc -l)`? Everything inside the parentheses is *itself* shell code, and could contain quotes, comments, even a `case` with an unbalanced `)`. Since version 5.2, bash handles this by calling the parser **from inside the lexer**. `yyparse` runs recursively, parses the inner command properly, and then turns it back into text to be run later.

:::warn Parsed once, run from text
That last part surprises people. The result of parsing `$(...)` is converted back to a string, and it's parsed again when it's executed. So a command substitution in a loop is parsed on every trip round.
:::

## When it goes wrong

If no action fits, the machine is stuck, and you get:

```text
bash: syntax error near unexpected token `|'
```

"Unexpected" is meant literally: in this state, the table has no entry for that token. Bash parses one complete command at a time, which is why a script can run half its lines before it hits a syntax error on line 90.

:::recap
- The lexer makes tokens. The parser makes trees.
- `yyparse` is a small engine that is driven by tables.
- Shift pushes a token. Reduce runs a rule's C code.
- Scripts are parsed one command at a time, not all at once.
:::

:::lab Half a script
Write a script with `echo one` on line 1 and `fi` on line 2. Does `echo one` run? What about `bash -n script`?
>>>
Yes, `one` is printed, and then you get the syntax error. `bash -n` only parses, so it reports the error without running anything. That makes `bash -n` a cheap safety check.
:::

:::lab All in one
Now wrap the same two lines in `{` and `}`. What happens to `echo one`?
>>>
It doesn't run. The braces make it a single command, which must parse completely before any of it can run. Some installer scripts wrap everything in a function for this reason: a half-downloaded script does nothing.
:::

:::lab Break the machine
Where does the `yypact` check at `+166` go if it sees -215? Find the target and explain what happens there.
>>>
To `+2f0`, which loads `yydefact[state]`, the default rule for this state. If that's 0, there's no default and it's a syntax error. Otherwise, it reduces by that rule without looking at the next token.
:::
