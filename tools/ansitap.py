#!/usr/bin/env python3
"""ansitap.py - the files of an ANSI-labelled tape image (SIMH .tap), such
as DEC's VAXPAX field service update tapes, without a VAX.

    python3 tools/ansitap.py TAPE                 list the files: name,
                                                  record format and length,
                                                  blocks, bytes
    python3 tools/ansitap.py TAPE -x DIR NAME...  extract NAME... ('*' for
                                                  all) into DIR

A SIMH tape image is a sequence of records, each a little-endian 32-bit
length, the data (padded to an even length) and the length again; a length
of 0 is a tape mark, FFFFFFFF the end of the medium. An ANSI-labelled
volume (VOL1) holds each file between its header labels (HDR1, the file
name in characters 5-21; HDR2, the record format in character 5 and the
record length in 11-15) and its end labels (EOF1, the block count in 55-60,
checked here). Records are written out as they are: fixed (F) ones end to
end - a VAX image or any binary file with 512-byte records comes out as it
was - and variable (D) ones, 4 ASCII digits of length in front of each,
one per line.
"""
import os
import struct
import sys


def tape_files(path, hdr1=False):
    """[(name, hdr2, [blocks]), ...]: the files between their HDR and EOF
    labels, each block one tape record; with hdr1, (name, hdr1, hdr2,
    [blocks])."""
    data = open(path, 'rb').read()
    pos, out, cur = 0, [], None
    while pos + 4 <= len(data):
        n = struct.unpack_from('<I', data, pos)[0]
        pos += 4
        if n == 0:                      # tape mark
            continue
        if n == 0xFFFFFFFF:             # end of medium
            break
        ln = n & 0x00FFFFFF             # <31>: the record had an error
        rec = data[pos:pos + ln]
        pos += ln + (ln & 1) + 4
        if ln == 80 and rec[:3] in (b'VOL', b'HDR', b'EOF', b'UHL', b'UTL'):
            if rec[:4] == b'HDR1':
                cur = [rec[4:21].decode('ascii', 'replace').strip(), None, [], rec]
            elif rec[:4] == b'HDR2' and cur:
                cur[1] = rec
            elif rec[:4] == b'EOF1' and cur:
                count = rec[54:60]
                if count.strip().isdigit() and int(count) != len(cur[2]):
                    raise SystemExit('%s: EOF1 counts %d blocks, the tape has %d'
                                     % (cur[0], int(count), len(cur[2])))
                out.append((cur[0], cur[3], cur[1], cur[2]) if hdr1 else
                           tuple(cur[:3]))
                cur = None
            continue
        if cur is not None:
            cur[2].append(rec)
    return out


def records(hdr2, blocks):
    """The records of a file: format F (fixed), D (variable: four ASCII
    digits of length in front, '^' padding at the end of a block) or, for
    anything else, one record a block."""
    fmt = chr(hdr2[4]) if hdr2 else 'U'
    reclen = int(hdr2[10:15]) if hdr2 and hdr2[10:15].strip().isdigit() else 0
    for b in blocks:
        if fmt == 'F' and reclen:
            # whole records: a block shorter than 18 bytes, the shortest a
            # tape block may be, is padded to 18 with '^'
            for i in range(0, len(b) - reclen + 1, reclen):
                yield b[i:i + reclen]
        elif fmt == 'D':
            i = 0
            while i + 4 <= len(b) and b[i:i + 1] != b'^':
                try:
                    ln = int(b[i:i + 4])
                except ValueError:
                    break
                yield b[i + 4:i + ln]
                i += ln
        else:
            yield b


def extract(path, outdir, names):
    """Write the files named (all with '*') into outdir; their names."""
    os.makedirs(outdir, exist_ok=True)
    done = []
    for name, hdr2, blocks in tape_files(path):
        if '*' not in names and name not in names:
            continue
        fmt = chr(hdr2[4]) if hdr2 else 'U'
        with open(os.path.join(outdir, name), 'wb') as f:
            for r in records(hdr2, blocks):
                f.write(r)
                if fmt == 'D':
                    f.write(b'\n')
        done.append(name)
    return done


def main():
    a = sys.argv[1:]
    if not a:
        raise SystemExit(__doc__)
    if '-x' not in a:
        for name, hdr2, blocks in tape_files(a[0]):
            fmt = chr(hdr2[4]) if hdr2 else '?'
            rl = hdr2[10:15].decode() if hdr2 else '?'
            print('%-18s %s %5s %5d blocks %9d bytes'
                  % (name, fmt, rl, len(blocks), sum(len(b) for b in blocks)))
        return
    i = a.index('-x')
    names = a[i + 2:]
    done = extract(a[0], a[i + 1], names)
    missing = [n for n in names if n != '*' and n not in done]
    if missing:
        raise SystemExit('not on the tape: ' + ' '.join(missing))


if __name__ == '__main__':
    main()
