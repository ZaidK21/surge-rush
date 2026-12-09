"""
Surge Rush interior kit v2 — luxury cabin (original design; layout inspired by a modern executive sedan):
full-width black glass band with three screens, brown leather band with an ambient light strip that runs
into the doors, round turbine vents, analog clock, thick 3-spoke leather steering wheel, tall centre console
with chrome slats, quilted leather seats, rich door panels, overhead light console.

    import interior_kit
    info = interior_kit.build(interior_kit.Cabin(...))

Objects (VehicleFactory colours them): Interior (dark), InteriorAccent (brown leather), InteriorTrim (chrome),
PianoBlack, AmbientLight, GaugeNeedles, Carpet, DashScreen (centre GPS, SurfaceGui), ClusterScreen,
PassengerScreen, PhoneScreen, SteeringWheel (+ SteeringWheel_Leather, SteeringWheel_Chrome), DomeLight,
Marker_DriverSeat / PassengerSeat / RearSeat1 / RearSeat2.
Front = +Y, left-hand drive (driver on -X), studs.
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
    dash_front_y: float  # dashboard front edge (under the windshield base)
    floor_z: float
    half_belt: float     # inner half width at the window line
    half_door: float     # inner half width at door-card height
    belt_z: float
    roof_z: float        # inside of the roof
    seat_y: float        # front seat cushion centre
    rear_seat_y: float
    b_pillar_y: float
    ws_top_y: float
    driver_x: float = -1.35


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
    _activate(objs[0])
    for o in objs[1:]:
        o.select_set(True)
    bpy.ops.object.join()
    objs[0].name = objs[0].data.name = name
    return objs[0]


# ----------------------------------------------------------------------------- the cabin
def build(c: Cabin):
    dark, leather, chrome, piano, glow, needles, carpet = [], [], [], [], [], [], []
    DRV, FY, TOP, HB, HD = c.driver_x, c.face_y, c.dash_top, c.half_belt, c.half_door
    depth = c.dash_front_y - FY
    BAND_Z = TOP - 0.3            # centre of the glass screen band
    AMB_Z = TOP - 0.56            # ambient light line (dash and doors)

    # --- dashboard: upper dark shelf, glass band with three screens, leather band + ambient line, knee panel
    dark.append(cube("UpperDash", (0, FY + depth / 2, TOP - 0.24), (2 * HB + 0.1, depth, 0.48), bevel=0.2))
    piano.append(face_plate("GlassBand", 0, FY, BAND_Z, 2 * (HB - 0.12), 0.5, 0.12, 0.0, 0.04))
    cluster = face_plate("ClusterScreen", DRV, FY, BAND_Z + 0.02, 1.1, 0.38, 0.05, 0.04, 0.02)
    display = face_plate("DashScreen", 0.08, FY, BAND_Z, 1.35, 0.42, 0.05, 0.04, 0.02)
    passenger = face_plate("PassengerScreen", 1.38, FY, BAND_Z, 0.85, 0.36, 0.05, 0.04, 0.02)
    leather.append(cube("LeatherBand", (0, FY + 0.05, TOP - 0.7), (2 * HB, 0.3, 0.26), bevel=0.08))
    glow.append(cube("DashAmbient", (0, FY - 0.11, AMB_Z), (2 * HB - 0.1, 0.02, 0.025)))
    chrome.append(cube("DashChromeLine", (0, FY - 0.115, TOP - 0.84), (2 * HB - 0.2, 0.02, 0.02)))
    dark.append(cube("KneePanel", (0, FY + 0.3, TOP - 1.08), (2 * HB, 0.6, 0.5), bevel=0.15))

    # round turbine vents at the band ends
    for vx in (-(HB - 0.36), HB - 0.36):
        p = Vector((vx, FY - 0.06, BAND_Z))
        chrome.append(cylinder("VentRing", 0.2, 0.08, p, verts=32))
        piano.append(cylinder("VentInside", 0.165, 0.09, p + Vector((0, -0.005, 0)), verts=32))
        for k in range(6):
            vane = cube("Vane", (0, 0, 0), (0.3, 0.012, 0.035))
            vane.data.transform(Matrix.Translation(p + Vector((0, -0.06, 0))) @ Matrix.Rotation(math.radians(30 * k), 4, "Y"))
            chrome.append(vane)
        chrome.append(cylinder("VentCap", 0.05, 0.05, p + Vector((0, -0.07, 0)), verts=16))
    # small analog clock between the passenger screen and the right vent
    ck = Vector((HB - 0.72, FY - 0.06, BAND_Z))
    chrome.append(cylinder("ClockRing", 0.11, 0.05, ck, verts=28))
    piano.append(cylinder("ClockFace", 0.095, 0.055, ck + Vector((0, -0.005, 0)), verts=28))
    needles.append(cube("ClockHand", ck + Vector((0.02, -0.04, 0.02)), (0.07, 0.01, 0.012), rot=Matrix.Rotation(math.radians(35), 4, "Y")))
    needles.append(cube("ClockHand", ck + Vector((-0.01, -0.04, 0.03)), (0.012, 0.01, 0.07)))

    # --- centre console: tall bridge from the dash, chrome slats, glass top, leather armrest
    cz_top = c.floor_z + 0.95
    dark.append(cube("ConsoleBridge", (0, FY - 0.12, (c.floor_z + TOP - 0.8) / 2), (0.98, 0.5, TOP - 0.8 - c.floor_z), bevel=0.12))
    for k in range(8):
        z = c.floor_z + 0.45 + k * (TOP - 1.4 - c.floor_z) / 8
        chrome.append(cube("ConsoleSlat", (0, FY - 0.385, z), (0.74, 0.02, 0.03)))
    piano.append(face_plate("ConsoleFace", 0, FY - 0.37, (c.floor_z + TOP - 0.95) / 2 + 0.1, 0.84, TOP - 1.25 - c.floor_z, 0.06, 0.0, 0.01))
    con_len = (FY - 0.3) - (c.seat_y - 1.05)
    con_y = ((FY - 0.3) + (c.seat_y - 1.05)) / 2
    dark.append(cube("Console", (0, con_y, c.floor_z + 0.47), (0.95, con_len, 0.95), bevel=0.14))
    piano.append(cube("ConsoleTop", (0, con_y + 0.35, cz_top + 0.01), (0.8, con_len - 1.3, 0.02), bevel=0.01))
    chrome.append(cylinder("CupLid", 0.13, 0.025, (0, con_y + 0.55, cz_top + 0.03), axis="Z", verts=24))
    chrome.append(cylinder("Knob", 0.08, 0.06, (0, con_y + 0.05, cz_top + 0.04), axis="Z", verts=20))
    for s in (-1, 1):
        chrome.append(cube("ConsoleTrim", (s * 0.48, con_y, cz_top - 0.08), (0.015, con_len - 0.2, 0.025)))
    leather.append(cube("Armrest", (0, c.seat_y - 0.55, cz_top + 0.12), (0.88, 1.15, 0.26), bevel=0.11))

    # --- steering wheel: two-tone sculpted rim with thumb grips, touch-pad spokes, split chrome lower spoke,
    #     domed hub with chrome ring and small emblem, paddle shifters (no brand mark)
    SW, TILT = Vector((DRV, FY - 0.36, TOP - 0.42)), math.radians(65)
    to_world = Matrix.Translation(SW) @ Matrix.Rotation(TILT, 4, "X")   # local: +Y = 12 o'clock, +Z = toward driver

    def rim_arc(name, a0, a1, steps, R=0.63, base_r=0.115):
        """Tube along the rim from angle a0 to a1 (degrees, 0 = top, clockwise); thicker at the thumb grips."""
        bm = bmesh.new()
        rings = []
        for i in range(steps + 1):
            a = math.radians(a0 + (a1 - a0) * i / steps)
            grip = sum(math.exp(-((math.degrees(a) - g) / 14) ** 2) for g in (-62, 62))
            r = base_r + 0.03 * grip
            p = Vector((R * math.sin(a), R * math.cos(a), 0))
            n = Vector((math.sin(a), math.cos(a), 0))
            b = Vector((0, 0, 1))
            rings.append([bm.verts.new(p + r * (math.cos(f) * n + math.sin(f) * b))
                          for f in (2 * math.pi * j / 12 for j in range(12))])
        for ra, rb in zip(rings, rings[1:]):
            for j in range(12):
                bm.faces.new((ra[j], ra[(j + 1) % 12], rb[(j + 1) % 12], rb[j]))
        for ring in (rings[0], rings[-1]):
            bm.faces.new(ring)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        o = _new(name, bm)
        o.data.transform(to_world)
        _smooth(o, 60)
        return o

    def local(o):
        o.data.transform(to_world)
        return o

    rim_arc("SteeringWheel_Leather", -128, 128, 44)
    wheel_dark = [rim_arc("RimLower", 128, 232, 14, base_r=0.112)]
    wheel_piano, wheel_chrome = [], []
    # domed airbag hub
    hub = [local(cylinder("Hub", 0.27, 0.16, (0, 0, 0.02), axis="Z", verts=32))]
    bpy.ops.mesh.primitive_uv_sphere_add(segments=28, ring_count=10, radius=1, location=(0, 0, 0.1))
    dome = bpy.context.active_object
    dome.scale = (0.25, 0.23, 0.07)
    _activate(dome)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    dome.data.transform(to_world)
    _smooth(dome, 70)
    hub.append(dome)
    wheel_chrome.append(local(torus("HubRing", (0, 0, 0.1), 0.26, 0.014, (0, 0, 0), major=36, minor=6)))
    wheel_chrome.append(local(torus("Emblem", (0, 0, 0.185), 0.05, 0.009, (0, 0, 0), major=24, minor=5)))
    wheel_chrome.append(local(cylinder("EmblemDot", 0.014, 0.012, (0, 0, 0.19), axis="Z", verts=12)))
    # side spokes with gloss touch pads in chrome frames
    for sx in (-1, 1):
        hub.append(local(cube("SideSpoke", (sx * 0.4, -0.02, 0.0), (0.36, 0.2, 0.1), bevel=0.04)))
        wheel_chrome.append(local(cube("PadFrame", (sx * 0.39, -0.02, 0.055), (0.27, 0.165, 0.012), bevel=0.02)))
        wheel_piano.append(local(cube("TouchPad", (sx * 0.39, -0.02, 0.062), (0.24, 0.14, 0.012), bevel=0.018)))
        cxp = sx * 0.39
        if sx < 0:   # left pad: direction pad (four short bars round a centre dot)
            for (dx, dy, w, h) in ((0, 0.04, 0.035, 0.012), (0, -0.04, 0.035, 0.012), (-0.045, 0, 0.012, 0.035), (0.045, 0, 0.012, 0.035)):
                wheel_chrome.append(local(cube("PadIcon", (cxp + dx, -0.02 + dy, 0.07), (w, h, 0.005))))
            wheel_chrome.append(local(cylinder("PadDot", 0.012, 0.006, (cxp, -0.02, 0.07), axis="Z", verts=10)))
        else:        # right pad: + and - (volume)
            wheel_chrome.append(local(cube("PadIcon", (cxp, 0.015, 0.07), (0.04, 0.01, 0.005))))
            wheel_chrome.append(local(cube("PadIcon", (cxp, 0.015, 0.07), (0.01, 0.04, 0.005))))
            wheel_chrome.append(local(cube("PadIcon", (cxp, -0.05, 0.07), (0.04, 0.01, 0.005))))
        # paddle shifters tucked behind the rim at 3 and 9 o'clock
        wheel_chrome.append(local(cube("Paddle", (sx * 0.6, -0.03, -0.14), (0.12, 0.22, 0.02), bevel=0.015)))
    # split chrome lower spoke over a dark backing
    hub.append(local(cube("LowerSpoke", (0, -0.4, -0.01), (0.2, 0.32, 0.08), bevel=0.035)))
    for sx in (-1, 1):
        wheel_chrome.append(local(beam("LowerBar", (sx * 0.05, -0.25, 0.045), (sx * 0.14, -0.55, 0.03), 0.035, 0.025, 0.01)))
    wheel = join(hub, "SteeringWheel")
    join(wheel_chrome, "SteeringWheel_Chrome")
    join(wheel_piano, "SteeringWheel_Piano")
    join(wheel_dark, "SteeringWheel_Dark")
    col = Vector((0, math.sin(TILT), -math.cos(TILT)))
    dark.append(beam("Column", SW + col * 0.12, SW + col * 0.9, 0.24, 0.24, 0.08))
    for sx in (-1, 1):
        root = SW + col * 0.32
        dark.append(beam("Stalk", root + Vector((sx * 0.12, 0, 0)), root + Vector((sx * 0.45, -0.1, -0.04)), 0.05, 0.05, 0.02))

    # --- phone on the driver's outer vent (out of the windshield view), angled toward the driver
    yaw = Matrix.Rotation(math.radians(20), 4, "Z")
    pc = Vector((-(HB - 0.36), FY - 0.3, BAND_Z - 0.02))
    phone = [cube("Phone", pc, (0.34, 0.05, 0.6), bevel=0.06)]
    screen = cube("PhoneScreen", pc + Vector((0, -0.03, 0)), (0.29, 0.02, 0.52), bevel=0.02)
    for dx in (-0.19, 0.19):
        phone.append(cube("CradleGrip", pc + Vector((dx, 0.01, 0.02)), (0.05, 0.1, 0.24), bevel=0.02))
    phone.append(cube("CradleLedge", pc + Vector((0, 0, -0.33)), (0.38, 0.11, 0.05), bevel=0.02))
    phone.append(beam("CradleArm", pc + Vector((0, 0.04, 0)), pc + Vector((0, 0.22, 0)), 0.07, 0.07))
    for o in phone + [screen]:
        o.data.transform(Matrix.Translation(pc) @ yaw @ Matrix.Translation(-pc))
    dark.append(phone[0])
    chrome += phone[1:]

    # --- floor, firewall, parcel shelf
    carpet.append(cube("Firewall", (0, c.dash_front_y - 0.2, (c.floor_z + TOP - 1.3) / 2), (2 * HD, 0.1, TOP - 1.3 - c.floor_z)))
    floor_len = c.dash_front_y - (c.rear_seat_y - 1.4)
    carpet.append(cube("Floor", (0, (c.dash_front_y + c.rear_seat_y - 1.4) / 2, c.floor_z), (2 * HD, floor_len, 0.1)))
    dark.append(cube("ParcelShelf", (0, c.rear_seat_y - 1.6, c.belt_z + 0.05), (2 * HB, 1.3, 0.08)))

    # --- quilted leather seats
    def quilt(center, rot, cols, rows, w, h, normal_off):
        """Grid of slightly raised leather pads = quilted look; follows the seat's rotation."""
        pw, ph = w / cols, h / rows
        dark.append(cube("QuiltSeams", center + rot @ Vector((0, normal_off - 0.015, 0)), (w, 0.02, h), rot=rot))
        for i in range(cols):
            for j in range(rows):
                local = Vector(((i + 0.5) * pw - w / 2, normal_off, (j + 0.5) * ph - h / 2))
                leather.append(cube("Quilt", center + rot @ local, (pw * 0.86, 0.04, ph * 0.84), rot=rot))

    def quilt_flat(center, cols, rows, w, d):
        pw, pd = w / cols, d / rows
        dark.append(cube("QuiltSeams", center + Vector((0, 0, -0.015)), (w, d, 0.02)))
        for i in range(cols):
            for j in range(rows):
                leather.append(cube("Quilt", center + Vector(((i + 0.5) * pw - w / 2, (j + 0.5) * pd - d / 2, 0)), (pw * 0.86, pd * 0.84, 0.04)))

    def seat(x, y, width, back_h=1.85, recline=12):
        rot = Matrix.Rotation(math.radians(recline), 4, "X")
        bz = c.floor_z + 0.4
        dark.append(cube("SeatBase", (x, y, bz - 0.12), (width - 0.06, 1.4, 0.26), bevel=0.08))
        leather.append(cube("Cushion", (x, y, bz + 0.1), (width, 1.5, 0.26), bevel=0.12))
        quilt_flat(Vector((x, y + 0.05, bz + 0.24)), 3, 4, width * 0.58, 1.15)
        for bx in (-1, 1):
            leather.append(cube("CushionRoll", (x + bx * (width / 2 - 0.12), y + 0.05, bz + 0.27), (0.24, 1.3, 0.16), bevel=0.07))
        pivot = Vector((x, y - 0.6, bz + 0.12))

        def place(name, local, size, bevel, lst):
            lst.append(cube(name, pivot + (rot @ Vector(local)), size, bevel=bevel, rot=rot))

        place("Back", (0, 0, back_h / 2 + 0.05), (width, 0.38, back_h), 0.18, leather)
        place("BackShell", (0, -0.04, back_h / 2 + 0.05), (width - 0.1, 0.36, back_h - 0.1), 0.15, dark)
        quilt(pivot + rot @ Vector((0, 0, back_h / 2 + 0.05)), rot, 3, 5, width * 0.55, back_h * 0.68, 0.2)
        for bx in (-1, 1):
            place("Bolster", (bx * (width / 2 - 0.11), 0.2, back_h / 2), (0.24, 0.3, back_h * 0.8), 0.09, leather)
        place("Headrest", (0, 0.04, back_h + 0.42), (min(width, 0.92), 0.32, 0.5), 0.14, leather)
        place("HeadrestPillow", (0, 0.2, back_h + 0.42), (0.6, 0.04, 0.3), 0.02, dark)
        for px in (-0.2, 0.2):
            place("Post", (px, 0, back_h + 0.12), (0.06, 0.06, 0.32), 0.02, chrome)

    seat(DRV, c.seat_y, 1.5)
    seat(-DRV, c.seat_y, 1.5)
    rr = Matrix.Rotation(math.radians(14), 4, "X")
    rp = Vector((0, c.rear_seat_y - 0.55, c.floor_z + 0.5))
    bench_w = 2 * HD - 0.3
    dark.append(cube("RearBase", (0, c.rear_seat_y, c.floor_z + 0.3), (bench_w - 0.06, 1.2, 0.3), bevel=0.08))
    leather.append(cube("RearCushion", (0, c.rear_seat_y, c.floor_z + 0.52), (bench_w, 1.3, 0.26), bevel=0.12))
    leather.append(cube("RearBack", rp + rr @ Vector((0, 0, 0.8)), (bench_w, 0.38, 1.6), bevel=0.18, rot=rr))
    for rx in (-1.15, 1.15):
        quilt_flat(Vector((rx, c.rear_seat_y + 0.03, c.floor_z + 0.66)), 3, 3, 1.2, 0.95)
        quilt(rp + rr @ Vector((rx, 0, 0.85)), rr, 3, 4, 1.15, 1.05, 0.2)
        leather.append(cube("RearHeadrest", rp + rr @ Vector((rx, 0.03, 1.9)), (0.85, 0.28, 0.42), bevel=0.12, rot=rr))
        for px in (-0.18, 0.18):
            chrome.append(cube("Post", rp + rr @ Vector((rx + px, 0, 1.65)), (0.06, 0.06, 0.3), bevel=0.02, rot=rr))
    leather.append(cube("RearArmrest", (0, c.rear_seat_y - 0.1, c.floor_z + 1.05), (0.5, 0.9, 0.2), bevel=0.08))

    # --- doors: top trim, leather armrest, ambient line, chrome pull, round speaker, switches
    doors = ((c.b_pillar_y + 0.2, c.dash_front_y - 0.6, True), (c.rear_seat_y - 1.1, c.b_pillar_y - 0.2, False))
    for s in (-1, 1):
        x = s * (HD - 0.05)
        for (y0, y1, front) in doors:
            L, yc = y1 - y0, (y0 + y1) / 2
            # the body narrows toward the window line: keep the door top inside it
            dark.append(cube("DoorTop", (s * (HB - 0.02), yc, c.belt_z - 0.12), (0.14, L, 0.24), bevel=0.05))
            glow.append(cube("DoorAmbient", (x - s * 0.15, yc, AMB_Z), (0.02, L - 0.2, 0.025)))
            leather.append(cube("DoorLeather", (x - s * 0.05, yc, (AMB_Z + c.floor_z + 1.35) / 2), (0.08, L - 0.1, AMB_Z - c.floor_z - 1.4), bevel=0.03))
            leather.append(cube("DoorArmrest", (x - s * 0.16, yc - 0.15, c.floor_z + 1.3), (0.3, L * 0.7, 0.2), bevel=0.08))
            piano.append(cube("SwitchPanel", (x - s * 0.24, yc + 0.25, c.floor_z + 1.41), (0.16, 0.5, 0.02), bevel=0.005))
            for k in range(2):
                chrome.append(cube("WindowSwitch", (x - s * 0.24, yc + 0.12 + k * 0.22, c.floor_z + 1.43), (0.08, 0.12, 0.03), bevel=0.01))
            chrome.append(cube("DoorPull", (x - s * 0.12, y1 - 0.45, c.belt_z - 0.4), (0.06, 0.42, 0.08), bevel=0.02))
            sp = Vector((x - s * 0.07, y1 - 0.55 if front else y0 + 0.5, c.floor_z + 0.55))
            chrome.append(cylinder("SpeakerRing", 0.24, 0.04, sp, axis="X", verts=32))
            piano.append(cylinder("SpeakerMesh", 0.21, 0.045, sp + Vector((-s * 0.004, 0, 0)), axis="X", verts=32))
            for rr_ in (0.15, 0.09):
                chrome.append(torus("SpeakerLine", sp + Vector((-s * 0.03, 0, 0)), rr_, 0.006, (0, math.pi / 2, 0), major=24, minor=4))
            if front:
                for k in range(3):  # seat controls
                    chrome.append(cube("SeatButton", (x - s * 0.1, y1 - 0.95 + k * 0.14, c.belt_z - 0.42), (0.04, 0.11, 0.05), bevel=0.01))
        dark.append(beam("Belt", (s * (HB - 0.15), c.b_pillar_y + 0.1, c.roof_z - 0.4), (s * (HD - 0.2), c.b_pillar_y + 0.05, c.floor_z + 1.2), 0.04, 0.2, 0.01))
        chrome.append(cube("Buckle", (s * 0.52, c.seat_y - 0.1, c.floor_z + 0.75), (0.08, 0.14, 0.22), bevel=0.03))

    # --- roof: overhead light console, frameless mirror, visors
    oc = Vector((0, c.ws_top_y - 0.35, c.roof_z - 0.08))
    dark.append(cube("OverheadConsole", oc, (1.0, 0.7, 0.16), bevel=0.06))
    chrome.append(cube("OverheadFrame", oc + Vector((0, 0, -0.085)), (0.8, 0.5, 0.01), bevel=0.005))
    dome = cube("DomeLight", oc + Vector((0, 0, -0.095)), (0.6, 0.3, 0.01), bevel=0.004)
    chrome.append(cube("MirrorRim", oc + Vector((0, -0.24, -0.33)), (0.86, 0.06, 0.29), bevel=0.09))
    piano.append(cube("MirrorGlass", oc + Vector((0, -0.275, -0.33)), (0.8, 0.02, 0.24), bevel=0.07))
    dark.append(beam("MirrorStem", oc + Vector((0, -0.22, -0.2)), oc + Vector((0, -0.2, -0.05)), 0.07, 0.07))
    for vx in (DRV, -DRV):
        dark.append(cube("SunVisor", (vx, c.ws_top_y - 0.5, c.roof_z - 0.08), (0.95, 0.42, 0.05), bevel=0.02))

    # --- join into named parts
    join(dark, "Interior")
    join(leather, "InteriorAccent")
    join(chrome, "InteriorTrim")
    join(piano, "PianoBlack")
    join(glow, "AmbientLight")
    join(needles, "GaugeNeedles")
    join(carpet, "Carpet")
    display.name, cluster.name, passenger.name, screen.name, dome.name = "DashScreen", "ClusterScreen", "PassengerScreen", "PhoneScreen", "DomeLight"

    for name, loc in {"Marker_DriverSeat": (DRV, c.seat_y, c.floor_z + 0.7), "Marker_PassengerSeat": (-DRV, c.seat_y, c.floor_z + 0.7),
                      "Marker_RearSeat1": (-1.15, c.rear_seat_y, c.floor_z + 0.75), "Marker_RearSeat2": (1.15, c.rear_seat_y, c.floor_z + 0.75)}.items():
        cube(name, loc, (0.2, 0.2, 0.2))
    return {
        "display": (Vector((0.08, FY - 0.065, BAND_Z)), 1.3, 0.4),
        "cluster": (Vector((DRV, FY - 0.065, BAND_Z + 0.02)), 1.06, 0.36),
        "passenger": (Vector((1.38, FY - 0.065, BAND_Z)), 0.82, 0.34),
        "phone": (pc, yaw),
    }
