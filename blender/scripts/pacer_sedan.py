"""
Pacer (Surge Rush starter car) — CHUNKY STYLIZED art direction.

Run (Blender 4.2+/5.x, or the `bpy` Python module):
    python pacer_sedan.py <output_dir>              # bpy module
    blender -b -P pacer_sedan.py -- <output_dir>
    SR_RENDER=0 skips preview renders.

Style rules (STYLE_GUIDE.md, "Chunky stylized"):
  * toy proportions: big wheels, short overhangs, wide stance, tall rounded cabin
  * every part is one clean, generously rounded block; parts never melt into each other
  * flat bold colours; dark trim for bumpers/grille/bezels; no fussy panel lines
  * signature: roof sign with an amber light strip

Conventions (match VehicleFactory.rigImported):
  * 1 Blender unit = 1 stud. Front = +Y, right = +X, up = +Z, wheels touch Z = 0.
  * Objects: Shell, Glass, Trim, GrilleBars, Interior, DashScreen, SteeringWheel, RoofSign,
    RoofSignLight, Plate, Light_Head_L/R, Light_Tail_L/R, Wheel_FL/FR/RL/RR (+ _Rim, _Barrel),
    Marker_DriverSeat, Marker_PassengerSeat, Marker_RearSeat1/2.  Left-hand drive (driver on -X).

The previous "realistic" attempt is kept in scripts/archive/.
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

# ----------------------------------------------------------------------------- proportions (studs)
L2, W2 = 6.3, 3.0                 # body half length / half width  (12.6 x 6.0)
BODY_BOT, BODY_TOP_R, BODY_TOP_F = 0.85, 3.25, 3.05
BODY_BEVEL = 0.65
WR, WW, TRACK = 1.35, 1.15, 2.55  # big wheels, wide stance
AXLE = 3.95                       # short overhangs
ARCH = 1.58
CAB_Z0, CAB_Z1 = 2.6, 5.0                 # cabin starts inside the body: no soft seam where they meet
CAB_BOT = dict(x=2.78, yf=2.94, yr=-4.14) # (same slanted planes as before, extended down to z 2.6)
CAB_TOP = dict(x=2.3, yf=0.9, yr=-2.7)    # cabin roof
CAB_BEVEL = 0.5
B_PILLAR = (-0.95, -0.55)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


# ----------------------------------------------------------------------------- helpers
def lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def hexcol(h, a=1.0):
    h = h.lstrip("#")
    return (lin(int(h[0:2], 16) / 255), lin(int(h[2:4], 16) / 255), lin(int(h[4:6], 16) / 255), a)


def material(name, color, rough=0.5, metal=0.0, emit=None, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = hexcol(color)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit:
        b.inputs["Emission Color"].default_value = hexcol(emit)
        b.inputs["Emission Strength"].default_value = 4.0
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
    return m


M = {
    "paint": material("Paint", "#ECE8E1", rough=0.35),
    "glass": material("Glass", "#1B232C", rough=0.08, alpha=0.95),
    "trim": material("Trim", "#23262B", rough=0.7),
    "interior": material("Interior", "#2E3238", rough=0.85),
    "tire": material("Tire", "#202327", rough=0.9),
    "rim": material("Rim", "#D3D6DB", rough=0.35, metal=0.6),
    "barrel": material("Barrel", "#2B2F35", rough=0.6),
    "head": material("Head", "#FFF7E8", emit="#FFF4DE"),
    "tail": material("Tail", "#D8443A", emit="#E0453A"),
    "sign": material("Sign", "#F2EFEA", rough=0.4),
    "signlight": material("SignLight", "#F2A33A", emit="#F2A33A"),
    "plate": material("Plate", "#F2EFEA", rough=0.6),
    "screen": material("Screen", "#0E1013", rough=0.2),
    "accent": material("InteriorAccent", "#7A6250", rough=0.75),
    "liner": material("Headliner", "#6A6F77", rough=0.9),
    "itrim": material("InteriorTrim", "#AEB3BA", rough=0.35, metal=0.7),
    "needle": material("GaugeNeedles", "#F2A33A", emit="#F2A33A"),
    "phonescreen": material("PhoneScreen", "#F2A33A", emit="#F7C27A"),
}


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


def smooth(obj, degrees=40.0):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    limit = math.radians(degrees)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > limit:
            e.smooth = False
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


def boolean(obj, cutter):
    mod = obj.modifiers.new("Bool", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.solver = "EXACT"
    mod.object = cutter
    apply_mod(obj, mod)
    bpy.data.objects.remove(cutter, do_unlink=True)


def rbox(name, bottom, top, key, bevel, segments=4):
    """Rounded block from 4 bottom + 4 top corners (each listed -x-y, +x-y, +x+y, -x+y)."""
    bm = bmesh.new()
    v = [bm.verts.new(p) for p in bottom + top]
    for f in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        bm.faces.new([v[i] for i in f])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    o = new_obj(name, mesh)
    if bevel > 0.002:  # flat boxes stay 12 triangles
        mod = o.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 1 if bevel < 0.05 else segments  # tiny parts: one rounding step is enough
        mod.limit_method = "NONE"
        mod.use_clamp_overlap = True
        apply_mod(o, mod)
    set_mat(o, key)
    smooth(o, 40)
    return o


def cube(name, center, size, key, bevel=0.0, segments=2, rot=None):
    cx, cy, cz = center
    sx, sy, sz = (s / 2 for s in size)
    bottom = [(cx - sx, cy - sy, cz - sz), (cx + sx, cy - sy, cz - sz), (cx + sx, cy + sy, cz - sz), (cx - sx, cy + sy, cz - sz)]
    top = [(x, y, cz + sz) for (x, y, _) in bottom]
    o = rbox(name, bottom, top, key, bevel or 0.001, segments if bevel else 1)
    if rot:
        o.matrix_world = Matrix.Translation(Vector(center)) @ rot @ Matrix.Translation(-Vector(center))
    return o


def lathe(name, profile, center, side, key, segments=40, closed=True):
    """Revolve a closed (radius, axial offset) profile around the X axis; side mirrors the offset."""
    bm = bmesh.new()
    rings = []
    for i in range(segments):
        a = 2 * math.pi * i / segments
        rings.append([bm.verts.new((center.x + side * dx, center.y + r * math.cos(a), center.z + r * math.sin(a))) for (r, dx) in profile])
    n = len(profile)
    for i in range(segments):
        a, b = rings[i], rings[(i + 1) % segments]
        for j in range(n if closed else n - 1):
            bm.faces.new((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    o = new_obj(name, mesh)
    set_mat(o, key)
    smooth(o, 55)
    return o


def cylinder(name, r, depth, loc, key, verts=32, axis="X"):
    rot = {"X": (0, math.pi / 2, 0), "Y": (math.pi / 2, 0, 0), "Z": (0, 0, 0)}[axis]
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc, rotation=rot)
    o = bpy.context.active_object
    o.name = name
    set_mat(o, key)
    smooth(o, 40)
    return o


def rounded_rect(w, h, r, seg=5):
    """2D rounded rectangle centred at 0."""
    r = min(r, w / 2 - 1e-3, h / 2 - 1e-3)
    pts = []
    for cx, cy, a0 in ((w / 2 - r, h / 2 - r, 0), (-w / 2 + r, h / 2 - r, 90), (-w / 2 + r, -h / 2 + r, 180), (w / 2 - r, -h / 2 + r, 270)):
        for i in range(seg + 1):
            a = math.radians(a0 + 90 * i / seg)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def rounded_poly(corners, r=0.28, seg=5):
    """Polygon with each corner rounded by a quadratic curve."""
    pts, n = [], len(corners)
    for i in range(n):
        c, prev, nxt = Vector(corners[i]), Vector(corners[i - 1]), Vector(corners[(i + 1) % n])
        a = c + (prev - c).normalized() * r
        b = c + (nxt - c).normalized() * r
        for k in range(seg + 1):
            t = k / seg
            p = a * (1 - t) ** 2 + c * 2 * (1 - t) * t + b * t * t
            pts.append((p.x, p.y))
    return pts


def plate_on(name, pts2d, origin, u_axis, v_axis, normal, key, thick=0.06, lift=0.0, open_back=False):
    """Flat panel: 2D outline placed on a plane (origin, u, v), extruded along the normal."""
    origin, u_axis, v_axis, normal = Vector(origin), Vector(u_axis).normalized(), Vector(v_axis).normalized(), Vector(normal).normalized()
    bm = bmesh.new()
    base = origin + normal * lift
    face = bm.faces.new([bm.verts.new(base + u_axis * u + v_axis * v) for (u, v) in pts2d])
    ext = bmesh.ops.extrude_face_region(bm, geom=[face])
    bmesh.ops.translate(bm, verts=[e for e in ext["geom"] if isinstance(e, bmesh.types.BMVert)], vec=normal * thick)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if open_back:  # drop the inward-facing back face
        bm.normal_update()
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if len(f.verts) > 4 and f.normal.dot(normal) < -0.9], context="FACES")
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    o = new_obj(name, mesh)
    set_mat(o, key)
    smooth(o, 30)
    return o


def beam(name, a, b, w, h, key, bevel=0.04):
    """Rounded bar from point a to point b."""
    a, b = Vector(a), Vector(b)
    o = cube(name, (0, 0, 0), (w, h, (b - a).length), key, bevel=bevel)
    o.matrix_world = Matrix.Translation((a + b) / 2) @ (b - a).to_track_quat("Z", "Y").to_matrix().to_4x4()
    return o


def lerp_y(y_bot, y_top, z):
    return y_bot + (y_top - y_bot) * (z - CAB_Z0) / (CAB_Z1 - CAB_Z0)


# ----------------------------------------------------------------------------- body + cabin
body = rbox("Body",
            [(-W2, -L2, BODY_BOT), (W2, -L2, BODY_BOT), (W2, L2, BODY_BOT), (-W2, L2, BODY_BOT)],
            [(-W2 + 0.12, -L2, BODY_TOP_R), (W2 - 0.12, -L2, BODY_TOP_R), (W2 - 0.12, L2, BODY_TOP_F), (-W2 + 0.12, L2, BODY_TOP_F)],
            "paint", BODY_BEVEL, segments=6)
boolean(body, join([cylinder("Arch", ARCH, 8, (0, y, WR), "trim", verts=56) for y in (AXLE, -AXLE)], "ArchCutter"))
# The body is a closed block: without this its flat top would run through the cabin like a white floor.
tub = rbox("TubCut", [(-2.42, -3.78, 1.15), (2.42, -3.78, 1.15), (2.42, 2.38, 1.15), (-2.42, 2.38, 1.15)],
           [(-2.42, -3.78, 3.9), (2.42, -3.78, 3.9), (2.42, 2.38, 3.9), (-2.42, 2.38, 3.9)], "interior", 0.15, 2)
mod = body.modifiers.new("Tub", "BOOLEAN")
mod.operation, mod.solver, mod.object = "DIFFERENCE", "EXACT", tub
mod.material_mode = "TRANSFER"
apply_mod(body, mod)
bpy.data.objects.remove(tub, do_unlink=True)
activate(body)
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="DESELECT")
bpy.ops.object.mode_set(mode="OBJECT")
interior_mat = [i for i, sl in enumerate(body.material_slots) if sl.material and sl.material.name == "Interior"]
for poly in body.data.polygons:
    poly.select = poly.material_index in interior_mat
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.separate(type="SELECTED")
bpy.ops.object.mode_set(mode="OBJECT")
TUB_WALLS = [o for o in bpy.context.selected_objects if o is not body][0]
TUB_WALLS.name = "TubWalls"
set_mat(TUB_WALLS, "interior")
set_mat(body, "paint")
smooth(body, 40)
cabin = rbox("Cabin",
             [(-CAB_BOT["x"], CAB_BOT["yr"], CAB_Z0), (CAB_BOT["x"], CAB_BOT["yr"], CAB_Z0),
              (CAB_BOT["x"], CAB_BOT["yf"], CAB_Z0), (-CAB_BOT["x"], CAB_BOT["yf"], CAB_Z0)],
             [(-CAB_TOP["x"], CAB_TOP["yr"], CAB_Z1), (CAB_TOP["x"], CAB_TOP["yr"], CAB_Z1),
              (CAB_TOP["x"], CAB_TOP["yf"], CAB_Z1), (-CAB_TOP["x"], CAB_TOP["yf"], CAB_Z1)],
             "paint", CAB_BEVEL, segments=6)
join([body, cabin], "Shell")

wells = []
for y in (AXLE, -AXLE):
    for s in (-1, 1):
        tube = lathe("Well", [(ARCH - 0.04, -0.62), (ARCH - 0.04, 0.62)], Vector((s * 2.45, y, WR)), 1, "trim", segments=48, closed=False)
        bm = bmesh.new()
        bm.from_mesh(tube.data)
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < WR - 0.3], context="VERTS")
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
        bm.to_mesh(tube.data)
        bm.free()
        wells.append(tube)

# ----------------------------------------------------------------------------- windows: flat panels on the cabin planes
glass_parts = []
WINDOWS = []  # (outline, origin, u, v, normal)
side_slope = (CAB_BOT["x"] - CAB_TOP["x"]) / (CAB_Z1 - CAB_Z0)
for s in (-1, 1):
    v_axis = Vector((-s * side_slope, 0, 1)).normalized()
    normal = Vector((s, 0, side_slope)).normalized()
    origin = Vector((s * CAB_BOT["x"], 0, CAB_Z0))
    span = (CAB_Z1 - CAB_Z0) / v_axis.z
    v0, v1 = (3.5 - CAB_Z0) / v_axis.z, span - 0.5
    z0, z1 = CAB_Z0 + v0 * v_axis.z, CAB_Z0 + v1 * v_axis.z
    yf0, yf1 = lerp_y(CAB_BOT["yf"], CAB_TOP["yf"], z0) - 0.55, lerp_y(CAB_BOT["yf"], CAB_TOP["yf"], z1) - 0.55
    yr0, yr1 = lerp_y(CAB_BOT["yr"], CAB_TOP["yr"], z0) + 0.55, lerp_y(CAB_BOT["yr"], CAB_TOP["yr"], z1) + 0.55
    for corners in ([(yf0, v0), (yf1, v1), (B_PILLAR[1], v1), (B_PILLAR[1], v0)],
                    [(B_PILLAR[0], v0), (B_PILLAR[0], v1), (yr1, v1), (yr0, v0)]):
        WINDOWS.append((rounded_poly(corners), origin, (0, 1, 0), v_axis, normal))
        glass_parts.append(plate_on("SideGlass", rounded_poly(corners), origin, (0, 1, 0), v_axis, normal, "glass", thick=0.05, open_back=True))

for front in (True, False):
    yb, yt = (CAB_BOT["yf"], CAB_TOP["yf"]) if front else (CAB_BOT["yr"], CAB_TOP["yr"])
    sgn = 1 if front else -1
    v_axis = Vector((0, yt - yb, CAB_Z1 - CAB_Z0)).normalized()
    normal = Vector((0, sgn * (CAB_Z1 - CAB_Z0), abs(yt - yb))).normalized()
    span = Vector((0, yt - yb, CAB_Z1 - CAB_Z0)).length
    v0, v1 = ((3.42 if front else 3.6) - CAB_Z0) * span / (CAB_Z1 - CAB_Z0), span - 0.42
    xb = CAB_BOT["x"] - (CAB_BOT["x"] - CAB_TOP["x"]) * (v0 / span) - 0.5
    xt = CAB_BOT["x"] - (CAB_BOT["x"] - CAB_TOP["x"]) * (v1 / span) - 0.5
    outline = rounded_poly([(-xb, v0), (xb, v0), (xt, v1), (-xt, v1)], r=0.3)
    WINDOWS.append((outline, (0, yb, CAB_Z0), (1, 0, 0), v_axis, normal))
    glass_parts.append(plate_on("Windshield" if front else "RearGlass", outline, (0, yb, CAB_Z0), (1, 0, 0), v_axis, normal, "glass", thick=0.05, open_back=True))
join(glass_parts, "Glass")

# ----------------------------------------------------------------------------- front / rear faces
trim_parts = []


def face_panel(name, cx, cz, w, h, r, key, front=True, thick=0.08, lift=0.0):
    y = L2 if front else -L2
    return plate_on(name, rounded_rect(w, h, r), (cx, y, cz), (1, 0, 0), (0, 0, 1),
                    (0, 1, 0) if front else (0, -1, 0), key, thick=thick, lift=lift)


for s, tag in ((1, "R"), (-1, "L")):
    trim_parts.append(face_panel("HeadBezel", s * 1.7, 2.0, 1.15, 0.8, 0.3, "trim"))
    face_panel(f"Light_Head_{tag}", s * 1.7, 2.0, 0.92, 0.58, 0.22, "head", lift=0.08, thick=0.05).name = f"Light_Head_{tag}"
    trim_parts.append(face_panel("TailBezel", s * 1.85, 2.45, 1.25, 0.62, 0.22, "trim", front=False))
    face_panel(f"Light_Tail_{tag}", s * 1.85, 2.45, 1.05, 0.44, 0.16, "tail", front=False, lift=0.08, thick=0.05).name = f"Light_Tail_{tag}"
trim_parts.append(face_panel("Grille", 0, 1.98, 1.8, 0.62, 0.22, "trim"))
join([face_panel("GrilleBar", 0, z, 1.45, 0.08, 0.04, "rim", lift=0.08, thick=0.03) for z in (1.86, 2.1)], "GrilleBars")
face_panel("Plate", 0, 1.95, 1.35, 0.5, 0.08, "plate", front=False, thick=0.05).name = "Plate"

for front in (True, False):  # chunky wrap-around bumpers
    y0, y1 = (L2 - 0.25, L2 + 0.28) if front else (-L2 - 0.28, -L2 + 0.25)
    trim_parts.append(rbox("Bumper", [(-W2 - 0.06, y0, 0.72), (W2 + 0.06, y0, 0.72), (W2 + 0.06, y1, 0.72), (-W2 - 0.06, y1, 0.72)],
                           [(-W2 - 0.06, y0, 1.42), (W2 + 0.06, y0, 1.42), (W2 + 0.06, y1, 1.42), (-W2 - 0.06, y1, 1.42)], "trim", 0.24, 4))

for s in (-1, 1):  # skirts, handles, mirrors
    trim_parts.append(cube("Skirt", (s * (W2 - 0.02), 0, 1.0), (0.22, 2 * (AXLE - ARCH) - 0.2, 0.38), "trim", bevel=0.1))
    for y in (0.6, -2.1):
        trim_parts.append(cube("Handle", (s * (W2 + 0.01), y, 2.8), (0.12, 0.62, 0.16), "trim", bevel=0.06))
    trim_parts.append(cube("Mirror", (s * (W2 + 0.2), 2.2, 3.32), (0.46, 0.4, 0.34), "trim", bevel=0.15))
    trim_parts.append(beam("MirrorArm", (s * 2.66, 2.28, 3.12), (s * (W2 + 0.02), 2.24, 3.26), 0.22, 0.18, "trim"))

cube("RoofSign", (0, -0.9, CAB_Z1 + 0.27), (1.7, 0.75, 0.5), "sign", bevel=0.16)
cube("RoofSignLight", (0, -0.9, CAB_Z1 + 0.55), (1.55, 0.6, 0.12), "signlight", bevel=0.05)
trim_parts.append(cube("SignBase", (0, -0.9, CAB_Z1 + 0.02), (1.2, 0.5, 0.12), "trim", bevel=0.04))
join(trim_parts + wells, "Trim")

# ----------------------------------------------------------------------------- interior (detailed; seen from the cockpit)
def cabin_x(z, inset):
    return CAB_BOT["x"] - side_slope * (z - CAB_Z0) - inset


dark, accent, liner, itrim = [], [], [], []
DRV = -1.25                                     # driver x

# dashboard: dark top reaching the windshield (hides the cowl), tan accent band
FACE_Y = 1.255                                  # dashboard face (toward the driver)
CS_X = 0.15                                     # centre stack / screen x
dark.append(cube("Dash", (0, 1.78, 3.05), (4.7, 1.05, 0.74), "interior", bevel=0.25))
accent.append(cube("DashBand", (0, FACE_Y - 0.02, 2.98), (4.5, 0.05, 0.14), "accent", bevel=0.02))
dark.append(cube("Binnacle", (DRV, 1.38, 3.47), (1.25, 0.5, 0.22), "interior", bevel=0.1))
pianos, needles, gauges = [], [], []


def face_plate(name, cx, cz, w, h, r, key, lift, thick=0.03, y=FACE_Y):
    return plate_on(name, rounded_rect(w, h, r), (cx, y, cz), (1, 0, 0), (0, 0, 1), (0, -1, 0), key, thick=thick, lift=lift)


def vent(cx, cz, w=0.46, h=0.2, y=FACE_Y):
    """Air vent: metal bezel, dark opening, three metal slats."""
    itrim.append(face_plate("VentBezel", cx, cz, w, h, 0.07, "itrim", 0.0, 0.04, y))
    dark.append(face_plate("VentOpening", cx, cz, w - 0.07, h - 0.07, 0.05, "screen", 0.035, 0.02, y))
    for k in (-1, 0, 1):
        itrim.append(cube("VentSlat", (cx, y - 0.07, cz + k * (h - 0.09) / 3), (w - 0.12, 0.025, 0.022), "itrim"))


vent(-2.0, 3.18)
vent(2.0, 3.18)
vent(CS_X - 0.34, 2.78, w=0.4, h=0.16)
vent(CS_X + 0.34, 2.78, w=0.4, h=0.16)

# gauges behind the wheel
for gx in (DRV - 0.3, DRV + 0.3):
    itrim.append(cylinder("GaugeRing", 0.2, 0.04, (gx, FACE_Y - 0.02, 3.22), "itrim", verts=28, axis="Y"))
    gauges.append(cylinder("GaugeFace", 0.17, 0.04, (gx, FACE_Y - 0.04, 3.22), "screen", verts=28, axis="Y"))
    needles.append(cube("Needle", (gx + 0.05, FACE_Y - 0.07, 3.25), (0.13, 0.02, 0.022), "needle",
                        rot=Matrix.Rotation(math.radians(30), 4, "Y")))

# centre display: low in the dashboard, below the driver's sightline
DISPLAY = dict(center=Vector((CS_X, 1.2, 3.2)), size=(1.2, 0.07, 0.6))
cube("DashScreen", DISPLAY["center"], DISPLAY["size"], "screen", bevel=0.04)
itrim.append(cube("DisplayFrame", DISPLAY["center"] + Vector((0, 0.03, 0)), (1.28, 0.05, 0.68), "itrim", bevel=0.05))

# centre stack: piano-black climate panel, two temperature dials, hazard, button row
dark.append(cube("CenterStack", (CS_X, 1.12, 2.2), (1.05, 0.4, 0.95), "interior", bevel=0.1))
STACK_Y = 0.92
pianos.append(face_plate("ClimatePanel", CS_X, 2.32, 0.95, 0.6, 0.08, "screen", 0.005, 0.02, STACK_Y))
for dx in (-0.3, 0.3):
    itrim.append(cylinder("DialRing", 0.12, 0.06, (CS_X + dx, STACK_Y - 0.04, 2.42), "itrim", verts=24, axis="Y"))
    dark.append(cylinder("DialCap", 0.095, 0.08, (CS_X + dx, STACK_Y - 0.06, 2.42), "interior", verts=24, axis="Y"))
    needles.append(cube("DialMark", (CS_X + dx, STACK_Y - 0.105, 2.49), (0.022, 0.01, 0.05), "needle"))
face_plate("HazardButton", CS_X, 2.44, 0.15, 0.12, 0.03, "tail", 0.03, 0.03, STACK_Y).name = "HazardButton"
for i in range(5):
    bx = CS_X + (i - 2) * 0.17
    itrim.append(face_plate("ModeButton", bx, 2.15, 0.13, 0.07, 0.03, "itrim", 0.025, 0.025, STACK_Y))
    if i in (1, 3):
        needles.append(cube("ModeLED", (bx, STACK_Y - 0.06, 2.2), (0.04, 0.01, 0.015), "needle"))
join(needles, "GaugeNeedles")

# phone: short cradle on the passenger side of the screen, angled toward the driver
PHONE_YAW = Matrix.Rotation(math.radians(-20), 4, "Z")
PHONE = dict(center=Vector((1.08, 1.1, 3.17)), size=(0.36, 0.05, 0.64))
phone_parts = [cube("Phone", PHONE["center"], PHONE["size"], "interior", bevel=0.06)]
cube("PhoneScreen", PHONE["center"] + Vector((0, -0.03, 0)), (0.31, 0.02, 0.56), "screen", bevel=0.02, rot=PHONE_YAW).name = "PhoneScreen"
for dx in (-0.2, 0.2):
    phone_parts.append(cube("CradleGrip", PHONE["center"] + Vector((dx, 0.01, 0.02)), (0.05, 0.1, 0.26), "itrim", bevel=0.02))
phone_parts.append(cube("CradleLedge", PHONE["center"] + Vector((0, 0.0, -0.35)), (0.4, 0.11, 0.05), "itrim", bevel=0.02))
phone_parts.append(beam("CradleArm", PHONE["center"] + Vector((0, 0.04, -0.1)), PHONE["center"] + Vector((0, 0.2, -0.12)), 0.08, 0.08, "itrim"))
for o in phone_parts:
    o.matrix_world = Matrix.Translation(PHONE["center"]) @ PHONE_YAW @ Matrix.Translation(-PHONE["center"]) @ o.matrix_world
dark.append(phone_parts[0])
itrim += phone_parts[1:]

# glovebox
itrim.append(cube("GloveHandle", (1.55, FACE_Y - 0.03, 2.86), (0.32, 0.05, 0.06), "itrim", bevel=0.02))
pianos.append(face_plate("GloveSeam", 1.55, 2.85, 1.1, 0.34, 0.08, "screen", 0.002, 0.01))

# console between the seats: gear lever, cup holders, armrest
dark.append(cube("Console", (0, -0.2, 1.5), (0.85, 2.7, 0.6), "interior", bevel=0.12))
itrim.append(cylinder("GearStalk", 0.04, 0.35, (0, 0.55, 1.95), "itrim", verts=12, axis="Z"))
bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=8, radius=0.11, location=(0, 0.55, 2.15))
knob = bpy.context.active_object
set_mat(knob, "interior")
smooth(knob, 80)
dark.append(knob)
for cy in (0.05, -0.25):
    dark.append(cylinder("CupHolder", 0.11, 0.02, (0, cy, 1.81), "screen", verts=20, axis="Z"))
accent.append(cube("Armrest", (0, -1.05, 1.9), (0.8, 1.0, 0.25), "accent", bevel=0.1))

# steering wheel + column + stalks (25 deg column tilt: VehicleFactory relies on this)
SW, TILT = Vector((DRV, 0.95, 3.12)), math.radians(65)
bpy.ops.mesh.primitive_torus_add(major_radius=0.62, minor_radius=0.1, major_segments=36, minor_segments=10, location=SW, rotation=(TILT, 0, 0))
sw = [bpy.context.active_object]
pad = cylinder("Pad", 0.27, 0.18, (0, 0, 0), "trim", verts=24, axis="Z")
pad.matrix_world = Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X")
sw.append(pad)
for ang in (0, 180, 270):
    sp = cube("Spoke", (0, 0, 0), (0.42, 0.08, 0.15), "trim")
    sp.matrix_world = Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X") @ Matrix.Rotation(math.radians(ang), 4, "Z") @ Matrix.Translation((0.38, 0, 0))
    sw.append(sp)
for o in sw:
    set_mat(o, "trim")
smooth(join(sw, "SteeringWheel"), 45)
col_dir = Vector((0, math.sin(TILT), -math.cos(TILT)))          # from the wheel forward/down into the dash
dark.append(beam("Column", SW + col_dir * 0.12, SW + col_dir * 0.85, 0.22, 0.22, "interior", bevel=0.08))
for sx in (-1, 1):
    root = SW + col_dir * 0.3
    dark.append(beam("Stalk", root + Vector((sx * 0.1, 0, 0)), root + Vector((sx * 0.42, -0.08, -0.04)), 0.05, 0.05, "interior", bevel=0.02))


# seats: backs recline (hinge at the rear of the cushion); bolsters, inserts and headrests follow the back
def seat(x, y, width, back_h=1.85, recline=12):
    rot = Matrix.Rotation(math.radians(recline), 4, "X")
    base_z = 1.45
    dark.append(cube("Cushion", (x, y, base_z), (width, 1.5, 0.45), "interior", bevel=0.18))
    accent.append(cube("CushionInsert", (x, y + 0.05, base_z + 0.23), (width * 0.6, 1.15, 0.05), "accent", bevel=0.02))
    for bx in (-1, 1):
        dark.append(cube("CushionRoll", (x + bx * (width / 2 - 0.12), y + 0.05, base_z + 0.25), (0.22, 1.25, 0.14), "interior", bevel=0.06))
    pivot = Vector((x, y - 0.6, base_z + 0.1))

    def place(name, local, size, key, bevel):
        return cube(name, pivot + (rot @ Vector(local)), size, key, bevel=bevel, rot=rot)

    dark.append(place("Back", (0, 0, back_h / 2 + 0.05), (width, 0.38, back_h), "interior", 0.18))
    accent.append(place("BackInsert", (0, 0.2, back_h / 2 + 0.05), (width * 0.56, 0.05, back_h * 0.7), "accent", 0.02))
    for bx in (-1, 1):
        dark.append(place("Bolster", (bx * (width / 2 - 0.11), 0.2, back_h / 2), (0.22, 0.28, back_h * 0.8), "interior", 0.08))
    dark.append(place("Headrest", (0, 0.03, back_h + 0.42), (min(width, 0.9), 0.3, 0.5), "interior", 0.13))
    for px in (-0.2, 0.2):
        itrim.append(place("Post", (px, 0.0, back_h + 0.12), (0.06, 0.06, 0.32), "itrim", 0.02))


seat(DRV, -0.4, 1.5)
seat(-DRV, -0.4, 1.5)
rear_rot = Matrix.Rotation(math.radians(14), 4, "X")
rear_pivot = Vector((0, -3.3, 1.6))
dark.append(cube("RearCushion", (0, -2.75, 1.5), (4.3, 1.3, 0.45), "interior", bevel=0.18))
dark.append(cube("RearBack", rear_pivot + rear_rot @ Vector((0, 0, 0.8)), (4.3, 0.38, 1.6), "interior", bevel=0.18, rot=rear_rot))
for rx in (-1.1, 1.1):
    accent.append(cube("RearInsert", (rx, -2.72, 1.74), (1.3, 1.0, 0.05), "accent", bevel=0.02))
    accent.append(cube("RearBackInsert", rear_pivot + rear_rot @ Vector((rx, 0.2, 0.85)), (1.3, 0.05, 1.1), "accent", bevel=0.02, rot=rear_rot))
    dark.append(cube("RearHeadrest", rear_pivot + rear_rot @ Vector((rx, 0.03, 1.9)), (0.85, 0.28, 0.42), "interior", bevel=0.12, rot=rear_rot))
    for px in (-0.18, 0.18):
        itrim.append(cube("Post", rear_pivot + rear_rot @ Vector((rx + px, 0, 1.65)), (0.06, 0.06, 0.3), "itrim", bevel=0.02, rot=rear_rot))

# seatbelts hanging on the B-pillars, buckles beside the front seats
for s in (-1, 1):
    dark.append(beam("Belt", (s * 2.28, -0.78, 4.35), (s * 2.3, -0.82, 2.2), 0.04, 0.2, "interior", bevel=0.01))
    itrim.append(cube("BeltLatch", (s * 2.29, -0.84, 2.25), (0.06, 0.16, 0.22), "itrim", bevel=0.02))
    itrim.append(cube("Buckle", (s * 0.45, -0.5, 1.75), (0.08, 0.14, 0.22), "itrim", bevel=0.03))
join(pianos, "PianoBlack")

# floor, mats, door cards with armrests / handles / speakers
liner.append(cube("Floor", (0, -0.6, 1.05), (5.0, 8.6, 0.1), "liner"))
for mx, my in ((DRV, 0.75), (-DRV, 0.75), (0, -1.95)):
    dark.append(cube("Mat", (mx, my, 1.11), (1.3 if mx else 4.0, 1.0, 0.03), "screen", bevel=0.01))
for s in (-1, 1):
    x = s * (W2 - 0.62)
    dark.append(cube("DoorCard", (x, -0.6, 1.95), (0.1, 6.4, 1.7), "interior", bevel=0.04))
    for dy in (0.9, -2.2):
        accent.append(cube("DoorArmrest", (x - s * 0.12, dy, 2.35), (0.22, 1.5, 0.16), "accent", bevel=0.06))
        itrim.append(cube("DoorHandle", (x - s * 0.08, dy + 0.55, 2.62), (0.08, 0.3, 0.07), "itrim", bevel=0.02))
        dark.append(cylinder("Speaker", 0.2, 0.04, (x - s * 0.07, dy - 0.2, 1.5), "screen", verts=20, axis="X"))
        itrim.append(cube("WindowSwitch", (x - s * 0.16, dy - 0.3, 2.45), (0.1, 0.18, 0.04), "itrim", bevel=0.01))

# inner cabin shell: inward-facing copy of the cabin with the window openings cut out
# (Roblox draws one side only, so this is what you see as roof, pillars and frames from inside)
t = 0.12
inner = rbox("InnerCabin",
             [(-CAB_BOT["x"] + t, CAB_BOT["yr"] + t, CAB_Z0), (CAB_BOT["x"] - t, CAB_BOT["yr"] + t, CAB_Z0),
              (CAB_BOT["x"] - t, CAB_BOT["yf"] - t, CAB_Z0), (-CAB_BOT["x"] + t, CAB_BOT["yf"] - t, CAB_Z0)],
             [(-CAB_TOP["x"] + t, CAB_TOP["yr"] + t, CAB_Z1 - t), (CAB_TOP["x"] - t, CAB_TOP["yr"] + t, CAB_Z1 - t),
              (CAB_TOP["x"] - t, CAB_TOP["yf"] - t, CAB_Z1 - t), (-CAB_TOP["x"] + t, CAB_TOP["yf"] - t, CAB_Z1 - t)],
             "liner", CAB_BEVEL - 0.1, segments=4)
for (outline, origin, u, v, n) in WINDOWS:
    # The shell is a solid block, so a cutter leaves a closed pocket; tag the faces the cutter
    # adds (material transfer) and delete them so each window becomes a clean opening.
    cutter = plate_on("WindowCut", outline, origin, u, v, n, "needle", thick=1.2, lift=-0.6)
    mod = inner.modifiers.new("Window", "BOOLEAN")
    mod.operation, mod.solver, mod.object, mod.material_mode = "DIFFERENCE", "EXACT", cutter, "TRANSFER"
    apply_mod(inner, mod)
    bpy.data.objects.remove(cutter, do_unlink=True)
    tagged = {i for i, sl in enumerate(inner.material_slots) if sl.material and sl.material.name == "GaugeNeedles"}
    bm = bmesh.new()
    bm.from_mesh(inner.data)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index in tagged], context="FACES")
    bm.to_mesh(inner.data)
    bm.free()
set_mat(inner, "liner")
bm = bmesh.new()
bm.from_mesh(inner.data)
bm.normal_update()
bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.calc_center_median().z < 3.05], context="FACES")  # no floor
bmesh.ops.reverse_faces(bm, faces=bm.faces)                                                             # face inward
bm.to_mesh(inner.data)
bm.free()
smooth(inner, 40)
liner.append(inner)
cube("DomeLight", (0, -0.6, CAB_Z1 - 0.15), (0.5, 0.3, 0.04), "head", bevel=0.02).name = "DomeLight"
for vx in (DRV, -DRV):
    liner.append(cube("SunVisor", (vx, 0.3, CAB_Z1 - 0.2), (0.95, 0.42, 0.05), "liner", bevel=0.02))
dark.append(cube("RearViewMirror", (0, 0.75, 4.45), (0.8, 0.09, 0.26), "interior", bevel=0.08))
dark.append(beam("MirrorStem", (0, 0.78, 4.55), (0, 0.8, CAB_Z1 - 0.14), 0.06, 0.06, "interior"))

join(dark + gauges + [TUB_WALLS], "Interior")
join(accent, "InteriorAccent")
join(liner, "Headliner")
join(itrim, "InteriorTrim")

for name, loc in {"Marker_DriverSeat": (-1.25, -0.4, 1.75), "Marker_PassengerSeat": (1.25, -0.4, 1.75),
                  "Marker_RearSeat1": (-1.1, -2.75, 1.8), "Marker_RearSeat2": (1.1, -2.75, 1.8)}.items():
    cube(name, loc, (0.2, 0.2, 0.2), "interior")

# ----------------------------------------------------------------------------- wheels: chunky tyre, dished rim
for wid, (x, y) in {"FL": (-TRACK, AXLE), "FR": (TRACK, AXLE), "RL": (-TRACK, -AXLE), "RR": (TRACK, -AXLE)}.items():
    s = 1 if x > 0 else -1
    c = Vector((x, y, WR))
    h = WW / 2
    lathe(f"Wheel_{wid}", [(0.86, -h + 0.05), (1.05, -h), (1.24, -h + 0.06), (WR, -h + 0.22), (WR, h - 0.22),
                           (1.24, h - 0.06), (1.05, h), (0.86, h - 0.05)], c, s, "tire", segments=36)
    lathe(f"Wheel_{wid}_Rim", [(0.86, h - 0.18), (0.88, h - 0.04), (0.8, h - 0.02), (0.42, h - 0.12),
                               (0.3, h - 0.02), (0.0, h - 0.02), (0.0, h - 0.3), (0.84, h - 0.3)], c, s, "rim", segments=36)
    join([cylinder("Hole", 0.13, 0.06, (x + s * (h - 0.09), y + 0.6 * math.cos(a), WR + 0.6 * math.sin(a)), "barrel", verts=16)
          for a in (math.radians(90 + 72 * k) for k in range(5))], f"Wheel_{wid}_Barrel")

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
lo = [min((o.matrix_world @ Vector(cc))[i] for o in export_objs for cc in o.bound_box) for i in range(3)]
hi = [max((o.matrix_world @ Vector(cc))[i] for o in export_objs for cc in o.bound_box) for i in range(3)]
print(f"  size (studs): L {hi[1] - lo[1]:.2f}  W {hi[0] - lo[0]:.2f}  H {hi[2] - lo[2]:.2f}\n")

bpy.ops.object.select_all(action="DESELECT")
for o in export_objs:
    o.select_set(True)
bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, "PacerSedan.fbx"), use_selection=True, object_types={"MESH"},
                         axis_forward="-Z", axis_up="Y", apply_unit_scale=True, apply_scale_options="FBX_SCALE_NONE",
                         mesh_smooth_type="OFF", add_leaf_bones=False, bake_anim=False)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "PacerSedan.blend"))

# ----------------------------------------------------------------------------- preview renders
if RENDER:
    bpy.ops.mesh.primitive_plane_add(size=300, location=(0, 0, 0))
    bpy.context.active_object.data.materials.append(material("Ground", "#7B8088", rough=0.8))
    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    try:
        sky = world.node_tree.nodes.new("ShaderNodeTexSky")
        if hasattr(sky, "sun_disc"):
            sky.sun_disc = False
        world.node_tree.links.new(sky.outputs["Color"], bg.inputs["Color"])
        bg.inputs["Strength"].default_value = 0.07
    except Exception:
        bg.inputs["Color"].default_value = hexcol("#D0E4F3")
    sun = new_obj("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.data.energy = 4.0
    sun.data.angle = math.radians(5)
    sun.rotation_euler = (math.radians(50), 0, math.radians(32))
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 64
    scene.cycles.use_denoising = True
    scene.render.resolution_x, scene.render.resolution_y = 1280, 720
    views = [v.identifier for v in scene.view_settings.bl_rna.properties["view_transform"].enum_items]
    scene.view_settings.view_transform = "AgX" if "AgX" in views else "Filmic"
    cam = new_obj("Cam", bpy.data.cameras.new("Cam"))
    scene.camera = cam
    paint = M["paint"].node_tree.nodes["Principled BSDF"]

    def shoot(name, loc, target, lens=45, colour=None):
        if colour:
            paint.inputs["Base Color"].default_value = hexcol(colour)
        cam.location = loc
        cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        cam.data.lens = lens
        scene.render.filepath = os.path.join(OUT, f"PacerSedan_{name}.png")
        bpy.ops.render.render(write_still=True)
        print("rendered", name)

    def screen_image(name, path, center, w, h, extra=Matrix.Identity(4)):
        if not os.path.exists(path):
            return
        bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 0, 0))
        pl = bpy.context.active_object
        pl.name = name
        pl.scale = (w, h, 1)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        pl.matrix_world = Matrix.Translation(center) @ extra @ Matrix.Rotation(math.radians(90), 4, "X")
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        nt = mat.node_tree
        nt.nodes.remove(nt.nodes["Principled BSDF"])
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(path)
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs["Strength"].default_value = 1.4
        nt.links.new(tex.outputs["Color"], em.inputs["Color"])
        nt.links.new(em.outputs["Emission"], nt.nodes["Material Output"].inputs["Surface"])
        pl.data.materials.append(mat)

    prev = os.path.join(OUT, "preview")
    screen_image("GPSPreview", os.path.join(prev, "screen_gps.png"), DISPLAY["center"] + Vector((0, -0.045, 0)), 1.12, 0.56)
    screen_image("PhonePreview", os.path.join(prev, "screen_phone.png"), PHONE["center"] + PHONE_YAW @ Vector((0, -0.05, 0)), 0.29, 0.54, PHONE_YAW)

    shoot("front34", (9.0, 12.5, 3.4), (0, 0.3, 2.2), lens=40, colour="#ECE8E1")
    shoot("rear34", (-9.0, -12.5, 3.8), (0, -0.3, 2.2), lens=40)
    shoot("side", (19, 0, 2.7), (0, 0, 2.4), lens=50)
    shoot("front", (0, 21, 2.9), (0, 0, 2.3), lens=55)
    shoot("front34_amber", (9.0, 12.5, 3.4), (0, 0.3, 2.2), lens=40, colour="#F2A33A")
    shoot("front34_blue", (9.0, 12.5, 3.4), (0, 0.3, 2.2), lens=40, colour="#3A78A8")
    # Roblox keeps cabins readable with ambient light; approximate it with a soft roof fill light
    fill = new_obj("CabinFill", bpy.data.lights.new("CabinFill", "AREA"))
    fill.data.energy = 220
    fill.data.size = 3.0
    fill.data.color = (1.0, 0.96, 0.9)
    fill.location = (0, -0.6, CAB_Z1 - 0.35)
    for mat in bpy.data.materials:  # cockpit as Roblox draws it (back faces hidden)
        if not mat.use_nodes or "Principled BSDF" not in mat.node_tree.nodes:
            continue
        nt = mat.node_tree
        geo, transp, mix = nt.nodes.new("ShaderNodeNewGeometry"), nt.nodes.new("ShaderNodeBsdfTransparent"), nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(geo.outputs["Backfacing"], mix.inputs["Fac"])
        nt.links.new(nt.nodes["Principled BSDF"].outputs["BSDF"], mix.inputs[1])
        nt.links.new(transp.outputs["BSDF"], mix.inputs[2])
        nt.links.new(mix.outputs["Shader"], nt.nodes["Material Output"].inputs["Surface"])
    shoot("cockpit", (-1.3, -0.6, 4.25), (-1.1, 12, 3.4), lens=22, colour="#ECE8E1")
    shoot("interior", (1.05, -2.9, 4.35), (-0.6, 1.4, 3.0), lens=20)
    shoot("dash", (-0.3, -0.5, 3.75), (0.2, 1.2, 2.85), lens=26)
