"""
Preview renders for a converted car .blend using the game's part colours (as VehicleFactory applies them).

    python preview_car.py <car.blend> <out_prefix> [paint_hex] [views]
    views: comma list from front34,rear34,side,front,cockpit,interior,dash   (default: front34,rear34,side,front)
"""
import math
import os
import sys

import bpy
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
BLEND, PREFIX = args[0], args[1]
PAINT = args[2] if len(args) > 2 else "#ECE8E1"
VIEWS = (args[3] if len(args) > 3 else "front34,rear34,side,front").split(",")
THEME = args[4] if len(args) > 4 else None
bpy.ops.wm.open_mainfile(filepath=BLEND, load_ui=False, use_scripts=False)
sc = bpy.context.scene


def lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def col(h):
    h = h.lstrip("#")
    return (lin(int(h[0:2], 16) / 255), lin(int(h[2:4], 16) / 255), lin(int(h[4:6], 16) / 255), 1)


def mat(name, hexc, rough=0.5, metal=0.0, emit=None, alpha=1.0, coat=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = col(hexc)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if coat and "Coat Weight" in b.inputs:
        b.inputs["Coat Weight"].default_value = coat
    if emit:
        b.inputs["Emission Color"].default_value = col(emit)
        b.inputs["Emission Strength"].default_value = 4
    if alpha < 1:
        b.inputs["Alpha"].default_value = alpha
    return m


M = {
    "Shell": mat("P", PAINT, 0.25, 0.3, coat=0.8), "Trim": mat("T", "#16181B", 0.6), "Chrome": mat("C", "#D9DCE1", 0.15, 1.0),
    "Glass": mat("G", "#10161D", 0.03, alpha=0.9), "Head": mat("H", "#F2F3F7", 0.1, emit="#FFF4DE"),
    "Tail": mat("TL", "#C8302A", 0.2, emit="#E0453A"), "Tire": mat("Ti", "#1F2226", 0.9),
    "Rim": mat("R", "#C9CDD3", 0.25, 1.0), "Barrel": mat("B", "#3B3F46", 0.5, 0.5),
    "Interior": mat("I", "#1E2023", 0.8), "InteriorAccent": mat("IA", "#5C3424", 0.55), "Headliner": mat("HL", "#3A3D42", 0.9),
    "Ambient": mat("AM", "#CFE3FF", emit="#CFE3FF"), "Carpet": mat("CP", "#2A2624", 0.95),
    "InteriorTrim": mat("IT", "#AEB3BA", 0.35, 0.7), "Screen": mat("S", "#0E1013", 0.2), "Amber": mat("A", "#F2A33A", emit="#F2A33A"),
    "Red": mat("RD", "#D8443A", emit="#D8443A"), "Plate": mat("PL", "#F2EFEA", 0.6),
}


M["HeadLens"] = mat("HLens", "#2A3038", 0.05, alpha=0.35)
M["TailLens"] = mat("TLens", "#7A1C18", 0.08, alpha=0.55)


THEME_MATS = {}
if THEME:
    import json
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "interior_themes.json")) as fh:
        theme = json.load(fh)[THEME]
    for part, hexc in theme.items():
        if part == "style":
            continue
        rough = 0.5 if part in ("InteriorAccent", "SteeringWheel_Leather") else 0.75
        emit = hexc if part in ("AmbientLight", "GaugeNeedles") else None
        THEME_MATS[part] = mat("Th_" + part, hexc, rough, emit=emit)
    THEME_MATS.setdefault("InteriorSecondary", THEME_MATS.get("InteriorAccent"))


def pick(name):
    import re
    base = re.sub(r"_\d+$", "", name)      # Shell_2, Trim_3...: a big mesh split into several MeshParts
    if base != name and not name.startswith("Wheel_"):
        return pick(base)
    if name == "GreenhouseTrim":
        return M.setdefault("DebugGH", mat("DGh", "#4FAF5A", 0.6))
    if name == "InnerTrim":
        return M.setdefault("DebugIT", mat("DIt", "#E0C030", 0.6))
    if name == "DebugBacking":
        return M.setdefault("DebugBacking", mat("DBk", "#B0302A", 0.6))
    if name == "DebugSeal":
        return M.setdefault("DebugSeal", mat("DSl", "#2A5BB0", 0.6))
    if name in THEME_MATS:
        return THEME_MATS[name]
    if name.startswith("HeadLens"):
        return M["HeadLens"]
    if name.startswith("TailLens"):
        return M["TailLens"]
    if name.startswith("Light_Head") or name == "DomeLight":
        return M["Head"]
    if name.startswith("Light_Tail"):
        return M["Tail"]
    if name.startswith("Wheel_"):
        return M["Rim"] if name.endswith("_Rim") else M["Barrel"] if name.endswith("_Barrel") else M["Tire"]
    if name == "GaugeFaces":
        return M["Screen"]
    if name == "InteriorSecondary":
        return M["InteriorAccent"]
    if name in ("GaugeNeedles", "RoofSignLight", "PhoneScreenGlow"):
        return M["Amber"]
    if name == "HazardButton":
        return M["Red"]
    if name in ("DashScreen", "PhoneScreen", "PianoBlack", "ClusterScreen", "PassengerScreen"):
        return M["Screen"]
    if name == "Carpet":
        return M["Carpet"]
    if name == "AmbientLight":
        return M["Ambient"]
    if name == "SteeringWheel_Leather":
        return M["InteriorAccent"]
    if name == "SteeringWheel_Chrome":
        return M["InteriorTrim"]
    if name == "SteeringWheel_Dark":
        return M["Interior"]
    if name == "SteeringWheel_Piano":
        return M["Screen"]
    if name == "DoorSkin":
        return M["Interior"]
    if name == "SteeringWheel":
        return M["Trim"]
    return M.get(name)


DEBUG_SRC = bool(os.environ.get("CC_PREVIEW_DEBUG"))     # colour generated faces by origin (src_tag)
SRC_COLOURS = {1: "#4FAF5A", 2: "#E0C030", 3: "#C0302A", 4: "#2A5BB0", 5: "#30C0C0", 6: "#F08020", 7: "#9050D0"}
for o in sc.objects:
    if o.type == "MESH":
        m = pick(o.name)
        if m:
            o.data.materials.clear()
            o.data.materials.append(m)
            tags = o.data.attributes.get("src_tag")
            if DEBUG_SRC and tags is not None:
                for k, hexc in SRC_COLOURS.items():
                    o.data.materials.append(M.setdefault(f"Src{k}", mat(f"Src{k}", hexc, 0.6)))
                vals = [0] * len(o.data.polygons)
                tags.data.foreach_get("value", vals)
                o.data.polygons.foreach_set("material_index", [v if v in SRC_COLOURS else 0 for v in vals])
    if o.type in ("CAMERA", "LIGHT"):
        o.hide_render = True
    if o.name.startswith("Marker_"):
        o.hide_render = True

if os.environ.get("CC_PREVIEW_NOLINER"):           # debug: show what the cabin liner covers
    import bmesh
    for o in sc.objects:
        tags = o.data.attributes.get("src_tag") if o.type == "MESH" else None
        if tags is None:
            continue
        vals = [0] * len(o.data.polygons)
        tags.data.foreach_get("value", vals)
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bm.faces.ensure_lookup_table()
        bmesh.ops.delete(bm, geom=[bm.faces[i] for i, v in enumerate(vals) if v == 7], context="FACES")
        bm.to_mesh(o.data)
        bm.free()

objs = [o for o in sc.objects if o.type == "MESH" and not o.hide_render]
lo = Vector([min((o.matrix_world @ Vector(c))[i] for o in objs for c in o.bound_box) for i in range(3)])
hi = Vector([max((o.matrix_world @ Vector(c))[i] for o in objs for c in o.bound_box) for i in range(3)])
bpy.ops.mesh.primitive_plane_add(size=300, location=(0, 0, 0))
bpy.context.active_object.data.materials.append(mat("Ground", "#7B8088", 0.8))
w = bpy.data.worlds.new("W")
sc.world = w
w.use_nodes = True
bg = w.node_tree.nodes["Background"]
try:
    sky = w.node_tree.nodes.new("ShaderNodeTexSky")
    if hasattr(sky, "sun_disc"):
        sky.sun_disc = False
    w.node_tree.links.new(sky.outputs["Color"], bg.inputs["Color"])
    bg.inputs["Strength"].default_value = 0.07
except Exception:
    bg.inputs["Color"].default_value = col("#D0E4F3")
sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
sc.collection.objects.link(sun)
sun.data.energy, sun.data.angle = 4.0, math.radians(5)
sun.rotation_euler = (math.radians(50), 0, math.radians(32))
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = int(os.environ.get("CC_PREVIEW_SAMPLES", "64"))
sc.cycles.use_denoising = True
sc.render.resolution_x, sc.render.resolution_y, sc.render.resolution_percentage = 1280, 720, 100
views_avail = [v.identifier for v in sc.view_settings.bl_rna.properties["view_transform"].enum_items]
sc.view_settings.view_transform = "AgX" if "AgX" in views_avail else "Filmic"
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
sc.collection.objects.link(cam)
sc.camera = cam
L = hi.y - lo.y


def under_ceiling(loc, clear=0.3):
    """A camera inside the cabin must not sit in the headliner (a sloping roof): drop it below whatever is above."""
    loc = Vector(loc)
    dg = bpy.context.evaluated_depsgraph_get()
    up = Vector((0, 0, 1))
    hit, p, n = sc.ray_cast(dg, loc, up, distance=5.0)[:3]
    if not hit or n.z > 0:       # sky or the back of the roof: the camera sits above the roof or a fastback's glass
        hit2, p2 = sc.ray_cast(dg, loc, -up, distance=1.5)[:2]
        if hit2:
            loc.z = p2.z - clear
    elif hit and p.z - loc.z < clear:
        loc.z = p.z - clear
    return loc


def shoot(name, loc, target, lens):
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = lens
    sc.render.filepath = f"{PREFIX}_{name}.png"
    bpy.ops.render.render(write_still=True)
    print("rendered", name)


def backface_cull():
    for m in bpy.data.materials:
        if not m.use_nodes or "Principled BSDF" not in m.node_tree.nodes:
            continue
        nt = m.node_tree
        geo, tr, mix = nt.nodes.new("ShaderNodeNewGeometry"), nt.nodes.new("ShaderNodeBsdfTransparent"), nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(geo.outputs["Backfacing"], mix.inputs["Fac"])
        nt.links.new(nt.nodes["Principled BSDF"].outputs["BSDF"], mix.inputs[1])
        nt.links.new(tr.outputs["BSDF"], mix.inputs[2])
        nt.links.new(mix.outputs["Shader"], nt.nodes["Material Output"].inputs["Surface"])


def fill_light():
    fill = bpy.data.objects.new("Fill", bpy.data.lights.new("Fill", "AREA"))
    sc.collection.objects.link(fill)
    fill.data.energy, fill.data.size = 220, 3.0
    fill.location = (0, -0.8, hi.z - 0.6)


backface_cull()          # every view: Roblox only draws the front side of a face
for v in VIEWS:
    if v == "front34":
        shoot(v, (L * 0.62, L * 0.86, 3.4), (0, 0.3, 2.0), 40)
    elif v == "rear34":
        shoot(v, (-L * 0.62, -L * 0.86, 3.8), (0, -0.3, 2.0), 40)
    elif v == "side":
        shoot(v, (L * 1.3, 0, 2.6), (0, 0, 2.2), 50)
    elif v == "front":
        shoot(v, (0, L * 1.45, 2.8), (0, 0, 2.1), 55)
VIEWS_INSIDE = [v for v in VIEWS if v in ("cockpit", "interior", "dash", "center", "wheel",
                                         "rearright", "bleft", "bright", "roof", "look")]
if VIEWS_INSIDE:
    fill_light()
    eye = bpy.data.objects.get("Marker_DriverSeat")
    if eye:  # use the marker's real position (its origin may be the world origin)
        pts = [eye.matrix_world @ v.co for v in eye.data.vertices]
        mc = sum(pts, Vector()) / len(pts)
    else:
        mc = Vector((-1.25, -0.4, 1.5))
    ex, ey, ez = mc.x, mc.y, mc.z + 2.45
    me = bpy.data.objects.get("Marker_Eye")     # the eye point the game's cockpit camera uses
    if me:
        e = sum((me.matrix_world @ v.co for v in me.data.vertices), Vector()) / len(me.data.vertices)
        ex, ey, ez = e.x, e.y + 0.2, e.z
    def back(x, d, z):
        """y of a camera d studs behind the eye; with no rear seats (a two-seater) stop short of the bulkhead behind the seats."""
        if bpy.data.objects.get("Marker_RearSeat1"):
            return ey - d
        hit, p = sc.ray_cast(bpy.context.evaluated_depsgraph_get(), Vector((x, ey, z)), Vector((0, -1, 0)), distance=d)[:2]
        return min(ey - 0.3, p.y + 0.3) if hit else ey - d
    for v in VIEWS_INSIDE:
        if v == "cockpit":
            shoot(v, (ex, ey - 0.2, ez), (ex + 0.2, 12, ez - 0.85), 22)
        elif v == "interior":
            shoot(v, under_ceiling((-ex - 0.2, back(-ex - 0.2, 2.4, ez + 0.1), ez + 0.1)), (ex * 0.4, ey + 1.9, ez - 1.25), 20)
        elif v == "center":  # same spot as a classic interior photo: behind the front seats, centred
            shoot(v, under_ceiling((0.0, back(0.0, 2.5, ez + 0.1), ez + 0.1)), (0.0, ey + 3.0, ez - 1.05), 18)
        elif v == "rearright":  # mirror of "interior": rear driver-side seat looking at the passenger A-pillar
            shoot(v, under_ceiling((ex + 0.2, back(ex + 0.2, 2.4, ez + 0.1), ez + 0.1)), (-ex * 0.4, ey + 1.9, ez - 1.25), 20)
        elif v == "bleft":  # driver turning to look over the left shoulder: driver B-pillar, rear door, C-pillar
            shoot(v, (ex + 0.15, ey, ez), (ex - 2.0, ey - 2.2, ez - 0.35), 30)
        elif v == "bright":  # driver looking across at the passenger B-pillar
            shoot(v, (ex + 0.15, ey, ez), (-ex + 1.2, ey - 1.6, ez - 0.4), 30)
        elif v == "roof":  # rear seat looking up into the front headliner corners
            shoot(v, under_ceiling((0.0, back(0.0, 2.0, ez - 0.1), ez - 0.1)), (0.0, ey + 1.0, ez + 0.9), 18)
        elif v == "look":  # free camera for audits: CC_PREVIEW_LOOK="ex ey ez tx ty tz lens" (world studs)
            _l = [float(x) for x in os.environ["CC_PREVIEW_LOOK"].split()]
            shoot(v, tuple(_l[:3]), tuple(_l[3:6]), _l[6] if len(_l) > 6 else 20)
        elif v == "wheel":
            shoot(v, (ex + 0.35, ey + 0.1, ez - 0.2), (ex, ey + 1.75, ez - 1.0), 32)
        elif v == "dash":
            shoot(v, (ex + 0.95, ey - 0.1, ez - 0.5), (0.2, ey + 1.6, ez - 1.4), 26)
