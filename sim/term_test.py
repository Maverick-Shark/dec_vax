#!/usr/bin/env python3
"""
term_test.py - compares vt_term (Verilator, obj_unit/Vunit_top) against the
pyte VT100 emulator on deterministic and random byte streams.
Run from sim/:  python3 term_test.py [n_random]
Requires: pip install pyte
"""
import os
import random
import subprocess
import sys
import tempfile

import copy

import pyte
from pyte import charsets as cs
from pyte import modes as mo
from pyte.screens import Margins, Savepoint

# the terminal's font is read from the project's root
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UNIT = os.path.join(ROOT, 'sim/obj_unit/Vunit_top')

ESC = '\x1b'
COLS, ROWS = 80, 30


# genuine VT100 DEC Special Graphics: only 5Fh-7Eh are replaced (pyte adds
# xterm extras such as '+' ',' '-' '.' '0')
_GFX = [0x00A0, 0x25C6, 0x2592, 0x2409, 0x240C, 0x240D, 0x240A, 0x00B0,
        0x00B1, 0x2424, 0x240B, 0x2518, 0x2510, 0x250C, 0x2514, 0x253C,
        0x23BA, 0x23BB, 0x2500, 0x23BC, 0x23BD, 0x251C, 0x2524, 0x2534,
        0x252C, 0x2502, 0x2264, 0x2265, 0x03C0, 0x2260, 0x00A3, 0x00B7]
pyte.charsets.MAPS['0'] = ''.join(chr(_GFX[i - 0x5F]) if 0x5F <= i <= 0x7E else chr(i)
                                  for i in range(256))


class VT100Screen(pyte.Screen):
    """pyte with genuine VT100 details: the pending-wrap cursor sits on the
    last column for movements and erases, DECRC does not pop the saved state
    and, with nothing saved, homes the cursor with normal rendition. And with
    a scrolling region as DEC's VT100 has it (VT100 User Guide): ESC [ A and
    ESC [ B stop at the margin only when the cursor starts inside the region
    (pyte: always), so LF and RI below or above it go on to the screen's
    edge; in origin mode a position past the region stays at its margin
    (pyte: ignored); ESC [ r with a parameter missing takes line 1 or the
    last line (pyte: the current margin) and homes the cursor; DECSC saves
    no modes (pyte: DECOM and DECAWM). Insert and delete line move blank
    lines too (pyte keeps the old text where a never written line should
    come in)."""

    def _limits(self):
        return self.margins or Margins(0, self.lines - 1)

    def _unwrap(self):
        if self.cursor.x == self.columns:
            self.cursor.x = self.columns - 1

    def cursor_up(self, count=None):
        self._unwrap()
        top, _ = self._limits()
        lim = top if self.cursor.y >= top else 0
        self.cursor.y = max(self.cursor.y - (count or 1), lim)

    def cursor_down(self, count=None):
        self._unwrap()
        _, bottom = self._limits()
        lim = bottom if self.cursor.y <= bottom else self.lines - 1
        self.cursor.y = min(self.cursor.y + (count or 1), lim)

    def cursor_position(self, line=None, column=None):
        if self.margins is not None and mo.DECOM in self.mode:
            self.cursor.y = min((line or 1) - 1 + self.margins.top, self.margins.bottom)
            self.cursor.x = (column or 1) - 1
            self.ensure_hbounds()
            return
        super().cursor_position(line, column)

    def set_margins(self, top=None, bottom=None):
        top, bottom = top or 1, bottom or self.lines
        if top == 1 and bottom >= self.lines:
            self.margins = None
            self.cursor_position()
            return
        super().set_margins(top, bottom)

    def save_cursor(self):
        self.savepoints.append(Savepoint(copy.copy(self.cursor), self.g0_charset,
                                         self.g1_charset, self.charset, False, False))

    # pyte leaves a line as it was when the line that should move into it
    # was never written (not in its buffer); a moved blank line is blank
    def insert_lines(self, count=None):
        count = count or 1
        top, bottom = self._limits()
        if top <= self.cursor.y <= bottom:
            for y in range(bottom, self.cursor.y - 1, -1):
                src = y - count
                if src >= self.cursor.y and src in self.buffer:
                    self.buffer[y] = self.buffer.pop(src)
                else:
                    self.buffer.pop(y, None)
            self.carriage_return()

    def delete_lines(self, count=None):
        count = count or 1
        top, bottom = self._limits()
        if top <= self.cursor.y <= bottom:
            for y in range(self.cursor.y, bottom + 1):
                src = y + count
                if src <= bottom and src in self.buffer:
                    self.buffer[y] = self.buffer.pop(src)
                else:
                    self.buffer.pop(y, None)
            self.carriage_return()

    def cursor_forward(self, count=None):
        self._unwrap(); super().cursor_forward(count)

    def index(self):
        self._unwrap(); super().index()

    def reverse_index(self):
        self._unwrap(); super().reverse_index()

    def erase_in_line(self, how=0, private=False):
        x = self.cursor.x
        self._unwrap(); super().erase_in_line(how, private); self.cursor.x = x

    def erase_in_display(self, how=0, *args, **kwargs):
        x = self.cursor.x
        self._unwrap(); super().erase_in_display(how, *args, **kwargs); self.cursor.x = x

    def restore_cursor(self):
        if self.savepoints:
            sp = self.savepoints[-1]
            self.g0_charset, self.g1_charset = sp.g0_charset, sp.g1_charset
            self.charset = sp.charset
            self.cursor = copy.copy(sp.cursor)
            self.ensure_hbounds()
            self.ensure_vbounds()
        else:
            self.cursor.attrs = self.default_char
            self.g0_charset = self.g1_charset = cs.LAT1_MAP
            self.charset = 0
            self.cursor.x = self.cursor.y = 0


def reference(data):
    # pyte treats NEL (ESC E) as a bare LF; a VT100 does CR+LF
    data = data.replace(ESC + 'E', '\r' + ESC + 'D')
    scr = VT100Screen(COLS, ROWS)
    st = pyte.Stream(scr)
    st.use_utf8 = False        # so ESC ( 0 / SO / SI take effect (VT100 behaviour)
    st.feed(data)
    text = [''.join(scr.buffer[r][c].data for c in range(COLS)) for r in range(ROWS)]
    # attributes of blank cells are not compared: pyte erases with the current
    # rendition (xterm BCE), a VT100 erases to normal rendition
    attr = [''.join('.' if scr.buffer[r][c].data in ' \xa0' else
                    '.rbx'[(scr.buffer[r][c].bold << 1) | scr.buffer[r][c].reverse]
                    for c in range(COLS)) for r in range(ROWS)]
    return text, attr, (scr.cursor.y, scr.cursor.x)


def dut(data):
    with tempfile.NamedTemporaryFile(suffix='.bin', delete=False) as f:
        f.write(data.encode('latin-1'))
        fn = f.name
    out = subprocess.run([UNIT, 'term', fn], capture_output=True, cwd=ROOT).stdout.decode('utf-8')
    lines = out.split('\n')
    text, attr = lines[:ROWS], lines[ROWS:2 * ROWS]
    cur = lines[2 * ROWS].split()
    return text, attr, (int(cur[1]), int(cur[2]), int(cur[4]))


def compare(name, data):
    rt, ra, rc = reference(data)
    # pyte uses ' ' for erased cells and '\xa0'-like for DEC blank; normalise
    norm = lambda s: s.replace('\xa0', ' ')
    dt, da, dc = dut(data)
    da = [''.join('.' if dt[r][c] in ' \xa0' else da[r][c] for c in range(COLS)) for r in range(ROWS)]
    ok = True
    for r in range(ROWS):
        if norm(rt[r]) != norm(dt[r]) or ra[r] != da[r]:
            if ok:
                print('--- %s: first mismatch at row %d' % (name, r))
            print('ref |%s|\n    |%s|\ndut |%s|\n    |%s|' % (rt[r], ra[r], dt[r], da[r]))
            ok = False
            break
    # pyte keeps x == COLS while a wrap is pending; ours keeps col 79 + flag
    ry, rx = rc
    dy, dx, wrap = dc
    if ok and not (ry == dy and (rx == dx or (rx == COLS and dx == COLS - 1 and wrap))):
        print('--- %s: cursor ref %s dut %s' % (name, rc, dc))
        ok = False
    print('%-28s %s' % (name, 'OK' if ok else 'FAIL'))
    return ok


def deterministic():
    tests = {}
    tests['scroll 45 lines'] = ''.join('LINE %02d\r\n' % i for i in range(45))
    tests['autowrap'] = 'A' * 79 + 'B' + 'C' + '\r\n' + 'x' * 200
    tests['wrap at bottom'] = '\r\n' * 29 + 'W' * 85
    tests['cursor moves'] = (ESC + '[10;20HX' + ESC + '[3AU' + ESC + '[2BD' + ESC + '[5CR' +
                             ESC + '[7DL' + ESC + '[HH' + ESC + '[99;99HZ')
    tests['erase display'] = ('#' * 2400 + ESC + '[15;40H' + ESC + '[0J' + ESC + '[5;10H' +
                              ESC + '[1J' + ESC + '[20;1HZ')
    tests['erase line'] = ('-' * 2400 + ESC + '[3;10H' + ESC + '[K' + ESC + '[4;10H' + ESC + '[1K' +
                           ESC + '[5;10H' + ESC + '[2K')
    tests['clear screen'] = 'junk\r\nmore' + ESC + '[2J' + ESC + '[Hclean'
    tests['tabs bs'] = 'a\tb\tc\x08\x08X\r\n' + 'z' * 70 + '\t\tE'
    tests['index rev index'] = ('top\r\n' + ESC + 'M' + ESC + 'Mabove' + ESC + '[30;1H' +
                                ESC + 'Dbelow' + ESC + 'Enext')
    tests['save restore'] = 'hello' + ESC + '7' + ESC + '[10;10Hfar' + ESC + '8' + 'back'
    tests['sgr'] = (ESC + '[1mBOLD' + ESC + '[0m ' + ESC + '[7mREV' + ESC + '[m ' +
                    ESC + '[1;7mBOTH' + ESC + '[22mrev' + ESC + '[27mnone')
    tests['dec graphics'] = (ESC + '(0lqqk\r\nx  x\r\nmqqj' + ESC + '(B abc' +
                             ESC + ')0\x0eaf`\x0f ok')
    tests['latin1'] = 'Espa\xf1a \xbfqu\xe9? \xa1s\xed! \xe7\xc7\xba\xaa'
    tests['bel and nul'] = 'a\x07b\x00c\x7fd'
    fill = ''.join('ROW %02d %s\r\n' % (i, chr(65 + i % 26) * 60) for i in range(29)) + 'LAST'
    tests['region scroll'] = (fill + ESC + '[5;12r' + ESC + '[12;1H' + 'one\r\ntwo\r\nthree' +
                              ESC + '[5;1H' + ESC + 'M' + ESC + 'Mup' + ESC + '[r' + 'home')
    tests['region bounds'] = (fill + ESC + '[10;20r' + ESC + '[15;5H' + ESC + '[20A' + 'T' +
                              ESC + '[25B' + 'B' + ESC + '[25;5H' + ESC + '[20A' + 'U' +
                              ESC + '[5;9H' + ESC + '[20B' + 'D' + ESC + '[30;1H\n\nx' +
                              ESC + '[1;1H' + ESC + 'M' + ESC + 'My')
    tests['origin mode'] = (fill + ESC + '[8;16r' + ESC + '[?6h' + 'o' + ESC + '[3;4Hp' +
                            ESC + '[40;4Hq' + ESC + '[1;1H' + ESC + 'M' + 'r' +
                            ESC + '[?6l' + 's' + ESC + '[3;4Ht' + ESC + '[r')
    tests['region default bottom'] = (fill + ESC + '[20r' + ESC + '[30;1H\nb' + ESC + '[;10r' +
                                      ESC + '[10;1H\n\nc' + ESC + '[r' + ESC + '[2;2r' + 'd')
    tests['insert delete line'] = (fill + ESC + '[5;20r' + ESC + '[10;7H' + ESC + '[2L' + 'ins' +
                                   ESC + '[12;3H' + ESC + '[3M' + 'del' + ESC + '[19;1H' +
                                   ESC + '[9L' + ESC + '[2;1H' + ESC + '[L' + ESC + '[r' +
                                   ESC + '[3;1H' + ESC + '[40M' + ESC + '[29;1H' + ESC + '[L')
    tests['autowrap off'] = ('A' * 85 + ESC + '[?7l' + '\r\n' + 'B' * 85 + 'Z' + ESC + '[?7h' +
                             'C' + '\r\n' + 'D' * 80 + ESC + '[?7l' + 'E' + ESC + '[?7h' + 'F')
    tests['tab stops'] = ('a\tb' + ESC + '[3g' + '\tc\r' + ESC + '[5C' + ESC + 'H' + ESC + '[20C' +
                          ESC + 'H\r\td\te\tf\r' + ESC + '[5C' + ESC + '[g\r\tg\r\n\th' +
                          ESC + 'c' + 'i\tj')
    tests['save restore modes'] = (ESC + '[5;10r' + ESC + '[?6h' + ESC + '[3;3H' + ESC + '7' +
                                   ESC + '[?6l' + ESC + '[1;1H' + ESC + '8' + 'k' + ESC + '[r' + 'l')
    return tests


def reports():
    """The reports a VT100 sends back: device attributes for ESC [ c,
    ESC [ 0 c and ESC Z (not for a secondary request, ESC [ > c), status
    for ESC [ 5 n, the cursor position for ESC [ 6 n (one- and two-digit
    rows and columns; not ESC [ ? 6 n)."""
    data = ('abc' + ESC + '[c' + ESC + '\\' + ESC + 'Z' + ESC + '[0c' + ESC + '[>c' +
            ESC + '[5n\r\n\n\n' + ESC + '[12;34H' + ESC + '[6n' + ESC + '[3;7H' +
            ESC + '[6n' + ESC + '[30;80H' + ESC + '[6n' + ESC + '[?6n' +
            ESC + '[5;20r' + ESC + '[?6h' + ESC + '[3;7H' + ESC + '[6n' + ESC + '[?6l' +
            ESC + '[r')
    want = ([ESC + '[?1;0c'] * 3 + [ESC + '[0n', ESC + '[12;34R', ESC + '[3;7R',
                                    ESC + '[30;80R', ESC + '[3;7R'])
    with tempfile.NamedTemporaryFile(suffix='.bin', delete=False) as f:
        f.write(data.encode('latin-1'))
        fn = f.name
    out = subprocess.run([UNIT, 'term', fn], capture_output=True, cwd=ROOT).stdout.decode('utf-8')
    got = out.split('answers:')[1].split('\n')[0].split()
    got = ''.join(ESC if a == 'ESC' else a for a in got)
    ok = got == ''.join(want)
    print('%-28s %s' % ('reports', 'OK' if ok else 'FAIL: %r' % got))
    return ok


def keys():
    """The keyboard with the terminal's modes: cursor keys ESC [ A or, after
    ESC [ ? 1 h, ESC O A; the keypad digits and operators, or after ESC =
    the VT100 keypad (ESC O p..y, n, M, m, l; NumLock / * as PF1-PF3); ESC
    [ ? 1 l, ESC > and ESC c take them back."""
    ev = [(0x75, 1), (0x73, 0), (0x77, 0), (0x4A, 1), (0x7C, 0), (0x7B, 0), (0x79, 0),
          (0x5A, 1), (0x71, 0), (0x70, 0)]
    lines = ''.join('%x 1 %d\n%x 0 %d\n' % (c, e, c, e) for c, e in ev)
    with tempfile.NamedTemporaryFile('w', suffix='.txt', delete=False) as f:
        f.write(lines)
        kf = f.name
    normal = '1B 5B 41 35 2F 2A 2D 2B 0D 2E 30'
    app = '1B 4F 41 1B 4F 75 1B 4F 50 1B 4F 51 1B 4F 52 1B 4F 6D 1B 4F 6C 1B 4F 4D 1B 4F 6E 1B 4F 70'
    ok = True
    for modes, want in (('', normal), (ESC + '[?1h' + ESC + '=', app),
                        (ESC + '[?1h' + ESC + '=' + ESC + '[?1l' + ESC + '>', normal),
                        (ESC + '[?1h' + ESC + '=' + ESC + 'c', normal)):
        with tempfile.NamedTemporaryFile(suffix='.bin', delete=False) as f:
            f.write(modes.encode('latin-1') or b'\0')
            bf = f.name
        out = subprocess.run([UNIT, 'kbd', kf, 'us', bf],
                             capture_output=True, cwd=ROOT).stdout.decode().split()
        if ' '.join(out) != want:
            print('keys after %r: %s, want %s' % (modes, ' '.join(out), want))
            ok = False
    print('%-28s %s' % ('keys and modes', 'OK' if ok else 'FAIL'))
    return ok


def random_stream(seed, n=3000):
    rnd = random.Random(seed)
    parts = []
    seqs = [lambda: ESC + '[%d;%dH' % (rnd.randint(0, 35), rnd.randint(0, 90)),
            lambda: ESC + '[%dA' % rnd.randint(0, 40), lambda: ESC + '[%dB' % rnd.randint(0, 40),
            lambda: ESC + '[%dC' % rnd.randint(0, 90), lambda: ESC + '[%dD' % rnd.randint(0, 90),
            lambda: ESC + '[%dJ' % rnd.randint(0, 2), lambda: ESC + '[%dK' % rnd.randint(0, 2),
            lambda: ESC + '[%dm' % rnd.choice([0, 1, 7, 22, 27]),
            lambda: ESC + rnd.choice('DEM78'), lambda: rnd.choice(['\r', '\n', '\t', '\x08', '\r\n']),
            lambda: ESC + '(' + rnd.choice('0B'),
            lambda: ESC + '[%d;%dr' % (rnd.randint(0, 32), rnd.randint(0, 32)),
            lambda: ESC + '[r', lambda: ESC + '[?6' + rnd.choice('hl'),
            lambda: ESC + '[?7' + rnd.choice('hl'),
            lambda: ESC + '[%d%s' % (rnd.randint(0, 12), rnd.choice('LM')),
            lambda: ESC + 'H', lambda: ESC + '[%dg' % rnd.choice([0, 3])]
    total = 0
    while total < n:
        if rnd.random() < 0.25:
            s = rnd.choice(seqs)()
        else:
            s = ''.join(chr(rnd.randint(0x20, 0x7E)) for _ in range(rnd.randint(1, 120)))
        parts.append(s)
        total += len(s)
    return ''.join(parts)


def main():
    nrand = int(sys.argv[1]) if len(sys.argv) > 1 else 10
    ok = True
    for name, data in deterministic().items():
        ok &= compare(name, data)
    ok &= reports()
    ok &= keys()
    for i in range(nrand):
        ok &= compare('random seed %d' % i, random_stream(i))
    print('ALL PASS' if ok else 'SOME FAILURES')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
