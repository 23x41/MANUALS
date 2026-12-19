#!/bin/bash
# Second set of timings: best of 5 for each snippet
cd "$(mktemp -d)" || exit; seq 1 20000 > nums
t(){ python3 - "$1" "$2" <<'P'
import subprocess,sys,time
n=int(sys.argv[1]);b=1e9
for _ in range(5):
    s=time.perf_counter();subprocess.run(['/bin/bash','--norc','-c',sys.argv[2]],stdout=subprocess.DEVNULL);b=min(b,time.perf_counter()-s)
print('%-72s %9.2f ms %9.3f us/iter'%(sys.argv[2],b*1e3,b*1e6/n))
P
}
t 20000 'while read -r l; do :; done < nums'
t 20000 'cat nums | while read -r l; do :; done'
t 20000 'mapfile -t a < nums; for l in "${a[@]}"; do :; done'
t 20000 's=0; while read -r l; do ((s+=l)); done < nums; echo $s'
t 20000 "awk '{s+=\$1} END{print s}' nums"
t 1000 'for ((i=0;i<1000;i++)); do x=$(basename /a/b/c); done'
t 100000 'p=/a/b/c; for ((i=0;i<100000;i++)); do x=${p##*/}; done'
t 100000 'f(){ :; }; for ((i=0;i<100000;i++)); do f; done'
t 100000 'for ((i=0;i<100000;i++)); do [ 1 -lt 2 ]; done'
t 100000 'for ((i=0;i<100000;i++)); do [[ 1 -lt 2 ]]; done'
t 100000 'for ((i=0;i<100000;i++)); do ((1<2)); done'
t 1 'a=({0..49999}); :'
t 20000 'a=({0..49999}); for ((i=0;i<20000;i++)); do x=${a[i]}; done'
t 2000 'a=({0..49999}); for ((i=0;i<2000;i++)); do x=${a[(i*12347)%50000]}; done'
t 20000 'declare -A h; for ((i=0;i<20000;i++)); do h[k$i]=$i; done'
t 1 ':'
