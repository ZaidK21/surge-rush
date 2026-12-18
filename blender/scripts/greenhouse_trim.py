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


def build(tree, is_glass, belt_z, y0, y1, liner_upper=None, gap=0.1, overlap=0.06, step=0.08, r_min=0.5,
          blackout=0.35, min_area=0.05, keep_sill=0.3, keep_ends=0.5, relax=20, tuck_band=0.5, tuck=0.05, header_fill=0.8,
          reach_wall=0.3,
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
    for i, y in enumerate(ys):
        for j, t in enumerate(th):
            d = Vector((math.sin(t), 0.0, math.cos(t)))
            org, gone = Vector((0.0, y, belt_z)), 0.0
            glass_at = None
            for _ in range(8):
                h = tree.ray_cast(org, d, 8.0 - gone)
                if h[0] is None:
                    break
                r = gone + h[3]
                org, gone = h[0] + d * 0.002, r + 0.002
                if r < r_min:                       # something on the axis itself (a cowl underside): look past it
                    near[i, j] = min(near[i, j], r)
                    continue
                if is_glass[h[2]]:
                    if glass_at is None:
                        glass_at = r
                    continue
                if glass_at is None:
                    first[i, j], kind[i, j] = r, 1
                    o2, left = h[0] + d * 0.002, 0.6       # glass behind, through thin layers (the X7: mount housing,
                    for _ in range(3):                      # then a blacked-out band modelled 0.01 under the glass)
                        g = tree.ray_cast(o2, d, left)
                        if g[0] is None:
                            break
                        if is_glass[g[2]]:
                            mounted[i, j] = True
                            break
                        o2, left = g[0] + d * 0.002, left - g[3] - 0.002
                elif r - glass_at < blackout:       # blacked-out glass: body right behind it is a pillar
                    first[i, j], kind[i, j] = glass_at, 1
                else:
                    first[i, j], kind[i, j] = glass_at, 2
                break
            if kind[i, j] == 0 and glass_at is not None:
                first[i, j], kind[i, j] = glass_at, 2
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
    F = Fo = _clean_outline(sdf, *samp) + overlap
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
    # by an opening the sheet curls out to just inside the wall, the way a headliner tucks up to the glass. Left at
    # its depth, the step hid a band of glass all round the opening (the eye looks along a raked windshield, so a 0.1
    # step hid 0.2+ of glass) and the openings looked like portholes with fat pillars.
    wall = np.minimum(reach, near)
    wall = np.where(np.isfinite(wall), wall, R + gap + 0.3)
    wall_s = ndimage.gaussian_filter(ndimage.minimum_filter(wall, 3), 2.0)   # smooth, or the pillars ripple
    wgt = np.clip(1.0 - (Fo - overlap) / tuck_band, 0.0, 1.0) ** 2
    R = R + wgt * np.maximum(wall_s - tuck - R, 0.0)
    F = np.minimum(F, wall - 0.02 - R)              # no sample past its own wall
    F = _clean_outline(F, *samp)                    # and the cuts above straightened too (they left ragged feet)
    # still: straightened, it poked out through a windshield base. Clamped to a smooth lower envelope of the wall first:
    # the raw wall steps once per ray row along a raked windshield, and clamping to it alone sawtoothed the A-pillar's
    # window edge (Apex R). The raw clamp stays underneath and now rarely bites. Only in the tuck band by the window
    # outlines, where the sawtooth was: everywhere, it held the sheet off a rear door's window sill (Sprite +1 leak ray).
    env = ndimage.gaussian_filter(ndimage.minimum_filter(wall, 5), 1.0) - 0.03
    R = np.minimum(R, np.where(wgt > 0, np.minimum(env, wall - 0.03), wall - 0.03))
    F[np.abs(F) < 1e-6] = 1e-6
    if debug is not None:
        debug.update(R=R, first=first, ys=ys, th=th)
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
    rim = {v for v in rim if v.is_valid}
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
                # reaches what it finds up to `reach_wall` away (the envelope clamp can hold the edge further in
                # than gap: capped at gap + 0.08 the lip stopped short of the glass, Lumo leaks 0.06 -> 0.07); with
                # nothing found it stays short, so it never stands in an opening as a fin
                hit = tree.ray_cast(v.co, out_dir[v], reach_wall)
                room[v] = gap + 0.08 if hit[0] is None else min(reach_wall, hit[3] - 0.015)
    depth = dict(room)
    for _ in range(6):
        depth = {v: min(room[v], (depth[v] + sum(depth[w] for w in nbr[v])) / (1 + len(nbr[v]))) for v in depth}
    out = {v: bm.verts.new(v.co + out_dir[v] * d) for v, d in depth.items() if d > 0.005}
    made = 0
    lip = bm.faces.layers.int.new("lip")      # for convert_car: lip pieces the culls leave on their own
    for e in edges:
        if all(v in out for v in e.verts):
            a, b = e.verts
            away = (a.co + b.co) / 2 - e.link_faces[0].calc_center_median()
            f = bm.faces.new((a, b, out[b], out[a]))
            e.smooth = False        # a crisp fold: shading smoothed over it streaked the sheet along every edge
            f.normal_update()
            if f.normal.dot(away) < 0:
                f.normal_flip()
            f[lip] = 1
            made += 1
    bm.normal_update()
    log(f"  greenhouse trim: {ny}x{nt} rays, {body.mean():.0%} body, {len(bm.faces) - made} sheet faces, "
        f"{made} reveal faces")

    removed = 0
    if liner_upper is not None:
        sill = belt_z + keep_sill

        def cell(co):           # the ray-grid sample behind a point, or None outside the domain
            ii = int(round((co.y - ys[0]) / step))
            jj = int(round((math.atan2(co.x, co.z - belt_z) - th[0]) / (th[1] - th[0])))
            return (ii, jj) if 0 <= ii < ny and 0 <= jj < nt else None

        def judged(c):          # the liner keeps the window sills (it runs down into the door tops there) and the
            # domain's ends (the rays from the axis meet an upright tailgate glass edge on: they cannot outline it)
            return c.z >= sill and y0 + keep_ends <= c.y <= y1 - keep_ends and cell(c) is not None

        # between the sheet and the body: judged on the liner's own faces, as always (that edge is behind the sheet)
        gone = liner_upper.faces.layers.int.new("gh_gone")
        for f in liner_upper.faces:
            c = f.calc_center_median()
            if judged(c):
                i, j = cell(c)
                f[gone] = int(math.hypot(c.x, c.z - belt_z) > R[i, j] - 0.15)
        # in front of the sheet where it is whole behind every corner: there the liner only hid the sheet behind a
        # crumpled fold, and judged face by face on its 0.16 grid its top edge came out a sawtooth of spikes up the
        # A-pillars (Apex R). Cut along the sill first so that edge is straight; the cut only splits faces (both
        # halves keep the verdict above). "In front" is any piece the sheet is whole behind: measured along the
        # rays from the axis, pieces "behind" the sheet still showed to the eye as spikes.
        bmesh.ops.bisect_plane(liner_upper, geom=liner_upper.verts[:] + liner_upper.edges[:] + liner_upper.faces[:],
                               plane_co=(0.0, 0.0, sill), plane_no=(0.0, 0.0, 1.0))
        kill = []
        for f in liner_upper.faces:
            if f[gone]:
                kill.append(f)
                continue
            if judged(f.calc_center_median()) and all(
                    (k := cell(v.co)) is not None and F[k] > 0.1 for v in f.verts):
                kill.append(f)
        bmesh.ops.delete(liner_upper, geom=kill, context="FACES")
        bmesh.ops.delete(liner_upper, geom=[v for v in liner_upper.verts if not v.link_faces], context="VERTS")
        liner_upper.faces.layers.int.remove(gone)       # after: removing a layer invalidates the faces held
        removed = len(kill)
    return bm, removed


def _clean_outline(sdf, du, dv, tol=0.06, corner=0.12):
    """Signed distance (studs, > 0 on the sheet) to the window outlines of sdf (> 0 on the sheet), cleaned like a real
    window opening: the ray grid's staircase straightened into runs (Douglas-Peucker to tol), corners rounded to a
    small fixed radius. The domain's own edges are no outline: there the windows are closed off only for the sign."""
    rows, cols = sdf.shape
    hi = (rows - 1) * du, (cols - 1) * dv
    e = 3    # the domain's edges are carried on e samples, so the seam closing a window there is out of tol's reach
    Fp = np.pad(np.pad(sdf, e, mode="edge"), 1, constant_values=10.0)
    pts = np.stack(np.meshgrid(np.arange(rows) * du, np.arange(cols) * dv, indexing="ij"), -1).reshape(-1, 2)
    dist, inside = np.full(len(pts), 10.0), np.zeros(len(pts), bool)
    for c in measure.find_contours(Fp, 0.0):
        p = measure.approximate_polygon((c - 1.0 - e) * (du, dv), tol)[:-1]
        if len(p) < 3:
            continue
        out = []
        for k in range(len(p)):
            a, b, q = p[k - 1], p[k], p[(k + 1) % len(p)]
            la, lq = np.linalg.norm(a - b), np.linalg.norm(q - b)
            r = min(corner, la / 2.5, lq / 2.5)
            p1, p2 = b + (a - b) / max(la, 1e-9) * r, b + (q - b) / max(lq, 1e-9) * r
            out += [(1 - t) ** 2 * p1 + 2 * (1 - t) * t * b + t * t * p2 for t in np.linspace(0, 1, 5)]
        poly = np.array(out)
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
