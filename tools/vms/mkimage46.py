#!/usr/bin/env python3
"""mkimage46.py - an RP07 disk image with VAX/VMS V4.6 that boots on the
core, from the V4.6 distribution tape, with the reference simulator's VAX
8600 doing the work:

    python3 tools/vms/mkimage46.py BB-BT05D-BE_VMS_4.6_87.tap[.gz] vms46-rp07.dsk

The installation is Akio Itoh's, for his Arty S7 port of the core
(mkvms46.py and stabackit.py, next to this file as he wrote them, BSD
2-Clause; from itoh5588/dec_vax, branch arty-s7). The 8600's standalone
BACKUP came on the console's RL02, not on the tape (BB-BT05D-BE: the save
sets VMS046.A, REQUIRED, LIBRARY and OPTIONAL), so stabackit.py builds one
from the tape's own files on a new Files-11 RP07, with ods2. The reference
8600 boots it and restores REQUIRED onto the new RP07, which then boots into
VMS's installation: the date, the tape drive, no to the cluster questions,
LIBRARY and OPTIONAL from the tape, the passwords of SYSTEM, SYSTEST and
FIELD (--password), AUTOGEN and a reboot. Then SYSTEM logs in, sets the
SYSGEN parameters DUMPBUG and TIMEPROMPTWAIT to 0 (no crash dump written
at every shutdown; when TODR holds no time, VMS takes the time it saved
last instead of asking), and shuts it down.

Here the image then boots once more on the reference simulator with only
what the core has - the RH780 with two RP07s, the DW780 with nothing on its
Unibus - SYSTEM logs in, and VMS is shut down (--no-check leaves that out).

Needs the reference simulator's VAX 8600 (REFSIM; by default
../open-simh/BIN/vax8600 next to this repository) and ods2 from
open-simh's simtools, extracters/ods2 (ODS2; by default
../simtools/extracters/ods2/ods2). About five minutes. VMS is not part of
this project: the tape is for whoever owns it, and so is the image.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
REFSIM = os.environ.get('REFSIM', os.path.join(ROOT, '..', 'open-simh', 'BIN', 'vax8600'))
ODS2 = os.environ.get('ODS2', os.path.join(ROOT, '..', 'simtools', 'extracters', 'ods2', 'ods2'))

sys.path.insert(0, HERE)
import mkvms46  # noqa: E402

OFF = ('dz', 'rl', 'hk', 'ry', 'lpt', 'ts', 'tq', 'cr')


def check(dsk, work, pw):
    """Boot it with the core's devices, log in, show it, shut it down."""
    ini = os.path.join(work, 'check.ini')
    with open(ini, 'w') as f:
        f.write('set cpu 32m\nset rp0 noautosize\nset rp0 rp07\nattach rp0 %s\n'
                'set rp1 noautosize\nset rp1 rp07\n' % dsk)
        for u in range(2, 8):
            f.write('set rp%d disable\n' % u)
        f.write('set tu disable\nset rq disable\n')
        for dev in OFF:
            f.write('set %s disable\n' % dev)
    log = os.path.join(work, 'check.log')
    open(log, 'w').close()
    s = mkvms46.Sim(REFSIM, ini, log, work)
    s.log_text = lambda: open(log, encoding='latin-1').read()[-20000:]
    try:
        s.expect(r'sim> ', 60)
        s.send('boot rp0\r')
        mkvms46.login(s, 'SYSTEM', pw)
        for cmd in ('show system', 'show device d'):
            mkvms46.dcl(s, cmd)
        mkvms46.shutdown(s)
        mkvms46.to_simh(s)
        s.send('quit\r')
        s.pump(3)
    finally:
        s.kill()
    text = open(log, encoding='latin-1').read().replace('\r', '')
    print(text[text.find('$ show system'):text.find('$ @sys$system:shutdown')].rstrip())


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('tape', help='BB-BT05D-BE, .tap or .tap.gz')
    ap.add_argument('out')
    ap.add_argument('--password', default='VAXMISTER',
                    help='for SYSTEM, SYSTEST and FIELD (8 characters or more)')
    ap.add_argument('--no-check', action='store_true')
    ap.add_argument('-k', '--keep', action='store_true', help='keep the work directory')
    a = ap.parse_args()
    for what, p in (('REFSIM', REFSIM), ('ODS2', ODS2)):
        if not os.access(p, os.X_OK):
            sys.exit('mkimage46: no %s (%s)' % (what, p))
    work = tempfile.mkdtemp(prefix='vms46image_')
    dsk = os.path.join(work, 'vms46-rp07.dsk')
    env = dict(os.environ, VAX8600=REFSIM, ODS2=ODS2, VMS_PASSWORD=a.password)
    print('installing on the VAX 8600 model (%s)' % work, flush=True)
    subprocess.run([sys.executable, os.path.join(HERE, 'mkvms46.py'),
                    '--tape', os.path.abspath(a.tape), '--work', os.path.join(work, 'w'),
                    '-o', dsk], env=env, check=True)
    if not a.no_check:
        print('booting it as the core is made', flush=True)
        check(dsk, work, a.password)
    shutil.copyfile(dsk, a.out)
    print('RP07 image: %s' % a.out)
    if a.keep:
        print('work directory:', work)
    else:
        shutil.rmtree(work)


if __name__ == '__main__':
    main()
