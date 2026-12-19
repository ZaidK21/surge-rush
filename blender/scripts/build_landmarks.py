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


def surge_hub():
    """The Surge Hub, where every player starts: a modern garage. Left, a glass showroom wrapping the
    corner with a car turntable inside (role Clear: see-through, no window backing); right, a clad
    garage block with three doors under amber light bars and a deep canopy over the pick-up pad; on
    top, a floating upper band with a ribbon window that overhangs the front; at the right end a tall
    pylon for the vertical logo. MapBuilder adds the lit SURGE RUSH signs on the SignBand and SignPylon parts."""
    W, D = 120, 56  # footprint
    x0, x1, y0, y1 = -W / 2, W / 2, -D / 2, D / 2
    box("Dark", (x0 - 2, y0 - 2, 0), (x1 + 2, y1 + 14, 0.6))  # forecourt slab
    box("Trim", (x0 - 2, y1 + 13.6, 0), (x1 + 2, y1 + 14, 0.9))  # its kerb edge

    # ── showroom: x -60..8, glass on the front and the left end ──
    sx1, H1 = 8, 22
    box("Dark", (x0, y0, 0.6), (sx1, y1, 1.2))  # polished floor
    box("Wall", (x0, y0, 0.6), (sx1, y0 + 1.2, H1))  # back wall
    box("Accent", (x0 + 2, y0 + 1.2, 13), (sx1 - 2, y0 + 1.5, 13.6))  # light line along the back wall
    box("Clear", (x0 + 0.6, y1 - 0.4, 1.2), (sx1, y1, H1 - 1))  # front glass
    box("Clear", (x0, y0 + 1.2, 1.2), (x0 + 0.4, y1, H1 - 1))  # end glass
    for x in range(int(x0), int(sx1) + 1, 7):  # mullions
        box("Trim", (x - 0.3, y1 - 0.7, 1.2), (x + 0.3, y1 + 0.2, H1 - 1))
    for y in range(int(y0) + 1, int(y1) + 1, 7):
        box("Trim", (x0 - 0.2, y - 0.3, 1.2), (x0 + 0.7, y + 0.3, H1 - 1))
    for z in (1.2, 11, H1 - 1.4):  # transoms (sill, mid, head)
        box("Trim", (x0, y1 - 0.7, z), (sx1, y1 + 0.2, z + 0.4))
        box("Trim", (x0 - 0.2, y0 + 1.2, z), (x0 + 0.7, y1, z + 0.4))
    cyl("Dark", (-26, 2, 1.2), 11, 11, 0.5, 32)  # turntable
    cyl("Accent", (-26, 2, 1.2), 11.4, 11.4, 0.25, 32)  # its lit rim
    box("Trim", (x0, y0, H1 - 1), (sx1, y1, H1))  # showroom ceiling slab edge
    for x in (-48, -34, -20, -6):  # ceiling light strips
        box("Accent", (x - 0.3, y0 + 4, H1 - 1.3), (x + 0.3, y1 - 4, H1 - 1))

    # ── garage block: x 8..60, front set back 4 ──
    gy1, H2 = y1 - 4, 18
    box("Wall", (sx1, y0, 0.6), (x1, gy1, H2))
    for i, xc in enumerate((19, 34, 49)):
        dx = 6
        box("Trim", (xc - dx - 1, gy1, 0.6), (xc + dx + 1, gy1 + 0.6, 12))  # door frame
        box("Paint", (xc - dx, gy1 + 0.2, 0.6), (xc + dx, gy1 + 0.8, 11))  # door
        for z in range(2, 11, 2):  # panel grooves
            box("Dark", (xc - dx, gy1 + 0.8, z), (xc + dx, gy1 + 0.95, z + 0.18))
        box("Accent", (xc - dx, gy1 + 0.6, 12.4), (xc + dx, gy1 + 1.2, 13))  # light bar over the door
    # canopy over the pad: thin slab on two slim posts, lit edge
    cy1 = y1 + 12
    box("Roof", (sx1 + 2, gy1, H2 - 2), (x1 - 2, cy1, H2 - 0.8))
    box("Trim", (sx1 + 2, cy1 - 0.4, H2 - 2.2), (x1 - 2, cy1, H2 - 0.6))
    box("Accent", (sx1 + 2, cy1 - 0.1, H2 - 2.0), (x1 - 2, cy1 + 0.2, H2 - 1.6))
    for x in (sx1 + 6, x1 - 6):
        cyl("Trim", (x, cy1 - 2, 0.6), 0.6, 0.6, H2 - 2.6, 12)

    # ── upper band: floats over both, overhangs the front by 4 ──
    ux0, ux1, uy0, uy1, uz0, uz1 = x0 + 6, x1 - 14, y0 + 2, y1 + 4, H1, H1 + 11
    box("Dark", (ux0 + 4, uy0 + 4, H2), (ux1 - 4, uy1 - 8, H1))  # recessed neck (shadow gap)
    box("Wall", (ux0, uy0, uz0), (ux1, uy1, uz1))
    box("Glass", (ux0 + 3, uy1, uz0 + 3), (ux1 - 3, uy1 + 0.3, uz1 - 3))  # ribbon window
    box("Trim", (ux0, uy0, uz1), (ux1, uy1, uz1 + 0.8))  # parapet cap
    box("Trim", (ux0, uy1, uz0), (ux1, uy1 + 0.5, uz0 + 0.6))  # soffit edge
    box("Accent", (ux0, uy1 + 0.1, uz0 - 0.3), (ux1, uy1 + 0.6, uz0))  # lit underside line
    box("SignBand", (-30, uy1 - 1, uz1 + 0.8), (10, uy1, uz1 + 7.6))  # MapBuilder puts the lit logo on its front
    for x, y in ((-40, -6), (-8, -8), (20, -4)):  # roof units
        box("Dark", (x, y, uz1 + 0.8), (x + 8, y + 6, uz1 + 3.6))

    # ── back and right side: vertical fins so no side reads as a plain box ──
    for x in range(int(x0) + 4, int(x1) - 2, 8):
        box("Trim", (x, y0 - 0.8, 1.2), (x + 1.2, y0, H2 - 1 if x > sx1 else H1 - 1))
    for x in range(int(ux0) + 4, int(ux1) - 2, 8):
        box("Trim", (x, uy0 - 0.8, uz0 + 1), (x + 1.2, uy0, uz1 - 1))
    for y in range(int(y0) + 4, int(gy1) - 2, 8):
        box("Trim", (x1, y, 1.2), (x1 + 0.8, y + 1.2, H2 - 1))
    box("Paint", (x1 - 0.2, -6, 0.6), (x1 + 0.4, 2, 9))  # side service door
    box("Accent", (x1 + 0.2, -6, 9.4), (x1 + 0.8, 2, 9.9))

    # ── pylon with the vertical logo ──
    px0, px1, py0, py1 = x1 - 12, x1 - 4, y1 - 8, y1 - 1
    box("SignPylon", (px0, py0, 0.6), (px1, py1, 48))  # the vertical logo goes on its front
    box("Accent", (px0 - 0.3, py1 - 0.6, 2), (px0, py1, 46))  # edge light lines
    box("Accent", (px1, py1 - 0.6, 2), (px1 + 0.3, py1, 46))
    box("Trim", (px0 - 0.5, py0 - 0.5, 48), (px1 + 0.5, py1 + 0.5, 49))
    finish("SurgeHub")


BUILDERS = {"Pier": pier, "Skytrain": skytrain, "ClockTower": clock_tower, "SurgeHub": surge_hub}

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    for n in args or BUILDERS:
        BUILDERS[n]()
