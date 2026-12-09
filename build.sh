#!/bin/sh
# Build the 32K image (RAMTOP=8000h): camel8080.asm -> camel8080.hex + camel8080.bin
# Usage: ./build.sh        (set ASM=/path/to/asm8080 if it is not on your PATH)
cd "$(dirname "$0")" || exit 1
${ASM:-asm8080} camel8080.asm
