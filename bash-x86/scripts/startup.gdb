set pagination off
set width 0
break main
run --norc -c ':'
p argc
p argv[0]@3
p $rsp
bt
kill
