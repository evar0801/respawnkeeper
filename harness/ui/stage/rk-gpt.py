# -*- coding: utf-8 -*-
"""
rk-gpt.py - bring a ChatGPT image back onto Belka's original canvas.

the operator, 2026-11-14: separate the character from what is behind her with ChatGPT,
have it finish what is behind the moving part, and make the parts with it
afterwards. [R-120]

WHY THIS EXISTS. ChatGPT is good at "remove the right arm and fill in what was
behind it" - the step [R-099 addendum 3] called the hardest and left untested.
What it cannot do is leave the rest of the picture alone: it redraws the whole
image, so the face moves a pixel or two and the colours drift. On a sprite whose
eye layer was hand-painted onto fixed pixels of the face, that is fatal - every
frame would flicker.

So ChatGPT's output is never used as a picture. It is used as a SOURCE for the
region that actually changed, and everything outside that region is copied back
from the original, byte for byte. Drift outside the region cannot reach the
result by construction - the same idea as SetLatentNoiseMask in rk-part.

TWO KINDS OF INPUT, told apart by the file itself (the operator sorts nothing):
  body : no transparency. A full picture with something removed.
         -> align to the original, find what changed, paste only that back.
  part : real transparency. Just the moving piece on an empty canvas.
         -> scale/place it on the original canvas the same way, trim it.

ALIGNMENT. ChatGPT returns its own sizes (1024x1536 and the like), not 896x1152,
and may reframe slightly. A body image is aligned by searching scale and
measuring the shift with phase correlation against the original. A part has too
little in common with the original to align on, so it reuses the placement found
for the newest body image (same source, same request size -> same framing),
and falls back to fit-by-height, centred, when there is none.

  python rk-gpt.py run   <ベルカ folder>          process every new file in 4_*
                         a file whose name carries '_顔が動く' is pasted
                         WITHOUT the .protect.json rects (see FACE_MOVES)
  python rk-gpt.py body  <original> <gpt> <out>  one body image
  python rk-gpt.py part  <original> <gpt> <out>  one part image
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageFilter

# ---- alignment ---------------------------------------------------------------

def _gray(im):
    return np.asarray(im.convert('L'), dtype=np.float32)


def _phase_shift(a, b):
    """Shift (dy, dx) that moves b onto a, and the peak height (0..1)."""
    fa = np.fft.fft2(a - a.mean())
    fb = np.fft.fft2(b - b.mean())
    r = fa * np.conj(fb)
    r /= np.abs(r) + 1e-9
    c = np.real(np.fft.ifft2(r))
    i = np.unravel_index(np.argmax(c), c.shape)
    peak = float(c[i])
    dy, dx = i
    if dy > a.shape[0] // 2:
        dy -= a.shape[0]
    if dx > a.shape[1] // 2:
        dx -= a.shape[1]
    return int(dy), int(dx), peak


def _place(src, size, scale, dx, dy, mode='RGBA'):
    """src scaled by `scale`, pasted on a transparent canvas of `size` with its
    top-left at the centred position plus (dx, dy)."""
    w = max(1, int(round(src.size[0] * scale)))
    h = max(1, int(round(src.size[1] * scale)))
    s = src.convert(mode).resize((w, h), Image.LANCZOS)
    canvas = Image.new(mode, size, (0, 0, 0, 0) if mode == 'RGBA' else 0)
    x = (size[0] - w) // 2 + dx
    y = (size[1] - h) // 2 + dy
    canvas.paste(s, (x, y))
    return canvas


def align(base, gpt):
    """Find scale + shift that put gpt on base's canvas. Coarse search on a
    quarter-size copy (fast, robust), then the shift is measured again at full
    size so the seam lands on the right pixel."""
    bw, bh = base.size
    gw, gh = gpt.size
    lo = min(bw / gw, bh / gh)
    hi = max(bw / gw, bh / gh)
    cands = list(np.linspace(lo * 0.96, hi * 1.04, 17))

    k = 4
    small = (bw // k, bh // k)
    b_s = _gray(base.resize(small, Image.LANCZOS))
    best = None
    for s in cands:
        # On the quarter-size canvas the same framing is scale s / k.
        g = _place(gpt.convert('RGB'), small, s / k, 0, 0, 'RGBA')
        dy, dx, peak = _phase_shift(b_s, _gray(g))
        if best is None or peak > best[0]:
            best = (peak, s, dx * k, dy * k)
    peak, s, dx, dy = best

    # Second pass on scale. The first grid steps about 1.2%, which over the
    # 300px of an arm is 4px - enough to put a part visibly off its shoulder
    # (measured on a synthetic 0.750: the coarse pass alone returned 0.756).
    k2 = 2
    mid = (bw // k2, bh // k2)
    b_m = _gray(base.resize(mid, Image.LANCZOS))
    best = None
    for s2 in np.linspace(s - 0.015, s + 0.015, 13):
        g = _place(gpt.convert('RGB'), mid, s2 / k2, 0, 0, 'RGBA')
        ddy, ddx, pk = _phase_shift(b_m, _gray(g))
        if best is None or pk > best[0]:
            best = (pk, s2, ddx * k2, ddy * k2)
    peak, s, dx, dy = best

    # Full-size refinement of the shift at the chosen scale.
    g = _place(gpt.convert('RGB'), base.size, s, dx, dy, 'RGBA')
    ddy, ddx, peak2 = _phase_shift(_gray(base), _gray(g))
    if abs(ddx) <= 2 * k and abs(ddy) <= 2 * k:
        dx += ddx
        dy += ddy
    return {'scale': float(s), 'dx': int(dx), 'dy': int(dy), 'peak': round(float(peak), 4)}


# ---- body: paste back only what changed ---------------------------------------

def _clean(mask, open_px=4, close_px=10):
    # Opening removes the speckle that redraw drift leaves everywhere; closing
    # fills the holes inside the real change. Square windows - generous, cheap.
    o = 2 * open_px + 1
    c = 2 * close_px + 1
    m = mask.filter(ImageFilter.MinFilter(o)).filter(ImageFilter.MaxFilter(o))
    m = m.filter(ImageFilter.MaxFilter(c)).filter(ImageFilter.MinFilter(c))
    return m


def _fill_holes(mask):
    # Anything the change ENCLOSES belongs to the change. Found on the first
    # real ChatGPT picture: a black tablet held over a black dress differs from
    # the original only at its rim and the hands, so the middle of the tablet
    # stayed the old dress and the tablet came out hollow. Flood the outside
    # from the border; whatever the flood cannot reach is a hole.
    w, h = mask.size
    pad = Image.new('L', (w + 2, h + 2), 0)
    pad.paste(mask, (1, 1))
    from PIL import ImageDraw
    ImageDraw.floodfill(pad, (0, 0), 128)
    a = np.asarray(pad, dtype=np.uint8)[1:-1, 1:-1]
    return Image.fromarray(np.where(a == 128, 0, 255).astype(np.uint8), 'L')


def _hull(mask):
    """The convex hull of everything in the mask, filled.

    Why: filling holes was not enough on the real picture. A tablet held in
    both hands shows up as TWO islands (each hand plus its edge of the tablet)
    with the black middle between them unchanged against the black dress, so
    there is no enclosed hole to fill. What ChatGPT redrew is one pose - arms,
    tablet, chest - and inside that span its picture is self-consistent, so
    the span is what is taken. Monotone chain on the boundary points."""
    a = np.asarray(mask) > 127
    if not a.any():
        return mask
    ys, xs = np.nonzero(a)
    pts = sorted(set(zip(xs.tolist(), ys.tolist())))
    if len(pts) < 3:
        return mask

    def cross(o, p, q):
        return (p[0] - o[0]) * (q[1] - o[1]) - (p[1] - o[1]) * (q[0] - o[0])
    lower, upper = [], []
    for p in pts:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)
    for p in reversed(pts):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)
    poly = lower[:-1] + upper[:-1]
    out = Image.new('L', mask.size, 0)
    from PIL import ImageDraw
    ImageDraw.Draw(out).polygon(poly, fill=255)
    return out


def _protect_mask(size, rects):
    m = np.zeros((size[1], size[0]), dtype=bool)
    for r in rects or []:
        x0, y0, x1, y1 = (int(v) for v in r)
        m[max(0, y0):min(size[1], y1 + 1), max(0, x0):min(size[0], x1 + 1)] = True
    return m


def body(base_path, gpt_path, out_path, mask_path=None, threshold=48, grow=8, feather=3,
         protect=None, close_px=24, hull=True):
    base = Image.open(base_path).convert('RGB')
    gpt = Image.open(gpt_path).convert('RGB')
    t = align(base, gpt)
    placed = _place(gpt, base.size, t['scale'], t['dx'], t['dy'], 'RGBA')
    covered = np.asarray(placed.split()[3]) > 0
    g = np.asarray(placed.convert('RGB'), dtype=np.int16)
    b = np.asarray(base, dtype=np.int16)

    if mask_path:
        # Painted on ChatGPT's picture (the file the operator has open) -> moved with the
        # same placement; painted on the original -> used as it is.
        pm = Image.open(mask_path).convert('L')
        if pm.size == gpt.size:
            m = _place(pm, base.size, t['scale'], t['dx'], t['dy'], 'L')
        else:
            m = pm.resize(base.size)
        m = m.point(lambda v: 255 if v > 128 else 0)
        how = 'painted'
    else:
        # Compared on lightly blurred copies: what is left after a 2px blur is
        # a change of SHAPE, not the resampling noise of ChatGPT's redraw.
        gb = np.asarray(placed.convert('RGB').filter(ImageFilter.GaussianBlur(2)), dtype=np.int16)
        bb = np.asarray(base.filter(ImageFilter.GaussianBlur(2)), dtype=np.int16)
        d = np.abs(gb - bb).max(axis=2)
        raw = ((d > threshold) & covered).astype(np.uint8) * 255
        # close_px 24, not 10: a hand on each side of a tablet is two islands
        # 60-100px apart on a 896px canvas, and they only become one region
        # whose inside can be filled once the gap between them is bridged.
        m0 = _fill_holes(_clean(Image.fromarray(raw, 'L'), 4, close_px))
        m = _hull(m0) if hull else m0
        how = 'diff>%d%s' % (threshold, '+hull' if hull else '')
        t['hull_ratio'] = round(float((np.asarray(m) > 127).sum()) / max(1, (np.asarray(m0) > 127).sum()), 2)

    m = m.filter(ImageFilter.MaxFilter(2 * grow + 1)).filter(ImageFilter.GaussianBlur(feather))
    a = (np.asarray(m, dtype=np.float32) / 255.0) * covered
    # Never paste over what another layer is pinned to (Belka's hand-painted
    # eye layer sits on fixed pixels of this canvas): those cells stay the
    # original whatever the mask says. Read from "<original>.protect.json".
    a[_protect_mask(base.size, protect)] = 0.0
    out = (b * (1 - a[..., None]) + g * a[..., None]).round().clip(0, 255).astype(np.uint8)
    Image.fromarray(out, 'RGB').save(out_path)

    inside = a > 0.5
    outside = (~inside) & covered
    drift = float(np.abs(g - b).max(axis=2)[outside].mean()) if outside.any() else 0.0
    t.update({'kind': 'body', 'mask': how, 'changed_pct': round(100.0 * inside.mean(), 2),
              'drift_outside': round(drift, 1)})
    _check_sheet([base, placed.convert('RGB'), _outline(Image.fromarray(out), inside)],
                 os.path.splitext(out_path)[0] + '_確認.png')
    return t


# ---- part: transparent piece on the original canvas ---------------------------

def _alpha_of(im):
    """Real transparency if ChatGPT gave it; otherwise key out a flat ground.
    Returns (alpha L image, how)."""
    im = im.convert('RGBA')
    a = im.split()[3]
    lo, hi = a.getextrema()
    if lo < 250:
        return a, 'alpha'
    rgb = np.asarray(im.convert('RGB'), dtype=np.int16)
    border = np.concatenate([rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]])
    bg = np.median(border, axis=0)
    spread = float(np.abs(border - bg).max(axis=1).mean())
    if spread > 24:
        raise SystemExit('この絵は背景が透明でも単色でもありません（縁の色のばらつき %.0f）。'
                         'ChatGPT に「背景は透明で」と頼み直してください。' % spread)
    d = np.abs(rgb - bg).max(axis=2)
    m = Image.fromarray(((d > 30) * 255).astype(np.uint8), 'L')
    return _clean(m, 1, 3), 'keyed %s' % ','.join(str(int(v)) for v in bg)


def part(base_path, gpt_path, out_path, place=None):
    base = Image.open(base_path).convert('RGB')
    src = Image.open(gpt_path)
    a, how = _alpha_of(src)
    rgba = src.convert('RGBA')
    rgba.putalpha(a)
    if place is None:
        s = base.size[1] / src.size[1]
        place = {'scale': s, 'dx': 0, 'dy': 0, 'from': 'fit-height'}
    out = _place(rgba, base.size, place['scale'], place['dx'], place['dy'], 'RGBA')
    # Hard edge, as in rk-part's cut: a soft rim drags the ground along when the
    # part moves.
    al = out.split()[3].point(lambda v: 255 if v > 128 else 0)
    out.putalpha(al)
    out.save(out_path)
    box = al.getbbox()
    res = {'kind': 'part', 'alpha': how, 'scale': place['scale'], 'dx': place['dx'],
           'dy': place['dy'], 'placement': place.get('from', 'body'), 'box': box}
    if box:
        out.crop(box).save(os.path.splitext(out_path)[0] + '_trim.png')
    return res, out


# ---- looking at it -------------------------------------------------------------

def _outline(im, inside):
    m = Image.fromarray((inside * 255).astype(np.uint8), 'L')
    edge = np.asarray(m.filter(ImageFilter.FIND_EDGES)) > 0
    arr = np.asarray(im.convert('RGB')).copy()
    arr[edge] = (255, 0, 200)
    return Image.fromarray(arr, 'RGB')


def _check_sheet(ims, path, h=576):
    # Three panels side by side at half size: original / ChatGPT placed /
    # result with the pasted region outlined. Judge on the result, never on the
    # ChatGPT panel - a lone picture always looks fine.
    sc = [im.resize((int(im.size[0] * h / im.size[1]), h), Image.LANCZOS) for im in ims]
    w = sum(s.size[0] for s in sc) + 8 * (len(sc) - 1)
    sheet = Image.new('RGB', (w, h), (24, 24, 24))
    x = 0
    for s in sc:
        sheet.paste(s.convert('RGB'), (x, 0))
        x += s.size[0] + 8
    sheet.save(path)


# ---- the folder run -------------------------------------------------------------

def _folder(root, digit):
    for n in sorted(os.listdir(root)):
        p = os.path.join(root, n)
        if os.path.isdir(p) and n.startswith(digit + '_'):
            return p
    return None


def _original_for(root, name):
    src = _folder(root, '1')
    pick = name[0] if name[:1].isdigit() and name[1:2] == '_' else '1'
    for n in sorted(os.listdir(src)):
        if n.startswith(pick + '_') and n.lower().endswith('.png') and '下敷き' not in n:
            return os.path.join(src, n)
    raise SystemExit('1_元絵 に %s_ で始まる絵がありません' % pick)


# A pose where the HEAD moves (rising, standing, leaning in) cannot keep the
# original face: the protect rects would paste the old, tilted face over the new
# one and leave a seam across it - which is exactly what the first Gemini pose
# (2026-12-18, rising from the chair) did. Such a frame hides the eye layer and
# uses the eyes drawn in the body instead, so nothing needs protecting.
# The say-so is in the file name because that is the one thing the operator already
# types: '1_A_立つ_顔が動く.png'. The mark is dropped from the output name, so
# build-belka.ps1 keeps reading 'ChatGPT_1_A_立つ_体.png' either way.
FACE_MOVES = '_顔が動く'


def run(root):
    gdir = _folder(root, '4')
    if not gdir:
        gdir = os.path.join(root, '4_ChatGPTの結果')
        os.makedirs(gdir)
        print('4_ChatGPTの結果 を作りました。ChatGPT の絵をここに保存してから、もう一度押してください。')
        return 0
    outdir = _folder(root, '3') or os.path.join(root, '3_AI仕上げ')
    os.makedirs(outdir, exist_ok=True)
    # "<name>_範囲.png" is not an input: it is the operator's own say over WHERE to paste
    # (white = take ChatGPT's pixels). The automatic range is a colour
    # difference, and a change that stays close to the old colours slips under
    # it - measured on a synthetic edit, 84% of the changed area was caught.
    files = [f for f in sorted(os.listdir(gdir), key=lambda n: os.path.getmtime(os.path.join(gdir, n)))
             if f.lower().endswith(('.png', '.webp', '.jpg', '.jpeg'))
             and not os.path.splitext(f)[0].endswith('_範囲')]
    if not files:
        print('4_ChatGPTの結果 に絵がありません。')
        return 0
    # Bodies before parts: a part borrows the placement found for a body, so a
    # part saved first (or copied in with the same timestamp) would otherwise
    # fall back to fit-by-height and land a few pixels off. Measured: 5px.
    def _is_part(n):
        return Image.open(os.path.join(gdir, n)).convert('RGBA').split()[3].getextrema()[0] < 250
    files = [f for f in files if not _is_part(f)] + [f for f in files if _is_part(f)]

    place_file = os.path.join(outdir, '_chatgpt_placement.json')
    last_place = None
    if os.path.exists(place_file):
        with open(place_file, encoding='utf-8') as fh:
            last_place = json.load(fh)

    done = 0
    for f in files:
        src = os.path.join(gdir, f)
        stem = os.path.splitext(f)[0]
        face_moves = FACE_MOVES in stem
        painted = os.path.join(gdir, stem + '_範囲.png')
        stem = stem.replace(FACE_MOVES, '')
        has_alpha = Image.open(src).convert('RGBA').split()[3].getextrema()[0] < 250
        kind = 'パーツ' if has_alpha else '体'
        out = os.path.join(outdir, 'ChatGPT_%s_%s.png' % (stem, kind))
        newest = os.path.getmtime(src)
        if os.path.exists(painted):
            newest = max(newest, os.path.getmtime(painted))
        if os.path.exists(out) and os.path.getmtime(out) >= newest:
            continue
        base = _original_for(root, f)
        print('')
        print('■ %s  （%s として取り込みます・元絵 %s）' % (f, kind, os.path.basename(base)))
        if has_alpha:
            res, _ = part(base, src, out, last_place)
            print('  置き方: %s  倍率 %.3f  ずらし (%d, %d)' % (
                res['placement'], res['scale'], res['dx'], res['dy']))
            print('  パーツの範囲: %s' % (res['box'],))
        else:
            pfile = os.path.splitext(base)[0] + '.protect.json'
            protect = None
            if face_moves:
                print('  守る範囲: なし（名前に %s があるので、顔も新しい絵のまま使います）' % FACE_MOVES)
            elif os.path.exists(pfile):
                with open(pfile, encoding='utf-8') as fh:
                    protect = json.load(fh).get('rects')
                print('  守る範囲: %s（%d 個）' % (os.path.basename(pfile), len(protect or [])))
            res = body(base, src, out, painted if os.path.exists(painted) else None, protect=protect)
            if res['mask'] == 'painted':
                print('  範囲: %s の白い所を使いました' % os.path.basename(painted))
            print('  位置合わせ: 倍率 %.3f  ずらし (%d, %d)  一致度 %.3f' % (
                res['scale'], res['dx'], res['dy'], res['peak']))
            print('  元絵から差し替えた範囲: 画面の %.1f%%' % res['changed_pct'])
            if res.get('hull_ratio', 1) > 3:
                print('  ⚠ 変わった所を包んだら %.1f 倍に広がりました。離れた所の小さな変化を拾っている可能性があります。_確認.png を見てください。' % res['hull_ratio'])
            print('  範囲の外で ChatGPT が描き変えていた量（平均の色の差）: %.1f  ← 外側は元絵のまま使うので結果には入りません' % res['drift_outside'])
            if res['changed_pct'] > 35:
                print('  ⚠ 差し替えた範囲が広すぎます。ChatGPT が絵全体を描き変えた可能性があります。Claude に見せてください。')
            last_place = {'scale': res['scale'], 'dx': res['dx'], 'dy': res['dy'], 'from': f}
            with open(place_file, 'w', encoding='utf-8') as fh:
                json.dump(last_place, fh, ensure_ascii=False)
        print('  → %s' % os.path.basename(out))
        done += 1
    if done == 0:
        print('新しい絵はありませんでした（取り込み済み）。')
    return 0


if __name__ == '__main__':
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    mode = sys.argv[1]
    if mode == 'run':
        sys.exit(run(sys.argv[2]))
    elif mode == 'body':
        print(json.dumps(body(sys.argv[2], sys.argv[3], sys.argv[4],
                              sys.argv[5] if len(sys.argv) > 5 else None), ensure_ascii=False))
    elif mode == 'part':
        res, _ = part(sys.argv[2], sys.argv[3], sys.argv[4])
        print(json.dumps(res, ensure_ascii=False, default=str))
    else:
        raise SystemExit('unknown mode: ' + mode)
