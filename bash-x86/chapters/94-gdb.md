# gdb Cheat Sheet

## Set up once

Put this in `~/.gdbinit`:

```text
set disassembly-flavor intel
set pagination off
set print pretty on
```

## Starting

| Command | Does |
|---|---|
| `gdb -q ./vendor/bash-5.3/bash` | load the debug build |
| `run --norc -c 'COMMAND'` | start it |
| `starti` | stop at the very first instruction |
| `attach PID` | join a running process |
| `kill`, `quit` | stop |

## Stopping in the right place

| Command | Does |
|---|---|
| `break execute_simple_command` | stop at a function |
| `break jobs.c:2305` | stop at a source line |
| `break *0x55555...` | stop at an address |
| `break find_variable if $_streq(name, "x")` | stop only for this variable |
| `watch last_command_exit_value` | stop when `$?` changes |
| `catch syscall execve` | stop at a syscall |
| `catch fork` | stop when it forks |
| `info breakpoints`, `delete N` | manage them |

## Moving

| Command | Does |
|---|---|
| `c` | continue |
| `si` / `ni` | one instruction, into / over calls |
| `s` / `n` | one source line, into / over calls |
| `finish` | run until this function returns |
| `until *ADDR` | run to an address |
| `layout asm`, `layout regs` | a live view (Ctrl-X A to leave) |

## Looking

| Command | Does |
|---|---|
| `bt` | the call stack |
| `info registers` | all registers |
| `p/x $eflags` | the flags |
| `x/10i $rip` | the next 10 instructions |
| `x/8gx $rsp` | 8 values from the stack |
| `x/s $rdi` | the string that `rdi` points to |
| `x/gx ADDR`, `x/dw ADDR` | one 8-byte hex, one 4-byte decimal |
| `p *command` | a struct, with names |
| `ptype /o struct command` | field offsets |
| `info symbol ADDR` | what's at this address? |
| `info proc mappings` | the memory map |

## Children

| Command | Does |
|---|---|
| `set follow-fork-mode child` | go with the child |
| `set detach-on-fork off` | keep both |
| `info inferiors`, `inferior 2` | list, switch |

## Good places to stop in bash

| Break on | To watch |
|---|---|
| `reader_loop` | the main loop |
| `yyparse` | parsing start |
| `make_word_list` | words being collected |
| `execute_command_internal` | every node of the tree |
| `make_child` | every fork |
| `shell_execve` | the last moment before `execve` |
| `do_redirections` | `>`, `<` and friends |
| `do_piping` | pipes being plugged in (debug build) |
| `find_variable` | variable lookups |
| `bind_variable` | assignments |
| `set_trap_state` | a trapped signal arriving |
| `waitchld` | children being collected |
