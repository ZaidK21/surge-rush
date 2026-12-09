"""
Surge Rush interior kit — builds a detailed cockpit fitted to any car's measured cabin.

    import interior_kit
    interior_kit.build(Cabin(...), material_lookup)

Creates objects named for VehicleFactory: Interior, InteriorAccent, InteriorTrim, PianoBlack, GaugeNeedles,
HazardButton, DashScreen, PhoneScreen, SteeringWheel, Marker_DriverSeat/PassengerSeat/RearSeat1/2.
Front = +Y, left-hand drive (driver on -X), units = studs.
"""
import math
from dataclasses import dataclass

import bpy
import bmesh
from mathutils import Matrix, Vector


@dataclass
class Cabin:
    face_y: float        # dashboard face (toward the driver)
    dash_top: float      # dashboard top z
    dash_front_y: float  # dashboard front edge (just under the windshield base)
    floor_z: float       # cabin floor
    half_belt: float     # inner half width at the window line
    half_door: float     # inner half width at door-card height
    belt_z: float        # window line
    roof_z: float        # inside of the roof
    seat_y: float        # front seat cushion centre
    rear_seat_y: float   # rear bench cushion centre
    b_pillar_y: float
    ws_top_y: float      # windshield top (for mirror / visors)
    driver_x: float = -1.35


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
    """Rounded panel on a plane facing the driver (-Y)."""
    normal = Vector((0, -1, 0))
    base = Vector((cx, y, cz)) + normal * lift
    bm = bmesh.new()
    f = bm.faces.new([bm.verts.new(base + Vector((u, 0, v))) for (u, v) in rounded_rect(w, h, r)])
    ext = bmesh.ops.extrude_face_region(bm, geom=[f])
    bmesh.ops.translate(bm, verts=[e for e in ext["geom"] if isinstance(e, bmesh.types.BMVert)], vec=normal * thick)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    o = _new(name, bm)
    _smooth(o, 30)
    return o


def join(objs, name):
    objs = [o for o in objs if o]
    _activate(objs[0])
    for o in objs[1:]:
        o.select_set(True)
    bpy.ops.object.join()
    objs[0].name = objs[0].data.name = name
    return objs[0]


def build(c: Cabin):
    dark, accent, itrim, pianos, needles, gauges, carpet = [], [], [], [], [], [], []
    DRV, FY, TOP = c.driver_x, c.face_y, c.dash_top
    CS_X = 0.15

    # dashboard reaching the windshield base, tan band, binnacle
    depth = c.dash_front_y - FY
    dark.append(cube("Dash", (0, FY + depth / 2, TOP - 0.37), (2 * c.half_belt + 0.1, depth, 0.74), bevel=0.25))
    accent.append(cube("DashBand", (0, FY - 0.02, TOP - 0.44), (2 * c.half_belt - 0.2, 0.05, 0.14), bevel=0.02))
    dark.append(cube("Binnacle", (DRV, FY + 0.125, TOP + 0.05), (1.25, 0.5, 0.22), bevel=0.1))

    def vent(cx, cz, w=0.46, h=0.2):
        itrim.append(face_plate("VentBezel", cx, FY, cz, w, h, 0.07, 0.0, 0.04))
        pianos.append(face_plate("VentOpening", cx, FY, cz, w - 0.07, h - 0.07, 0.05, 0.035, 0.02))
        for k in (-1, 0, 1):
            itrim.append(cube("VentSlat", (cx, FY - 0.07, cz + k * (h - 0.09) / 3), (w - 0.12, 0.025, 0.022)))

    vent(-(c.half_belt - 0.4), TOP - 0.24)
    vent(c.half_belt - 0.4, TOP - 0.24)
    vent(CS_X - 0.34, TOP - 0.64, 0.4, 0.16)
    vent(CS_X + 0.34, TOP - 0.64, 0.4, 0.16)

    for gx in (DRV - 0.3, DRV + 0.3):
        itrim.append(cylinder("GaugeRing", 0.2, 0.04, (gx, FY - 0.02, TOP - 0.2), verts=28))
        gauges.append(cylinder("GaugeFace", 0.17, 0.04, (gx, FY - 0.04, TOP - 0.2), verts=28))
        needles.append(cube("Needle", (gx + 0.05, FY - 0.07, TOP - 0.17), (0.13, 0.02, 0.022), rot=Matrix.Rotation(math.radians(30), 4, "Y")))

    display = cube("DashScreen", (CS_X, FY - 0.055, TOP - 0.22), (1.2, 0.07, 0.6), bevel=0.04)
    itrim.append(cube("DisplayFrame", (CS_X, FY - 0.025, TOP - 0.22), (1.28, 0.05, 0.68), bevel=0.05))

    STACK_Y = FY - 0.335
    dark.append(cube("CenterStack", (CS_X, FY - 0.135, TOP - 1.22), (1.05, 0.4, 0.95), bevel=0.1))
    pianos.append(face_plate("ClimatePanel", CS_X, STACK_Y, TOP - 1.1, 0.95, 0.6, 0.08, 0.005, 0.02))
    for dx in (-0.3, 0.3):
        itrim.append(cylinder("DialRing", 0.12, 0.06, (CS_X + dx, STACK_Y - 0.04, TOP - 1.0)))
        dark.append(cylinder("DialCap", 0.095, 0.08, (CS_X + dx, STACK_Y - 0.06, TOP - 1.0)))
        needles.append(cube("DialMark", (CS_X + dx, STACK_Y - 0.105, TOP - 0.93), (0.022, 0.01, 0.05)))
    face_plate("HazardButton", CS_X, STACK_Y, TOP - 0.98, 0.15, 0.12, 0.03, 0.03, 0.03)
    for i in range(5):
        bx = CS_X + (i - 2) * 0.17
        itrim.append(face_plate("ModeButton", bx, STACK_Y, TOP - 1.27, 0.13, 0.07, 0.03, 0.025, 0.025))
        if i in (1, 3):
            needles.append(cube("ModeLED", (bx, STACK_Y - 0.06, TOP - 1.22), (0.04, 0.01, 0.015)))

    # phone in a short cradle, passenger side of the screen, angled to the driver
    yaw = Matrix.Rotation(math.radians(-20), 4, "Z")
    pc = Vector((1.08, FY - 0.155, TOP - 0.25))
    phone = [cube("Phone", pc, (0.36, 0.05, 0.64), bevel=0.06)]
    screen = cube("PhoneScreen", pc + Vector((0, -0.03, 0)), (0.31, 0.02, 0.56), bevel=0.02)
    for dx in (-0.2, 0.2):
        phone.append(cube("CradleGrip", pc + Vector((dx, 0.01, 0.02)), (0.05, 0.1, 0.26), bevel=0.02))
    phone.append(cube("CradleLedge", pc + Vector((0, 0, -0.35)), (0.4, 0.11, 0.05), bevel=0.02))
    phone.append(beam("CradleArm", pc + Vector((0, 0.04, -0.1)), pc + Vector((0, 0.2, -0.12)), 0.08, 0.08))
    for o in phone + [screen]:
        o.data.transform(Matrix.Translation(pc) @ yaw @ Matrix.Translation(-pc))
    dark.append(phone[0])
    itrim += phone[1:]

    itrim.append(cube("GloveHandle", (1.55, FY - 0.03, TOP - 0.56), (0.32, 0.05, 0.06), bevel=0.02))
    pianos.append(face_plate("GloveSeam", 1.55, FY, TOP - 0.57, 1.1, 0.34, 0.08, 0.002, 0.01))

    # firewall + floor + rear bulkhead (the body is open underneath)
    carpet.append(cube("Firewall", (0, FY + depth - 0.2, (c.floor_z + TOP - 0.74) / 2), (2 * c.half_door, 0.1, TOP - 0.74 - c.floor_z)))
    floor_len = (FY + depth) - (c.rear_seat_y - 1.4)
    carpet.append(cube("Floor", (0, (FY + depth + c.rear_seat_y - 1.4) / 2, c.floor_z), (2 * c.half_door, floor_len, 0.1)))

    # console
    dark.append(cube("Console", (0, c.seat_y + 0.2, c.floor_z + 0.45), (0.85, 2.7, 0.6), bevel=0.12))
    itrim.append(cylinder("GearStalk", 0.04, 0.35, (0, c.seat_y + 0.95, c.floor_z + 0.9), axis="Z", verts=12))
    bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=8, radius=0.11, location=(0, c.seat_y + 0.95, c.floor_z + 1.1))
    knob = bpy.context.active_object
    _smooth(knob, 80)
    dark.append(knob)
    for cy in (0.45, 0.15):
        pianos.append(cylinder("CupHolder", 0.11, 0.02, (0, c.seat_y + cy, c.floor_z + 0.76), axis="Z", verts=20))
    accent.append(cube("Armrest", (0, c.seat_y - 0.65, c.floor_z + 0.85), (0.8, 1.0, 0.25), bevel=0.1))

    # steering wheel (25 degree column tilt: VehicleFactory relies on this)
    SW, TILT = Vector((DRV, FY - 0.305, TOP - 0.3)), math.radians(65)
    bpy.ops.mesh.primitive_torus_add(major_radius=0.62, minor_radius=0.1, major_segments=36, minor_segments=10, location=SW, rotation=(TILT, 0, 0))
    sw = [bpy.context.active_object]
    pad = cylinder("Pad", 0.27, 0.18, (0, 0, 0), axis="Z")
    pad.data.transform(Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X"))
    sw.append(pad)
    for ang in (0, 180, 270):
        sp = cube("Spoke", (0, 0, 0), (0.42, 0.08, 0.15))
        sp.data.transform(Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X") @ Matrix.Rotation(math.radians(ang), 4, "Z") @ Matrix.Translation((0.38, 0, 0)))
        sw.append(sp)
    wheel = join(sw, "SteeringWheel")
    _smooth(wheel, 45)
    col = Vector((0, math.sin(TILT), -math.cos(TILT)))
    dark.append(beam("Column", SW + col * 0.12, SW + col * 0.85, 0.22, 0.22, 0.08))
    for sx in (-1, 1):
        root = SW + col * 0.3
        dark.append(beam("Stalk", root + Vector((sx * 0.1, 0, 0)), root + Vector((sx * 0.42, -0.08, -0.04)), 0.05, 0.05, 0.02))

    # seats
    def seat(x, y, width, back_h=1.85, recline=12):
        rot = Matrix.Rotation(math.radians(recline), 4, "X")
        bz = c.floor_z + 0.4
        dark.append(cube("Cushion", (x, y, bz), (width, 1.5, 0.45), bevel=0.18))
        accent.append(cube("CushionInsert", (x, y + 0.05, bz + 0.23), (width * 0.6, 1.15, 0.05), bevel=0.02))
        for bx in (-1, 1):
            dark.append(cube("CushionRoll", (x + bx * (width / 2 - 0.12), y + 0.05, bz + 0.25), (0.22, 1.25, 0.14), bevel=0.06))
        pivot = Vector((x, y - 0.6, bz + 0.1))

        def place(name, local, size, bevel):
            return cube(name, pivot + (rot @ Vector(local)), size, bevel=bevel, rot=rot)

        dark.append(place("Back", (0, 0, back_h / 2 + 0.05), (width, 0.38, back_h), 0.18))
        accent.append(place("BackInsert", (0, 0.2, back_h / 2 + 0.05), (width * 0.56, 0.05, back_h * 0.7), 0.02))
        for bx in (-1, 1):
            dark.append(place("Bolster", (bx * (width / 2 - 0.11), 0.2, back_h / 2), (0.22, 0.28, back_h * 0.8), 0.08))
        dark.append(place("Headrest", (0, 0.03, back_h + 0.42), (min(width, 0.9), 0.3, 0.5), 0.13))
        for px in (-0.2, 0.2):
            itrim.append(place("Post", (px, 0, back_h + 0.12), (0.06, 0.06, 0.32), 0.02))

    seat(DRV, c.seat_y, 1.5)
    seat(-DRV, c.seat_y, 1.5)
    rr = Matrix.Rotation(math.radians(14), 4, "X")
    rp = Vector((0, c.rear_seat_y - 0.55, c.floor_z + 0.5))
    bench_w = 2 * c.half_door - 0.3
    dark.append(cube("RearCushion", (0, c.rear_seat_y, c.floor_z + 0.45), (bench_w, 1.3, 0.45), bevel=0.18))
    dark.append(cube("RearBack", rp + rr @ Vector((0, 0, 0.8)), (bench_w, 0.38, 1.6), bevel=0.18, rot=rr))
    for rx in (-1.15, 1.15):
        accent.append(cube("RearInsert", (rx, c.rear_seat_y + 0.03, c.floor_z + 0.69), (1.3, 1.0, 0.05), bevel=0.02))
        accent.append(cube("RearBackInsert", rp + rr @ Vector((rx, 0.2, 0.85)), (1.3, 0.05, 1.1), bevel=0.02, rot=rr))
        dark.append(cube("RearHeadrest", rp + rr @ Vector((rx, 0.03, 1.9)), (0.85, 0.28, 0.42), bevel=0.12, rot=rr))
        for px in (-0.18, 0.18):
            itrim.append(cube("Post", rp + rr @ Vector((rx + px, 0, 1.65)), (0.06, 0.06, 0.3), bevel=0.02, rot=rr))
    dark.append(cube("ParcelShelf", (0, c.rear_seat_y - 1.6, c.belt_z + 0.05), (2 * c.half_belt, 1.3, 0.08)))

    # door trim, belts, mirror, visors, dome light
    for s in (-1, 1):
        x = s * (c.half_door - 0.05)
        for dy in (c.seat_y + 0.6, c.rear_seat_y + 0.3):
            accent.append(cube("DoorArmrest", (x - s * 0.12, dy, c.floor_z + 1.3), (0.22, 1.5, 0.16), bevel=0.06))
            itrim.append(cube("DoorHandle", (x - s * 0.08, dy + 0.55, c.floor_z + 1.57), (0.08, 0.3, 0.07), bevel=0.02))
            pianos.append(cylinder("Speaker", 0.2, 0.04, (x - s * 0.07, dy - 0.2, c.floor_z + 0.45), axis="X", verts=20))
            itrim.append(cube("WindowSwitch", (x - s * 0.16, dy - 0.3, c.floor_z + 1.4), (0.1, 0.18, 0.04), bevel=0.01))
        dark.append(beam("Belt", (s * (c.half_belt - 0.15), c.b_pillar_y + 0.1, c.roof_z - 0.4), (s * (c.half_door - 0.2), c.b_pillar_y + 0.05, c.floor_z + 1.2), 0.04, 0.2, 0.01))
        itrim.append(cube("Buckle", (s * 0.45, c.seat_y - 0.1, c.floor_z + 0.7), (0.08, 0.14, 0.22), bevel=0.03))
    dark.append(cube("RearViewMirror", (0, c.ws_top_y - 0.35, c.roof_z - 0.35), (0.8, 0.09, 0.26), bevel=0.08))
    dark.append(beam("MirrorStem", (0, c.ws_top_y - 0.32, c.roof_z - 0.25), (0, c.ws_top_y - 0.3, c.roof_z), 0.06, 0.06))
    for vx in (DRV, -DRV):
        accent.append(cube("SunVisor", (vx, c.ws_top_y - 0.55, c.roof_z - 0.08), (0.95, 0.42, 0.05), bevel=0.02))
    cube("DomeLight", (0, c.seat_y - 0.8, c.roof_z - 0.03), (0.5, 0.3, 0.04), bevel=0.02)

    join(dark + gauges, "Interior")
    join(accent, "InteriorAccent")
    join(itrim, "InteriorTrim")
    join(pianos, "PianoBlack")
    join(needles, "GaugeNeedles")
    join(carpet, "Carpet")
    display.name = "DashScreen"
    screen.name = "PhoneScreen"

    for name, loc in {"Marker_DriverSeat": (DRV, c.seat_y, c.floor_z + 0.7), "Marker_PassengerSeat": (-DRV, c.seat_y, c.floor_z + 0.7),
                      "Marker_RearSeat1": (-1.15, c.rear_seat_y, c.floor_z + 0.75), "Marker_RearSeat2": (1.15, c.rear_seat_y, c.floor_z + 0.75)}.items():
        cube(name, loc, (0.2, 0.2, 0.2))
    return {"steering_center": SW, "display": (Vector((CS_X, FY - 0.055, TOP - 0.22)), 1.12, 0.56), "phone": (pc, yaw)}
