#!/usr/bin/env python3
"""Builds bash-x86.pdf from chapters/*.md.
Fences:  asm src=sys|dbg|libc|labfile fn=NAME [from=0x..] [to=0x..]  body: 'offset: comment' (checked!)
         src file=PATH lines=A-B   |  file path=labs/x  |  bars | stack | dot | any pygments language
Boxes:   :::tip|warn|deep|lab|recap|you Title ... :::      (a lab may contain a '>>>' line: answer follows)
"""
import re,sys,os,html,subprocess,glob,hashlib
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); sys.path.insert(0,R+'/scripts')
import disasm as dis, markdown
from pygments import highlight
from pygments.lexers import get_lexer_by_name
from pygments.formatters import HtmlFormatter
E=html.escape
REG=r'\b(?:[re]?(?:ax|bx|cx|dx|si|di|bp|sp|ip)|[abcd][lh]|[sd]il|[sb]pl|r(?:8|9|1[0-5])[dwb]?|xmm\d+|fs|gs)\b'
def hl(t):
    t=t.replace('@@Base','').replace('@@GLIBC_2.2.5','').replace('@@GLIBC_2.34','')
    t=re.sub(r'\s*<(_IO_stdin_used|o_options|__pthread_keys|global_variables|original_signals)[^>]*>','',t)
    t=re.sub(r'\[rip\+0x[0-9a-f]+\](.*?)\s*# ([0-9a-f]+)(?: <([^>]+)>)?',lambda m:'['+(m[3] or '0x'+m[2])+']'+m[1],t)
    t=re.sub(r'^((?:notrack )?j\w+|call) ([0-9a-f]+) <([^>]+)>',lambda m:m[1]+' '+(re.sub(r'^\w+\+','+',m[3]) if m[1]!='call' and '+' in m[3] else m[3]),t)
    if re.match(r'(data16 |cs )*nop',t) or t=='xchg ax,ax': return '<i class="np">%s</i>'%E(t.split(' ')[0] if 'data16' not in t else 'nop')
    m=re.match(r'((?:notrack |rep |bnd )?\S+)(.*)',t); op,rest=m[1],m[2]
    c='mj' if re.search(r'^(notrack )?j|^call|^ret|^syscall',op) else 'mn'
    def tok(x):
        s=x[0]
        if re.fullmatch(REG,s): return '<b class="rg">%s</b>'%s
        if re.fullmatch(r'-?0x[0-9a-f]+|\d+',s): return '<b class="nu">%s</b>'%s
        if s in('QWORD','DWORD','WORD','BYTE','XMMWORD','PTR'): return '<b class="pt">%s</b>'%s
        return '<b class="sy">%s</b>'%E(s)
    rest=re.sub(r'0x[0-9a-f]+|[A-Za-z_.][\w.@]*|\b\d+\b|[<>&]',lambda x:tok(x) if x[0] not in '<>&' else E(x[0]),rest)
    return '<b class="%s">%s</b>%s'%(c,E(op),rest)
def kv(s): return dict(p.split('=',1) for p in s.split()[1:] if '=' in p)
stats={'asm':0,'comments':0}
def f_asm(info,body):
    k=kv(info); a=int(k.get('from','0'),16); z=int(k['to'],16) if 'to' in k else None
    rows=dis.dis(k['src'],k['fn'],a,z)
    com={}
    for l in body.splitlines():
        if l.strip(): o,c=l.split(':',1); com[int(o,16)]=c.strip()
    offs={r[0] for r in rows}; bad=set(com)-offs
    if bad or not rows: raise SystemExit('BAD OFFSETS %s in %s: %s'%([hex(b) for b in bad],CUR,info))
    stats['asm']+=len(rows); stats['comments']+=len(com)
    out=[]; skip=False
    for o,ad,t in rows:
        if re.match(r'(data16 |cs )*nop|xchg ax,ax|\.byte|rex\.',t) and o not in com: continue
        out.append('<tr%s><td class="of">%s</td><td class="in">%s</td><td class="cm">%s</td></tr>'%(' class="hc"' if o in com else '','+%x'%o,hl(t),inline(com.get(o,''))))
    src={'sys':'/bin/bash','dbg':'debug build','libc':'libc.so.6'}.get(k['src'],'labs/'+k['src'])
    return '<div class="code asm%s"><div class="cap"><span class="dots">●●●</span> %s <em>%s</em></div><table>%s</table></div>'%(' short' if len(out)<19 else '',E(k.get('title',k['fn']).replace('~',' ')),src,''.join(out))
def code(t,lang,cap=''):
    try: h=highlight(t,get_lexer_by_name(lang),HtmlFormatter(nowrap=True))
    except Exception: h=E(t)
    c='<div class="cap"><span class="dots">●●●</span> %s</div>'%cap if cap else ''
    return '<div class="code%s">%s<pre>%s</pre></div>'%(' short' if h.count('\n')<20 else '',c,h)
def f_src(info,body):
    k=kv(info); a,b=map(int,k['lines'].split('-'))
    L=open(R+'/vendor/bash-5.3/'+k['file']).read().split('\n')[a-1:b]
    t='\n'.join(l.expandtabs(8) for l in L); 
    ind=min((len(l)-len(l.lstrip()) for l in t.split('\n') if l.strip()),default=0); t='\n'.join(l[ind:] for l in t.split('\n'))
    return code(t,'c','%s <em>lines %d to %d</em>'%(k['file'],a,b))
def f_file(info,body):
    k=kv(info); t=open(R+'/'+k['path']).read()
    if 'lines' in k: a,b=map(int,k['lines'].split('-')); t='\n'.join(t.split('\n')[a-1:b])
    return code(t.rstrip('\n'),k.get('lang','text'),k['path'])
def f_bars(info,body):
    rows=[[c.strip() for c in l.split('|')] for l in body.splitlines() if l.strip()]
    mx=max(float(r[1]) for r in rows); o=''
    for r in rows: o+='<tr><td class="bl">%s</td><td class="bb"><span style="width:%.2f%%"></span></td><td class="bv">%s</td></tr>'%(inline(r[0]),max(.6,100*float(r[1])/mx),E(r[2]))
    return '<table class="bars">%s</table>'%o
def f_stack(info,body):
    o=''
    for l in body.splitlines():
        if not l.strip(): continue
        p=[c.strip() for c in l.split('|')]+['','']
        o+='<tr><td class="ad">%s</td><td class="cell k%s">%s</td><td class="nt">%s</td></tr>'%(E(p[0]),p[3] or '0',inline(p[1]),inline(p[2]))
    return '<table class="stack">%s</table>'%o
def f_dot(info,body):
    pre='digraph G{bgcolor="transparent";rankdir=%s;nodesep=.28;ranksep=.32;node[shape=box,style="rounded,filled",fillcolor="#1b2333",color="#57c7ff",fontcolor="#eaf2ff",fontname="Lato",fontsize=10.5,margin="0.14,0.07",penwidth=1.3];edge[color="#5af78e",fontcolor="#b9c6dc",fontname="Lato",fontsize=9,arrowsize=.7,penwidth=1.2];'%kv(info).get('dir','LR')
    s=subprocess.run(['dot','-Tsvg'],input=pre+body+'}',capture_output=True,text=True)
    if s.returncode: raise SystemExit(s.stderr+body)
    s=s.stdout[s.stdout.index('<svg'):]
    m=re.search(r'width="(\d+)pt" height="(\d+)pt"',s); w,h=int(m[1]),int(m[2]); sc=min(1,418/w,470/h)
    s=s.replace(m[0],'width="%.0fpt" height="%.0fpt"'%(w*sc,h*sc),1)
    return '<div class="fig">%s</div>'%s
def inline(t): 
    h=markdown.markdown(t); return re.sub(r'^<p>|</p>$','',h)
ANS=[]; CUR=''
ICON={'tip':'★','warn':'⚠','deep':'▼','lab':'⚑','recap':'✔','you':'»'}
NAME={'tip':'Nice trick','warn':'Watch out','deep':'Going deeper','lab':'Lab','recap':'What you know now','you':'Try it'}
def render(t):
    keep=[]
    def put(h): keep.append(h); return '\n\nXKEEP%dX\n\n'%(len(keep)-1)
    def fence(m):
        info,body=m[1].strip(),m[2]; n=info.split(' ')[0]
        fn={'asm':f_asm,'src':f_src,'file':f_file,'bars':f_bars,'stack':f_stack,'dot':f_dot}.get(n)
        if fn: return put(fn(info,body))
        p=info.split(' ',1); return put(code(body.rstrip('\n'),p[0] or 'text',E(p[1]) if len(p)>1 else ''))
    t=re.sub(r'^```(.*)\n((?:.*\n)*?)```\s*$',fence,t,flags=re.M)
    def box(m):
        kind,title,body=m[1],m[2].strip(),m[3]; ans=None; num=''
        if kind=='lab':
            parts=re.split(r'^>>>\s*$',body,maxsplit=1,flags=re.M); body=parts[0]
            box.n+=1; num=' %s.%d'%(CHN,box.n)
            if len(parts)>1: ANS.append((CHN,num.strip(),title,unkeep(md(parts[1]))))
        return put('<div class="box %s"><div class="bt">%s %s%s%s</div>%s</div>'%(kind,ICON[kind],NAME[kind],num,(': '+inline(title)) if title else '',md(body)))
    box.n=0
    def unkeep(h):
        while 'XKEEP' in h: h=re.sub(r'(?:<p>)?XKEEP(\d+)X(?:</p>)?',lambda m:keep[int(m[1])],h)
        return h
    t=re.sub(r'^:::(\w+)(.*)\n((?:.*\n)*?):::\s*$',box,t,flags=re.M)
    h=unkeep(md(t))
    return re.sub(r'<p>((?:(?!</p>).)*:(?:</\w+>)?)</p>(?=\s*<(?:div|table|pre))',r'<p class="lead">\1</p>',h,flags=re.S)
def md(t): return markdown.markdown(t,extensions=['tables','sane_lists','attr_list'])
PARTS={'1':('Foundations','Just enough assembly to be dangerous'),'6':('Bash as a Binary','What is inside /bin/bash, and how it wakes up'),'9':('Text to Commands','From keystrokes to a tree of structs'),'13':('Running Commands','fork, exec, pipes, signals'),'19':('Data and Speed','Where your variables live and where your time goes'),'22':('Capstone','Put it all together'),'A':('Appendices','Keep these open in another window')}
ACC=['#5af78e','#57c7ff','#ff6ac1','#ffb86c','#f3f99d','#c4a7ff','#5ff0e0']
def main():
    global CUR,CHN
    only=sys.argv[1:]; body='';toc='';pi=-1
    files=sorted(glob.glob(R+'/chapters/*.md'))
    for f in files:
        CUR=os.path.basename(f); n=CUR.split('-')[0]
        if only and n not in only and n!='00': continue
        t=open(f).read()
        if n=='00': CHN='0'; front=render(t); continue
        CHN=n.lstrip('0'); 
        if CHN.startswith('9') and CHN[1:]: CHN='ABCDE'[int(CHN[1:])-1]
        title,t=t.split('\n',1); title=title.lstrip('# ').strip()
        if CHN in PARTS:
            pi+=1; pn,ps=PARTS[CHN]; idp='part%d'%pi
            body+='<section class="part" id="%s" style="--a:%s"><div class="pn">PART %s</div><h1>%s</h1><p>%s</p><pre class="hex">%s</pre></section>'%(idp,ACC[pi],['I','II','III','IV','V','VI','VII'][pi],pn,ps,hexart(pi))
            toc+='<li class="tp" style="color:%s"><a href="#%s">%s</a></li>'%(ACC[pi],idp,pn)
        if CHN=='E':
            t=t+'\n'; h=render(t); last=''
            for c,num,ti,a in ANS:
                if c!=last: h+='<h2>Chapter %s</h2>'%c; last=c
                h+='<div class="ans"><h4>Lab %s: %s</h4>%s</div>'%(num,inline(ti),a)
        else: h=render(t)
        lab=('Chapter '+CHN) if CHN.isdigit() else 'Appendix '+CHN
        body+='<section class="ch" id="c%s" style="--a:%s"><div class="cn">%s</div><h1>%s</h1>%s</section>'%(CHN,ACC[pi],lab,inline(title),h)
        toc+='<li><a href="#c%s"><b style="color:%s">%s</b> %s</a></li>'%(CHN,ACC[pi],CHN,inline(title))
    css=open(R+'/scripts/theme.css').read()
    cover=open(R+'/scripts/cover.html').read()
    doc='<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Bash at the x86 Level</title><style>%s</style></head><body>%s<section class="front">%s</section><section class="toc"><h1>Contents</h1><ul>%s</ul></section>%s</body></html>'%(css,cover,front,toc,body)
    open(R+'/book.html','w').write(doc)
    from weasyprint import HTML
    out=R+('/draft.pdf' if only else '/bash-x86.pdf')
    d=HTML(string=doc,base_url=R).render(); d.write_pdf(out)
    words=len(re.sub(r'<[^>]+>',' ',doc).split())
    print(out,'pages',len(d.pages),'words',words,stats,'labs',len(ANS))
def hexart(i):
    b=open('/bin/bash','rb').read(); s=0x31f80+i*0x5000; o=''
    for r in range(17): c=b[s+r*12:s+r*12+12]; o+='%08x  %s  %s\n'%(s+r*12,' '.join('%02x'%x for x in c),E(''.join(chr(x) if 32<x<127 else '.' for x in c)))
    return o
main()
