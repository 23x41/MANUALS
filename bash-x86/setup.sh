#!/bin/bash
# Fetch bash 5.3.9, build it with debug symbols in vendor/, and compile the labs.
set -e
cd "$(dirname "$0")"
mkdir -p vendor/patches
if [[ ! -x vendor/bash-5.3/bash ]]; then
  cd vendor
  url=https://ftp.gnu.org/gnu/bash
  curl -fsSLO "$url/bash-5.3.tar.gz"
  tar xzf bash-5.3.tar.gz
  for i in 00{1..9}; do
    curl -fsSL -o "patches/bash53-$i" "$url/bash-5.3-patches/bash53-$i"
    patch -d bash-5.3 -p0 -s < "patches/bash53-$i"
  done
  cd bash-5.3
  CFLAGS="-g -O2 -fno-omit-frame-pointer -Wno-error" ./configure --quiet --without-bash-malloc --with-curses
  make -s -j"$(nproc)" > ../make.log 2>&1 || { tail ../make.log; exit 1; }
  cd ../..
fi
cd labs
gcc -O2 -Wall -o icount icount.c
gcc -O2 -Wall -o forkcost forkcost.c
gcc -O2 -fcf-protection=none -c add.c
gcc -O2 -fcf-protection=none -fno-pic -c pick.c
for p in hello nsh; do nasm -felf64 "$p.asm"; ld -o "$p" "$p.o"; done
echo "Ready: vendor/bash-5.3/bash and the programs in labs/"
