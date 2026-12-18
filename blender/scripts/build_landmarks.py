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


def pine():
    """Conifer for the woods and hills: a tall trunk under four stacked faceted cones."""
    cyl("Accent", (0, 0, 0), 0.8, 0.5, 8, 8)
    for z, r, h in ((5, 6.4, 8.5), (9.5, 5.2, 7.5), (13.5, 3.9, 6.5), (17, 2.5, 5.5)):
        cyl("Plant", (0, 0, z), r, 0, h, 8)
    finish("Pine")


def birch():
    """Slim pale tree for streets and squares: a thin trunk, a narrow crown of three clumps."""
    cyl("Accent", (0, 0, 0), 0.6, 0.45, 12, 8)
    for c, r in (((0, 0, 14.5), 4.0), ((1.4, 0.8, 11.5), 3.3), ((-1.2, -0.7, 17.5), 3.0)):
        ico("Plant", c, r, 1.25)
    for z in (3.5, 7.2):  # dark bark bands
        cyl("Dark", (0, 0, z), 0.62, 0.6, 0.5, 8)
    finish("Birch")


def bush():
    """Low shrub of five clumps with a few flower dots, for gardens, parks and verges."""
    for c, r in (((0, 0, 2.2), 2.8), ((2.2, 0.6, 1.7), 2.0), ((-2.1, -0.4, 1.8), 2.2), ((0.4, 2.0, 1.6), 1.8), ((-0.3, -2.1, 1.6), 1.9)):
        ico("Plant", c, r, 0.8)
    for x, y, z in ((1.6, 1.8, 3.0), (-1.9, 1.1, 3.0), (0.3, -2.4, 2.6), (2.9, -0.9, 2.2), (-0.6, 0.4, 4.4)):
        ico("Accent", (x, y, z), 0.45)
    finish("Bush")


def prism(role, pts, axis, a0, a1):
    """A polygon `pts` (2D, in the plane across `axis`) extruded from a0 to a1 along that axis."""
    bm = bm_for(role)

    def p3(u, v, a):
        return {"x": (a, u, v), "y": (u, a, v), "z": (u, v, a)}[axis]
    lo = [bm.verts.new(p3(u, v, a0)) for u, v in pts]
    hi = [bm.verts.new(p3(u, v, a1)) for u, v in pts]
    bm.faces.new(lo)
    bm.faces.new(hi[::-1])
    n = len(pts)
    for i in range(n):
        bm.faces.new((lo[i], lo[(i + 1) % n], hi[(i + 1) % n], hi[i]))


NOSE = Matrix.Rotation(-math.pi / 2, 4, "X")  # cylinder axis up -> +Y (forward)
TAIL = Matrix.Rotation(math.pi / 2, 4, "X")  # cylinder axis up -> -Y


def airliner():
    """Twin-engine airliner parked on the apron, nose to +Y. Wings and engines are Trim (outside the
    building collider MapBuilder adds), the intakes Roof (dark), the tail fin Accent."""
    zc, r = 10.0, 6.5
    cyl("Wall", (0, -55, zc), r, r, 105, 24, NOSE)  # fuselage
    cyl("Wall", (0, 50, zc), r, 1.6, 14, 24, NOSE)  # nose cone
    cyl("Wall", (0, -55, zc), r, 1.4, 21, 24, TAIL)  # tail cone
    box("Glass", (-3.4, 50.4, zc + 3.6), (3.4, 53.4, zc + 5.0))  # cockpit windows
    for y in range(-44, 43, 3):  # cabin windows
        for s in (-1, 1):
            box("Dark", (s * 6.38 - 0.25, y - 0.6, zc + 1.6), (s * 6.38 + 0.25, y + 0.6, zc + 2.8))
    box("Accent", (-6.62, -52, zc - 1.6), (6.62, 48, zc - 0.8))  # livery stripe (shows at the sides)
    for s in (-1, 1):  # swept wings, tailplanes, engines on pylons
        wing = [(s * 5, 14), (s * 57, -16), (s * 57, -22), (s * 5, -12)]
        prism("Trim", wing, "z", 5.8, 7.0)
        prism("Trim", [(s * 3, -56), (s * 22, -68), (s * 22, -72), (s * 3, -66)], "z", zc + 1.6, zc + 2.4)
        cyl("Trim", (s * 20, -3, 3.6), 3.2, 2.8, 15, 18, NOSE)
        cyl("Roof", (s * 20, 11.8, 3.6), 2.7, 2.7, 0.4, 18, NOSE)
        box("Trim", (s * 20 - 0.5, 0, 6.0), (s * 20 + 0.5, 8, 6.4))
        cyl("Dark", (s * 5, -4, 0), 0.8, 0.8, 4, 10)  # main gear
    cyl("Dark", (0, 44, 0), 0.6, 0.6, 4, 10)  # nose gear
    prism("Accent", [(-50, zc + 5), (-72, zc + 5), (-77, 38), (-68, 38)], "x", -0.6, 0.6)  # fin (y, z)
    finish("Airliner")


def bank():
    """Classical bank, all stone (Wall): podium and steps, six columns, pediment, a sign band on the entablature."""
    box("Wall", (-36, -26, 0), (36, 26, 4))  # podium
    for i, (y1, z1) in enumerate(((34, 1.3), (31.4, 2.6), (28.7, 4.0))):
        box("Wall", (-28, 26, z1 - 1.3 - 0.01 * i), (28, y1, z1))  # steps
    box("Wall", (-32, -24, 4), (32, 16, 34))  # hall
    for x in (-25, -15, -5, 5, 15, 25):
        cyl("Wall", (x, 21, 5), 1.7, 1.5, 26.5, 14)
        box("Wall", (x - 2.2, 18.8, 4), (x + 2.2, 23.2, 5))  # base
        box("Wall", (x - 2.2, 18.8, 31.5), (x + 2.2, 23.2, 32.5))  # capital
    box("Wall", (-31, 16, 32.5), (31, 24.5, 36))  # entablature
    box("Accent", (-17, 24.4, 33), (17, 24.8, 35.6))  # sign band (MapBuilder writes on it)
    prism("Wall", [(-32, 36), (32, 36), (0, 45)], "y", 15, 25)  # pediment (x, z)
    box("Roof", (-33, -25, 34), (33, 16, 36))
    box("Glass", (-5, 15.9, 4), (5, 16.2, 17))  # doors
    box("Dark", (-5.6, 16.0, 17), (5.6, 16.3, 18))
    for s in (-1, 1):  # tall side windows
        for y in (-16, -2):
            box("Glass", (s * 32 - 0.15, y - 4, 10), (s * 32 + 0.15, y + 4, 28))
    finish("Bank")


def mall():
    """Shopping mall facing its plaza: glass atrium, shop fronts, entrance canopy, one sign band."""
    W, D, H = 180, 70, 34
    box("Wall", (-W / 2, -D / 2, 0), (W / 2, D / 2 - 6, H))
    box("Glass", (-40, D / 2 - 6, 0.5), (40, D / 2 - 5, 30))  # atrium
    for x in range(-40, 41, 10):
        box("Trim", (x - 0.5, D / 2 - 6, 0), (x + 0.5, D / 2 - 4.6, 30))
    box("Trim", (-40, D / 2 - 6, 14.5), (40, D / 2 - 4.6, 15.5))
    for x0, x1 in ((-85, -45), (45, 85)):  # shop fronts and their canopies
        box("Glass", (x0, D / 2 - 6, 0.5), (x1, D / 2 - 5.6, 10))
        box("Trim", (x0, D / 2 - 6, 10), (x1, D / 2 + 2, 11))
        box("Trim", (x0, D / 2 - 6, 20), (x1, D / 2 - 5, 22))
    box("Trim", (-26, D / 2 - 5, 16), (26, D / 2 + 10, 17.5))  # entrance canopy
    for x in (-24, 24):
        box("Trim", (x - 0.6, D / 2 + 8, 0), (x + 0.6, D / 2 + 9.2, 16))
    box("Accent", (-30, D / 2 - 4.7, 30.5), (30, D / 2 - 4.2, 34.5))  # sign band
    box("Roof", (-W / 2 - 1, -D / 2 - 1, H), (W / 2 + 1, D / 2 - 5, H + 1.5))
    box("Dark", (-60, -20, H + 1.5), (-30, 0, H + 6))  # plant rooms
    box("Dark", (30, -20, H + 1.5), (60, 0, H + 6))
    finish("Mall")


def skytrain():
    """Three-car elevated train on the rail top (z 0), nose to +Y: body, window band, stripe, bogies."""
    L, gap, w, h = 38, 2.0, 9.0, 10.0
    for i in range(3):
        y0 = -(3 * L + 2 * gap) / 2 + i * (L + gap)
        y1 = y0 + L
        box("Wall", (-w / 2, y0, 1.6), (w / 2, y1, h))
        box("Roof", (-w / 2 + 0.6, y0 + 0.5, h), (w / 2 - 0.6, y1 - 0.5, h + 0.8))
        box("Glass", (-w / 2 - 0.1, y0 + 3, 5.2), (w / 2 + 0.1, y1 - 3, 8.2))  # window band, both sides
        box("Accent", (-w / 2 - 0.12, y0, 3.6), (w / 2 + 0.12, y1, 4.4))  # stripe
        for yb in (y0 + 6, y1 - 6):
            box("Dark", (-w / 2 + 1, yb - 3, 0), (w / 2 - 1, yb + 3, 1.6))  # bogies
        if i < 2:
            box("Dark", (-3, y1, 2.5), (3, y1 + gap, h - 1))  # gangway
    end = (3 * L + 2 * gap) / 2
    for s in (-1, 1):  # cab windscreens and lamps at both ends
        box("Glass", (-3.6, s * end - 0.1, 5.2), (3.6, s * end + 0.1, 8.8))
        for x in (-3.2, 3.2):
            box("Accent", (x - 0.6, s * end - 0.1, 2.6), (x + 0.6, s * end + 0.15, 3.4))
    finish("Skytrain")


def front_windows(y, x0, x1, zs, w=4.0, h=5.0, pitch=8.0, skip=None):
    """Glass panes on the front face at depth y (just proud of it), floors at heights zs."""
    for z in zs:
        x = x0
        while x + w <= x1 + 1e-6:
            if not (skip and skip[0] < x + w / 2 < skip[1] and z < skip[2]):
                box("Glass", (x, y, z), (x + w, y + 0.3, z + h))
            x += pitch


def hospital():
    """City hospital: a white slab, an entrance canopy with the sign, a red cross, a roof helipad."""
    W, D, H = 90, 46, 40
    y1 = D / 2
    box("Wall", (-W / 2, -D / 2, 0), (W / 2, y1, H))
    box("Trim", (-W / 2 - 0.5, y1 - 0.5, 10), (W / 2 + 0.5, y1 + 0.5, 11))  # floor band over the ground floor
    front_windows(y1, -W / 2 + 4, W / 2 - 4, (13, 21))
    front_windows(y1, -W / 2 + 4, W / 2 - 4, (29,), skip=(-7, 7, 100))  # none behind the cross
    front_windows(y1, -W / 2 + 4, -18, (2,))
    front_windows(y1, 18, W / 2 - 4, (2,))
    box("Glass", (-9, y1, 0.5), (9, y1 + 0.3, 8.5))  # doors
    box("Trim", (-16, y1, 9), (16, y1 + 12, 10.4))  # canopy
    for x in (-15, 15):
        box("Trim", (x - 0.6, y1 + 10.6, 0), (x + 0.6, y1 + 11.8, 9))
    box("Accent", (-15, y1 + 11.9, 10.4), (15, y1 + 12.3, 13.4))  # sign band
    box("Paint", (-1.4, y1, 30), (1.4, y1 + 0.5, 39))  # red cross, top of the front
    for x0, x1 in ((-4.5, -1.4), (1.4, 4.5)):  # its arms, not overlapping the upright (no coplanar faces)
        box("Paint", (x0, y1, 33.1), (x1, y1 + 0.5, 35.9))
    box("Roof", (-W / 2 - 0.5, -D / 2 - 0.5, H), (W / 2 + 0.5, y1 + 0.5, H + 1))
    box("Dark", (-14, -18, H + 1), (14, 8, H + 1.6))  # helipad
    for lo, hi in (((-5, -11), (-3, 1)), ((3, -11), (5, 1)), ((-3, -6), (3, -4))):
        box("Trim", (lo[0], lo[1], H + 1.6), (hi[0], hi[1], H + 1.7))
    box("Dark", (24, -16, H + 1), (38, -4, H + 6))  # plant room
    finish("Hospital")


def police_station():
    """Police station: a two-storey block with a blue band, a sign over steps, blue lamps, a flagpole."""
    W, D, H = 60, 40, 24
    y1 = D / 2
    box("Wall", (-W / 2, -D / 2, 0), (W / 2, y1, H))
    box("Paint", (-W / 2 - 0.3, y1, 11), (W / 2 + 0.3, y1 + 0.4, 13))  # blue band
    front_windows(y1, -W / 2 + 4, W / 2 - 4, (15,), skip=(-10, 10, 100))
    front_windows(y1, -W / 2 + 4, -12, (3,))
    front_windows(y1, 12, W / 2 - 4, (3,))
    box("Glass", (-5, y1, 1.5), (5, y1 + 0.3, 9))
    for i, z in enumerate((0, 0.5, 1.0)):  # steps
        box("Trim", (-9 + i, y1, z), (9 - i, y1 + 4 - i, z + 0.5))
    box("Accent", (-12, y1 + 0.3, 16), (12, y1 + 0.7, 21))  # sign band
    for x in (-7.5, 7.5):  # blue lamps either side of the door
        box("Dark", (x - 0.3, y1, 6), (x + 0.3, y1 + 1.2, 6.6))
        box("Paint", (x - 0.8, y1 + 0.8, 6.6), (x + 0.8, y1 + 2.4, 8.2))
    box("Roof", (-W / 2 - 0.5, -D / 2 - 0.5, H), (W / 2 + 0.5, y1 + 0.5, H + 1))
    cyl("Trim", (W / 2 - 4, y1 - 4, H + 1), 0.3, 0.2, 14, 6)  # flagpole
    box("Paint", (W / 2 - 3.8, y1 - 4.1, H + 10), (W / 2 + 2.5, y1 - 3.9, H + 14))
    box("Dark", (-W / 2 + 6, -D / 2 - 0.3, 0), (-W / 2 + 22, -D / 2, 10))  # garage at the back
    finish("PoliceStation")


def fire_station():
    """Fire station: three tall engine doors under the sign, a hose tower at the back corner."""
    W, D, H = 70, 40, 24
    y1 = D / 2
    box("Wall", (-W / 2, -D / 2, 0), (W / 2, y1, H))
    for x in (-22, 0, 22):  # engine doors in red frames
        box("Paint", (x - 9, y1, 0), (x + 9, y1 + 0.5, 17))
        box("Glass", (x - 8, y1 + 0.3, 0), (x + 8, y1 + 0.7, 16))
        for z in (4, 8, 12):
            box("Trim", (x - 8, y1 + 0.6, z), (x + 8, y1 + 0.9, z + 0.4))
    box("Accent", (-20, y1 + 0.3, 18.5), (20, y1 + 0.7, 22.5))  # sign band
    box("Roof", (-W / 2 - 0.5, -D / 2 - 0.5, H), (W / 2 + 0.5, y1 + 0.5, H + 1))
    # hose tower, standing 1 proud of the hall's side and back so no faces lie on each other
    box("Wall", (W / 2 - 11, -D / 2 - 1, 0), (W / 2 + 1, -D / 2 + 11, 42))
    box("Roof", (W / 2 - 11.5, -D / 2 - 1.5, 42), (W / 2 + 1.5, -D / 2 + 11.5, 43))
    for z in (28, 34):
        box("Glass", (W / 2 - 8, -D / 2 + 11, z), (W / 2 - 2, -D / 2 + 11.3, z + 3))
    cyl("Paint", (-W / 2 + 6, y1 - 6, H + 1), 1.2, 1.2, 3, 10)  # roof siren
    finish("FireStation")


def school():
    """Old Town school: a brick hall with a white cornice, tall windows, a bell turret and its sign."""
    W, D, H = 96, 44, 26
    y1 = D / 2
    box("Brick", (-W / 2, -D / 2, 0), (W / 2, y1, H))
    box("Trim", (-W / 2 - 0.5, -D / 2 - 0.5, H - 2), (W / 2 + 0.5, y1 + 0.8, H))  # cornice
    box("Trim", (-W / 2 - 0.3, y1, 11.5), (W / 2 + 0.3, y1 + 0.5, 12.5))
    front_windows(y1, -W / 2 + 5, W / 2 - 5, (2.5,), w=4.5, h=7, pitch=9, skip=(-12, 12, 100))  # not behind the door
    front_windows(y1, -W / 2 + 5, W / 2 - 5, (14.5,), w=4.5, h=7, pitch=9, skip=(-18, 18, 100))  # nor the sign
    box("Paint", (-7, y1, 0), (7, y1 + 0.6, 10))  # door surround
    box("Glass", (-5, y1 + 0.4, 0.5), (5, y1 + 0.8, 9))
    box("Accent", (-16, y1 + 0.5, 14.5), (16, y1 + 0.9, 19.5))  # sign band
    box("Roof", (-W / 2, -D / 2, H), (W / 2, y1, H + 1))
    box("Wall", (-6, -6, H + 1), (6, 6, H + 12))  # bell turret
    box("Dark", (-4, 5.9, H + 5), (4, 6.2, H + 10))
    prism("Roof", [(-7, H + 12), (7, H + 12), (0, H + 20)], "y", -7, 7)
    finish("School")


def clock_tower():
    """Old Town clock tower for the garden square: stone shaft, a clock on each side, belfry, spire."""
    S, H = 14, 58
    box("Wall", (-S / 2 - 2, -S / 2 - 2, 0), (S / 2 + 2, S / 2 + 2, 4))  # plinth
    box("Brick", (-S / 2, -S / 2, 4), (S / 2, S / 2, H))
    for z in (16, 30):
        box("Trim", (-S / 2 - 0.4, -S / 2 - 0.4, z), (S / 2 + 0.4, S / 2 + 0.4, z + 1))
    z0 = 41
    for axis, sgn in (("y", 1), ("y", -1), ("x", 1), ("x", -1)):  # clock faces with hands at ten past two
        # cyl grows from its base along the tilted z: point it out of the wall, never into it
        tilt = Matrix.Rotation(-sgn * math.pi / 2, 4, "X") if axis == "y" else Matrix.Rotation(sgn * math.pi / 2, 4, "Y")
        c = (0, sgn * S / 2, z0) if axis == "y" else (sgn * S / 2, 0, z0)
        cyl("Trim", c, 5, 5, 0.4, 20, tilt)
        out = 0.45
        if axis == "y":
            box("Dark", (-0.25, sgn * (S / 2 + out) - 0.1, z0), (0.25, sgn * (S / 2 + out) + 0.1, z0 + 3.8))
            box("Dark", (0, sgn * (S / 2 + out) - 0.1, z0 - 0.25), (2.8, sgn * (S / 2 + out) + 0.1, z0 + 0.25))
        else:
            box("Dark", (sgn * (S / 2 + out) - 0.1, -0.25, z0), (sgn * (S / 2 + out) + 0.1, 0.25, z0 + 3.8))
            box("Dark", (sgn * (S / 2 + out) - 0.1, 0, z0 - 0.25), (sgn * (S / 2 + out) + 0.1, 2.8, z0 + 0.25))
    box("Trim", (-S / 2 - 1, -S / 2 - 1, H), (S / 2 + 1, S / 2 + 1, H + 1.5))
    for x in (-S / 2, S / 2 - 2.5):  # belfry posts
        for y in (-S / 2, S / 2 - 2.5):
            box("Wall", (x, y, H + 1.5), (x + 2.5, y + 2.5, H + 9))
    box("Dark", (-S / 2 + 2.5, -S / 2 + 2.5, H + 1.5), (S / 2 - 2.5, S / 2 - 2.5, H + 8))
    box("Trim", (-S / 2 - 1, -S / 2 - 1, H + 9), (S / 2 + 1, S / 2 + 1, H + 10.5))
    cyl("Roof", (0, 0, H + 10.5), S * 0.72, 0.4, 16, 4, Matrix.Rotation(math.pi / 4, 4, "Z"))  # spire
    finish("ClockTower")


def stadium():
    """City stadium for a block: a pitch, four sloped stands, a roof over the main stand, floodlights."""
    PX, PY = 110, 72  # pitch
    box("Plant", (-PX / 2 - 6, -PY / 2 - 6, 0), (PX / 2 + 6, PY / 2 + 6, 0.3))
    lines = [((-PX / 2, -PY / 2), (PX / 2, -PY / 2 + 0.6)), ((-PX / 2, PY / 2 - 0.6), (PX / 2, PY / 2)),
             ((-PX / 2, -PY / 2), (-PX / 2 + 0.6, PY / 2)), ((PX / 2 - 0.6, -PY / 2), (PX / 2, PY / 2)),
             ((-0.3, -PY / 2), (0.3, PY / 2))]
    for (x0, y0), (x1, y1) in lines:
        box("Trim", (x0, y0, 0.3), (x1, y1, 0.36))
    cyl("Trim", (0, 0, 0.3), 9, 9, 0.05, 24)
    cyl("Plant", (0, 0, 0.3), 8.4, 8.4, 0.07, 24)
    g, depth, top = 6, 26, 20  # gap to the pitch, stand depth, height at the back
    for sgn in (1, -1):  # long stands (along x), raked up away from the pitch
        y0 = sgn * (PY / 2 + g)
        y1 = sgn * (PY / 2 + g + depth)
        prism("Wall", [(y0, 0), (y0, 2), (y1, top), (y1, 0)] if sgn > 0 else [(y0, 0), (y1, 0), (y1, top), (y0, 2)], "x", -PX / 2 - g, PX / 2 + g)
        for k in range(1, 5):  # seat rows
            yy, zz = y0 + (y1 - y0) * k / 5, 2 + (top - 2) * k / 5
            box("Paint", (-PX / 2 - g, min(yy, yy + sgn * 1.2), zz), (PX / 2 + g, max(yy, yy + sgn * 1.2), zz + 0.4))
    for sgn in (1, -1):  # end stands (along y)
        x0 = sgn * (PX / 2 + g)
        x1 = sgn * (PX / 2 + g + depth)
        prism("Wall", [(x0, 0), (x0, 2), (x1, top), (x1, 0)] if sgn > 0 else [(x0, 0), (x1, 0), (x1, top), (x0, 2)], "y", -PY / 2 - g - depth, PY / 2 + g + depth)
    yb = PY / 2 + g + depth  # main stand roof (street side +Y) on posts
    box("Roof", (-PX / 2 - g, PY / 2 + g - 2, top + 9), (PX / 2 + g, yb + 1, top + 10.5))
    for x in range(-60, 61, 30):
        box("Trim", (x - 0.6, yb - 1.2, top), (x + 0.6, yb, top + 9))
    box("Accent", (-30, yb, 4), (30, yb + 0.4, 10))  # sign band on the back of the main stand
    for sx in (-1, 1):  # floodlight masts at the corners
        for sy in (-1, 1):
            x, y = sx * (PX / 2 + g + depth - 2), sy * (PY / 2 + g + depth - 2)
            box("Dark", (x - 0.8, y - 0.8, 0), (x + 0.8, y + 0.8, 44))
            box("Trim", (x - 4, y - 0.8, 44), (x + 4, y + 0.8, 49))
    finish("Stadium")


def ferris_base():
    """Ferris wheel stand on the beach: two A-frames either side of the wheel (axle at z 40), a deck."""
    AX = 40
    box("Wall", (-16, -9, 0), (16, 9, 1.2))  # deck
    box("Dark", (-6, 8, 0), (6, 12, 3))  # ticket booth step
    box("Accent", (-5, 9, 3), (5, 11.5, 9))  # ticket booth (MapBuilder signs its front)
    for y in (-5.5, 5.5):
        for sx in (-1, 1):
            a, b = Vector((sx * 14, y, 1.2)), Vector((0, y, AX))
            d = b - a
            tilt = d.to_track_quat("Z", "Y").to_matrix().to_4x4()
            cyl("Trim", a, 0.9, 0.7, d.length, 8, tilt)
    cyl("Dark", (0, -6.5, AX), 1.6, 1.6, 13, 12, Matrix.Rotation(-math.pi / 2, 4, "X"))  # axle housing
    finish("FerrisBase")


def ferris_wheel():
    """The turning part, centred on its axle (origin) in the x-z plane: rim, spokes, 12 round pods."""
    R, n = 32, 12
    pts = [Vector((R * math.cos(2 * math.pi * k / 48), 0, R * math.sin(2 * math.pi * k / 48))) for k in range(48)]
    for k in range(48):  # rim as short tubes
        a, b = pts[k], pts[(k + 1) % 48]
        d = b - a
        tilt = d.to_track_quat("Z", "Y").to_matrix().to_4x4()
        for y in (-2.5, 2.5):
            cyl("Trim", a + Vector((0, y, 0)), 0.45, 0.45, d.length + 0.1, 6, tilt)
    for k in range(n):  # spokes
        ang = 2 * math.pi * k / n
        d = Vector((math.cos(ang), 0, math.sin(ang)))
        tilt = d.to_track_quat("Z", "Y").to_matrix().to_4x4()
        for y in (-2.5, 2.5):
            cyl("Trim", (0, y, 0), 0.3, 0.3, R, 6, tilt)
        ico("Paint", d * (R + 2.8), 2.6)  # pod (round, so it looks right at any angle)
    cyl("Dark", (0, -4, 0), 2.4, 2.4, 8, 12, Matrix.Rotation(-math.pi / 2, 4, "X"))  # hub
    finish("FerrisWheel")


BUILDERS = {"Terminal": terminal, "ControlTower": control_tower, "Pier": pier, "Palm": palm, "Tree": tree, "Pine": pine, "Birch": birch, "Bush": bush,
            "Airliner": airliner, "Bank": bank, "Mall": mall, "Skytrain": skytrain,
            "Hospital": hospital, "PoliceStation": police_station, "FireStation": fire_station, "School": school,
            "ClockTower": clock_tower, "Stadium": stadium, "FerrisBase": ferris_base, "FerrisWheel": ferris_wheel}

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    for n in args or BUILDERS:
        BUILDERS[n]()
