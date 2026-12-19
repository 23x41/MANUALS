#!/bin/bash
# Runs the book's lab answers so the claims can be compared with reality.
cd "$(mktemp -d)" || exit 1; echo data > e.txt
B() { /bin/bash --norc -c "$1"; }
echo "-- pipe vars"; B 'printf "a\nb\n" | while read x; do n=$((n+1)); done; echo "[$n]"; while read x; do n=$((n+1)); done < <(printf "a\nb\n"); echo $n'; B 'shopt -s lastpipe; printf "a\nb\n" | while read x; do n=$((n+1)); done; echo $n'
echo "-- 127 126 126"; B './missing; echo $?; ./e.txt; echo $?; /tmp; echo $?' 2>/dev/null
echo "-- survivor"; B '(trap "" TERM; exec sleep 20) & sleep .2; kill $!; sleep .2; kill -0 $! && echo alive; kill -9 $!' 2>&1
echo "-- pretender"; B '(exec -a pretender sleep 2) & sleep .2; ps -o args= -p $!'
echo "-- order 1 0"; B 'ls / /nope > o1 2>&1; ls / /nope 2>&1 > o2 ; grep -c nope o1 o2'
echo "-- swap: e1 has out"; B '{ echo out; echo err >&2; } 3>&1 1>&2 2>&3 3>&-' 2>e1; cat e1
echo "-- pipe fill"; B '(while :; do printf x; n=$((n+1)); echo $n >&2; done) 2>cnt | sleep 3'; tail -1 cnt
echo "-- 141"; B 'yes | head -1 >/dev/null; echo ${PIPESTATUS[0]}; kill -l 141'
echo "-- fnv"; B 'h=2166136261; s=greeting
for ((i=0;i<${#s};i++)); do
  printf -v c %d "'"'"'${s:i:1}"
  ((h = (h * 16777619 & 0xffffffff) ^ c))
done
echo $h $((h & 1023))'
echo "-- scope etc"; B 'f() { local v=inner; g; }; g() { echo $v; }; v=outer; f; g; a[1000000]=x; echo ${#a[@]} ${!a[@]}; echo $$ $BASHPID; (echo $$ $BASHPID); echo <(:); trap "echo no" KILL; echo "trap rc $?"'
echo "-- forks, then with a million elements"; B 'TIMEFORMAT=%R; time for i in {1..500}; do (:); done; a=({1..1000000}); time for i in {1..500}; do (:); done'
echo "-- square"; B 'TIMEFORMAT=%R; for N in 10000 20000 40000; do time { s=; for ((i=0;i<N;i++)); do s=$s"x"; done; }; done'
echo "-- rss"; B 'r(){ grep Rss /proc/$$/smaps_rollup; }; r; x=$(head -c 50000000 /dev/zero | tr "\0" a); r; unset x; r'
echo "-- long line"; head -c 1000000 /dev/zero | tr '\0' a > big; echo >> big; B 'TIMEFORMAT=%R; time read -r x < big; time cat big | { read -r x; }'; strace -c -e trace=read /bin/bash --norc -c 'read -r x < big' 2>&1 | grep read
echo "-- declare"; B 'f() { ls -l|wc -l>out; }; declare -f f; echo() { printf "mine\n"; }; echo hi; builtin echo hi'
echo "-- makeover"; mkdir lg; cd lg || exit; printf 'a\nb\n' > 'x y.log'; printf 'a\n' > z.log; B 'shopt -s nullglob
files=(*.log)
((${#files[@]})) && wc -l -- "${files[@]}" |
while read -r n f; do
  [[ $f == total ]] || printf "%s %s\n" "${f%.log}" "$n"
done'
