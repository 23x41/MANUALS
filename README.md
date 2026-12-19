# MANUALS

## Bash at the x86 Level

What your CPU really does between pressing Enter and seeing the prompt again. 186 pages, from "what is a register" to a working shell in 310 lines of assembly.

**Read it: [bash-x86/bash-x86.pdf](bash-x86/bash-x86.pdf)**

| Folder | What's in it |
|---|---|
| `bash-x86/chapters/` | the text, in Markdown |
| `bash-x86/labs/` | lab programs, including the shell, `nsh.asm` |
| `bash-x86/listings/` | captured traces and timings |
| `bash-x86/scripts/` | the PDF builder, theme and measuring scripts |

### Labs

`cd bash-x86 && ./setup.sh` downloads bash 5.3.9, builds a copy with debug symbols in `vendor/`, and compiles the labs. It doesn't touch your system's bash. Needs `gcc`, `make`, `nasm`, `curl` and the ncurses headers.

### Rebuilding the PDF

`python3 scripts/build.py`, from `bash-x86/`, after `setup.sh`. Needs Python `markdown`, `pygments` and `weasyprint`, plus Graphviz, binutils and the Lato and Hack fonts.

The listings are read from the local `/bin/bash` and libc, and the build stops if a note no longer matches an instruction. The book was made with Debian's bash 5.3.9 and glibc 2.43, so other versions will need their offsets updated.

### Credits

Short source excerpts are from GNU Bash (GPLv3 or later), copyright the Free Software Foundation.
