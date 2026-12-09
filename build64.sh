#!/bin/sh
# Build a 64K-RAM variant (RAMTOP=0F800h) for the big test suites: c64.asm -> c64.hex + c64.bin
# The source is camel8080.asm with only the RAMTOP line changed.
# Usage: ./build64.sh      (set ASM=/path/to/asm8080 if it is not on your PATH)
cd "$(dirname "$0")" || exit 1
sed 's/^RAMTOP  equ 8000h/RAMTOP  equ 0F800h/' camel8080.asm > c64.asm &&
${ASM:-asm8080} c64.asm
