"""Cabin liner: the trim an occupant sees wherever the bare body would otherwise show (pillars, roof rails,
cowl, sills).

Why a volume and not rays from an eye: Roblox draws one side of a face, so from inside the car the body is
invisible and every gap shows the sky. Surfaces built from one eye point (a depth map) or copied from the source's
panels look right from that eye only; from any other seat their edges, folds and the gaps between them show as
shards. The cabin's air does not depend on where you sit: fill it from the seats, close the panel seams by growing
the walls a few voxels, and take the boundary. It is smooth, closed and the same from every seat.

    walls: [(object, BODY | GLASS | COVER)]   COVER = interior parts that already hide the body (seats, dash,
                                              headliner, door skins): no liner is made in front of them.
    eyes:  seat eye points (world)            the air is the space connected to them
    box:   (lo, hi) cabin limits in y and z   cut planes, not walls: the liner ends there
Returns {"upper": bmesh, "lower": bmesh} split at the belt line (light headliner colour above, dark trim below),
or None with a reason when the cabin cannot be sealed (the caller must say so loudly).
"""
import math
import os

import bmesh
import numpy as np
from scipy import ndimage
from skimage import measure

BODY, GLASS, COVER, CUT = 1, 2, 3, 4
# trim pieces smaller than this (sq studs: seat belts, handles, visors, switches) are not walls: the liner runs
# smoothly behind them instead of wrapping each one in a pocket
SMALL_COVER = 1.5
BLACKOUT_W = 0.3       # studs: body behind glass narrower than this is not lined as a pillar
COWL_RISE = 0.3       # studs the cowl region reaches above the windshield base (+0.25): a seam patch on the dash top
COWL_UP = float(os.environ.get("CL_COWL_UP", "0.4"))   # cowl faces this flat (normal z) take the dash colour
OVERLAP = 0.2          # studs the liner carries on under a cover past the point where the cover starts hiding it
NORMAL_SMOOTH = int(os.environ.get("CL_NSMOOTH", "2"))


def _island_area(o):
    """Per loop triangle: area of the loose piece it belongs to (vertices merged by position)."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    t = _triangles(o)
    if not len(t):
        return np.zeros(0)
    key = np.round(t.reshape(-1, 3), 3)
    _, vid = np.unique(key, axis=0, return_inverse=True)
    vid = vid.ravel()
    nt = len(t)
    rows = np.repeat(np.arange(nt), 3)
    g = coo_matrix((np.ones(3 * nt), (rows, vid + nt)), shape=(nt + vid.max() + 1,) * 2)
    _, lab = connected_components(g, directed=False)
    area = 0.5 * np.linalg.norm(np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]), axis=1)
    per = np.bincount(lab[:nt], weights=area)
    return per[lab[:nt]]


def _triangles(o, min_island=0.0):
    if min_island > 0:
        t = _triangles(o)
        return t[_island_area(o) >= min_island] if len(t) else t
    me = o.data
    me.calc_loop_triangles()
    if not len(me.loop_triangles):
        return np.zeros((0, 3, 3), np.float32)
    co = np.empty(len(me.vertices) * 3, np.float32)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    mw = np.array(o.matrix_world, np.float32)
    co = co @ mw[:3, :3].T + mw[:3, 3]
    tri = np.empty(len(me.loop_triangles) * 3, np.int32)
    me.loop_triangles.foreach_get("vertices", tri)
    return co[tri.reshape(-1, 3)]


def _rasterize(lab, origin, h, tris, label):
    """Mark every voxel a triangle passes through (dense barycentric samples, spacing h/2)."""
    if not len(tris):
        return
    e = np.max(np.stack([np.linalg.norm(tris[:, (k + 1) % 3] - tris[:, k], axis=1) for k in range(3)]), axis=0)
    n = np.clip(np.ceil(e / (0.5 * h)).astype(np.int64), 1, 600)
    shape = np.array(lab.shape)
    for k in np.unique(n):
        sel = tris[n == k]
        i, j = np.meshgrid(np.arange(k + 1), np.arange(k + 1), indexing="ij")
        m = (i + j) <= k
        a = (i[m] / k).astype(np.float32)[None, :, None]
        b = (j[m] / k).astype(np.float32)[None, :, None]
        step = max(1, 2_000_000 // a.shape[1])
        for s in range(0, len(sel), step):
            t = sel[s:s + step]
            p = t[:, None, 0] + a * (t[:, None, 1] - t[:, None, 0]) + b * (t[:, None, 2] - t[:, None, 0])
            idx = np.rint((p.reshape(-1, 3) - origin) / h).astype(np.int64)
            ok = np.all((idx >= 0) & (idx < shape), axis=1)
            idx = idx[ok]
            lab[idx[:, 0], idx[:, 1], idx[:, 2]] = label


def build(walls, eyes, box, belt_z, cowl=None, h=0.04, gap=0.07, gap_cover=0.05, radii=(2, 3, 4, 5, 6), cell=0.08, coarse=0.16,
          near_body=0.45, log=print):
    """gap: how far the liner sits in front of the body (studs); gap_cover: behind a cover. cowl: (y, z) -> faces ahead of y and below z go
    with the dark lower part (the dash top runs into the windshield base)."""
    lo = np.min([t.reshape(-1, 3).min(0) for o, _ in walls if len(t := _triangles(o))], axis=0) - 4 * h
    hi = np.max([t.reshape(-1, 3).max(0) for o, _ in walls if len(t := _triangles(o))], axis=0) + 4 * h
    shape = tuple(np.ceil((hi - lo) / h).astype(int) + 1)
    lab = np.zeros(shape, np.uint8)
    for want in (COVER, GLASS, BODY):            # the body wins a voxel it shares with glass or a cover
        for o, l in walls:
            if l == want:
                _rasterize(lab, lo, h, _triangles(o, SMALL_COVER if l == COVER else 0.0), l)
    # cut planes: outside the cabin's length / height the liner simply ends
    ys = lo[1] + h * np.arange(shape[1])
    zs = lo[2] + h * np.arange(shape[2])
    for sl in ((slice(None), (ys < box[0][0]) | (ys > box[1][0]), slice(None)),
               (slice(None), slice(None), (zs < box[0][1]) | (zs > box[1][1]))):
        lab[sl] = np.where(lab[sl] > 0, lab[sl], CUT)
    wall = lab > 0
    dist, near = ndimage.distance_transform_edt(~wall, return_indices=True)
    seeds = [tuple(np.rint((np.array(e) - lo) / h).astype(int)) for e in eyes]
    region = r_used = None
    for r in radii:
        air = dist > r
        comp, _ = ndimage.label(air)
        ids = set()
        for s in seeds:
            if all(0 <= s[k] < shape[k] for k in range(3)):
                sl = tuple(slice(max(0, s[k] - 3), s[k] + 4) for k in range(3))
                c = comp[sl]
                ids |= set(np.unique(c[c > 0]).tolist())
        if not ids:
            continue
        reg = np.isin(comp, list(ids))
        # the x faces and the top of the grid are outside the car: the cabin air must not reach them
        leak = reg[0].any() or reg[-1].any() or reg[:, :, -1].any()
        if not leak:
            region, r_used = reg, r
            break
        log(f"  cabin liner: air leaks out with seams closed up to {2 * r * h:.2f} studs, trying wider")
    if region is None:
        return None, "the cabin air reaches the outside (a hole in the body wider than the seam closing)"
    log(f"  cabin liner: cabin sealed with seams up to {2 * r_used * h:.2f} studs closed")
    if os.environ.get("CL_SLICE"):          # debug: x-z cross-sections of walls and sealed air as PPM images
        for yv in os.environ["CL_SLICE"].split(","):
            j = int(round((float(yv) - lo[1]) / h))
            pal = np.array([[0, 0, 0], [235, 235, 235], [80, 220, 240], [240, 150, 40], [90, 90, 90]], np.uint8)
            img = pal[lab[:, j, :]]
            img[region[:, j, :]] = (40, 60, 160)
            img = img.transpose(1, 0, 2)[::-1]
            with open(f"cl_slice_{yv}.ppm", "wb") as fh:
                fh.write(f"P6 {img.shape[1]} {img.shape[0]} 255\n".encode() + img.tobytes())
    # sealing may need wide seam closing (window seals are made later), but the surface should hug the body like
    # the narrowest closing: grow the sealed air back out by the difference, only through the air that is at least
    # radii[0] from every wall (a 'closing' in distance space: gaps stay bridged, slits and corners are reached)
    r_min = radii[0]
    if r_used > r_min:
        grow = ndimage.distance_transform_edt(~region) <= (r_used - r_min)
        region = grow & (dist > r_min)
        r_used = r_min
    # the boundary of the sealed air is the level set dist == r: smooth, closed, viewpoint independent
    field = np.where(region, dist, 0.0).astype(np.float32)
    nz = np.argwhere(region)
    a0 = np.maximum(nz.min(0) - 2, 0)
    a1 = np.minimum(nz.max(0) + 3, np.array(shape))
    sub = field[a0[0]:a1[0], a0[1]:a1[1], a0[2]:a1[2]]
    verts, faces, _, _ = measure.marching_cubes(sub, level=float(r_used), allow_degenerate=False)
    vi = verts + a0
    # what the liner stands in front of, and pull it back from dist r to `gap` off that wall
    ix = np.clip(np.rint(vi).astype(int), 0, np.array(shape) - 1)
    wi = np.stack([near[k][ix[:, 0], ix[:, 1], ix[:, 2]] for k in range(3)], axis=1)
    vlab = lab[wi[:, 0], wi[:, 1], wi[:, 2]]
    d = vi - wi
    dl = np.linalg.norm(d, axis=1, keepdims=True)
    d = np.where(dl > 1e-6, d / np.maximum(dl, 1e-6), 0.0)
    # covers too: a liner left at dist r under a cover leaves a slit where the cover ends short of the body (the
    # E-Class headliner stops 0.1 short of the B-pillar), and an eye at that height sees the pillar's back through it
    pulled = wi + d * (np.where(vlab == BODY, gap, gap_cover)[:, None] / h)
    vw = lo + h * np.where(np.isin(vlab, (BODY, COVER))[:, None], pulled, vi)
    # into the air: compare the field just either side of each face
    tri = vw[faces]
    n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    c = tri.mean(1)
    probe = lambda p: field[tuple(np.clip(np.rint((p - lo) / h).astype(int), 0, np.array(shape) - 1).T)]
    nn = n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    into_air = (probe(c + nn * 2 * h) > probe(c - nn * 2 * h)).mean()
    flip = into_air < 0.5
    # rough cut: anything within reach of bare body (the slit between a cover's edge and the body included); the
    # exact edge is cut later by rays. Not by the nearest wall: a cover's edge would win a band in front of the slit.
    body_d = ndimage.distance_transform_edt(lab != BODY)
    vnear = body_d[ix[:, 0], ix[:, 1], ix[:, 2]] * h < near_body
    # faces that close a seam: straight out through them the first wall is bare body (or nothing). The gap under a
    # sedan's rear headrests is narrower than the seam closing, yet shows the bare trunk behind it. Real mesh rays:
    # voxels fill a slit that thin. (Not "open air behind": the pockets behind door cards are open air too, and hidden.)
    from mathutils import Vector
    tree, tri_lab, tri_n = _wall_tree(walls)
    out = -nn if flip else nn                   # into the air
    seam = np.zeros(len(faces), bool)
    for i in np.nonzero(~np.any(vnear[faces], axis=1) & ~np.any(vlab[faces] == CUT, axis=1))[0]:
        seam[i] = _seam_shows_body(tree, tri_lab, tri_n, Vector(c[i]), Vector(-out[i]))
    # the bottom cut stays as a floor: the liner's lower edge would otherwise leave a bare band above the cut where
    # the source floor dips below it (the E-Class rear footwells); the edge cut keeps it only where body would show
    floor_cut = (vlab == CUT) & (lo[2] + h * wi[:, 2] < box[0][1])
    other_cut = (vlab == CUT) & ~floor_cut
    keep = (np.any(vnear[faces], axis=1) | seam) & ~np.any(other_cut[faces], axis=1)
    log(f"  cabin liner: {int(seam.sum())} faces close a seam that shows bare body")
    log(f"  cabin liner: {len(faces)} boundary faces, {int(keep.sum())} near bare body")

    bm = bmesh.new()
    bv = [bm.verts.new(p) for p in vw]
    for f in faces[keep]:
        try:
            bm.faces.new([bv[i] for i in (f[::-1] if flip else f)])
        except ValueError:
            pass
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    _relax(bm, 3)
    n_mc = len(bm.faces)
    _cluster(bm, cell)
    log(f"  cabin liner: {n_mc} faces clustered on a {cell} stud grid to {len(bm.faces)}")
    _relax(bm, 2)
    bm.normal_update()
    reach = gap + 0.6

    eye_v = [Vector(tuple(e)) for e in eyes]
    far = float(np.linalg.norm(hi - lo)) * 2

    def _front(i, d):
        return float(np.dot(tri_n[i], d)) < 0

    def verdict(e, p):
        """From one eye, what is behind p: None (p is out of view), "hole" (open air without glass: the occupant
        sees out through the body), "body", "window" (glass with sky or something far behind) or "cover" (a trim
        part's front: lining would hide it)."""
        to = p - e
        dist = to.length
        if dist < 1e-6:
            return None, None
        d = to / dist
        org, gone = e.copy(), 0.0
        for _ in range(16):
            hit = tree.ray_cast(org, d, dist - gone - 0.004)
            if hit[2] is None:
                break
            if tri_lab[hit[2]] != GLASS and _front(hit[2], d):
                return None, d                           # something drawn hides p from this eye
            gone += hit[3] + 0.002
            org = hit[0] + d * 0.002
        org, glass_at, gone = p + d * 0.002, None, 0.0
        for _ in range(24):
            hit = tree.ray_cast(org, d, far)
            if hit[2] is None:
                return ("hole" if glass_at is None else "window"), d
            gone += hit[3] + 0.002
            lab_ = tri_lab[hit[2]]
            if lab_ == GLASS:
                glass_at = gone if glass_at is None else glass_at
            elif _front(hit[2], d):
                if lab_ != BODY:
                    return "cover", d
                return ("body" if glass_at is None or gone - glass_at < 0.35 else "window"), d
            org = hit[0] + d * 0.002
        return "window", d

    def straight_out(p, n, wide=True):
        """What lies behind the liner straight out from it (independent of who looks): "body", "window" (glass with
        sky or something far behind; a blacked-out pillar is glass with body right behind it), "cover" (a trim
        part's front) or "hole" (nothing within reach). The back of a part is not drawn and is looked through.
        wide: body behind glass counts only if it is BLACKOUT_W wide around p; narrower things behind the glass (a
        sensor housing at the windshield top) would pull the liner down into a hanging tongue."""
        k = _straight_out(p, n)
        if k == "glass-body" and wide:
            u = n.orthogonal().normalized()
            v = n.cross(u).normalized()
            for o in (u, -u, v, -v):
                if _straight_out(p + o * (BLACKOUT_W / 2), n) not in ("glass-body", "body"):
                    return "window"
        return "body" if k == "glass-body" else k

    def _straight_out(p, n):
        org, d, left, glass_at = p + n * 0.01, -n, reach, None
        for _ in range(10):
            hit = tree.ray_cast(org, d, left)
            if hit[2] is None:
                return "hole" if glass_at is None else "window"
            lab_ = tri_lab[hit[2]]
            left -= hit[3] + 0.002
            org = hit[0] + d * 0.002
            if lab_ == GLASS:
                if glass_at is None:
                    glass_at = True
                    left = min(left, 0.35)
                continue
            if lab_ == COVER and not _front(hit[2], d):
                continue
            if lab_ == BODY:
                return "glass-body" if glass_at else "body"
            return "cover"
        return "window"

    def needed(p, n=None, why=None):
        """Does an occupant need lining at p? Pillars, rails and the cowl are lined edge to edge, decided straight out
        from the liner so every seat sees the same edge. In front of a window or a trim part there is no lining,
        unless an occupant would see open air through the body there (the slit above a headliner's edge, a gap
        beside a glass edge): any eye that sees such a hole wins. Faces seen from behind are not drawn (Roblox)."""
        k = straight_out(p, n)
        if why is not None:
            why.append(f"straight out: {k}")
        if k in ("body", "hole"):
            return True
        for e in eye_v:
            v, d = verdict(e, p)
            if v == "hole" and -float(d.dot(n)) > 0.1:
                if why is not None:
                    why.append(f"eye {tuple(round(c, 2) for c in e)} sees a hole")
                return True
        return False

    # where the liner ends because a cover hides the body behind it, the cut would follow the cover's edge exactly
    # and a glancing view slips between the two (E-Class: under the headliner's edge at the B-pillar). Carry the
    # liner on under the cover for OVERLAP; it stays hidden there.
    from mathutils.kdtree import KDTree
    bm.verts.ensure_lookup_table()
    kept = [v.co.copy() for v in bm.verts if needed(v.co, v.normal)]
    kd = KDTree(max(len(kept), 1))
    for i, q in enumerate(kept):
        kd.insert(q, i)
    kd.balance()

    def body_behind(p, n):
        if needed(p, n):
            return True
        return bool(kept) and kd.find(p)[2] < OVERLAP and straight_out(p, n) == "cover"

    if os.environ.get("CL_RAY"):            # debug: voxels (label/dist/sealed) along a segment "x,y,z>x,y,z"
        p0, p1 = (np.array(tuple(map(float, t.split(",")))) for t in os.environ["CL_RAY"].split(">"))
        out, last = [], None
        for t in np.linspace(0, 1, int(np.linalg.norm(p1 - p0) / h) + 1):
            q = np.clip(np.rint((p0 + (p1 - p0) * t - lo) / h).astype(int), 0, np.array(shape) - 1)
            st = (int(lab[tuple(q)]), round(float(dist[tuple(q)]), 1), int(region[tuple(q)]))
            if st != last:
                out.append(f"{(lo + h * q).round(2).tolist()}:{st}")
                last = st
        log("  ray " + " ".join(out))
    if os.environ.get("CL_PROBE"):          # debug: why the edge cut keeps or drops the liner near a point
        for spec in os.environ["CL_PROBE"].split(";"):
            q = Vector(tuple(map(float, spec.split(","))))
            v = min(bm.verts, key=lambda u: (u.co - q).length)
            why = []
            k = needed(v.co, v.normal, why)
            log(f"  probe {spec}: vertex {tuple(round(c, 2) for c in v.co)} keep={k}")
            vj = np.clip(np.rint((np.array(q) - lo) / h).astype(int), 0, np.array(shape) - 1)
            row = range(max(0, vj[0] - 6), min(shape[0], vj[0] + 7))
            log("     voxels along x (label/dist/sealed): " + " ".join(
                f"{lo[0] + h * i:+.2f}:{lab[i, vj[1], vj[2]]}/{dist[i, vj[1], vj[2]]:.1f}/{int(region[i, vj[1], vj[2]])}"
                for i in row))
            for w in why[-12:]:
                log("     " + w)
    cut = 0 if os.environ.get("CL_NOCUT") else _contour_cut(bm, body_behind)
    log(f"  cabin liner: edge cut along the glass and the trim, {cut} edges split")
    spikes = _trim_spikes(bm)
    _relax(bm, 6, boundary_only=True)
    n_cut = len(bm.faces)
    _cluster(bm, coarse, keep_edges=True)
    log(f"  cabin liner: {n_cut} faces thinned on a {coarse} stud grid away from the cut edge to {len(bm.faces)}")
    log("  cabin liner: folded faces (found, deleted): %d, %d" % _unfold(bm))
    log(f"  cabin liner: {spikes} spike faces trimmed off the cut edge")
    if cowl:
        # the strip between the dash top and the windshield base faces the driver head on: the voxel surface's
        # ripples read as lumps there, so it gets extra smoothing (its edges stay where the cut put them)
        flat = [v for v in bm.verts if v.co.y > cowl[0] and v.co.z < cowl[1] + COWL_RISE and not v.is_boundary]
        _relax(bm, int(os.environ.get("CL_COWL", "12")), only=flat)
    _drop_small_islands(bm, min_area=0.08)
    bm.normal_update()
    log(f"  cabin liner: {_skirt(bm, tree, tri_lab)} edge skirts reach back to the wall")
    # the colour border is cut into the surface at the belt height: chosen per triangle, it was a sawtooth of
    # triangle edges, worst where the surface lies flat at that height (the parcel shelf)
    bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-4,
                           plane_co=(0.0, 0.0, belt_z), plane_no=(0.0, 0.0, 1.0))
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
    bm.normal_update()
    side = _split_sides(bm, belt_z, cowl)
    up, low = bm.copy(), bm
    up.faces.ensure_lookup_table()
    low.faces.ensure_lookup_table()
    bmesh.ops.delete(up, geom=[up.faces[i] for i in range(len(up.faces)) if not side[i]], context="FACES")
    bmesh.ops.delete(low, geom=[low.faces[i] for i in range(len(low.faces)) if side[i]], context="FACES")
    for b in (up, low):
        bmesh.ops.delete(b, geom=[v for v in b.verts if not v.link_faces], context="VERTS")
    return {"upper": up, "lower": low}, None


def _split_sides(bm, belt_z, cowl, min_area=0.15):
    """Per face (by index): True for the headliner colour. Face by face along the belt line the colour border
    zigzags and leaves single triangles of one colour inside the other (loose shards to the eye), so patches of
    one colour smaller than min_area take the colour around them."""
    bm.faces.ensure_lookup_table()
    side = [_upper(f, belt_z, cowl) for f in bm.faces]
    seen = [False] * len(side)
    for i0 in range(len(side)):
        if seen[i0]:
            continue
        patch, stack, area, border = [], [i0], 0.0, set()
        seen[i0] = True
        while stack:
            i = stack.pop()
            patch.append(i)
            area += bm.faces[i].calc_area()
            for e in bm.faces[i].edges:
                for g in e.link_faces:
                    j = g.index
                    if side[j] != side[i0]:
                        border.add(j)
                    elif not seen[j]:
                        seen[j] = True
                        stack.append(j)
        if area < min_area and border:
            for i in patch:
                side[i] = not side[i0]
    return side


def _upper(f, belt_z, cowl):
    return headliner_side(f.calc_center_median(), f.normal, belt_z, cowl)


def headliner_side(c, n, belt_z, cowl):
    """The liner's colour rule, for a face centre c with unit normal n (world space): True for the headliner colour.
    Also used for the window seal faces the occupants see, so they take the colour of the liner around them."""
    # the cowl strip under the windshield is dash coloured where it lies flat or faces the occupants like the dash
    # front: a box alone also took the A-pillars' feet (they face sideways), and the border climbed each pillar
    facing_back = n.y < -0.7 and abs(n.x) < 0.4     # a patch on the dash front looks straight at the occupants
    if cowl and c.y > cowl[0] and c.z < cowl[1] + COWL_RISE and (n.z > COWL_UP or facing_back):
        return False
    return c.z > belt_z


def _seam_shows_body(tree, tri_lab, tri_n, p, d, reach=4.0):
    """Straight out through a seam from p along d: is the first face drawn towards p bare body (or nothing)? A part
    seen from behind is not drawn and is looked through (the X7's door skin faces the body, and the slot between
    the door top and the door panel showed the bare door behind it); glass means a window, not a seam."""
    org, left = p, reach
    for _ in range(8):
        hit = tree.ray_cast(org, d, left)
        if hit[0] is None:
            return True
        i = hit[2]
        if tri_lab[i] == GLASS:
            return False
        if tri_lab[i] == BODY:
            return True
        if float(np.dot(tri_n[i], tuple(d))) < 0:      # a cover's front: it hides what is behind it
            return False
        left -= hit[3] + 0.002
        org = hit[0] + d * 0.002
    return False


def _wall_tree(walls):
    from mathutils.bvhtree import BVHTree
    vs, ps, lab, nrm = [], [], [], []
    for o, l in walls:
        t = _triangles(o, SMALL_COVER if l == COVER else 0.0)
        b = len(vs)
        vs.extend(map(tuple, t.reshape(-1, 3)))
        ps.extend((b + 3 * i, b + 3 * i + 1, b + 3 * i + 2) for i in range(len(t)))
        lab.extend([l] * len(t))
        nrm.append(np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]) if len(t) else np.zeros((0, 3)))
    return BVHTree.FromPolygons(vs, ps, epsilon=0.0), lab, np.concatenate(nrm)


def _contour_cut(bm, keep_fn, iters=7):
    """Split the mesh exactly where keep_fn changes (bisection along each edge that crosses), then delete the side
    that is not kept. The edge follows the real outline (the glass edge, a trim edge) instead of the triangles."""
    from mathutils import Vector  # noqa: F401
    # classify along a smoothed normal field: the decimated surface's own normals wobble, and the edge follows them
    nrm = {v: v.normal.copy() for v in bm.verts}
    for _ in range(NORMAL_SMOOTH):
        nrm = {v: (sum((nrm[e.other_vert(v)] for e in v.link_edges), nrm[v].copy()) / (len(v.link_edges) + 1))
               .normalized() for v in bm.verts}
    k = {v: keep_fn(v.co, nrm[v]) for v in bm.verts}
    cross = [e for e in bm.edges if k[e.verts[0]] != k[e.verts[1]]]
    new = set()
    for e in cross:
        a, b = e.verts
        pa, pb, na, nb = a.co.copy(), b.co.copy(), nrm[a], nrm[b]
        lo_, hi_ = 0.0, 1.0
        for _ in range(iters):
            t = (lo_ + hi_) / 2
            if keep_fn(pa.lerp(pb, t), na.lerp(nb, t).normalized()) == k[a]:
                lo_ = t
            else:
                hi_ = t
        _, nv = bmesh.utils.edge_split(e, a, (lo_ + hi_) / 2)
        new.add(nv)
    bm.faces.index_update()
    # in index order: a set of faces iterates by memory address, so the new faces came out in a different order
    # every run and the liner (and the audit) differed between runs of the same code (Nordvik leaks 0.19-0.50)
    for f in sorted({f for v in new for f in v.link_faces}, key=lambda f: f.index):
        on = [v for v in f.verts if v in new]
        if len(on) == 2:
            bmesh.ops.connect_verts(bm, verts=on)
    kill = [f for f in bm.faces if not all(k.get(v, True) for v in f.verts if v not in new)]
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
    return len(cross)


def _relax(bm, iters, factor=0.5, boundary_only=False, only=None):
    """Laplacian smoothing; open edges are smoothed along themselves only, so a jagged edge becomes a clean line
    without the surface shrinking away from it."""
    for _ in range(iters):
        new = {}
        for v in (bm.verts if only is None else only):
            if boundary_only and not v.is_boundary:
                continue
            if v.is_boundary:
                nb = [e.other_vert(v) for e in v.link_edges if e.is_boundary]
                if len(nb) != 2:
                    continue
            else:
                nb = [e.other_vert(v) for e in v.link_edges]
            if nb:
                m = sum((u.co for u in nb), v.co * 0) / len(nb)
                new[v] = v.co.lerp(m, factor)
        for v, p in new.items():
            v.co = p


def _unfold(bm, rounds=4, limit=-0.5):
    """Merging vertices into grid cells can push one past an edge, folding its triangle back over the next one (Trailo:
    a black triangle on the rear door liner, smooth shading across the fold). Move each folded face's inner vertices
    to the mean of their neighbours until it lies flat again; returns (folded before, still folded)."""
    def folded():
        out = []
        for f in bm.faces:
            m = sum((g.normal for e in f.edges for g in e.link_faces if g is not f), f.normal * 0)
            if m.length > 1e-6 and f.normal.dot(m.normalized()) < limit:
                out.append(f)
        return out
    bm.normal_update()
    first = bad = folded()
    for _ in range(rounds):
        if not bad:
            break
        vs = {v for f in bad for v in f.verts if not v.is_boundary}
        for v in vs:
            nb = [e.other_vert(v) for e in v.link_edges]
            v.co = sum((u.co for u in nb), v.co * 0) / len(nb)
        bm.normal_update()
        bad = folded()
    # still folded (at an open edge, whose vertices stay put): it faces away from the cabin, so no one sees it, but
    # smooth shading across the fold blackens the face it lies on: delete it
    bmesh.ops.delete(bm, geom=bad, context="FACES")
    return len(first), len(bad)


def _cluster(bm, cell, keep_edges=False):
    """Coarsen by merging the vertices in each cell of a fixed world grid to their mean. Unlike a decimation to a face
    budget it is local: a change to one part of the car changes only the cells it touches (with a budget, a fix at
    the dash moved the liner's edges at every door and the audit numbers with them). keep_edges: vertices on an open
    edge stay where they are, so the cut edge keeps its fine line (merged with the rest, a 0.16 grid left sawtooth
    teeth along it, Volta Q's B-pillar); only the surface behind it is coarsened."""
    from mathutils import Vector
    key = lambda v: (math.floor(v.co.x / cell), math.floor(v.co.y / cell), math.floor(v.co.z / cell))
    groups = {}
    for v in bm.verts:
        if not (keep_edges and v.is_boundary):
            groups.setdefault(key(v), []).append(v)
    for vs in groups.values():
        m = sum((v.co for v in vs), Vector()) / len(vs)
        for v in vs:
            v.co = m
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-6)
    bmesh.ops.dissolve_degenerate(bm, edges=bm.edges[:], dist=1e-6)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])


def _skirt(bm, tree, tri_lab, max_len=0.2):
    """The liner stands `gap` off the walls. Where it ends (under a cover's edge, at a window frame), a glancing
    view slips over its edge into that standoff and meets the wall's back: a hole. A skirt from each edge straight
    back to the wall behind closes it. Facing away from the liner, the way such a glancing view meets it. Edges with
    glass or nothing behind them get none."""
    from mathutils import Vector
    foot = {}
    for v in {v for e in bm.edges if e.is_boundary for v in e.verts}:
        n = v.normal
        if n.length < 0.5:
            continue
        hit = tree.ray_cast(v.co + n * 1e-3, -n, max_len)
        if hit[0] is None or tri_lab[hit[2]] == GLASS:
            continue
        d = (hit[0] - v.co).length - 0.005
        if d > 0.01:
            foot[v] = v.co - n * d
    made = 0
    new = {}
    for e in [e for e in bm.edges if e.is_boundary]:
        a, b = e.verts
        if a not in foot or b not in foot:
            continue
        f0 = e.link_faces[0]
        away = (e.verts[0].co + e.verts[1].co) / 2 - f0.calc_center_median()    # from the liner over its edge
        for v in (a, b):
            if v not in new:
                new[v] = bm.verts.new(foot[v])
        try:
            f = bm.faces.new((a, b, new[b], new[a]))
        except ValueError:
            continue
        f.normal_update()
        if f.normal.dot(away) < 0:
            f.normal_flip()
        made += 1
    bm.normal_update()
    return made


def _trim_spikes(bm, max_rounds=4, max_angle=35.0):
    """Remove thin spikes the edge cut leaves where the outline turns back on itself: the tip of a horn is a
    triangle with two open edges meeting at a sharp angle. Peeled a few rounds so a spike goes whole, not just its
    tip; an ordinary corner of the liner is wider than `max_angle` and is never touched."""
    lim = math.radians(max_angle)

    def tip(f):
        open_ = [e for e in f.edges if e.is_boundary]
        if len(open_) < 2:
            return False
        v = set(open_[0].verts) & set(open_[1].verts)
        if not v:
            return False
        v = v.pop()
        a, b = (e.other_vert(v).co - v.co for e in open_[:2])
        return a.length > 1e-6 and b.length > 1e-6 and a.angle(b) < lim

    gone = 0
    for _ in range(max_rounds):
        kill = [f for f in bm.faces if tip(f)]
        if not kill:
            break
        bmesh.ops.delete(bm, geom=kill, context="FACES")
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
        gone += len(kill)
    return gone


def _drop_small_islands(bm, min_area):
    seen, kill = set(), []
    for f in bm.faces:
        if f in seen:
            continue
        stack, isl = [f], []
        seen.add(f)
        while stack:
            g = stack.pop()
            isl.append(g)
            for e in g.edges:
                for k in e.link_faces:
                    if k not in seen:
                        seen.add(k)
                        stack.append(k)
        if sum(g.calc_area() for g in isl) < min_area:
            kill += isl
    if kill:
        bmesh.ops.delete(bm, geom=kill, context="FACES")
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
