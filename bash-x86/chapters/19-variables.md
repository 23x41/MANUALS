# Variables, Hash Tables and Arrays

`x=5`. Where did the 5 go? Into a string, on the heap, pointed to by a struct, pointed to by a hash table entry. Let's go and find it.

## A variable is 48 bytes

```text
offset  size  struct variable
  0       8   char *name
  8       8   char *value
 16       8   char *exportstr       "name=value", ready for execve
 24       8   dynamic_value         a function, for $RANDOM etc.
 32       8   assign_func           a function called on assignment
 40       4   int attributes        exported? readonly? array?
 44       4   int context           how deep in function calls
```

With `greeting=hello` set, and bash stopped in `gdb`:

```text
(gdb) x/6gx find_variable("greeting")
0x5555556c1110:  0x00005555556c1150   0x00005555556c11c0
                 name                 value
0x5555556c1120:  0x0000000000000000   0x0000000000000000
0x5555556c1130:  0x0000000000000000   0x0000000000000000
(gdb) x/s 0x5555556c11c0
0x5555556c11c0:  "hello"
```

**Every ordinary value is a string.** After `x=5`, the byte `'5'` (0x35) is stored, not the number 5. In `((x+1))`, bash turns text into a number, adds one, and turns it back into text. Even `declare -i` still stores text. It only means "evaluate what's assigned".

## The hash table

Bash has 119 variables in that session. How does it find one? It scrambles the name into a number, and uses the number as an array index.

The scrambler is called **FNV-1**:

```src file=hashlib.c lines=206-222
```

And in machine code, the working part:

```asm src=sys fn=hash_string from=0x0 to=0x7e
4: the first character
7: the starting value, 2166136261
f: empty string?
52: `i * 9`
58: next character
5c: `i << 7`
5f: `i << 24`
62: `(i<<7) + (i*18)`
66: `+ i`
68: `i << 8`
6b: add that in
6d: the character
74: the sum is now `i * 16777619`
76: XOR in the character
78: the end?
7b: no: go round again
```

The odd dance in the middle is a multiply. 16777619 is 2²⁴ + 2⁸ + 2⁷ + 2⁴ + 2 + 1, so it can be done with shifts and adds. The comment in the C says `was i *= FNV_PRIME`: someone unrolled the multiply by hand, long ago, when multiplying was slow. Today a single `imul` takes about 3 cycles and would probably be quicker.

Now turn the number into an index. The table has 1,024 slots:

```text
hash_string("greeting") = 1540195120
1540195120 & 1023       = 816
```

Because 1,024 is a power of two, `& 1023` gives the remainder. No slow division needed.

## Looking something up

```asm src=sys fn=hash_search from=0xab to=0x118
ad: number of slots
b2: minus one: the mask
ba: `slot = hash & mask`
bd: the array of slots
c9: the first entry in that slot
cd: empty?
e0: follow `->next`
e4: end of the chain: not found
e9: compare the **full hash** first
ec: different: next
ee: the entry's name
f2: compare the first letters
f7: only now...
fa: ...do a real string compare
103: `times_found++`
10b: return the entry
```

Two names can land in the same slot, so each slot holds a linked list. Walking it, bash does the cheap checks first. Comparing two 32-bit hashes is one instruction. `strcmp` is called almost only when the answer is going to be "yes".

`times_found` is a counter in every entry. For the command table, it's the "hits" column that `hash` prints.

When there are twice as many entries as slots, the table grows to four times the size.

## Scopes: `local` and friends

Each function call adds a new table. Lookup walks from the newest to the oldest:

```asm src=sys fn=var_lookup from=0x0 to=0x4c
4: no scopes at all?
18: `scope = scope->down`
1c: ran out: not found
21: this scope's hash table
2d: search it
32: anything?
35: no: try the next one down
37: the variable itself
47: return it
```

So a function sees its caller's `local` variables. This is **dynamic scoping**, and it surprises people who know other languages. It also means that a global used ten calls deep is looked for up to eleven times.

## Dynamic variables

`$RANDOM` isn't stored anywhere. Its `dynamic_value` field points to a function, and every lookup calls it:

```asm src=sys fn=get_random_number from=0x0 to=0x38
8: who am I?
d: are we in a subshell?
17: ...and is the seed from a different process?
1d: then make a new seed
20: get the next number
25: the same as last time?
2b: then try again
2d: remember it
```

The check at `+17` stops forked children from all producing the same "random" numbers, since they'd all have inherited the same seed. `SECONDS`, `BASHPID`, `LINENO` and `EPOCHREALTIME` work the same way.

:::warn Not for secrets
The generator is a simple formula: `next = 16807 * last mod 2147483647`. `RANDOM=42; echo $RANDOM $RANDOM $RANDOM` prints `17772 26794 1435` every time. Use `/dev/urandom` or `$SRANDOM` for passwords.
:::

## Arrays are not arrays

In most languages an array is a block of memory. In bash it's a **doubly linked list**:

```text
struct array                     struct array_element
  0  max_index                     0  index
  8  num_elements                  8  char *value
 16  head                         16  next
 24  lastref  <- the trick        24  prev
```

That's why `a[5]=x; a[1000000]=y` uses almost no memory: two nodes, each knowing its own number.

But to find `a[500]` in a linked list, you have to walk. Bash has one trick. `lastref` remembers the last element you touched, and the search starts from there, or from the beginning, whichever looks nearer:

```asm src=sys fn=array_reference from=0x14 to=0x8d
14: past the end?
1d: the first element
24: before the beginning?
29: `lastref`: where were we last time?
36: its index
3f: these lines halve it
4c: is our target beyond the halfway point?
4f: yes: start from `lastref`
59: is it this one?
62: which direction?
7a: step backwards: `->prev`
7e: gone past it?
86: remember where we ended up
```

(The element's value comes back from the code at `+e0`.)

So walking an array in order is fast. Jumping around isn't. With 50,000 elements, and the time to create the array taken away:

```bars
in order: `${a[i]}` | 2.4 | 2.4 µs each
jumping around | 47.8 | 47.8 µs each
```

Twenty times slower, for the same operation. If you need random access, use an associative array (`declare -A`). It's a real hash table, with 1,024 slots to start with.

:::recap
- A variable is a 48-byte struct, and its value is a string.
- Names are hashed with FNV-1, then masked to pick a slot.
- Each function call adds a scope, searched newest first.
- Indexed arrays are linked lists: fast in order, slow at random.
- `$RANDOM` is a function call in disguise.
:::

:::lab Hash by hand
In Python or bash, implement FNV-1 and check that `greeting` gives 1540195120.
>>>
```bash
h=2166136261; s=greeting
for ((i=0;i<${#s};i++)); do
  printf -v c %d "'${s:i:1}"
  ((h = (h * 16777619 & 0xffffffff) ^ c))
done
echo $h $((h & 1023))
```
It prints `1540195120 816`.
:::

:::lab Dynamic scope
What does this print? `f() { local v=inner; g; }; g() { echo $v; }; v=outer; f; g`
>>>
`inner`, then `outer`. When `g` is called by `f`, the search goes through `f`'s scope first. When `g` is called directly, only the global one is there.
:::

:::lab Sparse
Run `a[1000000]=x; echo ${#a[@]} ${!a[@]}`. What does `${#a[@]}` count?
>>>
`1 1000000`. It counts the elements that exist, `num_elements` in the struct, not the highest index.
:::
