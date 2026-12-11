#!/bin/sh
# Run every Forth Standard test suite against the 64K build, in parallel.
# Results: res_<suite>.out (console output), res_<suite>.err (cycle counts), all.sum (summary).
# In all.sum, bad= counts failed tests; q= counts unknown-word '?' lines. Expect bad=1 (the
# tester's own definition line) and q<=1 (a helper line) for each suite.
# Usage: FTS=/path/to/forth2012-test-suite/src ./runall.sh   (needs asm8080 and sim8080.py)
F=${FTS:-$(dirname "$0")/fts/src}
cd "$(dirname "$0")" || exit 1
./build64.sh >/dev/null
rm -f all.sum res_*.err
for t in core:"" coreext:coreexttest.fth double:doubletest.fth string:stringtest.fth exception:exceptiontest.fth tools:toolstest.fth searchorder:searchordertest.fth facility:facilitytest.fth memory:memorytest.fth locals:localstest.fth; do
  n=${t%%:*}; f=${t#*:}
  if [ "$n" = core ]; then FILES="$F/tester.fr $F/core.fr"; else FILES="$F/tester.fr $F/core.fr $F/utilities.fth $F/$f"; fi
  (BIN=c64.bin python3 run_suite.py $FILES > res_$n.out 2> res_$n.err) &
done
(SIO=1 BIN=c64.bin python3 run_suite.py $F/tester.fr $F/core.fr > res_coresio.out 2> res_coresio.err) &
wait
for n in core coreext double string exception tools searchorder facility memory locals coresio; do
  echo "$n: $(cat res_$n.err | tr '\n' ' ') bad=$(grep -c 'INCORRECT RESULT\|WRONG NUMBER' res_$n.out) q=$(grep -c '?$' res_$n.out)"
done > all.sum
cat all.sum
