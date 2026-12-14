#!/usr/bin/env python3
"""sprite2tms.py - turn multicolor sprite frames into TMS9918A 16x16 hardware sprites.

Usage:
  sprite2tms.py <out.asm> <label> [options] frame1.png [frame2.png ...]

Options:
  --map RRGGBB=N    force a source color to TMS color N (1-15); repeatable.
                    Unmapped colors use the nearest TMS color. Black = transparent.
  --flip            also emit horizontally mirrored copies of every frame
                    (frame order: originals, then mirrored ones).
  --max-per-line N  sprites allowed on one scanline (hardware limit 4, the default).
  --preview F.png   write an enlarged picture of the result (before / after).

TMS9918A sprites are 16x16 and one color each, and only 4 may share a scanline.
A frame is cut into 16-row bands. Within each band the script picks which colors
get sprites (one sprite = 16 px wide, two = 32 px) so that no scanline exceeds the
limit, and redraws pixels of dropped colors with the closest kept color (or leaves
them transparent), choosing the band layout with the least visible change.

Frames that are exact 2x/3x... enlargements are scaled down first. Frames are
aligned on their bottom row (the feet) and their left edge.

Output (sjasmplus):
  <label>_patterns / <label>_PATTERN_BYTES   sprite pattern data, 32 bytes each
  <LABEL>_WIDTH / <LABEL>_HEIGHT             size in pixels (height: tallest frame,
                                             top pixel row down to the feet row)
  <label>_frames                             dw pointer per frame
  frame: db count, then count x (dy, dx, pattern number, color)
         dy is relative to the bottom row (dy=0: sprite top on the feet row),
         dx is relative to the left edge (0..16, so x+dx never wraps for x<=239)
"""
import argparse, itertools, sys
import numpy as np
from PIL import Image

TMS = np.array([(0,0,0), (0,0,0), (33,200,66), (94,220,120), (84,85,237), (125,118,252),
                (212,82,77), (66,235,245), (252,85,84), (255,121,120), (212,193,84),
                (230,206,128), (33,176,59), (201,91,186), (204,204,204), (255,255,255)], float)
DIST = ((TMS[:, None, :] - TMS[None, :, :]) ** 2).sum(-1)   # DIST[a, b]
SP = 16

def die(msg):
    sys.exit(f"sprite2tms: error: {msg}")

def load(path, cmap):
    im = Image.open(path).convert("RGBA")
    a = np.array(im)
    # undo integer enlargement (both axes)
    for k in range(8, 1, -1):
        h, w = a.shape[:2]
        if h % k == 0 and w % k == 0:
            small = a[::k, ::k]
            if np.array_equal(np.repeat(np.repeat(small, k, 0), k, 1), a):
                a = small
                break
    h, w = a.shape[:2]
    idx = np.zeros((h, w), int)
    for y in range(h):
        for x in range(w):
            r, g, b, al = a[y, x]
            if al < 128 or (r, g, b) == (0, 0, 0):
                continue
            key = (int(r), int(g), int(b))
            if key not in cmap:
                d = ((TMS[2:] - key) ** 2).sum(1)
                cmap[key] = int(d.argmin()) + 2
            idx[y, x] = cmap[key]
    rows = np.nonzero(idx.any(1))[0]
    if len(rows) == 0:
        die(f"{path}: frame is empty")
    return idx[: rows[-1] + 1]             # crop below the feet

def options(colmask, W):
    """Ways to cover one color in a band: (n_sprites, [dx...])."""
    xs = np.nonzero(colmask.any(0))[0]
    lo, hi = int(xs[0]), int(xs[-1])
    opts = [(0, [])]
    maxdx = max(0, W - SP)
    cand = {0, maxdx, min(lo, maxdx), max(0, min(hi - SP + 1, maxdx)), maxdx // 2}
    for dx in sorted(cand):
        opts.append((1, [dx]))
    if W > SP:
        opts.append((2, [0, SP]))
    return opts

def solve_band(band, W, limit):
    """Best colour/sprite choice for one band (<=16 rows). Returns (cost, sprites, final)."""
    colors = [c for c in np.unique(band) if c]
    if not colors:
        return 0.0, [], band.copy()
    H = band.shape[0]
    xs = np.arange(W)
    per_color = {c: options(band == c, W) for c in colors}
    best = None
    for combo in itertools.product(*(per_color[c] for c in colors)):
        if sum(o[0] for o in combo) > limit:
            continue
        # cost of every pixel under this combo
        cover = np.zeros((16, W), bool)   # per kept colour: covered columns
        cand_cost = np.full(band.shape + (len(colors) + 1,), np.inf)
        cand_cost[..., -1] = DIST[band, 0]              # leave transparent
        for i, (c, (n, dxs)) in enumerate(zip(colors, combo)):
            if n == 0:
                continue
            colmask = np.zeros(W, bool)
            for dx in dxs:
                colmask[(xs >= dx) & (xs < dx + SP)] = True
            cand_cost[:, colmask, i] = DIST[band[:, colmask], c]
        cost = cand_cost.min(-1)[band > 0].sum()
        n = sum(o[0] for o in combo)
        if best is None or (cost, n) < best[:2]:
            best = (cost, n, combo, cand_cost)
    cost, n, combo, cand_cost = best
    choice = cand_cost.argmin(-1)
    final = np.where(band > 0, np.array(colors + [0])[choice], 0)
    sprites = []
    for c, (k, dxs) in zip(colors, combo):
        for dx in dxs:
            win = final[:, dx:dx + SP] == c
            if win.any():
                m = np.zeros((SP, SP), bool)
                m[:H, :win.shape[1]] = win
                sprites.append((c, dx, m))
    return cost, sprites, final

def solve_frame(idx, limit):
    H, W = idx.shape
    if W > 2 * SP:
        die(f"frames wider than {2 * SP} px are not supported (got {W})")
    first = int(np.nonzero(idx.any(1))[0][0])
    cache = {}
    def band_at(s):
        if s not in cache:
            rows = range(max(s, 0), min(s + SP, H))
            band = np.zeros((SP, W), int)
            for r in rows:
                band[r - s] = idx[r]
            cache[s] = solve_band(band, W, limit)
        return cache[s]
    best = None
    for a0 in range(first - SP + 1, first + 1):
        starts = list(range(a0, H, SP))
        cost = sum(band_at(s)[0] for s in starts)
        n = sum(len(band_at(s)[1]) for s in starts)
        if best is None or (cost, n) < best[:2]:
            best = (cost, n, starts)
    _, _, starts = best
    sprites, final = [], np.zeros_like(idx)
    for s in starts:
        _, sp, fb = band_at(s)
        for c, dx, m in sp:
            sprites.append((s - H + 1, dx, c, m))       # dy relative to the feet row
        for r in range(SP):
            if 0 <= s + r < H:
                final[s + r] = fb[r]
    return sprites, final

def pattern_bytes(m):
    out = []
    for half in (0, 8):                       # left column, then right column
        for r in range(SP):                   # TL rows 0-7, BL rows 8-15 (and TR, BR)
            bits = 0
            for x in range(8):
                bits = (bits << 1) | int(m[r, half + x])
            out.append(bits)
    return out

def main():
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument("out"); ap.add_argument("label"); ap.add_argument("frames", nargs="+")
    ap.add_argument("--map", action="append", default=[])
    ap.add_argument("--flip", action="store_true")
    ap.add_argument("--max-per-line", type=int, default=4)
    ap.add_argument("--preview")
    a = ap.parse_args()
    cmap = {}
    for m in a.map:
        rgb, n = m.split("=")
        cmap[tuple(int(rgb[i:i + 2], 16) for i in (0, 2, 4))] = int(n)
    frames = [load(f, cmap) for f in a.frames]
    W = max(f.shape[1] for f in frames)
    frames = [np.pad(f, ((0, 0), (0, W - f.shape[1]))) for f in frames]
    if a.flip:
        frames += [f[:, ::-1] for f in frames]

    patterns, pat_index, out_frames, finals = [], {}, [], []
    for f in frames:
        sprites, final = solve_frame(f, a.max_per_line)
        finals.append(final)
        entries = []
        for dy, dx, c, m in sprites:
            pb = tuple(pattern_bytes(m))
            if pb not in pat_index:
                pat_index[pb] = len(patterns); patterns.append(pb)
            entries.append((dy, dx, pat_index[pb] * 4, c))
        out_frames.append(entries)
    if len(patterns) > 64:
        die(f"needs {len(patterns)} 16x16 patterns; the VDP holds 64")

    H_vis = max(f.shape[0] - int(np.nonzero(f.any(1))[0][0]) for f in frames)
    L = [f"; Generated by sprite2tms.py from {' '.join(a.frames)} - do not edit",
         f"{a.label.upper()}_FRAMES equ {len(out_frames)}",
         f"{a.label.upper()}_PATTERN_BYTES equ {len(patterns) * 32}",
         f"{a.label.upper()}_WIDTH equ {W}",
         f"{a.label.upper()}_HEIGHT equ {H_vis}   ; tallest frame, top pixel row to feet row",
         f"{a.label}_frames:"]
    L += [f"        dw {a.label}_f{i}" for i in range(len(out_frames))]
    for i, e in enumerate(out_frames):
        L.append(f"{a.label}_f{i}:  ; {len(e)} sprites")
        L.append(f"        db {len(e)}")
        for dy, dx, p, c in e:
            L.append(f"        db {dy & 0xFF:3}, {dx:2}, {p:3}, {c:2}   ; dy={dy}")
    L.append(f"{a.label}_patterns:")
    for p in patterns:
        L.append("        db " + ",".join(f"${b:02X}" for b in p))
    open(a.out, "w").write("\n".join(L) + "\n")

    worst = 0
    for f in out_frames:
        lines = {}
        for dy, *_ in f:
            for r in range(dy, dy + SP):
                lines[r] = lines.get(r, 0) + 1
        worst = max(worst, max(lines.values()))
    print(f"{a.out}: {len(out_frames)} frames, {sum(map(len, out_frames))} sprites, "
          f"{len(patterns)} patterns, max {worst} per scanline")

    if a.preview:
        H = max(f.shape[0] for f in frames)
        S, gap = 6, 4
        img = np.full((2 * H + gap, len(frames) * (W + gap), 3), 64, np.uint8)
        for i, (src, fin) in enumerate(zip(frames, finals)):
            for row, data in ((0, src), (H + gap, fin)):
                h = data.shape[0]
                img[row + H - h: row + H, i * (W + gap): i * (W + gap) + W] = TMS[data].astype(np.uint8)
        Image.fromarray(img).resize((img.shape[1] * S, img.shape[0] * S), Image.NEAREST).save(a.preview)

if __name__ == "__main__":
    main()
