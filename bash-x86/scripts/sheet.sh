#!/bin/sh
# sheet.sh PDF FIRST LAST OUT.png : contact sheet of pages, for checking layout
d=$(mktemp -d); pdftoppm -r 62 -f $2 -l $3 -png "$1" $d/p
python3 - $d "$4" <<'P'
import sys,glob
from PIL import Image
f=sorted(glob.glob(sys.argv[1]+'/*.png')); im=[Image.open(x) for x in f]; w,h=im[0].size; r=(len(im)+3)//4
o=Image.new('RGB',(w*4,h*r))
for i,x in enumerate(im): o.paste(x,((i%4)*w,(i//4)*h))
o.save(sys.argv[2])
P
