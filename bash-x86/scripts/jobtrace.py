"""Drive an interactive bash through a pty under strace. usage: jobtrace.py OUTFILE"""
import pty,os,time,sys
pid,fd=pty.fork()
if pid==0:
    os.environ.update(PS1='$ ',HISTFILE='/dev/null',TERM='dumb')
    os.execvp('strace',['strace','-f','-o',sys.argv[1],'-e','trace=setpgid,ioctl,clone,execve,wait4,kill,exit_group,read','/bin/bash','--norc','--noprofile','-i'])
def s(x,t=.5): os.write(fd,x); time.sleep(t)
time.sleep(1); s(b'sleep 5\r',.8); s(b'\x1a',.6); s(b'jobs\r'); s(b'bg\r'); s(b'fg\r',.6); s(b'\x03',.5); s(b'exit\r',.6)
out=b''
try:
    while True: out+=os.read(fd,4096)
except OSError: pass
print(out.decode(errors='replace'))
