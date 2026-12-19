"""Disassembly lookup for the book. usage: disasm.py sys|dbg func [from] [to] (hex offsets)"""
import subprocess,re,sys,os,functools
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN={'sys':'/bin/bash','dbg':R+'/vendor/bash-5.3/bash','libc':'/lib/x86_64-linux-gnu/libc.so.6'}
for f in os.listdir(R+'/labs') if os.path.isdir(R+'/labs') else []: BIN.setdefault(f,R+'/labs/'+f)
@functools.lru_cache(None)
def syms(b):
    out=subprocess.run(['readelf','-sW',BIN[b]],capture_output=True,text=True).stdout
    d={}
    for l in out.splitlines():
        p=l.split()
        if len(p)>=8 and p[3] in('FUNC','NOTYPE') and p[6]!='UND':
            d.setdefault(p[7].split('@')[0],(int(p[1],16),int(p[2],0)))
    return d
@functools.lru_cache(None)
def dis(b,f,a=0,z=None):
    if f.startswith('0x'): s,n=int(f,16),0x100
    else: s,n=syms(b)[f]
    e=s+(n if z is None else z)
    out=subprocess.run(['objdump','-d','-Mintel','--no-show-raw-insn','--start-address=%d'%(s+a),'--stop-address=%d'%e,BIN[b]],capture_output=True,text=True).stdout
    r=[]
    for l in out.splitlines():
        m=re.match(r'\s+([0-9a-f]+):\s+(.*)',l)
        if m: r.append((int(m[1],16)-s,int(m[1],16),re.sub(r'\s+',' ',m[2]).strip()))
    return r
if __name__=='__main__':
    b,f=sys.argv[1:3]; a=int(sys.argv[3],16) if len(sys.argv)>3 else 0; z=int(sys.argv[4],16) if len(sys.argv)>4 else None
    for o,ad,t in dis(b,f,a,z): print('%x: %s'%(o,t))
