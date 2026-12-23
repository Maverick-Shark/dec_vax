#!/usr/bin/env python3
"""run.py - DEC's console program on the 8600's console module, by itself.

    make -C sim csl
    python3 tests/console/run.py PACK [-v]

PACK is a console pack that boots (tools/mkconspack.py builds one from DEC's
tapes; it is copied, not written to). The bench (sim/csl_tb.cpp) has the
module, rtl/mister/vax_csl.v, a terminal and a model of the CPU's console
port, no CPU: VMS and the others are for the full system (sim/tb.cpp,
CONSOLE=halt). An operator's session is typed and what the program answers is
compared with what it should, step by step. Some ten minutes.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BIN = os.path.join(ROOT, 'sim/obj_csl/Vcsl')

# what is waited for and then typed (~ Return, | a pause, \- and \+ the pack
# out of the drive and in again), and what must come out of it
STEPS = [
    ('{>>>}SHOW PANEL~', r'off  off  off  off    Halt          Local'),
    ('{>>>}SHOW POWER~', r'Regl A  \+4\.99 V\s+NORMAL\s+OK\s+/\s+Inlet'),
    ('{>>>}E SID~', r'I 3E 040704D2'),
    ('{>>>}SHOW VERSION~', r'Console V9\.11 21-MAR-88\s+CNS prom V1\s+EMM prom V66'),
    ('{>>>}D 1000 12345678~{>>>}E 1000~', r'P 00001000 12345678'),
    ('{>>>}E/W 1002~', r'P 00001002 00001234'),
    ('{>>>}D/B 1001 FF~{>>>}E 1000~', r'P 00001000 1234FF78'),
    ('{>>>}D R3 89ABCDEF~{>>>}E R3~', r'G 03 89ABCDEF'),
    ('{>>>}E PSL~', r'U PSL 041F0000'),
    ('{>>>}E/N:3 1000~', r'P 00001000 1234FF78\s+P 00001004 0+\s+P 00001008 0+\s+P 0000100C 0+'),
    ('{>>>}D PC 2000~{>>>}NEXT~{>>>}~', r'\sPC 00002002>>>'),
    # the CPU runs, the terminal is its own; Ctrl+P
    ('{>>>}START 200~||||^P', r'\?MCP-I-CPSRUN, CPU is still running'),
    ('{>>>}E PC~', r'\?MCP-W-CSMNAV, CSM not running, HALT cpu first'),
    ('{>>>}HALT~', r'CPU stopped, INVOKED BY CONSOLE \(CSM code 11\)\s+PC 00000206'),
    ('{>>>}CONTINUE~||||^P', r'\?MCP-I-CPSRUN, CPU is still running'),
    ('{>>>}|HALT~', r'CPU stopped, INVOKED BY CONSOLE \(CSM code 11\)\s+PC 0000020C'),
    # the power supplies' margins
    ('{>>>}DEBUG~{>>>>}SET MARGIN HIGH A~{>>>>}SHOW POWER~', r'Regl A  \+5\.24 V\s+HIGH\s+OK'),
    ('{>>>>}SET MARGIN NORMAL~{>>>>}MACRO~', r'Total memory available is 32\. Megabytes'),
    # another pack in the drive
    ('{>>>}\\-||||HELP~{pack}', r'\?WRONG CONSOLE PACK OR A DISK SUBSYSTEM ERR'),
    ('|\\+||~{Select }', r'help available:\s+CONSOLE_COMMAND_SYNTAX'),
    # the PROM
    ('~{>>>}PROM~||Y~{ROM> }', r'ROM> '),
    ('D 40 1234~{ROM> }E 40~', r'000040 / 001234'),
    ('{ROM> }B~{>>>}', r'VAX 8600 Console V9\.11'),
    ('REBOOT~{>>>}', r'\?Console Reboot Initiated.*VAX 8600 Console V9\.11.*IOA0 is an SBIA'),
    ('|', r''),
]


def main():
    args = [a for a in sys.argv[1:] if a != '-v']
    if len(args) != 1:
        raise SystemExit(__doc__)
    # the firmware on file is the source's
    tmp = tempfile.mkdtemp()
    shutil.copy(args[0], os.path.join(tmp, 'pack.dsk'))
    r = subprocess.run([BIN, os.path.join(tmp, 'pack.dsk'), '-n', '3000', '-q', '-i',
                        ''.join(t for t, _ in STEPS)],
                       cwd=ROOT, capture_output=True)
    shutil.rmtree(tmp)
    out = r.stdout.decode('latin-1').replace('\r', '').replace('\0', '')
    if '-v' in sys.argv:
        print(out)
    at, bad = 0, 0
    for typed, want in STEPS:
        m = re.compile(want, re.S).search(out, at)
        what = re.sub(r'[|{].*?}|\|', '', typed).strip('~') or typed
        print('%-50s %s' % (what[:50], 'ok' if m else 'NOT as it should'))
        if m:
            at = m.end()
        else:
            bad += 1
    if 'not all typed' in out:
        print('the session did not get to its end')
        bad += 1
    print('%d step(s), %d wrong' % (len(STEPS), bad))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
