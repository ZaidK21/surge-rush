"""
First-person cockpit shell, cut from a source car's own interior (cockpits.json: one per class).

    python -I cockpit_build.py <Class> [--render]

Cockpit space: studs, +Y forward, +Z up, origin at the driver's eye (the game puts it at the camera). The source's
scale is the car's own (convert_car's studs per metre), so the bonnet seen through the glass matches the real body.

Stage 1 (this file so far): keep only the faces the driver can see. The camera never moves off the eye (it yaws a few
degrees with the steering), so a face is kept when a ray from the eye reaches it inside the widest view (a 21:9 screen
at the top FOV). Roblox draws a face from its front only: a kept face seen from behind is turned round, unless a twin
face on the same spot already looks at the eye (double-sided source panels). The steering wheel turns, so the faces
behind it are tested with the wheel taken away. Writes blender/exports/cockpits/<Class>_cut.blend and _cut.json.
"""
import json
import math
import os
import re
import sys

import bpy  # noqa: I001 (bpy first: it makes bmesh importable)
import bmesh
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asset_io  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "blender", "exports", "cockpits")
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
CLASS = args[0]
CFG = json.load(open(os.path.join(HERE, "cockpits.json")))[CLASS]
SPEC = json.load(open(os.path.join(HERE, "cars.json")))[CFG["car"]]

# The widest view: Roblox FOV is vertical, at most 80 degrees (72 + speed widening), the camera pitched 4 degrees
# down and yawed up to 6 degrees with the steering; on a 21:9 screen that is about +-62 degrees across. Margins on top.
YAW_MAX, PITCH_LO, PITCH_HI = math.radians(72), math.radians(-52), math.radians(40)
REACH = 40.0                       # studs: the bonnet's tip and the mirrors are well inside
GLASSY = re.compile(r"glass|window|windshield|verre|steklo|vidro", re.I)
STEER = re.compile(CFG.get("steer") or r"steer|volant|lenkrad|st_wheel|stwheel|s_wheel|wheel_?int|int_?wheel|rul", re.I)
DROP_OBJ = re.compile(SPEC["drop_obj"], re.I) if SPEC.get("drop_obj") else None


# ----------------------------------------------------------------------------- 1. load and join in world space
SRC = os.path.join(ROOT, "assets_src", SPEC["src"])
if not os.path.exists(SRC):
    SRC = os.path.join(os.path.dirname(os.path.dirname(SRC)), os.path.basename(SRC))
asset_io.load_any(SRC)
asset_io.relink_images(asset_io.asset_root(SRC))
sc = bpy.context.scene
dg = bpy.context.evaluated_depsgraph_get()

parts = []                       # (object name, mesh in world space, face count, world bbox lo, hi)
for o in list(sc.objects):
    if o.type != "MESH" or (DROP_OBJ and DROP_OBJ.search(o.name)):
        continue
    me = bpy.data.meshes.new_from_object(o.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    if not len(me.polygons):
        continue
    if not me.materials and o.material_slots:
        for s in o.material_slots:
            me.materials.append(s.material)
    me.transform(o.matrix_world)
    co = np.empty(len(me.vertices) * 3)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    parts.append((o.name, me, len(me.polygons), co.min(0), co.max(0)))
for o in list(sc.objects):
    bpy.data.objects.remove(o, do_unlink=True)

# The car's extent leaves out ground planes and fake shadows (a handful of faces), which would shrink the car.
solid = [p for p in parts if p[2] > 8] or parts
lo = np.min([p[3] for p in solid], 0)
hi = np.max([p[4] for p in solid], 0)
ext = hi - lo
long_axis = 0 if ext[0] > ext[1] else 1
m_per_unit = SPEC["length_m"] / ext[long_axis]
height_m = ext[2] * m_per_unit
spm = SPEC.get("studs_per_m") or max(3.0, min(3.7, 4.3 / height_m))   # as convert_car: the car's own studs
S = spm * m_per_unit                                                  # studs per source unit
mid = (lo + hi) / 2


def mat_name(me, i):
    m = me.materials[i] if i < len(me.materials) else None
    return m.name if m else ""


def islands(me, faces):
    """Connected pieces (shared vertices) among the given faces: a list of face-index arrays."""
    parent = {}

    def root(v):
        while parent.setdefault(v, v) != v:
            parent[v] = parent[parent[v]]
            v = parent[v]
        return v
    for f in faces:
        vs = me.polygons[f].vertices
        r0 = root(vs[0])
        for v in vs[1:]:
            r = root(v)
            if r != r0:
                parent[r] = r0
    groups = {}
    for f in faces:
        groups.setdefault(root(me.polygons[f].vertices[0]), []).append(f)
    return [np.array(g) for g in groups.values()]


# The steering wheel turns, so it must be its own piece: the rim (a ring 0.28-0.5 m across, under 0.2 m thick) and
# whatever sits inside its circle (spokes, hub, paddles), but not the column behind it. Search among the faces named
# like a steering wheel (object or material), else around cockpits.json "wheel_hint" (source units: the hub), else
# among whole pieces shaped like one, in the upper cabin, nearest a side (the driver sits off-centre).
hint = np.array(CFG["wheel_hint"]) if CFG.get("wheel_hint") else None
pool = []                                   # (part index, face ids) to search
for i, (name, me, n, plo, phi) in enumerate(parts):
    named = STEER.search(name)
    fm = np.array([named or bool(STEER.search(mat_name(me, p.material_index))) for p in me.polygons])
    if hint is not None:
        if np.all(plo - 0.3 / m_per_unit <= hint) and np.all(hint <= phi + 0.3 / m_per_unit):
            ctr = np.array([p.center[:] for p in me.polygons])
            fm = np.linalg.norm(ctr - hint, axis=1) < 0.3 / m_per_unit
        else:
            fm[:] = False
    if fm.any():
        pool.append((i, np.nonzero(fm)[0]))
if not pool:
    for i, (name, me, n, plo, phi) in enumerate(parts):
        d = sorted((phi - plo) * m_per_unit)
        rel_z = ((plo + phi) / 2 - lo)[2] / ext[2]
        if 0.28 <= d[1] <= 0.5 and d[2] <= 0.52 and d[0] <= 0.2 and 0.45 <= rel_z <= 0.75:
            pool.append((i, np.arange(n)))
pieces = []                                 # (part index, face ids, centre, sorted dims in metres)
for i, faces in pool:
    me = parts[i][1]
    for g in islands(me, faces):
        co = np.array([me.vertices[v].co[:] for f in g for v in me.polygons[f].vertices])
        pieces.append((i, g, (co.min(0) + co.max(0)) / 2, np.sort((co.max(0) - co.min(0)) * m_per_unit), co))
pieces = [p for p in pieces if p[3][2] <= 0.52]
# A rim modelled in segments (left and right halves, a top piece) is one candidate too: pieces that touch, merged.
gap = CFG.get("rim_gap", 0.01) / m_per_unit
lo_p = np.array([p[4].min(0) for p in pieces]).reshape(-1, 3)
hi_p = np.array([p[4].max(0) for p in pieces]).reshape(-1, 3)
grp = list(range(len(pieces)))


def top(k):
    while grp[k] != k:
        k = grp[k]
    return k
for a_ in range(len(pieces)):
    for b_ in range(a_ + 1, len(pieces)):
        if np.all(lo_p[a_] - gap <= hi_p[b_]) and np.all(lo_p[b_] - gap <= hi_p[a_]):
            grp[top(b_)] = top(a_)
clusters = {}
for k in range(len(pieces)):
    clusters.setdefault(top(k), []).append(k)
cands = [[k] for k in range(len(pieces))] + [ks for ks in clusters.values() if len(ks) > 1]


def shape(ks):
    co = np.vstack([pieces[k][4] for k in ks])
    return co, (co.min(0) + co.max(0)) / 2, np.sort((co.max(0) - co.min(0)) * m_per_unit)


rims = []
if CFG.get("wheel_ring"):         # [centre (source units), radius m]: a rim in loose segments among dash pieces
    rc, rr = np.array(CFG["wheel_ring"][0]), CFG["wheel_ring"][1] / m_per_unit
    ks = [k for k, p in enumerate(pieces) if np.all(np.linalg.norm(p[4] - rc, axis=1) <= rr)]
    co, c, d = shape(ks) if ks else (None, None, None)
    if ks:
        rims.append((ks, co, c, d, 0))
for ks in ([] if rims else cands):
    co, c, d = shape(ks)
    if 0.28 <= d[1] <= 0.5 and d[2] <= 0.52 and d[0] <= 0.2:
        rims.append((ks, co, c, d, sum(len(pieces[k][1]) for k in ks)))
if not rims:
    for p in sorted(pieces, key=lambda p: -p[3][2])[:12]:
        print("  piece", parts[p[0]][0], len(p[1]), "faces, dims m", p[3].round(3), "centre", p[2].round(3))
    sys.exit(f"{CLASS}: no steering wheel rim found among {len(pieces)} pieces")
# the rim nearest a side (in a 2-seater the passenger has none), then the one with most faces (a whole segmented rim)
rim = max(rims, key=lambda r: (round(abs((r[2] - mid)[1 - long_axis]) * m_per_unit, 1), r[4]))
wc, R = rim[2], rim[3][2] / 2 / m_per_unit
ax = np.linalg.eigh(np.cov((rim[1] - wc).T))[1][:, 0]
wmask = {}
more_rx, more_reach = (re.compile(CFG["wheel_more"]["o"]), CFG["wheel_more"]["reach"]) if CFG.get("wheel_more") \
    else (None, 0)
for i, g, c, d, co in pieces:       # inside the rim's circle and within 12 cm of its plane: spokes, hub, paddles
    reach = R * (more_reach if more_rx and more_rx.search(parts[i][0]) else 1.12)
    if np.all(np.linalg.norm(co - wc, axis=1) <= reach) and np.all(np.abs((co - wc) @ ax) <= 0.12 / m_per_unit):
        wmask.setdefault(i, set()).update(g.tolist())
print(f"wheel: rim {rim[3].round(3)} m, {sum(len(v) for v in wmask.values())} faces "
      f"from {sorted({parts[i][0] for i in wmask})[:6]}")
front = SPEC.get("front") or (("+" if (wc - mid)[long_axis] > 0 else "-") + "XY"[long_axis])
fwd = np.array({"+Y": (0, 1, 0), "-Y": (0, -1, 0), "+X": (1, 0, 0), "-X": (-1, 0, 0)}[front], float)
anchor = wc
back_m, up_m = CFG.get("eye", (0.62, 0.30))
eye_src = anchor - fwd * back_m / m_per_unit + np.array((0, 0, up_m / m_per_unit))

# Join into one mesh; every face remembers its source piece and whether it is the steering wheel.
names = [p[0] for p in parts]
objs = []
for i, (name, me, *_) in enumerate(parts):
    n = len(me.polygons)
    a = me.attributes.new("src_obj", "INT", "FACE")
    a.data.foreach_set("value", [i] * n)
    wf = np.zeros(n, int)
    wf[list(wmask.get(i, ()))] = 1
    w = me.attributes.new("wheel", "INT", "FACE")
    w.data.foreach_set("value", wf.tolist())
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    objs.append(ob)
bpy.ops.object.select_all(action="DESELECT")
for ob in objs:
    ob.select_set(True)
bpy.context.view_layer.objects.active = objs[0]
bpy.ops.object.join()
shell = bpy.context.view_layer.objects.active
shell.name = CLASS + "_Shell"
me = shell.data

yaw = {"+Y": 0, "-Y": 180, "+X": 90, "-X": -90}[front]
XF = Matrix.Rotation(math.radians(yaw), 4, "Z") @ Matrix.Scale(S, 4) @ Matrix.Translation(-Vector(eye_src))
me.transform(XF)
me.update()

# The eye sits a head's depth (0.17 m) in front of the seat back or headrest, if that is nearer the wheel than the
# configured distance (compact cabins: the Volta's seat is 0.55 m behind its wheel).
_wcs = XF @ Vector(wc)
_bv = BVHTree.FromPolygons([v.co[:] for v in me.vertices],
                           [tuple(p.vertices) for p in me.polygons if not me.attributes["wheel"].data[p.index].value],
                           all_triangles=False)
_hit = _bv.ray_cast(Vector((_wcs.x, _wcs.y - 0.3 * spm, 0)), Vector((0, -1, 0)), 2 * spm)
if _hit[0] is not None and _hit[0].y + 0.17 * spm > 0:
    shift = _hit[0].y + 0.17 * spm
    me.transform(Matrix.Translation((0, -shift, 0)))
    me.update()
    back_m -= shift / spm
print(f"  eye {back_m:.2f} m behind and {up_m:.2f} m above the wheel centre"
      f" (seat back {(_wcs.y - _hit[0].y) / spm if _hit[0] else float('nan'):.2f} m behind it)")


# ----------------------------------------------------------------------------- 2. what the driver can see
def arr(coll, attr, n, w):
    a = np.empty(n * w)
    coll.foreach_get(attr, a)
    return a.reshape(n, w) if w > 1 else a


nv, nf = len(me.vertices), len(me.polygons)
V = arr(me.vertices, "co", nv, 3)
C = arr(me.polygons, "center", nf, 3)
N = arr(me.polygons, "normal", nf, 3)
L0 = arr(me.polygons, "loop_start", nf, 1).astype(int)
LT = arr(me.polygons, "loop_total", nf, 1).astype(int)
LV = arr(me.loops, "vertex_index", len(me.loops), 1).astype(int)
MI = arr(me.polygons, "material_index", nf, 1).astype(int)
WH = np.array([d.value for d in me.attributes["wheel"].data], bool)
glass_m = np.array([bool(m and GLASSY.search(m.name)) for m in me.materials] or [False])
GL = glass_m[np.clip(MI, 0, len(glass_m) - 1)]
polys = [tuple(LV[L0[f]:L0[f] + LT[f]]) for f in range(nf)]

dist = np.linalg.norm(C, axis=1)
yaw_f = np.arctan2(C[:, 0], C[:, 1])
pit_f = np.arctan2(C[:, 2], np.hypot(C[:, 0], C[:, 1]))
cand = (dist < REACH) & (np.abs(yaw_f) < YAW_MAX + 0.15) & (pit_f > PITCH_LO - 0.15) & (pit_f < PITCH_HI + 0.15)
print(f"{CLASS}: {nf} faces, {cand.sum()} in the view cone; S={S:.4f} studs/unit ({spm:.2f} studs/m), front {front}")


def bvh_of(mask):
    idx = np.nonzero(mask)[0]
    return BVHTree.FromPolygons(V.tolist(), [polys[i] for i in idx], all_triangles=False, epsilon=0.0), idx


ORIGIN = Vector((0, 0, 0))


def seen(face_ids, bvh, idx):
    """Faces a ray from the eye reaches (target face, or a coplanar twin, first). Samples: centre and the corners
    pulled 15% in, so a face half hidden behind an edge still counts."""
    out = np.zeros(nf, bool)
    for f in face_ids:
        c = C[f]
        pts = [c] + [c + 0.85 * (V[v] - c) for v in polys[f][:4]]
        for p in pts:
            d = float(np.linalg.norm(p))
            if d < 1e-4:
                continue
            dv = Vector(p / d)
            hit = bvh.ray_cast(ORIGIN, dv, d + 0.05)
            if hit[0] is None or hit[3] >= d - (0.01 + 0.002 * d):
                ang_y, ang_p = math.atan2(p[0], p[1]), math.atan2(p[2], math.hypot(p[0], p[1]))
                if abs(ang_y) <= YAW_MAX and PITCH_LO <= ang_p <= PITCH_HI:
                    out[f] = True
                    break
    return out


opaque = ~GL
cids = np.nonzero(cand)[0]
bvh_all, _ = bvh_of(opaque)
vis = seen(cids, bvh_all, None)
bvh_nowheel, _ = bvh_of(opaque & ~WH)
vis |= seen(cids[~WH[cids]], bvh_nowheel, None)        # behind the turning wheel


def ray_hits(step):
    """First faces along a dense fan of view rays (through glass: the glass and what is behind it). Catches thin
    faces seen edge-on, which the per-face samples can miss and which would leave a crack."""
    bg, gidx = bvh_of(GL)
    out = np.zeros(nf, bool)
    for pv in np.arange(PITCH_HI, PITCH_LO - 1e-9, -step):
        for yv in np.arange(-YAW_MAX, YAW_MAX + 1e-9, step):
            d = Vector((math.sin(yv) * math.cos(pv), math.cos(yv) * math.cos(pv), math.sin(pv)))
            o = ORIGIN
            for _ in range(3):
                ho = bvh_all.ray_cast(o, d, REACH)
                hg = bg.ray_cast(o, d, REACH)
                if hg[0] is not None and (ho[0] is None or hg[3] < ho[3]):
                    out[gidx[hg[2]]] = True
                    o = hg[0] + d * 1e-3
                    continue
                if ho[0] is not None:
                    out[aidx[ho[2]]] = True
                break
    return out


bvh_all, aidx = bvh_all, np.nonzero(opaque)[0]
fan = ray_hits(math.radians(0.2))
print(f"  view rays add {(fan & ~vis).sum()} faces")
vis |= fan
keep = vis | (WH & cand)                                  # the whole wheel: it turns
print(f"  visible {vis.sum()} faces (+{(keep & ~vis).sum()} wheel), glass {(keep & GL).sum()}")

# Face the eye. A back-facing kept face with a front-facing twin on the same spot (double-sided panel) goes; else it
# is turned round. The wheel keeps its own normals (it turns; it is a closed solid).
facing = np.einsum("ij,ij->i", N, -C) > 0
key = {}
for f in np.nonzero(cand)[0]:
    key.setdefault(tuple(np.round(C[f] / 0.01).astype(int)), []).append(f)
flip, drop = [], []
for f in np.nonzero(keep & ~facing & ~WH)[0]:
    twins = [g for g in key.get(tuple(np.round(C[f] / 0.01).astype(int)), []) if g != f and facing[g]
             and np.dot(N[g], N[f]) < -0.9]
    if twins:
        drop.append(f)
        keep[twins] = True
    else:
        flip.append(f)
keep[drop] = False
print(f"  turned {len(flip)}, dropped {len(drop)} back-facing twins")


# ----------------------------------------------------------------------------- 3. leaks: does the view escape?
def leak_scan(step=math.radians(0.75)):
    """Each direction of the widest view: through glass to the world is fine (that is the road); out of the
    cockpit without glass is a leak (the world would show through a hole in the dash)."""
    kept_opaque = keep & opaque
    bo, _ = bvh_of(kept_opaque)
    bg, _ = bvh_of(keep & GL)
    ys = np.arange(-YAW_MAX, YAW_MAX + 1e-9, step)
    ps = np.arange(PITCH_HI, PITCH_LO - 1e-9, -step)
    img = np.zeros((len(ps), len(ys), 3), np.uint8)
    leaks = 0
    for r, pv in enumerate(ps):
        for c_, yv in enumerate(ys):
            d = Vector((math.sin(yv) * math.cos(pv), math.cos(yv) * math.cos(pv), math.sin(pv)))
            ho = bo.ray_cast(ORIGIN, d, REACH)
            hg = bg.ray_cast(ORIGIN, d, REACH)
            through = hg[0] is not None and (ho[0] is None or hg[3] < ho[3])
            if ho[0] is not None:
                img[r, c_] = (90, 90, 90) if not through else (70, 110, 140)
            elif through:
                img[r, c_] = (150, 200, 240)
            else:
                img[r, c_] = (255, 0, 200)
                leaks += 1
    return img, leaks / img[..., 0].size


img, leak = leak_scan()
print(f"  leak {leak * 100:.3f}% of the view")

# ----------------------------------------------------------------------------- 4. cut, report, save
wheel_pts = np.array([V[v] for f in np.nonzero(WH & keep)[0] for v in polys[f]])
wc_ = (wheel_pts.min(0) + wheel_pts.max(0)) / 2
ev, evec = np.linalg.eigh(np.cov((wheel_pts - wc_).T))
axis = evec[:, 0] * (1 if np.dot(evec[:, 0], -wc_) > 0 else -1)      # the wheel's plane normal, towards the driver

bm = bmesh.new()
bm.from_mesh(me)
bm.faces.ensure_lookup_table()
for f in flip:
    bm.faces[f].normal_flip()
bmesh.ops.delete(bm, geom=[bm.faces[f] for f in range(nf) if not keep[f]], context="FACES")
bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
bm.to_mesh(me)
bm.free()
me.update()

report = {}
for p in me.polygons:
    m = me.materials[p.material_index] if p.material_index < len(me.materials) else None
    report[m.name if m else "-"] = report.get(m.name if m else "-", 0) + 1
os.makedirs(OUT, exist_ok=True)
meta = {"class": CLASS, "car": CFG["car"], "studs_per_unit": S, "studs_per_m": spm, "front": front,
        "faces": len(me.polygons), "leak_pct": round(leak * 100, 4),
        "wheel": {"pivot": [round(x, 4) for x in wc_], "axis": [round(x, 4) for x in axis],
                  "radius": round(float(np.max(np.linalg.norm(np.cross(wheel_pts - wc_, axis), axis=1))), 4)},
        "materials": dict(sorted(report.items(), key=lambda kv: -kv[1])), "objects": names,
        "src": os.path.relpath(SRC, ROOT)}
with open(os.path.join(OUT, CLASS + "_cut.json.tmp"), "w") as f:
    json.dump(meta, f, indent=1)
os.replace(os.path.join(OUT, CLASS + "_cut.json.tmp"), os.path.join(OUT, CLASS + "_cut.json"))
try:
    from PIL import Image
    Image.fromarray(img).resize((img.shape[1] * 4, img.shape[0] * 4), Image.NEAREST).save(
        os.path.join(OUT, CLASS + "_leaks.png"))
except ImportError:
    pass
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, CLASS + "_cut.blend"))
print(f"  kept {len(me.polygons)} faces; wheel pivot {meta['wheel']}")
for k, v in list(meta["materials"].items())[:60]:
    print(f"    {v:7d}  {k}")
