# Registers, Memory and Flags

A CPU does one simple thing, very fast. It reads an instruction, does it, and moves to the next. Each instruction is tiny: copy this number, add these two, jump over there if the last result was zero.

Bash is about 890,000 bytes of those instructions. Every one of them works on just three things: **registers**, **memory** and **flags**.

## Registers: sixteen tiny boxes

A register holds one 64-bit number. They sit inside the CPU itself, so using one is close to free. There are only sixteen for everyday use, so the compiler is always juggling.

| Register | Its usual job on Linux | Who must preserve it? |
|---|---|---|
| `rax` | return value, and scratch | caller |
| `rdi` | 1st argument | caller |
| `rsi` | 2nd argument | caller |
| `rdx` | 3rd argument | caller |
| `rcx` | 4th argument | caller |
| `r8`, `r9` | 5th and 6th arguments | caller |
| `r10`, `r11` | scratch | caller |
| `rbx`, `rbp`, `r12` to `r15` | long-lived values | the function being called |
| `rsp` | stack pointer | always special |

Don't memorise the whole table. Remember this line: **arguments go in `rdi`, `rsi`, `rdx`, and the answer comes back in `rax`.** That alone gets you through half of this book.

There is also `rip`, the instruction pointer. It holds the address of the next instruction. You never write to it directly. Jumps and calls do that for you.

### One register, several names

Each register can be used whole or in part:

```stack
64 bits | rax | the whole thing: pointers, longs | 1
32 bits | eax | the low half: C's int | 2
16 bits | ax | rare | 5
8 bits | al | one byte: a char | 3
```

`rbx` has `ebx`, `bx` and `bl`. The numbered ones use suffixes: `r12`, `r12d`, `r12w`, `r12b`.

:::warn The rule that surprises everyone
Writing to a 32-bit name **clears the top 32 bits** of the full register. Writing to the 8-bit or 16-bit name leaves the rest alone. So `mov eax, 1` sets all of `rax` to 1, but `mov al, 1` changes just one byte.
:::

That's why compilers love this instruction:

```text
xor eax, eax
```

Anything XORed with itself is 0, so this means `rax = 0`. It's 2 bytes long, where `mov eax, 0` takes 5. You'll see it constantly. Read it as "zero".

## Memory: one enormous array of bytes

Memory is a long row of bytes. Every byte has a number, its **address**. Square brackets mean "the memory at this address":

```nasm
mov rax, rbx          ; copy the register rbx into rax
mov rax, [rbx]        ; read 8 bytes from the address held in rbx
mov [rbx], rax        ; write 8 bytes to that address
```

The destination is on the left, like `a = b` in C. That's *Intel syntax*, and this book uses it everywhere.

The size of the access matters, so the disassembler spells it out:

| You see | Bytes | C type |
|---|---|---|
| `BYTE PTR [rdi]` | 1 | `char` |
| `WORD PTR [rdi]` | 2 | `short` |
| `DWORD PTR [rdi]` | 4 | `int` |
| `QWORD PTR [rdi]` | 8 | `long`, or any pointer |

### Addresses can do arithmetic

An address inside brackets can be `base + index*scale + offset`, where the scale is 1, 2, 4 or 8. This isn't decoration. It matches how C programs use memory:

| Assembly | C |
|---|---|
| `[rdi+0x18]` | `p->field`, where the field is 24 bytes in |
| `[rdi+rcx*8]` | `array[i]`, for 8-byte items |
| `[rsp+0x10]` | a local variable |
| `[rip+0x1234]` | a global variable (the disassembler works out the name) |

:::tip Offsets are struct fields
When you see `[something+0x18]`, think "field number four, probably" (0x18 is 24, and 24 is three 8-byte fields in). Much of reverse engineering is matching offsets to struct fields. We do it for real in Chapter 11.
:::

### `lea`: the instruction that doesn't touch memory

`lea` means "load effective address". It works out the address in the brackets, then just **gives you the number** without reading anything.

```nasm
lea rax, [rbx+8]      ; rax = rbx + 8.  No memory access!
mov rax, [rbx+8]      ; rax = the 8 bytes stored at rbx + 8
```

Compilers use it as a free calculator. `lea rax, [rdi+rdi*2]` means `rax = rdi * 3`.

### Little-endian: numbers are stored backwards

x86 stores the *lowest* byte first. The number `0x11223344` sits in memory as `44 33 22 11`. Strings are not reversed, because each character is its own byte. Here is the word `ls`, read out of a running bash:

```text
0x5555556bcf30:  0x6c  0x73  0x00  0x00  0x00  0x00  0x00  0x00
                  'l'   's'  end!
```

That `0x00` is how C knows the string is over.

## Flags: the CPU's short memory

Most arithmetic instructions also set some one-bit **flags**. Conditional jumps then look at the flags. The important ones:

- **ZF**, the zero flag: was the result zero?
- **SF**, the sign flag: was it negative?
- **CF**, the carry flag: did unsigned maths wrap around?
- **OF**, the overflow flag: did signed maths wrap around?

Two instructions exist *only* to set flags:

| Instruction | What it computes, then throws away | Used for |
|---|---|---|
| `cmp a, b` | `a - b` | comparing two values |
| `test a, b` | `a & b` | checking bits; `test rax, rax` asks "is it 0?" |

Then comes the jump:

| Jump | Taken if | After `cmp a, b` |
|---|---|---|
| `je` / `jz` | ZF is set | `a == b` |
| `jne` / `jnz` | ZF is clear | `a != b` |
| `jl` / `jge` | signed | `a < b` / `a >= b` |
| `jg` / `jle` | signed | `a > b` / `a <= b` |
| `jb` / `ja` | unsigned | `a < b` / `a > b` |
| `js` | SF is set | the result was negative |

So an `if` in C becomes a *pair* in assembly: something that sets flags, then something that jumps.

## Put it together: a real bash function

`all_digits` asks: is every character in this string a digit? Bash uses it on things like job numbers. Here is the whole function from your `/bin/bash`:

```asm src=sys fn=all_digits
4: skip to the loop test at `+1b`
10: subtract `'0'` (0x30), so `'0'..'9'` becomes 0..9
13: compare with 9
15: *unsigned* "above": not a digit, so go and return 0
17: move to the next character
1b: load one byte and zero-extend it into `eax`
1e: is it the 0 byte at the end?
20: not yet, so check this one
22: reached the end: return 1, "yes, all digits"
30: return 0, "no"
```

Look at the trick at `+10`. The C code checks two things: is it at least `'0'`, and is it at most `'9'`? The machine code does just *one* comparison. After the subtraction, a character below `'0'` would go negative. But treated as unsigned, a negative number is huge, so a single "is it above 9?" catches both cases.

:::you Read it out loud
Run `gdb -batch -ex 'set disassembly-flavor intel' -ex 'disassemble all_digits' /bin/bash`. Follow the string `"42"` through it by hand. How many times does the jump at `+20` get taken?
:::

:::recap
- Arguments arrive in `rdi`, `rsi`, `rdx`. Results leave in `rax`.
- Brackets touch memory. `lea` only looks as if it does.
- `[reg+offset]` is usually a struct field.
- `if` becomes `cmp` or `test`, followed by a conditional jump.
- `xor eax, eax` means zero.
:::

:::lab Read the bytes
Four bytes at some address are `2a 00 00 00`. What `int` is that?
>>>
Little-endian, so the lowest byte comes first: `0x0000002a`, which is **42**.
:::

:::lab Same or different?
After `mov rax, -1`, what is in `rax` after (a) `mov eax, 5` and (b) `mov al, 5`?
>>>
(a) Exactly 5, because a 32-bit write clears the top half. (b) `0xffffffffffffff05`, because only the lowest byte changed.
:::

:::lab The empty string
What does `all_digits("")` return? Trace it. Is that what you'd expect from the name?
>>>
It returns **1**. The first byte loaded at `+1b` is 0, so the jump at `+20` isn't taken and we fall into "return 1". An empty string has no non-digits in it, so the caller has to check for emptiness itself.
:::
