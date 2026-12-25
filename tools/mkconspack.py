#!/usr/bin/env python3
"""mkconspack.py - DEC's VAX 8600/8650 console pack, the console's RL02
(CSA1: to VMS; the core's OSD slot "Console RL02"), built from DEC's VAXPAX
field service update tapes as DEC's own procedure builds it under VMS, but
without a VAX.

    python3 tools/mkconspack.py [--nodiag] [--serial N] [options] OUT TAPE...
    python3 tools/mkconspack.py --boot [options] PACK
    python3 tools/mkconspack.py --blank [--serial N] OUT

options: --default DEV, --scope, --bsd43 SRCSYS (below).

--blank: an empty RL02 pack instead, all zeros but its bad sector files: a
new pack for VMS to initialize (STABACKIT CSA1: builds a standalone BACKUP
kit on it, which boots with the OSD's Boot Device CSA1), or a scratch pack.

--boot: gives a pack built before this tool wrote bootstraps the RT-11
bootstrap, in place, so that the console's T-11 can boot from it, and does
what the options say to a pack that is there already.

Either way DU0BOO.COM, DU0GEN.COM and DU0XDT.COM, which boot from the UDA50's
disk 0, are told that the DW780 is at TR 3, as the core's is: DEC's say 5 and
that a site with another configuration has to change them.

--default DEV: the console program boots what DEFBOO.COM says when it is told
BOOT without a device, or when the front panel's restart switch is at Boot;
as DEC sends the pack that is a disk on the CI. This copies DEVBOO.COM over it:
DB0, for the core's RP07 unit 0; DU0, for the UDA50's disk 0.

--scope: the console's terminal is a screen, not a printing terminal: the
delete key takes characters off it. DEC's STARTF.COM says SET TT NOSCOPE, and
is where its help says to change that.

--bsd43 SRCSYS: makes it 4.3BSD's console pack too, as 4.3BSD's own Makefile
(/sys/consolerl, "build a boot console rl02 from a DEC console rl02 pack")
does with arff: boot, format, copy, drtest and the boot command files, over
DEC's files of the same names (ULTRIX's), and defboo.hp as DEFBOO.COM. Then
BOOT boots 4.3BSD from the RP07, multi-user, BOOT HPS single user, BOOT ANY
asks; BOOT DB0 is still VMS. SRCSYS is srcsys.tar (or srcsys.tar.gz) of
4.3BSD's distribution.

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
  - the RT-11 bootstrap (COPY/BOOT=DL of RT11FB.SYS), with which the
    console's T-11 boots RT-11 from the pack: the primary bootstrap, that
    DL.SYS carries for its disk (its block 0 says where: 62 and 64), in
    block 0, and the secondary one, the monitor's blocks 1-4, in blocks
    2-5, with the monitor's name in RAD50 where it looks for it (3724).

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
import tarfile
import time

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


def rt_date_word(year, month, day):
    y = year - 1972
    return ((y >> 5) << 14) | (month << 10) | (day << 5) | (y & 31)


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
    return rt_date_word(year, m + 1, yday)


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


def rt_files(img):
    """An RT-11 volume's directory: name -> (first block, blocks)."""
    names, seg = {}, 1
    while seg:
        p = (6 + 2 * (seg - 1)) * 512
        nseg, seg, _, extra, blk = struct.unpack_from('<5H', img, p)
        if nseg != NSEG:
            raise SystemExit('not a console pack: its directory')
        p += 10
        while True:
            st, a, b, c, n, _, _ = struct.unpack_from('<7H', img, p)
            if st & E_EOS:
                break
            if st & E_PERM:
                t = ''.join(R50[w // 1600] + R50[w // 40 % 40] + R50[w % 40]
                            for w in (a, b, c))
                names[t[:6].strip() + '.' + t[6:].strip()] = (blk, n)
            blk += n
            p += 14 + extra
    return names


def add_file(img, name, data, date=0):
    """Put a file on the volume, in place of the one with its name: its
    entry becomes an empty one, and the new file goes at the start of the
    last segment's free space."""
    n = (len(data) + 511) // 512
    want, seg = tuple(rt_name(name)), 1
    while seg:
        base = (6 + 2 * (seg - 1)) * 512
        nseg, link, _, extra, blk = struct.unpack_from('<5H', img, base)
        if nseg != NSEG or extra:
            raise SystemExit('not a console pack: its directory')
        p, last = base + 10, None
        while True:
            st, a, b, c, m, _, _ = struct.unpack_from('<7H', img, p)
            if st & E_EOS:
                break
            if st & E_PERM and (a, b, c) == want:
                struct.pack_into('<H', img, p, E_MPTY)
            if st & E_MPTY:
                last = (p, blk, m)
            blk += m
            p += 14
        seg = link
    # base, p and last are the last segment's now
    if last is None or last[2] < n:
        raise SystemExit('no room for %s on the pack' % name)
    if p + 2 + 14 > base + 1024:
        raise SystemExit("no room for %s in the pack's directory" % name)
    q, blk, m = last
    img[q + 14:p + 16] = img[q:p + 2]
    struct.pack_into('<7H', img, q, E_PERM, *want, n, 0, date)
    struct.pack_into('<H', img, q + 14 + 8, m - n)
    img[blk * 512:(blk + n) * 512] = data.ljust(n * 512, b'\0')


def write_boot(img, monitor='RT11FB', handler='DL'):
    names = rt_files(img)
    for f in (monitor + '.SYS', handler + '.SYS'):
        if f not in names:
            raise SystemExit('%s is not on the pack' % f)
    blk, n = names[handler + '.SYS']
    h = img[blk * 512:(blk + n) * 512]
    at, size = struct.unpack_from('<2H', h, 0o62)
    if not 0 < size <= 512 or at + size > len(h):
        raise SystemExit('%s.SYS has no bootstrap' % handler)
    img[0:512] = h[at:at + size].ljust(512, b'\0')
    blk = names[monitor + '.SYS'][0]
    img[2 * 512:6 * 512] = img[(blk + 1) * 512:(blk + 5) * 512]
    struct.pack_into('<HH', img, 2 * 512 + 0o3724, *rt_name(monitor + '.')[:2])


def set_default(img, dev):
    names = rt_files(img)
    src, dst = dev.upper() + 'BOO.COM', 'DEFBOO.COM'
    if src not in names or dst not in names:
        raise SystemExit('%s is not on the pack' % src)
    (a, n), (b, m) = names[src], names[dst]
    text = bytes(img[a * 512:(a + n) * 512]).rstrip(b'\0')
    if len(text) > m * 512:
        raise SystemExit('%s does not fit in %s' % (src, dst))
    img[b * 512:(b + m) * 512] = text.ljust(m * 512, b'\0')


def set_dw780(img):
    """the boot files of the UDA50's disk 0: the DW780 is at TR 3 here"""
    names = rt_files(img)
    for f in ('DU0BOO.COM', 'DU0GEN.COM', 'DU0XDT.COM'):
        if f not in names:
            continue                    # (a pack without diagnostics has them)
        blk, n = names[f]
        text = bytes(img[blk * 512:(blk + n) * 512])
        for old, new in ((b'is set to 5,', b'is set to 3,'),
                         (b'DEPOSIT R1 5\t', b'DEPOSIT R1 3\t'),
                         (b'TR of the DW780 is 5 (DW2)', b'TR of the DW780 is 3 (DW0)')):
            if text.count(old) + text.count(new) != 1:
                raise SystemExit('%s: not the one DEC sent' % f)
            text = text.replace(old, new)
        img[blk * 512:(blk + n) * 512] = text


def set_scope(img):
    """the console's terminal is a screen: STARTF.COM's SET TT NOSCOPE"""
    blk, n = rt_files(img)['STARTF.COM']
    text = bytes(img[blk * 512:(blk + n) * 512])
    if text.count(b'SET TT NOSCOPE,') == 1:
        img[blk * 512:(blk + n) * 512] = text.replace(b'SET TT NOSCOPE,NOCRLF,TAB\t',
                                                      b'SET TT SCOPE,NOCRLF,TAB  \t')
    elif text.count(b'SET TT SCOPE,') != 1:
        raise SystemExit('STARTF.COM does not say SET TT NOSCOPE')


# 4.3BSD's /sys/consolerl/Makefile: $OBJS, in its order
BSD43 = ('boot defboo.hp anyboo.com hkmboo.com hksboo.com hpmboo.com hpsboo.com '
         'ramboo.com rasboo.com upmboo.com upsboo.com format copy drtest').split()


def add_bsd43(img, srcsys):
    with tarfile.open(srcsys) as t:
        for f in BSD43:
            m = t.getmember('./consolerl/' + f)
            d = time.gmtime(m.mtime)
            name = 'DEFBOO.COM' if f == 'defboo.hp' else f.upper()
            add_file(img, name if '.' in name else name + '.',
                     t.extractfile(m).read(),
                     rt_date_word(d.tm_year, d.tm_mon, d.tm_mday))


def main():
    a = sys.argv[1:]
    scope = '--scope' in a
    if scope:
        a.remove('--scope')
    bsd43 = None
    if '--bsd43' in a:
        i = a.index('--bsd43')
        bsd43 = a[i + 1]
        del a[i:i + 2]
    default = None
    if '--default' in a:
        i = a.index('--default')
        default = a[i + 1]
        del a[i:i + 2]
    if '--boot' in a:
        a.remove('--boot')
        if len(a) != 1:
            raise SystemExit(__doc__)
        with open(a[0], 'r+b') as f:
            img = bytearray(f.read())
            write_boot(img)
            set_dw780(img)
            if default:
                set_default(img, default)
            if scope:
                set_scope(img)
            if bsd43:
                add_bsd43(img, bsd43)
            f.seek(0)
            f.write(img)
        what = '4.3BSD' if bsd43 else default.upper() if default else ''
        print('%s: the console can boot it%s' %
              (a[0], ', and boots %s by itself' % what if what else ''))
        return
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
    write_boot(img)
    set_dw780(img)
    if default:
        set_default(img, default)
    if scope:
        set_scope(img)
    if bsd43:
        add_bsd43(img, bsd43)
    with open(out, 'wb') as f:
        f.write(img)
    print('%s: %d files, %d of %d blocks used, %d free'
          % (out, len(entries), blk - DATA0, RT_BLKS - DATA0, RT_BLKS - blk))


if __name__ == '__main__':
    main()
