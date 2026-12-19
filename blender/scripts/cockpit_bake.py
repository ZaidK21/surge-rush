"""
Cockpit, stage 2: real surfaces, game-ready parts, one GLB per class.

    python -I cockpit_bake.py <Class> [--fast]

Reads blender/exports/cockpits/<Class>_cut.blend (cockpit_build.py). Writes <Class>.glb (Roblox imports it as a Model
of MeshParts with a SurfaceAppearance each: colour, normal, roughness and metalness maps), <Class>.json (the parts,
the wheel's pivot and axis, in the game's frame) and <Class>_final.blend (for cockpit_render.py).

1. Looks. Every face gets a surface kind from cockpits.json "looks" (rules on its material and source object, and on
   whether the eye sees it directly or through glass: body paint seen from inside is the pillar's trim). Kinds are
   the source's own texture set ("source", where the download has one) or the library (cockpit_textures.py: leather,
   Alcantara, carbon, brushed metal...), projected in the cockpit's own space and tinted to the face's colour.
2. Parts. Wheel (turns), Paint and Accent (tinted to the car's colour at run time: their colour maps hold only the
   shading), Glass (no maps: the game makes it glass), and the Shell, cut into pieces under Roblox's triangle limit.
3. Low-poly copies (decimated when over budget), new UVs weighted by nearness to the eye, then baked from the full
   model: colour (with ambient occlusion from the low parts themselves), normal, roughness, metalness.
"""
import json
import math
import os
import re
import sys

import bpy  # noqa: I001 (bpy first: it makes bmesh importable)
import bmesh
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asset_io  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "blender", "exports", "cockpits")
LIB = os.path.join(ROOT, "assets_src", "pbr", "_lib")
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
CLASS = args[0]
FAST = "--fast" in args
CFG = json.load(open(os.path.join(HERE, "cockpits.json")))[CLASS]
META = json.load(open(os.path.join(OUT, CLASS + "_cut.json")))
SPM = META["studs_per_m"]
TEX = 512 if FAST else 1024                      # Roblox's largest SurfaceAppearance map
TRI_PART = 18000                                 # under Roblox's 20,000 triangles per MeshPart
TRI_TOTAL = CFG.get("tri_budget", 60000)

# Surface kinds. tile/bump in metres (a tile of the library map; bump depth), rough/metal as constants where the kind
# has no map of its own. tint: the colour map holds shading only, the game colours it (the car's paint).
KINDS = {
    "leather": dict(lib="leather", tile=0.30, bump=0.00025, metal=0.0),
    "leather_fine": dict(lib="leather_fine", tile=0.22, bump=0.00018, metal=0.0),
    "alcantara": dict(lib="alcantara", tile=0.22, bump=0.0002, metal=0.0),
    "carpet": dict(lib="carpet", tile=0.35, bump=0.0015, metal=0.0),
    "cloth": dict(lib="cloth", tile=0.20, bump=0.0005, metal=0.0),
    "wood": dict(lib="wood", tile=0.55, bump=0.0001, metal=0.0, own=True),
    "carbon": dict(lib="carbon", tile=0.07, bump=0.0003, metal=0.0, own_var=True),
    "alu": dict(lib="brushed", tile=0.20, bump=0.00008, metal=1.0, col="#b8bcc0"),
    "plastic": dict(lib="grain", tile=0.10, bump=0.00012, metal=0.0),
    "satin": dict(lib="grain", tile=0.10, bump=0.00008, metal=0.0, rough=0.40),
    "rubber": dict(lib="grain", tile=0.04, bump=0.00015, metal=0.0, rough=0.88),
    "piano": dict(rough=0.07, metal=0.0, col="#050505"),
    "silver": dict(rough=0.32, metal=1.0, col="#b4b7ba"),
    "chrome": dict(rough=0.10, metal=1.0, col="#d0d2d4"),
    "mirror": dict(rough=0.02, metal=1.0, col="#9a9a9a"),
    "screen": dict(rough=0.12, metal=0.0, col="#040506"),
    "paint": dict(rough=0.22, metal=0.0, col="#ffffff", tint=True),
    "accent": dict(lib="leather_fine", tile=0.22, bump=0.00018, metal=0.0, col="#ffffff", tint=True),
    "glass": dict(),
    "source": dict(),
}
GLASSY = re.compile(r"glass|window|windshield|verre|steklo|vidro", re.I)


def hex_lin(h):
    h = h.lstrip("#")
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


bpy.ops.wm.open_mainfile(filepath=os.path.join(OUT, CLASS + "_cut.blend"), load_ui=False, use_scripts=False)
SRC = os.path.join(ROOT, META["src"])
SRCDIR = asset_io.asset_root(SRC)
asset_io.relink_images(SRCDIR)
sc = bpy.context.scene
shell = bpy.data.objects[CLASS + "_Shell"]
me = shell.data
names = META["objects"]

# ----------------------------------------------------------------------------- 1. drop logos, assign looks
DROP_O = re.compile(CFG["drop_obj"], re.I) if CFG.get("drop_obj") else None
DROP_M = re.compile(CFG["drop_mat"], re.I) if CFG.get("drop_mat") else None
src_obj = np.array([d.value for d in me.attributes["src_obj"].data])
mat_of = [m.name if m else "" for m in me.materials]
bm = bmesh.new()
bm.from_mesh(me)
bm.faces.ensure_lookup_table()
gone = [f for f in bm.faces if (DROP_O and DROP_O.search(names[src_obj[f.index]]))
        or (DROP_M and DROP_M.search(mat_of[f.material_index]))]
# hub_drop [material regex, radius m]: the crest's own faces on the wheel, within that distance of the steering axis
if CFG.get("hub_drop"):
    hm, hr = re.compile(CFG["hub_drop"][0], re.I), CFG["hub_drop"][1] * SPM
    hp, ha = Vector(META["wheel"]["pivot"]), Vector(META["wheel"]["axis"]).normalized()
    wl0 = bm.faces.layers.int.get("wheel")
    crest = [f for f in bm.faces if f[wl0] and hm.search(mat_of[f.material_index])
             and ((f.calc_center_median() - hp) - ha * (f.calc_center_median() - hp).dot(ha)).length < hr]
    if not crest:
        sys.exit(f"{CLASS}: hub_drop matched no wheel faces")
    print(f"{CLASS}: hub_drop {len(crest)} crest faces")
    gone = list(set(gone) | set(crest))
bmesh.ops.delete(bm, geom=gone, context="FACES")
bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
bm.to_mesh(me)
bm.free()
me.update()
print(f"{CLASS}: dropped {len(gone)} logo faces")

def lathe(centre, axv, profile, obj_name, wheel, inside=None):
    """A solid of revolution about axv through centre: profile = [(radius, height)] from the rim inwards (radius 0
    closes it). Its faces get material and source object obj_name, facing away from `inside` (default: a point
    far behind it on the axis)."""
    u = axv.orthogonal().normalized()
    v_ = axv.cross(u)
    n = 48
    b = bmesh.new()
    b.from_mesh(me)
    rings = []
    for rad, ht in profile:
        if rad <= 1e-9:
            rings.append([b.verts.new(centre + axv * ht)])
        else:
            rings.append([b.verts.new(centre + axv * ht + (u * math.cos(t) + v_ * math.sin(t)) * rad)
                          for t in np.linspace(0, 2 * math.pi, n, endpoint=False)])
    me.materials.append(bpy.data.materials.new(obj_name))
    so, wl = b.faces.layers.int.get("src_obj"), b.faces.layers.int.get("wheel")
    behind = inside if inside is not None else centre - axv * 10 * SPM
    for r0, r1 in zip(rings, rings[1:]):
        for i in range(n):
            if len(r1) == 1:
                vs = (r0[i], r0[(i + 1) % n], r1[0])
            elif len(r0) == 1:
                vs = (r0[0], r1[(i + 1) % n], r1[i])
            else:
                vs = (r0[i], r0[(i + 1) % n], r1[(i + 1) % n], r1[i])
            f = b.faces.new(vs)
            f.normal_update()
            if f.normal.dot(f.calc_center_median() - behind) < 0:
                f.normal_flip()
            f.material_index = len(me.materials) - 1
            f[so] = len(names)
            f[wl] = wheel
    b.to_mesh(me)
    b.free()
    me.update()
    names.append(obj_name)
    mat_of.append(obj_name)


# Hub cap: a horn button over the middle of the wheel's hub, where the maker's crest was (its recess or outline
# stays in the hub's shape once the badge itself is gone). cockpits.json "hub_cap": radius in metres;
# "hub_dome": its crown's height (m, default flat); "hub_ring": a bright bezel's width (m, object HubRing).
if CFG.get("hub_cap"):
    w = META["wheel"]
    piv, axv = Vector(w["pivot"]), Vector(w["axis"]).normalized()
    bvh = BVHTree.FromPolygons([v.co[:] for v in me.vertices], [tuple(p.vertices) for p in me.polygons],
                               all_triangles=False)
    r = CFG["hub_cap"] * SPM
    u = axv.orthogonal().normalized()
    v_ = axv.cross(u)
    ring_w = CFG.get("hub_ring", 0) * SPM
    # the button sits just in front of whatever stands out most inside its circle (the crest's relief, its frame)
    front = None
    for a in np.linspace(0, 2 * math.pi, 16, endpoint=False):
        for rr in (0.0, 0.35, 0.7, 1.0):
            o = piv + axv * 0.3 * SPM + (u * math.cos(a) + v_ * math.sin(a)) * (r + ring_w) * rr
            hit = bvh.ray_cast(o, -axv, 0.6 * SPM)
            if hit[0] is not None:
                h = (hit[0] - piv).dot(axv)
                front = h if front is None else max(front, h)
    if front is None:
        sys.exit(f"{CLASS}: hub_cap: no hub surface on the wheel's axis")
    centre = piv + axv * (front + 0.0015 * SPM)
    dome = CFG.get("hub_dome", 0) * SPM
    prof = [(r * q, dome * math.sqrt(max(0.0, 1 - q * q)) ** 0.8) for q in (1, 0.95, 0.85, 0.7, 0.5, 0.25, 0)]
    lathe(centre, axv, prof, "HubCap", 1)
    if ring_w:
        hr = 0.004 * SPM          # a rounded bead
        lathe(centre, axv, [(r + ring_w, 0), (r + ring_w * 0.85, hr * 0.8), (r + ring_w * 0.5, hr),
                            (r + ring_w * 0.15, hr * 0.8), (r * 0.98, 0)], "HubRing", 1)

# Knobs: a ball on a bare lever's top. cockpits.json "knobs": [{"px": [x, y], "r": m}], x, y a pixel of the lever
# on the _eye review render (1600x900, FOV 72, 4 degrees down); the ball sits on the highest point within 2 cm.
KNOBS = []                          # (centre in the game frame, radius) for the hands
for k in CFG.get("knobs", []):
    bvh = BVHTree.FromPolygons([v.co[:] for v in me.vertices], [tuple(p.vertices) for p in me.polygons],
                               all_triangles=False)
    tq = math.tan(math.radians(36))
    x, z = (k["px"][0] - 800) / 450 * tq, (450 - k["px"][1]) / 450 * tq
    P = math.radians(-4)
    hit = bvh.ray_cast(Vector(), Vector((x, math.cos(P) - z * math.sin(P), math.sin(P) + z * math.cos(P))), 40)[0]
    if hit is None:
        sys.exit(f"{CLASS}: knob at {k['px']}: nothing there")
    co = np.array([v.co[:] for v in me.vertices])
    near = co[(np.hypot(co[:, 0] - hit.x, co[:, 1] - hit.y) < 0.02 * SPM) & (co[:, 2] > hit.z - 0.02 * SPM)
              & (co[:, 2] < hit.z + 0.3 * SPM)]
    top = Vector(near[near[:, 2].argmax()]) if len(near) else hit
    kr = k["r"] * SPM
    up = Vector((0, 0, 1))
    lathe(top - up * kr * 0.35, up, [(0, -1e-4 * SPM)] + [(kr * math.sin(t), kr * (1 - math.cos(t)))
                                    for t in np.linspace(0.15, math.pi, 12)], "ShiftKnob", 0,
          inside=top + up * kr * 0.65)
    kc = top + up * kr * 0.65
    KNOBS.append({"centre": [round(kc.x, 4), round(kc.z, 4), round(-kc.y, 4)], "r": round(kr, 4)})
    print(f"{CLASS}: knob on the lever top {tuple(round(c, 3) for c in top)}")

nf = len(me.polygons)
src_obj = np.array([d.value for d in me.attributes["src_obj"].data])
WH = np.array([d.value for d in me.attributes["wheel"].data], bool)
MI = np.array([p.material_index for p in me.polygons])
C = np.array([p.center[:] for p in me.polygons])
verts = [v.co[:] for v in me.vertices]
polys = [tuple(p.vertices) for p in me.polygons]
glass_face = np.array([bool(GLASSY.search(mat_of[m])) for m in MI])
gl_idx = np.nonzero(glass_face)[0]
bvh_gl = BVHTree.FromPolygons(verts, [polys[i] for i in gl_idx], all_triangles=False) if len(gl_idx) else None
through_glass = np.zeros(nf, bool)
if bvh_gl:
    for f in range(nf):
        d = float(np.linalg.norm(C[f]))
        if d > 1e-4 and not glass_face[f]:
            h = bvh_gl.ray_cast(Vector((0, 0, 0)), Vector(C[f] / d), d - 0.01)
            through_glass[f] = h[0] is not None

looks = []
for r in CFG.get("looks", []):
    looks.append((re.compile(r["m"], re.I) if "m" in r else None, re.compile(r["o"], re.I) if "o" in r else None, r))
default = CFG.get("default_look", {"kind": "plastic", "col": "#161616"})
face_look = []
for f in range(nf):
    mname, oname = mat_of[MI[f]], names[src_obj[f]]
    pick = default
    for rm, ro, r in looks:
        if rm and not rm.search(mname):
            continue
        if ro and not ro.search(oname):
            continue
        if r.get("seen") == "direct" and through_glass[f] or r.get("seen") == "glass" and not through_glass[f]:
            continue
        if r.get("part") == "wheel" and not WH[f] or r.get("part") == "static" and WH[f]:
            continue
        pick = r
        break
    face_look.append(pick)

# One look material per (kind, colour) or per source material.
look_key = []
for f in range(nf):
    r = face_look[f]
    k = r["kind"]
    if k == "source":
        look_key.append(("source", mat_of[MI[f]]))
    else:
        col = r.get("col") or KINDS[k].get("col")
        if not col:
            m = me.materials[MI[f]]
            bc = (0.2, 0.2, 0.2)
            if m and m.node_tree:
                p = next((n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
                if p:
                    bc = tuple(p.inputs["Base Color"].default_value[:3])
            col = "#%02x%02x%02x" % tuple(int(min(1, (x ** (1 / 2.2))) * 255) for x in bc)
        look_key.append((k, col))
keys = sorted(set(look_key))
print(f"  {len(keys)} looks: " + ", ".join(f"{k}:{c}" for k, c in keys))


# ----------------------------------------------------------------------------- 2. look materials (the "high")
def lib_img(name, key, colour=False):
    path = os.path.join(LIB, f"{name}_{key}.png")
    im = bpy.data.images.load(path, check_existing=True)
    im.colorspace_settings.name = "sRGB" if colour else "Non-Color"
    return im


def find_source_maps(mname):
    """The download's own texture set for a material: files named <material>_<map> anywhere in its folder."""
    base = re.sub(r"\.\d+$", "", mname).lower()
    found = {}
    pats = {"albedo": r"(albedo|base_?colou?r|diffuse|basecolor)", "normal": r"normal", "rough": r"rough",
            "metal": r"metal", "ao": r"(_ao|ambient_?occlusion|mixed_ao)"}
    for dp, _, fs in os.walk(SRCDIR):
        for fn in fs:
            low = fn.lower()
            if not low.startswith(base + "_") or not low.endswith((".png", ".jpg", ".jpeg")):
                continue
            for k, p in pats.items():
                if k not in found and re.search(p, low[len(base):]):
                    found[k] = os.path.join(dp, fn)
    return found


def new_look(key):
    kind, arg = key
    m = bpy.data.materials.new(f"LOOK_{kind}_{arg}")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs[0], out.inputs[0])
    K = KINDS[kind]
    ch = {}                                   # channel sockets: base (colour), rough, metal (floats), for bakes
    if kind == "source":
        maps = find_source_maps(arg)
        uv = nt.nodes.new("ShaderNodeUVMap")
        uv.uv_map = me.uv_layers[0].name if me.uv_layers else ""

        def tex(path, colour):
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = bpy.data.images.load(path, check_existing=True)
            t.image.colorspace_settings.name = "sRGB" if colour else "Non-Color"
            nt.links.new(uv.outputs[0], t.inputs[0])
            return t
        src_m = bpy.data.materials.get(arg)
        if "albedo" in maps:
            base = tex(maps["albedo"], True).outputs[0]
            if "ao" in maps:
                mul = nt.nodes.new("ShaderNodeMix")
                mul.data_type, mul.blend_type = "RGBA", "MULTIPLY"
                mul.inputs[0].default_value = 1.0
                nt.links.new(base, mul.inputs[6])
                nt.links.new(tex(maps["ao"], False).outputs[0], mul.inputs[7])
                base = mul.outputs[2]
        else:
            rgb = nt.nodes.new("ShaderNodeRGB")
            p = next((n for n in src_m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None) if src_m and src_m.node_tree else None
            rgb.outputs[0].default_value = tuple(p.inputs["Base Color"].default_value) if p else (0.2, 0.2, 0.2, 1)
            base = rgb.outputs[0]
        ch["base"] = base
        for k, sock, dflt in (("rough", "Roughness", 0.5), ("metal", "Metallic", 0.0)):
            if k in maps:
                s = tex(maps[k], False).outputs[0]
            else:
                v = nt.nodes.new("ShaderNodeValue")
                v.outputs[0].default_value = dflt
                s = v.outputs[0]
            ch[k] = s
        if "normal" in maps:
            t = tex(maps["normal"], False)
            col = t.outputs[0]
            if "directx" in os.path.basename(maps["normal"]).lower():     # DirectX: green points down
                sep = nt.nodes.new("ShaderNodeSeparateColor")
                inv = nt.nodes.new("ShaderNodeMath")
                inv.operation = "SUBTRACT"
                inv.inputs[0].default_value = 1.0
                com = nt.nodes.new("ShaderNodeCombineColor")
                nt.links.new(col, sep.inputs[0])
                nt.links.new(sep.outputs[1], inv.inputs[1])
                nt.links.new(sep.outputs[0], com.inputs[0])
                nt.links.new(inv.outputs[0], com.inputs[1])
                nt.links.new(sep.outputs[2], com.inputs[2])
                col = com.outputs[0]
            nm = nt.nodes.new("ShaderNodeNormalMap")
            nm.uv_map = uv.uv_map
            nt.links.new(col, nm.inputs["Color"])
            nt.links.new(nm.outputs[0], bsdf.inputs["Normal"])
    else:
        col = nt.nodes.new("ShaderNodeRGB")
        col.outputs[0].default_value = (*hex_lin(arg), 1)
        base = col.outputs[0]
        rough = None
        if "lib" in K:
            tc = nt.nodes.new("ShaderNodeTexCoord")
            mp = nt.nodes.new("ShaderNodeMapping")
            mp.inputs["Scale"].default_value = (1 / (K["tile"] * SPM),) * 3
            nt.links.new(tc.outputs["Object"], mp.inputs[0])

            def tex(key, colour=False):
                t = nt.nodes.new("ShaderNodeTexImage")
                t.image = lib_img(K["lib"], key, colour)
                t.projection, t.projection_blend = "BOX", 0.25
                nt.links.new(mp.outputs[0], t.inputs[0])
                return t.outputs[0]
            if K.get("own"):
                base = tex("albedo", True)
            else:
                var = tex("var")
                mul = nt.nodes.new("ShaderNodeMix")
                mul.data_type, mul.blend_type = "RGBA", "MULTIPLY"
                mul.inputs[0].default_value = 1.0
                two = nt.nodes.new("ShaderNodeMath")
                two.operation = "MULTIPLY"
                two.inputs[1].default_value = 2.0
                nt.links.new(var, two.inputs[0])
                nt.links.new(col.outputs[0], mul.inputs[6])
                nt.links.new(two.outputs[0], mul.inputs[7])
                base = mul.outputs[2]
            r = tex("rough")
            if "rough" in K:
                v = nt.nodes.new("ShaderNodeValue")
                v.outputs[0].default_value = K["rough"]
                rough = v.outputs[0]
            elif "rough_mul" in K:
                mm = nt.nodes.new("ShaderNodeMath")
                mm.operation = "MULTIPLY"
                mm.inputs[1].default_value = K["rough_mul"]
                nt.links.new(r, mm.inputs[0])
                rough = mm.outputs[0]
            else:
                rough = r
            bump = nt.nodes.new("ShaderNodeBump")
            bump.inputs["Distance"].default_value = K["bump"] * SPM
            nt.links.new(tex("height"), bump.inputs["Height"])
            nt.links.new(bump.outputs[0], bsdf.inputs["Normal"])
        if rough is None:
            v = nt.nodes.new("ShaderNodeValue")
            v.outputs[0].default_value = K.get("rough", 0.5)
            rough = v.outputs[0]
        mv = nt.nodes.new("ShaderNodeValue")
        mv.outputs[0].default_value = K.get("metal", 0.0)
        ch.update(base=base, rough=rough, metal=mv.outputs[0])
    nt.links.new(ch["base"], bsdf.inputs["Base Color"])
    nt.links.new(ch["rough"], bsdf.inputs["Roughness"])
    nt.links.new(ch["metal"], bsdf.inputs["Metallic"])
    if kind == "glass":
        bsdf.inputs["Alpha"].default_value = 0.15
    m["channels"] = True
    LOOKS[key] = (m, out, bsdf, ch)
    return m


LOOKS = {}
me.materials.clear()
for k in keys:
    me.materials.append(new_look(k))
kidx = {k: i for i, k in enumerate(keys)}
me.polygons.foreach_set("material_index", [kidx[k] for k in look_key])
me.update()


def set_channel(ch):
    """Point every look material's output at one channel (as emission, for an EMIT bake) or back at the BSDF."""
    for m, out, bsdf, chs in LOOKS.values():
        nt = m.node_tree
        for lk in list(out.inputs[0].links):
            nt.links.remove(lk)
        if ch is None:
            nt.links.new(bsdf.outputs[0], out.inputs[0])
            continue
        em = nt.nodes.get("BAKE_EMIT") or nt.nodes.new("ShaderNodeEmission")
        em.name = "BAKE_EMIT"
        for lk in list(em.inputs[0].links):
            nt.links.remove(lk)
        nt.links.new(chs[ch], em.inputs[0])
        nt.links.new(em.outputs[0], out.inputs[0])


# ----------------------------------------------------------------------------- 3. parts
kind_of = np.array([k[0] for k in look_key])
part_of = np.where(WH, "Wheel", np.where(kind_of == "glass", "Glass",
                   np.where(kind_of == "paint", "Paint", np.where(kind_of == "accent", "Accent", "Shell"))))
part_of[WH & (kind_of == "glass")] = "Glass"          # gauge glass on a wheel hub: still glass, does not turn


def tris_of(faces):
    return int(sum(len(polys[f]) - 2 for f in faces))


groups = {}
for name in ("Wheel", "Paint", "Accent", "Glass", "Shell"):
    fs = np.nonzero(part_of == name)[0]
    if len(fs):
        groups[name] = fs
total = sum(tris_of(f) for n, f in groups.items() if n != "Glass")
ratio = min(1.0, TRI_TOTAL / max(total, 1))
print(f"  triangles {total} -> budget {TRI_TOTAL} (ratio {ratio:.2f})")
# The shell in pieces under the per-part limit, split by distance from the eye: near pieces get the texel density.
if "Shell" in groups:
    fs = groups.pop("Shell")
    need = max(1, math.ceil(tris_of(fs) * ratio / TRI_PART))
    order = fs[np.argsort(np.linalg.norm(C[fs], axis=1))]
    cum = np.cumsum([len(polys[f]) - 2 for f in order])
    cuts = np.searchsorted(cum, np.linspace(0, cum[-1], need + 1)[1:-1])
    for i, chunk in enumerate(np.split(order, cuts)):
        groups[f"Shell{i + 1}"] = chunk

high = shell
high.name = "HIGH"
parts = {}
for name, fs in groups.items():
    pm = me.copy()
    pm.name = name
    ob = bpy.data.objects.new(name, pm)
    sc.collection.objects.link(ob)
    keep = np.zeros(nf, bool)
    keep[fs] = True
    b = bmesh.new()
    b.from_mesh(pm)
    b.faces.ensure_lookup_table()
    bmesh.ops.delete(b, geom=[f for f in b.faces if not keep[f.index]], context="FACES")
    bmesh.ops.delete(b, geom=[v for v in b.verts if not v.link_faces], context="VERTS")
    bmesh.ops.triangulate(b, faces=b.faces[:])
    b.to_mesh(pm)
    b.free()
    t = len(pm.polygons)
    budget = TRI_PART if name != "Glass" else 6000
    target = min(budget, int(t * ratio)) if name != "Glass" else min(t, budget)
    if t > target:
        mod = ob.modifiers.new("dec", "DECIMATE")
        mod.ratio = target / t
        mod.use_collapse_triangulate = True
        bpy.context.view_layer.objects.active = ob
        bpy.ops.object.modifier_apply(modifier="dec")
    parts[name] = ob
    print(f"  part {name}: {t} -> {len(pm.polygons)} triangles")


# ----------------------------------------------------------------------------- 4. UVs, weighted by nearness
def unwrap(ob):
    pm = ob.data
    while pm.uv_layers:
        pm.uv_layers.remove(pm.uv_layers[0])
    pm.uv_layers.new(name="UVMap")
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(55), island_margin=0.0, area_weight=0.0, scale_to_bounds=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    # Scale each UV island by how near the eye it is: texels where the driver looks closely.
    b = bmesh.new()
    b.from_mesh(pm)
    uvl = b.loops.layers.uv.active
    b.faces.ensure_lookup_table()
    seen = set()
    for f0 in b.faces:
        if f0.index in seen:
            continue
        isl, stack = [], [f0]
        seen.add(f0.index)
        while stack:
            f = stack.pop()
            isl.append(f)
            for lp in f.loops:
                for other in lp.edge.link_loops:
                    g = other.face
                    if g.index in seen:
                        continue
                    # same island when the shared edge has the same UVs on both sides
                    a0, a1 = lp[uvl].uv, lp.link_loop_next[uvl].uv
                    o0, o1 = other.link_loop_next[uvl].uv, other[uvl].uv
                    if (a0 - o0).length < 1e-6 and (a1 - o1).length < 1e-6:
                        seen.add(g.index)
                        stack.append(g)
        d = sum((f.calc_center_median().length for f in isl)) / len(isl) / SPM
        k = max(0.35, min(2.2, 0.75 / max(d, 0.05)))
        cen = sum((lp[uvl].uv for f in isl for lp in f.loops), Vector((0, 0))) / sum(len(f.loops) for f in isl)
        for f in isl:
            for lp in f.loops:
                lp[uvl].uv = cen + (lp[uvl].uv - cen) * k
    b.to_mesh(pm)
    b.free()
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(rotate=True, margin=0.004, scale=True, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")


for name, ob in parts.items():
    if name != "Glass":
        unwrap(ob)

# ----------------------------------------------------------------------------- 5. bake
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.render.bake.margin = 6
sc.world = sc.world or bpy.data.worlds.new("W")
sc.world.light_settings.distance = 0.45 * SPM          # ambient occlusion reach: about a hand's span
MAPS = {}


def bake_target(ob, key, size, colour):
    im = bpy.data.images.new(f"{ob.name}_{key}", size, size, alpha=False, float_buffer=False)
    im.colorspace_settings.name = "sRGB" if colour else "Non-Color"
    m = bpy.data.materials.new(f"BAKE_{ob.name}_{key}")
    m.use_nodes = True
    t = m.node_tree.nodes.new("ShaderNodeTexImage")
    t.image = im
    m.node_tree.nodes.active = t
    ob.data.materials.clear()
    ob.data.materials.append(m)
    return im


def bake(ob, key, typ, colour, size, selected=True, samples=4 if FAST else 12):
    im = bake_target(ob, key, size, colour)
    sc.cycles.samples = samples
    bpy.ops.object.select_all(action="DESELECT")
    if selected:
        high.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    kw = dict(type=typ, use_selected_to_active=selected, margin=6)
    if selected:
        kw.update(cage_extrusion=0.015, max_ray_distance=0.06)
    if typ == "NORMAL":
        kw.update(normal_space="TANGENT")
    bpy.ops.object.bake(**kw)
    px = np.empty(size * size * 4, np.float32)
    im.pixels.foreach_get(px)
    MAPS.setdefault(ob.name, {})[key] = px.reshape(size, size, 4)[..., :3].copy()
    return im


for name, ob in parts.items():
    if name == "Glass":
        continue
    size = TEX if name.startswith(("Shell", "Wheel")) else TEX // 2
    set_channel("base")
    bake(ob, "base", "EMIT", True, size)
    set_channel("rough")
    bake(ob, "rough", "EMIT", False, size)
    set_channel("metal")
    bake(ob, "metal", "EMIT", False, size)
    set_channel(None)
    bake(ob, "normal", "NORMAL", False, size)
    print(f"  baked {name} ({size}px)")

# Ambient occlusion: each low part among all the low parts (the high, which they copy, is hidden from rays).
high.hide_render = True
for name, ob in parts.items():
    if name == "Glass":
        continue
    size = MAPS[name]["base"].shape[0]
    bake(ob, "ao", "AO", False, size, selected=False, samples=48 if FAST else 160)
high.hide_render = False

# ----------------------------------------------------------------------------- 6. final materials, export
os.makedirs(os.path.join(OUT, CLASS + "_tex"), exist_ok=True)


def save_png(arr, path, colour):
    im = bpy.data.images.new(os.path.basename(path), arr.shape[1], arr.shape[0], alpha=False)
    im.colorspace_settings.name = "sRGB" if colour else "Non-Color"
    px = np.concatenate([arr, np.ones(arr.shape[:2] + (1,))], 2).astype(np.float32)
    im.pixels.foreach_set(px.ravel())
    im.filepath_raw = path
    im.file_format = "PNG"
    im.save()
    return im


def blur(a, sigma):
    k = np.exp(-0.5 * (np.arange(-3, 4) / sigma) ** 2)
    k /= k.sum()
    for ax in (0, 1):
        a = sum(np.roll(a, i - 3, axis=ax) * k[i] for i in range(7))
    return a


info = {"class": CLASS, "car": META["car"], "studs_per_m": SPM, "parts": {}}
for name, ob in parts.items():
    m = bpy.data.materials.new("M_" + name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    ob.data.materials.clear()
    ob.data.materials.append(m)
    if name == "Glass":
        bsdf.inputs["Base Color"].default_value = (0.02, 0.025, 0.03, 1)
        bsdf.inputs["Roughness"].default_value = 0.05
    else:
        mp = MAPS[name]
        ao = blur(mp["ao"][..., :1], 1.4)                  # the sampled occlusion is grainy; its shape is soft
        tinted = name in ("Paint", "Accent")
        base = mp["base"] * (0.3 + 0.7 * ao)              # contact shadows (Roblox's own are soft and sparse)
        if tinted:
            base = np.repeat(np.clip(0.3 + 0.7 * ao, 0, 1), 3, 2) * mp["base"].mean(2, keepdims=True)
        d = os.path.join(OUT, CLASS + "_tex")
        imgs = {k: save_png(v, os.path.join(d, f"{name}_{k}.png"), k == "base")
                for k, v in (("base", base), ("normal", mp["normal"]), ("rough", mp["rough"]), ("metal", mp["metal"]))}

        def t(key):
            n = nt.nodes.new("ShaderNodeTexImage")
            n.image = imgs[key]
            return n
        nt.links.new(t("base").outputs[0], bsdf.inputs["Base Color"])
        nt.links.new(t("rough").outputs[0], bsdf.inputs["Roughness"])
        nt.links.new(t("metal").outputs[0], bsdf.inputs["Metallic"])
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(t("normal").outputs[0], nm.inputs["Color"])
        nt.links.new(nm.outputs[0], bsdf.inputs["Normal"])
    co = np.array([v.co[:] for v in ob.data.vertices])
    lo, hi = co.min(0), co.max(0)
    c = (lo + hi) / 2
    info["parts"][name] = {"tris": len(ob.data.polygons), "tint": name in ("Paint", "Accent"),
                           # the game's frame: x right, y up, -z forward (Blender y forward -> -z)
                           "centre": [round(c[0], 4), round(c[2], 4), round(-c[1], 4)],
                           "size": [round(hi[0] - lo[0], 4), round(hi[2] - lo[2], 4), round(hi[1] - lo[1], 4)]}
w = META["wheel"]
info["wheel"] = {"pivot": [w["pivot"][0], w["pivot"][2], -w["pivot"][1]],
                 "axis": [w["axis"][0], w["axis"][2], -w["axis"][1]], "radius": w["radius"]}
bpy.data.objects.remove(high, do_unlink=True)
bpy.ops.object.select_all(action="DESELECT")
for ob in parts.values():
    ob.select_set(True)
bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, CLASS + ".glb"), export_format="GLB", use_selection=True,
                          export_image_format="AUTO", export_apply=True)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, CLASS + "_final.blend"))
info["knobs"] = KNOBS
info["tris"] = sum(p["tris"] for p in info["parts"].values())
with open(os.path.join(OUT, CLASS + ".json.tmp"), "w") as f:
    json.dump(info, f, indent=1)
os.replace(os.path.join(OUT, CLASS + ".json.tmp"), os.path.join(OUT, CLASS + ".json"))
print(f"  {CLASS}.glb: {info['tris']} triangles, parts {list(info['parts'])}")
