"""Interior audit: what occupants actually see, measured instead of eyeballed.

From every seat's eye point (plus the driver's head turned and moved), cast rays over the whole sphere with Roblox's
drawing rules (one-sided faces: a face seen from behind is not drawn) and classify where each ray ends:

    leak   the ray leaves the car without passing glass: a hole (sky or road through a pillar, the floor, a seam)
    crumb  the first visible face belongs to a loose fragment (tiny island): a floating shard

Prints a summary line `INTERIOR_AUDIT leaks=<per mille> crumbs=<per mille>` and the worst spots (world positions),
and returns the numbers so the converter can fail loudly. Run standalone:

    python interior_audit.py <car.blend>
"""
import math
import os
import sys

import numpy as np

LEAK_LIMIT = 1.0      # per mille of all rays: above this the car is not done
BODY_PARTS = ("Shell", "Trim", "Chrome", "Plate", "Light_")
CRUMB_LIMIT = 0.5


def _fib_dirs(n):
    from mathutils import Vector
    g = math.pi * (3 - math.sqrt(5))
    out = []
    for i in range(n):
        z = 1 - 2 * (i + 0.5) / n
        r = math.sqrt(max(0.0, 1 - z * z))
        out.append(Vector((r * math.cos(g * i), r * math.sin(g * i), z)))
    return out


LINER_TAG = 7         # src_tag of the generated cabin liner (convert_car.SRC_TAGS["liner"])
BACK_COPY_TAG = 8     # a flipped copy of a source face 0.01 behind it (convert_car.SRC_TAGS["back_copy"])
HEADROOM = 0.55       # eye to headliner, as for the cockpit camera (interior_kit: Marker_Eye)


def _ceiling_tree(scene):
    from mathutils.bvhtree import BVHTree
    vs, ps = [], []
    for o in scene.objects:
        if o.type != "MESH" or o.name.startswith(("Marker_", "Preview_")):
            continue
        tags = [0] * len(o.data.polygons)
        if o.data.attributes.get("src_tag") is not None:
            o.data.attributes["src_tag"].data.foreach_get("value", tags)
        b = len(vs)
        vs.extend(o.matrix_world @ v.co for v in o.data.vertices)
        # the source's roof lining, not the generated liner: eyes must be the same before and after it is built
        ps.extend([b + i for i in p.vertices] for p in o.data.polygons if tags[p.index] != LINER_TAG)
    return BVHTree.FromPolygons(vs, ps, epsilon=0.0) if ps else None


def _ceiling(tree, p):
    """Height of the first surface straight above p (headliner, or a glass roof: a head does not go through
    either), or None."""
    from mathutils import Vector
    hit = tree.ray_cast(p, Vector((0, 0, 1)), 6.0)
    return None if hit[0] is None else hit[0].z


def eyes_of(scene):
    """Occupant eye points: 2.45 above each seat marker, but never closer than HEADROOM under the headliner (an
    avatar's head does not go through the roof; the cockpit camera follows the same rule). The driver also gets the
    head moved left, right, forward and up (up: half the headroom)."""
    from mathutils import Vector
    tree = _ceiling_tree(scene)
    eyes = []
    for name in ("Marker_DriverSeat", "Marker_PassengerSeat", "Marker_RearSeat1", "Marker_RearSeat2"):
        m = scene.objects.get(name)
        if not m or not len(m.data.vertices):
            continue
        c = sum((m.matrix_world @ v.co for v in m.data.vertices), Vector()) / len(m.data.vertices)
        e = c + Vector((0, 0, 2.45))
        top = _ceiling(tree, c + Vector((0, 0, 1.6))) if tree else None
        if top is not None:
            e.z = min(e.z, top - HEADROOM)
        eyes.append((name.replace("Marker_", ""), e))
        if name == "Marker_DriverSeat":
            up = 0.2 if top is None else max(0.0, min(0.2, top - HEADROOM / 2 - e.z))
            for k, off in (("left", (-0.25, 0, 0)), ("right", (0.3, 0, 0)), ("fwd", (0, 0.3, 0)), ("up", (0, 0, up))):
                eyes.append(("Driver_" + k, e + Vector(off)))
    me = scene.objects.get("Marker_Eye")
    if me and len(me.data.vertices):
        eyes.append(("Camera", sum((me.matrix_world @ v.co for v in me.data.vertices), Vector()) / len(me.data.vertices)))
    return eyes


def _islands(o):
    """Per face: area of the loose piece it belongs to (vertices merged by position)."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    me = o.data
    nv = len(me.vertices)
    co = np.empty(nv * 3, np.float64)
    me.vertices.foreach_get("co", co)
    key = np.round(co.reshape(-1, 3), 3)
    _, vid = np.unique(key, axis=0, return_inverse=True)
    vid = vid.ravel()
    loops = np.empty(len(me.loops), np.int64)
    me.loops.foreach_get("vertex_index", loops)
    start = np.empty(len(me.polygons), np.int64)
    me.polygons.foreach_get("loop_start", start)
    total = np.empty(len(me.polygons), np.int64)
    me.polygons.foreach_get("loop_total", total)
    area = np.empty(len(me.polygons), np.float64)
    me.polygons.foreach_get("area", area)
    if not len(start):
        return np.zeros(0)
    li = np.repeat(start - np.cumsum(total) + total, total) + np.arange(total.sum())    # every loop of every face
    a = vid[loops[li]]
    fidx = np.repeat(np.arange(len(start)), total)
    n = vid.max() + 1
    # bipartite face-vertex graph: faces sharing a vertex are one piece
    g = coo_matrix((np.ones(len(a)), (fidx, a + len(start))), shape=(len(start) + n, len(start) + n))
    _, lab = connected_components(g, directed=False)
    flab = lab[:len(start)]
    isl_area = np.bincount(flab, weights=area)
    return isl_area[flab]


def _islands_by_part(objs):
    """_islands per object, except that the MeshParts one part was split into for the triangle limit (Interior,
    Interior_2, ...: same transform, cut along y) count as one mesh. Each alone, a liner piece the cut runs through
    reads as two crumbs (X7: 0.05 per mille of crumbs that are not there)."""
    import re
    from types import SimpleNamespace
    import bmesh
    import bpy
    groups = {}
    for o in objs:
        groups.setdefault((re.sub(r"_\d+$", "", o.name), tuple(map(tuple, o.matrix_world))), []).append(o)
    out = {}
    for parts in groups.values():
        if len(parts) == 1:
            out[parts[0].name] = _islands(parts[0])
            continue
        bm = bmesh.new()
        for p in parts:
            bm.from_mesh(p.data)            # appends: faces keep the parts' order
        me = bpy.data.meshes.new("_audit_islands")
        bm.to_mesh(me)
        bm.free()
        a = _islands(SimpleNamespace(data=me))
        bpy.data.meshes.remove(me)
        off = 0
        for p in parts:
            n = len(p.data.polygons)
            out[p.name], off = a[off:off + n], off + n
    return out


def audit(scene, n_dirs=20000, log=print, crumb_area=0.06):
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    objs = [o for o in scene.objects if o.type == "MESH" and not o.name.startswith(("Marker_", "Preview_"))]
    vs, ps, nrm, glass, own, isl = [], [], [], [], [], []
    copies = set()
    isl_of = _islands_by_part(objs)
    for o in objs:
        mw = o.matrix_world
        nm = mw.to_3x3().inverted_safe().transposed()
        b = len(vs)
        vs.extend(mw @ v.co for v in o.data.vertices)
        ia = isl_of[o.name]
        g = o.name.startswith("Glass")
        tags = [0] * len(o.data.polygons)
        if o.data.attributes.get("src_tag") is not None:
            o.data.attributes["src_tag"].data.foreach_get("value", tags)
        body = o.name.startswith(BODY_PARTS)
        for p in o.data.polygons:
            ps.append([b + i for i in p.vertices])
            nrm.append((nm @ p.normal).normalized())
            glass.append(g)
            own.append(o.name)
            # only generated faces (liner, backing, seals, plugs) and the source body can be debris; the cockpit
            # kit's switches and spokes are small on purpose
            isl.append(ia[p.index] if len(ia) and (body or tags[p.index]) else 1e9)
            if tags[p.index] == BACK_COPY_TAG:
                copies.add(len(ps) - 1)
    tree = BVHTree.FromPolygons(vs, ps, epsilon=0.0)
    for i in copies:   # a back copy is part of the face it copies: it is loose only if that face is
        c = sum((vs[k] for k in ps[i]), Vector()) / len(ps[i])
        isl[i] = max((isl[j] for _, _, j, _ in tree.find_nearest_range(c, 0.02)
                      if j not in copies and nrm[j].dot(nrm[i]) < -0.9), default=isl[i])
    lo = Vector([min(v[i] for v in vs) for i in range(3)])
    hi = Vector([max(v[i] for v in vs) for i in range(3)])
    far = (hi - lo).length * 2
    dirs = _fib_dirs(n_dirs)
    leaks, crumbs, total = [], [], 0
    per_eye = {}
    for name, e in eyes_of(scene):
        nl = nc = 0
        for d in dirs:
            total += 1
            org, last = e.copy(), None
            for _ in range(24):
                hit = tree.ray_cast(org, d, far)
                if hit[0] is None:                          # out of the car without glass: a hole
                    nl += 1
                    leaks.append((last if last is not None else e + d * 3.0, name))
                    break
                i = hit[2]
                if glass[i]:
                    break                                   # a window: seeing out is intended
                if nrm[i].dot(d) >= 0:                      # a two-sided panel: its front face shares this spot
                    i = next((j for _, _, j, _ in tree.find_nearest_range(hit[0], 1e-4)
                              if nrm[j].dot(d) < 0 and nrm[j].dot(nrm[i]) < -0.9), i)
                if nrm[i].dot(d) < 0:                       # drawn: this is what the occupant sees
                    if isl[i] < crumb_area:
                        nc += 1
                        crumbs.append((hit[0].copy(), own[i]))
                    break
                last = hit[0].copy()
                org = hit[0] + d * 1e-3
        per_eye[name] = (nl, nc)
    leak_pm = 1000.0 * len(leaks) / max(total, 1)
    crumb_pm = 1000.0 * len(crumbs) / max(total, 1)
    log(f"INTERIOR_AUDIT leaks={leak_pm:.2f} crumbs={crumb_pm:.2f} (per mille of {total} rays from "
        f"{len(per_eye)} eye points)")
    for name, (nl, nc) in per_eye.items():
        if nl or nc:
            log(f"  {name:16} leaks {nl:5}  crumbs {nc:5}")
    for label, items in (("leak", leaks), ("crumb", crumbs)):
        if not items:
            continue
        cells = {}
        for p, who in items:
            k = (round(p.x / 0.4), round(p.y / 0.4), round(p.z / 0.4))
            cells.setdefault(k, []).append((p, who))
        worst = sorted(cells.values(), key=len, reverse=True)[:int(os.environ.get("IA_SPOTS", "8"))]
        for c in worst:
            m = sum((p for p, _ in c), Vector()) / len(c)
            names = sorted({w for _, w in c})
            log(f"    {label} spot x {m.x:+.2f} y {m.y:+.2f} z {m.z:.2f}  ({len(c)} rays) {', '.join(names[:3])}")
    ok = leak_pm <= LEAK_LIMIT and crumb_pm <= CRUMB_LIMIT
    if not ok:
        log("  WARNING interior audit over the limit: occupants see holes or loose shards (spots above)")
    return {"leaks": leak_pm, "crumbs": crumb_pm, "ok": ok}


if __name__ == "__main__":
    import bpy
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    bpy.ops.wm.open_mainfile(filepath=args[0])
    audit(bpy.context.scene)
