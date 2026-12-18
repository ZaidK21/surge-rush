"""
One-off city landmarks, modelled by script (original work, no download): pier, skytrain and
clock tower (the terminal, control tower, airliner, mall and school are downloads now:
convert_textured.py). Same output contract as convert_city.py: one .blend per model in
blender/exports/city, in studs, front (the street / kerb side) towards +Y, ground centre on the origin, parts named by role (Wall, Trim, Dark, Glass, Accent,
Plant, Roof) so Shared/CityParts colours them; glass gets WindowLit / WindowDark backings.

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


BUILDERS = {"Pier": pier, "Skytrain": skytrain, "ClockTower": clock_tower}

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    for n in args or BUILDERS:
        BUILDERS[n]()
