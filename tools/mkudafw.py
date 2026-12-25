#!/usr/bin/env python3
"""mkudafw.py - builds the memory of the disk controller's processor
(rtl/mister/vax_uda.v): the UDA50's firmware and the terminal's.

    python3 tools/mkudafw.py [-l listing]
    python3 tools/mkudafw.py -s name        prints a symbol, builds nothing

    rtl/mister/udafw.s, vtfw.s -> udafw_lo.hex, udafw_hi.hex
                                (the even and the odd bytes of 32 KB, the
                                second half, its buffers, zeros)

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
SIZE = 32768            # the second half is the buffers'


def main():
    args = sys.argv[1:]
    src = os.path.join(OUT, 'udafw.s')
    with open(src) as f:
        code, a = pasm.assemble(f.read(), 'rtl/mister/udafw.s', path=src)
    if args[:1] == ['-s']:
        print(a.sym[args[1].lower()])
        return
    top = a.sym['stk']
    if top > a.sym['bufa']:
        sys.exit('the firmware reaches the buffers: %o' % top)
    code = code.ljust(SIZE, b'\0')
    for name, part in (('udafw_lo.hex', code[0::2]), ('udafw_hi.hex', code[1::2])):
        with open(os.path.join(OUT, name), 'w', newline='\n') as f:
            f.write(''.join('%02X\n' % b for b in part))
    if args[:1] == ['-l']:
        with open(args[1], 'w') as f:
            f.write(a.listing())
    print('firmware: %d bytes with its variables, %d left' %
          (top, a.sym['bufa'] - top))


if __name__ == '__main__':
    main()
