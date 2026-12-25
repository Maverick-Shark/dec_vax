#!/usr/bin/env python3
"""tty.py - the program with the terminals of the VAX's DZ11 on MiSTer's Linux
(tools/net/decvax_tty.c), tried on this machine.

    python3 tests/net/tty.py [-v] [ARM BINARY]

faketty.c is the VAX, with something simple on each line, behind the
terminals' mailbox in a file; the telnet sessions are this script's. With an
ARM binary it is that one, under qemu-arm-static, that is tried.

Needs gcc.
"""
import os
import signal
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
PORT = 18600
IAC, DONT, DO, WONT, WILL, SB, BRK, SE = 255, 254, 253, 252, 251, 250, 243, 240
verbose = '-v' in sys.argv
arm = [a for a in sys.argv[1:] if a != '-v']
fails = 0


def check(what, good, more=''):
    global fails
    print('%-66s %s' % (what, 'ok' if good else 'FAIL' + (': ' + repr(more) if more != '' else '')))
    if not good:
        fails += 1


def wait(cond, t=4):
    end = time.time() + t
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.02)
    return False


class Telnet:
    """a session: what comes is kept as it is"""
    def __init__(self, port):
        self.s = socket.create_connection(('127.0.0.1', port), 5)
        self.got = b''
        self.over = False
        self.cut = False                # over, but not as it should

    def read(self, t=0.0):
        end = time.time() + t
        while not self.over:
            self.s.settimeout(max(0.01, end - time.time()))
            try:
                d = self.s.recv(65536)
            except (socket.timeout, TimeoutError):
                break
            except ConnectionError:
                self.cut = True
                d = b''
            if not d:
                self.over = True
            self.got += d
            if time.time() >= end:
                break
        return self.got

    def until(self, what, t=4):
        end = time.time() + t
        while what not in self.got and not self.over and time.time() < end:
            self.read(0.05)
        return what in self.got

    def send(self, b):
        self.s.sendall(b)

    def ask(self, b, answer, t=4):
        self.got = b''
        self.send(b)
        return self.until(answer, t)

    def close(self):
        self.s.close()


def main():
    global fails
    with tempfile.TemporaryDirectory() as tmp:
        mb, log = os.path.join(tmp, 'mb'), os.path.join(tmp, 'log')
        subprocess.run(['gcc', '-O2', '-o', tmp + '/faketty', HERE + '/faketty.c'], check=True)
        if arm:
            prog = ['qemu-arm-static', os.path.abspath(arm[0])]
        else:
            subprocess.run(['gcc', '-O2', '-o', tmp + '/decvax_tty', ROOT + '/tools/net/decvax_tty.c'], check=True)
            prog = [tmp + '/decvax_tty']
        with open(mb, 'wb') as f:
            f.truncate(0x20000)
        args = prog + ['-m', mb, '-p', str(PORT), '-a', '127.0.0.1']
        p = subprocess.Popen(args + (['-v'] if verbose else []), stdout=open(log, 'w'), stderr=subprocess.STDOUT)
        text = lambda: open(log).read()
        modem = lambda: open(mb, 'rb').read()[0x10038:0x1003A]

        def refused():
            try:
                Telnet(PORT).close()
                return False
            except OSError:
                return True
        vax = None
        try:
            check('no VAX, no port', wait(lambda: 'waiting' in text()) and refused(), text())
            vax = subprocess.Popen([tmp + '/faketty', mb])
            check('the VAX is there', wait(lambda: 'telnet to port' in text()), text())

            # a session, on the first line that is free
            a = Telnet(PORT)
            check('the first line', a.until(b'line 1 of the DZ11') and a.until(b'\r\n\r\n'), a.got)
            check('the VAX echoes, a character at a time',
                  a.got.startswith(bytes([IAC, WILL, 1, IAC, WILL, 3, IAC, DO, 3])), a.got)
            check('its carrier', wait(lambda: modem() == b'\x02\x00'), modem())
            check('typed, and back', a.ask(b'hello', b'hello'), a.got)
            check('the return key (CR NUL)', a.ask(b'x\r\0y', b'x\r\0y'), a.got)
            check('the return key (CR LF)', a.ask(b'x\r\ny', b'x\r\0y'), a.got)
            check('one return for each', a.ask(b'\x01\r\n.', b'\r\0' * 7 + b'.'), a.got)
            check('a line feed after a return stays so', a.ask(b'\r\0\nz', b'\r\nz'), a.got)
            check('character 255, both ways', a.ask(b'<' + bytes([IAC, IAC]) + b'>', b'<' + bytes([IAC, IAC]) + b'>'), a.got)

            # the options
            check('others are refused', a.ask(bytes([IAC, WILL, 24, IAC, DO, 31]), bytes([IAC, DONT, 24, IAC, WONT, 31])), a.got)
            a.got = b''
            a.send(bytes([IAC, DO, 1, IAC, DO, 3, IAC, WILL, 3]) + b'q')
            a.until(b'q')
            a.read(0.2)
            check('what is on already gets no answer', a.got == b'q', a.got)
            a.send(bytes([IAC, SB, 24, 1, 2, IAC, IAC, 3, IAC, SE]))
            check('a suboption is not typed', a.ask(b'r', b'r') and a.got == b'r', a.got)
            check('binary', a.ask(bytes([IAC, DO, 0, IAC, WILL, 0]), bytes([IAC, WILL, 0, IAC, DO, 0])), a.got)
            check('  a return is a return', a.ask(b'x\r\ny\rz', b'x\r\ny\rz') and a.got == b'x\r\ny\rz', a.got)
            check('  and not any more', a.ask(bytes([IAC, DONT, 0, IAC, WONT, 0]), bytes([IAC, WONT, 0, IAC, DONT, 0])), a.got)
            check('a break', a.ask(bytes([IAC, BRK]), b'<BREAK>'), a.got)

            # the lines
            b = Telnet(PORT)
            check('another: the next line', b.until(b'line 2 of'), b.got)
            c = Telnet(PORT + 3)
            check('port +3: line 3', c.until(b'line 3 of'), c.got)
            check('three carriers', wait(lambda: modem() == b'\x0e\x00'), modem())
            d = Telnet(PORT + 3)
            d.send(b'x')
            check('a line in use', d.until(b'Line 3 is in use'), d.got)
            check('  and that can be read', (d.read(1), d.over)[1] is False)
            check('each its own', b.ask(b'bbb', b'bbb') and c.ask(b'ccc', b'ccc') and a.ask(b'aaa', b'aaa'))
            b.close()
            check('one goes, and its carrier', wait(lambda: modem() == b'\x0a\x00'), modem())
            b = Telnet(PORT + 2)
            check('and its line is free', b.until(b'line 2 of'), b.got)
            check('  with its carrier after a rest', wait(lambda: modem() == b'\x0e\x00', 7), modem())

            # a line with modem control: the VAX waits for the carrier
            line4 = lambda: open(mb, 'rb').read()[0x10030] >> 4 & 1
            e = Telnet(PORT + 4)
            check('a line with modem control: the carrier', e.until(b'CONNECT\r\n') and
                  wait(lambda: modem() == b'\x1e\x00'), (e.got, modem()))
            check('  the VAX hangs up, after its last words', e.ask(b'\x04', b'logged out') and
                  wait(lambda: (e.read(0.05), e.over)[1]), e.got)
            check('  the carrier goes', wait(lambda: modem() == b'\x0e\x00') and not line4(), modem())
            e = Telnet(PORT + 4)
            e.send(b'early')
            check('  a session at once: no carrier while DTR is off', wait(lambda: modem()[0] & 0x10, 7) and line4())
            check('  and nothing typed before it', e.until(b'CONNECT\r\n') and e.until(b'early'), e.got)
            e.close()
            e = Telnet(PORT + 4)
            check('  we hang up, and call again: the VAX has seen it', wait(lambda: not line4(), 5) and
                  e.until(b'CONNECT\r\n', 9), e.got)
            e.close()
            wait(lambda: modem() == b'\x0e\x00')
            g = Telnet(PORT + 6)
            check('a line that is closed: it says so', g.until(b'does not listen to it now'), g.got)
            g.close()
            h = Telnet(PORT + 7)
            check('a line whose DTR is never on works too', h.until(b'\r\n\r\n') and h.ask(b'local', b'local'), h.got)
            h.close()

            # as much as there is
            paste = bytes(33 + i * 7 % 90 for i in range(20000))
            a.got = b''
            a.send(paste)
            check('20000 characters typed at once come back',
                  wait(lambda: len(a.read(0.05)) >= len(paste), 30) and a.got == paste, len(a.got))
            check('XOFF from the VAX: typed later', a.ask(b'\x05', b'x', 0.1) is False and
                  a.ask(b'late', b'late', 0.2) is False and a.until(b'late', 2) and b'\x13' not in a.got, a.got)
            big = b''.join(bytes(97 + i % 26 for i in range(78)) + b'\r\n' for _ in range(2500))
            b.s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
            b.got = b''
            b.send(b'\x02')
            time.sleep(4)                       # it does not read; the VAX waits
            check('a session that does not read: all of it, later',
                  wait(lambda: len(b.read(0.05)) >= len(big), 30) and b.got == big, len(b.got))
            check('  and the line works', b.ask(b'after', b'after'), b.got[-100:])

            # the VAX goes, and comes back
            vax.send_signal(signal.SIGUSR1)     # it closes the lines
            check('the VAX closes the lines: hung up', wait(lambda: (a.read(0.05), a.over)[1]) and
                  wait(lambda: (b.read(0.05), b.over)[1]), text())
            time.sleep(0.2)
            i, j, l = Telnet(PORT), Telnet(PORT), Telnet(PORT)
            check('no line is open: they wait', i.until(b'Waiting for one') and j.until(b'Waiting for one') and
                  l.until(b'Waiting for one'), i.got)
            i.send(b'too soon\r\0\xff\xf3')
            l.close()
            check('  as long as it takes', (i.read(2), i.over)[1] is False and b'line' not in i.got.split(b'one...')[1])
            vax.send_signal(signal.SIGUSR1)
            check('open again: a line that has been free for longer', i.until(b'line 4 of') or
                  i.until(b'line 7 of'), i.got)
            check('  and another for the other', j.until(b' of the DZ11') and j.got[-90:] != i.got[-90:], j.got)
            check('  where the VAX answers', i.ask(b'hello', b'hello', 9), i.got)
            check('  and what was typed too soon is gone', b'soon' not in i.got and b'BREAK' not in i.got, i.got)
            check('  nobody waits any more', 'waited, gone' in text() and text().count('waits, no line') == 3, text())
            i.close()
            j.close()
            a = Telnet(PORT + 1)
            check('  and line 1', a.until(b'line 1 of') and a.ask(b'on', b'on', 9), a.got)
            check('the session that got no line: over, a while later',
                  wait(lambda: (d.read(0.05), d.over)[1], 12) and not d.cut)
            vax.kill()
            vax.wait()
            check('another core loaded', wait(lambda: (a.read(0.05), a.over)[1]) and refused(), text())
            vax = subprocess.Popen([tmp + '/faketty', mb])
            check('this one again', wait(lambda: text().count('telnet to port') == 2), text())
            a = Telnet(PORT + 1)
            check('  and a session', a.until(b'line 1 of') and a.ask(b'again', b'again'), a.got)
            r = subprocess.run(args, capture_output=True, text=True)
            check('only one at a time', 'already running' in r.stdout, r.stdout)
            r = subprocess.run(prog + ['-k'], capture_output=True, text=True)
            check('stopped with -k', 'stopped' in r.stdout and wait(lambda: p.poll() == 0), r.stdout)
            check('  the session over, no carrier left', wait(lambda: (a.read(0.05), a.over)[1]) and modem() == b'\0\0', modem())
        finally:
            for x in (vax, p):
                if x and x.poll() is None:
                    x.kill()
        if verbose or fails:
            print(text())
    print('%d failed' % fails)
    return fails != 0


if __name__ == '__main__':
    sys.exit(main())
