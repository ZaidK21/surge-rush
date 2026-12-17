"""
One-off city landmarks, modelled by script (original work, no download): airport terminal, control
tower, pier and a palm. Same output contract as convert_city.py: one .blend per model in
blender/exports/city, in studs, front (the street / kerb side) towards +Y, ground centre on the
origin, parts named by role (Wall, Trim, Dark, Glass, Accent, Plant, Roof) so Shared/CityParts
colours them; glass gets WindowLit / WindowDark backings.

    python build_landmarks.py [Name ...]       (default: all)
"""
import math
import os
import sys

import bpy
import bmesh
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import convert_city  # noqa: E402  (window_backings, MAX_TRIS, OUT)

ROLES = {}


def bm_for(role):
    if role not in ROLES:
        ROLES[role] = bmesh.new()
    return ROLES[role]


def box(role, lo, hi):
    """Axis-aligned box from corner lo to corner hi."""
    bm = bm_for(role)
    size = Vector(hi) - Vector(lo)
    centre = (Vector(hi) + Vector(lo)) / 2
    m = Matrix.Translation(centre) @ Matrix.Diagonal((size.x, size.y, size.z, 1))
    bmesh.ops.create_cube(bm, size=1.0, matrix=m)


def cyl(role, centre, r1, r2, height, segs=16, tilt=None):
    """Cylinder / cone standing on `centre`, optionally tilted by matrix `tilt` about its base."""
    bm = bm_for(role)
    m = Matrix.Translation(Vector(centre)) @ (tilt or Matrix()) @ Matrix.Translation((0, 0, height / 2))
    bmesh.ops.create_cone(bm, cap_ends=True, segments=segs, radius1=r1, radius2=r2, depth=height, matrix=m)


def quad_strip(role, pts_left, pts_right):
    """A ribbon through matching left/right points, faces both ways (leaves are seen from below too)."""
    bm = bm_for(role)
    for flip in (False, True):  # a second copy of the verts: bmesh allows one face per vertex set
        L = [bm.verts.new(p) for p in pts_left]
        R = [bm.verts.new(p) for p in pts_right]
        for i in range(len(L) - 1):
            q = (L[i], R[i], R[i + 1], L[i + 1])
            bm.faces.new(q[::-1] if flip else q)


def finish(name):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    for role, bm in ROLES.items():
        bmesh.ops.recalc_face_normals(bm, faces=[f for f in bm.faces if not role == "Plant"])
        me = bpy.data.meshes.new(role)
        bm.to_mesh(me)
        bm.free()
        o = bpy.data.objects.new(role, me)
        sc.collection.objects.link(o)
    ROLES.clear()
    convert_city.add_pivot()
    if "Glass" in sc.objects:
        convert_city.window_backings(sc.objects["Glass"])
    tris = {}
    for o in sc.objects:
        tris[o.name] = sum(len(p.vertices) - 2 for p in o.data.polygons)
        assert tris[o.name] <= convert_city.MAX_TRIS, (name, o.name)
    pts = [v.co for o in sc.objects for v in o.data.vertices]
    lo = Vector([min(p[i] for p in pts) for i in range(3)])
    hi = Vector([max(p[i] for p in pts) for i in range(3)])
    os.makedirs(convert_city.OUT, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(convert_city.OUT, name + ".blend"), compress=True)
    s = hi - lo
    print(f"{name}: {s.x:.0f} x {s.y:.0f} x {s.z:.0f} studs (z {lo.z:.0f}..{hi.z:.0f}), " + ", ".join(f"{k} {v}" for k, v in sorted(tris.items())))


def terminal():
    """Long, low hall: glass front under a deep overhanging roof on slim columns."""
    W, D, H = 360, 90, 34
    y0, y1 = -D / 2, D / 2
    box("Wall", (-W / 2, y0, 0), (W / 2, y1 - 6, H))  # the hall, front wall set back for the glass
    box("Glass", (-W / 2 + 10, y1 - 6, 2), (W / 2 - 10, y1 - 5, H - 4))  # curtain wall
    for x in range(-int(W / 2) + 10, int(W / 2) - 9, 12):  # mullions
        box("Trim", (x - 0.5, y1 - 6, 2), (x + 0.5, y1 - 4.6, H - 4))
    box("Trim", (-W / 2 + 10, y1 - 6, 13.5), (W / 2 - 10, y1 - 4.6, 14.5))  # transom
    box("Dark", (-W / 2 + 10, y1 - 6, 0), (W / 2 - 10, y1 - 4.6, 2))  # sill
    for x in range(-150, 151, 50):  # entrance doors: dark frames in the glass
        box("Dark", (x - 6, y1 - 4.7, 0), (x + 6, y1 - 4.3, 10))
    box("Roof", (-W / 2 - 10, y0 - 6, H), (W / 2 + 10, y1 + 26, H + 2.5))  # roof plate, 26 over the kerb
    box("Trim", (-W / 2 - 10, y1 + 25, H - 1.5), (W / 2 + 10, y1 + 26.5, H + 3))  # fascia
    for x in range(-160, 161, 40):  # columns at the kerb
        box("Trim", (x - 1, y1 + 19, 0), (x + 1, y1 + 21, H))
    box("Dark", (-W / 2 + 40, y0 + 20, H + 2.5), (-W / 2 + 70, y0 + 40, H + 8))  # plant rooms
    box("Dark", (W / 2 - 70, y0 + 20, H + 2.5), (W / 2 - 40, y0 + 40, H + 8))
    box("Accent", (-60, y1 + 25.9, H - 1), (60, y1 + 26.6, H + 2.4))  # sign band (MapBuilder writes on it)
    finish("Terminal")


def control_tower():
    cyl("Wall", (0, 0, 0), 9, 6.5, 92, 20)  # shaft, tapering
    cyl("Dark", (0, 0, 92), 9, 13, 3, 16)  # flared floor under the cab
    cyl("Glass", (0, 0, 95), 13, 14.5, 12, 16)  # cab glass, leaning out
    cyl("Trim", (0, 0, 107), 15.5, 15.5, 1.6, 16)  # roof cap
    cyl("Dark", (0, 0, 108.6), 10, 6, 2.5, 16)
    cyl("Trim", (0, 0, 111), 0.5, 0.3, 16, 6)  # mast
    cyl("Accent", (0, 0, 126.6), 0.9, 0.9, 1.2, 8)  # beacon (red at night via Accent)
    box("Dark", (-6, 5, 0), (6, 12, 10))  # entrance block on the street side
    box("Trim", (-7, 11.5, 10), (7, 13, 11))
    finish("ControlTower")


def pier():
    """Deck at 6 studs over the water, 260 long towards -Y (the sea side), on piles; railings."""
    L, Wd, top = 260, 30, 6.0
    box("Accent", (-Wd / 2, -L, top - 1.2), (Wd / 2, 0, top))  # deck (wood)
    for y in range(-L + 10, 1, 25):
        for x in (-Wd / 2 + 2, Wd / 2 - 2):
            cyl("Dark", (x, y, -14), 1.1, 1.1, top - 1.2 + 14, 10)  # piles down into the seabed
        box("Dark", (-Wd / 2, y - 0.6, top - 2.6), (Wd / 2, y + 0.6, top - 1.2))  # cross beams
    for x in (-Wd / 2 + 0.4, Wd / 2 - 0.4):  # railings: posts and two rails
        for y in range(-L, 1, 10):
            box("Trim", (x - 0.3, y - 0.3, top), (x + 0.3, y + 0.3, top + 3.6))
        for z in (top + 1.8, top + 3.4):
            box("Trim", (x - 0.25, -L, z), (x + 0.25, 0, z + 0.35))
    box("Trim", (-Wd / 2, -L - 0.4, top + 3.4), (Wd / 2, -L + 0.2, top + 3.75))  # end rail
    for y in (-60, -140, -220):  # lamps
        for x in (-Wd / 2 + 1, Wd / 2 - 1):
            cyl("Dark", (x, y, top), 0.3, 0.25, 11, 8)
            box("Accent", (x - 0.7, y - 0.7, top + 11), (x + 0.7, y + 0.7, top + 12.2))
    finish("Pier")


def palm():
    """Curved trunk of tapering rings and nine drooping fronds."""
    segs, h, lean = 9, 30.0, 6.0
    pts = [Vector((lean * (i / segs) ** 2, 0, h * i / segs)) for i in range(segs + 1)]
    for i in range(segs):
        a, b = pts[i], pts[i + 1]
        d = b - a
        tilt = d.to_track_quat("Z", "Y").to_matrix().to_4x4()
        r = 1.25 - 0.55 * i / segs
        cyl("Accent", a, r, r * 0.9, d.length + 0.15, 8, tilt)
    top = pts[-1]
    cyl("Dark", top - Vector((0, 0, 1.2)), 1.2, 0.9, 1.6, 8)  # crown
    for k in range(9):
        ang = k * 2 * math.pi / 9 + 0.3
        out = Vector((math.cos(ang), math.sin(ang), 0))
        side = Vector((-out.y, out.x, 0))
        length = 13 + 2.5 * math.sin(k * 1.7)
        left, right = [], []
        for j in range(7):
            t = j / 6
            p = top + out * (length * t) + Vector((0, 0, 2.2 * math.sin(math.pi * t * 0.8) - 5.0 * t * t))
            w = 2.4 * math.sin(math.pi * min(1, t * 1.1 + 0.08))
            left.append(p + side * w / 2)
            right.append(p - side * w / 2)
        quad_strip("Plant", left, right)
    finish("Palm")


def ico(role, centre, r, squash=1.0):
    bm = bm_for(role)
    bmesh.ops.create_icosphere(bm, subdivisions=1, radius=r,
                               matrix=Matrix.Translation(Vector(centre)) @ Matrix.Diagonal((1, 1, squash, 1)))


def tree():
    """Street tree: straight trunk, a crown of four faceted clumps."""
    cyl("Accent", (0, 0, 0), 0.9, 0.65, 9, 8)
    for c, r in (((0, 0, 13), 6.2), ((2.6, 1.2, 10.5), 4.4), ((-2.4, -1.6, 10.8), 4.6), ((0.6, -2.2, 15.6), 3.8)):
        ico("Plant", c, r, 0.92)
    finish("Tree")


BUILDERS = {"Terminal": terminal, "ControlTower": control_tower, "Pier": pier, "Palm": palm, "Tree": tree}

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    for n in args or BUILDERS:
        BUILDERS[n]()
