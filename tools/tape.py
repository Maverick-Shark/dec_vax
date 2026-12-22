#!/usr/bin/env python3
"""tape.py - tape images (.tap) for the TU78s: blank tapes, tapes made from
files of the PC, and what is on a tape.

    python3 tools/tape.py new TAPE [-s MB]        a blank tape
    python3 tools/tape.py make TAPE [-s MB] FILE[:SIZE] ...
                                                  a tape with those files, each
                                                  in records of SIZE bytes
                                                  (default 10240) and a tape
                                                  mark behind it, and one more
                                                  at the end
    python3 tools/tape.py list TAPE               the files on it: records and
                                                  bytes
    python3 tools/tape.py get TAPE N FILE         file N (1 is the first) into
                                                  FILE, its records end to end

The core cannot make an image longer: whatever a VAX writes has to fit in it.
new makes it as long as a full 2400 foot reel needs, 169 MB; -s sets another
size (mounted, a shorter one reaches its end of tape marker 256 KB before the
end of the image). make leaves the image as long as the files need: such a
tape is to be read, unless -s gives it room.

For a tar archive there is nothing else to do: it is what tar itself writes,
in records of 20 blocks. With 4.3BSD on the VAX, for instance (/dev/rmt8 is
TU78 Unit 0, at 6250 bits per inch, rewound when it is closed):

    PC:   python3 tools/tape.py make files.tap files.tar
    VAX:  tar xvf /dev/rmt8

    PC:   python3 tools/tape.py new back.tap -s 20
    VAX:  tar cvf /dev/rmt8 /etc
    PC:   python3 tools/tape.py get back.tap 1 etc.tar

An image is a sequence of records: the length (4 bytes, the lowest first),
the data, a byte more if the length is odd, and the length again. A length
of 0 is a tape mark, FFFFFFFF the end of what is recorded. For the files
between ANSI labels (VMS), see ansitap.py.
"""
import argparse
import os
import struct
import sys

EOM = 0xFFFFFFFF
GAP = 0xFFFFFFFE
REEL = 169 << 20                # 2360 feet at 6250 characters an inch
END = object()                  # objects(): the tape was cut off there


def objects(data):
    """The records (bytes) and tape marks (None) of an image."""
    pos = 0
    while pos + 4 <= len(data):
        n = struct.unpack_from('<I', data, pos)[0]
        pos += 4
        if n == 0:
            yield None
        elif n == GAP:
            continue
        elif n >> 24 == 0xFF:
            return
        else:
            ln = n & 0xFFFFFF
            rec = data[pos:pos + ln]
            pos += ln + (ln & 1)
            if len(rec) != ln or struct.unpack_from('<I', data + b'\0' * 4, pos)[0] != n:
                yield END
                return
            pos += 4
            yield rec


def record(rec):
    """A record as it goes into an image."""
    n = struct.pack('<I', len(rec))
    return n + rec + b'\0' * (len(rec) & 1) + n


def write_tape(path, chunks, size=None):
    """An image with chunks and the end mark, size bytes long (or as long
    as it takes)."""
    with open(path, 'wb') as f:
        for c in chunks:
            f.write(c)
        f.write(struct.pack('<I', EOM))
        n = f.tell()
        if size is None:
            size = (n + 511) & ~511
        if n > size:
            raise SystemExit('%s: %d bytes do not fit in %d' % (path, n, size))
        f.truncate(size)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0],
                                 epilog='See the top of this file.')
    sub = ap.add_subparsers(dest='cmd', required=True)
    p = sub.add_parser('new', help='a blank tape')
    p.add_argument('tape')
    p.add_argument('-s', '--size', type=float, help='megabytes (169: a full reel)')
    p = sub.add_parser('make', help='a tape with files of the PC')
    p.add_argument('tape')
    p.add_argument('files', nargs='+', metavar='FILE[:SIZE]')
    p.add_argument('-s', '--size', type=float, help='megabytes (as long as needed)')
    p = sub.add_parser('list', help='what is on a tape')
    p.add_argument('tape')
    p = sub.add_parser('get', help='a file of a tape')
    p.add_argument('tape')
    p.add_argument('number', type=int)
    p.add_argument('file')
    a = ap.parse_args()

    size = getattr(a, 'size', None)
    if size is not None:
        size = int(size * (1 << 20)) & ~511
    if a.cmd == 'new':
        write_tape(a.tape, [], size or REEL)
    elif a.cmd == 'make':
        chunks = []
        for spec in a.files:
            name, _, n = spec.rpartition(':')
            if not (name and n.isdigit()):
                name, n = spec, '10240'
            n = int(n)
            if not 1 <= n <= 65536:
                raise SystemExit('%s: records of 1 to 65536 bytes' % spec)
            data = open(name, 'rb').read()
            chunks += [record(data[k:k + n]) for k in range(0, len(data), n)]
            chunks.append(struct.pack('<I', 0))
        chunks.append(struct.pack('<I', 0))
        write_tape(a.tape, chunks, size)
    else:
        files, recs, end = [], [], ''
        for o in objects(open(a.tape, 'rb').read()):
            if o is None:
                files.append(recs)
                recs = []
            elif o is END:
                end = ' (the image is cut off here)'
            else:
                recs.append(o)
        if a.cmd == 'get':
            if recs:
                files.append(recs)
            if not 1 <= a.number <= len(files):
                raise SystemExit('%s has %d files' % (a.tape, len(files)))
            with open(a.file, 'wb') as f:
                f.write(b''.join(files[a.number - 1]))
            return
        for k, f in enumerate(files + ([recs] if recs else [])):
            lens = sorted(set(len(r) for r in f))
            print('%4d  %6d records  %10d bytes  %s%s' % (
                k + 1, len(f), sum(len(r) for r in f),
                '' if not f else '(%d each)' % lens[0] if len(lens) == 1 else
                '(%d to %d)' % (lens[0], lens[-1]),
                '' if k < len(files) else '  no tape mark behind it'))
        print('%d tape marks%s; the image has %d bytes' % (
            len(files), end, os.path.getsize(a.tape)))


if __name__ == '__main__':
    try:
        main()
    except BrokenPipeError:
        sys.exit(0)
