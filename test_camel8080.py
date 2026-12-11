#!/usr/bin/env python3
"""Regression tests for CamelForth/8080. Each test runs in a fresh simulator.
Usage: python3 test_camel8080.py [image.bin] [path/to/sim8080.py]
Defaults: camel8080.bin and sim8080.py in this script's directory.
The machine is booted once (the prelude takes ~8M instructions); each test then runs on a
copy of that booted snapshot, and ends when the machine has been idle for a while.
A test passes if its regex matches the part of the output AFTER the echoed input."""
import sys, re, importlib.util, os

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'camel8080.bin')
SIM = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HERE, 'sim8080.py')
spec = importlib.util.spec_from_file_location('sim8080', SIM)
sim = importlib.util.module_from_spec(spec); spec.loader.exec_module(sim)

# (name, input lines, regex expected in output)
T = []
def t(name, src, expect, sio=2): T.append((name, src, expect, sio))   # sio: 2 = 88-2SIO, 1 = 88-SIO

# --- basics
t('add', '1 2 + . CR', r'\b3 ')
t('xor', '2 3 XOR . CR', r'\b1 ')
t('mod', '10 3 MOD . CR', r'\b1 ')

# --- SM/REM  (n_lo n_hi d -- rem quot): prints quot then rem
for a, b, d, q, r in [(7,0,3,2,1), (-7,-1,3,-2,-1), (7,0,-3,-2,1), (-7,-1,-3,2,-1),
                      (0,0,1,0,0), (-32768,-1,1,-32768,0), (0,1,3,21845,1),
                      (6,0,3,2,0), (-6,-1,3,-2,0)]:
    t(f'SM/REM {a} {b} {d}', f'{a} {b} {d} SM/REM . . CR', rf'(?<!\S){q} {r} ')

# --- ENVIRONMENT?
t('env MAX-N', 'S" MAX-N" ENVIRONMENT? . . CR', r'-1 32767 ')
t('env FLOORED', 'S" FLOORED" ENVIRONMENT? . . CR', r'-1 0 ')
t('env bogus', 'S" BOGUS" ENVIRONMENT? . CR', r'\b0 ')

# --- .(
t('.( basic', '.( hello there) CR', r'hello there')
t('.( empty', '.( ) .( X) CR', r'X')
t('.( unterminated', '.( abc', r'abc')
t('.( then more', '.( one) .( two) CR', r'onetwo')

# --- SOURCE-ID
t('SOURCE-ID', 'SOURCE-ID . CR', r'\b0 ')

# --- :NONAME
t(':NONAME', ':NONAME 42 . ; EXECUTE', r'\b42 ')
t(':NONAME two', ':NONAME 1 . ; :NONAME 2 . ; EXECUTE EXECUTE', r'\b2 1 ')

# --- C"
t('C" interp', 'C" hello" COUNT TYPE', r'hello')
t('C" compile', ': a C" world" COUNT TYPE ; a', r'world')
t('C" spaces', ': a C" a b  c" COUNT TYPE ; a', r'a b  c')
t('C" empty', ': a C" " COUNT NIP . ; a', r'\b0 ')
t('C" 1 char', ': a C" x" COUNT TYPE ; a', r'x')
t('C" 2 char', ': a C" xy" COUNT TYPE ; a', r'xy')
t('C" 3 char', ': a C" xyz" COUNT TYPE ; a', r'xyz')
t('C" two', ': a C" one" COUNT TYPE C" two" COUNT TYPE ; a', r'onetwo')
t('C" count', ': a C" abcde" C@ . ; a', r'\b5 ')
t('C" then code', ': a C" ab" DROP 7 . ; a', r'\b7 ')

# --- ?DO
t('?DO loop', ': a 5 0 ?DO I . LOOP ; a', r'0 1 2 3 4 ')
t('?DO skip', ': a 3 3 ?DO 9 . LOOP 8 . ; a', r'\b8 (?!.*9)')
t('?DO 0 0', ': a 0 0 ?DO 9 . LOOP 8 . ; a', r'\b8 ')
t('?DO nested', ': a 2 0 ?DO 2 0 DO J . I . LOOP LOOP ; a', r'0 0 0 1 1 0 1 1 ')
t('?DO in DO', ': a 2 0 DO 2 2 ?DO 9 . LOOP I . LOOP ; a', r'0 1 (?!.*9)')
t('?DO LEAVE', ': a 10 0 ?DO I . I 2 = IF LEAVE THEN LOOP ; a', r'0 1 2 ')
t('?DO +LOOP', ': a 10 0 ?DO I . 3 +LOOP ; a', r'0 3 6 9 ')
t('?DO -step', ': a 0 5 ?DO I . -2 +LOOP ; a', r'5 3 1 ')
t('DO LOOP', ': a 3 0 DO I . LOOP ; a', r'0 1 2 ')

# --- SAVE-INPUT / RESTORE-INPUT
t('SAVE-INPUT n', 'SAVE-INPUT . DROP DROP CR', r'\b2 ')
t('RESTORE flag', ': a SAVE-INPUT RESTORE-INPUT . ; a', r'(?<!\S)0 ')
t('RESTORE rewinds', 'VARIABLE n : rw IF RESTORE-INPUT DROP ELSE 2DROP DROP THEN ; '
                     'SAVE-INPUT 1 n +! n @ 3 < rw n @ .', r'\b3 ')

# --- MARKER
t('MARKER basic', 'MARKER m : f 99 . ; f m f', r'\b99 .*\?')
t('MARKER HERE', 'HERE MARKER m : f 1 ; m HERE = .', r'-1 ')
t('MARKER stack', 'MARKER a : f1 1 . ; MARKER b : f2 2 . ; b f1 f2', r'\b1 .*\?')
t('MARKER stack outer', 'MARKER a : f1 1 . ; MARKER b : f2 2 . ; a f1', r'\?')
t('MARKER reuse', 'MARKER m : f 1 . ; m : f 2 . ; f', r'\b2 ')
t('MARKER self gone', 'MARKER m m m', r'\?')

# --- REFILL (second line is supplied; REFILL should consume it)
t('REFILL flag', ': a REFILL . ; a\r5 6 + . CR', r'-1 ')

# --- defining words must leave the stack alone
t('CREATE depth', '5 6 CREATE x . .', r'(?<!\S)6 5 ')
t('VARIABLE depth', '1 2 3 VARIABLE v . . .', r'(?<!\S)3 2 1 ')
t('CONSTANT', '31416 CONSTANT pi pi .', r'31416 ')
t('CONSTANT depth', '7 8 CONSTANT k . k .', r'(?<!\S)7 8 ')
t('colon depth', '5 6 : y ; . .', r'(?<!\S)6 5 ')
t('MARKER depth', '5 6 MARKER m m . .', r'(?<!\S)6 5 ')

# --- arithmetic added/fixed after running the Forth Standard core tests
t('UM*', 'HEX 10 3 UM* . . DECIMAL', r'(?<!\S)0 30 ')
t('UM* big', 'HEX FFFF FFFF UM* . . DECIMAL', r'(?<!\S)-2 1 ')
t('M*', '-3 3 M* . .', r'(?<!\S)-1 -9 ')
t('S>D', '-5 S>D . .', r'(?<!\S)-1 -5 ')
t('FM/MOD', '-7 -1 2 FM/MOD . .', r'(?<!\S)-4 1 ')
t('FM/MOD 2', '7 0 -2 FM/MOD . .', r'(?<!\S)-4 -1 ')
t('*/MOD', '10 3 4 */MOD . .', r'(?<!\S)7 2 ')
t('*/', '10 3 4 */ .', r'(?<!\S)7 ')
t('< overflow', 'HEX 8000 7FFF < . 7FFF 8000 < . DECIMAL', r'(?<!\S)-1 0 ')
t('> overflow', 'HEX 7FFF 8000 > . 8000 7FFF > . DECIMAL', r'(?<!\S)-1 0 ')
t('MIN MAX', 'HEX 8000 7FFF MIN . 8000 7FFF MAX . DECIMAL', r'8000 7FFF ')
t('LSHIFT 0', '5 0 LSHIFT . 3 4 LSHIFT .', r'(?<!\S)5 48 ')
t('RSHIFT 0', '5 0 RSHIFT . 48 4 RSHIFT .', r'(?<!\S)5 3 ')
t('U>', '5 3 U> . 3 5 U> . -1 1 U> .', r'(?<!\S)-1 0 -1 ')
t('ABORT" false', ': a ABORT" boom" ." fine" ; 0 a', r'fine')
t('ABORT" true', ': a ABORT" boom" ." fine" ; 1 a', r'boom(?!.*fine)')
t('\\ comment', '1 . \\ 2 .', r'(?<!\S)1 (?!.*2)')

# --- IMMEDIATE must set the flag on the new word, not corrupt the previous one
t('IMMEDIATE prev word', ": GT1 123 ; : GT2 ['] GT1 ; IMMEDIATE GT2 EXECUTE .", r'(?<!\S)123 ')
t('IMMEDIATE acts', ': g 5 . ; IMMEDIATE : h g ; 1 .', r'(?<!\S)5 .*1 ')

# --- found by the Forth Standard core tests
t('EVALUATE restores', ': g S" 1 2 +" ; g EVALUATE . 9 .', r'(?<!\S)3 9 ')
t('EVALUATE defines', ': g S" : h 345 ;" ; g EVALUATE h .', r'(?<!\S)345 ')
t('FIND flags', 'HERE 3 C, CHAR D C, CHAR U C, CHAR P C, FIND . . HERE 1 C, CHAR \\ C, FIND . .', r'(?<!\S)-1 \d+ ')
t('multi WHILE', ': a BEGIN DUP 2 > WHILE DUP 5 < WHILE DUP 1+ REPEAT 123 ELSE 345 THEN ;\r3 a . . . . 1 a . .', r'123 5 4 3 .*345 1 ')
t('SPACES', '3 SPACES 5 . 0 SPACES 6 .', r'   5 6 ')
t('>NUMBER 32-bit', 'HEX 0 0 S" FFFFFFFF" >NUMBER DROP DROP . . DECIMAL', r'(?<!\S)-1 -1 ')
t('# 32-bit', 'HEX FFFF FFFF <# #S #> TYPE DECIMAL', r'FFFFFFFF')
t('2@ 2!', 'CREATE d 2 CELLS ALLOT 7 8 d 2! d 2@ . . d @ .', r'(?<!\S)8 7 8 ')
t('/MOD negative', '7 -3 /MOD . . -7 3 /MOD . .', r'(?<!\S)-2 1 -2 -1 ')

# --- found by the core-extension tests
t('RECURSE noname', ':NONAME DUP IF DUP >R 1- RECURSE R> THEN ; CONSTANT rn 3 rn EXECUTE . . . .', r'(?<!\S)3 2 1 0 ')
t('RECURSE colon', ': f DUP IF DUP . 1- RECURSE THEN ; 3 f DROP', r'(?<!\S)3 2 1 ')
t('PARSE', 'CHAR | PARSE abc| NIP . 5 .', r'(?<!\S)3 5 ')
t('PARSE text', 'CHAR ) PARSE hello) TYPE', r'hello')
t('PARSE empty', 'CHAR | PARSE | NIP .', r'(?<!\S)0 ')
t('LEAVE -step', ': a 4 1 ?DO I . I -2 = IF LEAVE THEN -1 +LOOP ." e" ; a', r'1 0 -1 -2 e')
t('DEFER IS', "DEFER d : a 5 . ; ' a IS d d", r'(?<!\S)5 ')
t('UNUSED', 'UNUSED 0> .', r'-1 ')
t('BUFFER:', '3 CELLS BUFFER: bb 7 bb ! bb @ .', r'(?<!\S)7 ')

# --- misc
t('COMPARE eq', 'S" abc" S" abc" COMPARE . CR', r'\b0 ')
t('COMPARE lt', 'S" abc" S" abd" COMPARE . CR', r'-1 ')
t('COMPARE gt', 'S" abd" S" abc" COMPARE . CR', r'\b1 ')

t('double literal', '-2. D. 1. . . CR', r'-2 +0 1')
t('double literal compiled', ': X 5. ; X . . CR', r'0 5')
t('base prefixes', '#10 $ff %101 . . . CR', r'5 255 10')
t('prefix keeps base', '$ff DROP BASE @ . CR', r'\b10 ')
t('lowercase hex digits', '16 BASE ! 12aBcDeF. D. DECIMAL CR', r'12ABCDEF')
t('D+ carry', '65535. 1. D+ D. CR', r'65536')
t('D- ', '5. 7. D- D. CR', r'-2')
t('D< / DU<', '-1. 1. D< . -1. 1. DU< . CR', r'-1 +0')
t('DMAX DMIN', '5. -7. DMAX D. 5. -7. DMIN D. CR', r'5 +-7')
t('D2* D2/', '-4. D2/ D. 100000. D2* D. CR', r'-2 +200000')
t('M*/', '-5. 7 3 M*/ D. 100000. 3 2 M*/ D. CR', r'-11 +150000')
t('M+ keeps IP', '1. 2 M+ D. 3 . CR', r'3 +3')
t('2ROT', '1. 2. 3. 2ROT D. D. D. CR', r'1 +3 +2')
t('2CONSTANT 2VALUE', '1 2 2CONSTANT C2 C2 . . 3 4 2VALUE V2 5 6 TO V2 V2 . . CR', r'2 1 6 5')
t('QUIT resets STATE', ': X BOGUS\n1 2 + . CR', r'3')

t('-TRAILING', 'S" abc  " -TRAILING . DROP CR', r'3')
t('SEARCH found', 'S" hello world" S" wor" SEARCH . . DROP CR', r'-1 +5')
t('SEARCH miss', 'S" hello" S" xyz" SEARCH . . DROP CR', r'0 +5')
t('SLITERAL', ': X [ S" hi" ] SLITERAL ; X TYPE CR', r'hi')
t('REPLACES SUBSTITUTE', 'CREATE B 40 ALLOT S" wxyz" S" m1" REPLACES S" a%m1%b%%" B 40 SUBSTITUTE . TYPE CR', r'1 +awxyzb%')
t('UNESCAPE', 'CREATE B 40 ALLOT S" a%b" B UNESCAPE TYPE CR', r'a%%b')

t('ABORT" caught silently', ': U 1 ABORT" msg" ; \' U CATCH . CR', r'-2')
t('ABORT" uncaught prints', ': U 1 ABORT" msg!" ; U', r'msg!')
t('undefined word THROW -13', ': U S" BOGUSWORD" EVALUATE ; \' U CATCH . CR', r'-13')
t('AHEAD', ': X AHEAD 1 THEN 2 ; X . CR', r'2')
t('[IF] [ELSE]', 'TRUE [IF] 1 [ELSE] 2 [THEN] . FALSE [IF] 3 [ELSE] 4 [THEN] . CR', r'1 +4')
t('N>R NR>', ': T N>R 9 NR> ; 1 2 3 3 T . . . . . CR', r'3 +3 +2 +1 +9')
t('SYNONYM', '5 CONSTANT K SYNONYM KK K KK . CR', r'5')
t('search order', 'WORDLIST CONSTANT W ALSO W SET-CURRENT : ZZ 7 ; DEFINITIONS PREVIOUS GET-ORDER . DROP CR', r'1')
t('wordlist hides', 'WORDLIST CONSTANT W W SET-CURRENT : ZZ 7 ; FORTH-WORDLIST SET-CURRENT ZZ', r'ZZ\?')
t('structures', 'BEGIN-STRUCTURE P 1 CHARS +FIELD PA FIELD: PB END-STRUCTURE P . 0 PB . CR', r'3 +1')
t('ALLOCATE FREE', '10 ALLOCATE . DUP 77 SWAP C! DUP C@ . FREE . CR', r'0 +77 +0')
t('locals', ': L {: A B | C :} 5 TO C A B C ; 1 2 L . . . CR', r'5 +2 +1')
t('locals nested', ': F {: N :} N 1 > IF N N 1- RECURSE * ELSE 1 THEN ; 5 F . CR', r'120')
t('2VALUE TO', '1 2 2VALUE V 3 4 TO V V . . CR', r'4 +3')
t('? prints cell', 'VARIABLE QV 7 QV ! QV ? CR', r'\b7 ')
t('WORDS lists user word first', ': ZZTOP 1 ; WORDS', r'ZZTOP .*\bDUP\b')
t('WORDS wraps lines', 'WORDS', r'LMODE NV {2,}NA')   # line break (flattened to spaces by the harness) after NV
t('#LOCALS', 'S" #LOCALS" ENVIRONMENT? . . CR', r'-1 +32')

# --- the same machine on the 88-SIO card (active-low status bits, sense switches = 0)
t('88-SIO add', '1 2 + . CR', r'\b3 ', 1)
t('88-SIO definition', ': SQ DUP * ; 7 SQ . CR', r'\b49 ', 1)
t('88-SIO string output', ': G ." Hello" CR ; G', r'Hello', 1)
t('88-SIO KEY', 'KEY .\nQ', r'\b81 ', 1)
t('88-SIO ?KEY with input', '?KEY . .\nZ', r'-1 +90 ', 1)
t('88-SIO ?KEY without input', '?KEY . CR', r'\b0 ', 1)
t('88-SIO WORDS', 'WORDS', r'\bDUP\b', 1)
t('88-2SIO KEY', 'KEY .\nQ', r'\b81 ')
t('88-2SIO ?KEY with input', '?KEY . .\nZ', r'-1 +90 ')
t('88-2SIO ?KEY without input', '?KEY . CR', r'\b0 ')

_SNAP = {}
def _boot(sio=2):
    """Boot once per serial card (prelude included), then reuse a snapshot of the idle machine."""
    import copy
    cpu = sim.CPU(open(BIN, 'rb').read(), sio=sio); cpu.input_buf = b''
    last = 0; seen = 0
    while True:
        cpu.step()
        if len(cpu.output_buf) > seen: seen = len(cpu.output_buf); last = cpu.cycles
        if cpu.cycles - last > 500000 and b'Altair' in bytes(cpu.output_buf): break
    _SNAP[sio] = copy.deepcopy(cpu)

def run(src, max_cycles=50_000_000, sio=2):
    import copy
    if sio not in _SNAP: _boot(sio)
    cpu = copy.deepcopy(_SNAP[sio])
    base = len(cpu.output_buf)
    cpu.input_buf = (src.replace('\n', '\r') + '\r').encode('ascii')
    last = cpu.cycles; seen = base; end = cpu.cycles + max_cycles
    while cpu.cycles < end:
        cpu.step()
        if cpu.halted: break
        if len(cpu.output_buf) > seen: seen = len(cpu.output_buf); last = cpu.cycles
        if not cpu.input_buf and cpu.cycles - last > 500000: break
    return bytes(cpu.output_buf).decode('ascii', errors='replace')

def after_echo(out, src):
    """Strip the echoed input so expectations can't match the echo."""
    first = src.split('\r')[0]
    i = out.find(first)
    return out[i + len(first):] if i >= 0 else out

fails = 0
# start-up output on both cards: ten progress asterisks, then the banner
for sio in (2, 1):
    _boot(sio)
    boot = bytes(_SNAP[sio].output_buf).decode('ascii', errors='replace')
    name = 'start-up banner, ' + ('88-SIO' if sio == 1 else '88-2SIO')
    T.append((name, None, None, sio))
    if re.match(r'^\*{10}CamelForth/8080 for Altair 8800\n', boot):
        print(f'ok    {name}')
    else:
        fails += 1
        print(f'FAIL  {name}\n      got   : {boot[:100]!r}')

for name, src, expect, sio in T:
    if src is None: continue
    try:
        out = run(src, sio=sio)
    except Exception as e:
        print(f'ERROR {name}: {e}'); fails += 1; continue
    tail = after_echo(out, src).replace('\n', ' ')
    if re.search(expect, tail, re.S):
        print(f'ok    {name}')
    else:
        fails += 1
        print(f'FAIL  {name}\n      input : {src!r}\n      expect: /{expect}/\n      got   : {tail.strip()!r}')
print(f'\n{len(T)-fails}/{len(T)} passed')
sys.exit(1 if fails else 0)
