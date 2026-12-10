"""Greenhouse trim: the moulded panel an occupant sees on the pillars and roof rails, as one smooth sheet.

Why: the cabin liner (cabin_liner.py) is the boundary of voxelised cabin air, cut where body would show. Above the
belt it hugs every fold of the body's inner skin and its edges follow a per-vertex verdict, so the pillars came out
crumpled with ragged edges. Real pillar trim is a smooth moulding with clean window openings.

The sheet is a height field around the cabin's long axis (x = 0, z = belt): rays fan out from the axis over the top
half (theta -90..90 deg, 0 = straight up) at every y. Where they meet body the sheet runs `gap` inside it, smoothed;
where they meet glass (or nothing) it has a window opening, outlined along a smoothed contour that overlaps the
glass by `overlap`. A reveal runs from each opening's edge straight out to the glass, so no glancing view slips
between the sheet and the body. The liner's upper faces the sheet replaces (between it and the body) are removed;
the liner stays below the belt, ahead of the windshield base and behind the rear glass.
"""
import math

import bmesh
import numpy as np
from mathutils import Vector
from scipy import ndimage
from skimage import measure


def build(tree, is_glass, belt_z, y0, y1, liner_upper=None, gap=0.1, overlap=0.05, step=0.08, r_min=0.5,
          blackout=0.35, min_area=0.05, snap_tol=0.03, keep_sill=0.3, keep_ends=0.5, relax=20, flush=0.01, slope=0.15, pillar_w=1.2, band_k=8, header_fill=0.8,
          log=print,
          debug=None):
    """tree: BVH of body + glass (world, studs); is_glass[i]: triangle i is glass. Returns (sheet bmesh, faces of
    liner_upper removed) or (None, reason)."""
    r_ref = 1.6
    # not right at the glass's ends: rays there meet an upright tailgate glass or the cowl edge on, and the sheet's last
    # row slipped out through the shell (the liner keeps the ends anyway, keep_ends)
    ys = np.arange(y0 + step, y1 - step + 1e-6, step)
    th = np.linspace(-math.pi / 2, math.pi / 2, max(8, int(math.ceil(math.pi * r_ref / step)) + 1))
    ny, nt = len(ys), len(th)
    first = np.full((ny, nt), np.inf)      # first thing out from the axis (body or glass)
    kind = np.zeros((ny, nt), np.uint8)    # 0 nothing, 1 body, 2 glass
    near = np.full((ny, nt), np.inf)       # something right by the axis that the ray looked past
    mounted = np.zeros((ny, nt), bool)     # body with glass right behind it: a part mounted on the glass
    gr = np.full((ny, nt), np.nan)         # radius of the glass where a ray meets glass first, of the body otherwise:
    br = np.full((ny, nt), np.nan)         # two smooth surfaces, which the ray grid samples as a staircase at an edge
    def cast(y, t):
        """What the ray from the axis at (y, theta) meets: kind (0 nothing, 1 body, 2 glass), first radius, nearest
        thing it looked past, body mounted on glass, glass radius if glass came first, body radius if body did."""
        d = Vector((math.sin(t), 0.0, math.cos(t)))
        org, gone = Vector((0.0, y, belt_z)), 0.0
        glass_at, nr, mt = None, np.inf, False
        for _ in range(8):
            h = tree.ray_cast(org, d, 8.0 - gone)
            if h[0] is None:
                break
            r = gone + h[3]
            org, gone = h[0] + d * 0.002, r + 0.002
            if r < r_min:                       # something on the axis itself (a cowl underside): look past it
                nr = min(nr, r)
                continue
            if is_glass[h[2]]:
                if glass_at is None:
                    glass_at = r
                continue
            if glass_at is None:
                o2, left = h[0] + d * 0.002, 0.6       # glass behind, through thin layers (the X7: mount housing,
                for _ in range(3):                      # then a blacked-out band modelled 0.01 under the glass)
                    g = tree.ray_cast(o2, d, left)
                    if g[0] is None:
                        break
                    if is_glass[g[2]]:
                        mt = True
                        break
                    o2, left = g[0] + d * 0.002, left - g[3] - 0.002
                return 1, r, nr, mt, np.nan, r
            # blacked-out glass: body right behind it is a pillar
            return (1 if r - glass_at < blackout else 2), glass_at, nr, mt, glass_at, np.nan
        if glass_at is not None:
            return 2, glass_at, nr, mt, glass_at, np.nan
        return 0, np.inf, nr, mt, np.nan, np.nan

    for i, y in enumerate(ys):
        for j, t in enumerate(th):
            kind[i, j], first[i, j], near[i, j], mounted[i, j], gr[i, j], br[i, j] = cast(y, t)
    body = kind == 1
    # the windshield's header runs straight across, as in a real car: in its middle half, a part mounted on the glass
    # that juts forward of the glass's rearmost reach (the X7's mirror mount and sensor housing) is window. Not the roof
    # itself (that bared its inside: Kaze leaks 0.17 -> 0.25), nor wider than the middle half (that reached back into
    # the corners and bared loose pieces of the housing).
    lab, _ = ndimage.label(~body)
    if (lab[-1] > 0).any():
        ws = lab == np.bincount(lab[-1][lab[-1] > 0]).argmax()     # the window that reaches the front end
        cols = np.nonzero(ws.any(0))[0]
        mid = cols[len(cols) // 4: len(cols) - len(cols) // 4]
        if len(mid):
            back = ws[:, mid].argmax(0)                 # rearmost window row in each middle column
            for j, b in zip(mid, back):
                if b - back.min() <= int(round(header_fill / step)):   # deeper: a glass roof joined on, not a mount
                    fill = np.arange(back.min(), b)[mounted[back.min():b, j]]
                    body[fill, j] = False
                    kind[fill, j] = 2
    if body.mean() < 0.2:
        return None, f"only {body.mean():.0%} of the greenhouse is body (an open car?)"
    cell = step * step
    # specks: a few body samples in a window (a sensor behind the glass) and slits of glass or nothing in the body
    # (panel gaps) are noise, not pillars and windows. A long thin body strip is real, though: a door's divider bar
    # between its glass and a quarter glass (wiped out, it left gaps to the outside beside the bar).
    for want in (True, False):
        lab, n = ndimage.label(body == want)
        if n:
            size = ndimage.sum(np.ones_like(lab), lab, index=np.arange(1, n + 1)) * cell
            speck = size < min_area
            if want:
                span = [max((sl[0].stop - sl[0].start) * step, (sl[1].stop - sl[1].start) * step) for sl in
                        ndimage.find_objects(lab)]
                speck &= np.array(span) < 0.4
            body[np.isin(lab, 1 + np.nonzero(speck)[0])] = not want
    # where the sheet is: a smoothed signed distance to the window outlines, pushed out over the glass by overlap
    samp = (step, r_ref * (th[1] - th[0]))
    sdf = ndimage.distance_transform_edt(body, sampling=samp) - ndimage.distance_transform_edt(~body, sampling=samp)
    # the outline is the ray grid's staircase straightened, with small round corners, like a real window opening (a
    # blur of it instead rounded every corner off by half a stud and wiped out thin strips such as divider bars)
    fin = np.isfinite(first)
    rad = first[tuple(ndimage.distance_transform_edt(~fin, return_distances=False, return_indices=True))] \
        if fin.any() else np.full(first.shape, r_ref)
    lift = (ndimage.gaussian_filter(rad, 1.0), th[0], r_ref)       # the walls the outline lies on
    # the outline sits on the glass's real edge: each point of the staircase's contour is moved across it, by halving
    # with rays, to where the verdict changes. On a raked A-pillar the axis rays meet the glass at a skim, so half a
    # grid step there is 0.2+ of glass, and the sheet's edge covered that much clear glass as a wavy band.
    def snap(p, n):
        out = p.copy()
        for k in range(len(p)):
            a, b = p[k] - n[k] * 1.5 * step, p[k] + n[k] * 1.5 * step
            if min(a[0], b[0]) < 0 or max(a[0], b[0]) > (ny - 1) * samp[0] or \
                    min(a[1], b[1]) < 0 or max(a[1], b[1]) > (nt - 1) * samp[1]:
                continue
            side = [cast(ys[0] + q[0], th[0] + q[1] / r_ref)[0] == 1 for q in (a, b)]
            mask = [body[int(round(q[0] / samp[0])), int(round(q[1] / samp[1]))] for q in (a, b)]
            if side[0] == side[1] or side != mask:      # no edge here, or one the grid's clean-up decided otherwise
                continue
            for _ in range(7):
                m = (a + b) / 2
                if (cast(ys[0] + m[0], th[0] + m[1] / r_ref)[0] == 1) == side[0]:
                    a = m
                else:
                    b = m
            out[k] = (a + b) / 2
        return out

    F = _clean_outline(sdf, *samp, tol=snap_tol, lift=lift, snap=snap)
    # the overlap onto the glass seals the slot between a glass edge and the body (rays slipped through it and out the
    # back of the body beside the pillars). It is a distance on the glass, not on the grid: where the axis rays skim a
    # raked windshield a grid step is 0.2+ of glass, and 0.06 on the grid covered a wavy band of it and merged thin
    # pillars into the roof. Measured on a smooth fit of the glass (the first-hit radius steps at every edge).
    rg = _local_plane(gr)
    rg = np.where(np.isnan(rg), lift[0], rg)
    dru, drv = np.gradient(rg, *samp)
    gu, gv = np.gradient(F, *samp)
    gn = np.hypot(gu, gv) + 1e-9
    k = np.hypot(gu / gn * np.hypot(1.0, dru), gv / gn * np.hypot(rg / r_ref, drv))    # studs of glass per grid stud
    F = F + overlap / np.maximum(k, 0.5)
    if debug is not None:
        debug.update(kind=np.where(body, 1, np.where(kind == 1, 0, kind)), F=F)
    F[np.abs(F) < 1e-6] = 1e-6
    # how far out: the body radius, smoothed and never past any body or glass, then gap inside
    idx = ndimage.distance_transform_edt(~body, return_distances=False, return_indices=True)
    rb = first[idx[0], idx[1]]                # each sample: the nearest body radius
    rb = ndimage.gaussian_filter(ndimage.minimum_filter(rb, size=3), 2.5)
    reach = np.where(np.isfinite(first), first, np.inf)
    # never past what the ray meets over body, smooth: a plain per-sample minimum stepped every row of the A-pillar
    # (its body samples include the windshield's blacked-out band, which rakes in steeply) into a sawtooth
    # The limit itself is smoothed too (from below), or the sheet still traced its row-by-row steps as ridges; the
    # hard cut below keeps any sample the smoothing let past its wall out of the sheet.
    lim = ndimage.gaussian_filter(ndimage.minimum_filter(np.where(body, np.minimum(reach, 10.0), 10.0) - 0.03, 3), 1.0)
    R = np.where(body, np.minimum(rb, lim), rb)
    for _ in range(relax):
        R = ndimage.gaussian_filter(R, 1.0)
        R = np.where(body, np.minimum(R, lim), R)
    # where the sheet ends besides the window outline: where it would pass what the rays meet, glass or something by
    # the axis they looked past (at the domain's ends it poked out through the cowl and the parcel shelf). Over the
    # glass it keeps its smooth depth rather than follow a raked windshield in. Smoothed, since it jumps at every
    # body/glass sample pair (the ray grid's staircase); the sheet keeps >= gap - 0.05 inside what it ends at. The
    # smoothing can carry a lone blocked sample (a parcel shelf corner) back in, so no sample may pass its wall.
    clear = np.minimum(reach, near) - 0.03 - R
    R = R - gap
    F = np.minimum(F, np.minimum(ndimage.gaussian_filter(np.minimum(clear, 0.3), 1.5) + 0.05, clear + gap - 0.02))
    wall = np.minimum(reach, near)
    wall = np.where(np.isfinite(wall), wall, R + gap + 0.3)
    F = np.minimum(F, wall - 0.02 - R)              # no sample past its own wall
    F = _clean_outline(F, *samp, lift=lift)         # and the cuts above straightened too (they left ragged feet)
    # by an opening the sheet lies on the glass and leaves it no steeper than `slope`, the way a headliner sits on the
    # glass's black band. Anything standing off the glass at the edge hides the clear glass beyond it: the eye looks
    # along a raked windshield (about 10 deg at the header), so the old 0.1 step hid 0.2-0.5 of glass as a wavy band.
    # What it lies on is never the raw samples: along a pillar's edge the rays alternate between glass and metal, and a
    # sheet that followed them was a sawtooth. Nor a blur of them (that dips at every glass/metal step and left the
    # sheet 0.05-0.1 off the glass). Glass and metal are each a smooth surface: fit each on its own, extend it across
    # the edge, and lie on whichever is nearer. `under` keeps that behind every sample where the fit misses a little.
    T = np.fmin(_local_plane(gr), _local_plane(br))
    T = np.where(np.isnan(T), -np.inf, T)
    under = ndimage.gaussian_filter(np.maximum(np.where(np.isfinite(T), T, wall) - wall, 0.0), 1.0)
    R0 = R                                          # the sheet's own depth decides which liner faces it replaces
    hi = wall - flush
    R = np.minimum(np.where(F > 0, np.maximum(R, T - under - flush - slope * np.maximum(F, 0.0)), hi), hi)
    # A pillar between two windows (the A-pillars, a hatch's C-pillars) is its own part: a band whose two edges are the
    # glass's exact edges and which runs straight across from one to the other (on the chord, just inside the metal
    # where that stands further in). On the ray grid it was 2-4 samples wide at a skim, ~0.16 of glass a sample, and
    # whatever depth the grid sheet took, its edges came out as a sawtooth. A sheet inside the chord between two
    # window edges also hides glass from some seat; on the chord it hides none.
    Gw = _local_plane(np.where(kind == 2, gr, np.nan))      # the clear glass alone, a smooth surface
    Tb = np.where(np.isfinite(T), T - under - flush, hi)
    # A pillar's foot runs on below where the side window ends, down to the belt line (the domain's side edge) beside
    # an end window (windshield, rear glass). There the band keeps its straight outer edge, carried on from the rows
    # above, and the grid sheet fills only the corner beside it, cut along that line. (Ending the band at the belt
    # instead crossed it over itself; leaving the foot to the grid crumpled it.)
    wl, _ = ndimage.label(F <= 0)
    endwin = np.isin(wl, np.setdiff1d(np.union1d(wl[0], wl[-1]), [0]))
    tw = th[1] - th[0]

    def band(i, ta, ra, tb, rb):
        ts = np.linspace(ta, tb, band_k + 1)
        chord = ra * rb * math.sin(tb - ta) / (ra * np.sin(ts - ta) + rb * np.sin(tb - ts))
        rs = np.minimum(chord, np.interp(ts, th, Tb[i]))
        rs[[0, -1]] = ra, rb
        return ts, rs

    def cross(i, a, b):                                  # where the outline crosses between window a and sheet b
        t = th[a] + F[i, a] / (F[i, a] - F[i, b]) * (th[b] - th[a])
        return t, np.interp(t, th, Gw[i]) - flush

    bands, feet = {}, []
    for i in range(ny):
        pos = np.r_[False, F[i] > 0, False]
        for j0, j1 in zip(np.nonzero(pos[1:] & ~pos[:-1])[0], np.nonzero(pos[:-1] & ~pos[1:])[0] - 1):
            if (j1 - j0 + 1) * tw * r_ref > pillar_w:     # a roof, not a pillar
                continue
            if 0 < j0 and j1 < nt - 1:                     # between two windows
                (ta, ra), (tb, rb) = cross(i, j0 - 1, j0), cross(i, j1 + 1, j1)
                if np.isfinite(ra) and np.isfinite(rb):
                    bands.setdefault(i, []).append(band(i, ta, ra, tb, rb) + (j0, j1, {}))
            elif (j0 == 0) != (j1 == nt - 1) and endwin[i, j1 + 1 if j0 == 0 else j0 - 1]:
                feet.append((i, j0, j1))
    for order in (1, -1):                                  # feet below a band (windshield), then above one (rear)
        for i, j0, j1 in sorted(feet, key=lambda f: order * f[0]):
            if i in bands and any(b[2] <= j1 and b[3] >= j0 for b in bands[i]):
                continue
            side = 0 if j0 == 0 else -1                    # which end of the band is carried on
            near = lambda k: [b[0][side] for b in bands.get(i + k, []) if b[2] <= j1 + 2 and b[3] >= j0 - 2][:1]
            prev = []
            for k in range(1, 5):                          # the straight edge of the rows before, up to four
                t = near(-order * k)
                if not t:
                    break
                prev += t
            if not prev:
                continue
            nxt = near(order)
            if nxt:                                         # a one-row gap (a window's tip): halfway across it
                tv = (prev[0] + nxt[0]) / 2
            elif len(prev) > 1:
                tv = np.polyval(np.polyfit(np.arange(1, len(prev) + 1), prev, 1), 0.0)
            else:
                tv = prev[0]
            tv = min(max(tv, th[0]), th[-1])               # at the belt line it runs along it
            rv = np.interp(tv, th, R[i])                   # meets the corner's sheet at its own depth
            if j0 == 0:
                tb, rb = cross(i, j1 + 1, j1)
                if not tv < tb - tw or not np.isfinite(rb):
                    continue
                ts, rs = band(i, tv, rv, tb, rb)
                jb = np.nonzero(th[j0:j1 + 1] >= tv)[0] + j0
                cut = {j: (tv - th[j]) * r_ref for j in range(j0, jb[0])}
            else:
                ta, ra = cross(i, j0 - 1, j0)
                if not ta + tw < tv or not np.isfinite(ra):
                    continue
                ts, rs = band(i, ta, ra, tv, rv)
                jb = np.nonzero(th[j0:j1 + 1] <= tv)[0] + j0
                cut = {j: (th[j] - tv) * r_ref for j in range(jb[-1] + 1, j1 + 1)}
            bands.setdefault(i, []).append((ts, rs, jb[0], jb[-1], cut))
    links = [(i, a, b) for i, row in bands.items() for a in row for b in bands.get(i + 1, [])
             if min(a[0][-1], b[0][-1]) >= max(a[0][0], b[0][0])]        # runs that overlap in the next row
    for i, a, b in links:
        for k, (ts, rs, j0, j1, cut) in ((i, a), (i + 1, b)):
            R[k, j0:j1 + 1] = np.interp(th[j0:j1 + 1], ts, rs)       # where the grid sheet meets the band's ends
            F[k, j0:j1 + 1] = -1e-4                                  # the band takes over
            for j, f in cut.items():                                 # the corner beside a foot ends at its edge
                F[k, j] = f
    F[np.abs(F) < 1e-6] = 1e-6
    if debug is not None:
        debug.update(R=R, first=first, ys=ys, th=th, F=F, bands=bands, kind=kind)
    P = np.stack([R * np.sin(th)[None, :], np.broadcast_to(ys[:, None], R.shape), belt_z + R * np.cos(th)[None, :]], -1)

    bm = bmesh.new()
    gv, ev, rim = {}, {}, set()

    def gvert(a):
        if a not in gv:
            gv[a] = bm.verts.new(P[a])
        return gv[a]

    def evert(a, b):
        key = (a, b) if a < b else (b, a)
        if key not in ev:
            t = F[a] / (F[a] - F[b])
            v = bm.verts.new(P[a] + t * (P[b] - P[a]))
            ev[key] = v
            rim.add(v)
        return ev[key]

    for i in range(ny - 1):
        for j in range(nt - 1):
            a, b, c, d = (i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)
            for tri in ((a, b, c), (a, c, d)):
                poly = []
                for k in range(3):
                    p, q = tri[k], tri[(k + 1) % 3]
                    if F[p] > 0:
                        poly.append(gvert(p))
                    if (F[p] > 0) != (F[q] > 0):
                        poly.append(evert(p, q))
                if len(poly) >= 3:
                    bm.faces.new(poly)
    sides = set()                                       # a band's two long edges get reveals like any opening's
    for i, (ts, rs, *_), (ts2, rs2, *_) in links:     # the pillar bands, row to row
        va = [bm.verts.new((r * math.sin(t), ys[i], belt_z + r * math.cos(t))) for t, r in zip(ts, rs)]
        vb = [bm.verts.new((r * math.sin(t), ys[i + 1], belt_z + r * math.cos(t))) for t, r in zip(ts2, rs2)]
        for f in range(band_k):
            bm.faces.new((va[f], va[f + 1], vb[f + 1], vb[f]))
        sides |= {va[0], va[-1], vb[0], vb[-1]}
    grid = rim | set(gv.values())
    bmesh.ops.remove_doubles(bm, verts=[v for v in bm.verts if v not in grid], dist=1e-5)
    # face the axis (the occupants)
    for f in bm.faces:
        c = f.calc_center_median()
        if f.normal.dot(Vector((c.x, 0.0, c.z - belt_z))) > 0:
            f.normal_flip()
    # loose fragments (cut off where the sheet ends by the axis) would only be crumbs
    seen = set()
    for f0 in list(bm.faces):
        if f0 in seen:
            continue
        isl, todo = [], [f0]
        seen.add(f0)
        while todo:
            f = todo.pop()
            isl.append(f)
            for e in f.edges:
                for g in e.link_faces:
                    if g not in seen:
                        seen.add(g)
                        todo.append(g)
        if sum(f.calc_area() for f in isl) < 0.1:
            bmesh.ops.delete(bm, geom=isl, context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    rim = {v for v in rim | sides if v.is_valid}
    bm.normal_update()
    # reveals: from each window opening's edge out behind the sheet towards the glass, halfway between straight out from
    # the axis (alone, they cut back through a steeply curving pillar as ridges) and the sheet's normal (alone, they
    # leave the glancing gaps to the glass open)
    out_dir = {v: (Vector((v.co.x, 0.0, v.co.z - belt_z)).normalized() - v.normal).normalized() for v in rim}
    edges = [e for e in bm.edges if e.is_boundary and all(v in rim for v in e.verts)]
    # only as deep as the sheet's standoff: further out it would stand in the opening as a fin (the windshield lies
    # ahead of the A-pillar, not behind it); never through what is really there. Evened out along the edge (never
    # past each vertex's own room), or the lip's far edge is ragged wherever the glass comes close.
    room, nbr = {}, {}
    for e in edges:
        a, b = e.verts
        for v, w in ((a, b), (b, a)):
            nbr.setdefault(v, []).append(w)
            if v not in room:
                hit = tree.ray_cast(v.co, out_dir[v], gap + 0.1)
                room[v] = gap + 0.08 if hit[0] is None else min(gap + 0.08, hit[3] - 0.015)
    depth = dict(room)
    for _ in range(6):
        depth = {v: min(room[v], (depth[v] + sum(depth[w] for w in nbr[v])) / (1 + len(nbr[v]))) for v in depth}
    out = {v: bm.verts.new(v.co + out_dir[v] * d) for v, d in depth.items() if d > 0.005}
    made = 0
    for e in edges:
        if all(v in out for v in e.verts):
            a, b = e.verts
            away = (a.co + b.co) / 2 - e.link_faces[0].calc_center_median()
            f = bm.faces.new((a, b, out[b], out[a]))
            e.smooth = False        # a crisp fold: shading smoothed over it streaked the sheet along every edge
            f.normal_update()
            if f.normal.dot(away) < 0:
                f.normal_flip()
            made += 1
    bm.normal_update()
    log(f"  greenhouse trim: {ny}x{nt} rays, {body.mean():.0%} body, {len(bm.faces) - made} sheet faces, "
        f"{made} reveal faces, {len(links) * band_k} pillar band faces")

    removed = 0
    if liner_upper is not None:
        kill = []
        for f in liner_upper.faces:
            c = f.calc_center_median()
            # the liner keeps the window sills (it runs down into the door tops there) and the domain's ends (the
            # rays from the axis meet an upright tailgate glass edge on: they cannot outline it)
            if not (y0 + keep_ends <= c.y <= y1 - keep_ends):
                continue
            t = math.atan2(c.x, c.z - belt_z)
            i = int(round((c.y - ys[0]) / step))
            j = int(round((t - th[0]) / (th[1] - th[0])))
            if not (0 <= i < ny and 0 <= j < nt):
                continue
            r = math.hypot(c.x, c.z - belt_z)
            if c.z >= belt_z + keep_sill and r > R0[i, j] - 0.15:   # between the sheet and the body
                kill.append(f)
        bmesh.ops.delete(liner_upper, geom=kill, context="FACES")
        bmesh.ops.delete(liner_upper, geom=[v for v in liner_upper.verts if not v.link_faces], context="VERTS")
        removed = len(kill)
    return bm, removed


def _clean_outline(sdf, du, dv, tol=0.06, corner=0.12, lift=None, snap=None):
    """Signed distance (studs, > 0 on the sheet) to the window outlines of sdf (> 0 on the sheet), cleaned like a real
    window opening: the ray grid's staircase straightened into runs (Douglas-Peucker to tol), corners rounded to a
    small fixed radius. The domain's own edges are no outline: there the windows are closed off only for the sign.
    lift = (radius per sample, theta of column 0, r_ref): straighten on that surface in 3D, not on the grid; a line
    straight on the (y, theta) grid is a curve in the car. snap(points, normals) moves outline points (grid units, studs)
    onto the exact edge before straightening."""
    rows, cols = sdf.shape
    hi = (rows - 1) * du, (cols - 1) * dv
    e = 3    # the domain's edges are carried on e samples, so the seam closing a window there is out of tol's reach
    Fp = np.pad(np.pad(sdf, e, mode="edge"), 1, constant_values=10.0)
    pts = np.stack(np.meshgrid(np.arange(rows) * du, np.arange(cols) * dv, indexing="ij"), -1).reshape(-1, 2)
    dist, inside = np.full(len(pts), 10.0), np.zeros(len(pts), bool)
    up = down = lambda p: p
    if lift is not None:
        rad, t0, r_ref = lift

        def up(p):          # grid -> 3D on the surface (axis at the origin); down() is exact whatever the radius
            r = ndimage.map_coordinates(rad, [p[:, 0] / du, p[:, 1] / dv], order=1, mode="nearest")
            t = t0 + p[:, 1] / r_ref
            return np.stack([r * np.sin(t), p[:, 0], r * np.cos(t)], -1)

        def down(q):
            return np.stack([q[:, 1], (np.arctan2(q[:, 0], q[:, 2]) - t0) * r_ref], -1)
    for c in measure.find_contours(Fp, 0.0):
        p = (c - 1.0 - e) * (du, dv)
        if snap is not None:
            tg = np.roll(p, -1, 0) - np.roll(p, 1, 0)
            p = snap(p, np.stack([-tg[:, 1], tg[:, 0]], -1) / np.maximum(np.linalg.norm(tg, axis=1), 1e-9)[:, None])
        p = _dp(up(p), tol)[:-1]
        if len(p) < 3:
            continue
        rr = [min(corner, np.linalg.norm(p[k - 1] - p[k]) / 2.5, np.linalg.norm(p[(k + 1) % len(p)] - p[k]) / 2.5)
              for k in range(len(p))]
        out = []
        for k in range(len(p)):
            a, b, q = p[k - 1], p[k], p[(k + 1) % len(p)]
            la, lq = np.linalg.norm(a - b), np.linalg.norm(q - b)
            p1, p2 = b + (a - b) / max(la, 1e-9) * rr[k], b + (q - b) / max(lq, 1e-9) * rr[k]
            out += [(1 - t) ** 2 * p1 + 2 * (1 - t) * t * b + t * t * p2 for t in np.linspace(0, 1, 5)]
            # the straight run on to the next corner, sampled densely: straight in 3D, it is a curve on the grid
            q1 = q + (b - q) / max(lq, 1e-9) * rr[(k + 1) % len(p)]
            n = int(np.linalg.norm(q1 - p2) / 0.03) if lift is not None else 0
            out += [p2 + (q1 - p2) * s for s in np.linspace(0, 1, n + 2)[1:-1]]
        poly = down(np.array(out))
        inside ^= measure.points_in_poly(pts, poly)     # the padding counts as sheet, so contours ring the windows
        a, b = poly, np.roll(poly, -1, 0)
        far = [(q[:, 0] < -2.5 * du) | (q[:, 0] > hi[0] + 2.5 * du) | (q[:, 1] < -2.5 * dv) | (q[:, 1] > hi[1] + 2.5 * dv)
               for q in (a, b)]
        keep = ~(far[0] & far[1])
        a, ab = a[keep], (b - a)[keep]
        for s in range(0, len(a), 256):
            A, AB = a[s:s + 256], ab[s:s + 256]
            ap = pts[:, None, :] - A[None]
            t = np.clip((ap * AB[None]).sum(-1) / np.maximum((AB * AB).sum(-1), 1e-12)[None], 0, 1)
            dist = np.minimum(dist, np.linalg.norm(ap - t[..., None] * AB[None], axis=-1).min(1))
    return np.where(inside, -dist, dist).reshape(rows, cols)


def _local_plane(a, s=1.5):
    """A smooth surface through the valid (not NaN) samples of a: at each sample, the value of a plane fitted to the
    valid samples around it (Gaussian weights, sigma s samples). Unlike a blur it keeps a slope and extends the surface
    past where it was sampled. NaN where too few samples are near."""
    v = ~np.isnan(a)
    U, V = np.meshgrid(np.arange(a.shape[0], dtype=float), np.arange(a.shape[1], dtype=float), indexing="ij")
    g = lambda x: ndimage.gaussian_filter(np.where(v, x, 0.0), s)
    n = np.maximum(g(np.ones_like(a)), 1e-9)
    mu, mv, ma = g(U) / n, g(V) / n, g(a) / n
    cuu, cvv = g(U * U) / n - mu * mu + 0.05, g(V * V) / n - mv * mv + 0.05     # + a little: no slope from a lone line
    cuv, cua, cva = g(U * V) / n - mu * mv, g(U * a) / n - mu * ma, g(V * a) / n - mv * ma
    det = cuu * cvv - cuv * cuv
    out = ma + (cua * cvv - cva * cuv) / det * (U - mu) + (cva * cuu - cua * cuv) / det * (V - mv)
    return np.where(n > 0.15, out, np.nan)


def _dp(p, tol):
    """Douglas-Peucker in any dimension; a closed contour comes back closed (last point = first)."""
    keep, todo = {0, len(p) - 1}, [(0, len(p) - 1)]
    while todo:
        a, b = todo.pop()
        if b - a < 2:
            continue
        ab, ap = p[b] - p[a], p[a + 1:b] - p[a]
        L = float(np.dot(ab, ab))
        t = np.clip(ap @ ab / L, 0, 1) if L > 1e-12 else np.zeros(len(ap))
        d = np.linalg.norm(ap - t[:, None] * ab, axis=1)
        k = int(d.argmax())
        if d[k] > tol:
            keep.add(a + 1 + k)
            todo += [(a, a + 1 + k), (a + 1 + k, b)]
    return p[sorted(keep)]


if __name__ == "__main__":     # self-check: a staircase window comes back straight-edged, open to the domain's end
    g = np.full((40, 40), 1.0)
    for i in range(10, 30):
        g[i, 8 + (i - 10) // 4:30] = -1.0               # left side a staircase, 4 rows per step
    g[35:, 15:25] = -1.0                                # a window running off the end
    d = _clean_outline(g, 0.08, 0.08)
    assert d[20, 20] < 0 < d[2, 2] and d[39, 20] < 0 and d[34, 5] > 0, "sign"
    x = [np.interp(0.0, -d[i, 5:20], np.arange(5, 20) * 0.08) for i in range(12, 28)]   # left edge per row
    assert np.ptp(np.diff(x)) < 0.03, f"left edge still steps: {np.round(np.diff(x), 3)}"
    print("greenhouse_trim self-check ok")
