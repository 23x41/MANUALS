# Read me first

You type `ls | wc -l`. You press Enter. A number appears.

Between those two moments, your CPU ran a few million instructions. This book walks through them. We start with what a register is, and we finish with a tiny shell you can read from top to bottom, written in pure assembly.

## Who this is for

You use bash and you can read a little C. You do **not** need to know assembly. Part I teaches the small piece of it that you need, and the rest of the book keeps practising it on real code.

## Everything here is real

The disassembly in this book comes from one machine, yours:

| What | Version |
|---|---|
| Shell | GNU bash 5.3.9, `/bin/bash`, x86-64 |
| C library | glibc 2.43 (Debian) |
| CPU | AMD Ryzen 7 3700X |
| Kernel | Linux 7.0.12 |

The listings were pulled out of the binaries by a script when the book was built. The script also checks that every comment sits on an instruction that really exists at that offset.

There are **two** copies of bash in play, and each listing says which one it shows:

- **`/bin/bash`** is the one you use every day. Its private symbols have been stripped out.
- **The debug build** is the same version, compiled from source with symbols. We use it in `gdb`, because it can show names, types and line numbers. Its addresses differ from `/bin/bash`.

If you update bash, your addresses will change. The ideas won't.

## How to read a listing

```asm src=sys fn=colon_builtin
0: a safety marker for indirect calls (Chapter 5)
4: return value = 0, meaning "success"
6: go back to the caller
```

The left column is the offset from the start of the function, in hex. The middle is the instruction. The right is plain English. That listing is the *whole* implementation of bash's `:` command, by the way. You've just read your first bash function in machine code.

## The boxes

:::tip
A shortcut, or a neat thing the compiler did.
:::

:::warn
Something that trips people up.
:::

:::deep
Extra detail. Skip these on a first read and you'll lose nothing.
:::

:::you
Something to type right now. It takes under a minute.
:::

Each chapter ends with **labs**. The answers are in Appendix E. Lab files live in the `labs/` folder next to this PDF.

## Three ways to read it

- **Front to back.** Best if assembly is new to you.
- **You already know assembly.** Skim Chapter 5, then start at Chapter 6.
- **You just want to know why your script is slow.** Read Chapter 15, then 21.
