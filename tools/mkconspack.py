#!/usr/bin/env python3
"""mkconspack.py - DEC's VAX 8600/8650 console pack, the console's RL02
(CSA1: to VMS; the core's OSD slot "Console RL02"), built from DEC's VAXPAX
field service update tapes as DEC's own procedure builds it under VMS, but
without a VAX.

    python3 tools/mkconspack.py [--nodiag] [--serial N] OUT TAPE...
    python3 tools/mkconspack.py --blank [--serial N] OUT

--blank: an empty RL02 pack instead, all zeros but its bad sector files: a
new pack for VMS to initialize (STABACKIT CSA1: builds a standalone BACKUP
kit on it, which boots with the OSD's Boot Device CSA1), or a scratch pack.

TAPE: the update tapes (SIMH .tap images of the ANSI-labelled volumes), in
order; a file on a later tape replaces one of the same name on an earlier
tape, as the procedure's copies into one directory do (the last copy is the
highest version). OUT: the pack's image, 20480 blocks of 512 bytes (RL02:
512 cylinders, 2 heads, 40 sectors of 256 bytes, in order).

What the procedure (RL02.COM on the tapes) does, and this tool after it:

  - an RT-11 volume with 31 directory segments (EXCHANGE INITIALIZE/
    CREATE/SEGMENTS=31);
  - the files its lists name, in their order: CONLIST.LIS_8600 then
    MACLIST.LIS_8600 for the pack with diagnostics (CNSL/DIAG,
    BC-FI18J-DE), CONLIST_NODIAG and MACLIST_NODIAG with --nodiag (lines
    with '!' are comments); each name loses "_NODIAG" and "_8600";
    DIAGBOOT.EXE becomes DIAGBO.EXE and CI780_Vn0.BIN CI78Vn.BIN;
  - copied as blocks (/TRANSFER_MODE=BLOCK), the VMS file's blocks as they
    are: types EXE, SAV, BPN, OBJ, DCA, DCB, DCI, names KA8600, FADD0,
    FADD5, FMUL, ECODE, and EVRLA.DAT, KKTMAD.PAK, COPY., BOOT., the CI780
    and EVGA microcode files; everything else as records (EXCHANGE's
    automatic mode: block mode for fixed 512-byte records, else RT-11
    stream text, each record followed by CR LF unless its tape label says
    the records hold their own carriage control);
  - the RT-11 bootstrap (COPY/BOOT=DL of RT11FB.SYS): NOT written here
    (blocks 0 and 2-5 stay zero); only the console's T-11 boots RT-11 from
    the pack, and the core has none: it serves the pack to the CPU itself
    (rtl/mister/vax_stx.v).

The RT-11 volume is the RL02's 20460 blocks before its last track, which
holds the bad sector files (DEC STD 144): the manufacturer's in the
track's first 20 sectors, the software one in the last 20 (blocks
20460-20469 and 20470-20479, as DEC's EDKAX reads them in test 17), every
sector the pack's serial number (--serial, default 1), two words of 0 and
an empty list (all ones). A file's date is its tape label's creation date.

DEC's files never go into the repository; the image is for your own use
with the DEC software you have.
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ansitap  # noqa: E402

NBLK = 20480                  # an RL02: 512 cylinders x 2 heads x 40 x 256 B
RT_BLKS = 20460               # the RT-11 volume: all but the last track
NSEG = 31                     # directory segments (2 blocks each, from 6)
SEG_ENTRIES = 60              # entries put in a segment (it holds 72)
DATA0 = 6 + 2 * NSEG          # the first file block

E_PERM, E_MPTY, E_EOS = 0o2000, 0o1000, 0o4000

R50 = ' ABCDEFGHIJKLMNOPQRSTUVWXYZ$.%0123456789'

# copied as blocks (RL02.COM's IMAGE_COPY)
BLOCK_EXT = {'EXE', 'SAV', 'BPN', 'OBJ', 'DCA', 'DCB', 'DCI'}
BLOCK_NAME = {'KA8600', 'FADD0', 'FADD5', 'FMUL', 'ECODE'}
BLOCK_FILE = {'EVRLA.DAT', 'CI780.BIN', 'CI780.OLD', 'EVGAA.OLD',
              'EVGAB.OLD', 'CI780.6', 'CI780.NEW', 'EVGAA.NEW', 'EVGAB.NEW',
              'KKTMAD.PAK', 'COPY.', 'BOOT.'}
RENAME = {'DIAGBOOT.EXE': 'DIAGBO.EXE', 'CI780_V50.BIN': 'CI78V5.BIN',
          'CI780_V60.BIN': 'CI78V6.BIN', 'CI780_V70.BIN': 'CI78V7.BIN',
          'CI780_V80.BIN': 'CI78V8.BIN'}


def rad50(s):
    s = s.ljust(3)
    v = 0
    for c in s[:3]:
        if c not in R50:
            raise SystemExit('not a RAD50 character: %r' % c)
        v = v * 40 + R50.index(c)
    return v


def rt_name(name):
    """RT-11's three RAD50 words of NAME.TYP (6.3)."""
    n, _, t = name.partition('.')
    if len(n) > 6 or len(t) > 3:
        raise SystemExit('not an RT-11 name: ' + name)
    n = n.ljust(6)
    return [rad50(n[:3]), rad50(n[3:]), rad50(t)]


def rt_date(hdr1):
    """RT-11's date word from an ANSI HDR1's creation date, cyyddd (c ' '
    for 19yy, '0' for 20yy): age <15:14>, month <13:10>, day <9:5>, year
    - 1972 <4:0>."""
    d = hdr1[41:47].decode('ascii', 'replace')
    try:
        year = (2000 if d[0] == '0' else 1900) + int(d[1:3])
        yday = int(d[3:6])
    except ValueError:
        return 0
    if year < 1972 or not 1 <= yday <= 366:
        return 0
    mdays = [31, 29 if year % 4 == 0 else 28, 31, 30, 31, 30, 31, 31, 30,
             31, 30, 31]
    m = 0
    while m < 12 and yday > mdays[m]:
        yday -= mdays[m]
        m += 1
    y = year - 1972
    return ((y >> 5) << 14) | ((m + 1) << 10) | (yday << 5) | (y & 31)


def tape_dir(tapes):
    """{name: (hdr1, hdr2, blocks)}: the later tape's file wins."""
    files = {}
    for t in tapes:
        for name, h1, h2, blocks in ansitap.tape_files(t, hdr1=True):
            files[name] = (h1, h2, blocks)
    return files


def find(files, name):
    """A file by its full name, or by the 17 characters an ANSI HDR1
    holds."""
    for k in (name, name[:17]):
        if k in files:
            return files[k]
    raise SystemExit('not on the tapes: ' + name)


def list_entries(files, lname):
    h1, h2, blocks = find(files, lname)
    out = []
    for r in ansitap.records(h2, blocks):
        e = r.decode('ascii', 'replace').strip()
        if e and '!' not in e:
            out.append(e)
    return out


def contents(entry, f):
    """(RT-11 name, the file's bytes, a multiple of 512) as the procedure
    copies the list's ENTRY."""
    h1, h2, blocks = f
    rname = entry.replace('_NODIAG', '').replace('_8600', '')
    a = entry.find('.') + 1
    ext = entry[a:a + 3]
    base = rname[:rname.find('.')] if '.' in rname else rname
    block = (rname in RENAME or rname in BLOCK_FILE or ext in BLOCK_EXT or
             base in BLOCK_NAME)
    rname = RENAME.get(rname, rname)
    fmt = chr(h2[4])
    reclen = int(h2[10:15]) if h2[10:15].strip().isdigit() else 0
    cc = chr(h2[36])
    recs = list(ansitap.records(h2, blocks))
    if fmt == 'F' and (block or reclen == 512):
        data = b''.join(recs)          # the VMS file's blocks
    elif block:
        raise SystemExit('%s: a block copy of variable-length records'
                         % entry)
    elif cc == ' ':                    # carriage return carriage control
        data = b''.join(r + b'\r\n' for r in recs)
    elif cc == 'M':                    # the records hold their own
        data = b''.join(recs)
    else:
        raise SystemExit('%s: carriage control %r' % (entry, cc))
    data += bytes(-len(data) % 512)
    return rname, data, rt_date(h1)


def home_block():
    b = bytearray(512)
    struct.pack_into('<HHH', b, 0o722, 1, 6, rad50('V3A'))
    b[0o730:0o744] = b'RT11A       '
    b[0o744:0o760] = b'            '
    b[0o760:0o774] = b'DECVMSEXCHNG'
    s = sum(struct.unpack_from('<255H', b, 0)) & 0xFFFF
    struct.pack_into('<H', b, 0o776, s)
    return bytes(b)


def directory(entries, free_blk, free_len):
    """The segments: each up to SEG_ENTRIES files, the free space an empty
    entry at the end of the last."""
    groups = [entries[i:i + SEG_ENTRIES]
              for i in range(0, len(entries), SEG_ENTRIES)] or [[]]
    if len(groups) > NSEG:
        raise SystemExit('too many files for %d segments' % NSEG)
    segs = []
    for k, g in enumerate(groups):
        w = [NSEG, k + 2 if k + 1 < len(groups) else 0,
             len(groups) if k == 0 else 0, 0,
             g[0][1] if g else free_blk]
        for name, start, length, date in g:
            w += [E_PERM] + rt_name(name) + [length, 0, date]
        if k + 1 == len(groups):
            w += [E_MPTY, 0, 0, 0, free_len, 0, 0]
        w.append(E_EOS)
        segs.append(struct.pack('<%dH' % len(w), *w).ljust(1024, b'\0'))
    return segs


def bad_sector_file(serial):
    """DEC STD 144: the serial number, two zero words, no bad sectors."""
    t = struct.pack('<HH', serial & 0xFFFF, (serial >> 16) & 0x7FFF)
    t += bytes(4) + b'\xff' * (256 - 8)
    return t


def write_bad_sector_files(img, serial):
    """Every sector of the last track: the manufacturer's file in the first
    20, the software one in the last 20."""
    bsf = bad_sector_file(serial)
    for sec in range(40):
        p = RT_BLKS * 512 + sec * 256
        img[p:p + 256] = bsf


def main():
    a = sys.argv[1:]
    nodiag = '--nodiag' in a
    if nodiag:
        a.remove('--nodiag')
    blank = '--blank' in a
    if blank:
        a.remove('--blank')
    serial = 1
    if '--serial' in a:
        i = a.index('--serial')
        serial = int(a[i + 1], 0)
        del a[i:i + 2]
    if len(a) < (1 if blank else 2):
        raise SystemExit(__doc__)
    out, tapes = a[0], a[1:]
    if blank:
        img = bytearray(NBLK * 512)
        write_bad_sector_files(img, serial)
        with open(out, 'wb') as f:
            f.write(img)
        print('%s: an empty RL02 pack, %d blocks' % (out, NBLK))
        return
    files = tape_dir(tapes)
    lists = (['CONLIST_NODIAG.LIS_8600', 'MACLIST_NODIAG.LIS_8600'] if nodiag
             else ['CONLIST.LIS_8600', 'MACLIST.LIS_8600'])
    img = bytearray(NBLK * 512)
    img[512:1024] = home_block()
    entries, seen, blk = [], set(), DATA0
    for lname in lists:
        for e in list_entries(files, lname):
            name, data, date = contents(e, find(files, e))
            if name in seen:
                raise SystemExit('two files named ' + name)
            seen.add(name)
            n = len(data) // 512
            if blk + n > RT_BLKS:
                raise SystemExit('the pack is full at ' + name)
            img[blk * 512:(blk + n) * 512] = data
            entries.append((name, blk, n, date))
            blk += n
    for k, s in enumerate(directory(entries, blk, RT_BLKS - blk)):
        img[(6 + 2 * k) * 512:(8 + 2 * k) * 512] = s
    write_bad_sector_files(img, serial)
    with open(out, 'wb') as f:
        f.write(img)
    print('%s: %d files, %d of %d blocks used, %d free'
          % (out, len(entries), blk - DATA0, RT_BLKS - DATA0, RT_BLKS - blk))


if __name__ == '__main__':
    main()
