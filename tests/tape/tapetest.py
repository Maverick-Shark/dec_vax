#!/usr/bin/env python3
"""tapetest.py - random tape commands for the TM78 and its TU78s
(rtl/mister/vax_tm78.v, with vax_mba.v), checked against a model of them
written after DEC's TM78 User's Guide.

Usage (from the project root):

    python3 tests/tape/tapetest.py [options] SEED [COUNT]

    -n N     commands in a program (default 60)
    -v       print every command and what came back
    -k DIR   keep the files of the programs that fail in DIR

Each program (tests/tape/tape.s with a table of commands) writes, reads in
both directions, spaces, erases, writes tape marks and rewinds, on two
transports: a blank tape on one, a tape with random records - some of them
bad - on the other. What the registers of the TM78 and the RH780 say after
every command, what is in memory and, at the end, what is in the tape images
must be what the model says.

Needs the RTL bench (make -C sim cputb; RTLBIN for another one).
"""
import argparse
import os
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import tape as tapes                                            # noqa: E402

RTL = os.environ.get('RTLBIN', os.path.join(ROOT, 'sim', 'obj_cpu', 'Vtb_cpu'))
TABLE, LOG, BUFSZ = 0x10000, 0x30000, 0x20000
TM, GAP, BOT = 'TM', 'GAP', 'BOT'       # objects: these, bytes, (bytes,) bad

# functions with GO (octal) and interrupt codes
NOOP, UNLD, REW, SNS, DSE, WTMP, WTMG = 0o3, 0o5, 0o7, 0o11, 0o13, 0o15, 0o17
SRF, SRR, SFF, SFR, SEF, SER = 0o21, 0o23, 0o25, 0o27, 0o31, 0o33
ERGP, ERGG, CLSP, CLSG, SLEOT, SFLE = 0o35, 0o37, 0o41, 0o43, 0o45, 0o47
WCF, WCR, WRP, WRG, RDF, XSNS, RDR = 0o51, 0o57, 0o61, 0o63, 0o71, 0o73, 0o77
DONE, CTM, CBOT, CEOT, CLEOT, CNOOP, RWDG = 0o1, 0o2, 0o3, 0o4, 0o5, 0o6, 0o7
FPT, NRDY, OFFL, NONX, NCAP = 0o10, 0o11, 0o13, 0o14, 0o15
LONG, SHORT, RETRY, UNREAD = 0o20, 0o21, 0o22, 0o24
EOTERR, BADT, FLTA = 0o26, 0o27, 0o30

NAMES = {v: k for k, v in list(globals().items()) if k in (
    'NOOP UNLD REW SNS DSE WTMP WTMG SRF SRR SFF SFR SEF SER ERGP ERGG CLSP '
    'CLSG SLEOT SFLE WCF WCR WRP WRG RDF XSNS RDR').split()}
ANY = None                              # in the log: not known


def lcg(x):
    return (x * 69069 + 1) & 0xFFFFFFFF


class Transport:
    """A TU78 with its tape: a list of records (bytes; bad ones in a tuple),
    tape marks and erased gaps. objs is None: no tape."""

    def __init__(self, n, objs=None, size=0, ro=False):
        self.n, self.ro, self.size = n, ro, size
        self.sn = 0x2001 + n
        self.objs = list(objs or [])
        self.online = objs is not None
        self.at = 0                     # objects before the head
        self.pe = self.written = self.ltm = False

    @staticmethod
    def length(o):
        if o is TM or o is GAP:
            return 4
        n = len(o[0]) if isinstance(o, tuple) else len(o)
        return 8 + n + (n & 1)

    def pos(self):
        return sum(self.length(o) for o in self.objs[:self.at])

    def eot(self):
        return self.written and (self.size >> 17) - (self.pos() >> 17) <= 2

    def ds(self):
        if not self.online:
            return 0x4080
        return (0xE080 | (0x0800 if self.pe else 0) |
                (0x0400 if self.pos() == 0 else 0) |
                (0x0200 if self.eot() else 0) | (0x0100 if self.ro else 0))

    def rewind(self):
        self.at = 0
        self.written = self.ltm = False

    def cut(self):
        """A write begins here: what followed is gone."""
        del self.objs[self.at:]
        self.written, self.ltm = True, False

    def room(self, o):
        return self.pos() + self.length(o) <= self.size

    def put(self, o):
        self.cut()
        self.objs.append(o)
        self.at += 1

    def step(self, rev):
        """Over the next object, erased gaps left out. None: blank tape."""
        while True:
            if rev:
                if self.at == 0:
                    return BOT
                self.at -= 1
                o = self.objs[self.at]
            else:
                if self.at >= len(self.objs):
                    return None
                o = self.objs[self.at]
                self.at += 1
            if o is not GAP:
                return o


class Transfer:
    """The RH780's side: byte count, virtual address, memory."""

    def __init__(self, mem, var, n, rev):
        self.mem, self.v0, self.n0, self.rev = mem, var, n, rev
        self.left = n                   # bytes the adapter still wants
        self.moved = self.words = 0
        self.wck = 0

    def give(self, data, fmt, check):
        """data: the characters in the order they come off the tape."""
        for k in range(0, len(data), 2):
            w = bytes(data[k:k + 2])
            w += b'\0' * (2 - len(w))
            if fmt == 1:
                w = w[::-1]
            if self.left <= 0:
                return
            for j in range(min(self.left, 2)):
                v = self.v0 + (-self.moved if self.rev else self.moved)
                if not check:
                    self.mem[v] = w[j]
                elif self.mem[v] != w[j]:
                    self.wck |= 0x400 if j else 0x200
                self.moved += 1
            self.left -= 2
            self.words += 1
            if self.wck:
                return

    def take(self, n, fmt):
        out = bytearray()
        for _ in range(0, n, 2):
            w = bytearray(2)
            for j in range(min(max(self.left, 0), 2)):
                w[j] = self.mem[self.v0 + self.moved]
                self.moved += 1
            if self.left > 0:
                self.left -= 2
                self.words += 1
            out += w[::-1] if fmt == 1 else w
        return bytes(out[:n])

    def var(self):
        """VAR counts quadwords for memory, bytes within them."""
        n = self.moved
        if n == 0:
            return self.v0
        if self.rev:
            q = ((7 - (self.v0 & 7)) + n + 7) >> 3
            return (((self.v0 >> 3) - q) << 3 | ((self.v0 - n) & 7)) & 0x1FFFF
        q = ((self.v0 & 7) + n + 7) >> 3
        return (((self.v0 >> 3) + q) << 3 | ((self.v0 + n) & 7)) & 0x1FFFF

    def bcr(self):
        return (2 * self.words - self.n0 & 0xFFFF) << 16 | (self.moved - self.n0 & 0xFFFF)


class Machine:
    """The TM78 with its registers, the RH780, the buffer."""

    def __init__(self, units):
        self.u = units
        self.bc = self.ca = 0
        self.last = (0, 0, 0, 0)
        self.mem = bytearray(BUFSZ)

    # ------------------------------------------------ non-data commands
    def nd(self, word, unit):
        """The log: REWINDING interrupts, NER, NCS, DS, SN."""
        fn, n = word & 0x3F, word >> 8 & 0xFF or 1
        t = self.u[unit] if unit < 2 else None
        rew, code, fail, left = self.nd1(fn, n, t)
        return [rew, fail << 10 | unit << 8 | code, left << 8 | fn & 0x3E,
                t.ds() if t else 0, t.sn if t else 0]

    def nd1(self, fn, n, t):
        if fn == NOOP:
            return 0, CNOOP, 0, 0
        if fn == SNS:
            return 0, DONE, 0, 0
        if fn < NOOP or fn > SFLE:
            return 0, FLTA, 1, n
        if t is None:
            return 0, NONX, 0, n
        if not t.online:
            return 0, OFFL, 0, n
        if fn == UNLD:
            t.rewind()
            t.online = False
            return 0, DONE, 0, 0
        if fn == REW:
            rew = 1 if t.pos() else 0
            t.rewind()
            return rew, DONE, 0, 0
        if fn in (WTMP, WTMG, ERGP, ERGG, CLSP, CLSG):
            if t.ro:
                return 0, FPT, 0, n
            if t.pos() == 0:
                t.pe = fn in (WTMP, ERGP, CLSP)
            t.cut()
            if fn in (WTMP, WTMG):
                t.ltm = True
                while n:
                    if not t.room(TM):
                        return 0, BADT, 0o10, n
                    t.put(TM)
                    t.ltm = True
                    n -= 1
            elif fn in (CLSP, CLSG):
                if not t.room(TM):
                    return 0, BADT, 0o10, n
                t.put(TM)
                if not t.room(TM):
                    return 0, BADT, 0o10, n
                t.objs.append(TM)       # the tape stays before this one
            return 0, CEOT if t.eot() else DONE, 0, 0
        rev = fn in (SRR, SFR, SER)
        first = True
        while True:
            start = t.at
            o = t.step(rev)
            if o is BOT:
                t.rewind()
                return 0, CBOT, 1 if first else 2, n
            if o is None:
                t.at = start
                t.ltm = False
                return (0, BADT, 0o10, n) if t.pos() else (0, NCAP, 1, n)
            first = False
            was, t.ltm = t.ltm, o is TM and not rev
            if o is TM:
                if fn in (SRF, SRR):
                    return 0, CTM, 0, n
                if fn == SLEOT:
                    if not was:
                        continue
                    t.at, t.ltm = start, False
                    return 0, DONE, 0, 0
                if fn == SFLE and was:
                    return 0, CLEOT, 0, n
            elif fn not in (SRF, SRR, SEF, SER):
                continue
            n -= 1
            if n == 0:
                return 0, DONE, 0, 0

    # --------------------------------------------------- data transfers
    def dt(self, fn, ca, bc, n, var):
        """The log: SR, ER, BC, CA, VAR, BCR."""
        self.ca, self.bc = ca, bc
        t = self.u[ca & 3] if ca & 3 < 2 else None
        x = Transfer(self.mem, var, n, fn in (WCR, RDR))
        code, fail = self.dt1(fn, t, ca >> 12 & 7, x)
        if code not in (DONE, RETRY):
            self.last = fn, code, fail, ca >> 8
        sr = 0x2000 if code == DONE and x.left <= 0 else 0x3080 | x.wck
        # with a part of the bytes not taken the adapter has read ahead
        ahead = fn >> 3 in (5, 6) and x.left > 0 or x.wck
        return [sr, fail << 10 | 0x100 | code, self.bc, self.ca,
                ANY if ahead else x.var(), ANY if ahead else x.bcr()]

    def dt1(self, fn, t, fmt, x):
        if fn not in (WCF, WCR, WRP, WRG, RDF, XSNS, RDR):
            return FLTA, 1
        if fn == XSNS:
            d = bytearray(60)
            f, c, e, a = self.last
            d[0:3] = f | 1, c, e
            wr, rv = f in (WRP, WRG), f in (WCR, RDR)
            pe = t is not None and t.online and t.pe
            d[31], d[32], d[47] = 0x40, 0x03, 0x24
            d[56], d[57] = wr << 5 | rv << 4, 0x10 | (0 if wr else 2 + pe)
            d[58] = a
            if t:
                s = t.ds() >> 8
                d[29], d[48] = 0x10, s
                d[50], d[51], d[52] = 0x16 | pe << 6, t.sn >> 8, t.sn & 0xFF
                d[53] = 0x40 | (s & 2) << 3
                d[56] |= 0x04 | t.ltm << 6
            x.give(d, 0, False)
            return DONE, 0
        if fmt > 1:
            return FLTA, 3
        if t is None:
            return NONX, 0
        if not t.online:
            return OFFL, 0
        size = self.bc or 0x10000
        if fn in (WRP, WRG):
            if t.ro:
                return FPT, 0
            if t.pos() == 0:
                t.pe = fn == WRP
            while True:
                rec = x.take(size, fmt)
                if not t.room(rec):
                    # as much as there was room for has been asked for
                    x.left = max(x.left, 1)
                    t.cut()
                    return EOTERR, 0o10
                t.put(rec)
                if self.count() or t.eot() or x.left <= 0:
                    return (CEOT if t.eot() else DONE), 0
        rev = fn in (WCR, RDR)
        first = True
        while True:
            start = t.at
            o = t.step(rev)
            if o is BOT:
                t.rewind()
                return CBOT, 1 if first else 2
            if o is None:
                t.at = start
                t.ltm = False
                return (BADT, 0o10) if t.pos() else (NCAP, 1)
            first = False
            t.ltm = o is TM and not rev
            if o is TM:
                return CTM, 0
            bad = isinstance(o, tuple)
            rec = o[0] if bad else o
            x.give(rec[-size:][::-1] if rev else rec[:size], fmt, fn in (WCF, WCR))
            if x.wck:
                # the adapter stops it: the tape before the record again
                t.at = start
                return RETRY, 0
            if bad or len(rec) != size:
                self.bc = len(rec) & 0xFFFF
                return (UNREAD, 0o10) if bad else (LONG if len(rec) > size else SHORT, 0)
            if self.count() or t.eot() or x.left <= 0:
                return (CEOT if t.eot() else DONE), 0

    def count(self):
        """A record done: was it the last one wanted?"""
        n = self.ca >> 2 & 0x3F
        if n:
            self.ca -= 4
        return n == 1


class Program:
    """A table of commands and what the log must have after them."""

    def __init__(self, seed, ncmd):
        self.r = r = random.Random(seed)
        self.table, self.log, self.text = [], [], []
        self.clocks = 1000000
        small = r.random() < 0.25       # an image that will be too short
        sizes = [r.randrange(4, 80) * 512 if small else
                 r.choice([400, 600, 1000]) * 1024, None]
        objs = []
        for _ in range(r.randrange(0, 40)):
            k = r.random()
            if k < 0.25:
                objs.append(TM)
            elif k < 0.32:
                objs.append(GAP)
            else:
                rec = r.randbytes(self.reclen())
                objs.append((rec,) if k > 0.95 else rec)
        used = sum(Transport.length(o) for o in objs)
        sizes[1] = max(used + r.choice([0, 0, 4, 500, 40000, 500000]), 100)
        self.units = [Transport(0, [], sizes[0]),
                      Transport(1, objs, sizes[1], r.random() < 0.3)]
        if r.random() < 0.3:
            self.units.reverse()
            for k, t in enumerate(self.units):
                t.n, t.sn = k, 0x2001 + k
        self.start = [(list(t.objs), t.size, t.ro) for t in self.units]
        self.m = Machine(self.units)
        self.fill(0, BUFSZ // 4, r.getrandbits(32))
        while len(self.text) < ncmd:
            r.choices([self.nondata, self.transfer, self.beside, self.other],
                      [45, 50, 4, 3])[0]()
        self.table += [0] * 8

    def reclen(self):
        r = self.r
        return r.choices([r.randrange(1, 9), r.randrange(1, 300),
                          r.choice([80, 512, 1024, 2048]),
                          r.randrange(300, 5000)], [15, 45, 30, 10])[0]

    def op(self, *w, log=(), text=None):
        self.table += list(w) + [0] * (8 - len(w))
        self.log += [(len(self.text), x) for x in log]
        if text:
            self.text.append(text)

    # ------------------------------------------------------- the buffer
    def fill(self, off, n, x):
        self.op(3, off, n, x)
        for k in range(n):
            struct.pack_into('<I', self.m.mem, off + 4 * k, x)
            x = lcg(x)
        self.clocks += 60 * n

    def check(self, lo, hi):
        """A checksum of memory from lo to hi and some more around it."""
        lo, hi = max(lo - 16, 0) & ~3, min(hi + 19, BUFSZ) & ~3
        x = 0
        for (w,) in struct.iter_unpack('<I', self.m.mem[lo:hi]):
            x = (x << 1 | x >> 31) & 0xFFFFFFFF ^ w
        self.op(5, lo, hi - lo >> 2, log=[x])
        self.clocks += 60 * (hi - lo >> 2)

    # ------------------------------------------------------ the commands
    def ahead(self, t, rev):
        """What comes next on a tape, for a sensible command."""
        at, ltm = t.at, t.ltm
        o = t.step(rev)
        t.at, t.ltm = at, ltm
        if isinstance(o, tuple):
            o = o[0]
        return len(o) if isinstance(o, bytes) else 0

    def unit(self):
        return self.r.choices([0, 1, 2, 3], [48, 48, 2, 2])[0]

    def nondata(self):
        r = self.r
        u = self.unit()
        fn = r.choices(
            [REW, SRF, SRR, SFF, SFR, SEF, SER, SLEOT, SFLE, WTMP, WTMG,
             ERGP, ERGG, CLSP, CLSG, NOOP, SNS, UNLD, r.randrange(0o51, 0o100, 2)],
            [10, 14, 14, 8, 8, 8, 8, 3, 6, 2, 8, 1, 2, 1, 4, 2, 2, 0.5, 1])[0]
        n = r.choices([1, 0, r.randrange(2, 5), r.randrange(256)], [60, 10, 25, 5])[0]
        if fn in (ERGP, ERGG, WTMP, WTMG) and n > 4:
            n &= 3
        t = self.units[u] if u < 2 else None
        was = t.pos() if t else 0
        log = self.m.nd(n << 8 | fn, u)
        self.clocks += 60000 + (n + 1) * 90000 + (abs((t.pos() if t else 0) - was) + 4000) * 40
        self.op(1, n << 8 | fn, u, log=log,
                text='%s x%d unit %d' % (NAMES.get(fn, '%o' % fn), n, u))

    def transfer(self):
        r, m = self.r, self.m
        u = self.unit()
        t = self.units[u] if u < 2 else None
        fn = r.choices([RDF, RDR, WCF, WCR, WRP, WRG, XSNS, r.choice([0o53, 0o65, 0o75])],
                       [35, 15, 8, 4, 5, 28, 3, 1])[0]
        if t and t.pos() == 0 and fn in (RDR, WCR) and r.random() < 0.8:
            fn = RDF
        rev = fn in (RDR, WCR)
        bc = self.reclen()
        nrec = r.choices([1, 0, r.randrange(2, 6)], [70, 8, 22])[0]
        if t and fn in (RDF, RDR, WCF, WCR) and r.random() < 0.7:
            bc = self.ahead(t, rev) or bc
        if fn == XSNS:
            bc, nrec, total = r.choice([60, 0, 100]), 1, 60
        else:
            total = bc * (nrec or r.randrange(1, 5))
        if total > 60000:
            total, nrec = bc, 1
        if r.random() < 0.1:            # the adapter's count is another one
            total = max(1, total + r.choice([-3, -2, -1, 1, 2, 5, 100]))
        fmt = r.choices([0, 1, r.randrange(2, 8)], [85, 13, 2])[0]
        ca = r.choice([0, 0, 0x8000]) | fmt << 12 | nrec << 2 | u
        lo = r.randrange(0, BUFSZ - total - 8)
        if r.random() < 0.4:
            lo &= ~511
        var = lo + total - 1 if rev else lo
        if fn in (WCF, WCR) and t and t.online and r.random() < 0.8:
            # what the tape has, so that the comparison finds it, and back
            # over it; or almost what it has
            at = t.at
            self.op(2, RDR if rev else RDF, ca, bc, -total & 0xFFFFFFFF, var,
                    log=m.dt(RDR if rev else RDF, ca, bc, total, var))
            for o in t.objs[min(at, t.at):max(at, t.at)]:
                if o is not GAP:
                    back = 0x100 | (SEF if rev else SER)
                    self.op(1, back, u, log=m.nd(back, u))
            if r.random() < 0.2 and total > 4:
                self.fill(lo + r.randrange(total) & ~3, 1, r.getrandbits(32))
            self.clocks += 200000 + total * (420 if t.pe else 130) * 3
        elif fn in (WRP, WRG, WCF, WCR) and r.random() < 0.5:
            self.fill(lo & ~3, (total + 7) >> 2, r.getrandbits(32))
        was = t.pos() if t else 0
        log = m.dt(fn, ca, bc, total, var)
        moved = abs((t.pos() if t else 0) - was) + total + bc + 6000
        self.clocks += 100000 + moved * (420 if t and t.pe else 130) + nrec * 40000
        self.op(2, fn, ca, bc, -total & 0xFFFFFFFF, var, log=log,
                text='%s unit %d records %d of %d, adapter %d, VAR %05X, CA %04X' % (
                    NAMES.get(fn, '%o' % fn), u, nrec, bc, total, var, ca))
        self.check(lo, lo + total)

    def beside(self):
        """A rewind while the other transport works."""
        r, m = self.r, self.m
        a = r.randrange(2)
        t = self.units[a]
        if not t.online or t.pos() < 3000:
            return
        self.op(8, 0x100 | REW, a, text='REW unit %d, not waited for' % a)
        # a transfer on it meanwhile is an error (30, failure 02)
        self.op(2, RDF, 4 | a, 100, -100 & 0xFFFFFFFF, 0,
                log=[0x3080, 0x918, 100, 4 | a, 0, 0xFF9CFF9C])
        m.last = RDF, FLTA, 2, 0
        t.rewind()
        self.op(9, log=[1, a << 8 | RWDG])
        b = self.units[1 - a]
        bc = self.ahead(b, False) or 200
        self.op(2, RDF, 4 | 1 - a, bc, -bc & 0xFFFFFFFF, 0,
                log=m.dt(RDF, 4 | 1 - a, bc, bc, 0))
        self.op(9, log=[1, a << 8 | DONE])
        self.check(0, bc)
        self.clocks += 400000 + 300 * bc + 200 * len(t.objs) * 4000

    def other(self):
        r = self.r
        k = r.randrange(3)
        if k < 2:
            self.op(6, k, log=[0x8000], text='INIT' if k else 'TM CLR')
        else:
            self.op(7, 4, log=[0, ANY], text='nothing')
        self.clocks += 200000


def image(path, objs, size):
    with open(path, 'wb') as f:
        for o in objs:
            if o is TM:
                f.write(struct.pack('<I', 0))
            elif o is GAP:
                f.write(struct.pack('<I', tapes.GAP))
            elif isinstance(o, tuple):
                n = struct.pack('<I', len(o[0]) | 0x80000000)
                f.write(n + o[0] + b'\0' * (len(o[0]) & 1) + n)
            else:
                f.write(tapes.record(o))
        if f.tell() + 4 <= size:
            f.write(struct.pack('<I', tapes.EOM))
        f.truncate(size)


def run(seed, ncmd, tmp, verbose):
    p = Program(seed, ncmd)
    binf = os.path.join(tmp, 'tape.bin')
    if not os.path.exists(binf):
        out = subprocess.run([sys.executable, os.path.join(ROOT, 'tools', 'vasm.py'),
                              os.path.join(ROOT, 'tests', 'tape', 'tape.s'), '-o', binf],
                             capture_output=True, text=True)
        if out.returncode:
            raise SystemExit(out.stdout + out.stderr)
    code = open(binf, 'rb').read()
    prog = os.path.join(tmp, 'p%d.bin' % seed)
    with open(prog, 'wb') as f:
        f.write(code.ljust(TABLE - 0x1000, b'\0'))
        f.write(struct.pack('<%dI' % len(p.table), *p.table))
    env = dict(os.environ)
    for k in ('DISK0', 'DISK1', 'DISK2'):
        env.pop(k, None)
    env.setdefault('SDLAT', '300')
    names = []
    for k, (objs, size, ro) in enumerate(p.start):
        names.append(os.path.join(tmp, 'p%d.tape%d' % (seed, k)))
        image(names[k], objs, size)
        env['TAPE%d' % k] = names[k] + (':ro' if ro else '')
    args = [RTL, prog, '1000', '1000', str(p.clocks), '%X:%X' % (LOG, len(p.log) + 1)]
    args += os.environ.get('RTLARGS', '').split()
    out = subprocess.run(args, capture_output=True, text=True, cwd=ROOT, env=env,
                         timeout=3600).stdout
    got = {}
    stop, clocks = 'no HALT', 0
    for line in out.splitlines():
        f = line.split()
        if f and f[0] == 'M':
            got[int(f[1], 16)] = int(f[2], 16)
        elif f and f[0] == 'HALT':
            stop = line
        elif f and f[0] == 'CLOCKS':
            clocks = int(f[1])
    bad = []
    if verbose:
        for k, t in enumerate(p.text):
            print('%3d %-70s %s' % (k, t, ' '.join(
                '%X' % got.get(LOG + 4 * j, 0) for j, (c, _) in enumerate(p.log) if c == k)))
    for j, (k, want) in enumerate(p.log + [(len(p.text), 0xC0DE)]):
        v = got.get(LOG + 4 * j)
        if want is not ANY and v != want:
            first = [i for i, (c, _) in enumerate(p.log) if c == k]
            bad.append('command %d (%s), value %d: %s, not %08X' % (
                k, p.text[k] if k < len(p.text) else 'the end', j - (first[0] if first else j),
                '%08X' % v if v is not None else '--', want))
            break
    if not bad:
        for k, t in enumerate(p.units):
            data = open(names[k], 'rb').read()[:p.start[k][1]]
            have = list(tapes.objects(data))
            want = [None if o is TM else o[0] if isinstance(o, tuple) else o
                    for o in t.objs if o is not GAP]
            if have != want:
                n = next((i for i, (a, b) in enumerate(zip(have, want)) if a != b),
                         min(len(have), len(want)))
                bad.append('the image of unit %d is not what it should be: %d records and '
                           'marks, not %d; the first different one is %d' % (
                               k, len(have), len(want), n))
    return bad, stop, clocks


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('seed', type=int)
    ap.add_argument('count', type=int, nargs='?', default=1)
    ap.add_argument('-n', type=int, default=60, help='commands in a program')
    ap.add_argument('-v', action='store_true')
    ap.add_argument('-k', metavar='DIR', help='keep what fails')
    a = ap.parse_args()
    fails = total = 0
    tmp = tempfile.mkdtemp()
    try:
        for seed in range(a.seed, a.seed + a.count):
            bad, stop, clocks = run(seed, a.n, tmp, a.v)
            total += clocks
            if bad or a.v:
                print('seed %d: %s (%s)' % (seed, '; '.join(bad) or 'ok', stop))
                sys.stdout.flush()
            if bad:
                fails += 1
                if a.k:
                    os.makedirs(a.k, exist_ok=True)
                    for f in os.listdir(tmp):
                        if f.startswith('p%d.' % seed):
                            shutil.copy(os.path.join(tmp, f), a.k)
            for f in os.listdir(tmp):
                if f.startswith('p%d.' % seed):
                    os.unlink(os.path.join(tmp, f))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print('%d programs, %d failed, %.1f million clocks' % (a.count, fails, total / 1e6))
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
