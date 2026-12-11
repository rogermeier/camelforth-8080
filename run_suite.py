#!/usr/bin/env python3
"""Run Forth source files through CamelForth/8080 inside the 8080 simulator.

Usage:   python3 run_suite.py file1.fth [file2.fth ...]
Output:  the Forth console output on stdout; a one-line summary
         "[N lines, C cycles, input left L]" on stderr (L > 0 means the run stopped early).
Env:     BIN   binary image to boot          (default camel8080.bin)
         SIM   path to the simulator module  (default sim8080.py next to this script)
         MAXC  cycle limit                   (default 400000000)
         SIO   serial card to simulate       (2 = 88-2SIO, the default; 1 = 88-SIO)

How it works: all files are concatenated (blank lines and lines starting with a
backslash are dropped), sent to the machine as keyboard input with CR line ends, and the
simulator runs until the input is used up and the machine has been idle for a while.
Lines longer than 80 characters get split by CamelForth's ACCEPT, so keep them short.
"""
import sys, os, importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
SIM = os.environ.get('SIM', os.path.join(HERE, 'sim8080.py'))
BIN = os.environ.get('BIN', os.path.join(HERE, 'camel8080.bin'))
MAXC = int(os.environ.get('MAXC', '400000000'))
SIO = int(os.environ.get('SIO', '2'))
IDLE_LIMIT = 3_000_000   # stop after this many instructions with no input left to read

# Load the simulator module from its file path.
spec = importlib.util.spec_from_file_location('sim8080', SIM)
sim = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sim)

# Gather the input lines from every file named on the command line.
lines = []
for fname in sys.argv[1:]:
    for l in open(fname, errors='replace').read().replace('\r', '').split('\n'):
        s = l.strip()
        if s and not s.startswith('\\'):
            lines.append(s)
text = '\r'.join(lines) + '\r'

# Boot the image and feed it the text as keyboard input.
cpu = sim.CPU(open(BIN, 'rb').read(), sio=SIO)
cpu.input_buf = text.encode('ascii', 'replace')

idle = 0
while cpu.cycles < MAXC:
    try:
        cpu.step()
    except RuntimeError as e:          # e.g. unimplemented opcode: code ran into data
        print('SIMULATOR STOPPED:', e, file=sys.stderr)
        break
    if cpu.halted:
        break
    if not cpu.input_buf:              # all input consumed: count idle steps, then stop
        idle += 1
        if idle > IDLE_LIMIT:
            break

print(bytes(cpu.output_buf).decode('ascii', 'replace'))
print(f'[{len(lines)} lines, {cpu.cycles} cycles, input left {len(cpu.input_buf)}]', file=sys.stderr)
