/* forkcost.c - how long do fork, fork+exec and a plain syscall take? */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <x86intrin.h>
static double now(void){ struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t); return t.tv_sec*1e6+t.tv_nsec/1e3; }
int main(void) {
    enum { N = 1000 };
    double t; unsigned long long c;
    t = now(); c = __rdtsc();
    for (int i = 0; i < N*1000; i++) syscall(SYS_getppid);
    printf("getppid syscall   %9.4f us  %9llu ticks\n", (now()-t)/(N*1000), (__rdtsc()-c)/(N*1000));
    for (int mb = 0; mb <= 64; mb = mb ? mb*4 : 1) {
        char *p = mb ? malloc((size_t)mb<<20) : 0;
        if (p) memset(p, 1, (size_t)mb<<20);
        t = now(); c = __rdtsc();
        for (int i = 0; i < N; i++) { pid_t k = fork(); if (!k) _exit(0); waitpid(k,0,0); }
        printf("fork+wait %3d MB   %9.1f us  %9llu ticks\n", mb, (now()-t)/N, (__rdtsc()-c)/N);
        free(p);
    }
    t = now(); c = __rdtsc();
    for (int i = 0; i < N; i++) { pid_t k = fork(); if (!k) { execl("/usr/bin/true","true",(char*)0); _exit(1);} waitpid(k,0,0); }
    printf("fork+exec+wait    %9.1f us  %9llu ticks\n", (now()-t)/N, (__rdtsc()-c)/N);
}
