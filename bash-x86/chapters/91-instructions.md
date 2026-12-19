# Instruction Cheat Sheet

Every instruction you meet in this book, in plain words.

## Moving data

| Instruction | Meaning |
|---|---|
| `mov a, b` | `a = b` |
| `lea a, [expr]` | `a = expr`, without touching memory |
| `movzx a, b` | copy a small value, fill the top with zeros |
| `movsx`, `movsxd` | copy a small value, keep its sign |
| `cdqe` | `rax = (long) eax` |
| `push a` / `pop a` | put on / take off the stack |
| `cmove a, b` | `if (equal) a = b` (and friends: `cmovne`, `cmovge`...) |
| `lodsb` / `stosb` | load `al` from `[rsi++]` / store `al` to `[rdi++]` |
| `rep stos` | fill memory, `rcx` times |

## Arithmetic and bits

| Instruction | Meaning |
|---|---|
| `add`, `sub` | `a += b`, `a -= b` |
| `inc`, `dec`, `neg`, `not` | `a++`, `a--`, `a = -a`, `a = ~a` |
| `imul a, b` | `a *= b` |
| `shl a, n` | `a <<= n`: multiply by 2ⁿ |
| `shr a, n` | unsigned `a >>= n` |
| `sar a, n` | signed `a >>= n` |
| `and`, `or`, `xor` | `&=`, <code>&#124;=</code>, `^=` |
| `xor a, a` | `a = 0` |
| `bt a, n` | carry flag = bit n of `a` |
| `sete a` | `a = 1` if equal, else 0 |

## Testing and jumping

| Instruction | Meaning |
|---|---|
| `cmp a, b` | set flags from `a - b` |
| `test a, a` | set flags from `a`: is it zero or negative? |
| `test a, mask` | are any of these bits set? |
| `jmp x` | go to `x` |
| `je`/`jne` | if equal / not equal |
| `jz`/`jnz` | if zero / not zero (the same instructions) |
| `jl`, `jle`, `jg`, `jge` | signed `<`, `<=`, `>`, `>=` |
| `jb`, `jbe`, `ja`, `jae` | unsigned `<`, `<=`, `>`, `>=` |
| `js`/`jns` | if negative / not negative |
| `call x` | push the return address, go to `x` |
| `ret` | pop an address, go there |
| `syscall` | ask the kernel |
| `hlt` | ring 0 only: crashes a normal program |

## Noise

| Instruction | Meaning |
|---|---|
| `nop`, `xchg ax, ax` | do nothing (padding) |
| `endbr64` | indirect jumps may land here |
| `notrack jmp` | an indirect jump excused from that rule |

## Patterns

| You see | It means |
|---|---|
| `cmp`, `ja`, `lea`, `movsxd`, `add`, `jmp reg` | a `switch` |
| a jump to a lower address | a loop |
| `lea r, [r+r*2]` then `shl r, 4` | multiply by 48 |
| `and r, size-1` | remainder, for a power of two |
| `mov r, fs:0x28` | the stack canary |
| `cmp rax, 0xfffffffffffff001` then `jae` | did the syscall fail? |
| `mov rbx, [rbx]`, `test rbx, rbx`, `jne` | walking a linked list |
