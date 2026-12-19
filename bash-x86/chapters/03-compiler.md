# Reading What the Compiler Wrote

Nobody wrote bash's assembly by hand. People wrote C, and a compiler turned it into machine code, with lots of shortcuts on the way. Learn seven of its habits and most of bash becomes readable.

Every example here comes from `labs/add.c` and `labs/pick.c`, compiled with `gcc -O2`.

## Habit 1: maths with `lea`

```c
long add(long a, long b) { return a + b; }
```

```asm src=add.o fn=add
0: `rax = a + b`, in one instruction
4: done
```

No `add` in sight. `lea` adds two registers and puts the answer in a third.

## Habit 2: multiplying without multiplying

```c
long times48(long i) { return i * 48; }
```

```asm src=add.o fn=times48
0: `rax = i * 3`
4: shift left by 4, which is `* 16`
```

3 × 16 = 48. Shifts and `lea` take about one cycle each. A real multiply takes about three.

:::tip Remember 48
This exact pair turns up in Chapter 14. When bash searches its table of builtins, it multiplies an index by 48, because each table entry is 48 bytes.
:::

## Habit 3: choosing without jumping

```c
long max(long a, long b) { return a > b ? a : b; }
```

```asm src=add.o fn=max
0: compare `b` with `a`
3: guess that the answer is `a`
6: if `b >= a`, replace it with `b`
```

`cmov` is a *conditional move*. There's no jump, so there's nothing for the CPU to guess wrong. `sete` is a cousin: it sets a byte to 1 or 0 based on a flag.

## Habit 4: loops turned upside down

```c
long sum(const long *v, long n) {
    long s = 0;
    for (long i = 0; i < n; i++) s += v[i];
    return s;
}
```

```asm src=add.o fn=sum
0: is `n` zero or negative?
3: then skip the loop entirely
5: work out where the array **ends**
9: `s = 0`
10: the loop: `s += *v`
13: move `v` forward one item
17: reached the end?
1a: no, go round again
20: the empty case: return 0
```

Two things happened to the loop:

- The counter `i` vanished. The compiler walks a pointer instead.
- The test moved to the bottom. Each trip round needs one jump, not two.

So: **a jump backwards to a lower address means a loop.** That one rule lets you spot every loop in bash.

## Habit 5: saving across a call

```c
long call_it(long x) { extern long other(long); return other(x) + x; }
```

```asm src=add.o fn=call_it
0: borrow `rbx`, saving the old value
1: stash `x` where `other` can't trash it
4: call `other(x)`
9: add `x` to the result
c: give `rbx` back
```

`rdi` might be destroyed by the call, so `x` has to move into a callee-saved register first. See values being moved into `rbx`, `rbp` or `r12` near the top of a function? Those are the important ones. They're needed for a long time.

## Habit 6: `switch` becomes a table

This one matters most. Bash's parser and its executor are both giant `switch` statements.

```c
switch (t) { case 0: a(); break; case 1: b(); break; /* ...up to 4 */ }
```

```asm src=pick.o fn=go
0: is `t` within 0..4?
3: *unsigned* compare, so negative values fail too: leave
7: **jump through a table**: go to `table[t]`
```

The compiler built an array of code addresses. Instead of testing case 0, then 1, then 2, it looks up the answer directly. Case 4 costs exactly the same as case 0.

In a program like bash, which can be loaded at any address, the table holds *offsets* instead of addresses, so you see a few more steps. This is the real thing, from the heart of bash's executor:

```asm src=sys fn=execute_command_internal from=0x623 to=0x640
623: `edx = command->type`
626: the biggest type in the table is 12
629: anything larger: the default case
62f: the address of the jump table
636: `rax = table[type]`, a signed 32-bit offset
63a: turn the offset into a real address
63d: and go there
```

Learn that shape: `cmp`, `ja`, `lea`, `movsxd`, `add`, `jmp`. It always means `switch`.

When every case only returns a number, the compiler goes one better. It drops the jumps and stores the *answers*:

```asm src=pick.o fn=pick
0: is it within 0..5?
7: the answer is just sitting in a table
10: default: return -1
```

## Habit 7: many questions, one `bt`

How would you test "is the type one of these eleven values?" Eleven comparisons? Not the compiler:

```asm src=sys fn=execute_command_internal from=0xd0 to=0xe4
d0: types above 12 can't match
d9: a 13-bit yes/no list, packed into one number
de: copy bit number `type` into the carry flag
e2: carry clear means "no"
```

`0x1faf` in binary is `1111110101111`. Bit *n* is 1 if type *n* belongs to the set. `bt` picks out one bit. We'll decode exactly which types these are in Chapter 13.

## Noise you can ignore

| You see | It is |
|---|---|
| `nop`, `data16 cs nop ...`, `xchg ax, ax` | padding, so a loop starts on a tidy address |
| `endbr64` | a landing marker for indirect calls, harmless |
| `mov eax, eax` | clears the top half of `rax` |
| `cdqe`, `movsxd` | widen a signed `int` to 64 bits |
| `pxor xmm0, xmm0`, then `movups` | zeroing 16 bytes at a time |

To keep the listings short, this book leaves out padding `nop`s. If offsets seem to skip, that's why.

:::recap
- `lea` and `shl` are arithmetic in disguise.
- A backwards jump is a loop.
- `cmp`, `ja`, table lookup, `jmp rax` is a `switch`.
- A strange constant with `bt` is a set of small numbers.
- Values parked in `rbx`, `rbp` and `r12` to `r15` are the ones to watch.
:::

:::lab Guess the C
What does this compute? `lea eax, [rdi+rdi*4]` then `add eax, eax`.
>>>
`x * 10`. First x + 4x = 5x, then doubled.
:::

:::lab Is it even?
Compile `labs/add.c` and look at `is_even`. Explain how `mov`, `not`, `and` answers the question with no comparison.
>>>
The lowest bit of an odd number is 1. `not` flips every bit, so now that bit is 1 for *even* numbers. `and eax, 1` throws away everything else, leaving 1 for even and 0 for odd.
:::

:::lab Make a table appear
In `labs/pick.c`, cut `go` down to two cases and recompile with `gcc -O2 -c pick.c`. Is there still a jump table?
>>>
No. With so few cases, GCC decides a couple of compare-and-jump pairs are cheaper than a table lookup. The exact cut-off depends on the compiler and its settings.
:::
