#!/usr/bin/env python3
"""fuzz.py - random VAX programs, run on the RTL and on a VAX 8600 reference
simulator, compared.

    python3 tests/fuzz/fuzz.py [options] [first [count]]

        first, count    seeds (default 1, 100)
        -j n            programs at a time (default: the processors)
        -k kind[,kind]  only programs made of these: alu string call branch
                        loop stack mem queue sys bits float dec cmode prot
        -m mode         kernel, user, ktrace, utrace (default: by the seed)
        -t us           the interval timer's period, 0 none (default: by the
                        seed)
        -n items        the program's length (default 150)
        -d n            the disk's transfers beside the programs, on the RTL:
                        0 none, 1 read, 2 written too (default: by the seed)
        -w dir          keep the sources of the programs that fail there
        -s              write the program of seed "first" to stdout, no run
        -x              run seed "first" and show the instructions that led
                        to the first difference in the log, or the RTL's
                        writes to the first longword that differs in memory
        -f file         -x with a program kept by -w (the seeds make other
                        programs when this file changes)

Each program is some hundreds of instructions with random operands in every
addressing mode, in the order a compiler would never think of: arithmetic,
bit fields, character strings, branches, loops, subroutines, CALLS and CALLG
of procedures with random entry masks and unaligned stacks, PUSHR and POPR,
CASE, queues, floating point of the four formats, packed decimal, PROBER; in
user mode CHMx, in kernel mode a few processor registers, software interrupts
and SVPCTX with LDPCTX. It writes condition codes and registers into a log as
it goes. fuzz.inc is what is around it: a timer interrupt that takes the program's
pages away at random, and the fault handler that gives them back.

Both machines must end with the same registers, PSL, data, stacks and log.
A failure prints the first differences; the log's (LOG+n) are in the order of
the program, so the first one is near the instruction that went wrong.

The RTL bench is sim/obj_cpu/Vtb_cpu (make -C sim cputb; RTLBIN, RTLARGS and
REFSIM as in tests/mmu/run.py). What is UNPREDICTABLE in the VAX Architecture
Reference Manual is left out: a register written twice by an instruction, a
bit field position out of a register, and so on.
"""
import os
import random
import re
import subprocess
import sys
import tempfile
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
sys.path.insert(0, os.path.join(ROOT, 'tests', 'mmu'))
import run as mmurun                                         # noqa: E402
import vasm                                                  # noqa: E402

DATA, CONST = 0x18000, 0x1A000
S0 = 0x80000000
SIZES = {'b': 1, 'w': 2, 'l': 4, 'q': 8, 'o': 16, 'f': 4, 'd': 8, 'g': 8,
         'h': 16}
KINDS = ('alu', 'string', 'call', 'branch', 'loop', 'stack', 'mem', 'queue',
         'sys', 'bits', 'float', 'dec', 'cmode', 'prot')

# name, operands: r w m a and the data type; the arithmetic of any program
ALU = []
for _t in 'bwl':
    _T = _t.upper()
    for _n in ('add', 'sub', 'mul', 'div', 'bis', 'bic', 'xor'):
        ALU.append((_n + _t + '2', 'r' + _t, 'm' + _t))
        ALU.append((_n + _t + '3', 'r' + _t, 'r' + _t, 'w' + _t))
    for _n in ('mneg', 'mov', 'mcom'):
        ALU.append((_n + _t, 'r' + _t, 'w' + _t))
    ALU.append(('mov' + _t, 'r' + _t, 'w' + _t))
    ALU.append(('cmp' + _t, 'r' + _t, 'r' + _t))
    ALU.append(('bit' + _t, 'r' + _t, 'r' + _t))
    ALU.append(('clr' + _t, 'w' + _t))
    ALU.append(('tst' + _t, 'r' + _t))
    ALU.append(('inc' + _t, 'm' + _t))
    ALU.append(('dec' + _t, 'm' + _t))
ALU += [('cvtbl', 'rb', 'wl'), ('cvtbw', 'rb', 'ww'), ('movzbl', 'rb', 'wl'),
        ('movzbw', 'rb', 'ww'), ('cvtwl', 'rw', 'wl'), ('cvtwb', 'rw', 'wb'),
        ('movzwl', 'rw', 'wl'), ('cvtlb', 'rl', 'wb'), ('cvtlw', 'rl', 'ww'),
        ('rotl', 'rb', 'rl', 'wl'), ('ashl', 'rb', 'rl', 'wl'),
        ('ashq', 'rb', 'rq', 'wq'), ('emul', 'rl', 'rl', 'rl', 'wq'),
        ('adwc', 'rl', 'ml'), ('sbwc', 'rl', 'ml'), ('clrq', 'wq'),
        ('movq', 'rq', 'wq'), ('movab', 'ab', 'wl'), ('movaw', 'aw', 'wl'),
        ('moval', 'al', 'wl'), ('movaq', 'aq', 'wl'), ('movpsl', 'wl'),
        ('clro', 'wo'), ('movo', 'ro', 'wo'), ('movao', 'ao', 'wl'),
        ('movl', 'rl', 'wl'), ('movl', 'rl', 'wl'), ('movl', 'rl', 'wl')]
CC = ('bneq', 'beql', 'bgtr', 'bleq', 'bgeq', 'blss', 'bgtru', 'blequ', 'bvc',
      'bvs', 'bgequ', 'blssu')


class Prog:
    """One random program: self.text() is its source."""

    def __init__(self, seed, kinds=None, mode=None, timer=None, items=150,
                 dma=None):
        self.r = random.Random(seed)
        r = self.r
        self.seed = seed
        self.kinds = kinds or KINDS
        self.mode = mode or r.choice(('kernel', 'kernel', 'user', 'user',
                                      'ktrace', 'utrace'))
        self.user = self.mode[0] == 'u'
        self.timer = timer if timer is not None else \
            r.choice((0, 40, 60, 100, 200, 500))
        self.items = items
        self.lab = 0
        self.out = []           # (text, bytes) in order
        self.nlog = 0           # log entries so far (an upper bound)
        self.mult = 1           # how often what is written now is executed
        self.drift = {'r6': 999, 'r7': 999}
        self.inproc = None      # arguments of the procedure being written
        self.leaf = False
        self.nsub = r.randint(3, 7)
        self.nproc = r.randint(3, 8)
        self.proclog = {}
        self.x_ok = False       # r9 holds an index
        self.ptab = None        # there is PDP-11 code
        # the disk at the same time, on the RTL: 1 read, 2 written too
        self.dma = random.Random(~seed).choice((0, 0, 1, 2)) if dma is None \
            else dma
        # packed decimal constants: the digits, the sign
        self.decs = []
        for i in range(24):
            n = r.choice((r.randint(0, 31), r.randint(1, 9), r.randint(28, 31)))
            d = ''.join(r.choice('0123456789') for _ in range(n))
            if r.random() < 0.25:
                z = r.randint(0, n)     # leading zeros
                d = '0' * z + d[z:]
            self.decs.append((d, r.choice('CCCDDDAEFB')))

    # ------------------------------------------------------------- output
    def label(self):
        self.lab += 1
        return 'L%d' % self.lab

    def ins(self, text, size):
        self.out.append(('\t' + text, size))

    def put(self, name):
        self.out.append((name + ':', 0))

    def size(self, since):
        return sum(s for _, s in self.out[since:])

    # ----------------------------------------------------------- operands
    def addr(self, n=0, lo=0, hi=0x2000):
        """An address of n bytes of the program's data, in S0 or P0."""
        a = DATA + self.r.randint(lo, hi - n)
        return a + (S0 if self.r.random() < 0.6 else 0)

    def num(self, size=4):
        """A value: small ones, powers of two and their neighbours, any."""
        r = self.r
        k = r.random()
        bits = 8 * size
        if k < 0.4:
            v = r.randint(-20, 70)
        elif k < 0.7:
            v = (1 << r.randint(0, bits - 1)) + r.randint(-1, 1)
            if r.random() < 0.5:
                v = -v
        else:
            v = r.getrandbits(bits)
        return v & ((1 << bits) - 1)

    def point(self, reg):
        """The pointer reg somewhere in the middle of the data."""
        self.ins('movl\t#^x%X, %s' % (self.addr(8, 0x400, 0x1C00), reg), 7)
        self.drift[reg] = 0

    def mem(self, dtype, used):
        """A memory operand of any mode; used: the registers the other
        operands of the instruction have (their updates would tangle)."""
        r = self.r
        n = SIZES[dtype]
        k = r.random()
        regs = [x for x in ('r6', 'r7') if x not in used]
        if k < 0.62 and regs:
            reg = r.choice(regs)
            used.add(reg)
            if self.drift[reg] > 150:
                self.point(reg)
            m = r.random()
            if m < 0.3:
                self.drift[reg] += n * self.mult
                t, s = '(%s)+' % reg, 1
            elif m < 0.5:
                self.drift[reg] += n * self.mult
                t, s = '-(%s)' % reg, 1
            elif m < 0.6:
                t, s = '(%s)' % reg, 1
            elif m < 0.85:
                t, s = 'B^%d(%s)' % (r.randint(-128, 127), reg), 2
            elif m < 0.95:
                t, s = 'W^%d(%s)' % (r.randint(-400, 400), reg), 3
            else:
                t, s = 'L^%d(%s)' % (r.randint(-400, 400), reg), 5
        elif k < 0.75 and 'r8' not in used:
            # deferred: the pointers at PT
            used.add('r8')
            i = r.randint(0, 20)
            m = r.random()
            if m < 0.35:
                t, s = '@S0+PT+%d' % (4 * i), 5
            else:
                self.ins('movab\t@#S0+PT+%d, r8' % (4 * i), 7)
                if m < 0.7:
                    t, s = '@(r8)+', 1
                else:
                    t, s = '@B^%d(r8)' % (4 * r.randint(0, 10)), 2
        elif k < 0.8 and self.inproc and n <= 4 and 'ap' not in used:
            # an argument (no index: the frames are near)
            return 'B^%d(ap)' % (4 * r.randint(1, self.inproc)), 2
        elif k < 0.9:
            t, s = '@#^x%X' % self.addr(64, 128), 5
        else:
            t, s = 'S0+^x%X' % (DATA + r.randint(128, 0x2000 - 80)), 5
        if r.random() < 0.12:
            if not self.x_ok:
                self.ins('movl\t#%d, r9' % r.randint(0, 7), 3)
                self.x_ok = True
            t, s = t + '[r9]', s + 1
        return t, s

    def reg(self, dtype):
        """A data register (of a pair, of four: the first)."""
        return 'r%d' % self.r.randint(0, 6 - max(1, SIZES[dtype] // 4))

    def opnd(self, spec, used):
        r = self.r
        acc, dtype = spec
        k = r.random()
        n = SIZES[dtype]
        if acc == 'a':
            return self.mem(dtype, used)
        if acc in 'wm':
            if k < 0.5:
                # (two results in one register are UNPREDICTABLE)
                while True:
                    t = self.reg(dtype)
                    i = int(t[1:])
                    rs = {'w%d' % (i + j) for j in range(max(1, n // 4))}
                    if not rs & used:
                        used |= rs
                        return t, 1
            return self.mem(dtype, used)
        if k < 0.25:
            return '#%d' % r.randint(0, 63), 1
        if k < 0.35 and n < 16:
            return 'I^#^x%X' % self.num(n), 1 + n
        if k < 0.65:
            return self.reg(dtype), 1
        return self.mem(dtype, used)

    def instr(self, op, *specs):
        used = set()
        ops = [self.opnd(s, used) for s in specs]
        self.ins('%s\t%s' % (op, ', '.join(t for t, _ in ops)),
                 2 + sum(s for _, s in ops))

    # -------------------------------------------------------------- pieces
    def log(self, *regs):
        for x in regs:
            self.ins('movl\t%s, (r11)+' % x, 3)
        self.nlog += self.mult * len(regs)

    def psl(self, p=0.3):
        if self.r.random() < p:
            self.ins('movpsl\t(r11)+', 2)
            self.nlog += self.mult

    def simple(self):
        """One instruction, any that only computes."""
        r = self.r
        k = r.random()
        if k < 0.75 or 'bits' not in self.kinds and k < 0.9:
            self.instr(*r.choice(ALU))
        elif k < 0.9:
            self.bits()
        else:
            self.odd()

    def odd(self):
        r = self.r
        k = r.randint(0, 9)
        if k == 0:
            # EDIV: two different results
            self.instr('ediv', 'rl', 'rq', 'wl', 'wl')
        elif k == 1:
            self.ins('adawi\t#%d, @#^x%X' % (r.randint(0, 63),
                                             self.addr(8, 0x100, 0x1F00) & ~1), 7)
        elif k == 2:
            self.instr('index', 'rl', 'rl', 'rl', 'rl', 'rl', 'wl')
        elif k == 3:
            self.ins('bispsw\t#%d' % r.randint(0, 15), 2)
        elif k == 4:
            self.ins('bicpsw\t#%d' % r.randint(0, 15), 2)
        elif k == 5:
            self.instr('prober', 'rb', 'rw', 'ab') if False else \
                self.ins('nop', 1)
        elif k == 6:
            # a push and a pop, through the stack
            a, s = self.mem(r.choice('bwlq'), set())
            t = {'b': 'pushab', 'w': 'pushaw', 'l': 'pushal', 'q': 'pushaq'}
            self.ins('%s\t%s' % (r.choice(list(t.values())), a), 1 + s)
            self.ins('movl\t(sp)+, r%d' % r.randint(0, 5), 3)
        elif k == 7:
            self.instr('pushl', 'rl')
            self.instr('addl2', 'rl', 'ml') if r.random() < 0.5 else None
            self.ins('%s\t(sp)+, r%d' % (r.choice(('movl', 'addl2', 'mcoml',
                                                   'cmpl')), r.randint(0, 5)), 3)
        elif k == 8:
            self.ins('decl\tr%d' % r.randint(0, 5), 2)
        else:
            self.ins('nop', 1)

    def bits(self):
        """Bit fields; the position within a register, or up to a few
        longwords from the base in memory."""
        r = self.r
        size = r.choice((0, 1, r.randint(1, 32), r.randint(1, 32), 32))
        if r.random() < 0.4:
            pos = r.randint(0, 31)
            n = r.randint(0, 4)
            base, bs = 'r%d' % n, 1
            busy = {'w%d' % n, 'w%d' % (n + 1)}
        else:
            pos = r.choice((r.randint(0, 40), r.randint(-200, 200)))
            busy = {'ap'}
            base, bs = self.mem('b', busy)
        ps = 1 if 0 <= pos <= 63 else 5
        p = '#%d' % pos
        op = r.choice(('extv', 'extzv', 'insv', 'ffs', 'ffc', 'cmpv', 'cmpzv'))
        head = '%s, #%d, %s' % (p, size, base)
        if op == 'insv':
            t, s = self.opnd('rl', busy)
            self.ins('insv\t%s, %s' % (t, head), 1 + s + ps + 1 + bs)
        else:
            t, s = self.opnd('wl' if op[0] in 'ef' else 'rl', busy)
            self.ins('%s\t%s, %s' % (op, head, t), 1 + s + ps + 1 + bs)

    def body(self, n):
        for _ in range(n):
            self.simple()
            self.psl(0.15)

    def branch(self):
        """A branch over a few instructions, of any kind."""
        r = self.r
        k = r.random()
        used = set()
        end = self.label()
        at = len(self.out)
        if k < 0.6:
            if r.random() < 0.5:
                self.instr(r.choice(('cmpl', 'cmpb', 'cmpw', 'bitl')), 'rl', 'rl') \
                    if False else self.instr('cmpl', 'rl', 'rl')
            head = ('%s\t%s' % (r.choice(CC), end), 2)
        elif k < 0.65:
            head = ('%s\t%s' % (r.choice(('brb', 'brw')), end), 3)
        elif k < 0.8:
            t, s = self.opnd('rl', used)
            head = ('%s\t%s, %s' % (r.choice(('blbs', 'blbc')), t, end), 2 + s)
        else:
            op = r.choice(('bbs', 'bbc', 'bbss', 'bbcs', 'bbsc', 'bbcc',
                           'bbssi', 'bbcci'))
            if r.random() < 0.5:
                head = ('%s\t#%d, r%d, %s' % (op, r.randint(0, 31),
                                              r.randint(0, 5), end), 4)
            else:
                t, s = self.mem('b', used | {'ap'})
                pos = r.randint(-300, 300)
                head = ('%s\t#%d, %s, %s' % (op, pos, t, end), 7 + s)
        self.ins(*head)
        # what may be jumped over must not be the only one to set something
        x_ok, drift = self.x_ok, dict(self.drift)
        at = len(self.out)
        for _ in range(r.randint(1, 4)):
            mark = len(self.out)
            self.simple()
            if self.size(at) > 110:
                del self.out[mark:]
                break
        self.x_ok = x_ok
        for x in self.drift:
            self.drift[x] = max(self.drift[x], drift[x])
        self.put(end)
        self.psl()

    def loop(self):
        r = self.r
        n = r.randint(1, 5)
        top, out = self.label(), self.label()
        kind = r.choice(('sobgtr', 'sobgeq', 'aoblss', 'aobleq', 'acbl', 'acbw',
                         'acbb'))
        start = {'sobgtr': n, 'sobgeq': n - 1, 'aoblss': 0, 'aobleq': 1}.get(kind)
        step = r.choice((1, 2, 3, -1, -2))
        if start is None:
            start = r.randint(-30, 30)
        self.ins('movl\t#%d, r10' % start, 6)
        self.drift = {'r6': 999, 'r7': 999}
        self.x_ok = False
        self.mult *= n
        self.put(top)
        at = len(self.out)
        for _ in range(r.randint(1, 5)):
            k = r.random()
            if k < 0.6:
                self.simple()
            elif k < 0.75 and 'branch' in self.kinds:
                self.branch()
            elif k < 0.9 and 'call' in self.kinds:
                self.call()
            elif 'string' in self.kinds:
                self.string(60)
            self.psl(0.15)
        self.mult //= n
        tail = {'sobgtr': 'sobgtr\tr10, ', 'sobgeq': 'sobgeq\tr10, ',
                'aoblss': 'aoblss\t#%d, r10, ' % n,
                'aobleq': 'aobleq\t#%d, r10, ' % n}.get(kind)
        if tail is None:
            tail = '%s\t#%d, #%d, r10, ' % (kind, start + (n - 1) * step, step)
            self.ins(tail + top, 16)
        elif self.size(at) < 110:
            self.ins(tail + top, 4)
        else:
            go = self.label()
            self.ins(tail + go, 4)
            self.ins('brb\t' + out, 2)
            self.put(go)
            self.ins('brw\t' + top, 3)
            self.put(out)
        self.psl()

    def strlen(self, most=1500):
        r = self.r
        k = r.random()
        n = r.randint(0, 12) if k < 0.35 else r.randint(0, 40) if k < 0.7 else \
            r.randint(0, 250) if k < 0.9 else r.randint(0, 1500)
        return min(n, most)

    def string(self, most=1500):
        """A character string instruction; its registers into the log."""
        r = self.r
        n = self.strlen(most)
        a = r.randint(0, 0x2000 - max(n, 1))
        sp = r.choice((0, S0))
        dp = sp if r.random() < 0.7 or n > 500 else S0 - sp
        k = r.randint(0, 13)

        def at(o, s=None):
            """The address DATA + o, the way the operand comes."""
            v = DATA + o + (sp if s is None else s)
            m = r.random()
            if m < 0.6:
                return '@#^x%X' % v, 5
            x = r.choice(('r2', 'r3', 'r4'))
            if x in busy:
                return '@#^x%X' % v, 5
            busy.add(x)
            self.ins('movl\t#^x%X, %s' % (v, x), 7)
            return '(%s)' % x, 1
        busy = set()

        def near(m):
            """Another string of m bytes, near the first or not. (Through
            the other space it stays clear of the first: how strings that
            overlap in physical memory alone are moved is nobody's rule.)"""
            if dp != sp:
                for _ in range(20):
                    b = r.randint(0, 0x2000 - max(m, 1))
                    if b + m <= a or b >= a + n:
                        return b
                raise RuntimeError('no place for a string')
            j = r.random()
            if j < 0.35:
                b = a + r.randint(-9, 9)
            elif j < 0.5:
                b = a + r.choice((-n, n, n // 2, -(n // 2), n - 1, 1 - n))
            else:
                b = r.randint(0, 0x2000)
            return max(0, min(b, 0x2000 - max(m, 1)))
        regs = 4
        if k <= 3:
            s, d = at(a), at(near(n), dp)
            self.ins('movc3\t#%d, %s, %s' % (n, s[0], d[0]), 4 + s[1] + d[1])
            regs = 6
        elif k <= 5:
            m = self.strlen(most)
            b = near(m)
            s, d = at(a), at(b, dp)
            self.ins('movc5\t#%d, %s, #%d, #%d, %s' % (
                n, s[0], self.num(1), m, d[0]), 9 + s[1] + d[1])
            regs = 6
        elif k == 6:
            # a copy, perhaps spoiled, compared
            b = (a + n + r.randint(0, 300)) % 0x2000
            b = min(b, 0x2000 - max(n, 1))
            if abs(b - a) < n:
                dp = sp                 # (see near)
            self.ins('movc3\t#%d, @#^x%X, @#^x%X' % (n, DATA + a + sp,
                                                     DATA + b + dp), 14)
            if r.random() < 0.7 and n:
                self.ins('incb\t@#^x%X' % (DATA + b + dp + r.randint(0, n - 1)), 6)
            s, d = at(a), at(b, dp)
            self.ins('cmpc3\t#%d, %s, %s' % (n, s[0], d[0]), 4 + s[1] + d[1])
        elif k == 7:
            m = max(0, n + r.randint(-5, 5))
            b = near(m)
            s, d = at(a), at(b, dp)
            self.ins('cmpc5\t#%d, %s, #%d, #%d, %s' % (
                n, s[0], self.num(1), m, d[0]), 9 + s[1] + d[1])
        elif k in (8, 9):
            regs = 2
            op = r.choice(('locc', 'skpc'))
            if r.random() < 0.6:
                c = self.num(1)
                self.ins('movc5\t#0, (sp), #%d, #%d, @#^x%X' % (
                    c, n, DATA + a + sp), 12)
                if n and r.random() < 0.7:
                    self.ins('incb\t@#^x%X' % (DATA + a + sp +
                                               r.randint(0, n - 1)), 6)
                if op == 'locc':
                    c = (c + 1) & 255
            else:
                c = self.num(1)
            s = at(a)
            self.ins('%s\t#%d, #%d, %s' % (op, c, n, s[0]), 6 + s[1])
        elif k == 10:
            s = at(a)
            self.ins('%s\t#%d, %s, @#S0+TAB, #%d' % (
                r.choice(('scanc', 'spanc')), n, s[0], self.num(1)), 11 + s[1])
        elif k == 11:
            m = r.randint(0, 4)
            s = at(a)
            o = '@#^x%X' % (DATA + min(0x1FF0, a + r.randint(0, n)) + sp)
            self.ins('matchc\t#%d, %s, #%d, %s' % (m, o, n, s[0]), 13 + s[1])
        elif k == 12:
            s = at(a)
            self.ins('crc\t@#S0+CRCT, #^x%X, #%d, %s' % (self.num(4), min(n, 200),
                                                         s[0]), 14 + s[1])
        else:
            # MOVTC, MOVTUC: strings that do not touch each other
            n = min(n, 200)
            a = r.randint(0, 0x700)
            b = r.randint(0x800, 0x1F00)
            m = min(self.strlen(most), 200)
            op = r.choice(('movtc', 'movtuc'))
            self.ins('%s\t#%d, @#^x%X, #%d, @#S0+TAB, #%d, @#^x%X' % (
                op, n, DATA + a + sp, self.num(1), m, DATA + b + dp), 24)
            regs = 6
        self.psl(1.0)
        self.log(*['r%d' % i for i in range(regs)])

    def to(self, label):
        """An address operand that is label: (what, its size)."""
        r = self.r
        k = r.random()
        if k < 0.35:
            return label, 5
        if k < 0.55:
            return '@#S0+' + label, 5
        x = 'r%d' % r.randint(2, 5)
        if k < 0.7:
            self.ins('movab\t%s, %s' % (label, x), 7)
            return '(%s)' % x, 1
        if k < 0.8:
            d = r.choice((-100, 5, 100, 1000))
            self.ins('movab\t%s-%d, %s' % (label, d, x), 7)
            return '%d(%s)' % (d, x), 3
        # through a pointer in memory
        a = self.addr(4, 0x100, 0x1F00)
        self.ins('movab\t%s, @#^x%X' % (label, a), 11)
        if k < 0.9:
            return '@^x%X' % a, 5
        self.ins('movl\t#^x%X, %s' % (a, x), 7)
        return r.choice(('@(%s)+', '@0(%s)')) % x, 2

    def jump(self):
        """A JMP over a few bytes that are no instruction, or over some."""
        r = self.r
        go = self.label()
        t, s = self.to(go)
        self.ins('jmp\t' + t, 1 + s)
        if r.random() < 0.5:
            self.ins('.byte\t' + ', '.join(
                '^x%X' % r.getrandbits(8) for _ in range(r.randint(1, 9))), 9)
        self.put(go)
        self.drift = {'r6': 999, 'r7': 999}
        self.x_ok = False

    def call(self, below=None):
        """A subroutine or a procedure (its number below below)."""
        r = self.r
        if below == 0:
            return self.simple()
        if r.random() < 0.35:
            i = r.randrange(self.nsub)
            self.nlog += self.mult * 6
            if r.random() < 0.4:
                self.ins('bsbw\tsub%d' % i, 3)
            else:
                t, n = self.to('sub%d' % i)
                self.ins('jsb\t' + t, 1 + n)
        else:
            i = r.randrange(below if below else self.nproc)
            self.nlog += self.mult * 24
            nargs = r.choice((0, 1, 2, 3, r.randint(4, 9)))
            nargs = max(nargs, 3)       # what the procedures look at
            skew = r.choice((0, 0, 0, 0, 1, 2, 3))
            if r.random() < 0.7:
                if skew:
                    self.ins('subl2\t#%d, sp' % skew, 3)
                for _ in range(nargs):
                    self.instr('pushl', 'rl')
                t, n = self.to('proc%d' % i)
                self.ins('calls\t#%d, %s' % (nargs, t), 2 + n)
                if skew:
                    self.ins('addl2\t#%d, sp' % skew, 3)
            else:
                if skew:
                    self.ins('subl2\t#%d, sp' % skew, 3)
                t, n = self.to('proc%d' % i)
                self.ins('callg\t@#S0+ARGS, ' + t, 6 + n)
                if skew:
                    self.ins('addl2\t#%d, sp' % skew, 3)
        # (pointers and the index may come back changed)
        self.drift = {'r6': 999, 'r7': 999}
        self.x_ok = False
        if r.random() < 0.5:
            self.log('r%d' % r.randint(0, 5), 'sp')

    def stack(self):
        r = self.r
        k = r.random()
        if k < 0.5:
            mask = r.getrandbits(12) & 0x7FF | (r.getrandbits(2) << 12)
            if r.random() < 0.1:
                mask = 0
            skew = r.choice((0, 0, 1, 2, 3))
            if skew:
                self.ins('subl2\t#%d, sp' % skew, 3)
            self.ins('pushr\t#^x%X' % mask, 4)
            keep = mask & 0x3000        # AP and FP: only as they were
            self.body(r.randint(0, 2))
            n = bin(mask).count('1')
            if r.random() < 0.6:
                m2 = mask
            else:
                # another mask with as many registers (not the loops' R10)
                rest = list(range(10))
                r.shuffle(rest)
                m2 = sum(1 << i for i in rest[:n]) if n <= 10 else mask
                keep = 0
            self.ins('popr\t#^x%X' % (m2 | (mask & keep if m2 == mask else 0)), 4)
            if skew:
                self.ins('addl2\t#%d, sp' % skew, 3)
            self.drift = {'r6': 999, 'r7': 999}
            self.x_ok = False
            self.log('r%d' % r.randint(0, 10), 'sp')
        elif k < 0.75:
            n = r.randint(1, 4)
            for _ in range(n):
                if r.random() < 0.7:
                    self.instr('pushl', 'rl')
                else:
                    self.instr('movl', 'rl', 'wl') if False else \
                        self.ins('movl\tr%d, -(sp)' % r.randint(0, 5), 3)
            self.body(r.randint(0, 2))
            for _ in range(n):
                self.ins('movl\t(sp)+, r%d' % r.randint(0, 5), 3)
        elif k < 0.9:
            self.rei(self.label())
        else:
            # SP pushed with the others
            mask = r.getrandbits(6) | 0x4000
            self.ins('pushr\t#^x%X' % mask, 4)
            self.ins('addl2\t#%d, sp' % (4 * (bin(mask).count('1') - 1)), 3)
            self.ins('movl\t(sp)+, (r11)+', 3)
            self.nlog += self.mult

    def mem_item(self):
        """Code that the program changes and then runs (after an REI);
        constants in the instruction stream."""
        r = self.r
        if r.random() < 0.5:
            c, go = self.label(), self.label()
            d = r.choice('bwl')
            self.ins('brb\t' + go, 2)
            self.put(c)
            self.ins({'b': '.byte', 'w': '.word', 'l': '.long'}[d] +
                     '\t^x%X, ^x%X' % (self.num(SIZES[d]), self.num(SIZES[d])),
                     2 * SIZES[d])
            self.put(go)
            self.ins('mov%s\t%s%s, r%d' % (d, r.choice(('B^', 'W^', 'L^')), c,
                                           r.randint(0, 5)), 7)
        else:
            c, go = self.label(), self.label()
            self.ins('movb\t#%d, %s+1' % (r.randint(0, 63), c), 7)
            self.rei(go)
            self.body(r.randint(0, 1))
            self.put(c)
            self.ins('movl\tS^#1, r%d' % r.randint(0, 5), 3)

    def rei(self, go):
        """An REI to the next instruction, the label go."""
        self.ins('movpsl\t-(sp)', 2)
        if self.mode in ('ktrace', 'utrace'):
            self.ins('bicl2\t#^x40000000, (sp)', 6)
        self.ins('pushab\t' + go, 6)
        self.ins('rei', 1)
        self.put(go)

    def queue(self):
        """A queue of up to three entries, absolute or self-relative."""
        r = self.r
        rel = r.random() < 0.5
        h, *e = [DATA + S0 + (o & ~7) for o in
                 r.sample(range(0x100, 0x1F00, 24), 4)]
        if rel:
            self.ins('clrq\t@#^x%X' % h, 6)
        else:
            self.ins('movl\t#^x%X, @#^x%X' % (h, h), 10)
            self.ins('movl\t#^x%X, @#^x%X' % (h, h + 4), 10)
        inq = []
        for _ in range(r.randint(3, 8)):
            out = [x for x in e if x not in inq]
            if out and (not inq or r.random() < 0.6):
                x = r.choice(out)
                if rel:
                    head = r.random() < 0.5
                    self.ins('%s\t@#^x%X, @#^x%X' % (
                        'insqhi' if head else 'insqti', x, h), 11)
                    inq.insert(0 if head else len(inq), x)
                else:
                    at = r.randint(0, len(inq))
                    if at == len(inq) and r.random() < 0.5:
                        pred = '@^x%X' % (h + 4)    # the tail: (h+4)
                    else:
                        pred = '@#^x%X' % (inq[at - 1] if at else h)
                    self.ins('insque\t@#^x%X, %s' % (x, pred), 11)
                    inq.insert(at, x)
            else:
                d, ds = ('r%d' % r.randint(0, 5), 1) if r.random() < 0.7 else \
                    ('(r11)+', 1)
                self.nlog += self.mult
                if rel:
                    head = r.random() < 0.5
                    self.ins('%s\t@#^x%X, %s' % (
                        'remqhi' if head else 'remqti', h, d), 6 + ds)
                    if inq:
                        inq.pop(0 if head else -1)
                elif inq:
                    x = r.choice(inq)
                    self.ins('remque\t%s, %s' % (
                        '@^x%X' % h if x == inq[0] else '@#^x%X' % x, d), 6 + ds)
                    inq.remove(x)
                else:
                    self.ins('remque\t@#^x%X, %s' % (h, d), 6 + ds)
            self.psl(1.0)

    def case(self):
        r = self.r
        n = r.randint(1, 6)
        d = r.choice('bwl')
        labs = [self.label() for _ in range(n)]
        end = self.label()
        base = r.randint(0, 5)
        if r.random() < 0.8:
            sel = '#%d' % (base + r.randint(0, n))
        else:
            sel = 'r%d' % r.randint(0, 5)
        tab = self.label()
        self.ins('case%s\t%s, #%d, #%d' % (d, sel, base, n - 1), 4)
        self.put(tab)
        order = [r.choice(labs) for _ in range(n)]
        for x in order:
            self.ins('.word\t%s-%s' % (x, tab), 2)
        x_ok, drift = self.x_ok, dict(self.drift)
        for x in labs:
            self.put(x)
            self.x_ok, self.drift = x_ok, dict(drift)
            self.body(1)
            if r.random() < 0.6:
                self.ins('brw\t' + end, 3)
        self.put(end)
        self.x_ok, self.drift = False, {'r6': 999, 'r7': 999}
        self.psl()

    def sys_item(self):
        r = self.r
        k = r.random()
        if k < 0.1:
            # pages that are not there (prot: some that are; what the timer
            # may have done to the program's own would show)
            a = '@#^x%X' % r.choice((0x80100000, 0x00200000, 0xC0000000,
                                     0x7FFFE1F0, 0x40000000))
            self.ins('prober\t#%d, #%d, %s' % (r.randint(0, 3), r.randint(1, 9),
                                               a), 8)
        elif self.user:
            self.nlog += 4 * self.mult
            self.ins('%s\t#%d' % (r.choice(('chmk', 'chme', 'chms', 'chmu')),
                                  r.randint(0, 1000)), 4)
        elif k < 0.2 and self.mode == 'kernel':
            # out of the process and back into it
            go = self.label()
            self.ins('mtpr\t#31, #IPL', 3)
            self.ins('movpsl\t-(sp)', 2)
            self.ins('bicl2\t#^x1F0000, (sp)', 6)
            self.ins('pushab\t' + go, 6)
            self.ins('svpctx', 1)
            if r.random() < 0.5:
                self.ins('clrq\tr%d' % r.randint(0, 10), 2)
            self.ins('ldpctx', 1)
            self.ins('rei', 1)
            self.put(go)
        elif k < 0.4:
            self.ins('mtpr\t#%d, #IPL' % r.choice((0, 0, 0, 2, 3, 16, 31)), 3)
            self.body(r.randint(0, 3))
            self.ins('mfpr\t#IPL, r%d' % r.randint(0, 5), 3)
            self.ins('mtpr\t#0, #IPL', 3)
        elif k < 0.65:
            self.nlog += 6 * self.mult
            self.ins('mtpr\t#%d, #IPL' % r.randint(0, 6), 3)
            self.ins('mtpr\t#%d, #SIRR' % r.randint(1, 5), 3)
            self.body(r.randint(0, 2))
            self.ins('mfpr\t#SISR, r%d' % r.randint(0, 5), 3)
            self.ins('mtpr\t#0, #IPL', 3)
        elif k < 0.8:
            self.ins('mtpr\t#0, #TBIA', 3)
        else:
            x = r.choice((1, 2, 3))     # ESP, SSP, USP
            self.instr('movl', 'rl', 'wl')
            self.ins('mtpr\tr%d, #%d' % (r.randint(0, 5), x), 3)
            self.body(r.randint(0, 1))
            self.ins('mfpr\t#%d, r%d' % (x, r.randint(0, 5)), 3)
        self.psl(1.0)

    def flt(self):
        """A few floating point instructions of one format, one after the
        other on the same register or a constant (the constants' exponents
        are small: nothing overflows)."""
        r = self.r
        t = r.choice('ffddgh')
        n = SIZES[t]

        def con():
            return 'S0+%sC+%d' % (t.upper(), n * r.randint(0, 11))

        def dst():
            if r.random() < 0.6:
                return 'r%d' % r.randint(0, 6 - max(1, n // 4))
            return '@#^x%X' % self.addr(16, 0x100, 0x1F00)
        acc = 'r%d' % r.randint(0, 6 - max(1, n // 4))
        self.ins('mov%s\t%s, %s' % (t, con(), acc), 8)
        for _ in range(r.randint(1, 4)):
            k = r.randint(0, 11)
            if k <= 2:
                self.ins('%s%s3\t%s, %s, %s' % (r.choice(('add', 'sub', 'mul')), t,
                                                con(), acc, acc), 10)
            elif k == 3:
                self.ins('div%s3\t%s, %s, %s' % (t, con(), acc, acc), 10)
            elif k == 4:
                self.ins('%s%s2\t%s, %s' % (r.choice(('add', 'sub', 'mul', 'div')), t,
                                            r.choice(('#0.5', '#1.0', '#2.0', '#120.0',
                                                      con())), acc), 8)
            elif k == 5:
                self.ins('cmp%s\t%s, %s' % (t, acc, con()), 8)
            elif k == 6:
                self.ins('%s%s\t%s, %s' % (r.choice(('mov', 'mneg')), t, acc, dst()), 8)
            elif k == 7:
                i = r.choice(('b', 'w', 'l', 'rl'))
                self.ins('cvt%s%s\t%s, %s' % ('r' if i == 'rl' else '',
                                              t + i[-1], con(), dst()), 11)
                acc = None
            elif k == 8:
                i = r.choice('bwl')
                self.ins('cvt%s%s\t#%d, %s' % (i, t, self.num(SIZES[i]), acc), 7)
            elif k == 9:
                u = r.choice({'f': 'dgh', 'd': 'fh', 'g': 'fh', 'h': 'fdg'}[t])
                self.ins('cvt%s%s\t%s, @#^x%X' % (
                    t, u, con(), self.addr(16, 0x100, 0x1F00)), 13)
            elif k == 10:
                e = 'b' if t in 'fd' else 'w'
                a, m = self.addr(16, 0x100, 0xF00), self.addr(16, 0x1000, 0x1F00)
                self.ins('emod%s\t%s, #%d, %s, @#^x%X, @#^x%X' % (
                    t, con(), self.num(SIZES[e]), acc, a, m), 26)
            else:
                self.ins('poly%s\t%s, #%d, @#S0+%sC' % (
                    t, r.choice(('#0.5', '#1.5', con())), r.randint(0, 5),
                    t.upper()), 16)
                self.psl(1.0)
                self.log('r0', 'r1', 'r2', 'r3')
                acc = None
            self.psl(0.7)
            if acc is None:
                acc = 'r%d' % r.randint(0, 6 - max(1, n // 4))
                self.ins('mov%s\t%s, %s' % (t, con(), acc), 8)
        self.log(*['r%d' % (int(acc[1:]) + i) for i in range(n // 4)])

    def dec(self):
        """A packed decimal instruction: constants, or a string made from
        them just before, into the data; its registers into the log."""
        r = self.r

        def src(ok=lambda x: True):
            i = r.choice([i for i, x in enumerate(self.decs) if ok(x)])
            return len(self.decs[i][0]), '@#S0+DT+%d' % (16 * i)

        def where(n=40):
            a = self.addr(n, 0x100, 0x1F00)
            return '@#^x%X' % a

        def copy():
            """A constant in memory, to be changed: digits, address."""
            n, a = src()
            d = where()
            self.ins('movc3\t#16, %s, %s' % (a, d), 12)
            return n, d
        m = r.randint(0, 31)
        regs = 4
        k = r.randint(0, 12)
        if k == 0:
            (n, a), (n2, d) = src(), copy()
            self.ins('%s\t#%d, %s, #%d, %s' % (r.choice(('addp4', 'subp4')),
                                               n, a, n2, d), 13)
        elif k <= 2:
            (n, a), (n2, b) = src(), src()
            self.ins('%s\t#%d, %s, #%d, %s, #%d, %s' % (
                r.choice(('addp6', 'subp6', 'mulp')), n, a, n2, b, m, where()), 19)
            regs = 6
        elif k == 3:
            (n, a), (n2, b) = src(lambda x: int(x[0] or '0') != 0), src()
            self.ins('divp\t#%d, %s, #%d, %s, #%d, %s' % (
                n, a, n2, b, m, where()), 19)
            regs = 6
        elif k == 4:
            n, a = src()
            self.ins('movp\t#%d, %s, %s' % (n, a, where()), 12)
        elif k == 5:
            n, a = src()
            if r.random() < 0.5:
                n2, b = src()
                self.ins('cmpp4\t#%d, %s, #%d, %s' % (n, a, n2, b), 13)
            else:
                b = where()
                self.ins('movp\t#%d, %s, %s' % (n, a, b), 12)
                self.ins('cmpp3\t#%d, %s, %s' % (n, a, b), 12)
        elif k == 6:
            self.ins('cvtlp\t#^x%X, #%d, %s' % (self.num(4), m, where()), 12)
        elif k == 7:
            n, a = src()
            self.ins('cvtpl\t#%d, %s, (r11)+' % (n, a), 8)
            self.nlog += self.mult
        elif k == 8:
            n, a = src()
            self.ins('ashp\t#%d, #%d, %s, #%d, #%d, %s' % (
                r.randint(-32, 32), n, a, r.randint(0, 9), m, where()), 16)
        elif k == 9:
            n, a = src()
            t = where()
            self.ins('cvtps\t#%d, %s, #%d, %s' % (n, a, m, t), 13)
            self.psl(1.0)
            self.log('r0', 'r1', 'r2', 'r3')
            self.ins('cvtsp\t#%d, %s, #%d, %s' % (m, t, r.randint(0, 31),
                                                  where()), 13)
        elif k == 10:
            n, a = src()
            t = where()
            self.ins('cvtpt\t#%d, %s, @#S0+PTT, #%d, %s' % (n, a, m, t), 18)
            self.psl(1.0)
            self.log('r0', 'r1', 'r2', 'r3')
            self.ins('cvttp\t#%d, %s, @#S0+TPT, #%d, %s' % (
                m, t, r.randint(0, 31), where()), 18)
        else:
            i = r.randrange(len(self.decs))
            self.ins('editpc\t#%d, @#S0+DT+%d, @#S0+EP%d, %s' % (
                len(self.decs[i][0]), 16 * i, i, where(200)), 17)
            regs = 6
        self.psl(1.0)
        self.log(*['r%d' % i for i in range(regs)])

    def pattern(self, n):
        """An EDITPC pattern for n digits."""
        r = self.r
        p, left, chars = [], n, 0
        while left:
            k = r.random()
            if k < 0.45:
                c = r.randint(1, min(left, 15))
                p.append((0x90 if r.random() < 0.6 else 0xA0) + c)
                left -= c
                chars += c
            elif k < 0.55:
                p += [0x44, r.randint(0x21, 0x7E)]
                chars += 1
            elif k < 0.62:
                p.append(0x04)
                chars += 1
            elif k < 0.7:
                p.append(r.choice((0x02, 0x03, 0x01)))
            elif k < 0.8:
                p += [r.choice((0x40, 0x41, 0x42, 0x43)), r.randint(0x21, 0x7E)]
            elif k < 0.85:
                c = r.randint(1, 9)
                p.append(0x80 + c)
                chars += c
            elif k < 0.95 and chars:
                p += [r.choice((0x45, 0x46)), r.randint(1, min(chars, 20))]
        if r.random() < 0.3 and chars:
            p += [r.choice((0x45, 0x46)), r.randint(1, min(chars, 20))]
        return p + [0]

    # --------------------------------------------- protections, access modes
    def paddr(self, n=1):
        """An address in one of the pages with their own protection, n bytes
        inside the page."""
        r = self.r
        a = 0x40000 + 512 * r.randint(0, 31) + r.choice((
            0, 512 - n, r.randint(0, 512 - n)))
        return a + (S0 if r.random() < 0.5 else 0)

    def prot(self):
        """PROBER and PROBEW of those pages, or an access to one, which the
        current mode may not be allowed to make."""
        r = self.r
        if r.random() < 0.4:
            n = r.choice((1, 1, 4, r.randint(1, 512), r.randint(1, 1500)))
            a = min(self.paddr() & 0x7FFFFFFF, 0x44000 - n)
            a += S0 if r.random() < 0.5 else 0
            self.ins('probe%s\t#%d, #%d, @#^x%X' % (r.choice('rw'), r.randint(0, 3),
                                                    n, a), 9)
            self.psl(1.0)
            return
        go = self.label()
        self.ins('movab\t%s, @#S0+resume' % go, 10)
        op, *specs = r.choice((
            ('movb', 'rb', 'P'), ('movw', 'rw', 'P'), ('movl', 'rl', 'P'),
            ('movq', 'rq', 'P'), ('movl', 'P', 'wl'), ('movq', 'P', 'wq'),
            ('movb', 'P', 'wb'), ('tstl', 'P'), ('tstw', 'P'), ('tstb', 'P'),
            ('clrl', 'P'), ('clrb', 'P'), ('clrq', 'P'), ('incl', 'P'),
            ('decw', 'P'), ('incb', 'P'), ('addl2', 'rl', 'P'),
            ('bisb2', 'rb', 'P'), ('xorw2', 'rw', 'P'), ('subl3', 'rl', 'rl', 'P'),
            ('addl3', 'P', 'rl', 'wl'), ('cmpl', 'rl', 'P'), ('cmpb', 'P', 'rb'),
            ('mcoml', 'rl', 'P'), ('movzbl', 'P', 'wl'), ('mull2', 'rl', 'P'),
            ('rotl', '#7', 'P', 'wl'), ('pushl', 'P'), ('bitw', 'rw', 'P')))
        n = {'b': 1, 'w': 2, 'l': 4, 'q': 8}[
            [c for c in op.replace('movzbl', 'b') if c in 'bwlq'][-1]]
        used, ops = set(), []
        for s in specs:
            if s == 'P':
                k = r.random()
                a = self.paddr(n)
                if k < 0.4 or 'r8' in used:
                    ops.append(('@#^x%X' % a, 5))
                else:
                    used.add('r8')
                    self.ins('movl\t#^x%X, r8' % a, 7)
                    ops.append((r.choice(('(r8)', '(r8)+')), 1))
            elif s[0] == '#':
                ops.append((s, 1))
            else:
                ops.append(self.opnd(s, used))
        self.ins('%s\t%s' % (op, ', '.join(t for t, _ in ops)),
                 2 + sum(x for _, x in ops))
        self.put(go)
        if op == 'pushl':
            # (pushed or not)
            self.ins('movl\tr10, sp', 3)
            self.out.insert(-3 if self.out[-3][0].startswith('\tpushl') else -3,
                            ('\tmovl\tsp, r10', 3))
        self.nlog += 4 * self.mult
        self.drift = {'r6': 999, 'r7': 999}
        self.psl(1.0)

    def other_mode(self):
        """A kernel mode program goes to another mode for a while."""
        r = self.r
        m = r.randint(1, 3)
        body, ret = self.label(), self.label()
        self.ins('mtpr\t#%s, #%d' % (('S0+^x1E400', 'S0+^x1E800', 'USTKV')[m - 1], m), 8)
        self.ins('movab\t%s, @#S0+md_pc' % ret, 10)
        self.ins('movpsl\t@#S0+md_psl', 6)
        self.ins('bicl2\t#^x40000000, @#S0+md_psl', 10)
        psl = m << 24 | r.randint(m, 3) << 22 | r.randint(0, 15)
        if self.mode == 'ktrace':
            psl |= 16
        self.ins('pushl\t#^x%X' % psl, 6)
        self.ins('pushab\t' + body, 6)
        self.ins('rei', 1)
        self.put(body)
        for _ in range(r.randint(1, 6)):
            if r.random() < 0.6:
                self.prot()
            else:
                self.simple()
                self.psl()
        self.ins('chmk\t#^xFFFE', 4)
        self.put(ret)
        self.psl(1.0)

    # ---------------------------------------------- PDP-11 compatibility mode
    # R4 and R5 point into the data (P0's E000-FBFF), SP to a stack above it;
    # R0-R3 hold any values. pdrift: how far a pointer may have gone (999: it
    # must be set again); podd: it may be odd.
    def pop(self, text, words):
        self.ins(text, 2 * words)

    def ppoint(self, n):
        self.pop('mov\t#^x%X, r%d' % (self.r.randrange(0xE200, 0xFA00, 2), n), 2)
        self.pdrift[n], self.podd[n] = 0, False

    def pmem(self, byte, acc):
        """A PDP-11 memory operand."""
        r = self.r
        k = r.random()
        if k < 0.6:
            n = r.choice((4, 5))
            # (a word at an odd address now and then: the odd address abort)
            if self.pdrift[n] > 120 or self.podd[n] and not byte and \
                    r.random() < 0.97:
                self.ppoint(n)
            d = 1 if byte else 2
            m = r.random()
            if m < 0.35 or m < 0.65 and self.pdrift[n] > 100:
                self.pdrift[n] += d * self.pmult
                self.podd[n] ^= byte
                return '(r%d)+' % n, 0
            if m < 0.65:
                self.pdrift[n] += d * self.pmult
                self.podd[n] ^= byte
                return '-(r%d)' % n, 0
            if m < 0.75:
                return '(r%d)' % n, 0
            x = r.randint(-200, 200)
            return '%d(r%d)' % (x if byte else x & ~1, n), 1
        a = r.randrange(0xE100, 0xFB00)
        a = '^x%X' % (a if byte else a & ~1)
        if k < 0.7:
            return '@#' + a, 1
        if k < 0.8:
            return a, 1
        if k < 0.87:
            return '@%s+%d' % (self.ptab, 2 * r.randint(0, 7)), 1
        if k < 0.95 and 3 in self.pfree:
            i = r.randint(1, 6)
            self.pop('mov\t#%s+%d, r3' % (self.ptab, 2 * i), 2)
            return r.choice(('@(r3)+', '@-(r3)', '@%d(r3)' % (
                2 * r.randint(-1, 1)))), 1
        if acc != 'r' and self.psubs is None:
            return '@#' + a, 1  # (a subroutine: not over its return address)
        return r.choice(('(sp)', '%d(sp)' % (2 * r.randint(-8, 8)))), 1

    def popnd(self, byte, acc):
        r = self.r
        if r.random() < 0.45:
            return 'r%d' % r.choice(self.pfree), 0
        if acc == 'r' and r.random() < 0.3:
            return '#^x%X' % (self.num(2) if not byte else self.num(1)), 1
        return self.pmem(byte, acc)

    def psimple(self):
        r = self.r
        k = r.random()
        if k < 0.45:
            byte = r.random() < 0.35
            op = r.choice(('mov', 'mov', 'cmp', 'bit', 'bic', 'bis') +
                          (() if byte else ('add', 'sub', 'add')))
            a, n = self.popnd(byte, 'r')
            b, m = self.popnd(byte, 'r' if op in ('cmp', 'bit') else 'm')
            self.pop('%s%s\t%s, %s' % (op, 'b' if byte else '', a, b), 1 + n + m)
        elif k < 0.75:
            byte = r.random() < 0.35
            op = r.choice(('clr', 'com', 'inc', 'dec', 'neg', 'adc', 'sbc', 'tst',
                           'ror', 'rol', 'asr', 'asl') +
                          (() if byte else ('swab', 'sxt')))
            a, n = self.popnd(byte, 'r' if op == 'tst' else 'm')
            self.pop('%s%s\t%s' % (op, 'b' if byte else '', a), 1 + n)
        elif k < 0.88:
            op = r.choice(('mul', 'div', 'ash', 'ashc', 'xor'))
            # (an even register is the first of two for MUL, DIV and ASHC)
            n = r.choice([x for x in self.pfree
                          if op in ('ash', 'xor') or x | 1 in self.pfree and
                          not (op == 'div' and x & 1)])
            if op == 'xor':
                a, m = self.popnd(False, 'm')
                self.pop('xor\tr%d, %s' % (n, a), 1 + m)
            else:
                a, m = ('#%d' % r.randint(-32, 31), 1) if op[:3] == 'ash' and \
                    r.random() < 0.7 else self.popnd(False, 'r')
                self.pop('%s\t%s, r%d' % (op, a, n), 1 + m)
        elif k < 0.93:
            # a push and a pop
            a, m = self.popnd(False, 'r')
            self.pop('%s\t%s' % (r.choice(('mfpi', 'mfpd')), a) if
                     r.random() < 0.5 else 'mov\t%s, -(sp)' % a, 1 + m)
            self.pop(r.choice(('mtpi\tr%d', 'mov\t(sp)+, r%d', 'mtpd\tr%d',
                               'cmp\t(sp)+, r%d')) % r.choice(self.pfree), 1)
        else:
            self.pop(r.choice(('nop', 'clc', 'clv', 'clz', 'cln', 'ccc', 'sec',
                               'sev', 'sez', 'sen', 'scc')), 1)

    def pbody(self, n):
        for _ in range(n):
            self.psimple()

    def pdp11(self, n):
        """n pieces of PDP-11 code."""
        r = self.r
        for _ in range(n):
            k = r.random()
            if k < 0.6:
                self.psimple()
            elif k < 0.78:
                # a branch over a few instructions
                go = self.label()
                self.pop('%s\t%s' % (r.choice((
                    'br', 'bne', 'beq', 'bge', 'blt', 'bgt', 'ble', 'bpl', 'bmi',
                    'bhi', 'blos', 'bvc', 'bvs', 'bcc', 'bcs')), go), 1)
                self.pbody(r.randint(1, 3))
                self.put(go)
                self.pdrift = {4: 999, 5: 999}
            elif k < 0.84 and len(self.pfree) == 4:
                # a loop, on R2
                self.pop('mov\t#%d, r2' % r.randint(1, 9), 2)
                self.ppoint(4)
                self.ppoint(5)
                go = self.label()
                self.pfree.remove(2)
                self.pmult = 9
                self.put(go)
                self.pbody(r.randint(1, 4))
                self.pmult = 1
                self.pfree = [0, 1, 2, 3]
                self.pop('sob\tr2, ' + go, 1)
                self.pdrift = {4: 999, 5: 999}
            elif k < 0.90 and self.psubs is not None:
                # a subroutine, through PC or R1
                link = r.choice(('pc', 'pc', 'r1'))
                name = self.label()
                self.psubs.append((name, link))
                self.pop('jsr\t%s, %s%s' % (link, r.choice(('', '@#')), name), 2)
                self.pdrift = {4: 999, 5: 999}
            elif k < 0.94:
                go = self.label()
                t = 16 if self.mode.endswith('trace') else 0
                self.pop('mov\t#%d, -(sp)' % (r.randint(0, 15) + t), 2)
                self.pop('mov\t#%s, -(sp)' % go, 2)
                self.pop(r.choice(('rti', 'rtt')), 1)
                self.pbody(r.randint(0, 1))
                self.put(go)
                self.pdrift = {4: 999, 5: 999}
            elif k < 0.97:
                # the next instruction changed just before it is executed
                go = self.label()
                self.pop('mov\t#^x%X, %s+2' % (self.num(2), go), 3)
                self.put(go)
                self.pop('mov\t#0, r%d' % r.choice(self.pfree), 2)
            else:
                go = self.label()
                self.pop('jmp\t%s%s' % (r.choice(('', '@#')), go), 2)
                self.pbody(1)
                self.put(go)
                self.pdrift = {4: 999, 5: 999}

    def cmode(self):
        """A piece of PDP-11 code, entered with an REI and left by an
        exception, which logs its registers."""
        r = self.r
        cm, ret, self.ptab = self.label(), self.label(), self.label()
        self.pfree, self.pmult, self.psubs = [0, 1, 2, 3], 1, []
        self.pdrift, self.podd = {4: 999, 5: 999}, {4: False, 5: False}
        self.ins('movab\t%s, @#S0+cm_pc' % ret, 10)
        self.ins('movpsl\t@#S0+cm_psl', 6)
        self.ins('bicl2\t#^x40000000, @#S0+cm_psl', 10)
        for i in range(4):
            if r.random() < 0.5:
                self.ins('movl\t#^x%X, r%d' % (self.num(), i), 7)
        self.ins('movl\t#^x%X, r6' % (r.getrandbits(16) << 16 |
                                      r.randrange(0xFD00, 0xFF00, 2)), 7)
        psl = 0x83C00000 | r.randint(0, 15)
        if self.mode.endswith('trace'):
            psl |= 16
        self.ins('pushl\t#^x%X' % psl, 6)
        self.ins('pushl\t#^x%X+%s' % (r.choice((0, 0, 0x120000)), cm), 6)
        self.ins('rei', 1)
        self.ins('.align\t2', 1)
        self.put(cm)
        self.ins('.pdp11', 0)
        self.pdp11(r.randint(3, 25))
        self.pop(r.choice(('bpt', 'bpt', 'bpt', 'iot', 'emt\t%d' % r.randint(0, 255),
                           'trap\t%d' % r.randint(0, 255), 'halt', 'wait', 'reset',
                           '.word\t^o170011', '.word\t^o000101', '.word\t^o004702',
                           '.word\t^o076021', '.word\t^o106427', '.word\t7')), 1)
        subs, self.psubs = self.psubs, None
        for name, link in subs:
            self.put(name)
            self.pdrift = {4: 999, 5: 999}
            if link == 'r1':
                self.pfree = [0, 2, 3]
            self.pdp11(r.randint(1, 4))
            self.pfree = [0, 1, 2, 3]
            self.pop('rts\t' + link, 1)
        self.put(self.ptab)
        self.ins('.word\t' + ', '.join('^x%X' % r.randrange(0xE100, 0xFB00, 2)
                                       for _ in range(8)), 16)
        self.ins('.vax', 0)
        self.put(ret)
        self.nlog += 10 * self.mult
        self.x_ok, self.drift = self.x_ok, {'r6': 999, 'r7': 999}
        self.ins('clrl\tr6', 2)
        self.psl(1.0)

    # ------------------------------------------------------------- programs
    def item(self):
        r = self.r
        w = {'alu': 30, 'string': 14, 'call': 14, 'branch': 14, 'loop': 4,
             'stack': 8, 'mem': 3, 'queue': 2, 'sys': 5, 'bits': 5, 'float': 4,
             'dec': 4, 'cmode': 4, 'prot': 6}
        kinds = [k for k in KINDS if k in self.kinds]
        k = r.choices(kinds, [w[x] for x in kinds])[0]
        if k == 'alu':
            self.simple()
            self.psl()
        elif k == 'string':
            self.string()
        elif k == 'call':
            self.call()
        elif k == 'branch':
            self.branch() if r.random() < 0.7 else \
                self.case() if r.random() < 0.7 else self.jump()
        elif k == 'loop':
            self.loop()
        elif k == 'stack':
            self.stack()
        elif k == 'mem':
            self.mem_item()
        elif k == 'queue':
            self.queue()
        elif k == 'dec':
            self.dec()
        elif k == 'sys':
            self.sys_item()
        elif k == 'cmode':
            self.cmode()
        elif k == 'prot':
            self.prot() if self.mode != 'kernel' and self.mode != 'ktrace' or \
                r.random() < 0.6 else self.other_mode()
        elif k == 'bits':
            self.bits()
            self.psl()
        else:
            self.flt()
        if r.random() < 0.15:
            self.log('r%d' % r.randint(0, 9))

    def text(self):
        r = self.r
        psl = 0x03C00000 if self.user else 0
        if self.mode.endswith('trace'):
            psl |= 0x10
        head = ['; written by tests/fuzz/fuzz.py, seed %d, %s, timer %d us, '
                'dma %d' % (self.seed, self.mode, self.timer, self.dma),
                'T_PSL\t= ^x%X' % psl, 'T_USER\t= %d' % self.user,
                'T_NICR\t= %d' % -self.timer, 'T_SEED\t= ^x%X' % r.getrandbits(32),
                '\t.include "fuzz.inc"', '\t.org\t^x2000']
        self.put('main')
        for i in range(6):
            self.ins('movl\t#^x%X, r%d' % (self.num(), i), 7)
        self.point('r6')
        self.point('r7')
        for _ in range(self.items):
            self.item()
            if self.nlog > 0x1400 or self.size(0) > 0x9000:
                break
        if self.user:
            self.ins('chmk\t#^xFFFF', 4)
        else:
            self.ins('jmp\t@#S0+finish', 6)
        for i in range(self.nsub):
            self.nlog = 0
            self.drift = {'r6': 999, 'r7': 999}
            self.x_ok = False
            self.put('sub%d' % i)
            self.body(r.randint(1, 5))
            if r.random() < 0.3:
                self.branch()
            self.ins('rsb', 1)
        for i in range(self.nproc):
            self.drift = {'r6': 999, 'r7': 999}
            self.x_ok = False
            self.inproc = 3
            mask = r.getrandbits(11) if r.random() < 0.7 else 0
            if r.random() < 0.15:
                mask |= r.choice((0x4000, 0x8000, 0xC000))
            self.put('proc%d' % i)
            self.ins('.word\t^x%X' % mask, 2)
            self.log(*r.sample(('ap', 'fp', 'sp', '4(ap)', '8(ap)', '(fp)',
                                '4(fp)', '8(fp)', '12(fp)', '16(fp)',
                                '(ap)'), 3))
            self.psl(0.5)
            if r.random() < 0.3:
                self.ins('subl2\t#%d, sp' % r.randint(1, 60), 3)
            for _ in range(r.randint(1, 5)):
                k = r.random()
                if k < 0.7:
                    self.simple()
                elif k < 0.8 and 'branch' in self.kinds:
                    self.branch()
                elif k < 0.9 and 'stack' in self.kinds:
                    self.stack()
                elif k < 0.95:
                    self.instr('pushl', 'rl')
                elif i and 'call' in self.kinds:
                    self.call(i)
            self.ins('ret', 1)
        self.inproc = None
        tail = ['\t.align\t4', 'vtab:']
        # the timer's victims: the entries of data, code and stack pages
        code = max(1, (self.size(0) + 511) // 512)
        pages = [(DATA >> 9) + i for i in range(16)] * 2 + [
            (CONST >> 9) + i for i in range(6)]
        pages += [16 + r.randrange(code) for _ in range(18)]
        pages += [0x1FFFFE - i for i in range(3)] if self.user else \
            [(0x1DE00 >> 9) - 1 - i for i in range(3)]
        if self.ptab:       # PDP-11 code: its pages, and the data's, in P0
            pages += [0x70 + r.randrange(16) for _ in range(12)]
        for i in range(64):
            p = r.choice(pages)
            t = 'P0PT' if DATA >> 9 <= p < CONST >> 9 and r.random() < 0.5 else 'SPT'
            if self.ptab and (0x70 <= p < 0x80 or p < 0x70 and r.random() < 0.5):
                t = 'P0PT'
            if p >= 0x1FFFF0:
                t, p = 'P1PT', p - 0x1FFFF0
            tail.append('\t.long\tS0+%s+^x%X' % (t, 4 * p))
        # the data, the constants
        rnd = random.Random(self.seed ^ 0x5A5A)
        tail += ['\t.org\tDATA']
        for i in range(256):
            tail.append('\t.long\t' + ', '.join(
                '^x%X' % (rnd.getrandbits(32) if rnd.random() < 0.7 else
                          rnd.randint(0, 200)) for _ in range(8)))
        tail += ['\t.org\tCONST', 'PT:']
        for i in range(36):
            tail.append('\t.long\t^x%X' % self.addr(64, 128))
        for t, d in (('F', '.f_floating'), ('D', '.d_floating'),
                     ('G', '.g_floating'), ('H', '.h_floating')):
            tail.append(t + 'C:')
            for i in range(12):
                x = rnd.choice(('1.5', '-3.25', '100.0', '7.0', '-0.3333333333',
                                '12345.678', '1.0E-3', '-2.0', '9.99', '65535.0')) \
                    if rnd.random() < 0.3 else '%s%d.%dE%d' % (
                        rnd.choice(('', '-')), rnd.randint(1, 9),
                        rnd.getrandbits(100), rnd.randint(-5, 5))
                tail.append('\t%s\t%s' % (d, x))
        tail.append('DT:')
        for d, sign in self.decs:
            h = ('0' if len(d) % 2 == 0 else '') + d + sign
            b = [int(h[i:i + 2], 16) for i in range(0, len(h), 2)]
            b += [rnd.getrandbits(8) for _ in range(16 - len(b))]
            tail.append('\t.byte\t' + ', '.join('^x%X' % x for x in b))
        for i, (d, _) in enumerate(self.decs):
            tail.append('EP%d:\t.byte\t%s' % (i, ', '.join(
                '^x%X' % x for x in self.pattern(len(d)))))
        # zoned numbers' last digit and sign, both ways
        ptt, tpt = [0x3F] * 256, [0] * 256
        for d in range(10):
            for x in range(10, 16):
                ptt[16 * d + x] = (0x50 if x in (11, 13) else 0x40) + d
            tpt[0x40 + d], tpt[0x50 + d] = 16 * d + 12, 16 * d + 13
        for name, t in (('PTT', ptt), ('TPT', tpt)):
            tail.append(name + ':')
            for i in range(0, 256, 16):
                tail.append('\t.byte\t' + ', '.join('^x%X' % x for x in t[i:i + 16]))
        tail.append('\t.align\t4')
        tail += ['ARGS:\t.long\t3' + ''.join(
            ', ^x%X' % rnd.getrandbits(32) for _ in range(9))]
        tail += ['CRCT:'] + ['\t.long\t^x%X' % x for x in (
            0, 0x1DB71064, 0x3B6E20C8, 0x26D930AC, 0x76DC4190, 0x6B6B51F4,
            0x4DB26158, 0x5005713C, 0xEDB88320, 0xF00F9344, 0xD6D6A3E8, 0xCB61B38C,
            0x9B64C2B0, 0x86D3D2D4, 0xA00AE278, 0xBDBDF21C)]
        tail += ['TAB:']
        for i in range(32):
            tail.append('\t.byte\t' + ', '.join(
                '%d' % (rnd.getrandbits(8) if rnd.random() < 0.3 else 0)
                for _ in range(8)))
        return '\n'.join(head + [t for t, _ in self.out] + tail) + '\n'


class Kept:
    """A program from its source, as -w keeps them."""

    def __init__(self, path):
        self.src = open(path).read()
        m = re.search(r', dma (\d)', self.src[:200])
        self.dma = int(m.group(1)) if m else 0

    def text(self):
        return self.src


DUMPS = [(0x18000, 0x800), (0x1DA00, 0x100), (0x2BA00, 0x100), (0x30000, 0x800),
         (0x20000, 0x1A00)]


def assemble(text, binf, where=None, board=False):
    """Into binf; where: a dictionary to be filled, address: source line;
    board: for mkfuzztest.py, back to its runner and not to a HALT."""
    path = os.path.join(HERE, 'fuzz.inc')
    lines = []
    for line in text.split('\n'):
        if '.include "fuzz.inc"' in line:
            inc = open(path).read()
            if board:
                inc = re.sub(r'\thalt\b.*\n\t\.blkb\t8\b.*\n',
                             '\tmtpr\t#0, #MAPEN\n\tjmp\t@#^x300008\n', inc)
            lines += inc.split('\n')
        else:
            lines.append(line)
    a = vasm.Assembler()
    if where is not None:
        plain = a.line

        def line(idx, text, image):
            if text and text[0] != '.':
                where[a.dot] = lines[idx].strip()
            plain(idx, text, image)
        a.line = line
    image = a.assemble(list(enumerate(lines, 1)))
    lo, hi = min(image), max(image)
    open(binf, 'wb').write(bytes(image.get(i, 0) for i in range(lo, hi + 1)))
    return lo, a.syms


def run_rtl(p, binf, load, syms):
    """The RTL on a program; with p.dma, the disk's transfers beside it."""
    disks = {}
    if p.dma:
        img = bytearray(open(binf, 'rb').read())
        img[syms['dma_on'] - load] = p.dma
        binf += 'd'
        open(binf, 'wb').write(img)
        disks['DISK0'] = 'pattern'
    return mmurun.run_rtl(binf, load, 0x1000, DUMPS, '6000000', disks)


def run_refs(progs, tmp):
    """The reference simulator on programs [(file, load address)], all in one
    run (it takes a second to start): a result for each, as run.run_ref's."""
    ini = os.path.join(tmp, 'run.ini')
    with open(ini, 'w') as f:
        f.write('set cpu 32m\n')
        for n, (binf, load) in enumerate(progs):
            f.write('echo === %d\nreset -p\ndep 0-33FFC 0\n' % n)
            f.write('dep r0-r14 0\nload -o %s %X\n' % (binf, load))
            f.write('dep pc 1000\ndep psl 041F0000\nstep 2000000\n')
            f.write('ex r0-r14\nex psl\nex pc\n')
            for a, c in DUMPS:
                f.write('ex %X/%X\n' % (a, 4 * c))
        f.write('exit\n')
    out = subprocess.run([mmurun.REFSIM, ini], capture_output=True, text=True,
                         stdin=subprocess.DEVNULL,
                         timeout=60 + 10 * len(progs)).stdout
    res = [{'stop': 'the reference did not run it'} for _ in progs]
    r = {}
    for line in out.splitlines():
        if line.startswith('=== '):
            r = res[int(line[4:])]
            r['stop'] = ''
            continue
        m = re.match(r'^(R\d+|PSL|PC|[0-9A-F]+):\s+([0-9A-F]{8})', line)
        if m:
            k = m.group(1)
            if k[0] not in 'RP':
                k = 'M%08X' % int(k, 16)
            r[k] = int(m.group(2), 16)
        elif 'PC:' in line:
            r['stop'] = line.strip()
    return res


def compare(p, s, r, keep, text, end):
    """What differs between the reference's result and the RTL's ('': no
    difference, and the reference stopped where a program does, at end)."""
    keys = ['M%08X' % (0x20000 + 4 * k) for k in range(0x1A00)]
    keys += ['R%d' % i for i in range(15)] + ['PSL', 'PC']
    for a, n in DUMPS[:-1]:
        keys += ['M%08X' % (a + 4 * k) for k in range(n)]
    diffs = [(k, s.get(k), r.get(k)) for k in keys if s.get(k) != r.get(k)]
    if not diffs and r['stop'].startswith('HALT 6') and \
            s.get('PC') == S0 + end + 1:
        return ''
    msg = ['%s, timer %d us, dma %d; ref: %s  rtl: %s' % (
        p.mode, p.timer, p.dma, s['stop'], r['stop'])]
    for k, a, b in diffs[:12]:
        nm = 'LOG+%X' % (int(k[1:], 16) - 0x20000) if k.startswith('M0002') and \
            int(k[1:], 16) < 0x26800 else k
        msg.append('  %-10s ref %s  rtl %s' % (
            nm, '--------' if a is None else '%08X' % a,
            '--------' if b is None else '%08X' % b))
    msg.append('  %d differences' % len(diffs))
    if keep:
        open(os.path.join(keep, 'f%d.s' % p.seed), 'w').write(text)
    return '\n'.join(msg)


def some(args):
    """A few seeds: [(seed, message, clocks)]."""
    seeds, kinds, mode, timer, items, keep, dma = args
    res = []
    with tempfile.TemporaryDirectory() as tmp:
        progs = []
        for seed in seeds:
            p = Prog(seed, kinds, mode, timer, items, dma)
            text = p.text()
            binf = os.path.join(tmp, 'p%d.bin' % seed)
            try:
                load, syms = assemble(text, binf)
            except vasm.AsmError as e:
                res.append((seed, 'ASM ' + str(e), 0))
                continue
            progs.append((p, text, binf, load, syms))
        try:
            refs = run_refs([(b, a) for _, _, b, a, _ in progs], tmp)
        except subprocess.TimeoutExpired:
            refs = [{'stop': 'the reference hangs in one of these'}] * len(progs)
        for (p, text, binf, load, syms), s in zip(progs, refs):
            end = syms['fz_end']
            r, _ = run_rtl(p, binf, load, syms)
            res.append((p.seed, compare(p, s, r, keep, text, end),
                        r.get('clocks', 0)))
    return res


def explain(p, back=14):
    """The instructions before the first log entry that differs: the RTL's
    own trace, the log's entries counted in it."""
    src = p.text()
    with tempfile.TemporaryDirectory() as tmp:
        binf = os.path.join(tmp, 'p.bin')
        where = {}
        load, syms = assemble(src, binf, where)
        s, _ = mmurun.run_ref(binf, load, 0x1000, DUMPS, tmp)
        os.environ['TRACE'] = '1'
        r, out = run_rtl(p, binf, load, syms)
        del os.environ['TRACE']
    n = 0
    seen = []
    for f in (x.split() for x in out.splitlines() if x.startswith('T ')):
        pc = int(f[1], 16) & 0x7FFFFFFF
        text = where.get(pc, '?')
        seen.append('  %8s  %05X  %s' % (f[3], pc, text))
        for _ in range((2 if re.search(r'\bmov[qd]\b', text) else 1)
                       if '(r11)+' in text else 0):
            k = 'M%08X' % (0x20000 + 4 * n)
            if s.get(k) != r.get(k):
                print('log entry %d: ref %08X  rtl %08X, written by the last of' %
                      (n, s.get(k, 0), r.get(k, 0)))
                print('\n'.join(seen[-back:]))
                return
            n += 1
    print('the logs are the same (%d entries)' % n)
    for a in (x + 4 * k for x, m in DUMPS for k in range(m)):
        k = 'M%08X' % a
        if s.get(k) == r.get(k):
            continue
        print('%s: ref %08X  rtl %08X; written on the RTL by' % (
            k, s.get(k, 0), r.get(k, 0)))
        with tempfile.TemporaryDirectory() as tmp:
            binf = os.path.join(tmp, 'p.bin')
            load, syms = assemble(src, binf)
            os.environ['WATCH'] = '%X' % a
            _, out = run_rtl(p, binf, load, syms)
            del os.environ['WATCH']
        for f in (x.split() for x in out.splitlines() if x.startswith('W ')):
            pc = int(f[2], 16) & 0x7FFFFFFF
            print('  %8s  %05X  %-50s %s -> %s' % (f[1], pc, where.get(pc, '?'),
                                                   f[4], f[5]))
        return


def main():
    import getopt
    try:
        opts, args = getopt.getopt(sys.argv[1:], 'j:k:m:t:n:w:f:d:shx')
    except getopt.GetoptError as e:
        sys.exit('fuzz.py: %s' % e)
    opts = dict(opts)
    if '-h' in opts:
        print(__doc__)
        return 0
    first = int(args[0]) if args else 1
    count = int(args[1]) if len(args) > 1 else 100
    kinds = tuple(opts['-k'].split(',')) if '-k' in opts else None
    timer = int(opts['-t']) if '-t' in opts else None
    items = int(opts.get('-n', 150))
    dma = int(opts['-d']) if '-d' in opts else None
    if '-s' in opts:
        print(Prog(first, kinds, opts.get('-m'), timer, items, dma).text(), end='')
        return 0
    if '-f' in opts:
        explain(Kept(opts['-f']), int(args[0]) if args else 14)
        return 0
    if '-x' in opts:
        explain(Prog(first, kinds, opts.get('-m'), timer, items, dma),
                count if len(args) > 1 else 14)
        return 0
    keep = opts.get('-w')
    if keep:
        os.makedirs(keep, exist_ok=True)
    seeds = range(first, first + count)
    jobs = [(seeds[i:i + 10], kinds, opts.get('-m'), timer, items, keep, dma)
            for i in range(0, count, 10)]
    bad = clocks = 0
    with Pool(int(opts.get('-j', os.cpu_count() or 1))) as pool:
        for seed, msg, n in (x for y in pool.imap_unordered(some, jobs)
                             for x in y):
            clocks += n
            if msg:
                bad += 1
                print('seed %d: %s' % (seed, msg), flush=True)
    print('%d programs, %d clocks, %d failed' % (count, clocks, bad))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
