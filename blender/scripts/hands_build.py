"""
Cockpit hands: plain, smooth driving gloves built from simple shapes for each class's own steering wheel, with a
shirt sleeve the game aims at the driver's elbow.
    python -I hands_build.py [Class ...]
Each glove is a palm (the hull of a few spheres), three-bone fingers that wrap the rim (the hand sits tilted on the
rim, the forearm coming from below as at 9 and 3 o'clock), a thumb lying along the rim's driver side and a short
gauntlet; the pieces are fused by a voxel remesh and smoothed, so there are no seams or creases. A raised knuckle pad
and a wrist strap are separate pieces with their own colours (the pad takes the car's accent on Super). The right
hand is built just above 3 o'clock (rim.angle, clear of the spokes), the left is its mirror at 9; with a gear knob
(Vintage) the right hand also gets an RK_* pose over the ball. Needs blender/exports/cockpits/<Class>.json with "rim"
(cockpit_gauges.py). Writes blender/exports/cockpits/hands/Hands_<Class>.glb (parts R_Glove, R_Pad, R_Strap, L_*,
RK_*, Sleeve_R, Sleeve_L) and hands.json, all in the cockpit's own space (studs, the eye at the origin, Roblox axes), so
the glove parts turn with the Wheel part about its pivot.
"""
import json
import math
import os
import sys

import bpy  # noqa: I001 (bpy before bmesh: bmesh only exists once bpy has loaded)
import bmesh
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
CK = os.path.join(ROOT, "blender", "exports", "cockpits")
OUT = os.path.join(CK, "hands")
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
CLASSES = ["Super", "Economy", "Comfort", "Luxury", "Vintage"]

ELBOW = np.array([0.26, -0.47, -0.22])  # the right elbow, metres from the eye (out, down, forward = -z)
VOXEL = 0.0011                          # remesh voxel, metres
TRIS = 12000                            # per glove after decimation
PALM_L = 0.088                          # knuckles to wrist

# (name, offset along the knuckle line from the middle finger's knuckle (m), radius, bone lengths, knuckle set back)
FINGERS = [("index", 0.0185, 0.0098, (0.041, 0.025, 0.021), 0.000),
           ("middle", 0.0, 0.0102, (0.045, 0.028, 0.022), 0.000),
           ("ring", -0.0182, 0.0097, (0.042, 0.026, 0.021), 0.004),
           ("pinky", -0.0352, 0.0087, (0.033, 0.020, 0.019), 0.011)]
Y = np.array([0.0, 1.0, 0.0])


def unit(v):
    return v / np.linalg.norm(v)


# ----------------------------------------------------------------------------- shapes
def sphere_pts(c, r, n=4):
    """An icosphere's vertices around c."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=n, radius=r)
    p = np.array([v.co[:] for v in bm.verts]) + c
    bm.free()
    return p


class Shapes:
    """Convex hulls (capsules, a palm...) collected into one bmesh; they overlap until fuse() remeshes them."""

    def __init__(self):
        self.bm = bmesh.new()

    def hull(self, pts):
        vs = [self.bm.verts.new(p) for p in pts]
        res = bmesh.ops.convex_hull(self.bm, input=vs)
        bmesh.ops.delete(self.bm, geom=list({g for g in res["geom_interior"] + res["geom_unused"]
                                             if isinstance(g, bmesh.types.BMVert)}), context="VERTS")

    def capsule(self, a, b, ra, rb=None):
        self.hull(np.r_[sphere_pts(a, ra), sphere_pts(b, ra if rb is None else rb)])

    def blob(self, centres_radii):
        self.hull(np.vstack([sphere_pts(c, r) for c, r in centres_radii]))

    def mesh(self, name):
        me = bpy.data.meshes.new(name)
        self.bm.to_mesh(me)
        self.bm.free()
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        return ob


def fuse(ob, voxel, tris, smooth=8):
    """Voxel-remesh the overlapping hulls into one closed skin, smooth it, cut it down to about `tris` triangles."""
    bpy.context.view_layer.objects.active = ob
    m = ob.modifiers.new("r", "REMESH")
    m.mode, m.voxel_size = "VOXEL", voxel
    bpy.ops.object.modifier_apply(modifier="r")
    m = ob.modifiers.new("s", "CORRECTIVE_SMOOTH")
    m.iterations, m.smooth_type, m.use_only_smooth = smooth, "LENGTH_WEIGHTED", True
    bpy.ops.object.modifier_apply(modifier="s")
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.quads_convert_to_tris()
    bpy.ops.object.mode_set(mode="OBJECT")
    m = ob.modifiers.new("d", "DECIMATE")
    m.ratio = min(1.0, tris / max(1, len(ob.data.polygons)))
    bpy.ops.object.modifier_apply(modifier="d")
    for p in ob.data.polygons:
        p.use_smooth = True
    return ob


# ----------------------------------------------------------------------------- one hand
def curl(sh, mcp, axis, p0, rc, lead, rf, bones):
    """A finger from its knuckle curling round the line (p0, axis): it leaves the knuckle along `lead` and each bone
    lies tangent to the circle rc (touching it at its middle), so the joints sit just outside it. The finger keeps
    the knuckle's own slant to the line, so it drifts along it as it goes round."""
    d = mcp - p0
    ax0 = d @ axis
    e1 = unit(d - axis * ax0)
    e2 = np.cross(axis, e1)
    circ = lead - axis * (lead @ axis)
    turn = 1.0 if circ @ e2 > 0 else -1.0
    span = [2 * math.atan(L / 2 / rc) for L in bones]
    pts, a, y = [mcp], 0.0, ax0
    for i, L in enumerate(bones):
        a += turn * span[i] * np.linalg.norm(circ)
        y += L * (lead @ axis)
        half = (span[i] + (span[i + 1] if i + 1 < len(bones) else span[i])) / 4
        rr = rc / math.cos(half)
        pts.append(p0 + axis * y + (e1 * math.cos(a) + e2 * math.sin(a)) * rr)
    rads = [rf * 1.08, rf, rf * 0.95, rf * 0.87]
    for i in range(3):
        sh.capsule(pts[i], pts[i + 1], rads[i], rads[i + 1])


def finish(sh, mcps, f, k, h, name, heel_drop=0.0):
    """Palm, gauntlet, then the fused glove, its knuckle pad and wrist strap. Returns (glove, pad, strap, sleeve
    hinge, cuff way)."""
    mk = mcps[1]
    pal = [(m + h * 0.002, fg[2] * 1.1) for m, fg in zip(mcps, FINGERS)]
    pal += [(mk + f * PALM_L * 0.55 + k * 0.024 - h * heel_drop * 0.55, 0.0175),        # thenar
            (mk + f * PALM_L * 0.62 - k * 0.026 - h * heel_drop * 0.62, 0.0155),        # hypothenar
            (mk + f * PALM_L * 0.95 + k * 0.010 - h * heel_drop, 0.0165),
            (mk + f * PALM_L * 0.95 - k * 0.014 - h * heel_drop, 0.0160)]
    sh.blob(pal)
    # gauntlet: from the wrist to the glove's edge, a little wider at the end
    wrist = mk + f * (PALM_L + 0.010) - h * (0.006 + heel_drop)
    cuff_end = wrist + f * 0.050
    sh.capsule(wrist, cuff_end, 0.0215, 0.0245)
    glove = fuse(sh.mesh(name + "_Glove"), VOXEL, TRIS)
    # knuckle pad: a slab following the back of the hand, standing 2 mm proud
    me = glove.data
    bvh = BVHTree.FromPolygons([v.co[:] for v in me.vertices], [tuple(p.vertices) for p in me.polygons])
    pc = mk + f * 0.028
    spheres = []
    for dk in np.linspace(-0.028, 0.019, 5):
        for df in np.linspace(-0.010, 0.022, 4):
            o = pc + k * dk + f * df + h * 0.08
            hit = bvh.ray_cast(Vector(o), Vector(-h), 0.2)[0]
            if hit is None:
                sys.exit(f"{name}: the knuckle pad misses the back of the hand")
            spheres.append((np.array(hit[:]) - h * 0.0025, 0.0045))
    sp = Shapes()
    sp.blob(spheres)
    pad = fuse(sp.mesh(name + "_Pad"), VOXEL * 0.7, 2400, smooth=3)
    # wrist strap: a band round the gauntlet
    ss = Shapes()
    s0 = wrist + f * 0.018
    ss.capsule(s0, s0 + f * 0.010, 0.0260, 0.0264)
    strap = fuse(ss.mesh(name + "_Strap"), VOXEL * 0.6, 2400, smooth=3)
    return glove, pad, strap, cuff_end - f * 0.012, f


def build_hand(rt, f, k, h, name):
    """The right glove round a straight rim along +y (local metres: x out from the wheel's middle, y up the rim, z
    toward the driver), tube radius rt. f: the forearm's way out of the palm, k: the knuckle line (pinky to index),
    h: out of the back of the hand."""
    sh = Shapes()
    rc_min = 0.026                         # a fist cannot close tighter than this round a thin rim
    phi = math.atan2(h[2], h[0])           # the palm touches the rim at this angle round it (x toward z)
    G = np.array([math.cos(phi), 0.0, math.sin(phi)]) * rt
    mcps = []
    for fname, off, rf, bones, back in FINGERS:
        rc = max(rt + rf + 0.001, rc_min)       # 1 mm clear: the rim is not quite round
        mcp = G + h * (rc - rt) + k * off + f * back
        curl(sh, mcp, Y, np.zeros(3), rc, -f, rf, bones)
        mcps.append(mcp)
    # thumb: from its mound over to the rim's driver side, lying along the rim toward the wheel's top
    mk = mcps[1]
    cmc = mk + f * PALM_L * 0.55 + k * 0.030 - h * 0.004
    th_r = max(rt + 0.0108, 0.022)
    a_drv = math.atan2(1.0, -0.25)                              # the driver's side, a little inward
    mcp_t = np.array([th_r * math.cos(a_drv), mk[1] + 0.012, th_r * math.sin(a_drv)])
    tip = np.array([th_r * math.cos(a_drv + 0.25), mk[1] + 0.052, th_r * math.sin(a_drv + 0.25)])
    sh.capsule(cmc, mcp_t, 0.0138, 0.0112)
    sh.capsule(mcp_t, tip, 0.0112, 0.0096)
    return finish(sh, mcps, f, k, h, name)


def build_knob(rb, e, name):
    """The right glove over a gear knob (local metres, the ball's centre at the origin, x right, y up, z toward the
    driver), ball radius rb: palm on top, fingers curled over its front, thumb down its left side; e: the way to
    the elbow."""
    eh = unit(e - Y * (e @ Y))
    f = unit(eh * math.cos(math.radians(18)) - Y * math.sin(math.radians(18)))   # the forearm, a little downhill
    h = unit(Y - f * (Y @ f))
    k = unit(np.cross(f, h))               # pinky to index: toward the thumb's side, the driver's left
    sh = Shapes()
    mcps = []
    for fname, off, rf, bones, back in FINGERS:
        R = rb + rf
        rc = max(math.sqrt(max(R * R - off * off, 0.0)), 0.022)
        mcp = h * (rb + rf * 1.25) - f * 0.004 + k * (off - 0.004) + f * back
        curl(sh, mcp, k, np.zeros(3), rc, -f, rf, bones)
        mcps.append(mcp)
    mk = mcps[1]
    cmc = mk + f * PALM_L * 0.5 + k * 0.030 - h * 0.010
    mcp_t = k * (rb + 0.011) + h * (rb * 0.35) + f * 0.010
    tip = k * (rb + 0.008) - h * (rb * 0.25) - f * 0.016
    sh.capsule(cmc, mcp_t, 0.0138, 0.0112)
    sh.capsule(mcp_t, tip, 0.0112, 0.0096)
    return finish(sh, mcps, f, k, h, name, heel_drop=0.012)


# ----------------------------------------------------------------------------- the cockpit's frame
def frames(cj):
    wh = cj["wheel"]
    piv = np.array(wh["pivot"])
    ax = unit(np.array(wh["axis"]))
    up = unit(np.array([0.0, 1, 0]) - ax * ax[1])
    return piv, ax, up, np.cross(up, ax), cj["rim"]


def place(P, cj, sgn):
    """Local straight-rim metres (right hand) -> the cockpit's game frame in studs; sgn -1 mirrors to the left."""
    piv, ax, up, right, rim = frames(cj)
    spm = cj["studs_per_m"]
    x, y, z = P[:, 0] * spm, P[:, 1] * spm, P[:, 2] * spm
    th = math.radians(rim["angle"]) + y / rim["r"]       # the straight rim bends round the wheel's middle
    rad = rim["r"] + x
    return (piv + ax * rim["h"])[None] + (rad * np.cos(th))[:, None] * (right * sgn)[None] \
        + (rad * np.sin(th))[:, None] * up[None] + z[:, None] * ax[None]


def solve_pose(cj):
    """Where the palm sits round the rim (phi) and how far the hand tilts (alpha) so the forearm way leans as near
    the elbow as a grip allows: f lies in the palm's plane, which touches the rim along y."""
    piv, ax, up, right, rim = frames(cj)
    spm = cj["studs_per_m"]
    a = math.radians(rim["angle"])
    radial, tangent = right * math.cos(a) + up * math.sin(a), up * math.cos(a) - right * math.sin(a)
    d = ELBOW * spm - (piv + ax * rim["h"] + radial * rim["r"])
    e = unit(np.array([d @ radial, d @ tangent, d @ ax]))
    best = None
    for phi in np.radians(np.arange(-30, 61, 5)):            # 0 = the rim's outside, 90 = its driver side
        h = np.array([math.cos(phi), 0, math.sin(phi)])
        across = np.array([-math.sin(phi), 0, math.cos(phi)])
        for al in np.radians(np.arange(10, 31, 5)):     # more tilt twists the fingers round the rim
            f = across * math.cos(al) - Y * math.sin(al)
            score = f @ e - 0.15 * abs(math.degrees(phi) - 15) / 45   # a palm on the outside, a bit toward you
            if best is None or score > best[0]:
                best = (score, phi, al, f, h)
    _, phi, al, f, h = best
    k = np.cross(h, f)
    k = k if k[1] > 0 else -k                                 # pinky to index runs up the rim
    return f, k, h, math.degrees(phi), math.degrees(al), math.degrees(math.acos(np.clip(f @ e, -1, 1)))


def sleeve_mesh(at, f, length=0.32):
    """A tube from inside the gauntlet back along f, widening, its hem turned in (local metres)."""
    u = unit(np.cross(f, Y))
    v = np.cross(f, u)
    seg, rows = 28, 10
    V, F = [], []
    for r in range(rows):
        s = r / (rows - 1)
        rad = 0.034 + 0.016 * s + (0.002 if r == 0 else 0)
        c = at + f * (s * length)
        V += [c + (u * math.cos(2 * math.pi * j / seg) * 1.08 + v * math.sin(2 * math.pi * j / seg)) * rad
              for j in range(seg)]
    for r in range(rows - 1):
        F += [(r * seg + j, r * seg + (j + 1) % seg, (r + 1) * seg + (j + 1) % seg, (r + 1) * seg + j)
              for j in range(seg)]
    V = np.array(V)
    c0, n0 = V[:seg].mean(0), len(V)
    V = np.r_[V, c0 + (V[:seg] - c0) * 0.86 + f * 0.006]
    F += [(n0 + j, n0 + (j + 1) % seg, (j + 1) % seg, j) for j in range(seg)]
    me = bpy.data.meshes.new("sleeve")
    me.from_pydata([tuple(p) for p in V], [], F)
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    ob = bpy.data.objects.new("sleeve", me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def rebake(ob, cj, sgn, name):
    """Local metres -> cockpit studs in Blender axes (glTF turns Blender x, y, z into Roblox x, z, -y); the left
    hand is a mirror, so its faces are turned back out."""
    me = ob.data
    G = place(np.array([v.co[:] for v in me.vertices]), cj, sgn)
    for v, p in zip(me.vertices, G):
        v.co = (p[0], -p[2], p[1])
    if sgn < 0:
        me.flip_normals()
    ob.name = me.name = name
    return G


def build_class(C, info):
    cj = json.load(open(os.path.join(CK, C + ".json")))
    if "rim" not in cj:
        sys.exit(f"{C}: no rim in {C}.json: run cockpit_gauges.py {C} first")
    spm = cj["studs_per_m"]
    rt = cj["rim"]["tube"] / spm
    f, k, h, phi, al, miss = solve_pose(cj)
    print(f"{C}: rim tube {rt * 1000:.1f} mm, palm at {phi:.0f} deg round the rim, tilt {al:.0f} deg, "
          f"forearm {miss:.0f} deg off the elbow")
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    parts, out = {}, {"studs_per_m": spm, "pose": {"palm_deg": round(phi, 1), "tilt_deg": round(al, 1)}}
    for side, sgn in (("R", 1), ("L", -1)):
        glove, pad, strap, at, fd = build_hand(rt, f, k, h, side)
        for ob, part in ((glove, "Glove"), (pad, "Pad"), (strap, "Strap"), (sleeve_mesh(at, fd), "Sleeve")):
            nm = f"Sleeve_{side}" if part == "Sleeve" else f"{side}_{part}"
            rebake(ob, cj, sgn, nm)
            parts[nm] = len(ob.data.polygons)
        w = place(at[None], cj, sgn)[0]
        out[f"wrist_{side}"] = {"at": w.round(4).tolist(),
                                "dir": unit(place((at + fd * 0.1)[None], cj, sgn)[0] - w).round(4).tolist()}
        out[f"elbow_{side}"] = (ELBOW * spm * [sgn, 1, 1]).round(4).tolist()
    for kn in cj.get("knobs", [])[:1]:                     # the right hand's pose on the gear knob
        c = np.array(kn["centre"])
        rb = kn["r"] / spm
        e = (ELBOW * spm - c) / spm
        glove, pad, strap, at, fd = build_knob(rb, e, "K")
        for ob, part in ((glove, "Glove"), (pad, "Pad"), (strap, "Strap")):
            me = ob.data
            G = c[None] + np.array([v.co[:] for v in me.vertices]) * spm
            for v, p in zip(me.vertices, G):
                v.co = (p[0], -p[2], p[1])
            ob.name = me.name = f"RK_{part}"
            parts[ob.name] = len(me.polygons)
        out["wrist_RK"] = {"at": (c + at * spm).round(4).tolist(), "dir": unit(fd).round(4).tolist()}
        out["knob"] = {"centre": c.round(4).tolist(), "r": kn["r"]}
        B = np.array([v.co[:] for v in bpy.data.objects["RK_Glove"].data.vertices])
        dist = np.linalg.norm(np.c_[B[:, 0], B[:, 2], -B[:, 1]] - c, axis=1)
        print(f"  knob: closest to the ball's centre {dist.min() / kn['r']:.2f} x its radius")
        assert dist.min() > kn["r"] * 0.85, f"{C}: the knob glove cuts into the ball"
    out["tris"] = parts
    # self-check: each fist closes round the rim's tube without cutting into it
    piv, ax, up, right, rim = frames(cj)
    for side, sgn in (("R", 1), ("L", -1)):
        B = np.array([v.co[:] for v in bpy.data.objects[f"{side}_Glove"].data.vertices])
        d = np.c_[B[:, 0], B[:, 2], -B[:, 1]] - (piv + ax * rim["h"])
        a = d @ ax
        inpl = d - np.outer(a, ax)
        rho = np.linalg.norm(inpl, axis=1)
        tube = np.hypot(rho - rim["r"], a)                    # distance from the rim's middle line
        print(f"  {side}: closest to the rim's middle {tube.min() / rim['tube']:.2f} x its radius")
        assert tube.min() > rim["tube"] * 0.8, f"{C} {side}: the glove cuts into the rim ({tube.min():.4f})"
        ga = math.radians(rim["angle"])
        tang = up * math.cos(ga) - right * sgn * math.sin(ga)
        mid_ = rim["r"] * (right * sgn * math.cos(ga) + up * math.sin(ga))
        near = (tube < rim["tube"] + 0.03 * spm) & (np.abs((inpl - mid_) @ tang) < 0.03 * spm)
        ang = np.degrees(np.arctan2(a[near], rho[near] - rim["r"]))
        cover = len(set(((ang + 180) // 30).astype(int)))
        assert cover >= 10, f"{C} {side}: the fist covers only {cover * 30} deg round the rim"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, f"Hands_{C}.glb"), export_format="GLB",
                              use_selection=True, export_apply=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, f"Hands_{C}.blend"))
    info[C] = out
    print(f"  Hands_{C}.glb: {sum(parts.values())} triangles in {len(parts)} parts")


os.makedirs(OUT, exist_ok=True)
INFO_P = os.path.join(OUT, "hands.json")
info = json.load(open(INFO_P)) if os.path.exists(INFO_P) else {}
info = {k: v for k, v in info.items() if k in CLASSES}
info["_doc"] = ("Cockpit gloves (hands_build.py), per class, in the cockpit's own space (studs, eye at the origin, "
                "Roblox axes). Glove, Pad and Strap parts turn with the Wheel about its pivot. Sleeve_<side> hinges "
                "at wrist_<side>.at: turn it from wrist.dir (as the wheel has turned it) toward elbow_<side>. "
                "Glove and Strap coloured by class, Pad the accent on Super, Sleeve the avatar's shirt.")
for C in (args or CLASSES):
    build_class(C, info)
with open(INFO_P + ".tmp", "w") as fh:
    json.dump(info, fh, indent=1)
os.replace(INFO_P + ".tmp", INFO_P)
