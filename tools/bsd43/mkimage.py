#!/usr/bin/env python3
"""mkimage.py - an RP07 disk image with 4.3BSD that boots on the core, made
from the 4.3BSD distribution, with the reference simulator's VAX 8600 doing
the installation:

    python3 tools/bsd43/mkimage.py DIST 43bsd-rp07.dsk [--boot DIR]

DIST holds the nine files of the 4.3BSD distribution tape as The Unix
Heritage Society keeps them (www.tuhs.org, Archive/Distributions/UCB/4BSD/
4.3BSD): stand, miniroot, rootdump, srcsys.tar, usr.tar, vfont.tar, src.tar,
new.tar and ingres.tar, gzipped or not. They go on a tape image in that
order, with the record sizes of the original tape (512 bytes for stand,
10240 for the rest), and the installation is the one in "Installing and
Operating 4.3BSD on the VAX":

1. /sys/consolerl/boot (in srcsys.tar: the /boot that 4.3BSD puts on the
   8600's console RL02) is loaded at 0 and started at 2, with R10 and R11
   set as the console's command files set them, and boots the miniroot from
   RP07 unit 1. The miniroot's xtr makes the root file system on unit 0
   (hp0a) and restores the root dump from the tape.
2. Single user on the new root: /usr (hp0h) from usr.tar, /usr/sys from
   srcsys.tar, /usr/lib/vfont from vfont.tar, /usr/src (hp0g) from src.tar
   and new.tar (/usr/src/new), /usr/ingres from ingres.tar. For the core:
   /etc/fstab for the RP07 (hp0a /, hp0h /usr, hp0g /usr/src), the DZ11's
   device files (MAKEDEV dz0) and a getty on its line 0 only, tty00 (the
   MiSTer UART; lines 1-7 have nothing at the other end): tty01-tty07 off
   in /etc/ttys, the original kept in /etc/ttys.orig.

Then the image boots on the reference simulator again with only what the
core has - the RH780 with two RP07s, the DW780 with a DZ11 on its Unibus -
multi-user to the login prompt; root logs in and halts it (--no-check
leaves that out). --boot DIR also writes the core's boot programs there
(mkboot43.py): boot43.bin (multi-user), boot43_single.bin (single user)
and boot43_ask.bin (/boot asks for the file to boot).

Needs the reference simulator's VAX 8600 (REFSIM; by default
../open-simh/BIN/vax8600 next to this repository) and pexpect. About a
minute. The way through the installation is Akio Itoh's, from make43.sh in
his Arty S7 port (itoh5588/dec_vax, branch arty-s7), after the Computer
History Wiki's "Installing 4.3 BSD on SIMH". 4.3BSD comes under the
University of California's licence and, for its AT&T parts, Caldera's
licence for ancient UNIX; the image is made from your copy of it.
"""
import argparse
import gzip
import importlib.util
import io
import os
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
REFSIM = os.environ.get('REFSIM', os.path.join(ROOT, '..', 'open-simh', 'BIN', 'vax8600'))

# the console handling of tools/netbsd/mkimage.py
_spec = importlib.util.spec_from_file_location(
    'nbmkimage', os.path.join(HERE, '..', 'netbsd', 'mkimage.py'))
_nb = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_nb)
Console = _nb.Console
PROMPT = _nb.PROMPT

TAPE = [('stand', 512), ('miniroot', 10240), ('rootdump', 10240),
        ('srcsys.tar', 10240), ('usr.tar', 10240), ('vfont.tar', 10240),
        ('src.tar', 10240), ('new.tar', 10240), ('ingres.tar', 10240)]
RP07_BYTES = 516096000
OFF = ('rl', 'hk', 'ry', 'lpt', 'ts', 'tq', 'rq', 'cr')
FSTAB = ['/dev/hp0a:/:rw:1:1', '/dev/hp0h:/usr:rw:1:2', '/dev/hp0g:/usr/src:rw:1:3']


def read_dist(dist, name):
    for n in (name, name + '.gz'):
        p = os.path.join(dist, n)
        if os.path.exists(p):
            return gzip.open(p).read() if n.endswith('.gz') else open(p, 'rb').read()
    sys.exit('%s: no %s or %s.gz' % (dist, name, name))


def make_tape(files, path):
    """The distribution tape as a tape image: each record as its length
    (4 bytes, little endian), the data (padded to even) and the length
    again; a tape mark (length 0) after each file, two at the end."""
    with open(path, 'wb') as t:
        for name, rec in TAPE:
            d = files[name]
            for i in range(0, len(d), rec):
                r = d[i:i + rec]
                n = struct.pack('<I', len(r))
                t.write(n + r + (b'\0' if len(r) & 1 else b'') + n)
            t.write(struct.pack('<I', 0))
        t.write(struct.pack('<I', 0) + struct.pack('<I', 0xFFFFFFFF))


def console_boot(srcsys):
    """/sys/consolerl/boot from srcsys.tar: /boot's text and data, raw."""
    with tarfile.open(fileobj=io.BytesIO(srcsys)) as t:
        return t.extractfile('./consolerl/boot').read()


def vax(work, name, rp0, boot, r10, r11, rp1=None, tape=None, new=False):
    """The reference 8600 with /boot loaded at 0 and started at 2."""
    ini = os.path.join(work, name + '.ini')
    with open(ini, 'w') as f:
        f.write('set cpu 32m\nset rp0 noautosize\nset rp0 rp07\n'
                'attach %srp0 %s\nset rp1 noautosize\nset rp1 rp07\n'
                % ('-n ' if new else '', rp0))
        if rp1:
            f.write('attach rp1 %s\n' % rp1)
        for u in range(2, 8):
            f.write('set rp%d disable\n' % u)
        f.write('attach -r tu0 %s\n' % tape if tape else 'set tu disable\n')
        for dev in OFF:
            f.write('set %s disable\n' % dev)
        f.write('set dz lines=8\n')       # one DZ11, the core's
        f.write('set tto 7b\nset console notelnet\nload -o %s 0\n'
                'deposit r10 %X\ndeposit r11 %X\ngo 2\n' % (boot, r10, r11))
    return Console(REFSIM, ini, work, os.path.join(work, name + '.log'))


def stop(s):
    """Stop the simulator (^E) and leave it."""
    s.send('\x05')
    s.wait(r'sim> ', 60)
    s.send('quit\r')
    s.pump(2)


def single_user(s):
    s.wait(r'\n# ', 600)
    s.shell()


def install(files, dsk, work):
    tape = os.path.join(work, '43.tap')
    make_tape(files, tape)
    boot = os.path.join(work, 'boot')
    open(boot, 'wb').write(console_boot(files['srcsys.tar']))
    mini = os.path.join(work, 'miniroot.dsk')
    open(mini, 'wb').write(files['miniroot'])

    # 1. the miniroot, from RP07 unit 1: xtr puts the root on unit 0
    print('the miniroot: the root file system', flush=True)
    s = vax(work, 'mini', dsk, boot, 1 << 16, 2, rp1=mini, tape=tape, new=True)
    try:
        single_user(s)
        s.run('cd /dev; ./MAKEDEV hp0; cd /', check=False)
        s.send('disk=hp0 type=rp07 tape=ht xtr\r')
        s.wait(r'Root filesystem extracted', 900)
        s.wait(re.escape(PROMPT), 60)
        s.run('sync; sync')
        stop(s)
    finally:
        s.close()

    # 2. single user on the new root: the rest of the tape
    print('single user: /usr, /usr/sys, /usr/src and the rest', flush=True)
    s = vax(work, 'rest', dsk, boot, 0, 2, tape=tape)
    try:
        single_user(s)
        s.run('cd /dev; sh ./MAKEDEV ht0; cd /', check=False)
        for cmd in ('newfs hp0h rp07', 'mount /dev/hp0h /usr'):
            s.run(cmd)
        # tape files: 3 srcsys, 4 usr, 5 vfont, 6 src, 7 new, 8 ingres
        s.run('mkdir /usr/sys', check=False)
        s.run('cd /usr/sys; mt rew; mt fsf 3; tar xpbf 20 /dev/rmt12', 1800)
        s.run('cd /usr; mt fsf; tar xpbf 20 /dev/rmt12', 1800)
        s.run('mkdir /usr/lib/vfont', check=False)
        s.run('cd /usr/lib/vfont; mt fsf; tar xpbf 20 /dev/rmt12', 1800)
        for cmd in ('newfs hp0g rp07', 'mkdir /usr/src', 'mount /dev/hp0g /usr/src'):
            s.run(cmd, check=not cmd.startswith('mkdir'))
        s.run('cd /usr/src; mt fsf; tar xpbf 20 /dev/rmt12', 1800)
        s.run('mkdir /usr/src/new', check=False)
        s.run('cd /usr/src/new; mt fsf; tar xpbf 20 /dev/rmt12', 1800)
        s.run('mkdir /usr/ingres', check=False)
        s.run('cd /usr/ingres; mt fsf; tar xpbf 20 /dev/rmt12', 1800)
        s.run('cd /; chmod 755 / /usr /usr/sys; rm -rf sys; ln -s /usr/sys sys')
        # for the core: the RP07's file systems, a getty on the DZ11's line 0
        s.run('echo %s > /etc/fstab' % FSTAB[0])
        for line in FSTAB[1:]:
            s.run('echo %s >> /etc/fstab' % line)
        s.run('cd /dev; sh ./MAKEDEV dz0; cd /', check=False)
        s.run('cp /etc/ttys /etc/ttys.orig')
        s.run("sed -e '/^tty0[1-7]/s/on/off/' /etc/ttys.orig > /etc/ttys")
        if not re.search(r'\n7\s*\n', s.run("grep -c '^tty0[1-7].*off' /etc/ttys")):
            sys.exit('/etc/ttys: tty01-tty07 are not all off')
        tty00 = s.run("grep '^tty00' /etc/ttys; ls -l /dev/tty00", check=False)
        if not re.search(r'^tty00\s.*\son\b', tty00, re.M) or 'crw' not in tty00:
            sys.exit('tty00: no getty or no device file:\n' + tty00)
        print(s.run('df').split('\n', 1)[1].rsplit('rc=', 1)[0].rstrip(), flush=True)
        s.run('umount /dev/hp0g; umount /dev/hp0h')
        out = s.run('fsck /dev/rhp0g /dev/rhp0h', 1800)
        if 'FILE SYSTEM WAS MODIFIED' in out or 'UNEXPECTED' in out:
            sys.exit('fsck:\n' + out)
        s.run('sync; sync; sync')
        stop(s)
    finally:
        s.close()
    return boot


def check(dsk, boot, work):
    """Multi-user on what the core has, to login:, and halt."""
    s = vax(work, 'check', dsk, boot, 0, 0)
    try:
        s.wait(r'login: ', 900)
        text = s.before.replace('\r', '')
        print(text[text.find('4.3 BSD UNIX #1'):].rstrip(), flush=True)
        s.send('root\r')
        s.wait(r'# ', 120)
        s.send('/etc/halt\r')
        s.wait(r'halting', 300)
        stop(s)
    finally:
        s.close()


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('dist', help='the directory with the nine distribution files')
    ap.add_argument('out')
    ap.add_argument('--boot', metavar='DIR', help='write the boot programs here')
    ap.add_argument('--no-check', action='store_true')
    ap.add_argument('-k', '--keep', action='store_true', help='keep the work directory')
    a = ap.parse_args()
    files = {name: read_dist(a.dist, name) for name, _ in TAPE}
    work = tempfile.mkdtemp(prefix='bsd43image_')
    dsk = os.path.join(work, 'rp07.dsk')
    print('installing on the VAX 8600 model (%s)' % work, flush=True)
    boot = install(files, dsk, work)
    if not a.no_check:
        print('booting it as the core is made', flush=True)
        check(dsk, boot, work)
    if os.path.getsize(dsk) != RP07_BYTES:
        sys.exit('%s: %d bytes, not an RP07' % (dsk, os.path.getsize(dsk)))
    shutil.copyfile(dsk, a.out)
    print('RP07 image: %s' % a.out)
    if a.boot:
        os.makedirs(a.boot, exist_ok=True)
        mk = os.path.join(HERE, 'mkboot43.py')
        for name, opts in (('boot43.bin', []), ('boot43_single.bin', ['--single']),
                           ('boot43_ask.bin', ['--ask', '--single'])):
            subprocess.run([sys.executable, mk, boot, os.path.join(a.boot, name)] + opts,
                           check=True)
    if a.keep:
        print('work directory:', work)
    else:
        shutil.rmtree(work)


if __name__ == '__main__':
    main()
