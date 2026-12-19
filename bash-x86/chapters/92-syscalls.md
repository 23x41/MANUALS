# The Shell's Syscalls

Number in `rax`. Arguments in `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9`. The result comes back in `rax`, and -1 to -4095 means an error.

| No. | Hex | Name | Arguments |
|---|---|---|---|
| 0 | 0 | `read` | fd, buffer, size |
| 1 | 1 | `write` | fd, buffer, size |
| 2 | 2 | `open` | path, flags, mode |
| 3 | 3 | `close` | fd |
| 8 | 8 | `lseek` | fd, offset, whence |
| 9 | 9 | `mmap` | addr, length, prot, flags, fd, offset |
| 12 | c | `brk` | new end of heap |
| 13 | d | `rt_sigaction` | signal, new, old, size |
| 14 | e | `rt_sigprocmask` | how, new, old, size |
| 15 | f | `rt_sigreturn` | (used by libc after a handler) |
| 16 | 10 | `ioctl` | fd, request, argument |
| 22 | 16 | `pipe` | int[2] |
| 33 | 21 | `dup2` | old fd, new fd |
| 39 | 27 | `getpid` | none |
| 56 | 38 | `clone` | flags, stack, parent_tid, child_tid, tls |
| 57 | 39 | `fork` | none |
| 59 | 3b | `execve` | path, argv, envp |
| 60 | 3c | `exit` | status |
| 61 | 3d | `wait4` | pid, status, options, rusage |
| 62 | 3e | `kill` | pid, signal |
| 72 | 48 | `fcntl` | fd, command, argument |
| 80 | 50 | `chdir` | path |
| 109 | 6d | `setpgid` | pid, group |
| 110 | 6e | `getppid` | none |
| 217 | d9 | `getdents64` | fd, buffer, size |
| 231 | e7 | `exit_group` | status |
| 257 | 101 | `openat` | directory fd, path, flags, mode |
| 262 | 106 | `newfstatat` | directory fd, path, buffer, flags |
| 273 | 111 | `set_robust_list` | head, size |
| 293 | 125 | `pipe2` | int[2], flags |
| 319 | 13f | `memfd_create` | name, flags |

## Errors you'll meet

| No. | Name | Usually means |
|---|---|---|
| 2 | `ENOENT` | no such file (status 127 from a shell) |
| 7 | `E2BIG` | argument list too long |
| 8 | `ENOEXEC` | not ELF, and no `#!` |
| 9 | `EBADF` | that fd isn't open |
| 10 | `ECHILD` | no children left to wait for |
| 11 | `EAGAIN` | too many processes, or try again |
| 13 | `EACCES` | permission denied (126 from a shell) |
| 29 | `ESPIPE` | can't seek in a pipe |
| 32 | `EPIPE` | nobody is reading that pipe |

## Signals

| No. | Name | Sent by |
|---|---|---|
| 1 | `SIGHUP` | the terminal went away |
| 2 | `SIGINT` | Ctrl-C |
| 3 | `SIGQUIT` | Ctrl-\ |
| 9 | `SIGKILL` | `kill -9`; can't be caught |
| 10 | `SIGUSR1` | anyone |
| 11 | `SIGSEGV` | the CPU, after a bad memory access |
| 13 | `SIGPIPE` | writing with no reader |
| 15 | `SIGTERM` | plain `kill` |
| 17 | `SIGCHLD` | a child ended or stopped |
| 18 | `SIGCONT` | `fg`, `bg` |
| 19 | `SIGSTOP` | can't be caught |
| 20 | `SIGTSTP` | Ctrl-Z |
| 21, 22 | `SIGTTIN`, `SIGTTOU` | a background job touched the terminal |
| 28 | `SIGWINCH` | the window was resized |
