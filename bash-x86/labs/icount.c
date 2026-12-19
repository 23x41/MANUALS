/* icount.c - count every user-mode instruction a command executes.
   Single-steps with ptrace: slow, exact, and needs no special privileges. */
#include <stdio.h>
#include <stdlib.h>
#include <sys/ptrace.h>
#include <sys/wait.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: icount cmd args...\n"); return 2; }
    pid_t pid = fork();
    if (pid == 0) {
        ptrace(PTRACE_TRACEME, 0, 0, 0);
        execvp(argv[1], argv + 1);
        perror("execvp"); _exit(127);
    }
    int st; long n = 0;
    waitpid(pid, &st, 0);
    while (!WIFEXITED(st) && !WIFSIGNALED(st)) {
        int sig = WSTOPSIG(st);
        if (sig == SIGTRAP) sig = 0;         /* ours: do not deliver */
        if (ptrace(PTRACE_SINGLESTEP, pid, 0, sig) < 0) break;
        n++;
        waitpid(pid, &st, 0);
    }
    fprintf(stderr, "%ld instructions\n", n);
    return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
}
