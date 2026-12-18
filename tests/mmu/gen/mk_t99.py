#!/usr/bin/env python3
"""mk_t99.py - the expected log of tests/mmu/t99_mbamm.s: the RH780 in
maintenance mode (EK-RH780-TD-001 2.2.6, 3.6.2, 3.6.3, 3.6.6, 4.4,
4.5.2-4.5.4, tables 3-5 to 3-7, 4-3, 4-4) as DEC's RH780 diagnostic EVCAA
exercises it (its tests 2, 4, 7-9, 11-16):

    python3 tests/mmu/gen/mk_t99.py tests/mmu/t99_mbamm.s
"""
import sys
from explog import Log

# DR
IMDPG, IMCPG, IMAPP, SCLK, EBL, OCC, ATTN, MDSEL = (
    1 << 31, 1 << 30, 1 << 29, 1 << 27, 1 << 26, 1 << 25, 1 << 24, 1 << 23)
FAIL, RUN, WCLK, EXC, CTOD = 1 << 20, 1 << 19, 1 << 18, 1 << 17, 1 << 16


def dr(ds=0, rs=0, mdib=0):
    return (ds << 13) | (rs << 8) | mdib


# SR
DTCOMP, DTABT, MXF, MBEXC, MDPE, MAPPE, MCPE, SATTN = (
    0x2000, 0x1000, 0x0100, 0x0080, 0x0040, 0x0020, 0x20000, 0x10000)
DTBUSY, NRCONF, ISTMO = 0x80000000, 0x40000000, 0x0002

L = Log()

# a register read of drive 1, register 6: DS, RS and CTOD (0, a read) on
# the Massbus, in DR<16:8>; INIT clears that latch (TD figure 4-33)
L.put(dr(1, 6), 0)
# maintenance mode: FAIL; a write to drive 1 register 5: CTOD; the read
# returns the adapter's own control lines (TD 4.5.2), CTOD 0, no NED; SCLK
# echoed as WCLK (TD 2.2.6)
L.put(FAIL, FAIL | CTOD | dr(1, 5), 0x5555, FAIL | dr(1, 5), 0,
      SCLK | FAIL | WCLK | dr(1, 5))
# a read command to drive 0: RUN (DR<19>, though the Massbus line is
# blocked, TD table 3-5); OCC, abort: RUN negated, EXC; EBL: DT ABORTED,
# DT COMP, the abort's own EXC seen (MBEXC); EXC gone
L.put(FAIL | RUN | CTOD, OCC | FAIL | EXC | CTOD, DTCOMP | DTABT | MBEXC,
      OCC | FAIL | CTOD)
# a write of 44332211 88776655: after each SCLK the MDIB holds the word
# sent; RUN negated when the Massbus byte counter runs out; DT COMP at
# EBL; VAR eight on
L.put(OCC | FAIL | RUN | CTOD | 0x11, OCC | FAIL | CTOD | 0x77,
      OCC | MDSEL | FAIL | CTOD | 0x88, DTCOMP, 8)
# a read of 4 bytes: the data lines hold the last word sent, 8877
L.put(DTCOMP, 0x88778877)
# 64 bytes, no SCLK: the SBI byte counter counts the bytes into the silo
# (16) and the data output buffer (8): 24 (TD 4.4.4, 4.4.5); the Massbus
# counter none; aborted
L.put((0x10000 - 64) << 16 | (0x10000 - 64 + 24), DTCOMP | DTABT | MBEXC)
# data parity inverted for the third word: MDPE, abort (EXC, RUN
# negated); the silo emptied into memory, the bad word too (TD 4.4.1)
L.put(IMDPG | OCC | FAIL | EXC | CTOD | 0x77,
      DTCOMP | DTABT | MBEXC | MDPE, OCC | FAIL | CTOD | 0x77,
      0x88778877, 0x00008877, 0)
# control parity inverted: a register read, MCPE; a map register written
# with its parity inverted: a write through it, MAPPE, aborted
L.put(MCPE, DTCOMP | DTABT | MBEXC | MAPPE)
# read reverse of two words BBAA from page offset 1FF: the low byte at
# 1FF, the high one at 1FE, ...; VAR down to 1F3 (bytes 7-4 of quadword
# 3F, then quadword 3E)
L.put(DTCOMP, 0x1F3, 0xAABBAABB, 0)
# ATTN simulated: SR<16> while it is; missed transfer: no OCC, no SCLK in
# time (TD table 3-6); a new command: DT GO clears the last transfer's
# status (EVCAA test 16)
L.put(SATTN, 0, DTCOMP | DTABT | MXF, DTBUSY)
# a write from SBI I/O space, which nothing answers: retried (NRCONF), the
# interface sequence timeout, aborted; a new command: NRCONF stays (EVCAA
# test 16); INIT: CR 0
L.put(NRCONF | DTCOMP | DTABT | MBEXC | ISTMO, DTBUSY | NRCONF, 0)
L.put(0)                                    # R9: nothing unexpected

if __name__ == '__main__':
    if len(sys.argv) > 1:
        L.write_into(sys.argv[1])
    else:
        print('\n'.join(L.lines()))
