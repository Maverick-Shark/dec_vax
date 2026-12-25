#!/usr/bin/env python3
"""mkdiagdisk.py - a Files-11 disk with the VAX 8600 Diagnostic Supervisor
and the diagnostics for what the core has, in [SYSMAINT], from DEC's
VAXPAX field service update tapes, for RP07 unit 0:

    python3 tests/edsaa/mkdiagdisk.py TAPE... [-o software/diag86.dsk]

    TAPE    SIMH tape images of the VAXPAX tapes, looked through in the
            order given for each file (BB-FI20J-YE and BB-T988K-YE, update
            32 parts 1 and 2, of 1988, have all of them)

The volume, DIAG86, is RL02-sized (20480 blocks, 10 MB): an RP07 holds it
in its first blocks, as it does VAX_MINIMUM_DIAGS.dsk. Its [SYSMAINT]:

    DIAGBOOT.EXE            the supervisor's bootstrap, which VMB loads
                            with boot flags 10
    EDSAA.EXE               the VAX 8600 Diagnostic Supervisor
    EVKAB, EVKAC, EVKAD,    the VAX CPU exercisers: basic instructions,
    EVKAE                   floating point, compatibility mode, privileged
                            architecture
    EDKAX                   the VAX 8600/8650 CPU kernel exerciser
    EDCLA                   SBI fault coverage of the SBI adapters
    EVCAA, EVCBA            the RH780 and DW780 exercisers
    EVRHA                   the RP07 front end diagnostic
    EVRLF, EVRLJ            the UDA50's basic diagnostic (its test 1; the
                            others are programs for the UDA50's own
                            processors) and the exerciser of its disks
    EVDAA                   the DZ11
    EVDWA                   the DEUNA
    EVDWB, EVDWC            the DEUNA's functions, and the network's
                            exerciser: under VMS only
    EVMAA                   the tapes: TU78s and the others, with EVQTF, the
                            driver it uses for the TM78
    EVKAM                   memory

each .EXE with its .HLP where the tape has one, the images in fixed 512-byte
records, the help files as text. On the core: RP07 Unit 0 = the image, Boot
Device DBA0, Boot Flags 10 Diagnostics, Boot (VMB.EXE); at DS>,
ATTACH ... and SET LOAD DRA0:[SYSMAINT] (README, "Running the 8600
diagnostics"). Or edsaa_ds.bin and the same SET LOAD.

Needs ods2 from open-simh's simtools, extracters/ods2 (ODS2; by default
../simtools/extracters/ods2/ods2 next to this repository), and
tools/ansitap.py. The disk, like the tapes, is DEC software: it is not part
of the repository.
"""
import os
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import ansitap  # noqa: E402
import vaxdisk  # noqa: E402

ODS2 = os.environ.get('ODS2', os.path.join(ROOT, '..', 'simtools', 'extracters', 'ods2', 'ods2'))
LABEL = 'DIAG86'
FILES = ['DIAGBOOT.EXE', 'EDSAA.EXE',
         'EVKAB.EXE', 'EVKAB.HLP', 'EVKAC.EXE', 'EVKAC.HLP', 'EVKAD.EXE', 'EVKAD.HLP',
         'EVKAE.EXE', 'EVKAE.HLP', 'EDKAX.EXE', 'EDKAX.HLP', 'EDCLA.EXE', 'EDCLA.HLP',
         'EVCAA.EXE', 'EVCAA.HLP', 'EVCBA.EXE', 'EVCBA.HLP', 'EVRHA.EXE', 'EVRHA.HLP',
         'EVRLF.EXE', 'EVRLF.HLP', 'EVRLJ.EXE', 'EVRLJ.HLP',
         'EVDAA.EXE', 'EVDAA.HLP', 'EVDWA.EXE', 'EVDWA.HLP',
         'EVDWB.EXE', 'EVDWB.HLP', 'EVDWC.EXE', 'EVDWC.HLP', 'EVMAA.EXE', 'EVMAA.HLP',
         'EVQTF.EXE', 'EVKAM.EXE', 'EVKAM.HLP']


def record_size(disk):
    """Record size 512 for the images in their file headers, where ods2
    leaves 0: the supervisor's bootstrap does not look at it, VMS's image
    activator does (illegal record encountered)."""
    vol = vaxdisk.open_volume(vaxdisk.Image(disk))
    with open(disk, 'r+b') as f:
        for path, name, ver, h in vol.walk():
            if h['rtype'] != 1 or h['rsize'] or not name.endswith('.EXE'):
                continue
            vbn = vol.ibmapvbn + vol.ibmapsize + h['fid'] - 1
            at = vol.vbn_to_lbn(vol.indexf_map, vbn) * 512
            f.seek(at)
            b = bytearray(f.read(512))
            struct.pack_into('<H', b, 0x16, 512)     # FAT$W_RSIZE
            struct.pack_into('<H', b, 0x24, 512)     # FAT$W_MAXREC
            struct.pack_into('<H', b, 510, sum(struct.unpack('<255H', b[:510])) & 0xFFFF)
            f.seek(at)
            f.write(b)


def main():
    args = sys.argv[1:]
    outf = os.path.join(ROOT, 'software', 'diag86.dsk')
    if '-o' in args:
        i = args.index('-o')
        outf = args[i + 1]
        del args[i:i + 2]
    if not args:
        raise SystemExit(__doc__)
    if not os.path.isfile(ODS2):
        raise SystemExit('ods2 not found: %s (ODS2=)' % ODS2)
    work = tempfile.mkdtemp(prefix='diagdisk_')
    try:
        need = list(FILES)
        for tape in args:
            on = {name for name, h2, b in ansitap.tape_files(tape)}
            take = [n for n in need if n in on]
            if take:
                ansitap.extract(tape, work, take)
                print('%s: %s' % (os.path.basename(tape), ' '.join(take)))
            need = [n for n in need if n not in take]
        if need:
            raise SystemExit('not on these tapes: ' + ' '.join(need))
        # ods2 takes a name with a slash for a qualifier: everything in the
        # work directory, bare names
        cmds = ['initialize/image/medium_type=RL02/noconfirm/nomount disk.dsk %s' % LABEL,
                'mount/image/write disk.dsk',
                'create/directory A:[SYSMAINT]']
        for n in FILES:
            if n.endswith('.EXE'):
                cmds.append('copy/to_files-11/binary/record_format=fixed=512 %s A:[SYSMAINT]%s'
                            % (n, n))
            else:
                cmds.append('copy/to_files-11/ascii/record_format=variable/'
                            'carriage_control=carriage_return %s A:[SYSMAINT]%s' % (n, n))
        cmds += ['directory/size A:[SYSMAINT]', 'dismount A:', 'exit']
        r = subprocess.run([os.path.abspath(ODS2)], input='\n'.join(cmds) + '\n',
                           capture_output=True, text=True, cwd=work)
        out = r.stdout + r.stderr
        if 'Total of %d file' % len(FILES) not in out:
            raise SystemExit('ods2 did not build the volume:\n' + out)
        record_size(os.path.join(work, 'disk.dsk'))
        shutil.move(os.path.join(work, 'disk.dsk'), outf)
        print('%s: Files-11 volume %s, %d files in [SYSMAINT]' % (outf, LABEL, len(FILES)))
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == '__main__':
    main()
