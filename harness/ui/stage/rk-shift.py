# -*- coding: utf-8 -*-
"""
rk-shift.py - add a frame to an .rkspr that is an existing frame with one
rectangle moved up or down by a few cells. [R-121]

WHY. Breathing is the shoulders and chest rising one cell and settling. That is
not a new drawing - it is the picture that is already there, moved. Drawing it
would cost a frame of hand work per pose; deriving it costs nothing and cannot
drift from the original, because every cell it writes is a cell of the base.

WHY A RECTANGLE AND NOT A CUT-OUT PART. A part on its own layer would need the
body under it painted where the part used to be. Moving rows inside the same
frame needs nothing painted: shifting up by one leaves the bottom row of the
rectangle as it was, which is the same picture one row lower - invisible at
this size. The top edge must sit BELOW anything another layer is aligned to
(the eye layer sits on rows 40-60 of belka), or that layer comes adrift.

The frame is written as "@frame <new> from <base>" with only the rows that
changed, the same form rk-derive.ps1 writes, so the file stays readable and a
re-derive of the base carries through.

  python rk-shift.py <file.rkspr> <base> <new> <x0> <y0> <x1> <y1> <dy> [--force]
    x0..x1, y0..y1 inclusive, in cells. dy < 0 moves up.
"""
import sys


def read_frames(lines):
    frames, order, cur, base_of = {}, [], None, {}
    for raw in lines:
        line = raw.rstrip('\r\n')
        if line.startswith('@frame '):
            parts = line.split()
            cur = parts[1]
            order.append(cur)
            frames[cur] = []
            base_of[cur] = parts[3] if len(parts) >= 4 and parts[2] == 'from' else None
            continue
        if line.startswith('@'):
            cur = None
            continue
        if cur is None or not line or line.startswith('#'):
            continue
        frames[cur].append(line)
    return frames, order, base_of


def resolve(name, frames, base_of, memo=None):
    memo = {} if memo is None else memo
    if name in memo:
        return memo[name]
    b = base_of.get(name)
    if b is None:
        grid = [list(r) for r in frames[name]]
    else:
        grid = [row[:] for row in resolve(b, frames, base_of, memo)]
        for r in frames[name]:
            k, _, v = r.partition('=')
            grid[int(k.strip())] = list(v.strip())
    memo[name] = grid
    return grid


def main(a):
    force = '--force' in a
    a = [x for x in a if x != '--force']
    path, base, new = a[0], a[1], a[2]
    x0, y0, x1, y1, dy = (int(v) for v in a[3:8])
    with open(path, encoding='utf-8', newline='') as fh:
        lines = fh.readlines()
    frames, order, base_of = read_frames(lines)
    if base not in frames:
        raise SystemExit('no frame %s in %s' % (base, path))
    if new in frames and not force:
        raise SystemExit('frame %s already exists (pass --force to replace it)' % new)

    g = resolve(base, frames, base_of)
    h, w = len(g), len(g[0])
    if not (0 <= x0 <= x1 < w and 0 <= y0 <= y1 < h and 0 <= y0 + dy and y1 + dy < h):
        raise SystemExit('rectangle %d,%d-%d,%d moved by %d leaves the %dx%d frame' % (x0, y0, x1, y1, dy, w, h))
    out = [row[:] for row in g]
    # Copy in the order that never reads a cell already written.
    ys = range(y0, y1 + 1) if dy < 0 else range(y1, y0 - 1, -1)
    for y in ys:
        out[y + dy][x0:x1 + 1] = g[y][x0:x1 + 1]
    changed = [y for y in range(h) if out[y] != g[y]]

    if new in frames:  # --force: drop the old block, keep everything else
        keep, skip = [], False
        for raw in lines:
            if raw.startswith('@frame '):
                skip = raw.split()[1] == new
            elif raw.startswith('# ' + new + ' - '):
                continue
            if not skip:
                keep.append(raw)
        lines = keep
    block = ['\n', '# %s - derived from %s by rk-shift.py: cells %d-%d x %d-%d moved %+d row(s). %d rows.\n'
             % (new, base, x0, x1, y0, y1, dy, len(changed)),
             '@frame %s from %s\n' % (new, base)]
    block += ['%d = %s\n' % (y, ''.join(out[y])) for y in changed]
    # Keep the file's own line ending - belka.rkspr is CRLF, and a block of LF
    # rows appended to it leaves a file with two conventions in it.
    nl = '\r\n' if lines and lines[0].endswith('\r\n') else '\n'
    block = [b.replace('\n', nl) for b in block]
    if lines and not lines[-1].endswith('\n'):
        lines[-1] += nl
    with open(path, 'w', encoding='utf-8', newline='\n') as fh:
        fh.writelines(lines + block)
    print('%s: wrote %s from %s, %d rows changed' % (path, new, base, len(changed)))


if __name__ == '__main__':
    if len(sys.argv) < 9:
        raise SystemExit(__doc__)
    main(sys.argv[1:])
