#!/usr/bin/env python3
"""mkfuzztest.py - build software/fuzztest.bin: random programs of fuzz.py that
the core runs itself (on the board, or in the full-system simulation), many
times each, checking what they leave.

    python3 tests/fuzz/mkfuzztest.py [-o software/fuzztest.bin] [-s seed]
                                     [-c programs] [-n items] [-p passes]

    -s, -c   fuzz.py's seeds: from seed on, that many (default 1, 40)
    -n       the length of a program (default 80)
    -p       how often each is run, with other timer interrupts and page
             faults every time (default 100)

Every program is run on the reference simulator first; what it leaves there
- the log, the data, the stacks, each reduced to a longword - is what the core
must get, whatever the interrupts - and, if a disk is mounted on DRA0, while
the disk is read. A failure on the board says the program's
number and the pass: "python3 tests/fuzz/fuzz.py -n 80 NUMBER 1" runs the
same program in simulation (as in pass 1; -t gives another period).

Load the result at 1000 and start it there (the OSD defaults). Needs the
reference simulator (see tests/mmu/run.py).
"""
import getopt
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import fuzz                                                  # noqa: E402

RUN = 0x300000


def vasm(src, binf, *inc):
    out = subprocess.run([sys.executable, os.path.join(ROOT, 'tools', 'vasm.py'),
                          src, '-o', binf], capture_output=True, text=True)
    if out.returncode:
        raise SystemExit(out.stdout + out.stderr)
    return open(binf, 'rb').read()


def reduced(longs, start=0):
    """frunner.s's hash."""
    h = start
    for x in longs:
        h = (((h << 5) | (h >> 27)) + x) & 0xFFFFFFFF
    return h


def main():
    opts, _ = getopt.getopt(sys.argv[1:], 'o:s:c:n:p:h')
    opts = dict(opts)
    if '-h' in opts:
        print(__doc__)
        return
    outf = opts.get('-o', os.path.join(ROOT, 'software', 'fuzztest.bin'))
    first, count = int(opts.get('-s', 1)), int(opts.get('-c', 40))
    items, passes = int(opts.get('-n', 80)), int(opts.get('-p', 100))
    with tempfile.TemporaryDirectory() as tmp:
        progs, table = [], []
        for seed in range(first, first + count):
            text = fuzz.Prog(seed, items=items, dma=0).text()
            binf = os.path.join(tmp, 'p%d.bin' % seed)
            load, syms = fuzz.assemble(text, binf)
            end = syms['fz_end']
            bfile = os.path.join(tmp, 'b%d.bin' % seed)
            _, syms = fuzz.assemble(text, bfile, board=True)
            progs.append((seed, binf, load, open(bfile, 'rb').read(), syms, end))
        refs = fuzz.run_refs([(p[1], p[2]) for p in progs], tmp)
        images = []
        for (seed, _, load, img, syms, end), r in zip(progs, refs):
            if r.get('PC') != fuzz.S0 + end + 1:
                raise SystemExit('seed %d: the reference: %s' % (seed, r['stop']))
            end = r['R11'] & 0x3FFFFFFF

            def mem(a, b):
                return [r['M%08X' % x] for x in range(a, b, 4)]
            log = reduced(mem(0x20000, end), end - 0x20000)
            data = reduced(mem(0x30000, 0x32000), reduced(mem(0x18000, 0x1A000)))
            stk = reduced(mem(0x2BA00, 0x2BE00), reduced(mem(0x1DA00, 0x1DE00)))
            code = img[:0x18000 - load].rstrip(b'\0')
            code += bytes(-len(code) % 4)
            rest = img[0x18000 - load:]
            n = len(images)
            images += [('code%d' % n, code), ('data%d' % n, rest)]
            table.append((seed, 'code%d' % n, len(code), 'data%d' % n, len(rest),
                          syms['seed'], syms['nicr'], log, data, stk))
        with open(os.path.join(tmp, 'fsuite.inc'), 'w') as f:
            f.write('NPROG = %d\nNPASS = %d\n' % (count, passes))
            # fuzz.inc's variables for the disk: the same place in all
            for n, v in (('V_DON', 'dma_on'), ('V_DREF', 'dma_ref'),
                         ('V_DRND', 'dma_rnd'), ('V_DN', 'dma_n'),
                         ('V_DERR', 'dma_err')):
                a = {p[4][v] for p in progs}
                assert len(a) == 1
                f.write('%s = ^x%X\n' % (n, a.pop()))
            f.write('ptab:\n')
            for t in table:
                f.write('\t.long\t' + ', '.join(
                    x if isinstance(x, str) else '^x%X' % x for x in t) + '\n')
            for name, img in images:
                f.write('\t.align\t4\n%s:\n' % name)
                for k in range(0, len(img), 16):
                    f.write('\t.byte\t' + ', '.join('^x%X' % b for b in
                                                    img[k:k + 16]) + '\n')
        # the runner and the programs, behind tests/mmu's boot.s, which
        # copies them to 300000
        for d, name in ((HERE, 'frunner.s'), (os.path.join(ROOT, 'tests', 'mmu'),
                                              'boot.s')):
            open(os.path.join(tmp, name), 'w').write(
                open(os.path.join(d, name)).read())
        runner = vasm(os.path.join(tmp, 'frunner.s'), os.path.join(tmp, 'r.bin'))
        open(os.path.join(tmp, 'payload.inc'), 'w').write('PLEN = %d\n' % len(runner))
        boot = vasm(os.path.join(tmp, 'boot.s'), os.path.join(tmp, 'boot.bin'))
        boot += bytes(-len(boot) % 16)
    open(outf, 'wb').write(boot + runner)
    print('%s: %d bytes, %d programs, %d passes; load and start at 1000' % (
        outf, len(boot) + len(runner), count, passes))


if __name__ == '__main__':
    main()
