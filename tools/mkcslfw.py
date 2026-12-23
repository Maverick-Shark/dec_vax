#!/usr/bin/env python3
"""mkcslfw.py - builds the memories of the console module (rtl/mister/
vax_csl.v): the firmware and the marks of the I/O page's cells.

    python3 tools/mkcslfw.py [-l listing]

    rtl/mister/cslfw.s -> cslfw_lo.hex, cslfw_hi.hex
                                (the even and the odd bytes of 16 KB)
    WATCH, below       -> cslmarks.hex (a digit for each
                                word of 174000-177777: <0> the even byte is
                                watched on write, <1> the odd one, <2>, <3>
                                the same on read)

SPDX-License-Identifier: BSD-2-Clause
"""
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pasm                                                     # noqa: E402

ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, 'rtl', 'mister')
SIZE = 16384

# what the firmware wants to know of: first and last byte, on what
WATCH = [
    (0o174012, 0o174012, 'w'),      # CSM's answer taken
    (0o174032, 0o174032, 'w'),      # a packet for CSM
    (0o174040, 0o174042, 'w'),      # TXCS RDY, RXCS DNE, STXCS RDY
    (0o174403, 0o174403, 'w'),      # the SDB's command
    (0o175006, 0o175006, 'w'),      # the time of year clock's command
    (0o175400, 0o175400, 'r'),      # the PCIs: data in, data out, the mode
    (0o175401, 0o175401, 'w'),      # registers (each access takes the next
    (0o175404, 0o175404, 'r'),      # one), the command
    (0o175405, 0o175405, 'w'),
    (0o175406, 0o175406, 'r'),
    (0o175407, 0o175407, 'w'),
    (0o175410, 0o175410, 'r'),
    (0o175411, 0o175411, 'w'),
    (0o175414, 0o175414, 'r'),
    (0o175415, 0o175415, 'w'),
    (0o175416, 0o175416, 'r'),
    (0o175417, 0o175417, 'w'),
    (0o175420, 0o175420, 'r'),
    (0o175421, 0o175421, 'w'),
    (0o175424, 0o175424, 'r'),
    (0o175425, 0o175425, 'w'),
    (0o175426, 0o175426, 'r'),
    (0o175427, 0o175427, 'w'),
    (0o176040, 0o176041, 'w'),      # MCSR0, 1, 3
    (0o176043, 0o176043, 'w'),
    (0o176400, 0o176400, 'w'),      # the Q-bus adapter: QCSR0, QADR
    (0o176406, 0o176407, 'w'),
]


def main():
    args = sys.argv[1:]
    src = os.path.join(OUT, 'cslfw.s')
    with open(src) as f:
        code, a = pasm.assemble(f.read(), 'rtl/mister/cslfw.s')
    if len(code) > a.sym['escr']:
        sys.exit('the firmware reaches its variables: %o' % len(code))
    code = code.ljust(SIZE, b'\0')
    for name, part in (('cslfw_lo.hex', code[0::2]), ('cslfw_hi.hex', code[1::2])):
        with open(os.path.join(OUT, name), 'w', newline='\n') as f:
            f.write(''.join('%02X\n' % b for b in part))
    marks = [0] * 1024
    for lo, hi, how in WATCH:
        for x in range(lo, hi + 1):
            marks[(x - 0o174000) >> 1] |= (1 << (x & 1)) << (2 if how == 'r' else 0)
    with open(os.path.join(OUT, 'cslmarks.hex'), 'w', newline='\n') as f:
        f.write(''.join('%X\n' % m for m in marks))
    if args[:1] == ['-l']:
        with open(args[1], 'w') as f:
            f.write(a.listing())
    print('firmware: %d bytes, %d left before its variables' %
          (len(code.rstrip(b'\0')), a.sym['escr'] - a.sym['fwend']))


if __name__ == '__main__':
    main()
