#!/usr/bin/env python3
"""run.py - run VAX test programs on a VAX 8600 reference simulator and on
the RTL, compare.

Usage (from the project root):

    python3 tests/mmu/run.py [-v] [test.s ...]      (default: tests/mmu/t*.s)

Each test is a VAX MACRO-subset source for tools/vasm.py. Lines starting with
';@' in it are directives for this script:

    ;@ start=1000            start PC (hex; default: lowest address in the image)
    ;@ dump=8000:10          longwords to compare, addr:count in hex (repeatable)
    ;@ clocks=2000000        clock budget for the RTL
    ;@ ignore=R12,R13        registers/PSL not to compare
    ;@ rtl=18008:03C00000     the RTL value is checked against this instead of
                             the reference simulator's (a documented
                             difference)
    ;@ mask=1800C:FFFFFFF0     longwords compared under a mask (e.g. condition
                             codes that the SRM leaves UNPREDICTABLE)
    ;@ page=18004             longwords compared only for the page (VA<31:9>):
                             the fault VA is "some address in the faulting
                             page" (SRM 4.9), the two may differ
    ;@ halt=6                 the RTL must stop with this halt code (hex)
    ;@ noref                  the reference simulator behaves differently
                             on purpose: only the
                             RTL runs, checked against expect= and rtl=
    ;@ expect=R6:0,R5:5       register values the RTL must end with (noref)
    ;@ board=halt|skip        for mkboard.py: the test ends in a processor
                             halt (runs last on the board) / is left out
    ;@ disk0=pattern[:n][:ro] the image of RP07 unit 0 (disk1: unit 1,
                             disk2: the console pack, the console's RL02)
                             on the RTL bench: a generated disk (see
                             sim/hpsdisk.h), n sectors, read only
    ;@ dua0=pattern[:n][:ro]  the image of the UDA50's unit 0 (to dua3)
    ;@ tape0=blank[:kb][@clk] a blank tape on TU78 unit 0 (tape1: unit 1), an
                             image of kb KB (100), mounted at clock clk

The program runs from PSL 041F0000 (kernel mode, interrupt stack, IPL 1F) and
must end in HALT. Both machines are compared on R0..R14, PSL, the PC after the
HALT and the dumped memory.

Needs: the reference simulator (REFSIM environment variable; by default the
open-simh vax8600 binary in ../open-simh/BIN) and the RTL
bench (make -C sim cputb).

Speed: CPU8600=1 runs them with the OSD's CPU Speed at VAX 8600; only the
clocks may change.

Power-up state: RTLBIN=sim/obj_cpux/Vtb_cpu (make -C sim cputbx) with
RTLARGS="+verilator+rand+reset+2 +verilator+seed+7" runs the tests with every
register that has no initial value starting at random (reset+1: all ones)
instead of zero; all of them must still pass.
"""
import glob
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
VASM = os.path.join(ROOT, 'tools', 'vasm.py')
RTL = os.environ.get('RTLBIN', os.path.join(ROOT, 'sim', 'obj_cpu', 'Vtb_cpu'))
REFSIM = os.environ.get('REFSIM', os.environ.get('SIMH',
                        os.path.join(ROOT, '..', 'open-simh', 'BIN', 'vax8600')))


def directives(src):
    d = {'dump': [], 'ignore': set(), 'page': set(), 'rtl': {}, 'mask': {},
         'clocks': '4000000', 'start': None, 'halt': None, 'noref': False,
         'expect': {}}
    for line in open(src):
        if not line.startswith(';@'):
            continue
        for item in line[2:].split():
            k, _, v = item.partition('=')
            if k == 'dump':
                a, _, n = v.partition(':')
                d['dump'].append((int(a, 16), int(n or '1', 16)))
            elif k == 'ignore':
                d['ignore'].update(x.strip().upper() for x in v.split(','))
            elif k == 'rtl':
                for x in v.split(','):
                    a, _, val = x.partition(':')
                    d['rtl']['M%08X' % int(a, 16)] = int(val, 16)
            elif k == 'mask':
                for x in v.split(','):
                    a, _, m = x.partition(':')
                    d['mask']['M%08X' % int(a, 16)] = int(m, 16)
            elif k == 'page':
                d['page'].update('M%08X' % int(x, 16) for x in v.split(','))
            elif k == 'halt':
                d['halt'] = int(v, 16)
            elif k == 'noref':
                d['noref'] = True
            elif k == 'expect':
                for x in v.split(','):
                    r, _, val = x.partition(':')
                    d['expect'][r.strip().upper()] = int(val, 16)
            else:
                d[k] = v
    return d


def assemble(src, binf):
    out = subprocess.run([sys.executable, VASM, src, '-o', binf],
                         capture_output=True, text=True)
    if out.returncode:
        raise RuntimeError(out.stdout + out.stderr)
    m = re.search(r'bytes at ([0-9A-Fa-f]+)', out.stdout)
    return int(m.group(1), 16)


def run_ref(binf, load, start, dumps, tmp):
    ini = os.path.join(tmp, 'run.ini')
    with open(ini, 'w') as f:
        f.write('set cpu 32m\n')
        f.write('load -o %s %X\n' % (binf, load))
        f.write('dep pc %X\ndep psl 041F0000\ngo\n' % start)
        f.write('ex r0-r14\nex psl\nex pc\n')
        for a, n in dumps:
            f.write('ex %X/%X\n' % (a, 4 * n))
        f.write('exit\n')
    out = subprocess.run([REFSIM, ini], capture_output=True, text=True,
                         stdin=subprocess.DEVNULL, timeout=60).stdout
    res = {'stop': ''}
    for line in out.splitlines():
        m = re.match(r'^(R\d+|PSL|PC):\s+([0-9A-F]{8})', line)
        if m:
            res[m.group(1)] = int(m.group(2), 16)
            continue
        m = re.match(r'^([0-9A-F]+):\s+([0-9A-F]{8})$', line)
        if m:
            res['M%08X' % int(m.group(1), 16)] = int(m.group(2), 16)
            continue
        if 'PC:' in line and not line.startswith('PC'):
            res['stop'] = line.strip()
    return res, out


def run_rtl(binf, load, start, dumps, clocks, disks=None):
    if os.environ.get('CPU8600'):       # a VAX 8600's speed takes longer
        clocks = str(3 * int(clocks))
    args = [RTL, binf, '%X' % load, '%X' % start, clocks]
    args += ['%X:%X' % (a, n) for a, n in dumps]
    # RTLARGS: more arguments for the bench, e.g. the power-up state of
    # sim/obj_cpux/Vtb_cpu: "+verilator+rand+reset+2 +verilator+seed+7"
    args += os.environ.get('RTLARGS', '').split()
    env = dict(os.environ)
    env.pop('DISK0', None)
    env.pop('DISK1', None)
    env.pop('DISK2', None)
    env.pop('TAPE0', None)
    env.pop('TAPE1', None)
    for u in range(4):
        env.pop('DUA%d' % u, None)
    env.update(disks or {})
    out = subprocess.run(args, capture_output=True, text=True, cwd=ROOT,
                         timeout=600, env=env).stdout
    res = {'stop': ''}
    for line in out.splitlines():
        f = line.split()
        if not f:
            continue
        if f[0] == 'HALT':
            res['stop'] = line
            res['halt'] = int(f[1])
            res['PC'] = int(f[2], 16)
        elif re.match(r'^(R\d+|PSL)$', f[0]):
            res[f[0]] = int(f[1], 16)
        elif f[0] == 'M':
            res['M%08X' % int(f[1], 16)] = int(f[2], 16)
        elif f[0] == 'CLOCKS':
            res['clocks'] = int(f[1])
    return res, out


def main():
    verbose = '-v' in sys.argv
    tests = [a for a in sys.argv[1:] if a != '-v']
    if not tests:
        tests = sorted(glob.glob(os.path.join(ROOT, 'tests', 'mmu', 't*.s')))
    fails = 0
    for src in tests:
        name = os.path.basename(src)
        d = directives(src)
        with tempfile.TemporaryDirectory() as tmp:
            binf = os.path.join(tmp, 'prog.bin')
            try:
                load = assemble(src, binf)
            except RuntimeError as e:
                print('%-24s ASM ERROR\n%s' % (name, e))
                fails += 1
                continue
            start = int(d['start'], 16) if d['start'] else load
            # every longword a test checks is dumped, whether or not a
            # dump= range covers it
            covered = set('M%08X' % (a + 4 * k) for a, n in d['dump']
                          for k in range(n))
            for key in sorted(set(d['rtl']) | set(d['mask']) | d['page']):
                if key not in covered:
                    d['dump'].append((int(key[1:], 16), 1))
            if d['noref']:
                s, sout = dict(d['expect'], stop='(not run: noref)'), ''
            else:
                s, sout = run_ref(binf, load, start, d['dump'], tmp)
            disks = {k.upper(): d[k] for k in ('disk0', 'disk1', 'disk2', 'dua0',
                                               'dua1', 'dua2', 'dua3') if k in d}
            for k in ('tape0', 'tape1'):
                if k in d:
                    m = re.match(r'^blank(?::(\d+))?(@\d+)?$', d[k])
                    img = os.path.join(tmp, k)
                    with open(img, 'wb') as f:
                        f.write(b'\xff' * 4)      # the end of what is recorded
                        f.truncate(1024 * int(m.group(1) or 100))
                    disks[k.upper()] = img + (m.group(2) or '')
            r, rout = run_rtl(binf, load, start, d['dump'], d['clocks'], disks)
        keys = ['R%d' % i for i in range(15)] + ['PSL', 'PC']
        keys += ['M%08X' % (a + 4 * k) for a, n in d['dump'] for k in range(n)]
        if d['noref']:
            keys = [k for k in keys if k in d['expect'] or k in d['rtl']]
        diffs = []
        if d['halt'] is not None and r.get('halt') != d['halt']:
            diffs.append('  halt code  expected %X  rtl %s' % (
                d['halt'], '%X' % r['halt'] if 'halt' in r else '--'))
        for k in keys:
            if k in d['ignore']:
                continue
            sv, rv = s.get(k), r.get(k)
            if k in d['rtl']:
                sv = d['rtl'][k]
            if k in d['page'] and sv is not None and rv is not None:
                sv, rv = sv & ~0x1FF, rv & ~0x1FF
            if k in d['mask'] and sv is not None and rv is not None:
                sv, rv = sv & d['mask'][k], rv & d['mask'][k]
            if sv != rv:
                diffs.append('  %-10s ref %s  rtl %s' % (
                    k, '%08X' % sv if sv is not None else '--------',
                    '%08X' % rv if rv is not None else '--------'))
        ok = not diffs and 'TIMEOUT' not in r['stop']
        print('%-24s %s  (%s clocks)' % (name, 'PASS' if ok else 'FAIL', r.get('clocks', '?')))
        if not ok:
            fails += 1
            print('  ref:  %s' % s['stop'])
            print('  rtl:  %s' % r['stop'])
            print('\n'.join(diffs))
        if verbose:
            print(sout)
            print(rout)
    print('%d test(s), %d failed' % (len(tests), fails))
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
