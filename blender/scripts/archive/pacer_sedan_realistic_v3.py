"""
Pacer Sedan v2 (Surge Rush starter car) — procedural Blender build.

Run (Blender 4.2+/5.x, or the `bpy` Python module):
    python pacer_sedan.py <output_dir>              # bpy module
    blender -b -P pacer_sedan.py -- <output_dir>
    SR_RENDER=0 skips preview renders.

Conventions (match VehicleFactory.rigImported):
  * 1 Blender unit = 1 Roblox stud. Front = +Y, right = +X, up = +Z, wheels touch Z = 0.
  * Objects: Shell, Glass, Trim, Chrome, Plate, Interior, DashScreen, SteeringWheel,
    Light_Head_L/R, Light_Tail_L/R, Wheel_FL/FR/RL/RR (+ _Rim, _Barrel, _Disc),
    Marker_DriverSeat, Marker_PassengerSeat, Marker_RearSeat1/2.
  * Left-hand drive (driver on -X).

Design (reference: user's mid-size sedan photo, original design, no brand marks):
  slim swept headlights, black V-line into the lights, wide trapezoid lower grille with
  horizontal bars, vertical corner vents, shoulder crease + lower door swoosh, black B-pillar
  and mirrors, chrome window line, 10-spoke alloys. Stylized-real: wheels ~25% larger,
  surfaces simplified, flat colours (Roblox colours are applied by VehicleFactory).

Technique: body = loft of smooth (monotone cubic) profile curves, no subdivision; character
lines are hard edges; door shut lines are grooves built into the loft; lamps/grilles are strips shrink-wrapped
onto the body so they follow its surface exactly.
"""
import math
import os
import sys

import bpy  # must come first when running as the bpy module
import bmesh
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
OUT = os.path.abspath(argv[0] if argv else "exports")
os.makedirs(OUT, exist_ok=True)
RENDER = os.environ.get("SR_RENDER", "1") == "1"

# ----------------------------------------------------------------------------- dimensions
FY, RY = 7.33, -7.33          # front / rear (length 14.66 studs ≈ 4.9 m)
HALF_W = 2.8                  # body half width
WR, WW = 1.3, 1.0             # wheel radius / width (stylized +25%)
TRACK = 2.32                  # wheel centre x
AXLE_F, AXLE_R = 4.3, -4.2    # wheelbase 8.5
ARCH = 1.6

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


# ----------------------------------------------------------------------------- utilities
def lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def hexcol(h, a=1.0):
    h = h.lstrip("#")
    return (lin(int(h[0:2], 16) / 255), lin(int(h[2:4], 16) / 255), lin(int(h[4:6], 16) / 255), a)


def material(name, color, rough=0.5, metal=0.0, emit=None, coat=0.0, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = hexcol(color)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if coat and "Coat Weight" in b.inputs:
        b.inputs["Coat Weight"].default_value = coat
    if emit:
        b.inputs["Emission Color"].default_value = hexcol(emit)
        b.inputs["Emission Strength"].default_value = 5.0
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
    return m


M = {
    "paint": material("Paint", "#B8BEC6", rough=0.22, metal=0.55, coat=1.0),
    "glass": material("Glass", "#10161D", rough=0.02, alpha=0.93),
    "grillebar": material("GrilleBar", "#5A606A", rough=0.3, metal=0.8),
    "trim": material("Trim", "#141619", rough=0.72),
    "chrome": material("Chrome", "#D9DCE1", rough=0.12, metal=1.0),
    "interior": material("Interior", "#2A2D33", rough=0.85),
    "tire": material("Tire", "#1F2226", rough=0.92),
    "rim": material("Rim", "#C9CDD3", rough=0.25, metal=1.0),
    "barrel": material("Barrel", "#3B3F46", rough=0.5, metal=0.6),
    "disc": material("Disc", "#8A8F94", rough=0.35, metal=1.0),
    "head": material("Head", "#F2F3F7", emit="#FFF4DE"),
    "tail": material("Tail", "#C8302A", emit="#E0453A"),
    "plate": material("Plate", "#F2EFEA", rough=0.6),
    "screen": material("Screen", "#0E1013", rough=0.2),
}


def lerp(a, b, t):
    return a + (b - a) * t


def pchip(points):
    """Monotone cubic interpolation: smooth curves through key points with no overshoot."""
    xs = [p[0] for p in points]
    ys = [p[1] for p in points]
    n = len(xs)
    h = [xs[i + 1] - xs[i] for i in range(n - 1)]
    d = [(ys[i + 1] - ys[i]) / h[i] for i in range(n - 1)]
    m = [0.0] * n
    m[0], m[-1] = d[0], d[-1]
    for i in range(1, n - 1):
        if d[i - 1] * d[i] <= 0:
            m[i] = 0.0
        else:
            w1, w2 = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])

    def f(x):
        if x <= xs[0]:
            return ys[0]
        if x >= xs[-1]:
            return ys[-1]
        i = max(j for j in range(n - 1) if xs[j] <= x)
        t = (x - xs[i]) / h[i]
        t2, t3 = t * t, t * t * t
        return ((2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h[i] * m[i]
                + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h[i] * m[i + 1])
    return f


def activate(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def apply_mod(obj, mod):
    activate(obj)
    bpy.ops.object.modifier_apply(modifier=mod.name)


def new_obj(name, mesh):
    obj = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(obj)
    return obj


def set_mat(obj, key):
    obj.data.materials.clear()
    obj.data.materials.append(M[key])
    return obj


def smooth_by_angle(obj, degrees=40.0, keep_sharp=True):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    limit = math.radians(degrees)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > limit:
            e.smooth = False
        elif not keep_sharp:
            e.smooth = True
    bm.to_mesh(obj.data)
    bm.free()


def join(objs, name):
    objs = [o for o in objs if o]
    activate(objs[0])
    for o in objs[1:]:
        o.select_set(True)
    bpy.ops.object.join()
    objs[0].name = name
    objs[0].data.name = name
    return objs[0]


def separate_by_material(obj):
    activate(obj)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.separate(type="MATERIAL")
    bpy.ops.object.mode_set(mode="OBJECT")
    parts = {}
    for o in bpy.context.selected_objects:
        used = {p.material_index for p in o.data.polygons}
        if used:
            parts[o.material_slots[min(used)].material.name] = o
    return parts


def box(name, dims, loc, key, rot=(0, 0, 0), bevel=0.0, segments=2):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=rot)
    o = bpy.context.active_object
    o.name = name
    o.scale = dims
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0:
        mod = o.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = segments
        apply_mod(o, mod)
    set_mat(o, key)
    smooth_by_angle(o, 35)
    return o


def cylinder(name, r, depth, loc, key, verts=32, axis="X", cap="NGON"):
    rot = {"X": (0, math.pi / 2, 0), "Y": (math.pi / 2, 0, 0), "Z": (0, 0, 0)}[axis]
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc, rotation=rot, end_fill_type=cap)
    o = bpy.context.active_object
    o.name = name
    set_mat(o, key)
    smooth_by_angle(o, 35)
    return o


def lathe(name, profile, center, side, key, segments=40):
    """Revolve a closed (radius, axial offset) profile around the X axis. side=+1/-1 mirrors the offset."""
    bm = bmesh.new()
    rings = []
    for i in range(segments):
        a = 2 * math.pi * i / segments
        ca, sa = math.cos(a), math.sin(a)
        rings.append([bm.verts.new((center.x + side * dx, center.y + r * ca, center.z + r * sa)) for (r, dx) in profile])
    n = len(profile)
    for i in range(segments):
        a, b = rings[i], rings[(i + 1) % segments]
        for j in range(n):
            bm.faces.new((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    o = new_obj(name, mesh)
    set_mat(o, key)
    smooth_by_angle(o, 50)
    return o


def boolean(obj, cutter, op="DIFFERENCE"):
    mod = obj.modifiers.new("Bool", "BOOLEAN")
    mod.operation = op
    mod.solver = "EXACT"
    mod.object = cutter
    apply_mod(obj, mod)
    bpy.data.objects.remove(cutter, do_unlink=True)


def mirror_x(pts):
    return [(-x, y, z) for (x, y, z) in pts]


# ----------------------------------------------------------------------------- body profiles
Z_TOP = pchip([(-7.33, 2.62), (-7.14, 3.1), (-6.75, 3.34), (-5.9, 3.42), (-5.05, 3.43), (-4.1, 3.82),
               (-2.9, 4.22), (-1.6, 4.36), (-0.4, 4.4), (0.8, 4.34), (1.6, 4.17), (2.5, 3.74),
               (3.35, 3.22), (4.5, 3.07), (5.8, 2.93), (6.75, 2.76), (7.12, 2.55), (7.33, 2.2)])
Z_BOT = pchip([(-7.33, 1.18), (-7.0, 0.94), (-6.3, 0.68), (-5.5, 0.6), (5.6, 0.6), (6.4, 0.7), (7.05, 0.9), (7.33, 1.08)])
Z_BELT = pchip([(-7.33, 2.98), (-6.4, 3.28), (-5.0, 3.36), (-3.6, 3.32), (-1.0, 3.21), (1.5, 3.13),
                (3.3, 3.08), (5.0, 2.98), (6.6, 2.8), (7.33, 2.42)])
Z_SHOULDER = pchip([(-7.33, 2.55), (-5.5, 2.93), (-2.0, 2.87), (2.0, 2.79), (5.5, 2.69), (7.33, 2.3)])
Z_SWOOSH = pchip([(-7.33, 1.55), (-5.2, 1.86), (-3.0, 1.63), (0.0, 1.43), (2.6, 1.31), (5.0, 1.36), (7.33, 1.36)])
Z_SILL = pchip([(-7.33, 1.25), (-6.6, 1.0), (-5.8, 0.95), (5.8, 0.95), (6.8, 1.02), (7.33, 1.2)])
CABIN = pchip([(-5.05, 0.0), (-2.95, 1.0), (0.85, 1.0), (3.35, 0.0)])


def plan_width(y):
    """Plan view: straight sides, flat fascia with rounded corners (superellipse)."""
    w = HALF_W
    if y > 5.55:
        u = min(1.0, (y - 5.55) / (FY - 5.55))
        w = HALF_W * max(0.0, 1 - u ** 2.7) ** (1 / 2.7)
    elif y < -5.75:
        u = min(1.0, (-5.75 - y) / (-5.75 - RY))
        w = HALF_W * max(0.0, 1 - u ** 3.8) ** (1 / 3.8)
    return max(w, 0.55)


def ring_half(y):
    w = plan_width(y)
    zb, zt = Z_BOT(y), Z_TOP(y)
    zs = max(Z_SILL(y), zb + 0.14)
    zsw = max(Z_SWOOSH(y), zs + 0.16)
    zsh = max(Z_SHOULDER(y), zsw + 0.62)
    zbelt = max(Z_BELT(y), zsh + 0.1)
    zt = max(zt, zbelt + 0.06)
    t = CABIN(y)
    lower = [
        (0.0, zb), (w * 0.82, zb), (w * 0.955, zb + 0.12),
        (w * 0.985, zs),                                   # 3 sill (hard)
        (w * 0.99, lerp(zs, zsw, 0.6)),
        (w * 0.967, zsw),                                  # 5 swoosh (hard, concave)
        (w * 0.995, zsw + 0.2),
        (w, lerp(zsw, zsh, 0.55)),                         # widest
        (w * 0.996, zsh - 0.1),
        (w * 0.985, zsh),                                  # 9 shoulder (hard)
        (w * 0.94, lerp(zsh, zbelt, 0.6)),
        (w * 0.9, zbelt),                                  # 11 belt (hard)
    ]
    deck = [(w * 0.86, lerp(zbelt, zt, 0.45)), (w * 0.7, lerp(zbelt, zt, 0.82)),
            (w * 0.5, zt - 0.035), (w * 0.25, zt - 0.008), (0.0, zt)]
    gwb = min(w * 0.9 - 0.16, 2.42)
    gwr = min(1.92, w * 0.7)
    cabin = [(gwb, zbelt + 0.06), (lerp(gwb, gwr, 0.45) + 0.07, lerp(zbelt, zt - 0.3, 0.55)),
             (gwr, zt - 0.3), (gwr * 0.6, zt - 0.07), (0.0, zt)]
    return lower + [(lerp(d[0], c[0], t), lerp(d[1], c[1], t)) for d, c in zip(deck, cabin)]  # p0..p16


def ring_full(y):
    h = ring_half(y)
    pts = [h[0]] + h[1:16] + [h[16]] + [(-x, z) for (x, z) in reversed(h[1:16])]
    return [Vector((x, y, z)) for (x, z) in pts]


RING = 32
HARD = {3, 9, 11}


def stations():
    ys, y = set(), RY
    while y <= FY + 1e-6:
        ys.add(round(y, 4))
        y += 0.07 if (y > 6.95 or y < -7.0) else 0.16 if (y > 5.4 or y < -5.6) else 0.3
    ys.update([FY, RY, 2.55, -0.4, -0.85, -3.15, -3.3, -4.35, 0.85, 1.0, 3.3, 3.35, -2.95, -5.0, -5.05])
    for sy in DOOR_SEAMS:
        ys.update([sy, sy - 0.035, sy + 0.035])
    return sorted(ys, reverse=True)


DOOR_SEAMS = {2.5: (0.9, 9.0), -0.62: (0.9, 9.0), -2.95: (2.3, 9.0)}  # y: (z from, z to), below the belt


def band_mat(ym, k):
    k = k if k <= 15 else 31 - k  # mirror left side onto right-side band index
    if k <= 2:
        return "trim"  # underbody + black rocker
    ws = 1.0 < ym < 3.3      # windshield
    bl = -5.0 < ym < -2.95   # backlight
    if k == 12 or (k == 13 and not ws and not bl):
        if -0.85 < ym < -0.4 or -3.3 < ym < -3.15:
            return "trim"    # B pillar, rear door post
        if -4.35 < ym < 2.55:
            return "glass"
        return "paint"
    if k == 13:
        return "paint"       # body-colour A and C pillars
    if k == 11 and -4.35 < ym < 2.55:
        return "trim"        # black window seal under the glass
    if k in (14, 15) and (ws or bl):
        return "glass"
    return "paint"


def build_body():
    ys = stations()
    bm = bmesh.new()
    rings = []
    for y in ys:
        pts = ring_full(y)
        seam = next((zr for sy, zr in DOOR_SEAMS.items() if abs(y - sy) < 1e-6), None)
        if seam:
            belt = Z_BELT(y)
            for j, v in enumerate(pts):
                side = j if j <= 16 else RING - j
                if 3 <= side <= 10 and seam[0] <= v.z <= min(seam[1], belt):
                    v.x *= 1 - 0.045 / max(abs(v.x), 0.5)   # 0.045-stud deep V-groove
        rings.append([bm.verts.new(v) for v in pts])
    slots = ["paint", "glass", "trim"]
    for i in range(len(rings) - 1):
        ym = (ys[i] + ys[i + 1]) / 2
        a, b = rings[i], rings[i + 1]
        for k in range(RING):
            f = bm.faces.new((a[k], a[(k + 1) % RING], b[(k + 1) % RING], b[k]))
            f.material_index = slots.index(band_mat(ym, k))
    for ring in (rings[0], rings[-1]):   # small end caps (hidden behind grille / plate)
        c = sum((v.co for v in ring), Vector()) / RING
        tip = bm.verts.new(c)
        for k in range(RING):
            f = bm.faces.new((ring[k], ring[(k + 1) % RING], tip))
            f.material_index = 0
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    hard_idx = HARD | {RING - j for j in HARD}
    for f in bm.faces:
        f.smooth = True
    for i in range(len(rings) - 1):
        for j in hard_idx:
            e = bm.edges.get((rings[i][j], rings[i + 1][j]))
            if e:
                e.smooth = False
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > math.radians(48):
            e.smooth = False
    mesh = bpy.data.meshes.new("Body")
    bm.to_mesh(mesh)
    bm.free()
    obj = new_obj("Body", mesh)
    for s in slots:
        obj.data.materials.append(M[s])
    return obj, ys


body, YS = build_body()


def sculpt_ends(obj):
    """Roll the hood edge back and sweep the corners so the nose isn't a flat wall."""
    def smoothstep(t):
        t = max(0.0, min(1.0, t))
        return t * t * (3 - 2 * t)
    for v in obj.data.vertices:
        x, y, z = v.co
        if y > 5.4:
            g = smoothstep((y - 5.4) / (FY - 5.4))
            dz = max(-1.0, min(1.0, (z - 1.5) / 1.1))
            pull = (0.3 if dz > 0 else 0.16) * dz * dz + 0.34 * (x / HALF_W) ** 2
            v.co.y -= pull * g
        elif y < -5.6:
            g = smoothstep((-5.6 - y) / (-5.6 - RY))
            dz = max(-1.0, min(1.0, (z - 2.2) / 1.1))
            pull = (0.22 if dz > 0 else 0.14) * dz * dz + 0.26 * (x / HALF_W) ** 2
            v.co.y += pull * g


sculpt_ends(body)

# ----------------------------------------------------------------------------- arches + seams
arch_cutters = [cylinder("ArchCut", ARCH, 8, (0, y, WR), "trim", verts=56) for y in (AXLE_F, AXLE_R)]
boolean(body, join(arch_cutters, "ArchCutter"))

smooth_by_angle(body, 48)


# ----------------------------------------------------------------------------- surface strips
def catmull(pts, n):
    P = [Vector(p) for p in pts]
    if len(P) == 2:
        return [P[0].lerp(P[1], i / (n - 1)) for i in range(n)]
    ext = [P[0] * 2 - P[1]] + P + [P[-1] * 2 - P[-2]]
    segs, out = len(P) - 1, []
    for i in range(n):
        u = i / (n - 1) * segs
        s = min(int(u), segs - 1)
        t = u - s
        p0, p1, p2, p3 = ext[s], ext[s + 1], ext[s + 2], ext[s + 3]
        out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                          + (-p0 + 3 * p1 - 3 * p2 + p3) * t * t * t))
    return out


def strip(name, top, bot, key, offset=0.02, thick=0.05, samples=14, rows=2, project=None):
    """Ribbon between two guide curves, shrink-wrapped onto the body and given thickness."""
    T, B = catmull(top, samples), catmull(bot, samples)
    bm = bmesh.new()
    grid = [[bm.verts.new(T[i].lerp(B[i], r / rows)) for i in range(samples)] for r in range(rows + 1)]
    for r in range(rows):
        for i in range(samples - 1):
            bm.faces.new((grid[r][i], grid[r][i + 1], grid[r + 1][i + 1], grid[r + 1][i]))
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    o = new_obj(name, mesh)
    set_mat(o, key)
    sw = o.modifiers.new("Wrap", "SHRINKWRAP")
    sw.target = body
    if project is None:  # auto: front/rear faces project straight along Y (keeps bars straight)
        project = abs(sum(p[1] for p in top) / len(top)) > 7.0
    if project:
        sw.wrap_method = "PROJECT"
        sw.use_project_y = True
        sw.use_negative_direction = True
        sw.use_positive_direction = True
    else:
        sw.wrap_method = "NEAREST_SURFACEPOINT"
    sw.wrap_mode = "OUTSIDE_SURFACE"
    sw.offset = offset
    apply_mod(o, sw)
    so = o.modifiers.new("Thick", "SOLIDIFY")
    so.thickness = thick
    so.offset = 0
    apply_mod(o, so)
    smooth_by_angle(o, 50)
    return o


def pair(name, top, bot, key, **kw):
    return [strip(f"{name}_R", top, bot, key, **kw), strip(f"{name}_L", mirror_x(top), mirror_x(bot), key, **kw)]


trim_parts, chrome_parts, bar_parts = [], [], []

# --- front
HEAD_HOUSING_T = [(0.88, 7.7, 2.47), (1.6, 7.55, 2.57), (2.25, 7.25, 2.67), (2.62, 6.8, 2.77), (2.74, 6.28, 2.83)]
HEAD_HOUSING_B = [(0.88, 7.7, 2.27), (1.6, 7.6, 2.19), (2.22, 7.3, 2.23), (2.58, 6.9, 2.42), (2.73, 6.32, 2.66)]
HEAD_LENS_T = [(1.0, 7.7, 2.44), (1.6, 7.55, 2.53), (2.22, 7.25, 2.63), (2.58, 6.82, 2.73), (2.7, 6.38, 2.79)]
HEAD_LENS_B = [(1.0, 7.7, 2.34), (1.6, 7.6, 2.27), (2.2, 7.3, 2.3), (2.54, 6.92, 2.47), (2.68, 6.45, 2.7)]
trim_parts += pair("HeadHousing", HEAD_HOUSING_T, HEAD_HOUSING_B, "trim", offset=0.015, thick=0.06, project=False)
DRL_T = [(1.05, 7.7, 2.43), (1.6, 7.55, 2.52), (2.2, 7.25, 2.62), (2.56, 6.85, 2.72), (2.68, 6.42, 2.78)]
DRL_B = [(x, y, z - 0.085) for (x, y, z) in DRL_T]
RET_T, RET_B = [(1.05, 7.7, 2.43), (1.12, 7.7, 2.43)], [(1.05, 7.7, 2.29), (1.12, 7.7, 2.29)]
LAMP_T = [(1.55, 7.6, 2.4), (2.05, 7.35, 2.47)]
LAMP_B = [(1.55, 7.6, 2.3), (2.05, 7.38, 2.36)]


def headlight(name, mx):
    f = mirror_x if mx else (lambda pts: pts)
    o = strip("DRL", f(DRL_T), f(DRL_B), "head", offset=0.07, thick=0.03, samples=18, rows=1, project=False)
    o.name = name
    return o


head_r = headlight("Light_Head_R", False)
head_l = headlight("Light_Head_L", True)
# black V-line: badge into the headlights
trim_parts.append(strip("VLine", [(-0.95, 7.7, 2.45), (-0.45, 7.75, 2.38), (0, 7.75, 2.33), (0.45, 7.75, 2.38), (0.95, 7.7, 2.45)],
                        [(-0.95, 7.7, 2.3), (-0.45, 7.75, 2.18), (0, 7.75, 2.1), (0.45, 7.75, 2.18), (0.95, 7.7, 2.3)],
                        "trim", offset=0.015, thick=0.05, samples=20))
# badge (original: a simple chrome ellipse)
badge = cylinder("Badge", 0.14, 0.05, (0, 0, 0), "chrome", verts=24, axis="Y")
badge.scale = (1.25, 1, 1)
bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
badge.location = (0, max(y for y in YS) + 0.04, 2.24)
chrome_parts.append(badge)
# lower grille: wide trapezoid + 4 horizontal bars
GRILLE_T = [(-1.95, 7.6, 1.98), (-1.0, 7.7, 2.0), (0, 7.75, 2.0), (1.0, 7.7, 2.0), (1.95, 7.6, 1.98)]
GRILLE_B = [(-2.25, 7.5, 1.0), (-1.0, 7.6, 0.95), (0, 7.65, 0.94), (1.0, 7.6, 0.95), (2.25, 7.5, 1.0)]
trim_parts.append(strip("Grille", GRILLE_T, GRILLE_B, "trim", offset=0.015, thick=0.06, samples=20, rows=5))
for z in (1.2, 1.44, 1.68, 1.9):
    half = lerp(2.15, 1.85, (z - 0.95) / 1.05) - 0.12
    pts = [(-half, 7.7, z), (-half / 2, 7.75, z + 0.01), (0, 7.75, z + 0.01), (half / 2, 7.75, z + 0.01), (half, 7.7, z)]
    bar_parts.append(strip("GrilleBar", pts, [(x, yy, zz - 0.05) for (x, yy, zz) in pts], "grillebar", offset=0.07, thick=0.03, samples=14, rows=1))
# vertical corner vents + front lip
trim_parts += pair("CornerVent", [(2.38, 7.4, 1.92), (2.52, 7.25, 1.9)], [(2.5, 7.35, 1.08), (2.64, 7.2, 1.12)], "trim", offset=0.015, thick=0.05)
trim_parts.append(strip("FrontLip", [(-2.35, 7.55, 0.93), (0, 7.65, 0.88), (2.35, 7.55, 0.93)],
                        [(-2.2, 7.45, 0.72), (0, 7.55, 0.68), (2.2, 7.45, 0.72)], "trim", offset=0.015, thick=0.06, samples=20))

# --- rear
TAIL_HOUSING_T = [(0.72, -7.7, 3.08), (1.6, -7.6, 3.11), (2.36, -7.28, 3.07), (2.72, -6.75, 3.0)]
TAIL_HOUSING_B = [(0.72, -7.7, 2.83), (1.6, -7.62, 2.77), (2.36, -7.33, 2.69), (2.74, -6.8, 2.73)]
TAIL_LENS_T = [(0.82, -7.7, 3.05), (1.6, -7.6, 3.08), (2.33, -7.28, 3.04), (2.68, -6.8, 2.98)]
TAIL_LENS_B = [(0.82, -7.7, 2.87), (1.6, -7.62, 2.81), (2.33, -7.33, 2.73), (2.7, -6.85, 2.76)]
trim_parts += pair("TailHousing", TAIL_HOUSING_T, TAIL_HOUSING_B, "trim", offset=0.015, thick=0.06, project=False)
tail_r = strip("Light_Tail_R", TAIL_LENS_T, TAIL_LENS_B, "tail", offset=0.06, thick=0.05, project=False)
tail_l = strip("Light_Tail_L", mirror_x(TAIL_LENS_T), mirror_x(TAIL_LENS_B), "tail", offset=0.06, thick=0.05, project=False)
chrome_parts.append(strip("TrunkGarnish", [(-0.72, -7.7, 3.0), (0, -7.75, 3.01), (0.72, -7.7, 3.0)],
                          [(-0.72, -7.7, 2.92), (0, -7.75, 2.93), (0.72, -7.7, 2.92)], "chrome", offset=0.03, thick=0.03, rows=1))
trim_parts.append(strip("PlateRecess", [(-0.88, -7.7, 2.56), (0.88, -7.7, 2.56)], [(-0.88, -7.7, 2.0), (0.88, -7.7, 2.0)], "trim", offset=0.012, thick=0.04))
plate = strip("Plate", [(-0.74, -7.7, 2.5), (0.74, -7.7, 2.5)], [(-0.74, -7.7, 2.06), (0.74, -7.7, 2.06)], "plate", offset=0.05, thick=0.03)
trim_parts.append(strip("Diffuser", [(-2.35, -7.6, 1.28), (0, -7.7, 1.22), (2.35, -7.6, 1.28)],
                        [(-2.2, -7.5, 0.78), (0, -7.6, 0.74), (2.2, -7.5, 0.78)], "trim", offset=0.015, thick=0.06, samples=20))
for s in (-1, 1):
    chrome_parts.append(cylinder("Exhaust", 0.17, 0.45, (s * 1.45, -7.22, 0.98), "chrome", verts=20, axis="Y"))

# --- sides: chrome window line, handles, mirrors, shark fin
for s in (-1, 1):
    ys_w = [y for y in (2.45, 1.5, 0.5, -0.5, -1.5, -2.5, -3.5, -4.25)]
    belt_t = [(s * (ring_half(y)[11][0] + 0.05), y, Z_BELT(y) + 0.04) for y in ys_w]
    belt_b = [(x, y, z - 0.09) for (x, y, z) in belt_t]
    chrome_parts.append(strip("BeltChrome", belt_t, belt_b, "chrome", offset=0.02, thick=0.03, samples=28, rows=1))
    for y in (0.95, -1.95):
        z = Z_SHOULDER(y) - 0.14
        chrome_parts.append(strip("Handle", [(s * 3.1, y + 0.28, z + 0.05), (s * 3.1, y - 0.28, z + 0.05)],
                                  [(s * 3.1, y + 0.28, z - 0.05), (s * 3.1, y - 0.28, z - 0.05)], "chrome", offset=0.035, thick=0.05, samples=6, rows=1))
    bpy.ops.mesh.primitive_uv_sphere_add(segments=20, ring_count=10, radius=1, location=(s * 3.06, 2.2, 3.3))
    housing = bpy.context.active_object
    housing.name = "Mirror"
    housing.scale = (0.32, 0.19, 0.18)
    housing.rotation_euler = (0, 0, s * math.radians(-10))
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    set_mat(housing, "trim")
    smooth_by_angle(housing, 80)
    stalk = box("MirrorStalk", (0.36, 0.16, 0.1), (s * 2.8, 2.28, 3.2), "trim", bevel=0.04)
    trim_parts += [housing, stalk]
fin = box("SharkFin", (0.22, 0.75, 0.2), (0, -2.85, Z_TOP(-2.85) + 0.07), "trim", bevel=0.09, segments=3)
trim_parts.append(fin)

# ----------------------------------------------------------------------------- split body
parts = separate_by_material(body)
shell, glass, trim_body = parts["Paint"], parts["Glass"], parts["Trim"]

# wheel wells (upper half-tubes, facing inward)
wells = []
for y in (AXLE_F, AXLE_R):
    for s in (-1, 1):
        tube = cylinder("Well", ARCH - 0.03, 0.95, (s * 2.35, y, WR), "trim", verts=48, cap="NOTHING")
        bm = bmesh.new()
        bm.from_mesh(tube.data)
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if (tube.matrix_world @ v.co).z < 0.72], context="VERTS")
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
        bm.to_mesh(tube.data)
        bm.free()
        wells.append(tube)

trim = join([trim_body] + trim_parts + wells, "Trim")
chrome = join(chrome_parts, "Chrome")
grille_bars = join(bar_parts, "GrilleBars")
glass.name = "Glass"
shell.name = "Shell"
for v in glass.data.vertices:  # recess the glass so windows read as separate parts
    v.co -= v.normal * 0.035


# ----------------------------------------------------------------------------- interior
def cabin_liner():
    """Inward-facing low-poly cabin skin: what the driver sees (Roblox meshes are single-sided)."""
    bm = bmesh.new()
    ys = [y for y in YS if -4.7 <= y <= 1.05]
    rings = []
    for y in ys:
        rings.append([bm.verts.new(Vector((v.x * 0.9, v.y, 2.2 + (v.z - 2.2) * 0.9))) for v in ring_full(y)])
    for (ya, a), (yb, b) in zip(zip(ys, rings), zip(ys[1:], rings[1:])):
        ym = (ya + yb) / 2
        for k in range(3, RING - 3):
            if band_mat(ym, k) == "glass":
                continue
            bm.faces.new((a[k], b[k], b[k + 1], a[k + 1]))
    mesh = bpy.data.meshes.new("Liner")
    bm.to_mesh(mesh)
    bm.free()
    o = new_obj("Liner", mesh)
    set_mat(o, "interior")
    smooth_by_angle(o, 40)
    return o


interior_parts = [cabin_liner()]
interior_parts.append(box("Dash", (5.1, 1.25, 0.62), (0, 2.6, 2.86), "interior", bevel=0.22, segments=3))
interior_parts.append(box("Binnacle", (1.4, 0.6, 0.3), (-1.2, 2.08, 3.2), "interior", bevel=0.13, segments=2))
interior_parts.append(box("CenterStack", (0.95, 0.5, 1.0), (0, 2.05, 2.4), "interior", bevel=0.1))
interior_parts.append(box("Console", (0.75, 2.4, 0.55), (0, 0.5, 1.15), "interior", bevel=0.1))
for x in (-1.2, 1.2):
    interior_parts.append(box("Cushion", (1.45, 1.45, 0.4), (x, -0.25, 0.82), "interior", bevel=0.13, segments=2))
    interior_parts.append(box("SeatBack", (1.45, 0.32, 1.75), (x, -1.0, 1.95), "interior", rot=(math.radians(-10), 0, 0), bevel=0.12, segments=2))
    interior_parts.append(box("Headrest", (0.9, 0.25, 0.5), (x, -1.2, 3.05), "interior", rot=(math.radians(-10), 0, 0), bevel=0.1, segments=2))
interior_parts.append(box("RearCushion", (4.2, 1.3, 0.4), (0, -2.6, 0.95), "interior", bevel=0.13, segments=2))
interior_parts.append(box("RearBack", (4.2, 0.32, 1.55), (0, -3.3, 1.9), "interior", rot=(math.radians(-14), 0, 0), bevel=0.12, segments=2))
interior = join(interior_parts, "Interior")

dash_screen = box("DashScreen", (1.15, 0.06, 0.62), (0.05, 2.08, 3.42), "screen", bevel=0.025)

# steering wheel — plane faces the driver, tilted 25° (VehicleFactory assumes this)
SW = Vector((-1.2, 1.55, 2.95))
TILT = math.radians(65)
bpy.ops.mesh.primitive_torus_add(major_radius=0.68, minor_radius=0.095, major_segments=36, minor_segments=10, location=SW, rotation=(TILT, 0, 0))
sw_parts = [bpy.context.active_object]
pad = cylinder("Pad", 0.27, 0.18, (0, 0, 0), "trim", verts=24, axis="Z")
pad.matrix_world = Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X")
sw_parts.append(pad)
for ang in (0, 180, 270):
    spoke = box("Spoke", (0.48, 0.07, 0.16), (0, 0, 0), "trim")
    spoke.matrix_world = Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X") @ Matrix.Rotation(math.radians(ang), 4, "Z") @ Matrix.Translation((0.4, 0, 0))
    sw_parts.append(spoke)
for o in sw_parts:
    set_mat(o, "trim")
steering = join(sw_parts, "SteeringWheel")
smooth_by_angle(steering, 45)

for name, loc in {"Marker_DriverSeat": (-1.2, -0.25, 1.0), "Marker_PassengerSeat": (1.2, -0.25, 1.0),
                  "Marker_RearSeat1": (-1.0, -2.6, 1.15), "Marker_RearSeat2": (1.0, -2.6, 1.15)}.items():
    box(name, (0.2, 0.2, 0.2), loc, "interior")

# ----------------------------------------------------------------------------- wheels
for wid, (x, y) in {"FL": (-TRACK, AXLE_F), "FR": (TRACK, AXLE_F), "RL": (-TRACK, AXLE_R), "RR": (TRACK, AXLE_R)}.items():
    s = 1 if x > 0 else -1
    c = Vector((x, y, WR))
    face = x + s * (WW / 2 - 0.08)            # outer face of the rim

    # tyre: rounded sidewalls, open centre (rim sits inside)
    lathe(f"Wheel_{wid}", [(0.93, -0.47), (1.1, -0.5), (1.22, -0.47), (1.29, -0.38), (WR, -0.2), (WR, 0.2),
                            (1.29, 0.38), (1.22, 0.47), (1.1, 0.5), (0.93, 0.47)], c, s, "tire", segments=32)
    rim = [lathe("Lip", [(0.85, 0.3), (0.95, 0.32), (0.97, 0.42), (0.92, 0.46), (0.85, 0.44)], c, s, "rim", segments=32)]
    rim.append(cylinder("Hub", 0.26, 0.16, (face - s * 0.02, y, WR), "rim", verts=20))
    for k in range(5):                         # 5 split (double) spokes = 10 spokes
        for off in (-7.5, 7.5):
            a = math.radians(72 * k + off)
            spoke = box("Spoke", (0.09, 0.12, 0.66), (0, 0, 0), "rim", bevel=0.025, segments=1)
            spoke.matrix_world = (Matrix.Translation((face - s * 0.06, y, WR)) @ Matrix.Rotation(a, 4, "X")
                                  @ Matrix.Translation((0, 0, 0.55)) @ Matrix.Rotation(s * math.radians(-10), 4, "Y"))
            rim.append(spoke)
    join(rim, f"Wheel_{wid}_Rim")
    cylinder(f"Wheel_{wid}_Disc", 0.72, 0.1, (face - s * 0.32, y, WR), "disc", verts=32)
    cylinder(f"Wheel_{wid}_Barrel", 0.92, 0.06, (x - s * 0.3, y, WR), "barrel", verts=32)

# ----------------------------------------------------------------------------- finalize + export
export_objs = [o for o in scene.objects if o.type == "MESH"]
for o in export_objs:
    activate(o)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    bpy.ops.object.origin_set(type="ORIGIN_GEOMETRY", center="BOUNDS")

total = 0
print("\nObject                     tris")
for o in sorted(export_objs, key=lambda o: o.name):
    o.data.calc_loop_triangles()
    n = len(o.data.loop_triangles)
    total += n
    print(f"  {o.name:<24}{n:>7}")
print(f"  {'TOTAL':<24}{total:>7}")
lo = [min((o.matrix_world @ Vector(c))[i] for o in export_objs for c in o.bound_box) for i in range(3)]
hi = [max((o.matrix_world @ Vector(c))[i] for o in export_objs for c in o.bound_box) for i in range(3)]
print(f"  size (studs): L {hi[1] - lo[1]:.2f}  W {hi[0] - lo[0]:.2f}  H {hi[2] - lo[2]:.2f}\n")

bpy.ops.object.select_all(action="DESELECT")
for o in export_objs:
    o.select_set(True)
bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, "PacerSedan.fbx"), use_selection=True, object_types={"MESH"},
                         axis_forward="-Z", axis_up="Y", apply_unit_scale=True, apply_scale_options="FBX_SCALE_NONE",
                         mesh_smooth_type="OFF", add_leaf_bones=False, bake_anim=False)
try:
    bpy.ops.wm.obj_export(filepath=os.path.join(OUT, "PacerSedan.obj"), export_selected_objects=True,
                          forward_axis="NEGATIVE_Z", up_axis="Y", export_materials=False)
except Exception as exc:
    print("OBJ export skipped:", exc)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "PacerSedan.blend"))

# ----------------------------------------------------------------------------- preview renders
if RENDER:
    bpy.ops.mesh.primitive_plane_add(size=300, location=(0, 0, 0))
    ground = bpy.context.active_object
    ground.data.materials.append(material("Ground", "#6A6E75", rough=0.75))

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    try:
        sky = world.node_tree.nodes.new("ShaderNodeTexSky")
        if hasattr(sky, "sun_disc"):
            sky.sun_disc = False  # the sky's own sun is ~100x too bright; the sun lamp lights the car
        world.node_tree.links.new(sky.outputs["Color"], bg.inputs["Color"])
        bg.inputs["Strength"].default_value = 0.06
    except Exception:
        bg.inputs["Color"].default_value = hexcol("#D0E4F3")

    sun = new_obj("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.data.energy = 4.0
    sun.data.angle = math.radians(4)
    sun.rotation_euler = (math.radians(52), 0, math.radians(30))

    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 64
    scene.cycles.use_denoising = True
    scene.render.resolution_x, scene.render.resolution_y = 1280, 720
    views = [v.identifier for v in scene.view_settings.bl_rna.properties["view_transform"].enum_items]
    scene.view_settings.view_transform = "AgX" if "AgX" in views else "Filmic"

    cam = new_obj("Cam", bpy.data.cameras.new("Cam"))
    scene.camera = cam
    paint_bsdf = M["paint"].node_tree.nodes["Principled BSDF"]

    def shoot(name, loc, target, lens=45, hide=(), paint=None):
        if paint:
            paint_bsdf.inputs["Base Color"].default_value = hexcol(paint)
        cam.location = loc
        cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        cam.data.lens = lens
        for o in hide:
            o.hide_render = True
        scene.render.filepath = os.path.join(OUT, f"PacerSedan_{name}.png")
        bpy.ops.render.render(write_still=True)
        for o in hide:
            o.hide_render = False
        print("rendered", name)

    shoot("front34", (9.5, 14.0, 2.9), (0, 0.6, 1.75), lens=42, paint="#B8BEC6")
    shoot("rear34", (-9.5, -14.0, 3.2), (0, -0.6, 1.8), lens=42)
    shoot("side", (21, 0, 2.3), (0, 0, 2.0), lens=50)
    shoot("front", (0, 23, 2.5), (0, 0, 2.0), lens=60)
    shoot("front34_blue", (9.5, 14.0, 2.9), (0, 0.6, 1.75), lens=42, paint="#2E4F7A")
    shoot("rear34_blue", (-9.5, -14.0, 3.2), (0, -0.6, 1.8), lens=42)
    # Roblox draws only front faces: hide back faces for the cockpit check so it matches the game
    for mat in bpy.data.materials:
        if not mat.use_nodes or "Principled BSDF" not in mat.node_tree.nodes:
            continue
        nt = mat.node_tree
        out = nt.nodes["Material Output"]
        geo = nt.nodes.new("ShaderNodeNewGeometry")
        transp = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(geo.outputs["Backfacing"], mix.inputs["Fac"])
        nt.links.new(nt.nodes["Principled BSDF"].outputs["BSDF"], mix.inputs[1])
        nt.links.new(transp.outputs["BSDF"], mix.inputs[2])
        nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    ground.hide_render = False
    shoot("cockpit", (-1.2, -0.45, 3.75), (-1.0, 12, 3.0), lens=22, paint="#B8BEC6")
