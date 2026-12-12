"""
Surge Rush interior kit v3 — two original cabin styles fitted to any car's measured cabin.

  style="modern"  : floating driver display + centre screen in one black panel, chrome-framed vent strip and
                    button row, sweeping contrast panel across the passenger dash and doors, console with
                    aluminium gear selector / rotary knob / touchpad, pleated sport seats, ambient line.
  style="vintage" : painted dash with chrome strip and cream band, five round analog gauges, thin-rim wheel with
                    drilled chrome spokes, classic radio, toggle switches, louvred vents, diamond-quilted seats and
                    door panels, window cranks, tall chrome gear lever, chrome pedals. No screens: the phone (on a
                    clamp, facing straight back so its SurfaceGui lines up) is the only navigation.

Colours come from interior themes (InteriorThemes.lua in the game, interior_themes.json for previews).
Part names: Interior, InteriorAccent (upholstery), InteriorSecondary, InteriorTrim (chrome/aluminium),
PianoBlack, Carpet, AmbientLight, GaugeNeedles, GaugeFaces, DashScreen, ClusterScreen, PhoneScreen,
SteeringWheel (+ _Leather, _Chrome, _Piano, _Dark), DomeLight, Marker_*.
Front = +Y, left-hand drive (driver on -X), studs.
"""
import math
from dataclasses import dataclass

import bpy
import bmesh
from mathutils import Matrix, Vector


@dataclass
class Cabin:
    face_y: float
    dash_top: float
    dash_front_y: float
    floor_z: float
    half_belt: float
    half_door: float
    belt_z: float
    roof_z: float
    seat_y: float
    rear_seat_y: float
    b_pillar_y: float
    ws_top_y: float
    driver_x: float = -1.35
    doors: int = 4          # 2: coupe (one long door, quarter trim behind it)
    rear: bool = True       # False: two-seater, no rear bench
    ceiling: object = None  # (x, y) -> z of the headliner's underside; roof-hung parts hang from it
    belts: bool = True      # False: the caller lays the belts on the finished pillar trim itself


def ceil(c, x, y):
    """Underside of the headliner at (x, y): the roof dips toward the windshield, so roof_z is too high there."""
    return c.ceiling(x, y) if c.ceiling else c.roof_z


# ----------------------------------------------------------------------------- mesh helpers
def _activate(o):
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o


def _smooth(o, deg=40):
    bm = bmesh.new()
    bm.from_mesh(o.data)
    lim = math.radians(deg)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > lim:
            e.smooth = False
    bm.to_mesh(o.data)
    bm.free()


def _new(name, bm):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    return o


def cube(name, center, size, bevel=0.0, rot=None, segments=2):
    cx, cy, cz = center
    sx, sy, sz = (s / 2 for s in size)
    bm = bmesh.new()
    v = [bm.verts.new(p) for p in ((cx - sx, cy - sy, cz - sz), (cx + sx, cy - sy, cz - sz), (cx + sx, cy + sy, cz - sz), (cx - sx, cy + sy, cz - sz),
                                   (cx - sx, cy - sy, cz + sz), (cx + sx, cy - sy, cz + sz), (cx + sx, cy + sy, cz + sz), (cx - sx, cy + sy, cz + sz))]
    for f in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        bm.faces.new([v[i] for i in f])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    o = _new(name, bm)
    if bevel > 0.002:
        m = o.modifiers.new("Bevel", "BEVEL")
        m.width, m.segments, m.limit_method, m.use_clamp_overlap = bevel, (1 if bevel < 0.05 else segments), "NONE", True
        _activate(o)
        bpy.ops.object.modifier_apply(modifier=m.name)
    if rot is not None:
        c = Vector(center)
        o.data.transform(Matrix.Translation(c) @ rot @ Matrix.Translation(-c))
    _smooth(o)
    return o


def cylinder(name, r, depth, loc, axis="Y", verts=24):
    rot = {"X": (0, math.pi / 2, 0), "Y": (math.pi / 2, 0, 0), "Z": (0, 0, 0)}[axis]
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc, rotation=rot)
    o = bpy.context.active_object
    o.name = name
    _activate(o)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    _smooth(o)
    return o


def sphere(name, loc, scale, segs=16):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segs, ring_count=max(6, segs // 2), radius=1, location=loc)
    o = bpy.context.active_object
    o.name = name
    o.scale = scale
    _activate(o)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    _smooth(o, 80)
    return o


def torus(name, loc, R, r, rot, major=36, minor=10):
    bpy.ops.mesh.primitive_torus_add(major_radius=R, minor_radius=r, major_segments=major, minor_segments=minor, location=loc, rotation=rot)
    o = bpy.context.active_object
    o.name = name
    _activate(o)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    _smooth(o, 60)
    return o


def beam(name, a, b, w, h, bevel=0.03):
    a, b = Vector(a), Vector(b)
    o = cube(name, (0, 0, 0), (w, h, (b - a).length), bevel=bevel)
    o.data.transform(Matrix.Translation((a + b) / 2) @ (b - a).to_track_quat("Z", "Y").to_matrix().to_4x4())
    return o


def rounded_rect(w, h, r, seg=5):
    r = min(r, w / 2 - 1e-3, h / 2 - 1e-3)
    pts = []
    for cx, cy, a0 in ((w / 2 - r, h / 2 - r, 0), (-w / 2 + r, h / 2 - r, 90), (-w / 2 + r, -h / 2 + r, 180), (w / 2 - r, -h / 2 + r, 270)):
        for i in range(seg + 1):
            a = math.radians(a0 + 90 * i / seg)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def face_plate(name, cx, y, cz, w, h, r, lift, thick=0.03):
    """Rounded panel facing the driver (-Y)."""
    n = Vector((0, -1, 0))
    base = Vector((cx, y, cz)) + n * lift
    bm = bmesh.new()
    f = bm.faces.new([bm.verts.new(base + Vector((u, 0, v))) for (u, v) in rounded_rect(w, h, r)])
    ext = bmesh.ops.extrude_face_region(bm, geom=[f])
    bmesh.ops.translate(bm, verts=[e for e in ext["geom"] if isinstance(e, bmesh.types.BMVert)], vec=n * thick)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    o = _new(name, bm)
    _smooth(o, 30)
    return o


def join(objs, name):
    objs = [o for o in objs if o]
    if not objs:
        return None
    _activate(objs[0])
    for o in objs[1:]:
        o.select_set(True)
    bpy.ops.object.join()
    objs[0].name = objs[0].data.name = name
    return objs[0]


class Parts:
    """Collects pieces per colour group, joined into one named object each at the end."""

    def __init__(self):
        self.groups = {}

    def add(self, group, obj):
        self.groups.setdefault(group, []).append(obj)
        return obj

    def finish(self):
        for group, objs in self.groups.items():
            join(objs, group)


def diamond_grid(width, height, d):
    """Centres of a staggered diamond layout covering width x height (diamonds tile with thin seams)."""
    pts = []
    rows = int(height / (d / 2)) + 1
    cols = int(width / d) + 1
    for j in range(rows):
        off = (j % 2) * d / 2
        for i in range(cols):
            u = -width / 2 + off + i * d
            v = -height / 2 + j * d / 2
            if abs(u) <= width / 2 and abs(v) <= height / 2:
                pts.append((u, v))
    return pts


DIAMOND = 0.66   # diamond side as a fraction of the grid pitch (0.707 = touching): leaves thin seams


# ----------------------------------------------------------------------------- shared pieces
def round_gauge(P, center, r, ticks=10, face="GaugeFaces"):
    """Chrome bezel, face, tick marks, needle (vintage) — facing the driver."""
    P.add("InteriorTrim", cylinder("Bezel", r + 0.03, 0.05, center, verts=32))
    P.add(face, cylinder("Face", r, 0.055, center + Vector((0, -0.004, 0)), verts=32))
    for k in range(ticks):
        a = math.radians(-135 + 270 * k / (ticks - 1))
        p = center + Vector((math.sin(a) * r * 0.78, -0.035, math.cos(a) * r * 0.78))
        P.add("InteriorTrim", cube("Tick", p, (0.012, 0.008, r * 0.18), rot=Matrix.Rotation(-a, 4, "Y")))
    P.add("GaugeNeedles", cube("Needle", center + Vector((0.03, -0.04, 0.02)), (r * 0.75, 0.008, 0.012), rot=Matrix.Rotation(math.radians(40), 4, "Y")))
    P.add("InteriorTrim", cylinder("Cap", 0.022, 0.03, center + Vector((0, -0.045, 0)), verts=12))


def vent_strip(P, cx, cz, w, h, y):
    """Modern horizontal vent: chrome frame, dark opening, slats."""
    P.add("InteriorTrim", face_plate("VentFrame", cx, y, cz, w, h, 0.05, 0.0, 0.04))
    P.add("PianoBlack", face_plate("VentOpening", cx, y, cz, w - 0.06, h - 0.06, 0.04, 0.035, 0.02))
    for k in (-1, 0, 1):
        P.add("InteriorTrim", cube("Slat", (cx, y - 0.07, cz + k * (h - 0.08) / 3), (w - 0.1, 0.02, 0.018)))


def seat(P, c, x, y, width, style, back_h=1.85, recline=12, headrest=True):
    rot = Matrix.Rotation(math.radians(recline), 4, "X")
    bz = c.floor_z + 0.4
    P.add("Interior", cube("SeatBase", (x, y, bz - 0.12), (width - 0.06, 1.4, 0.26), bevel=0.08))
    P.add("InteriorAccent", cube("Cushion", (x, y, bz + 0.1), (width, 1.5, 0.26), bevel=0.12))
    pivot = Vector((x, y - 0.6, bz + 0.12))

    def place(group, name, local, size, bevel, extra=None):
        r = rot @ extra if extra is not None else rot
        P.add(group, cube(name, pivot + (rot @ Vector(local)), size, bevel=bevel, rot=r))

    place("InteriorAccent", "Back", (0, 0, back_h / 2 + 0.05), (width, 0.38, back_h), 0.18)
    place("Interior", "BackShell", (0, -0.04, back_h / 2 + 0.05), (width - 0.1, 0.36, back_h - 0.1), 0.15)
    for bx in (-1, 1):
        place("InteriorAccent", "Bolster", (bx * (width / 2 - 0.11), 0.2, back_h / 2), (0.24, 0.3, back_h * 0.8), 0.09)
        P.add("InteriorAccent", cube("CushionRoll", (x + bx * (width / 2 - 0.12), y + 0.05, bz + 0.27), (0.24, 1.3, 0.16), bevel=0.07))
    if style == "vintage":
        # diamond quilting on dark seams (cushion + back)
        P.add("InteriorSeam", cube("Seams", (x, y + 0.05, bz + 0.23), (width * 0.62, 1.15, 0.02)))
        d = 0.3
        for (u, v) in diamond_grid(width * 0.58, 1.1, d):
            P.add("InteriorAccent", cube("Diamond", (x + u, y + 0.05 + v, bz + 0.25), (d * DIAMOND, d * DIAMOND, 0.04),
                                         rot=Matrix.Rotation(math.radians(45), 4, "Z")))
        place("InteriorSeam", "Seams", (0, 0.2, back_h / 2 + 0.05), (width * 0.58, 0.02, back_h * 0.72), 0.0)
        for (u, v) in diamond_grid(width * 0.54, back_h * 0.68, d):
            place("InteriorAccent", "Diamond", (u, 0.215, back_h / 2 + 0.05 + v), (d * DIAMOND, 0.04, d * DIAMOND), 0.0,
                  extra=Matrix.Rotation(math.radians(45), 4, "Y"))
    else:
        # modern pleated (horizontal channels) inserts
        P.add("Interior", cube("Seams", (x, y + 0.05, bz + 0.23), (width * 0.6, 1.15, 0.02)))
        for j in range(5):
            P.add("InteriorAccent", cube("Pleat", (x, y - 0.42 + j * 0.235, bz + 0.25), (width * 0.58, 0.2, 0.045), bevel=0.02))
        place("Interior", "Seams", (0, 0.2, back_h / 2 + 0.05), (width * 0.56, 0.02, back_h * 0.7), 0.0)
        for j in range(6):
            place("InteriorAccent", "Pleat", (0, 0.215, 0.32 + j * back_h * 0.7 / 6 + back_h * 0.06), (width * 0.54, 0.045, back_h * 0.1), 0.02)
    if headrest:
        place("InteriorAccent", "Headrest", (0, 0.04, back_h + 0.42), (min(width, 0.92), 0.32, 0.5), 0.14)
        for px in (-0.2, 0.2):
            place("InteriorTrim", "Post", (px, 0, back_h + 0.12), (0.06, 0.06, 0.32), 0.02)


BACKING_CLEAR = 0.12


def _fit_x(c, x, ys, z, sides=(-1, 1)):
    """A kit box end that tucks into the body (the dash, the defroster; outer |x| = x) stops BACKING_CLEAR short of the
    body's inside face, measured at each y in ys at height z: inside the dark backing shell (0.1 in from the skin) that
    shows through the shut lines. Out to the skin, the defroster's end showed through the shut line at the A-pillar (Mareva, from outside)."""
    wx = getattr(c, "wall_x", None)
    for s_ in sides if wx else ():
        for y in ys:
            w = wx(s_, y, z)
            if w:
                x = min(x, w - BACKING_CLEAR)
    return x


def cabin_shell_bits(P, c, style):
    """Floor, firewall, parcel shelf, rear bench, belts, mirror, visors, markers (both styles)."""
    HB, HD = c.half_belt, c.half_door
    P.add("Carpet", cube("Firewall", (0, c.dash_front_y - 0.2, (c.floor_z + c.dash_top - 1.3) / 2), (2 * HD, 0.1, c.dash_top - 1.3 - c.floor_z)))
    back_y = (c.rear_seat_y - 1.4) if c.rear else (c.seat_y - 1.5)
    floor_len = c.dash_front_y - back_y
    P.add("Carpet", cube("Floor", (0, (c.dash_front_y + back_y) / 2, c.floor_z), (2 * HD, floor_len, 0.1)))
    if not c.rear:      # two-seater: carpeted bulkhead behind the seats
        P.add("Carpet", cube("Bulkhead", (0, back_y, (c.floor_z + c.belt_z) / 2), (2 * HD, 0.12, c.belt_z - c.floor_z)))
        P.add("Interior", cube("ParcelShelf", (0, back_y + 0.3, c.belt_z + 0.05), (2 * HB, 0.6, 0.08)))
    else:
        P.add("Interior", cube("ParcelShelf", (0, c.rear_seat_y - 1.6, c.belt_z + 0.05), (2 * HB, 1.3, 0.08)))
    _rear_bench(P, c, style, HB, HD)
    _belts_visors_markers(P, c, style, HB, HD)


def _rear_bench(P, c, style, HB, HD):
    if not c.rear:
        return
    # rear bench
    rr = Matrix.Rotation(math.radians(14), 4, "X")
    rp = Vector((0, c.rear_seat_y - 0.55, c.floor_z + 0.5))
    bw = 2 * HD - 0.3
    P.add("Interior", cube("RearBase", (0, c.rear_seat_y, c.floor_z + 0.3), (bw - 0.06, 1.2, 0.3), bevel=0.08))
    P.add("InteriorAccent", cube("RearCushion", (0, c.rear_seat_y, c.floor_z + 0.52), (bw, 1.3, 0.26), bevel=0.12))
    P.add("InteriorAccent", cube("RearBack", rp + rr @ Vector((0, 0, 0.8)), (bw, 0.38, 1.6), bevel=0.18, rot=rr))
    for rx in (-1.15, 1.15):
        if style == "vintage":
            P.add("InteriorSeam", cube("Seams", (rx, c.rear_seat_y + 0.03, c.floor_z + 0.66), (1.2, 0.95, 0.02)))
            for (u, v) in diamond_grid(1.15, 0.9, 0.3):
                P.add("InteriorAccent", cube("Diamond", (rx + u, c.rear_seat_y + 0.03 + v, c.floor_z + 0.68),
                                             (0.3 * DIAMOND, 0.3 * DIAMOND, 0.04), rot=Matrix.Rotation(math.radians(45), 4, "Z")))
        else:
            for j in range(4):
                P.add("InteriorAccent", cube("Pleat", (rx, c.rear_seat_y - 0.33 + j * 0.22, c.floor_z + 0.67), (1.15, 0.18, 0.045), bevel=0.02))
            P.add("InteriorAccent", cube("RearHeadrest", rp + rr @ Vector((rx, 0.03, 1.9)), (0.85, 0.28, 0.42), bevel=0.12, rot=rr))
            for px in (-0.18, 0.18):
                P.add("InteriorTrim", cube("Post", rp + rr @ Vector((rx + px, 0, 1.65)), (0.06, 0.06, 0.3), bevel=0.02, rot=rr))


def _belts_visors_markers(P, c, style, HB, HD):
    for s in ((-1, 1) if c.belts else ()):
        P.add("Interior", beam("Belt", (s * (HB - 0.15), c.b_pillar_y + 0.1, ceil(c, s * (HB - 0.15), c.b_pillar_y) - 0.25), (s * (HD - 0.2), c.b_pillar_y + 0.05, c.floor_z + 1.2), 0.04, 0.2, 0.01))
    for vx in (c.driver_x, -c.driver_x):
        P.add("Interior" if style == "modern" else "InteriorAccent",
              cube("SunVisor", (vx, c.ws_top_y - 0.5, ceil(c, vx, c.ws_top_y - 0.5) - 0.06), (0.95, 0.42, 0.06), bevel=0.025))
    markers = {"Marker_DriverSeat": (c.driver_x, c.seat_y, c.floor_z + 0.7), "Marker_PassengerSeat": (-c.driver_x, c.seat_y, c.floor_z + 0.7)}
    if c.rear:
        markers.update({"Marker_RearSeat1": (-1.15, c.rear_seat_y, c.floor_z + 0.75), "Marker_RearSeat2": (1.15, c.rear_seat_y, c.floor_z + 0.75)})
    # cockpit camera: the driver's eye, kept a hand's width under the headliner (avatars sit tall in real-scale cars)
    markers["Marker_Eye"] = (c.driver_x, c.seat_y - 0.1, min(c.floor_z + 0.7 + 2.45, ceil(c, c.driver_x, c.seat_y) - 0.55))
    for name, loc in markers.items():
        cube(name, loc, (0.2, 0.2, 0.2))


def door_spans(c):
    """(y0, y1, is_front) per side panel: front door, plus a rear door / quarter panel when there is a rear seat."""
    spans = [(c.b_pillar_y + 0.2, c.dash_front_y - 0.6, True)]
    if c.rear:
        spans.append((c.rear_seat_y - 1.1, c.b_pillar_y - 0.2, False))
    return spans


def phone_clamp(P, center, yaw_deg=0.0):
    """Phone in a clamp. Faces straight back (yaw 0) so its SurfaceGui lines up in Roblox."""
    yaw = Matrix.Rotation(math.radians(yaw_deg), 4, "Z")
    pieces = [("Interior", cube("Phone", center, (0.34, 0.05, 0.6), bevel=0.06))]
    screen = cube("PhoneScreen", center + Vector((0, -0.03, 0)), (0.29, 0.02, 0.52), bevel=0.02)
    for dx in (-0.19, 0.19):
        pieces.append(("InteriorTrim", cube("ClampGrip", center + Vector((dx, 0.01, 0.02)), (0.05, 0.1, 0.24), bevel=0.02)))
    pieces.append(("InteriorTrim", cube("ClampLedge", center + Vector((0, 0, -0.33)), (0.38, 0.11, 0.05), bevel=0.02)))
    pieces.append(("InteriorTrim", beam("ClampArm", center + Vector((0, 0.04, -0.05)), center + Vector((0, 0.24, -0.12)), 0.07, 0.07)))
    for _, o in pieces + [(None, screen)]:
        o.data.transform(Matrix.Translation(center) @ yaw @ Matrix.Translation(-center))
    for g, o in pieces:
        P.add(g, o)
    return screen


def steering_column(P, SW, TILT):
    col = Vector((0, math.sin(TILT), -math.cos(TILT)))
    P.add("Interior", beam("Column", SW + col * 0.12, SW + col * 0.9, 0.24, 0.24, 0.08))
    for sx in (-1, 1):
        root = SW + col * 0.32
        P.add("Interior", beam("Stalk", root + Vector((sx * 0.12, 0, 0)), root + Vector((sx * 0.45, -0.1, -0.04)), 0.05, 0.05, 0.02))


def pedals(P, c, style, x):
    for k, (dx, w, h) in enumerate(((-0.35, 0.22, 0.3), (0.0, 0.2, 0.26), (0.32, 0.18, 0.34)) if style == "vintage" else ((-0.2, 0.32, 0.26), (0.25, 0.18, 0.36))):
        p = Vector((x + dx, c.face_y + 0.55, c.floor_z + 0.35))
        P.add("InteriorTrim", cube("Pedal", p, (w, 0.04, h), bevel=0.02, rot=Matrix.Rotation(math.radians(-25), 4, "X")))
        if style == "vintage":
            for r in range(3):
                P.add("Interior", cube("PedalRubber", p + Vector((0, -0.025, -0.08 + r * 0.08)), (w - 0.04, 0.01, 0.025), rot=Matrix.Rotation(math.radians(-25), 4, "X")))


# ----------------------------------------------------------------------------- MODERN
def build_modern(c):
    P = Parts()
    DRV, FY, TOP, HB, HD = c.driver_x, c.face_y, c.dash_top, c.half_belt, c.half_door
    depth = c.dash_front_y - FY
    AMB_Z = TOP - 0.5

    # dash: soft upper shelf, contrast sweep on the passenger side, lower knee panel
    P.add("Interior", cube("UpperDash", (0, FY + depth / 2, TOP - 0.24), (2 * _fit_x(c, HB + 0.05, (FY + 0.1, FY + depth / 2, c.dash_front_y - 0.1), TOP - 0.1), depth, 0.48), bevel=0.2))
    P.add("InteriorSecondary", cube("Sweep", (HB / 2 + 0.35, FY - 0.03, TOP - 0.42), (HB - 0.6, 0.12, 0.24), bevel=0.06))
    P.add("InteriorTrim", cube("SweepLine", (HB / 2 + 0.35, FY - 0.1, TOP - 0.29), (HB - 0.7, 0.02, 0.02)))
    P.add("AmbientLight", cube("DashAmbient", (HB / 2 + 0.35, FY - 0.1, TOP - 0.555), (HB - 0.7, 0.02, 0.02)))
    P.add("Interior", cube("KneePanel", (0, FY + 0.3, TOP - 0.95), (2 * HB, 0.6, 0.62), bevel=0.15))
    # the slit between the knee panel's top and the dash's underside looked into the empty dash and out through the
    # bare source firewall (Starter). Closed just behind the knee panel, inside the dash: a taller firewall closed it
    # too, but is seen from outside through an empty engine bay, and the final cull then opened the footwell (Volta Q)
    P.add("Interior", cube("KneeBack", (0, FY + 0.55, TOP - 0.6), (2 * HB - 0.3, 0.1, 0.4)))

    # floating display: one black panel holding the driver display and the centre screen
    PANEL_Z = TOP + 0.02
    CX = 0.0                                   # centre screen, vents, buttons, bridge and console all on x = 0
    p_left, p_right = DRV - 0.6, CX + 0.68
    p_mid, p_w = (p_left + p_right) / 2, p_right - p_left
    P.add("PianoBlack", face_plate("DisplayPanel", p_mid, FY + 0.05, PANEL_Z, p_w, 0.46, 0.08, 0.0, 0.06))
    P.add("InteriorTrim", cube("PanelEdge", (p_mid, FY + 0.0, PANEL_Z - 0.245), (p_w - 0.1, 0.04, 0.02)))
    P.add("Interior", cube("PanelMount", (p_mid, FY + 0.25, PANEL_Z - 0.2), (p_w - 0.35, 0.3, 0.2), bevel=0.06))
    cluster = face_plate("ClusterScreen", DRV, FY + 0.05, PANEL_Z, 1.1, 0.38, 0.04, 0.065, 0.015)
    display = face_plate("DashScreen", CX, FY + 0.05, PANEL_Z, 1.25, 0.38, 0.04, 0.065, 0.015)

    # centre vent strip + button row (chrome framed), outer slim vents
    vent_strip(P, CX, TOP - 0.34, 1.25, 0.15, FY)
    P.add("PianoBlack", face_plate("ButtonRow", CX, FY, TOP - 0.55, 1.15, 0.14, 0.04, 0.0, 0.03))
    for k in range(7):
        P.add("InteriorTrim", face_plate("Button", CX + (k - 3) * 0.155, FY, TOP - 0.55, 0.11, 0.07, 0.025, 0.03, 0.015))
    for vx in (-(HB - 0.42), HB - 0.42):
        vent_strip(P, vx, TOP - 0.3, 0.55, 0.14, FY)

    # console: raised with aluminium sides, crystal-style gear selector, rotary knob, touchpad, cup lid, armrest
    cz_top = c.floor_z + 0.95
    P.add("Interior", cube("ConsoleBridge", (CX, FY - 0.12, (c.floor_z + TOP - 0.7) / 2), (0.95, 0.5, TOP - 0.7 - c.floor_z), bevel=0.12))
    con_len = (FY - 0.3) - (c.seat_y - 1.05)
    con_y = ((FY - 0.3) + (c.seat_y - 1.05)) / 2
    P.add("Interior", cube("Console", (0, con_y, c.floor_z + 0.47), (0.95, con_len, 0.95), bevel=0.14))
    P.add("PianoBlack", cube("ConsoleTop", (0, con_y + 0.2, cz_top + 0.01), (0.8, con_len - 1.1, 0.02), bevel=0.01))
    for s in (-1, 1):
        P.add("InteriorTrim", cube("ConsoleSide", (s * 0.485, con_y + 0.1, cz_top - 0.1), (0.02, con_len - 0.4, 0.12), bevel=0.01))
    gy = con_y + 0.75
    P.add("InteriorTrim", cube("GearBase", (0, gy, cz_top + 0.04), (0.3, 0.42, 0.06), bevel=0.03))
    P.add("InteriorTrim", cube("GearSelector", (0, gy, cz_top + 0.18), (0.14, 0.26, 0.24), bevel=0.06))
    P.add("PianoBlack", cube("GearTop", (0, gy, cz_top + 0.31), (0.1, 0.2, 0.02), bevel=0.01))
    P.add("InteriorTrim", cylinder("Rotary", 0.09, 0.07, (0, gy - 0.42, cz_top + 0.05), axis="Z", verts=24))
    P.add("PianoBlack", cylinder("RotaryTop", 0.07, 0.075, (0, gy - 0.42, cz_top + 0.055), axis="Z", verts=24))
    P.add("PianoBlack", cube("Touchpad", (0, gy - 0.72, cz_top + 0.03), (0.3, 0.22, 0.02), bevel=0.02))
    P.add("InteriorTrim", cylinder("CupLid", 0.12, 0.025, (0, gy + 0.45, cz_top + 0.03), axis="Z", verts=24))
    P.add("InteriorAccent", cube("Armrest", (0, c.seat_y - 0.55, cz_top + 0.12), (0.88, 1.15, 0.26), bevel=0.11))

    # doors: contrast sweep insert, ambient line, armrest, chrome pull, speaker, switches
    doors = door_spans(c)
    for s in (-1, 1):
        x = s * (HD - 0.05)
        for (y0, y1, front) in doors:
            L, yc = y1 - y0, (y0 + y1) / 2
            P.add("Interior", cube("DoorTop", (s * (HB - 0.02), yc, c.belt_z - 0.12), (0.14, L, 0.24), bevel=0.05))
            P.add("InteriorSecondary", cube("DoorSweep", (x - s * 0.05, yc, (AMB_Z + c.floor_z + 1.35) / 2), (0.08, L - 0.1, AMB_Z - c.floor_z - 1.4), bevel=0.03))
            P.add("AmbientLight", cube("DoorAmbient", (x - s * 0.12, yc, AMB_Z), (0.02, L - 0.2, 0.025)))
            P.add("InteriorAccent", cube("DoorArmrest", (x - s * 0.16, yc - 0.15, c.floor_z + 1.3), (0.3, L * 0.7, 0.2), bevel=0.08))
            P.add("PianoBlack", cube("SwitchPanel", (x - s * 0.24, yc + 0.25, c.floor_z + 1.41), (0.16, 0.5, 0.02), bevel=0.005))
            for k in range(2):
                P.add("InteriorTrim", cube("WindowSwitch", (x - s * 0.24, yc + 0.12 + k * 0.22, c.floor_z + 1.43), (0.08, 0.12, 0.03), bevel=0.01))
            P.add("InteriorTrim", cube("DoorPull", (x - s * 0.12, y1 - 0.45, c.belt_z - 0.4), (0.06, 0.42, 0.08), bevel=0.02))
            # low at each door's front: a rear door's back corner is cut by the wheel arch, and a speaker there was
            # squashed into the arch and showed through the gap above the tyre from outside (Trailo)
            sp = Vector((x - s * 0.07, y1 - 0.55, c.floor_z + 0.55))
            P.add("InteriorTrim", cylinder("SpeakerRing", 0.24, 0.04, sp, axis="X", verts=32))
            P.add("PianoBlack", cylinder("SpeakerMesh", 0.21, 0.045, sp + Vector((-s * 0.004, 0, 0)), axis="X", verts=32))
        P.add("InteriorTrim", cube("Buckle", (s * 0.52, c.seat_y - 0.1, c.floor_z + 0.75), (0.08, 0.14, 0.22), bevel=0.03))

    # steering wheel (sporty, touch pads)
    SW, TILT = Vector((DRV, FY - 0.36, TOP - 0.42)), math.radians(65)
    modern_wheel(P, SW, TILT)
    steering_column(P, SW, TILT)
    pedals(P, c, "modern", DRV)
    seat(P, c, DRV, c.seat_y, 1.5, "modern")
    seat(P, c, -DRV, c.seat_y, 1.5, "modern")
    cabin_shell_bits(P, c, "modern")

    # roof: overhead light console, frameless mirror
    oc = Vector((0, c.ws_top_y - 0.35, ceil(c, 0, c.ws_top_y - 0.35) - 0.06))
    P.add("Interior", cube("OverheadConsole", oc, (1.0, 0.7, 0.16), bevel=0.06))
    P.add("InteriorTrim", cube("OverheadFrame", oc + Vector((0, 0, -0.085)), (0.8, 0.5, 0.01), bevel=0.005))
    dome = cube("DomeLight", oc + Vector((0, 0, -0.095)), (0.6, 0.3, 0.01), bevel=0.004)
    P.add("InteriorTrim", cube("MirrorRim", oc + Vector((0, -0.24, -0.33)), (0.86, 0.06, 0.29), bevel=0.09))
    P.add("PianoBlack", cube("MirrorGlass", oc + Vector((0, -0.275, -0.33)), (0.8, 0.02, 0.24), bevel=0.07))
    P.add("Interior", beam("MirrorStem", oc + Vector((0, -0.22, -0.2)), oc + Vector((0, -0.2, -0.05)), 0.07, 0.07))

    phone = phone_clamp(P, Vector((-(HB - 0.42), FY - 0.3, TOP - 0.62)))
    P.finish()
    display.name, cluster.name, phone.name, dome.name = "DashScreen", "ClusterScreen", "PhoneScreen", "DomeLight"
    return {"display": (Vector((CX, FY - 0.03, PANEL_Z)), 1.2, 0.35), "cluster": (Vector((DRV, FY - 0.03, PANEL_Z)), 1.05, 0.35),
            "phone": (Vector((-(HB - 0.42), FY - 0.3, TOP - 0.62)), Matrix.Identity(4))}


def _revolve(name, prof, segs=32):
    """Closed solid of revolution about local Z from a profile [(r, z)], back to front; r == 0 ends in a point."""
    bm = bmesh.new()
    rings = []
    for r, z in prof:
        if r < 1e-6:
            rings.append([bm.verts.new((0, 0, z))])
            continue
        rings.append([bm.verts.new((r * math.cos(2 * math.pi * k / segs), r * math.sin(2 * math.pi * k / segs), z))
                      for k in range(segs)])
    for ra, rb in zip(rings, rings[1:]):
        for k in range(segs):
            if len(ra) == 1:
                bm.faces.new((ra[0], rb[(k + 1) % segs], rb[k]))
            elif len(rb) == 1:
                bm.faces.new((ra[k], ra[(k + 1) % segs], rb[0]))
            else:
                bm.faces.new((ra[k], ra[(k + 1) % segs], rb[(k + 1) % segs], rb[k]))
    for ring in (rings[0], rings[-1]):
        if len(ring) > 2:
            bm.faces.new(ring)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    o = _new(name, bm)
    _smooth(o, 50)
    return o


def _prism(name, pts, z0, z1, smooth=35, bevel=0.0):
    """Closed slab: the outline pts [(x, y)] (local wheel plane) from z0 (back) to z1 (front, toward the driver),
    its outline edges rounded by bevel."""
    bm = bmesh.new()
    lo = [bm.verts.new((x, y, z0)) for x, y in pts]
    hi = [bm.verts.new((x, y, z1)) for x, y in pts]
    bm.faces.new(lo)
    bm.faces.new(hi)
    n = len(pts)
    for k in range(n):
        bm.faces.new((lo[k], lo[(k + 1) % n], hi[(k + 1) % n], hi[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if bevel > 0:
        rims = [e for e in bm.edges if e.verts[0].co.z == e.verts[1].co.z]
        bmesh.ops.bevel(bm, geom=rims, offset=bevel, segments=2, affect="EDGES", profile=0.5, clamp_overlap=True)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    o = _new(name, bm)
    _smooth(o, smooth)
    return o


def _rr(cx, cy, w, h, r, seg=2):
    return [(cx + u, cy + v) for u, v in rounded_rect(w, h, r, seg)]


RIM_R, RIM_FLAT = 0.63, 0.54     # rim centre-line radius; the flat bottom sits this far below the centre


def _rim_point(a):
    """Rim centre line at angle a (radians, 0 = top, clockwise): a circle with a flat bottom (soft corners)."""
    x, y = RIM_R * math.sin(a), RIM_R * math.cos(a)
    k = 0.035
    t = (y + RIM_FLAT) / k
    return Vector((x, -RIM_FLAT + k * (t if t > 30 else math.log1p(math.exp(t))), 0))


def d_rim(name, a0, a1, steps, sides=12):
    """Tube along the flat-bottomed rim, oval (deeper toward the driver than across), with thumb rests at 10 and
    2 o'clock. Arcs of one rim share their end rings exactly, so leather and carbon meet without a gap."""
    bm = bmesh.new()
    rings = []
    for i in range(steps + 1):
        a = math.radians(a0 + (a1 - a0) * i / steps)
        p = _rim_point(a)
        t = (_rim_point(a + 1e-3) - _rim_point(a - 1e-3)).normalized()
        n = Vector((t.y, -t.x, 0))                       # in the wheel plane, outward
        g = sum(math.exp(-((math.degrees(a) - gg) / 13) ** 2) for gg in (-58, 58))
        w, d = 0.088 + 0.022 * g, 0.112 + 0.012 * g
        rings.append([bm.verts.new(p + w * math.cos(f) * n + d * math.sin(f) * Vector((0, 0, 1)))
                      for f in (2 * math.pi * j / sides for j in range(sides))])
    for ra, rb in zip(rings, rings[1:]):
        for j in range(sides):
            bm.faces.new((ra[j], ra[(j + 1) % sides], rb[(j + 1) % sides], rb[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    o = _new(name, bm)
    _smooth(o, 60)
    return o


def modern_wheel(P, SW, TILT):
    """Sport wheel: flat-bottomed rim (gloss carbon top and bottom, leather sides with thumb rests), a round leather
    horn pad with no logo and a double stitched seam, carbon spokes holding two button pods (keys and a knurled
    scroll roller each), a twin lower spoke and shift paddles. Local frame: wheel plane XY (+Y up), +Z toward the
    driver. The SteeringWheel part itself is symmetric about the column (pad + pods): Roblox centres a MeshPart on
    its bounds and the game turns the wheel about that centre."""
    to_world = Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X")

    def add(group, o):
        o.data.transform(to_world)
        return P.add(group, o)

    # rim: carbon 10-to-2, leather sides, carbon lower corners and flat bottom
    for g, a0, a1, n in (("SteeringWheel_Piano", -50, 50, 16), ("SteeringWheel_Dark", 50, 130, 14),
                         ("SteeringWheel_Piano", 130, 230, 22), ("SteeringWheel_Dark", 230, 310, 14)):
        add(g, d_rim("Rim", a0, a1, n))
    # horn pad: plain domed leather, no logo
    add("SteeringWheel", _revolve("HornPad", [(0.0, -0.02), (0.255, -0.02), (0.272, 0.01), (0.278, 0.04), (0.268, 0.068),
                                              (0.242, 0.086), (0.17, 0.1), (0.0, 0.106)], 36))
    # double stitched seam just inside the pad's shoulder (thread in the theme's wheel colour): one quad per stitch,
    # lying on the dome, facing the driver
    bm = bmesh.new()
    for rr_ in (0.214, 0.228):
        z = 0.1 - (rr_ - 0.17) * (0.014 / 0.072) + 0.002
        for k in range(36):
            a = 2 * math.pi * (k + 0.5 * (rr_ > 0.22)) / 36
            rad, tan = Vector((math.cos(a), math.sin(a), -0.19)), Vector((-math.sin(a), math.cos(a), 0))
            c0 = Vector((rr_ * math.cos(a), rr_ * math.sin(a), z))
            bm.faces.new([bm.verts.new(c0 + tan * du + rad * dv)
                          for du, dv in ((-0.008, 0.0022), (0.008, 0.0022), (0.008, -0.0022), (-0.008, -0.0022))])
    add("SteeringWheel_Leather", _new("Stitches", bm))
    # carbon surround the pad sits in, and the spokes it carries
    add("SteeringWheel_Piano", _revolve("HubRing", [(0.2, -0.075), (0.3, -0.075), (0.318, -0.045), (0.31, -0.005),
                                                    (0.285, 0.012), (0.2, 0.012)], 36))
    for sx in (-1, 1):
        # side spoke: a tapered carbon housing from the hub to the rim, the button pod set into its face
        out = [(sx * x, y) for x, y in ((0.27, 0.12), (0.4, 0.125), (0.55, 0.11), (0.575, 0.02), (0.56, -0.12),
                                        (0.44, -0.175), (0.3, -0.17), (0.26, -0.1))]
        add("SteeringWheel_Piano", _prism("SideSpoke", out if sx > 0 else out[::-1], -0.06, 0.035, 50, bevel=0.022))
        cx, cy = sx * 0.415, -0.02
        add("SteeringWheel", _prism("Pod", _rr(cx, cy, 0.2, 0.2, 0.04), 0.03, 0.046, 50, bevel=0.005))
        for dx in (-0.062, 0.062):                       # two pill keys and a square touch key between them
            add("SteeringWheel_Chrome", _prism("Key", _rr(cx + dx, cy + 0.058, 0.044, 0.022, 0.0105), 0.044, 0.056, 25))
        add("SteeringWheel_Chrome", _prism("TouchKey", _rr(cx, cy + 0.058, 0.04, 0.04, 0.012), 0.044, 0.054, 25))
        add("SteeringWheel", _prism("TouchKeyFace", _rr(cx, cy + 0.058, 0.026, 0.026, 0.007), 0.05, 0.057, 25))
        for dy, dx in ((0.005, -0.062), (0.005, 0.062)):  # small keys under the top row
            add("SteeringWheel_Chrome", _prism("Key", _rr(cx + dx, cy + dy, 0.03, 0.018, 0.008), 0.044, 0.053, 25))
        add("SteeringWheel_Chrome", _prism("Slider", _rr(cx, cy - 0.05, 0.16, 0.014, 0.006), 0.044, 0.05, 25))
        roller = cylinder("Roller", 0.017, 0.045, (0, 0, 0), axis="X", verts=10)
        roller.data.transform(Matrix.Translation((cx, cy - 0.05, 0.064)))   # (cylinder() keeps loc on the object)
        for f in roller.data.polygons:                   # knurled: faceted, not smooth
            f.use_smooth = False
        add("SteeringWheel_Chrome", roller)
        for dx in (-0.055, 0.055):
            add("SteeringWheel_Chrome", _prism("Key", _rr(cx + dx, cy - 0.082, 0.032, 0.016, 0.007), 0.044, 0.052, 25))
        # shift paddle behind the spoke
        pad = [(sx * x, y) for x, y in ((0.45, 0.06), (0.62, 0.1), (0.72, 0.02), (0.7, -0.12), (0.5, -0.08))]
        add("SteeringWheel_Piano", _prism("Paddle", pad if sx > 0 else pad[::-1], -0.16, -0.14, 30))
        add("SteeringWheel_Piano", beam("PaddleArm", (sx * 0.4, -0.02, -0.07), (sx * 0.5, -0.01, -0.15), 0.05, 0.03, 0.01))
        # twin lower spoke
        add("SteeringWheel_Piano", beam("LowerSpoke", (sx * 0.08, -0.24, -0.01), (sx * 0.15, -RIM_FLAT + 0.02, -0.01),
                                        0.1, 0.05, 0.02))
    # blank plate between the lower spokes (no logo), with a chrome edge
    add("SteeringWheel_Piano", _prism("LowerPlate", _rr(0, -RIM_FLAT + 0.07, 0.23, 0.075, 0.02), -0.04, 0.025, 25))
    add("SteeringWheel_Chrome", _prism("PlateEdge", _rr(0, -RIM_FLAT + 0.1, 0.17, 0.008, 0.004), 0.02, 0.028, 25))


def rim_arc(name, to_world, a0, a1, steps, R=0.63, base_r=0.115, grips=(-62, 62)):
    """Tube along the wheel rim (0 deg = top, clockwise), thicker at the thumb grips."""
    bm = bmesh.new()
    rings = []
    for i in range(steps + 1):
        a = math.radians(a0 + (a1 - a0) * i / steps)
        g = sum(math.exp(-((math.degrees(a) - gg) / 14) ** 2) for gg in grips)
        r = base_r + 0.03 * g
        p = Vector((R * math.sin(a), R * math.cos(a), 0))
        n = Vector((math.sin(a), math.cos(a), 0))
        rings.append([bm.verts.new(p + r * (math.cos(f) * n + math.sin(f) * Vector((0, 0, 1)))) for f in (2 * math.pi * j / 12 for j in range(12))])
    for ra, rb in zip(rings, rings[1:]):
        for j in range(12):
            bm.faces.new((ra[j], ra[(j + 1) % 12], rb[(j + 1) % 12], rb[j]))
    if abs((a1 - a0) - 360) > 1e-3:
        for ring in (rings[0], rings[-1]):
            bm.faces.new(ring)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    o = _new(name, bm)
    o.data.transform(to_world)
    _smooth(o, 60)
    return o


# ----------------------------------------------------------------------------- VINTAGE
def build_vintage(c):
    P = Parts()
    DRV, FY, TOP, HB, HD = c.driver_x, c.face_y, c.dash_top, c.half_belt, c.half_door
    depth = c.dash_front_y - FY

    # painted dash with a padded top roll, full-width chrome strip and a cream band on the passenger side
    P.add("Interior", cube("DashBody", (0, FY + depth / 2, TOP - 0.42), (2 * _fit_x(c, HB + 0.05, (FY + 0.1, FY + depth / 2, c.dash_front_y - 0.1), TOP - 0.1), depth, 0.84), bevel=0.12))
    P.add("InteriorAccent", cube("DashPad", (0, FY + 0.22, TOP - 0.02), (2 * HB, 0.5, 0.16), bevel=0.08))
    P.add("InteriorTrim", cube("ChromeStrip", (0, FY - 0.02, TOP - 0.56), (2 * HB - 0.1, 0.04, 0.05), bevel=0.015))
    P.add("InteriorSecondary", cube("CreamBand", (HB / 2 + 0.25, FY - 0.01, TOP - 0.38), (HB - 0.4, 0.04, 0.26), bevel=0.02))
    P.add("InteriorTrim", cube("BandEdge", (HB / 2 + 0.25, FY - 0.035, TOP - 0.24), (HB - 0.4, 0.02, 0.015)))

    # gauge panel: five round analog gauges in chrome bezels (big speedo + rev counter in the middle)
    P.add("InteriorTrim", face_plate("GaugePanel", DRV, FY, TOP - 0.3, 1.75, 0.5, 0.08, 0.0, 0.03))
    P.add("Interior", face_plate("GaugeRecess", DRV, FY, TOP - 0.3, 1.68, 0.44, 0.06, 0.02, 0.01))
    for gx, r in ((-0.68, 0.12), (-0.37, 0.15), (0.0, 0.19), (0.37, 0.15), (0.68, 0.12)):
        round_gauge(P, Vector((DRV + gx, FY - 0.04, TOP - 0.3)), r, ticks=10 if r > 0.14 else 6)

    # toggle switches + ivory pull knobs under the gauges
    for k in range(6):
        x = DRV - 0.5 + k * 0.2
        P.add("InteriorTrim", cylinder("ToggleBase", 0.03, 0.03, (x, FY - 0.04, TOP - 0.7), verts=12))
        P.add("InteriorTrim", beam("Toggle", (x, FY - 0.05, TOP - 0.7), (x, FY - 0.15, TOP - 0.66), 0.018, 0.018, 0.005))
    for x in (DRV + 0.65, DRV + 0.85):
        P.add("InteriorSecondary", sphere("PullKnob", (x, FY - 0.08, TOP - 0.7), (0.045, 0.045, 0.045), 12))

    # classic radio in the centre: chrome face, glowing dial, two knobs, five push buttons
    rc = Vector((0.15, FY - 0.03, TOP - 0.36))
    P.add("InteriorTrim", face_plate("RadioFace", rc.x, FY, rc.z, 0.95, 0.3, 0.04, 0.0, 0.04))
    P.add("GaugeNeedles", face_plate("RadioDial", rc.x, FY, rc.z + 0.05, 0.5, 0.09, 0.02, 0.04, 0.01))
    for dx in (-0.36, 0.36):
        P.add("InteriorSecondary", cylinder("RadioKnob", 0.05, 0.08, (rc.x + dx, FY - 0.09, rc.z), verts=16))
    for k in range(5):
        P.add("InteriorSecondary", cube("PushButton", (rc.x - 0.2 + k * 0.1, FY - 0.07, rc.z - 0.08), (0.07, 0.05, 0.05), bevel=0.01))
    P.add("InteriorTrim", cube("Ashtray", (0.15, FY - 0.025, TOP - 0.72), (0.4, 0.04, 0.1), bevel=0.02))

    # louvred vents at both ends (diagonal fins), glovebox with chrome button
    for vx in (-(HB - 0.35), HB - 0.35):
        P.add("Interior", face_plate("VentBox", vx, FY, TOP - 0.3, 0.44, 0.32, 0.04, 0.0, 0.03))
        for k in range(5):
            P.add("InteriorTrim", cube("Louvre", (vx - 0.16 + k * 0.08, FY - 0.05, TOP - 0.3), (0.025, 0.05, 0.28),
                                       rot=Matrix.Rotation(math.radians(20), 4, "Y")))
    P.add("InteriorSecondary", face_plate("GloveLid", HB / 2 + 0.25, FY, TOP - 0.38, HB - 0.6, 0.22, 0.04, 0.025, 0.01))
    P.add("InteriorTrim", cylinder("GloveButton", 0.035, 0.04, (HB / 2 + 0.25, FY - 0.07, TOP - 0.38), verts=12))

    # transmission tunnel, tall chrome gear lever with ball knob and boot, handbrake
    P.add("Carpet", cube("Tunnel", (0, (FY + c.seat_y - 1.0) / 2, c.floor_z + 0.18), (0.75, FY - c.seat_y + 0.6, 0.36), bevel=0.15))
    gp = Vector((0, FY - 0.7, c.floor_z + 0.36))
    P.add("Interior", cylinder("Boot", 0.13, 0.12, gp + Vector((0, 0, 0.04)), axis="Z", verts=16))
    P.add("InteriorTrim", beam("GearStick", gp, gp + Vector((0, -0.12, 0.85)), 0.035, 0.035, 0.01))
    P.add("InteriorSecondary", sphere("GearKnob", gp + Vector((0, -0.13, 0.9)), (0.08, 0.08, 0.08), 16))
    P.add("InteriorTrim", beam("Handbrake", (0, c.seat_y - 0.2, c.floor_z + 0.4), (0, c.seat_y - 0.7, c.floor_z + 0.62), 0.06, 0.05, 0.02))

    # doors: diamond-quilted panels, chrome lever handle, window crank with ivory knob, armrest pull, speaker
    doors = door_spans(c)
    for s in (-1, 1):
        x = s * (HD - 0.05)
        for (y0, y1, front) in doors:
            L, yc = y1 - y0, (y0 + y1) / 2
            P.add("Interior", cube("DoorTop", (s * (HB - 0.02), yc, c.belt_z - 0.12), (0.14, L, 0.24), bevel=0.05))
            P.add("InteriorTrim", cube("DoorChrome", (s * (HB - 0.1), yc, c.belt_z - 0.25), (0.02, L - 0.1, 0.03)))
            d = 0.34
            pw, ph = L - 0.5, 1.2
            P.add("InteriorSeam", cube("DoorSeams", (x - s * 0.04, yc, c.floor_z + 1.2), (0.02, pw + 0.1, ph + 0.1)))
            for (u, v) in diamond_grid(pw, ph, d):
                P.add("InteriorAccent", cube("DoorDiamond", (x - s * 0.06, yc + u, c.floor_z + 1.2 + v),
                                             (0.04, d * DIAMOND, d * DIAMOND), rot=Matrix.Rotation(math.radians(45), 4, "X")))
            P.add("InteriorAccent", cube("DoorArmrest", (x - s * 0.16, yc - 0.15, c.floor_z + 1.72), (0.26, L * 0.55, 0.16), bevel=0.07))
            P.add("InteriorTrim", beam("DoorLever", (x - s * 0.1, y1 - 0.4, c.belt_z - 0.42), (x - s * 0.14, y1 - 0.75, c.belt_z - 0.45), 0.04, 0.06, 0.015))
            ck = Vector((x - s * 0.09, yc + 0.2, c.floor_z + 1.45))
            P.add("InteriorTrim", cylinder("CrankHub", 0.06, 0.05, ck, axis="X", verts=16))
            P.add("InteriorTrim", beam("CrankArm", ck, ck + Vector((-s * 0.04, -0.22, -0.12)), 0.03, 0.04, 0.01))
            P.add("InteriorSecondary", sphere("CrankKnob", ck + Vector((-s * 0.09, -0.24, -0.13)), (0.04, 0.04, 0.06), 12))
            sp = Vector((x - s * 0.07, y1 - 0.55 if front else y0 + 0.5, c.floor_z + 0.45))
            P.add("InteriorTrim", cylinder("SpeakerRing", 0.2, 0.04, sp, axis="X", verts=32))
            P.add("Interior", cylinder("SpeakerFace", 0.18, 0.045, sp + Vector((-s * 0.004, 0, 0)), axis="X", verts=32))
            for rr_ in (0.14, 0.09, 0.04):
                P.add("InteriorTrim", torus("SpeakerRing", sp + Vector((-s * 0.03, 0, 0)), rr_, 0.006, (0, math.pi / 2, 0), major=24, minor=4))

    # thin-rim wheel with three drilled chrome spokes and a chrome horn button
    SW, TILT = Vector((DRV, FY - 0.4, TOP - 0.38)), math.radians(65)
    to_world = Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X")
    rim_arc("SteeringWheel_Leather", to_world, 0, 360, 56, R=0.7, base_r=0.045, grips=())

    def local(o):
        o.data.transform(to_world)
        return o

    hub = [local(cylinder("Hub", 0.14, 0.05, (0, 0, -0.01), axis="Z", verts=28))]
    P.add("SteeringWheel_Chrome", local(cylinder("CentreDisc", 0.12, 0.02, (0, 0, 0.02), axis="Z", verts=28)))   # flat
    for ang in (90, 270, 180):
        a = math.radians(ang)
        spoke = cube("Spoke", (0, 0, 0), (0.56, 0.09, 0.018), bevel=0.008)
        spoke.data.transform(Matrix.Rotation(-a + math.radians(90), 4, "Z") @ Matrix.Translation((0.38, 0, 0.0)))
        P.add("SteeringWheel_Chrome", local(spoke))
        for hx in (0.28, 0.45):
            hole = cylinder("Hole", 0.022, 0.025, (0, 0, 0), axis="Z", verts=12)
            hole.data.transform(Matrix.Rotation(-a + math.radians(90), 4, "Z") @ Matrix.Translation((hx, 0, 0.0)))
            P.add("SteeringWheel_Dark", local(hole))
    join(hub, "SteeringWheel")
    steering_column(P, SW, TILT)
    pedals(P, c, "vintage", DRV)

    seat(P, c, DRV, c.seat_y, 1.5, "vintage", back_h=2.0, headrest=False)
    seat(P, c, -DRV, c.seat_y, 1.5, "vintage", back_h=2.0, headrest=False)
    cabin_shell_bits(P, c, "vintage")

    # roof: chrome-framed mirror, small dome lamp
    oc = Vector((0, c.ws_top_y - 0.35, ceil(c, 0, c.ws_top_y - 0.35) - 0.06))
    P.add("InteriorTrim", cube("MirrorFrame", oc + Vector((0, -0.24, -0.3)), (0.84, 0.06, 0.27), bevel=0.06))
    P.add("PianoBlack", cube("MirrorGlass", oc + Vector((0, -0.275, -0.3)), (0.78, 0.02, 0.21), bevel=0.05))
    P.add("InteriorTrim", beam("MirrorStem", oc + Vector((0, -0.22, -0.18)), oc + Vector((0, -0.2, 0.06)), 0.05, 0.05))
    dome = cylinder("DomeLight", 0.16, 0.03, (0, c.seat_y - 0.8, ceil(c, 0, c.seat_y - 0.8) - 0.02), axis="Z", verts=20)
    P.add("InteriorTrim", torus("DomeRim", (0, c.seat_y - 0.8, ceil(c, 0, c.seat_y - 0.8) - 0.035), 0.17, 0.012, (0, 0, 0), major=24, minor=5))

    # the phone is the only navigation: clamp it right of the gauges, facing straight back
    phone_pos = Vector((-0.28, FY - 0.32, TOP - 0.16))
    phone = phone_clamp(P, phone_pos)
    P.finish()
    phone.name, dome.name = "PhoneScreen", "DomeLight"
    return {"phone": (phone_pos, Matrix.Identity(4))}


def build(c: Cabin, style="modern"):
    return build_vintage(c) if style == "vintage" else build_modern(c)
