#!/usr/bin/env python3
"""pasm.py - a small two-pass PDP-11 assembler (MACRO-11's syntax, a subset).

It builds the console module's firmware (rtl/mister/cslfw.s) and the test
programs of the T-11 (tests/t11/).

    python3 tools/pasm.py prog.s [-o prog.hex] [-l prog.lst] [-b prog.bin]
                          [-D NAME=value] [-w words]

    -o   16-bit words in hex, one a line, for $readmemh: word 0 is address 0;
         -w pads it with zeros to that many words
    -b   the same as a little-endian binary
    -l   listing

Source:

    label:   mov     #100, r0        ; comment
    1$:      sob     r0, 1$          ; local labels, between two labels
    name     = expression            ; . is the location counter
             .word 1, label          .byte 12, 'A     .ascii /text/<15><12>
             .asciz /text/           .even            .blkb n     .blkw n
             .macro name a, b  ...  .endm              (arguments by name)
             .if expression ... .endc                  (assembled if not 0)
             .include "file"         the file, from this one's directory

Numbers are octal; 10. is decimal, ^X1F or 0x1F hexadecimal, ^B101 binary,
'A a character, "AB two. Operators + - * / & (and) ! (or), from left to right,
with < > as brackets. MFPI and MTPI are here as well: in the core's second
register set they reach the first one's registers and memory (rtl/mister/t11.v).

SPDX-License-Identifier: BSD-2-Clause
"""
import os
import re
import sys

DOUBLE = {'mov': 0o010000, 'movb': 0o110000, 'cmp': 0o020000, 'cmpb': 0o120000,
          'bit': 0o030000, 'bitb': 0o130000, 'bic': 0o040000, 'bicb': 0o140000,
          'bis': 0o050000, 'bisb': 0o150000, 'add': 0o060000, 'sub': 0o160000}
SINGLE = {'jmp': 0o000100, 'swab': 0o000300, 'clr': 0o005000, 'clrb': 0o105000,
          'com': 0o005100, 'comb': 0o105100, 'inc': 0o005200, 'incb': 0o105200,
          'dec': 0o005300, 'decb': 0o105300, 'neg': 0o005400, 'negb': 0o105400,
          'adc': 0o005500, 'adcb': 0o105500, 'sbc': 0o005600, 'sbcb': 0o105600,
          'tst': 0o005700, 'tstb': 0o105700, 'ror': 0o006000, 'rorb': 0o106000,
          'rol': 0o006100, 'rolb': 0o106100, 'asr': 0o006200, 'asrb': 0o106200,
          'asl': 0o006300, 'aslb': 0o106300, 'mtps': 0o106400, 'mfpi': 0o006500,
          'mtpi': 0o006600, 'sxt': 0o006700, 'mfps': 0o106700, 'call': 0o004700}
BRANCH = {'br': 0o000400, 'bne': 0o001000, 'beq': 0o001400, 'bge': 0o002000,
          'blt': 0o002400, 'bgt': 0o003000, 'ble': 0o003400, 'bpl': 0o100000,
          'bmi': 0o100400, 'bhi': 0o101000, 'blos': 0o101400, 'bvc': 0o102000,
          'bvs': 0o102400, 'bcc': 0o103000, 'bhis': 0o103000, 'bcs': 0o103400,
          'blo': 0o103400}
NONE = {'halt': 0, 'wait': 1, 'rti': 2, 'bpt': 3, 'iot': 4, 'reset': 5,
        'rtt': 6, 'mfpt': 7, 'nop': 0o240, 'clc': 0o241, 'clv': 0o242,
        'clz': 0o244, 'cln': 0o250, 'ccc': 0o257, 'sec': 0o261, 'sev': 0o262,
        'sez': 0o264, 'sen': 0o270, 'scc': 0o277, 'return': 0o000207}
REGS = {'r%d' % i: i for i in range(8)}
REGS.update(sp=6, pc=7)


class Error(Exception):
    pass


class Asm:
    def __init__(self, defs):
        self.sym = dict(defs)
        self.macros = {}
        self.mem = {}
        self.lines = []
        self.npass = 1
        self.name = self.path = '<text>'

    # ------------------------------------------------------- expressions
    TOK = re.compile(r"\s*(?:(0x[0-9a-f]+)|\^x([0-9a-f]+)|\^b([01]+)|\^d(\d+)|"
                     r"(\d+\$)|(\d+)(\.?)|'(.)|\"(..)|([a-z_.$][a-z0-9_.$]*)|"
                     r"([-+*/&!<>]))", re.I | re.S)

    def expr(self, s):
        toks, pos, s = [], 0, s.strip()
        while pos < len(s):
            m = self.TOK.match(s, pos)
            if not m or m.end() == pos:
                raise Error('expression: ' + s)
            pos = m.end()
            g = m.groups()
            if g[0]:
                toks.append(int(g[0], 16))
            elif g[1]:
                toks.append(int(g[1], 16))
            elif g[2]:
                toks.append(int(g[2], 2))
            elif g[3]:
                toks.append(int(g[3]))
            elif g[4]:
                toks.append(self.value(self.scope + g[4]))
            elif g[5]:
                toks.append(int(g[5]) if g[6] else int(g[5], 8))
            elif g[7]:
                toks.append(ord(g[7]))
            elif g[8]:
                toks.append(ord(g[8][0]) | ord(g[8][1]) << 8)
            elif g[9]:
                toks.append(self.pc if g[9] == '.' else self.value(g[9].lower()))
            else:
                toks.append(g[10])
        self.t, self.i = toks, 0
        v = self.sums()
        if self.i != len(toks):
            raise Error('expression: ' + s)
        return v

    def value(self, name):
        if name in self.sym:
            return self.sym[name]
        if self.npass == 2:
            raise Error('undefined: ' + name)
        self.undef = True
        return 0

    def term(self):
        if self.i >= len(self.t):
            raise Error('expression ends early')
        t = self.t[self.i]
        self.i += 1
        if t == '-':
            return -self.term()
        if t == '+':
            return self.term()
        if t == '<':
            v = self.sums()
            if self.i >= len(self.t) or self.t[self.i] != '>':
                raise Error('> missing')
            self.i += 1
            return v
        if isinstance(t, str):
            raise Error('expression: ' + t)
        return t

    def sums(self):
        v = self.term()
        while self.i < len(self.t) and self.t[self.i] != '>':
            op = self.t[self.i]
            self.i += 1
            w = self.term()
            if op == '+':
                v += w
            elif op == '-':
                v -= w
            elif op == '*':
                v *= w
            elif op == '/':
                v = v // w if w else 0
            elif op == '&':
                v &= w
            elif op == '!':
                v |= w
            else:
                raise Error('operator ' + str(op))
        return v

    # ---------------------------------------------------------- operands
    def operand(self, s):
        """-> mode/register, extra word or None, that word relative to PC"""
        s = s.strip()
        low = s.lower()
        ind = 0
        if low.startswith('@'):
            ind, s = 1, s[1:].strip()
            low = s.lower()
        if low in REGS:
            return (REGS[low] | (0o10 if ind else 0), None, False)
        if s.startswith('#'):
            return ((0o37 if ind else 0o27), self.expr(s[1:]), False)
        m = re.fullmatch(r'-\(\s*(\w+)\s*\)', low)
        if m and m.group(1) in REGS:
            return ((0o50 if ind else 0o40) | REGS[m.group(1)], None, False)
        m = re.fullmatch(r'\(\s*(\w+)\s*\)(\+?)', low)
        if m and m.group(1) in REGS:
            r = REGS[m.group(1)]
            if m.group(2):
                return ((0o30 if ind else 0o20) | r, None, False)
            if ind:
                return (0o70 | r, 0, False)
            return (0o10 | r, None, False)
        m = re.fullmatch(r'(.*)\(\s*(\w+)\s*\)', s, re.S)
        if m and m.group(2).lower() in REGS:
            return ((0o70 if ind else 0o60) | REGS[m.group(2).lower()],
                    self.expr(m.group(1)), False)
        return ((0o77 if ind else 0o67), self.expr(s), True)

    @staticmethod
    def split(s):
        """the operands of a statement, split at commas"""
        out, cur, i, depth = [], '', 0, 0
        while i < len(s):
            c = s[i]
            if c == "'" and i + 1 < len(s):
                cur += s[i:i + 2]
                i += 2
                continue
            if c == '(' or c == '<':
                depth += 1
            elif c == ')' or c == '>':
                depth -= 1
            if c == ',' and depth == 0:
                out.append(cur.strip())
                cur = ''
            else:
                cur += c
            i += 1
        if cur.strip() or out:
            out.append(cur.strip())
        return out

    # -------------------------------------------------------- statements
    def byte(self, v):
        self.mem[self.pc & 0xFFFF] = v & 255
        self.pc += 1

    def word(self, v):
        if self.pc & 1:
            raise Error('odd address')
        self.byte(v)
        self.byte(v >> 8)

    def text(self, s):
        """/text/<15>/more/"""
        i, out = 0, []
        while i < len(s):
            if s[i] in ' \t':
                i += 1
            elif s[i] == '<':
                j = s.index('>', i)
                out.append(self.expr(s[i + 1:j]))
                i = j + 1
            else:
                j = s.index(s[i], i + 1)
                out += [ord(c) for c in s[i + 1:j]]
                i = j + 1
        return out

    def emit(self, op, *ops):
        """an instruction word and its operands' extra words"""
        self.word(op)
        for o in ops:
            if o[1] is not None:
                self.word(o[1] - (self.pc + 2) if o[2] else o[1])

    def statement(self, line):
        s = line
        while True:                             # labels
            m = re.match(r'\s*([A-Za-z_.$][\w.$]*|\d+\$)\s*:(?!:)', s)
            if not m:
                break
            name = m.group(1).lower()
            if name[0].isdigit():
                name = self.scope + name
            else:
                self.scope = name + ' '
            if self.npass == 1 and name in self.sym:
                raise Error('defined twice: ' + name)
            if self.npass == 2 and self.sym[name] != self.pc:
                raise Error('phase error: ' + name)
            self.sym[name] = self.pc
            s = s[m.end():]
        s = s.strip()
        if not s:
            return
        m = re.match(r'([A-Za-z_.$][\w.$]*)\s*=\s*(.*)', s, re.S)
        if m:
            v = self.expr(m.group(2))
            if m.group(1) == '.':
                self.pc = v
            else:
                self.sym[m.group(1).lower()] = v
            return
        m = re.match(r'(\.?\w+)\s*(.*)', s, re.S)
        if not m:
            raise Error('statement: ' + s)
        op, arg = m.group(1).lower(), m.group(2).strip()
        if op == '.word':
            for a in self.split(arg):
                self.word(self.expr(a) if a else 0)
        elif op == '.byte':
            for a in self.split(arg):
                self.byte(self.expr(a) if a else 0)
        elif op in ('.ascii', '.asciz'):
            for c in self.text(arg):
                self.byte(c)
            if op == '.asciz':
                self.byte(0)
        elif op == '.even':
            if self.pc & 1:
                self.byte(0)
        elif op in ('.blkb', '.blkw'):
            self.pc += self.expr(arg) * (2 if op == '.blkw' else 1)
        elif op in DOUBLE:
            a, b = self.split(arg)
            a, b = self.operand(a), self.operand(b)
            self.emit(DOUBLE[op] | a[0] << 6 | b[0], a, b)
        elif op in SINGLE:
            a = self.operand(arg)
            if op in ('jmp', 'call') and a[0] < 8:
                raise Error('register operand')
            self.emit(SINGLE[op] | a[0], a)
        elif op in BRANCH:
            d = (self.expr(arg) - (self.pc + 2)) // 2
            if self.npass == 2 and not -128 <= d <= 127:
                raise Error('branch too far: ' + arg)
            self.word(BRANCH[op] | d & 255)
        elif op == 'sob':
            a, b = self.split(arg)
            d = (self.pc + 2 - self.expr(b)) // 2
            if self.npass == 2 and not 0 <= d <= 63:
                raise Error('sob too far: ' + b)
            self.word(0o077000 | REGS[a.lower()] << 6 | d & 63)
        elif op == 'jsr':
            a, b = self.split(arg)
            b = self.operand(b)
            if b[0] < 8:
                raise Error('register operand')
            self.emit(0o004000 | REGS[a.lower()] << 6 | b[0], b)
        elif op == 'xor':
            a, b = self.split(arg)
            b = self.operand(b)
            self.emit(0o074000 | REGS[a.lower()] << 6 | b[0], b)
        elif op == 'rts':
            self.word(0o000200 | REGS[arg.lower()])
        elif op in ('emt', 'trap'):
            self.word((0o104000 if op == 'emt' else 0o104400) |
                      (self.expr(arg) if arg else 0) & 255)
        elif op in NONE:
            if arg:
                raise Error('operand: ' + arg)
            self.word(NONE[op])
        else:
            raise Error('unknown: ' + op)

    @staticmethod
    def uncomment(line):
        """without the comment: a ; that is not in a string or 'c"""
        m = re.match(r'(\s*(?:[\w.$]+:\s*)*\.asci[iz]\s*)(.*)', line, re.I)
        if m:
            i, s = 0, m.group(2)
            while i < len(s):
                if s[i] == ';':
                    return m.group(1) + s[:i]
                if s[i] == '<':
                    i = s.find('>', i) + 1 or len(s)
                elif s[i] in ' \t':
                    i += 1
                else:
                    i = s.find(s[i], i + 1) + 1 or len(s)
            return line
        i = 0
        while i < len(line):
            if line[i] == "'":
                i += 2
                continue
            if line[i] == ';':
                return line[:i]
            i += 1
        return line

    def expand(self, src, depth=0):
        """macros and .if, as (number, text) lines; run in each pass"""
        i, skip = 0, []
        while i < len(src):
            n, line = src[i]
            i += 1
            s = self.uncomment(line)
            w = s.split()
            key = w[0].lower() if w else ''
            if key == '.if':
                skip.append(bool(skip and skip[-1]) or
                            not self.expr(s.split(None, 1)[1]))
                continue
            if key == '.endc':
                skip.pop()
                continue
            if skip and skip[-1]:
                continue
            if key == '.macro':
                args = [a.lower() for a in re.split(r'[\s,]+', s.strip())[2:] if a]
                body = []
                while not src[i][1].strip().lower().startswith('.endm'):
                    body.append(src[i])
                    i += 1
                i += 1
                self.macros[w[1].lower()] = (args, body)
                continue
            m = re.match(r'(\s*(?:[A-Za-z_.$][\w.$]*:|\d+\$:)?)\s*([\w.$]+)\s*(.*)', s, re.S)
            if m and m.group(2).lower() in self.macros:
                if depth > 20:
                    raise Error('macros too deep')
                args, body = self.macros[m.group(2).lower()]
                vals = dict(zip(args, self.split(m.group(3)) + [''] * len(args)))
                if m.group(1).strip():
                    yield n, m.group(1), m.group(1)
                new = [(k, re.sub(r'\b(%s)\b' % '|'.join(args),
                                  lambda x: vals[x.group(1).lower()], t, flags=re.I)
                        if args else t) for k, t in body]
                yield from self.expand(new, depth + 1)
                continue
            yield n, s, line

    def lines_of(self, text, name=''):
        """the source, .include "file" (from this file's directory) in place"""
        for n, line in enumerate(text.split('\n'), 1):
            m = re.match(r'\s*\.include\s+"([^"]+)"', line, re.I)
            if m:
                f = os.path.join(os.path.dirname(self.path), m.group(1))
                with open(f) as g:
                    yield from self.lines_of(g.read(), m.group(1) + ':')
            else:
                yield (name + str(n), line)

    def assemble(self, text):
        src = list(self.lines_of(text))
        errors, size = [], []
        for self.npass in (1, 2):
            self.pc, self.scope, self.macros, self.lines = 0, '', {}, []
            self.mem = {}
            for n, s, line in self.expand(src):
                at = self.pc
                try:
                    self.undef = False
                    self.statement(s)
                except (Error, ValueError, KeyError, IndexError) as e:
                    errors.append('%s:%s: %s\n    %s' % (self.name, n, e, line.strip()))
                    if self.npass == 1:
                        break
                    self.pc = at + size[len(self.lines)]
                self.lines.append((n, at, self.pc, line))
            if errors:
                raise SystemExit('\n'.join(errors))
            size = [end - at for _, at, end, _ in self.lines]
        return self.mem

    def listing(self):
        out = []
        for n, at, end, line in self.lines:
            w = []
            a = at
            while a < end and len(w) < 3:
                if a & 1 or end - a < 2:
                    w.append('   %03o' % self.mem.get(a, 0))
                    a += 1
                else:
                    w.append('%06o' % (self.mem.get(a, 0) | self.mem.get(a + 1, 0) << 8))
                    a += 2
            out.append('%5s %06o %-20s  %s' % (n, at, ' '.join(w), line.rstrip()))
        out.append('')
        syms = sorted(k for k in self.sym if ' ' not in k)
        out += ['%-24s %06o' % (k, self.sym[k] & 0xFFFF) for k in syms]
        return '\n'.join(out) + '\n'


def assemble(text, name='<text>', defs=(), path=None):
    """-> bytes from address 0 to the last one used, and the assembler; path
    is the source's, for what it includes"""
    a = Asm(dict(defs))
    a.name = name
    a.path = path or name
    mem = a.assemble(text)
    top = (max(mem) + 2) & ~1 if mem else 0
    return bytes(mem.get(i, 0) for i in range(top)), a


def main():
    args, src, opt, defs = sys.argv[1:], None, {}, []
    while args:
        x = args.pop(0)
        if x in ('-o', '-l', '-b', '-w'):
            opt[x] = args.pop(0)
        elif x == '-D':
            k, _, v = args.pop(0).partition('=')
            defs.append((k.lower(), int(v or '1', 0)))
        else:
            src = x
    if not src:
        sys.exit(__doc__)
    with open(src) as f:
        code, a = assemble(f.read(), src, defs)
    size = int(opt.get('-w', 0)) * 2
    if size and len(code) > size:
        sys.exit('%s: %d bytes, more than %d' % (src, len(code), size))
    code = code.ljust(size, b'\0')
    if '-o' in opt:
        with open(opt['-o'], 'w') as f:
            for i in range(0, len(code), 2):
                f.write('%04X\n' % (code[i] | code[i + 1] << 8))
    if '-b' in opt:
        with open(opt['-b'], 'wb') as f:
            f.write(code)
    if '-l' in opt:
        with open(opt['-l'], 'w') as f:
            f.write(a.listing())
    print('%s: %d bytes' % (src, len(code)))


if __name__ == '__main__':
    main()
