# -*- coding: utf-8 -*-
"""
rk-addframe.py - add a picture to an existing .rkspr as one more frame, in the
file's OWN palette. [R-121]

WHY NOT rk-import-art.ps1. The importer builds a palette from the picture (median
cut), so a second import of a new pose gives a second, different palette - and
one .rkspr has one palette. Frames of one layer must share it, or the layer
cannot switch between them. So the new picture is mapped onto the palette that
is already there, nearest colour, and written as "@frame <new> from <base>" with
only the rows that differ.

WHAT IS KEPT FROM THE BASE NO MATTER WHAT. Cells inside --keep rectangles are
copied from the base frame, not from the picture: belka's eyes live on a
separate hand-painted layer pinned to fixed cells, and the '*' / '+' status
marks in the base are a meaning, not a colour - a nearest-colour match would
turn them back into plain paint. Marks outside --keep are kept too wherever
the picture still has the same palette colour there - unless --no-marks: in a
pose where the head moves, the base's marks sit where the OLD eyes were, and
carrying them over leaves a glowing patch beside the new face. Such a frame
gets its marks again from its own eyes (rk-derive.ps1 -Boxes).

  python rk-addframe.py <file.rkspr> <base> <new> <picture.png> [--keep x0,y0,x1,y1]... [--no-marks] [--force]
    picture: RGBA, exactly the frame's size (prekey.py makes it).
"""
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, __file__.rsplit('\\', 1)[0] if '\\' in __file__ else '.')
from importlib import util as _u
_spec = _u.spec_from_file_location('rkshift', __file__.replace('rk-addframe.py', 'rk-shift.py'))
_rkshift = _u.module_from_spec(_spec)
_spec.loader.exec_module(_rkshift)


def read_palette(lines):
    pal, on = {}, False
    for raw in lines:
        line = raw.strip()
        if line == '@palette':
            on = True
            continue
        if on:
            if line.startswith('@'):
                break
            if '=' in line and not line.startswith('#'):
                k, _, v = line.partition('=')
                k, v = k.strip(), v.strip()
                if len(k) == 1 and v.startswith('#') and len(v) == 7:
                    pal[k] = tuple(int(v[i:i + 2], 16) for i in (1, 3, 5))
    return pal


def main(a):
    force = '--force' in a
    marks = '--no-marks' not in a
    keeps = []
    rest = []
    i = 0
    while i < len(a):
        if a[i] in ('--force', '--no-marks'):
            i += 1
            continue
        if a[i] == '--keep':
            keeps.append(tuple(int(v) for v in a[i + 1].split(',')))
            i += 2
            continue
        rest.append(a[i])
        i += 1
    path, base, new, pic = rest[:4]

    with open(path, encoding='utf-8', newline='') as fh:
        lines = fh.readlines()
    frames, order, base_of = _rkshift.read_frames(lines)
    if base not in frames:
        raise SystemExit('no frame %s in %s' % (base, path))
    if new in frames and not force:
        raise SystemExit('frame %s already exists (pass --force to replace it)' % new)
    g = _rkshift.resolve(base, frames, base_of)
    h, w = len(g), len(g[0])
    pal = read_palette(lines)
    if not pal:
        raise SystemExit('no @palette in ' + path)

    im = Image.open(pic).convert('RGBA')
    if im.size != (w, h):
        raise SystemExit('picture is %dx%d, the frames are %dx%d' % (im.size + (w, h)))
    px = np.asarray(im, dtype=np.int32)
    keys = list(pal.keys())
    cols = np.array([pal[k] for k in keys], dtype=np.int32)
    # nearest palette colour per opaque cell (squared RGB distance)
    d = ((px[:, :, None, :3] - cols[None, None, :, :]) ** 2).sum(axis=3)
    idx = d.argmin(axis=2)

    out = [row[:] for row in g]
    for y in range(h):
        for x in range(w):
            if any(x0 <= x <= x1 and y0 <= y <= y1 for x0, y0, x1, y1 in keeps):
                continue
            if px[y, x, 3] < 128:
                c = '.'
            else:
                c = keys[idx[y, x]]
            old = g[y][x]
            # a status mark survives where the picture did not change the paint
            if marks and old in '*+' and c != '.':
                continue
            out[y][x] = c
    changed = [y for y in range(h) if out[y] != g[y]]

    if new in frames:
        keep, skip = [], False
        for raw in lines:
            if raw.startswith('@frame '):
                skip = raw.split()[1] == new
            elif raw.startswith('# ' + new + ' - '):
                continue
            if not skip:
                keep.append(raw)
        lines = keep
    nl = '\r\n' if lines and lines[0].endswith('\r\n') else '\n'
    block = [nl, '# %s - added from %s by rk-addframe.py onto %s, nearest colour in this palette; kept: %s%s. %d rows.%s'
             % (new, pic.replace('\\', '/').split('/')[-1], base,
                ' '.join('%d-%d,%d-%d' % (k[0], k[2], k[1], k[3]) for k in keeps) or 'none',
                '' if marks else ', marks not carried over', len(changed), nl),
             '@frame %s from %s%s' % (new, base, nl)]
    block += ['%d = %s%s' % (y, ''.join(out[y]), nl) for y in changed]
    if lines and not lines[-1].endswith('\n'):
        lines[-1] += nl
    with open(path, 'w', encoding='utf-8', newline='') as fh:
        fh.writelines(lines + block)
    print('%s: wrote %s from %s, %d rows changed' % (path, new, base, len(changed)))


if __name__ == '__main__':
    if len(sys.argv) < 5:
        raise SystemExit(__doc__)
    main(sys.argv[1:])
