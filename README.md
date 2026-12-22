# CamelForth for the Intel 8080 / Altair 8800

![camelforth-8080](camel forth-8080.JPG)

An ANS Forth system for the Intel 8080, aimed at the MITS Altair 8800 and its emulators and replicas.
It is a port of Brad Rodriguez's Z80 CamelForth, extended well beyond the original: besides the Core and
Core-Extension word sets it provides the **Double-Number, String, Exception, Programming-Tools,
Search-Order, Facility, Memory-Allocation and Locals** word sets, plus `WORDS` and `?`.

* 16-bit cells, direct-threaded code, about 19 KB including its built-in Forth definitions
* Runs in 32 KB of RAM; serial I/O on an 88-SIO or 88-2SIO card, chosen with the front-panel sense switches
* Passes the Forth Standard test suites for all ten word sets above, plus its own regression tests

## Quick start

1. Load `camel8080.hex` (or `camel8080.bin`) into memory at address 0000h and run from 0000h.
2. Set sense bit 0 **before** power-on: 0 selects the 88-SIO (ports 00h/01h), 1 selects the 88-2SIO (ports 10h/11h).
3. After about 30 seconds on a real 2 MHz machine (the built-in Forth definitions are compiled at start-up;
   ten asterisks are printed as a progress indicator) the banner `CamelForth/8080 for Altair 8800` appears. Type Forth; the system answers `ok`.

```forth
: SQUARE  DUP * ;
7 SQUARE .
49  ok
```

## Documentation

* **[docs/CamelForth_8080_Guide.docx](docs/CamelForth_8080_Guide.docx)**: introduction to Forth and CamelForth,
  a tutorial, and a reference of every word in the system.
* **[build_and_test_readme.txt](build_and_test_readme.txt)**: how to build, test and modify the system.

## Building and testing

You need [asm8080](https://github.com/begoon/asm8080) and Python 3.

```sh
./build.sh                        # assemble camel8080.asm -> camel8080.hex / .bin
python3 test_camel8080.py         # 148 regression tests in the bundled 8080 simulator
FTS=/path/to/forth2012-test-suite/src ./runall.sh   # the ten Forth Standard test suites (and core again on the 88-SIO)
```

If `asm8080` is not on your PATH, prefix the commands with `ASM=/path/to/asm8080`.
See `build_and_test_readme.txt` for details.

## Repository contents

| File | Purpose |
|---|---|
| `camel8080.asm` | Complete source, including the embedded Forth start-up code |
| `camel8080.hex`, `camel8080.bin` | Assembled 32 KB image |
| `prelude.fth` | Forth source of the words compiled at start-up; edit this, then run `mkprelude.py` and `build.sh` |
| `mkprelude.py` | Embeds `prelude.fth` into `camel8080.asm` |
| `build.sh`, `build64.sh` | Assemble the 32 KB and 64 KB images |
| `sim8080.py` | Small Intel 8080 simulator used for testing |
| `run_suite.py`, `runall.sh` | Run the Forth Standard test suites in the simulator |
| `test_camel8080.py` | Regression tests |
| `docs/` | The guide |

## Differences from the Z80 CamelForth

`IMMEDIATE` no longer makes a word immediate by default; `ABORT` and `ABORT"` throw (-1, -2) so `CATCH` can
catch them; `ALIGN`/`ALIGNED` do nothing; input lines are limited to 80 characters. Block, File-Access,
Floating-Point and Extended-Character word sets, `SEE` and `BYE` are not provided. See Appendices A and B of the guide.

## Credits and licence

CamelForth is by Brad Rodriguez, copyright 1994, 1995 Bradford J. Rodriguez. The Intel 8080 / Altair 8800 port
and extensions are by Roger Meier and Claude (Anthropic), 2026. The Forth Standard test suite used for verification
is by the Forth200x community and is not included here.

Released under the **GNU General Public License, version 3 or later** (see `LICENSE`), as is the original CamelForth.
