#!/usr/bin/env python3
"""Embed prelude.fth into camel8080.asm.

The prelude is Forth source that CamelForth EVALUATEs at cold start (see prelude.fth).
This script turns it into a block of DB lines between the labels PRELUDE: and
PRELUDE_LEN, replacing the old block in camel8080.asm (or inserting one the first time).

Usage:   python3 mkprelude.py          # run after editing prelude.fth, then ./build.sh
Files:   reads/writes camel8080.asm and reads prelude.fth, both in this script's directory.
Rules for prelude.fth: lines starting with a backslash are dropped; blank lines are dropped;
         everything else is joined into one long line, so avoid backslash comments mid-line.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ASM = os.path.join(HERE, 'camel8080.asm')
FTH = os.path.join(HERE, 'prelude.fth')
END_MARK = 'PRELUDE_LEN equ PRELUDE_END-PRELUDE\n'

src = open(ASM).read()

# 1. Flatten the Forth source: drop comment/blank lines, join the rest with spaces.
txt = ' '.join(l.strip() for l in open(FTH) if l.strip() and not l.startswith('\\'))

# 2. Cut it into 60-character pieces, one DB line each (keeps asm lines short).
chunks = [txt[i:i + 60] for i in range(0, len(txt), 60)]

def db(chunk):
    """Make one DB line. The characters ' " ; would confuse the assembler inside a
    quoted string, so each is emitted as a hex byte (e.g. 27h) between quoted runs."""
    out, cur = [], ''
    for ch in chunk:
        if ch in "'\";":
            if cur:
                out.append("'" + cur + "'")
                cur = ''
            out.append('%02Xh' % ord(ch))
        else:
            cur += ch
    if cur:
        out.append("'" + cur + "'")
    return '        DB ' + ','.join(out)

block = ('PRELUDE:\n' + '\n'.join(db(c) for c in chunks) + '\nPRELUDE_END:\n' + END_MARK)

# 3. Replace the existing block, or on first use insert it before the banner string and
#    add the EVALUATE call to COLD.
start = src.find('PRELUDE:\n')
if start >= 0:
    end = src.index(END_MARK) + len(END_MARK)
    src = src[:start] + block + src[end:]
else:
    src = src.replace("banner_str: DB 'CamelForth/8080 for Altair 8800'",
                      block + "\nbanner_str: DB 'CamelForth/8080 for Altair 8800'", 1)
    src = src.replace("        DW lit,banner_str,lit,banner_len,TYPE,CR\n",
                      "        DW lit,PRELUDE,lit,PRELUDE_LEN,EVALUATE\n"
                      "        DW lit,banner_str,lit,banner_len,TYPE,CR\n", 1)

open(ASM, 'w').write(src)
print('prelude: %d bytes embedded' % len(txt))
