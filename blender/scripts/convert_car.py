"""
Convert any third-party car model into a Surge Rush game car (flat role colours, city-matched detail level,
our cockpit kit fitted to the measured cabin).

    python convert_car.py <car_id> [roles]

<car_id> is a key in cars.json. With "roles" it stops after the role split (saves <stem>_roles.blend and
prints every material with its role, face count and position) for checking the mapping.

Output (blender/exports/cars/): <Stem>.fbx, <Stem>.blend, <Stem>_preview.blend
Naming follows VehicleFactory.rigImported: Shell, Trim, Chrome, Glass, Plate, HeadLens_L/R, Light_Head_L/R,
TailLens_L/R, Light_Tail_L/R, Wheel_FL..RR (+ _Rim, _Disc), Interior*, SteeringWheel*, seat markers.
"""
import json
import math
import os
import re
import sys

import bpy  # noqa: F401  (must come before bmesh)
import bmesh
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree  # noqa: E402
from mathutils.kdtree import KDTree  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asset_io  # noqa: E402
import interior_kit  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
CAR_ID = args[0]
STAGE = args[1] if len(args) > 1 else "all"
with open(os.path.join(HERE, "cars.json")) as fh:
    SPEC = json.load(fh)[CAR_ID]
STEM = SPEC["stem"]
STYLE = SPEC.get("style", "modern")            # modern | super | vintage
OUT = os.path.join(ROOT, "blender", "exports", "cars")
os.makedirs(OUT, exist_ok=True)

# ----------------------------------------------------------------------------- roles
# First match wins. Matched against "<object name>|<material name>" in lower case.
DEFAULT_ROLES = [
    (r"badge|emblem|logo|lettering|decal|sticker|brembo_logo|desirefx", "drop"),
    (r"engine|chassis|suspension|driveshaft|halfshaft|\bdiff\b|differential|radiator|intercooler|fueltank|heatshield|undertray|"
     r"lowerarm|upperarm|_hub|mechanical|exhaust_manifold|bastion|shock|spring|strut", "drop"),
    (r"caliper", "trim"),
    (r"brake(?!.?light)|disc\b|disk", "disc"),
    (r"tyre|tire|rubber|gar_gum|pneu", "tyre"),
    (r"\brim|(?<!t)rim\b|(?<!steering)(?<!steering[_ ])wheel(?!.*steer)(?![ _]?(well|hous|arch))|alloy|roda|felg", "rim"),
    (r"head.?light.*glass|headlights_glass|lights_and_glass_transp", "head"),
    (r"tail.?light|brake.?light|red_car_lights|taillights|rear_?light|reverse", "tail"),
    (r"head.?light|projector|fog|blinker|turn_signal|indicator|reflector|lamp", "head"),
    (r"(?<![a-z])int_|interior|seat|carpet|leather|\bdash|steer|display|lcd|(?<!wind)screen|cintur|belt|velvet|skin|speaker|cuciture|"
     r"alcantara|pedal|gear|headliner|console|_pad_|door_in|roof_in|mirror_in|cabin|bowers|amb\b|ambient", "interior"),
    (r"plate|numberplate", "plate"),
    (r"glass|window|windshield|windscreen|\bvd\b|clear_glass|translucent", "glass"),
    (r"chrome|\bchr|alumin|_alu|silver|metal", "chrome"),
    (r"paint|body|carr\b|bodymat|shell|car_paint|color_a", "paint"),
    (r"bottom|under|floor", "under"),
]
FACE_BUDGET = {"paint": 18000, "trim": 9000, "chrome": 4000, "glass": 2500, "head": 2400, "tail": 2000,
               "rim": 2400, "disc": 300, "plate": 200, "under": 1500}
ROLES = [(re.compile(p, re.I), r) for p, r in SPEC.get("roles", [])] + [(re.compile(p, re.I), r) for p, r in DEFAULT_ROLES]
DROP_OBJ = re.compile(SPEC["drop_obj"], re.I) if SPEC.get("drop_obj") else None


def role_for(obj_name, mat_name):
    key = f"{obj_name}|{mat_name}".lower()
    for rx, role in ROLES:
        if rx.search(key):
            return role
    return SPEC.get("default_role", "trim")


# ----------------------------------------------------------------------------- 1. load, bake world space
SRC = os.path.join(ROOT, "assets_src", SPEC["src"])
if not os.path.exists(SRC):  # archive unpacked in place instead of into a folder of its own name
    SRC = os.path.join(os.path.dirname(os.path.dirname(SRC)), os.path.basename(SRC))
asset_io.load_any(SRC)
asset_io.relink_images(asset_io.asset_root(SRC))
scene = bpy.context.scene
dg = bpy.context.evaluated_depsgraph_get()

def flatten_logo(me, box, ring=0.05):
    """A brand logo modelled into a panel (no piece of its own to drop: the Logan's Renault diamond is a recess in
    the grille bar). Vertices inside box (source world units, [[x,y,z],[x,y,z]]) move onto the plane fitted to the
    vertices of outward faces just around it (a quadric: the surface curves a little), so the shape is pressed flat
    into the surrounding surface. Returns {vertex index: the fitted surface's normal there} for the moved vertices:
    their shading must follow the new surface (per-face normals showed facets, averaged ones a ghost outline)."""
    lo, hi = Vector(box[0]), Vector(box[1])
    inside = lambda p, m=0.0: all(lo[i] - m <= p[i] <= hi[i] + m for i in range(3))
    ins = [v.index for v in me.vertices if inside(v.co)]
    near = [p for p in me.polygons if any(inside(me.vertices[i].co, ring) and not inside(me.vertices[i].co)
                                          for i in p.vertices)]
    if not ins or not near:
        return {}
    up = sum((p.normal * p.area for p in near), Vector()).normalized()      # the surrounding surface's facing
    rim = {i for p in near if p.normal @ up > 0.8 for i in p.vertices
           if inside(me.vertices[i].co, ring) and not inside(me.vertices[i].co)}   # not the bar's side walls
    if len(rim) < 3:
        return {}
    pts = np.array([me.vertices[i].co[:] for i in rim])
    c = pts.mean(axis=0)
    u0, _, n = np.linalg.svd(pts - c)[2]          # plane axes; the surface's gentle curve as a quadric over them
    v0 = np.cross(n, u0)

    def basis(P):
        q = P - c
        u, v = q @ u0, q @ v0
        return np.stack([np.ones_like(u), u, v, u * u, u * v, v * v], 1)
    coef = np.linalg.lstsq(basis(pts), (pts - c) @ n, rcond=None)[0]
    P = np.array([me.vertices[i].co[:] for i in ins])
    P -= np.outer((P - c) @ n - basis(P) @ coef, n)
    for i, co in zip(ins, P):
        me.vertices[i].co = co
    me.update()
    u, v = (P - c) @ u0, (P - c) @ v0
    du = coef[1] + 2 * coef[3] * u + coef[4] * v
    dv = coef[2] + coef[4] * u + 2 * coef[5] * v
    N = n[None] - du[:, None] * u0[None] - dv[:, None] * v0[None]
    N /= np.linalg.norm(N, axis=1, keepdims=True)
    N *= np.sign(N @ np.array(up[:]))[:, None]    # facing out, like the surface around it
    return {i: Vector(nv) for i, nv in zip(ins, N)}


def _load_tex_roles():
    """tex_role: one material that covers paint, chrome and lamps alike (the Mustang) is split by its own texture
    maps: [{"mat": regex, "file": image under the asset folder, "min": 0..1, "role"}], first match wins. A face takes
    the role where the map's brightest channel at the face's UV centre reaches min."""
    out = []
    for t in SPEC.get("tex_role", []):
        path = next((os.path.join(d, f) for d, _, fs in os.walk(asset_io.asset_root(SRC)) for f in fs
                     if f.lower() == t["file"].lower()), None)
        if not path:
            raise SystemExit(f"tex_role: {t['file']} not found under the asset folder")
        img = bpy.data.images.load(path)
        w, h = img.size
        px = np.empty(w * h * 4, np.float32)
        img.pixels.foreach_get(px)
        out.append((re.compile(t["mat"], re.I), px.reshape(h, w, 4)[..., :3].max(2), t["min"], t["role"]))
        bpy.data.images.remove(img)
    return out


TEX_ROLES = _load_tex_roles()


def _tex_role(f, uv, mn):
    for rx, img, lo, r in TEX_ROLES:
        if uv is not None and rx.search(mn):
            u = sum((l[uv].uv for l in f.loops), Vector((0, 0))) / len(f.loops)
            h, w = img.shape
            if img[int(u.y % 1.0 * (h - 1)), int(u.x % 1.0 * (w - 1))] >= lo:
                return r
    return None


role_bm = {}               # role -> bmesh (world space)
mat_report = {}            # (role, mat) -> [faces, centroid sum]
obj_info = []              # (name, centre, size, faces, slot roles) for spotting badges
for o in list(scene.objects):
    if o.type != "MESH" or (DROP_OBJ and DROP_OBJ.search(o.name)) or o.hide_render:
        continue
    ev = o.evaluated_get(dg)
    me = bpy.data.meshes.new_from_object(ev, preserve_all_data_layers=False, depsgraph=dg)
    me.transform(o.matrix_world)
    if o.matrix_world.determinant() < 0:   # a mirrored part (e.g. the right wheels): transform() keeps the winding
        me.flip_normals()
        print(f"  {o.name}: mirrored in the source, faces turned back")
    _flat = {}
    for _fl in SPEC.get("flatten", []):
        if re.search(_fl["obj"], o.name, re.I):
            _flat.update(flatten_logo(me, _fl["box"]))
            print(f"  {o.name}: {len(_flat)} vertices of a modelled logo pressed flat")
    # how the source is meant to be shaded (its authored or smoothing-group normals), kept per face corner so the
    # decimated body can be shaded the same way (transfer_normals)
    _cn = me.corner_normals
    if len(_cn):
        _a = me.attributes.new("src_n", "FLOAT_VECTOR", "CORNER")
        _vn = [c for n in _cn for c in n.vector]
        for _li, _lp in enumerate(me.loops):   # a pressed-flat logo keeps no authored shading of its old shape
            if _lp.vertex_index in _flat:
                _vn[3 * _li:3 * _li + 3] = _flat[_lp.vertex_index][:]
        _a.data.foreach_set("vector", _vn)
    slot_roles = {}
    for i, slot in enumerate(o.material_slots or [None]):
        mn = slot.material.name if slot and slot.material else ""
        slot_roles[i] = (role_for(o.name, mn), mn)
    bm = bmesh.new()
    bm.from_mesh(me)
    _boxed = set()   # drop_box: a brand mark modelled into a shared material, as pieces wholly inside a box (source m)
    for _db in SPEC.get("drop_box", []):
        if not re.search(_db["obj"], o.name, re.I):
            continue
        _lo, _hi = Vector(_db["box"][0]), Vector(_db["box"][1])
        _seen = set()
        for _f0 in bm.faces:
            if _f0 in _seen:
                continue
            _isl, _st = [], [_f0]
            _seen.add(_f0)
            while _st:
                _f = _st.pop()
                _isl.append(_f)
                for _e in _f.edges:
                    _st += [g for g in _e.link_faces if g not in _seen and not _seen.add(g)]
            if all(_lo[i] <= v.co[i] <= _hi[i] for f in _isl for v in f.verts for i in range(3)):
                _boxed |= {f.index for f in _isl}
        print(f"  {o.name}: {len(_boxed)} faces of brand marks inside a drop box")
    if bm.verts:
        vs = [v.co for v in bm.verts]
        olo = Vector([min(v[i] for v in vs) for i in range(3)])
        ohi = Vector([max(v[i] for v in vs) for i in range(3)])
        obj_info.append((o.name, (olo + ohi) / 2, ohi - olo, len(bm.faces), slot_roles))
    # role_box: a brand shape that is part of a bigger piece (the Duster's shield outline in the grille frame) takes
    # another role inside a box, by material: [{"obj", "mat", "box": [[x,y,z],[x,y,z]] (source m), "role"}]
    _rbox = [(Vector(b["box"][0]), Vector(b["box"][1]), b["mat"], b["role"]) for b in SPEC.get("role_box", [])
             if re.search(b["obj"], o.name, re.I)]
    by_role = {}
    _uv = bm.loops.layers.uv.active
    for f in bm.faces:
        r, mn = slot_roles.get(f.material_index, ("trim", ""))
        r = _tex_role(f, _uv, mn) or r
        if f.index in _boxed:
            r = "drop"
        for _lo, _hi, _mp, _r in _rbox:
            if re.search(_mp, mn, re.I) and all(_lo[i] <= f.calc_center_median()[i] <= _hi[i] for i in range(3)):
                r = _r
        by_role.setdefault(r, []).append(f)
        rep = mat_report.setdefault((r, mn), [0, Vector(), set()])
        rep[0] += 1
        rep[1] += f.calc_center_median()
        rep[2].add(o.name)
    for r, faces in by_role.items():
        if r == "drop" or r == "interior" and STAGE != "roles":
            continue
        sub = bm.copy()
        keep = set(f.index for f in faces)
        sub.faces.ensure_lookup_table()
        bmesh.ops.delete(sub, geom=[f for f in sub.faces if f.index not in keep], context="FACES")
        tmp = bpy.data.meshes.new("tmp")
        sub.to_mesh(tmp)
        sub.free()
        dst = role_bm.setdefault(r, bmesh.new())
        dst.from_mesh(tmp)          # appends
        bpy.data.meshes.remove(tmp)
    bm.free()
    bpy.data.meshes.remove(me)

for o in list(bpy.data.objects):
    bpy.data.objects.remove(o, do_unlink=True)


# add_glass: a window the source leaves open (the ZIS's side windows): clear panes from cars.json, mirrored to both
# sides, so the cabin is closed like every other car's. [{"pts": [[x, y, z], ...]}] source metres, the +x side.
for _ag in SPEC.get("add_glass", []):
    _gb = role_bm.setdefault("glass", bmesh.new())
    for _s in (1, -1):
        _vs = [_gb.verts.new((_s * x, y, z)) for x, y, z in _ag["pts"]]
        bmesh.ops.triangulate(_gb, faces=[_gb.faces.new(_vs if _s > 0 else _vs[::-1])])
    print(f"  added glass: a {len(_ag['pts'])}-sided pane each side")


# ----------------------------------------------------------------------------- 2. orient + scale
def all_verts():
    for r, bm in role_bm.items():
        if r in ("interior",):
            continue
        for v in bm.verts:
            yield v.co


pts = np.array([tuple(c) for c in all_verts()])
lo, hi = pts.min(0), pts.max(0)
ext = hi - lo
long_axis = 0 if ext[0] > ext[1] else 1


def centroid(role):
    bm = role_bm.get(role)
    if not bm or not bm.verts:
        return None
    return sum((v.co for v in bm.verts), Vector()) / len(bm.verts)


front = SPEC.get("front")          # "+X", "-X", "+Y", "-Y"
if not front:
    h, t = centroid("head"), centroid("tail")
    if h is None or t is None:
        raise SystemExit("cannot detect front: set 'front' in cars.json")
    d = (h - t)[long_axis]
    front = ("+" if d > 0 else "-") + "XY"[long_axis]
yaw = {"+Y": 0, "-Y": 180, "+X": 90, "-X": -90}[front]
R = Matrix.Rotation(math.radians(yaw), 4, "Z")
length_src = ext[long_axis]
height_src = ext[2]
length_m = SPEC["length_m"]
height_m = height_src * length_m / length_src
spm = SPEC.get("studs_per_m") or max(3.0, min(3.7, 4.3 / height_m))
S = spm * length_m / length_src
centre = Vector(((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, lo[2]))
XF = R @ Matrix.Scale(S, 4) @ Matrix.Translation(-centre)
R3 = R.to_3x3()
for bm in role_bm.values():
    bm.transform(XF)
    _lay = bm.loops.layers.float_vector.get("src_n")
    if _lay is not None and yaw:              # the stored source normals turn with the car
        for f in bm.faces:
            for lp in f.loops:
                lp[_lay] = R3 @ lp[_lay]
print(f"front {front}  length {length_m} m  height {height_m:.2f} m  studs/m {spm:.2f}  scale {S:.4f}")

# ground on the tyres
tyre = role_bm.get("tyre")
zmin = min(v.co.z for v in tyre.verts) if tyre else min(v.co.z for bm in role_bm.values() for v in bm.verts)
for bm in role_bm.values():
    bmesh.ops.translate(bm, verts=bm.verts, vec=Vector((0, 0, -zmin)))


SRC_TAGS = {"source": 0, "backing": 3, "seal": 4, "seal_inside": 5, "hole_plug": 6, "liner": 7, "back_copy": 8}


def tag_source(o, what):
    """Mark every face of o with where it came from (face attribute "src_tag", see SRC_TAGS). Survives joins and
    bmesh round trips, so a debug preview can colour the exported geometry itself by origin."""
    if o is None or not len(o.data.polygons):
        return
    a = o.data.attributes.get("src_tag") or o.data.attributes.new("src_tag", "INT", "FACE")
    a.data.foreach_set("value", [SRC_TAGS[what]] * len(o.data.polygons))


def to_obj(name, bm, free=False):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    if free:
        bm.free()
    o = bpy.data.objects.new(name, me)
    scene.collection.objects.link(o)
    return o


# "lamp": one material shared by the front and rear lamps (common in hobby models). Front half -> head, rear -> tail.
if "lamp" in role_bm:
    lbm = role_bm.pop("lamp")
    lbm.faces.ensure_lookup_table()
    for role, pred in (("head", lambda y: y > 0), ("tail", lambda y: y <= 0)):
        tmp = lbm.copy()
        tmp.faces.ensure_lookup_table()
        bmesh.ops.delete(tmp, geom=[f for f in tmp.faces if not pred(f.calc_center_median().y)], context="FACES")
        me = bpy.data.meshes.new("tmp")
        tmp.to_mesh(me)
        tmp.free()
        role_bm.setdefault(role, bmesh.new()).from_mesh(me)
        bpy.data.meshes.remove(me)
    lbm.free()

# glass below the hood line is a lamp lens, not a window
if "glass" in role_bm:
    gbm = role_bm["glass"]
    car_h = max(v.co.z for bm in role_bm.values() for v in bm.verts)
    tys = [v.co.y for v in role_bm["tyre"].verts] if "tyre" in role_bm else [0.0]
    ty_mid = (max(tys) + min(tys)) / 2
    f_axle = sum(y for y in tys if y > ty_mid) / max(1, sum(1 for y in tys if y > ty_mid))
    r_axle = sum(y for y in tys if y <= ty_mid) / max(1, sum(1 for y in tys if y <= ty_mid))
    low = [f for f in gbm.faces if f.calc_center_median().z < 0.55 * car_h or f.calc_center_median().y > f_axle + 0.6]
    for role, pred in (("head", lambda f: f.calc_center_median().y > 0), ("tail", lambda f: f.calc_center_median().y <= 0)):
        sel = [f for f in low if pred(f)]
        if sel:
            tmp = gbm.copy()
            keep = set(f.index for f in sel)
            tmp.faces.ensure_lookup_table()
            bmesh.ops.delete(tmp, geom=[f for f in tmp.faces if f.index not in keep], context="FACES")
            me = bpy.data.meshes.new("tmp")
            tmp.to_mesh(me)
            tmp.free()
            role_bm.setdefault(role, bmesh.new()).from_mesh(me)
            bpy.data.meshes.remove(me)
    bmesh.ops.delete(gbm, geom=low, context="FACES")
    print(f"  {len(low)} low glass faces moved to lamps")
    # a clear piece smaller than any window or lamp is a badge's domed cover (its logo is already dropped)
    _key = lambda v: (round(v.co.x, 3), round(v.co.y, 3), round(v.co.z, 3))
    _parent = {}

    def _find(k):
        while _parent.setdefault(k, k) != k:
            _parent[k] = _parent[_parent[k]]
            k = _parent[k]
        return k
    for f in gbm.faces:
        ks = [_key(v) for v in f.verts]
        for k in ks[1:]:
            _parent[_find(k)] = _find(ks[0])
    _isl = {}
    for f in gbm.faces:
        _isl.setdefault(_find(_key(f.verts[0])), []).append(f)
    _small = []
    for faces in _isl.values():
        cs = [v.co for f in faces for v in f.verts]
        ext = max(max(c[i] for c in cs) - min(c[i] for c in cs) for i in range(3))
        if ext < 0.6:
            _small += faces
    if _small:   # the cover usually plugs a hole in the panel: turn it into paint (a smooth debadged plug), never drop it
        gbm.faces.index_update()
        tmp = gbm.copy()
        keep = set(f.index for f in _small)
        tmp.faces.ensure_lookup_table()
        bmesh.ops.delete(tmp, geom=[f for f in tmp.faces if f.index not in keep], context="FACES")
        me = bpy.data.meshes.new("tmp")
        tmp.to_mesh(me)
        tmp.free()
        role_bm.setdefault("paint", bmesh.new()).from_mesh(me)
        bpy.data.meshes.remove(me)
        bmesh.ops.delete(gbm, geom=_small, context="FACES")
    print(f"  {len(_small)} faces of small clear pieces (badge covers) turned into paint")

# "cabin_or_trim": one dark material used both for a crude cabin filler and for outside parts (wheel-arch liners,
# grille slots, the cowl under the windshield). A face within the windows' length that no one outside sees except
# through window glass is filler: it goes with the source interior (replaced by the pipeline's own); a face seen
# directly, or through a lamp lens, is trim. Left as trim, the filler stood in the cabin and the cabin width was
# measured off it (V60: 0.4 studs); "closed in on all sides" took the cowl too and opened a slot at the windshield base.
if "cabin_or_trim" in role_bm:
    import visibility
    from mathutils.bvhtree import BVHTree
    _cbm = role_bm.pop("cabin_or_trim")
    _shell, _clear = bmesh.new(), []          # _clear: per shell face, 1 window glass, 2 lamp lens, 0 opaque
    for _r in ("paint", "trim", "chrome", "glass", "plate", "head", "tail", "under", "cabin_or_trim"):
        _src = _cbm if _r == "cabin_or_trim" else role_bm.get(_r)
        if _src is not None:
            _m = bpy.data.meshes.new("tmp")
            _src.to_mesh(_m)
            _shell.from_mesh(_m)
            _clear += [{"glass": 1, "head": 2, "tail": 2}.get(_r, 0)] * len(_m.polygons)
            bpy.data.meshes.remove(_m)
    _tree = BVHTree.FromBMesh(_shell)
    _shell.free()
    _gy = [v.co.y for v in role_bm["glass"].verts] if "glass" in role_bm else [0.0]
    _dirs = visibility.sphere_dirs(512, min_z=-1.1)   # from below too: the floor's underside is outside

    def _seen_bare(c, d):
        """A viewer far out along d sees the point c, not through window glass."""
        org = c + d * 1e-3
        for _ in range(16):
            h = _tree.ray_cast(org, d)
            if h[0] is None:
                return True                    # out in the open, no window between
            if _clear[h[2]] != 2:
                return False                   # blocked, or seen through a window (the cabin)
            org = h[0] + d * 1e-3              # a lamp lens: looked through, keeps going
        return False

    _inner = [f for f in _cbm.faces if min(_gy) < f.calc_center_median().y < max(_gy)
              and not any(_seen_bare(q, d) for q in [f.calc_center_median()] + [f.calc_center_median().lerp(v.co, 0.85)
                                                                               for v in f.verts] for d in _dirs)]
    _in = set(_inner)
    _parts = {"trim": [f for f in _cbm.faces if f not in _in]}
    if STAGE == "roles":
        _parts["interior"] = _inner
    _cbm.faces.index_update()
    for _r, _sel in _parts.items():
        _keep = {f.index for f in _sel}
        _tmp = _cbm.copy()
        _tmp.faces.ensure_lookup_table()
        bmesh.ops.delete(_tmp, geom=[f for f in _tmp.faces if f.index not in _keep], context="FACES")
        _m = bpy.data.meshes.new("tmp")
        _tmp.to_mesh(_m)
        _tmp.free()
        role_bm.setdefault(_r, bmesh.new()).from_mesh(_m)
        bpy.data.meshes.remove(_m)
    print(f"  cabin_or_trim: {len(_inner)} faces of cabin filler go with the interior, {len(_cbm.faces) - len(_inner)} stay trim")
    _cbm.free()


def debadge(max_m=0.25, flush_m=0.04, thin_m=0.01, logo_m=0.2, min_faces=20, centre_m=0.25):
    """Badges on a body modelled as one mesh (names can't find them): small chrome pieces stuck on the paint
    (lettering, model plates: paper thin; brand logos: small, on the centre line) are dropped. Repainted, raised
    letters still read as text in the body colour (the Civic's "Type R"); the panel lies under them, and a hole a
    badge leaves is closed by fill_see_through_holes. Only detailed pieces: long trim strips are split into 2-face
    segments, mirror glass and lamp bezels are thick. Chrome near the centre line may also sit on black trim: a logo
    on the grille (Trailo's H, 0.18 m wide), lettering on a tailgate strip (Nordvik's, letters of 26 faces)."""
    if "paint" not in role_bm:
        return 0
    from mathutils.bvhtree import BVHTree
    paint = BVHTree.FromBMesh(role_bm["paint"])
    trim_t = BVHTree.FromBMesh(role_bm["trim"]) if "trim" in role_bm else None
    n, logos = 0, []
    for role in ("chrome", "trim"):
        bm = role_bm.get(role)
        if not bm:
            continue
        bm.faces.ensure_lookup_table()
        seen, picked = set(), []
        for f0 in bm.faces:
            if f0.index in seen:
                continue
            isl, st = [], [f0]
            seen.add(f0.index)
            while st:
                f = st.pop()
                isl.append(f)
                for e in f.edges:
                    for g in e.link_faces:
                        if g.index not in seen:
                            seen.add(g.index)
                            st.append(g)
            vs = {v for f in isl for v in f.verts}
            ext = [max(v.co[i] for v in vs) - min(v.co[i] for v in vs) for i in range(3)]
            cx = (max(v.co.x for v in vs) + min(v.co.x for v in vs)) / 2
            thin = min(ext) <= thin_m * spm
            logo = role == "chrome" and abs(cx) < 0.05 * spm and max(ext) < logo_m * spm
            # trim needs more detail: the X7's 1 cm black bits are inserts filling holes in its doors, not stickers
            big_enough = len(isl) >= (min_faces if role == "chrome" else 100) and max(ext) >= (0.02 if role == "chrome" else 0.03) * spm
            lo = [min(v.co[i] for v in vs) - 0.01 * spm for i in range(3)]
            hi = [max(v.co[i] for v in vs) + 0.01 * spm for i in range(3)]
            # the black inlay of a dropped logo (the Civic's tailgate H) is a few small trim pieces inside its outline
            inlay = role == "trim" and any(all(a[i] <= lo[i] + 0.02 * spm and hi[i] - 0.02 * spm <= b[i]
                                               for i in range(3)) for a, b in logos)
            if inlay:
                picked += isl
                continue
            if not big_enough or max(ext) > max_m * spm or not (thin or logo):
                continue
            on_trim = (role == "chrome" and trim_t is not None and (logo or abs(cx) < centre_m * spm)
                       and all(trim_t.find_nearest(v.co, flush_m * spm)[0] is not None for v in vs))
            if on_trim or all((paint.find_nearest(v.co, flush_m * spm)[0] is not None) for v in vs):
                picked += isl
                if logo:
                    logos.append((lo, hi))
        if picked:
            bmesh.ops.delete(bm, geom=picked, context="FACES")
            n += len(picked)
    return n


print(f"  {debadge()} faces of badges stuck on the paint dropped")

if STAGE == "roles":
    for r, bm in role_bm.items():
        to_obj("ROLE_" + r, bm)
    print("\nROLE TABLE")
    for (r, mn), (n, s, objs) in sorted(mat_report.items(), key=lambda kv: (kv[0][0], -kv[1][0])):
        c = XF @ (s / n)
        on = sorted(objs)[0] + (f" +{len(objs) - 1}" if len(objs) > 1 else "")
        print(f"  {r:9} {n:7d}  {mn[:34]:34} {on[:34]:34} ({c.x:+.1f},{c.y:+.1f},{c.z - zmin:+.1f})")
    print("\nSMALL CENTRE-LINE PARTS (badge candidates)")
    for name, c, sz, nf, sr in obj_info:
        c2, sz2 = XF @ c, (R @ (sz * S).to_4d()).to_3d()
        if abs(c2.x) < 0.8 and max(abs(sz2.x), abs(sz2.y), abs(sz2.z)) < 1.6:
            print(f"  {name:28} faces {nf:6d}  at ({c2.x:+.2f},{c2.y:+.2f},{c2.z - zmin:+.2f})  size {abs(sz2.x):.2f}x{abs(sz2.y):.2f}x{abs(sz2.z):.2f}  "
                  + ",".join(sorted({r for r, _ in sr.values()})))
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, STEM + "_roles.blend"))
    raise SystemExit(0)


# ----------------------------------------------------------------------------- helpers
def activate(o):
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o


def tri_count(o):
    o.data.calc_loop_triangles()
    return len(o.data.loop_triangles)


def decimate_to(o, budget):
    n = tri_count(o)
    if n <= budget:
        return
    m = o.modifiers.new("Dec", "DECIMATE")
    m.ratio = budget / n
    m.use_collapse_triangulate = True
    activate(o)
    bpy.ops.object.modifier_apply(modifier=m.name)


def weighted_normals(o):
    """Face-area weighted normals: flat panels stay flat after decimation (no wobbly reflections)."""
    m = o.modifiers.new("WN", "WEIGHTED_NORMAL")
    m.keep_sharp = True
    m.weight = 50
    activate(o)
    bpy.ops.object.modifier_apply(modifier=m.name)


def transfer_normals(o, src, radius=0.3, max_angle=40.0):
    """Shade the decimated mesh o with the shading of the full-detail source src (same place, same space).
    Each corner normal is the average of the source's own corner normals ("src_n", stored at load; else its face
    normals) within `radius`, weighted by the area each sample stands for (dense hidden detail cannot outvote a
    sparse visible panel) and by distance, using only samples on the same surface: within max_angle of the corner's
    own normal (either side, so a double-sided panel counts with its side turned). Each side of a crease only
    averages its own side, so creases stay. Returns how many corners found no sample and kept their own normal."""
    from mathutils.kdtree import KDTree
    sme = src.data
    n_l = len(sme.loops)
    fa = np.empty(len(sme.polygons))
    sme.polygons.foreach_get("area", fa)
    tot = np.empty(len(sme.polygons), dtype=np.int64)
    sme.polygons.foreach_get("loop_total", tot)
    lv = np.empty(n_l, dtype=np.int64)
    sme.loops.foreach_get("vertex_index", lv)
    vco = np.empty(len(sme.vertices) * 3)
    sme.vertices.foreach_get("co", vco)
    pos = vco.reshape(-1, 3)[lv]
    wa = np.repeat(fa / np.maximum(tot, 1), tot)
    lay = sme.attributes.get("src_n")
    if lay is not None:
        fn = np.empty(n_l * 3)
        lay.data.foreach_get("vector", fn)
        fn = fn.reshape(-1, 3)
    else:
        pn = np.empty(len(sme.polygons) * 3)
        sme.polygons.foreach_get("normal", pn)
        fn = np.repeat(pn.reshape(-1, 3), tot, axis=0)
    kd = KDTree(n_l)
    for i, c in enumerate(pos):
        kd.insert(c, i)
    kd.balance()
    me = o.data
    own = [Vector(n.vector) for n in me.corner_normals]
    lim = math.cos(math.radians(max_angle))
    cache = {}
    out, kept = list(own), 0
    for poly in me.polygons:
        for li in poly.loop_indices:
            vi = me.loops[li].vertex_index
            if vi not in cache:
                co = me.vertices[vi].co
                hits = kd.find_range(co, radius)
                if len(hits) < 3:
                    hits = kd.find_n(co, 8)
                idx = np.array([h[1] for h in hits], dtype=np.int64)
                dist = np.array([h[2] for h in hits])
                w = wa[idx] * np.clip(1.0 - dist / (radius * 1.5), 0.05, 1.0) ** 2
                cache[vi] = (fn[idx], w)
            nrm, w = cache[vi]
            ref = np.array(own[li])
            dots = nrm @ ref
            ok = np.abs(dots) > lim
            if not ok.any():
                kept += 1
                continue
            sign = np.where(dots < 0, -1.0, 1.0)
            v = ((nrm * sign[:, None])[ok] * w[ok, None]).sum(0)
            ln = float(np.linalg.norm(v))
            if ln > 1e-12:
                out[li] = Vector(v / ln)
    me.normals_split_custom_set(out)
    return kept


def normal_spread(o):
    """Median angle (degrees) between the source's own shading normals and the faces: near zero for dense CAD-style
    meshes, large for game-style meshes whose flat facets are made to look curved by authored normals."""
    me = o.data
    lay = me.attributes.get("src_n")
    if lay is None or not len(me.loops):
        return 0.0
    sn = np.empty(len(me.loops) * 3)
    lay.data.foreach_get("vector", sn)
    sn = sn.reshape(-1, 3)
    fn = np.empty(len(me.polygons) * 3)
    me.polygons.foreach_get("normal", fn)
    tot = np.empty(len(me.polygons), dtype=np.int64)
    me.polygons.foreach_get("loop_total", tot)
    fn = np.repeat(fn.reshape(-1, 3), tot, axis=0)
    d = np.abs((sn * fn).sum(1)) / np.maximum(np.linalg.norm(sn, axis=1), 1e-9)
    return float(np.degrees(np.arccos(np.clip(np.median(d), -1, 1))))


def source_normals(o, hard=3.0):
    """Shade o with the source's own normals (o was not decimated, so they still fit its faces, and its vertices are
    as the source split them). Where one vertex still joins faces with different source normals, the edge between
    them becomes sharp, so hard edges stay hard and smooth panels stay smooth."""
    me = o.data
    bm = bmesh.new()
    bm.from_mesh(me)
    lay = bm.loops.layers.float_vector.get("src_n")
    bm.normal_update()

    def nrm(lp):
        n = Vector(lp[lay])
        return -n if n.dot(lp.face.normal) < 0 else n

    lim = math.radians(hard)
    for e in bm.edges:
        if len(e.link_faces) > 2:          # three panels on one edge: never blend their normals
            e.smooth = False
        if len(e.link_faces) != 2 or not e.smooth:
            continue
        f1, f2 = e.link_faces
        for v in e.verts:
            l1 = next(lp for lp in f1.loops if lp.vert is v)
            l2 = next(lp for lp in f2.loops if lp.vert is v)
            if nrm(l1).angle(nrm(l2), 0.0) > lim:
                e.smooth = False
                break
    bm.to_mesh(me)
    bm.free()
    flat = np.empty(len(me.loops) * 3)
    me.attributes["src_n"].data.foreach_get("vector", flat)
    flat = flat.reshape(-1, 3)
    out = []
    for poly in me.polygons:
        fnm = poly.normal
        for li in poly.loop_indices:
            n = Vector(flat[li])
            out.append((-n if n.dot(fnm) < 0 else n).normalized())
    me.normals_split_custom_set(out)


def split_for_meshpart(o, limit=19500):
    """Roblox MeshParts hold at most 20k triangles: split a bigger mesh into o.name, o.name_2, ... along its length.
    Faces are only shared out (no new vertices), and every corner keeps its final normal, so the cut is invisible."""
    n = tri_count(o)
    if n <= limit:
        return [o]
    k = math.ceil(n / limit)
    me = o.data
    cn = [n_.vector.copy() for n_ in me.corner_normals]
    cy = np.array([p.center.y for p in me.polygons])
    tris = np.array([p.loop_total - 2 for p in me.polygons])
    order = np.argsort(cy)
    cum = np.cumsum(tris[order])
    group = np.empty(len(cy), dtype=np.int64)
    group[order] = np.minimum((cum - 1) * k // cum[-1], k - 1)
    base = o.name
    parts = []
    for g in range(k):
        keep = np.nonzero(group == g)[0]
        nm = bpy.data.meshes.new(f"{base}_{g + 1}")
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.faces.ensure_lookup_table()
        ks = set(keep.tolist())
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.index not in ks], context="FACES")
        bm.to_mesh(nm)
        bm.free()
        loops = [cn[li] for i in keep for li in me.polygons[int(i)].loop_indices]
        nm.normals_split_custom_set(loops)        # same face order as kept (delete keeps relative order)
        po = bpy.data.objects.new(f"{base}_{g + 1}", nm)
        po.matrix_world = o.matrix_world
        scene.collection.objects.link(po)
        parts.append(po)
    bpy.data.objects.remove(o, do_unlink=True)
    bpy.data.meshes.remove(me)
    parts[0].name = base
    parts[0].data.name = base
    print(f"  {base}: {n} triangles split into {k} MeshParts {[tri_count(p) for p in parts]}")
    return parts


def smooth(o, degrees=45):
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.004)
    lim = math.radians(degrees)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > lim:
            e.smooth = False
    bm.to_mesh(o.data)
    bm.free()


def subset(bm, pred, name):
    """New object from the faces of bm matching pred(face)."""
    c = bm.copy()
    bmesh.ops.delete(c, geom=[f for f in c.faces if not pred(f)], context="FACES")
    if not c.faces:
        c.free()
        return None
    return to_obj(name, c, free=True)


def verts_of(bm):
    return [v.co.copy() for v in bm.verts]


def glass_faces_out(bm, reach=0.3):
    """Roblox draws a face from its front only. A window modelled as one sheet facing into the car (the S-class's side
    windows) is invisible from outside, so turn it round. Decided per connected piece by area: a piece mostly made of
    faces that face the cabin with no glass just outside them is such a sheet; the inner sheet of doubled or thick
    glass has the outer sheet within `reach` and stays as it is. Returns the faces turned."""
    bm.normal_update()
    vs = [v.co for v in bm.verts]
    ctr = Vector((0.0, (max(v.y for v in vs) + min(v.y for v in vs)) / 2, (max(v.z for v in vs) + min(v.z for v in vs)) / 2))
    tree = BVHTree.FromBMesh(bm)
    turned, seen = 0, set()
    for f0 in bm.faces:
        if f0 in seen:
            continue
        isl, stack = [], [f0]
        seen.add(f0)
        while stack:
            f = stack.pop()
            isl.append(f)
            for e in f.edges:
                for g in e.link_faces:
                    if g not in seen:
                        seen.add(g)
                        stack.append(g)
        bad = tot = 0.0
        for f in isl:
            a, c = f.calc_area(), f.calc_center_median()
            tot += a
            if f.normal.dot(c - ctr) < 0 and tree.ray_cast(c - f.normal * 0.002, -f.normal, reach)[0] is None:
                bad += a
        if bad > 0.5 * tot:
            for f in isl:
                f.normal_flip()
            turned += len(isl)
    bm.normal_update()
    return turned


print("  glass sheets facing into the car, faces turned out:", glass_faces_out(role_bm["glass"]))


# ----------------------------------------------------------------------------- 3. measure the cabin from the glass
glass_bm = role_bm["glass"]
glass_bm.normal_update()
ws, rw, side = [], [], []
for f in glass_bm.faces:
    n, c = f.normal, f.calc_center_median()
    if abs(n.x) > 0.7:
        side.append(f)
    elif abs(n.z) > 0.25 and abs(n.y) > 0.3:
        (ws if c.y > 0 else rw).append(f)
ws_v = [v.co for f in ws for v in f.verts]
side_v = [v.co for f in side for v in f.verts]
ws_bottom_y, ws_top_y = max(v.y for v in ws_v), min(v.y for v in ws_v)
ws_bottom_z = min(v.z for v in ws_v)
belt_z = SPEC.get("belt_z") or min(v.z for v in side_v if v.y > ws_top_y - 3.5)
paint_bm = role_bm["paint"]
pv = verts_of(paint_bm)
floor_z = max(0.7, belt_z - 2.28)
# the floor slab must stay above the sill's lower edge: with no underbody (the Gourami) a slab below it showed under the doors
_sy = [v.y for v in side_v]
_hw = sorted(abs(v.x) for v in pv)[int(0.98 * (len(pv) - 1))]      # body half width (mirrors excluded)
_sill = [v.z for v in pv if min(_sy) < v.y < max(_sy) and abs(v.x) > 0.6 * _hw]
# only a car with no floor pan: anything under the cabin's middle below the slab (paint, trim, underside) is a pan,
# and a high-riding car's sill (the Trailo) is not where its floor goes
_pan = sum(1 for r in ("paint", "trim", "under", "chrome") if r in role_bm for v in role_bm[r].verts
           if abs(v.co.x) < 0.4 * _hw and min(_sy) < v.co.y < max(_sy) and v.co.z < floor_z)
print(f"  floor pan vertices under the cabin: {_pan}")
if _sill and _pan < 20:
    floor_z = max(floor_z, min(_sill) + 0.12)
    print(f"  sill bottom {min(_sill):.2f}, floor {floor_z:.2f}")
dash_front_y = ws_bottom_y - 0.55
face_y = dash_front_y - 1.25
seat_y = face_y - 2.1          # provisional, refined from the B pillar below
# the roof over the front seats, whatever it is made of (panoramic glass roofs are common)
_rv = [v for r in ("paint", "glass", "trim", "chrome") if r in role_bm for v in verts_of(role_bm[r])]
roof_band = [v.z for v in _rv if abs(v.y - seat_y) < 0.6 and abs(v.x) < 0.6]
roof_z = (max(roof_band) if roof_band else ws_bottom_z + 1.5) - 0.12
if roof_z < belt_z + 0.8:                       # nothing sensible found: top of the windshield
    roof_z = max(v.z for v in ws_v) + 0.05
# cabin widths: the NARROWEST inner width of the body along the cabin, measured by rays from the centre line
# (the widest point is where the body bulges out; anything built that wide pokes through elsewhere)
from mathutils.bvhtree import BVHTree  # noqa: E402
_m = bmesh.new()
for _r in ("paint", "trim", "chrome", "glass"):
    if _r in role_bm:
        _t = bpy.data.meshes.new("t")
        role_bm[_r].to_mesh(_t)
        _m.from_mesh(_t)
        bpy.data.meshes.remove(_t)
cabin_tree = BVHTree.FromBMesh(_m)
_m.free()


def inner_half_width(z, y0, y1, steps=14, pct=0.1, tree=None):
    ws_ = []
    for i in range(steps + 1):
        y = y0 + (y1 - y0) * i / steps
        for sd in (-1, 1):
            h = (tree or cabin_tree).ray_cast(Vector((0, y, z)), Vector((sd, 0, 0)))
            if h[0] is not None:
                ws_.append(abs(h[0].x))
    ws_.sort()
    return ws_[int(len(ws_) * pct)] if ws_ else None      # low percentile: ignores rays through panel gaps


_y0, _y1 = seat_y - 2.6, face_y
half_belt = (inner_half_width(belt_z - 0.12, _y0, _y1) or 2.6) - 0.1
half_door = min(inner_half_width(z, _y0, _y1, pct=0.25) or 2.6 for z in (floor_z + 1.0, floor_z + 1.5, belt_z - 0.3)) - 0.16
half_belt = min(half_belt, half_door + 0.05)
# B pillar: measured, not guessed from triangle spacing (big window triangles leave wide gaps between face centres).
# Rays from the centre line out to each side at two heights in the side windows: the B pillar is the longest run of
# body hits between two runs of glass, where the front seat can be.
_gt = bpy.data.meshes.new("t")
glass_bm.to_mesh(_gt)
_gm = bmesh.new()
_gm.from_mesh(_gt)
bpy.data.meshes.remove(_gt)
glass_tree = BVHTree.FromBMesh(_gm)
_gm.free()


def measure_b_pillar(y_from, y_to, step=0.04):
    zs = [belt_z + 0.25 * (roof_z - belt_z), belt_z + 0.55 * (roof_z - belt_z)]
    ys_ = [y_from + step * i for i in range(int((y_to - y_from) / step) + 1)]
    best = None
    for sd in (-1.0, 1.0):
        kind = []
        for y in ys_:
            glassy = 0
            for z in zs:
                o_, d_ = Vector((0.0, y, z)), Vector((sd, 0.0, 0.0))
                h_all, h_gl = cabin_tree.ray_cast(o_, d_), glass_tree.ray_cast(o_, d_)
                if h_gl[0] is not None and (h_all[0] is None or h_gl[3] <= h_all[3] + 0.03):
                    glassy += 1
            kind.append(glassy == len(zs))      # glass at both heights: window
        i = 0
        while i < len(kind):                     # runs of body between two windows
            if kind[i]:
                i += 1
                continue
            j = i
            while j < len(kind) and not kind[j]:
                j += 1
            if i > 0 and j < len(kind):
                run = (ys_[j - 1] - ys_[i], (ys_[i] + ys_[j - 1]) / 2)
                if best is None or run[0] > best[0]:
                    best = run
            i = j
    return best


_bp = measure_b_pillar(seat_y - 2.6, seat_y + 0.6)
if not _bp or _bp[0] <= 0.12:  # short windshields put the first seat guess too far back: look forward to the windshield top
    _bp = measure_b_pillar(seat_y - 2.6, ws_top_y - 0.3)
b_pillar_y = SPEC.get("b_pillar_y") or (_bp[1] if _bp and _bp[0] > 0.12 else seat_y - 1.85)
print(f"  B pillar at y {b_pillar_y:.2f}" + (f" ({_bp[0]:.2f} wide, measured)" if _bp else " (no window gap found: estimate)"))
DOORS = SPEC.get("doors", 4)
REAR = SPEC.get("rear_seats", DOORS == 4 or STYLE != "super")
rw_v = [v.co for f in rw for v in f.verts]
rw_min_y = min(v.y for v in rw_v) if rw_v else b_pillar_y - 3.0
seat_y = SPEC.get("seat_y") or min(b_pillar_y + 0.8, face_y - 1.9)
face_y = min(face_y, seat_y + 2.2)
rear_seat_y = SPEC.get("rear_seat_y") or min(b_pillar_y - 1.0, rw_min_y + 1.9)
cab = interior_kit.Cabin(face_y=face_y, dash_top=ws_bottom_z - 0.05, dash_front_y=dash_front_y, floor_z=floor_z,
                         half_belt=half_belt, half_door=half_door, belt_z=belt_z, roof_z=roof_z, seat_y=seat_y,
                         rear_seat_y=rear_seat_y, b_pillar_y=b_pillar_y, ws_top_y=ws_top_y,
                         driver_x=-0.51 * half_belt, doors=DOORS, rear=REAR)
for k, v in SPEC.get("cabin", {}).items():
    setattr(cab, k, v)
print("CABIN", {k: round(getattr(cab, k), 2) if isinstance(getattr(cab, k), float) else getattr(cab, k) for k in cab.__dataclass_fields__})

# ----------------------------------------------------------------------------- 4. clear the cabin (old interior bits, mirror planes, floor pan)
core_lo = Vector((-(cab.half_belt - 0.3), cab.rear_seat_y - 1.3, cab.floor_z + 0.15))
core_hi = Vector((cab.half_belt - 0.3, ws_bottom_y - 0.1, cab.roof_z - 0.2))


def in_core(p):
    """Inside the cabin volume. Above the belt the greenhouse leans in, so the core narrows (keeps the pillars)."""
    if not all(core_lo[i] < p[i] < core_hi[i] for i in range(3)):
        return False
    return p.z < cab.belt_z or abs(p.x) < cab.half_belt * 0.55


from mathutils.bvhtree import BVHTree  # noqa: E402
_cover_bm = bmesh.new()
for _r in ("paint", "trim", "chrome", "glass", "plate", "under"):
    if _r in role_bm:
        _m = bpy.data.meshes.new("tmp")
        role_bm[_r].to_mesh(_m)
        _cover_bm.from_mesh(_m)
        bpy.data.meshes.remove(_m)
_cover = BVHTree.FromBMesh(_cover_bm)
_cover_bm.free()


def covered(p):
    """Something of the body lies above p. The roof dips toward the windshield on most cars, so a box under the
    highest roof point would cut the roof itself: the outermost skin is never cleared."""
    return p.z < cab.belt_z or _cover.ray_cast(p + Vector((0, 0, 0.05)), Vector((0, 0, 1)))[0] is not None


_dead = {}
for r, bm in role_bm.items():
    if r in ("glass", "tyre", "rim", "disc", "interior"):
        continue
    bm.normal_update()
    dead = [f for f in bm.faces if in_core(f.calc_center_median()) and covered(f.calc_center_median())]
    if r == "paint":   # floor pan above the new carpet
        dead += [f for f in bm.faces if abs(f.calc_center_median().x) < cab.half_door and core_lo.y < f.calc_center_median().y < core_hi.y
                 and cab.floor_z - 0.05 < f.calc_center_median().z < cab.floor_z + 0.6 and abs(f.normal.z) > 0.6 and f not in dead]
    _dead[r] = set(dead)


def seen_from_outside(dead_by_role, step=0.05):
    """The cleared faces ahead of the dash that an outside viewer sees directly, not through glass (a cowl panel low
    in the windshield's corner sits inside the core box, but it closes the body there: clearing it opens a slot).
    Behind the dash the new cabin (door skins, liner, floor) takes their place; keeping them there only moves what
    the later passes build around (Mareva's sill, E-Class leaks). Parallel rays over that part of the box only, so the
    cost follows the box, not the face count (X7: 68k faces)."""
    import visibility
    verts, polys, owner = [], [], []
    for r, bm in role_bm.items():
        if r == "interior":
            continue
        bm.verts.index_update()
        base = len(verts)
        verts.extend(v.co.copy() for v in bm.verts)
        for f in bm.faces:
            polys.append([base + v.index for v in f.verts])
            owner.append((r, f))
    tree = BVHTree.FromPolygons(verts, polys, epsilon=0.0)
    keep = set()

    def visit(i, d, _p):
        r, f = owner[i]
        if r == "glass":
            return True                # through glass: the cabin view, which the new interior fills
        if f.normal.dot(d) > 0:        # its front faces the viewer: it is drawn, and it hides what is behind
            if f in dead_by_role.get(r, ()) and f.calc_center_median().y > cab.dash_front_y:
                keep.add(f)
            return True
        return False

    pad = Vector((0.1, 0.1, 0.1))
    lo = core_lo - pad
    lo.y = max(lo.y, cab.dash_front_y - 0.1)
    if lo.y < core_hi.y:
        visibility.outside_rays(tree, lo, core_hi + pad, visit, step)
    return keep


_keep = seen_from_outside(_dead)
for r, dead in _dead.items():
    kept, stack = set(), list(dead & _keep)
    while stack:       # the whole piece ahead of the dash: a seen face kept alone is a shard the occupants see
        f = stack.pop()
        if f in kept:
            continue
        kept.add(f)
        stack += [g for e in f.edges for g in e.link_faces
                  if g in dead and g not in kept and g.calc_center_median().y > cab.dash_front_y]
    bmesh.ops.delete(role_bm[r], geom=list(dead - kept), context="FACES")
    print(f"  cabin clear {r}: {len(dead - kept)} faces" + (f" ({len(kept)} kept: seen from outside, not through glass)" if kept else ""))

# ----------------------------------------------------------------------------- 5. wheels
WHEEL_IDS = ("FL", "FR", "RL", "RR")


def wid_of(p):
    return ("F" if p.y > 0 else "R") + ("L" if p.x < 0 else "R")


def lathe(name, profile, centre, side_sign, segments=40):
    bm = bmesh.new()
    rings = [[bm.verts.new((centre.x + side_sign * dx, centre.y + r * math.cos(a), centre.z + r * math.sin(a))) for (r, dx) in profile]
             for a in (2 * math.pi * i / segments for i in range(segments))]
    n = len(profile)
    for i in range(segments):
        a, b = rings[i], rings[(i + 1) % segments]
        for j in range(n):
            bm.faces.new((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    o = to_obj(name, bm, free=True)
    smooth(o, 55)
    return o


def alloy_rim(name, c, s, r_out, face, inner, spokes=6):
    """A plain modelled alloy for a wheel whose source rim is a flat disc (its spokes only a texture). Lip ring,
    barrel, hub and tapered spokes with real depth, so it reads from every angle and while spinning. c: wheel centre,
    s: +1 right / -1 left (outward along X), r_out: rim radius, face / inner: outward offsets of the rim face and the
    barrel's inner end from c along the axle."""
    parts = [
        lathe(name + "_lip", [(r_out, face - 0.14), (r_out, face - 0.02), (r_out - 0.05, face),
                              (r_out - 0.1, face - 0.03), (r_out - 0.1, face - 0.14)], c, s),
        lathe(name + "_barrel", [(r_out - 0.1, face - 0.14), (r_out - 0.1, inner), (r_out - 0.15, inner),
                                 (r_out - 0.15, face - 0.14)], c, s),
        lathe(name + "_hub", [(0.02, face - 0.01), (0.2, face - 0.02), (0.22, face - 0.1), (0.02, face - 0.1)], c, s),
    ]
    bm = bmesh.new()
    r0, r1 = 0.17, r_out - 0.08
    for k in range(spokes):
        a = 2 * math.pi * k / spokes
        ca, sa = math.cos(a), math.sin(a)
        box = []
        for r, w, d0, d1 in ((r0, 0.075, face - 0.03, face - 0.11), (r1, 0.135, face - 0.05, face - 0.12)):
            for dx in (d0, d1):
                for side in (-1, 1):
                    yy, zz = r * ca - side * w * sa, r * sa + side * w * ca
                    box.append(bm.verts.new((c.x + s * dx, c.y + yy, c.z + zz)))
        # box: [hub front -, hub front +, hub back -, hub back +, rim front -, rim front +, rim back -, rim back +]
        for q in ((0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5), (0, 2, 3, 1), (4, 5, 7, 6)):
            bm.faces.new([box[i] for i in q])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    sp = to_obj(name + "_spokes", bm, free=True)
    for f in sp.data.polygons:
        f.use_smooth = False
    return interior_kit.join(parts + [sp], name)


# Some models are posed with the front wheels steered. The game spins and steers wheels itself, so a wheel must sit
# straight: its tread runs along Y. Measure each tyre's heading (main horizontal axis of its vertices) and turn the
# tyre, rim and disc of that wheel back about its own vertical axis.
for wid in WHEEL_IDS:
    _faces = {r: [f for f in role_bm[r].faces if wid_of(f.calc_center_median()) == wid]
              for r in ("tyre", "rim", "disc") if r in role_bm}
    _tv = np.array([(v.co.x, v.co.y) for f in _faces.get("tyre", []) for v in f.verts])
    if len(_tv) < 12:
        continue
    _ev = np.linalg.eigh(np.cov((_tv - _tv.mean(0)).T))[1][:, -1]     # main axis = along the tread
    _ang = math.atan2(_ev[0], _ev[1])
    _ang = (_ang + math.pi / 2) % math.pi - math.pi / 2                # an axis, not a direction
    if abs(math.degrees(_ang)) < 1.5:
        continue
    _c = Vector((*_tv.mean(0), 0))
    _M = Matrix.Translation(_c) @ Matrix.Rotation(_ang, 4, "Z") @ Matrix.Translation(-_c)
    for r, fs in _faces.items():
        bmesh.ops.transform(role_bm[r], matrix=_M, verts=list({v for f in fs for v in f.verts}))
    print(f"  Wheel_{wid}: was steered {math.degrees(_ang):+.1f} deg, straightened")

# Rims, discs and tyres must physically sit in a wheel. Name rules alone catch steering wheels, spare wheels and
# wheel-shaped trim; those go to the cabin (removed, the kit replaces it) or to the trim.
_wbox = {}
for wid in WHEEL_IDS:
    tv = [v.co for f in role_bm["tyre"].faces if wid_of(f.calc_center_median()) == wid for v in f.verts]
    if tv:
        lo_ = Vector([min(v[i] for v in tv) for i in range(3)])
        hi_ = Vector([max(v[i] for v in tv) for i in range(3)])
        _wbox[wid] = ((lo_ + hi_) / 2, (hi_.z - lo_.z) / 2, (hi_.x - lo_.x) / 2)


def in_wheel(p):
    w = _wbox.get(wid_of(p))
    return bool(w) and abs(p.x - w[0].x) < w[2] + 0.35 and math.hypot(p.y - w[0].y, p.z - w[0].z) < w[1] * 1.08


def in_cabin(p):
    return (abs(p.x) < cab.half_belt + 0.2 and cab.floor_z - 0.3 < p.z < cab.roof_z
            and (cab.rear_seat_y if cab.rear else cab.seat_y) - 2.0 < p.y < cab.dash_front_y + 0.8)


for _r in ("rim", "disc", "tyre"):
    if _r not in role_bm:
        continue
    _bm = role_bm[_r]
    _out = [f for f in _bm.faces if not in_wheel(f.calc_center_median())]
    if not _out:
        continue
    _to_trim = [f for f in _out if not in_cabin(f.calc_center_median())]
    if _to_trim:
        _tmp = _bm.copy()
        _keep = {f.index for f in _to_trim}
        _tmp.faces.ensure_lookup_table()
        bmesh.ops.delete(_tmp, geom=[f for f in _tmp.faces if f.index not in _keep], context="FACES")
        _me = bpy.data.meshes.new("tmp")
        _tmp.to_mesh(_me)
        _tmp.free()
        role_bm.setdefault("trim", bmesh.new()).from_mesh(_me)
        bpy.data.meshes.remove(_me)
    bmesh.ops.delete(_bm, geom=_out, context="FACES")
    print(f"  {_r}: {len(_out)} faces outside the wheels ({len(_to_trim)} to trim, rest in the cabin, removed)")

# a wheel modelled in one material (ZIS, Phoenix, Mustang) came in whole as "tyre": its hub, inside HUB_FRAC of the
# radius from the axle, is the rim (else the game shows a solid rubber disc)
HUB_FRAC = 0.65
if "rim" not in role_bm and _wbox:
    _tb = role_bm["tyre"]
    _tb.faces.index_update()
    _hub = {f.index for f in _tb.faces if (w := _wbox.get(wid_of(c := f.calc_center_median())))
            and math.hypot(c.y - w[0].y, c.z - w[0].z) < HUB_FRAC * w[1]}
    _rb = _tb.copy()
    _rb.faces.index_update()
    _rb.faces.ensure_lookup_table()
    bmesh.ops.delete(_rb, geom=[f for f in _rb.faces if f.index not in _hub], context="FACES")
    role_bm["rim"] = _rb
    _tb.faces.ensure_lookup_table()
    bmesh.ops.delete(_tb, geom=[_tb.faces[i] for i in _hub], context="FACES")
    print(f"  wheels in one material: {len(_hub)} hub faces split off the tyres as rims")

wheel_info = {}
for wid in WHEEL_IDS:
    tv = [v.co for f in role_bm["tyre"].faces if wid_of(f.calc_center_median()) == wid for v in f.verts]
    lo_ = Vector([min(v[i] for v in tv) for i in range(3)])
    hi_ = Vector([max(v[i] for v in tv) for i in range(3)])
    c = (lo_ + hi_) / 2
    Rw, hw = (hi_.z - lo_.z) / 2, (hi_.x - lo_.x) / 2
    rim_v = [v.co for f in role_bm.get("rim", bmesh.new()).faces if wid_of(f.calc_center_median()) == wid for v in f.verts]
    r_in = (max(((v - c) * Vector((0, 1, 1))).length for v in rim_v) - 0.02) if rim_v else Rw * 0.62
    r_in = min(r_in, Rw - 0.25)
    s = 1 if c.x > 0 else -1
    lathe(f"Wheel_{wid}", [(r_in, -hw + 0.04), (r_in + 0.12, -hw), (Rw - 0.1, -hw + 0.03), (Rw, -hw + 0.16), (Rw, hw - 0.16),
                           (Rw - 0.1, hw - 0.03), (r_in + 0.12, hw), (r_in, hw - 0.04)], c, s)
    wheel_info[wid] = (c, Rw, hw)
    for role, suffix, budget in (("rim", "_Rim", FACE_BUDGET["rim"]), ("disc", "_Disc", FACE_BUDGET["disc"])):
        if role in role_bm:
            o = subset(role_bm[role], lambda f, w=wid: wid_of(f.calc_center_median()) == w, f"Wheel_{wid}{suffix}")
            if o:
                decimate_to(o, budget)
                smooth(o, 40)
            if o and role == "rim":
                # a rim whose face is flat (less relief than a real spoke) carries its spokes only as a texture,
                # which the game's flat colours lose: replace it with a modelled alloy at the same size and place
                dxs = [s * ((o.matrix_world @ v.co).x - c.x) for v in o.data.vertices
                       if ((o.matrix_world @ v.co) - c).yz.length < 0.8 * r_in]
                if dxs and max(dxs) - min(dxs) < 0.08:
                    face = max(s * ((o.matrix_world @ v.co).x - c.x) for v in o.data.vertices)
                    bpy.data.objects.remove(o, do_unlink=True)
                    o = alloy_rim(f"Wheel_{wid}{suffix}", c, s, r_in, face, -hw + 0.12)
                    print(f"  Wheel_{wid}: flat textured rim ({max(dxs) - min(dxs):.2f} relief) -> modelled alloy")
    print(f"  Wheel_{wid}: centre ({c.x:+.2f},{c.y:+.2f},{c.z:.2f}) radius {Rw:.2f} half width {hw:.2f}")

# ----------------------------------------------------------------------------- 6. body parts
# Many downloads rely on two-sided materials and have body panels facing inwards. Roblox draws one side only,
# so those panels would be holes. Point every exterior face toward the side that can see out of the car.
from mathutils.bvhtree import BVHTree  # noqa: E402

_all = bmesh.new()
for r in ("paint", "trim", "chrome", "plate", "head", "tail", "under"):   # not glass: you can see through it
    if r in role_bm:
        tmp = bpy.data.meshes.new("tmp")
        role_bm[r].to_mesh(tmp)
        _all.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)
_hull = BVHTree.FromBMesh(_all)
_all.free()


def escapes(p, d):
    return _hull.ray_cast(p + d * 0.02, d)[0] is None


def orient_outward(bm):
    bm.normal_update()
    flipped = 0
    for f in bm.faces:
        c, n = f.calc_center_median(), f.normal
        if n.length < 0.5:
            continue
        out_front = escapes(c, n)
        out_back = escapes(c, -n)
        if not out_front and out_back:
            f.normal_flip()
            flipped += 1
        elif not out_front and not out_back:   # boxed in: test a few slanted rays
            fs = sum(escapes(c, (n + t).normalized()) for t in (Vector((0, 0, 0.7)), Vector((0.7, 0, 0)), Vector((-0.7, 0, 0))))
            bs = sum(escapes(c, (-n + t).normalized()) for t in (Vector((0, 0, 0.7)), Vector((0.7, 0, 0)), Vector((-0.7, 0, 0))))
            if bs > fs:
                f.normal_flip()
                flipped += 1
    return flipped


for r in ("paint", "trim", "chrome", "plate", "head", "tail", "under"):
    if r in role_bm:
        print(f"  outward faces {r}: flipped {orient_outward(role_bm[r])}")
body_objs = []
for role, name in (("paint", "Shell"), ("trim", "Trim"), ("chrome", "Chrome"), ("glass", "Glass"), ("plate", "Plate"), ("under", "Under")):
    if role in role_bm and role_bm[role].faces:
        body_objs.append((to_obj(name, role_bm[role]), role))   # full detail: cleaned first, decimated after (6b)


def hemisphere(n, k=16):
    """k directions spread over the half-space in front of n."""
    out = []
    ga = math.pi * (3 - math.sqrt(5))
    u = n.orthogonal().normalized()
    v = n.cross(u)
    for i in range(k):
        z = 1 - (i + 0.5) / k                     # 1 .. 0 (from the normal to the horizon)
        r = math.sqrt(1 - z * z)
        out.append((n * z + u * (math.cos(ga * i) * r) + v * (math.sin(ga * i) * r)).normalized())
    return out


def orient_islands(objs):
    """Second, sturdier pass: make each connected piece's winding consistent, then let the whole
    piece vote (area weighted, 16 rays per side per face) on which side sees out of the car. One stray ray can no
    longer flip a single face of a door into a hole."""
    _b = bmesh.new()
    for o in objs:
        _b.from_mesh(o.data)
    tree = BVHTree.FromBMesh(_b)
    _b.free()
    flipped = {}
    for o in objs:
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.normal_update()
        seen, n_flip = set(), 0
        for f0 in bm.faces:
            if f0 in seen:
                continue
            island, stack = [], [f0]
            seen.add(f0)
            while stack:
                f = stack.pop()
                island.append(f)
                for e in f.edges:
                    if len(e.link_faces) == 2:
                        for g in e.link_faces:
                            if g not in seen:
                                seen.add(g)
                                stack.append(g)
            step = max(1, len(island) // 150)     # big panels: a sample of faces is plenty
            vote = 0.0
            for f in island[::step]:
                c, n = f.calc_center_median(), f.normal
                if n.length < 0.5:
                    continue
                fr = sum(tree.ray_cast(c + d * 0.01, d)[0] is None for d in hemisphere(n))
                bk = sum(tree.ray_cast(c + d * 0.01, d)[0] is None for d in hemisphere(-n))
                vote += (fr - bk) * f.calc_area()
            if vote < 0:
                for f in island:
                    f.normal_flip()
                n_flip += len(island)
        bm.to_mesh(o.data)
        bm.free()
        flipped[o.name] = n_flip
    return flipped


print("  island orientation, faces flipped:", orient_islands([o for o, r in body_objs if r != "glass"]))
import visibility  # noqa: E402
# What is left of the source's own cabin (door cards, pillar covers filed under body materials) cannot be seen
# from outside the closed car: remove it, the measured door skins, pillar trim and headliner replace it.
visibility.hidden_skin([o for o, r in body_objs if r in ("paint", "trim", "chrome")],
                       [o for o, r in body_objs if r == "glass"],
                       lambda c: (abs(c.x) < cab.half_belt + 0.35 and cab.floor_z < c.z < cab.roof_z + 0.3
                                  and ((cab.rear_seat_y if cab.rear else cab.seat_y) - 1.0) < c.y < ws_bottom_y + 0.2))   # stop at the seat back
# ----------------------------------------------------------------------------- 6b. triangle budget + shading
# Two kinds of source: dense CAD-style meshes (normals follow the faces; decimating them is safe) and game-style
# meshes (big flat facets made to look curved by authored normals). Decimation merges exactly those flat facets,
# whose normals can then not be interpolated back: panels look dented. So game-style parts keep their own topology
# (up to a larger budget, split into several MeshParts at export) and their own normals, hard edges included.
AUTHORED_BUDGET = {"paint": 64000, "trim": 30000, "chrome": 9000, "glass": 8000, "plate": 400, "under": 3000}
HIRES = {}
for o, role in body_objs:
    _n_src = tri_count(o)
    _spread = normal_spread(o)
    _authored = _spread > 4.0
    _budget = AUTHORED_BUDGET[role] if _authored else FACE_BUDGET[role]
    if _n_src > _budget:
        HIRES[o.name] = o.copy()
        HIRES[o.name].data = o.data.copy()                  # shading reference for the decimated copy
        decimate_to(o, _budget)
    if o.name not in HIRES and o.data.attributes.get("src_n") is not None:
        o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))   # vertices as the source has them
    else:
        smooth(o, 50 if role == "paint" else 40)
    if o.name in HIRES:
        weighted_normals(o)
        _how = f"from the full detail ({transfer_normals(o, HIRES[o.name])} corners kept their own)"
    elif o.data.attributes.get("src_n") is not None:
        source_normals(o)
        _how = "the source's own"
    else:
        weighted_normals(o)
        _how = "face weighted"
    print(f"  {o.name}: {_n_src} triangles, {'game-style' if _authored else 'dense'} source (normals {_spread:.1f} deg "
          f"off the faces) -> {tri_count(o)}, shading {_how}")
for _h in HIRES.values():
    if os.environ.get("CC_SPLIT_DEBUG"):           # kept (hidden) for offline checks of the decimated surface
        _h.name = "DebugHiRes_" + _h.name
        _h.hide_render = True
        _dbg = bpy.data.collections.get("Debug") or bpy.data.collections.new("Debug")
        _dbg.objects.link(_h)
        _h.use_fake_user = True
        _h.data.use_fake_user = True
    else:
        _m = _h.data
        bpy.data.objects.remove(_h, do_unlink=True)
        bpy.data.meshes.remove(_m)
under = scene.objects.get("Under")
if under:                                  # underside: same colour as trim
    trim = scene.objects.get("Trim")
    if trim:
        activate(trim)
        under.select_set(True)
        bpy.ops.object.join()
    else:
        under.name = "Trim"

for role, base in (("head", "Light_Head"), ("tail", "Light_Tail")):
    if role in role_bm:
        for sname, pred in (("L", lambda f: f.calc_center_median().x <= 0), ("R", lambda f: f.calc_center_median().x > 0)):
            o = subset(role_bm[role], pred, f"{base}_{sname}")
            if o:
                decimate_to(o, FACE_BUDGET[role] // 2)
                smooth(o, 40)



def fill_see_through_holes(o, max_perimeter=1.5):
    """Close small holes in the paint that nothing covers: a badge or emblem dropped with its cover leaves a round
    hole that shows the cabin (or the sky) through the panel. A hole counts when a ray from outside through its
    middle meets no exterior part before and just behind the panel. Lamp and handle openings are covered, so they
    stay. The plug is a flat fan of new faces facing out. Returns the number of holes closed."""
    ext = [x for x in scene.objects if x.type == "MESH"
           and x.name.startswith(("Shell", "Trim", "Chrome", "Glass", "Plate", "Light_", "Wheel_"))]
    vs, ps = [], []
    for x in ext:
        b0 = len(vs)
        vs.extend(x.matrix_world @ v.co for v in x.data.vertices)
        ps.extend([b0 + i for i in p.vertices] for p in x.data.polygons)
    tree = BVHTree.FromPolygons(vs, ps, epsilon=0.0)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bm.transform(o.matrix_world)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.002)
    seen, loops = set(), []
    for e in [e for e in bm.edges if e.is_boundary]:
        if e in seen:
            continue
        seen.add(e)
        chain, start, v = [e.verts[0]], e.verts[0], e.verts[1]
        while v is not start and len(chain) < 200:
            chain.append(v)
            nxt = [x for x in v.link_edges if x.is_boundary and x not in seen]
            if not nxt:
                chain = None
                break
            seen.add(nxt[0])
            v = nxt[0].other_vert(v)
        if chain and v is start and len(chain) >= 3:
            loops.append([q.co.copy() for q in chain])
    bm.free()
    ys = [w[0].y for w in wheel_info.values()] or [0.0]
    zc = (cab.floor_z + cab.belt_z) / 2
    plugs = []
    for pts in loops:
        per = sum((pts[i] - pts[i - 1]).length for i in range(len(pts)))
        if per > max_perimeter:
            continue
        c = sum(pts, Vector()) / len(pts)
        n = Vector()
        for i in range(len(pts)):              # Newell normal of the loop
            a, b = pts[i], pts[(i + 1) % len(pts)]
            n += Vector(((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y)))
        if n.length < 1e-9:
            continue
        n.normalize()
        out = c - Vector((0.0, min(max(c.y, min(ys)), max(ys)), zc))
        if n.dot(out) < 0:
            n = -n
        if max(abs((q - c).dot(n)) for q in pts) > 0.06 * per:
            continue                           # not flat: an opening in a curved surround, not a badge hole
        start = c + n * 3.0
        hit = tree.ray_cast(start, -n, 3.0 + 0.3)  # through the middle to just behind the panel
        if hit[0] is not None:
            continue                           # covered (lamp, handle, trim, body behind it)
        plugs.append((c, n, pts))
    if not plugs:
        return 0
    bm = bmesh.new()
    bm.from_mesh(o.data)
    lay = bm.faces.layers.int.get("src_tag") or bm.faces.layers.int.new("src_tag")
    inv = o.matrix_world.inverted()
    for c, n, pts in plugs:
        cv = bm.verts.new(inv @ c)
        ring = [bm.verts.new(inv @ q) for q in pts]
        for i in range(len(ring)):
            f = bm.faces.new((cv, ring[i], ring[(i + 1) % len(ring)]))
            f[lay] = SRC_TAGS["hole_plug"]
            f.smooth = True
            f.normal_update()
            if f.normal.dot(inv.to_3x3() @ n) < 0:
                f.normal_flip()
    bm.to_mesh(o.data)
    bm.free()
    return len(plugs)


for _o in [x for x in scene.objects if x.type == "MESH" and x.name.startswith("Shell")]:
    _k = fill_see_through_holes(_o)
    if _k:
        print(f"  {_o.name}: {_k} see-through holes (dropped badges) closed")

# ----------------------------------------------------------------------------- 7. inner skin, then the cockpit kit
# Roblox draws one side of each face, so the body is invisible from inside. Side walls and headliner are grids
# measured from inside by rays (they follow the body at a fixed gap and can never stick out); pillars are body faces
# pushed in and flipped.
shell = scene.objects["Shell"]
bm = bmesh.new()
bm.from_mesh(shell.data)
bm.normal_update()
mid_z = (cab.floor_z + cab.roof_z) / 2
y_lo, y_hi = (cab.rear_seat_y - 1.6) if cab.rear else (cab.seat_y - 1.6), ws_bottom_y - 0.3
bm.free()
from mathutils.bvhtree import BVHTree  # noqa: E402
_body = bmesh.new()
for _n in ("Shell", "Trim", "Chrome", "Glass"):
    _o = scene.objects.get(_n)
    if _o:
        _body.from_mesh(_o.data)
body_tree = BVHTree.FromBMesh(_body)
_body.free()


def near_wheel(side, y, z, pad=0.65):
    for wc, wr, whw in wheel_info.values():
        if wc.x * side > 0 and (Vector((0, y, z)) - Vector((0, wc.y, wc.z))).length < wr + pad:
            return wc, wr, whw
    return None


def wall_grid(name, ys, zs, inset=0.16, outward=False, avoid_wheels=False, wheels="all"):
    """Inner side walls (both sides): a grid whose x follows the body measured from the centre line.
    Where a ray slips through a panel gap, the width comes from the neighbouring rays.
    wheels: "all" = every cell, "skip" = leave out cells at the wheel arches, "only" = only those cells."""
    wbm = bmesh.new()
    for side in (-1, 1):
        xs = []
        for y in ys:
            col = []
            for z in zs:
                hit = body_tree.ray_cast(Vector((0, y, z)), Vector((side, 0, 0)))
                col.append(abs(hit[0].x) - inset if hit[0] is not None else None)
            xs.append(col)
        missed = [[x is None for x in col] for col in xs]   # outward skins only exist where there is body
        known = [x for col in xs for x in col if x is not None]
        fallback = min(known) if known else cab.half_door - inset
        for i, col in enumerate(xs):
            for j, x in enumerate(col):
                if x is None:
                    nb = [xs[a][b] for a in (i - 1, i, i + 1) for b in (j - 1, j, j + 1)
                          if 0 <= a < len(xs) and 0 <= b < len(col) and xs[a][b] is not None]
                    col[j] = min(nb) if nb else fallback
        if not outward:    # a ray that slips through a slot (sill, shut line) measures too wide: take the narrowest
            xs = [[min(xs[a][b] for a in (i - 1, i, i + 1) for b in (j - 1, j, j + 1)
                       if 0 <= a < len(xs) and 0 <= b < len(col))
                   for j in range(len(col))] for i, col in enumerate(xs)]
        if avoid_wheels:   # behind a wheel: tuck in behind the tyre (a dark wheel-well liner)
            for i, y in enumerate(ys):
                for j, z in enumerate(zs):
                    w = near_wheel(side, y, z)
                    if w:
                        xs[i][j] = min(xs[i][j], abs(w[0].x) - w[2] - 0.12)
        rows = [[wbm.verts.new((side * max(x, 0.5), y, z)) for x, z in zip(col, zs)] for col, y in zip(xs, ys)]
        for i in range(len(ys) - 1):
            for j in range(len(zs) - 1):
                if outward and (missed[i][j] or missed[i + 1][j] or missed[i + 1][j + 1] or missed[i][j + 1]):
                    continue
                if wheels != "all":
                    at_wheel = near_wheel(side, (ys[i] + ys[i + 1]) / 2, (zs[j] + zs[j + 1]) / 2, pad=0.55) is not None
                    if at_wheel != (wheels == "only"):
                        continue
                f = wbm.faces.new((rows[i][j], rows[i + 1][j], rows[i + 1][j + 1], rows[i][j + 1]))
                f.normal_update()
                if (f.normal.x * side > 0) != outward:       # face the cabin (or outward for seals)
                    f.normal_flip()
    bmesh.ops.delete(wbm, geom=[v for v in wbm.verts if not v.link_faces], context="VERTS")   # skipped cells
    o = to_obj(name, wbm, free=True)
    smooth(o, 50)
    return o


NY = 24
ys = [y_lo + (y_hi - y_lo) * i / NY for i in range(NY + 1)]
zs = [cab.floor_z + (cab.belt_z - 0.02 - cab.floor_z) * j / 12 for j in range(13)]
liner_low = wall_grid("DoorSkin", ys, zs)
# door seals: a dark layer just inside the outer skin, facing out. Closes door shut lines and open sill slots
# (seen from outside they read as rubber / shadow; from inside they are back faces, so invisible).
seal_ys = [y_lo - 1.5 + (y_hi - y_lo + 3.0) * i / 40 for i in range(41)]
seal_zs = [0.45 + (cab.belt_z - 0.1 - 0.45) * j / 16 for j in range(17)]
# Body-coloured, so an opening in the downloaded body reads as panel, not as a hole. Wheel-well liners stay dark.
seal = wall_grid("Seal", seal_ys, seal_zs, inset=0.12, outward=True, avoid_wheels=True, wheels="skip")
liner = wall_grid("WheelLiner", seal_ys, seal_zs, inset=0.12, outward=True, avoid_wheels=True, wheels="only")


wheel_houses = []   # (centre, side, inner wall |x|, tyre radius, arch radius every 10 deg from -20 to 200)


def keep_out_of_wheel_houses(o):
    """Cabin parts must not reach into a wheel house (they would show through the rim spokes): squash any vertex
    that does back to just inside the inner wall. Rigid-looking parts only lose a corner. Long edges near a wheel
    house are split first: a big face (a seat cushion over the rear axle) otherwise spans the house between
    vertices that all sit outside it, and shows through the rim spokes."""
    mw = o.matrix_world

    def house_of(p, pad=0.06):
        """The wheel house p reaches into (the squash rule below), or None."""
        for wc, s, x_in, wr, radii in wheel_houses:
            if p.x * s <= x_in - 0.04:
                continue
            dy, dz = p.y - wc.y, p.z - wc.z
            th = math.degrees(math.atan2(dz, dy))
            th = th if th >= -90 else th + 360
            r = radii[min(len(radii) - 1, max(0, round((th + 20) / 10)))] if -20 <= th <= 200 else wr + 0.2
            if math.hypot(dy, dz) < r + pad:
                return wc, s, x_in
        return None

    bm = bmesh.new()
    bm.from_mesh(o.data)
    for _ in range(6):
        long_edges = set()
        for f in bm.faces:
            vs = [mw @ v.co for v in f.verts]
            pts = vs + [sum(vs, Vector()) / len(vs)] + [(vs[i] + vs[i - 1]) / 2 for i in range(len(vs))]
            if any(house_of(q, 0.16) for q in pts):
                long_edges |= {e for e in f.edges if (mw @ e.verts[0].co - mw @ e.verts[1].co).length > 0.15}
        if not long_edges:
            break
        bmesh.ops.subdivide_edges(bm, edges=list(long_edges), cuts=1)
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bm.to_mesh(o.data)
    bm.free()
    n = 0
    for v in o.data.vertices:
        p = mw @ v.co
        h = house_of(p)
        if h:
            p.x = h[1] * (h[2] - 0.05)
            v.co = mw.inverted() @ p
            n += 1
    return n


def wheel_tubs():
    """A dark wheel house per wheel: an arch over the tyre that follows the fender (measured by rays from the axle)
    plus an inner wall behind the tyre. Faces point at the axle, so they show only when looking into the arch."""
    bm = bmesh.new()
    for wc, wr, whw in wheel_info.values():
        s = 1 if wc.x > 0 else -1
        x_in, x_out = abs(wc.x) - whw - 0.12, abs(wc.x) + whw * 0.3
        wheel_houses.append((wc, s, x_in, wr))
        prof = []
        for k in range(23):                                    # -20 deg (ahead, low) over the top to 200 deg
            th = math.radians(-20 + 10 * k)
            d = Vector((0, math.cos(th), math.sin(th)))
            rs = []
            for xx in (x_in + 0.05, abs(wc.x), x_out):
                o = Vector((s * xx, wc.y, wc.z))
                hit = body_tree.ray_cast(o, d, wr + 1.5)
                rs.append((hit[0] - o).length if hit[0] is not None else wr + 0.6)
            prof.append(d * max(wr + 0.15, min(rs) - 0.06))
        wheel_houses[-1] += ([p.length for p in prof],)
        ring_in = [bm.verts.new((s * x_in, wc.y + p.y, wc.z + p.z)) for p in prof]
        ring_out = [bm.verts.new((s * x_out, wc.y + p.y, wc.z + p.z)) for p in prof]
        hub = bm.verts.new((s * x_in, wc.y, wc.z))
        for k in range(len(prof) - 1):
            f = bm.faces.new((ring_in[k], ring_in[k + 1], ring_out[k + 1], ring_out[k]))
            f.normal_update()
            if f.normal.dot(Vector((s * x_in, wc.y, wc.z)) - f.calc_center_median()) < 0:
                f.normal_flip()
            f = bm.faces.new((hub, ring_in[k], ring_in[k + 1]))
            f.normal_update()
            if f.normal.x * s < 0:                             # inner wall faces the wheel
                f.normal_flip()
    return to_obj("WheelTubs", bm, free=True)


def backing_shell(names, inset=0.1, budget=3000):
    """Dark copy of the body pushed in a little: panel seams (trunk, bonnet, door and lamp shut lines) show a
    shadow instead of the cabin or the void. Faces point out like the body, so it is invisible from inside."""
    bm = bmesh.new()
    for n in names:
        o = scene.objects.get(n)
        if o:
            bm.from_mesh(o.data)
    o = to_obj("Backing", bm, free=True)
    decimate_to(o, budget)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.03)
    # Push toward the car's centre line, not along the normals (downloads have panels facing both ways, and a
    # normal pointing out would push the backing through the paint). Then make sure it ended up inside the body.
    ys = [w[0].y for w in wheel_info.values()]
    y_a, y_b = min(ys), max(ys)
    zc = (cab.floor_z + cab.belt_z) / 2
    for v in bm.verts:
        axis = Vector((0.0, min(max(v.co.y, y_a), y_b), zc))
        d = axis - v.co
        if d.length < 1e-6:
            continue
        d.normalize()
        p = v.co + d * inset
        hit = body_tree.ray_cast(axis, -d)                  # from the centre line out through this point
        if hit[0] is not None:
            lim = (hit[0] - axis).length - inset * 0.5
            if (p - axis).length > lim:
                p = axis - d * max(0.0, lim)
        v.co = p
    # decimation can bridge a thin part with big faces that cut through the cabin (the Lithe S soft top: a sheet
    # at head height, which the cabin liner then wrapped): a backing face must stay on the body it backs
    stray = [f for f in bm.faces if (body_tree.find_nearest(f.calc_center_median())[0] - f.calc_center_median()).length > 0.5]
    bmesh.ops.delete(bm, geom=stray, context="FACES")
    print(f"  backing faces off the body (decimation bridges): {len(stray)} removed")
    bm.to_mesh(o.data)
    bm.free()
    return o


# Chrome gets backing too: window frames in chrome (the Datsun B-pillar) were seen from inside by their back faces,
# which are not drawn, so occupants saw out through them (leaks 0.37 -> 0.01). Its own budget: sharing the 3000 faces
# coarsened the paint's backing and opened seams to the outside view (Sprite QA 20 -> 41).
backing = backing_shell(("Shell", "Trim"))
if scene.objects.get("Chrome"):
    backing = interior_kit.join([backing, backing_shell(("Chrome",), budget=1500)], "Backing")
tag_source(backing, "backing")
tubs = wheel_tubs()
interior_kit.join([scene.objects["Shell"], seal], "Shell")
trim_obj = scene.objects.get("Trim")
if trim_obj:
    interior_kit.join([trim_obj, liner, tubs], "Trim")
hl_front = ws_top_y - 0.35
hl_back = (max(v.y for v in rw_v) + 0.35) if rw_v else y_lo
from mathutils.bvhtree import BVHTree  # noqa: E402
sbm = bmesh.new()
sbm.from_mesh(shell.data)
tree = BVHTree.FromBMesh(sbm)
sbm.free()
NX, NY = 14, 12
hbm = bmesh.new()
grid = []
for j in range(NY + 1):
    y = hl_back + (hl_front - hl_back) * j / NY
    row = []
    for i in range(NX + 1):
        x = cab.half_belt * 0.8 * (2 * i / NX - 1)
        hit = body_tree.ray_cast(Vector((x, y, 50.0)), Vector((0, 0, -1)))     # glass roofs count
        z = hit[0].z - 0.2 if hit[0] is not None and hit[0].z > cab.belt_z + 0.3 else cab.roof_z - 0.3
        row.append(hbm.verts.new((x, y, min(z, cab.roof_z + 0.05))))
    grid.append(row)
# smooth the heights without ever raising one (the roof edge and windshield header would otherwise fold the edge
# rows): the lowest of the 3x3 neighbours, then one 3x3 mean, which can only reach the same neighbours
_z = [[v.co.z for v in row] for row in grid]
_nb = lambda src, j, i: [src[b][a] for b in range(j - 1, j + 2) for a in range(i - 1, i + 2) if 0 <= b <= NY and 0 <= a <= NX]
_z = [[min(_nb(_z, j, i)) for i in range(NX + 1)] for j in range(NY + 1)]
_z = [[sum(_nb(_z, j, i)) / len(_nb(_z, j, i)) for i in range(NX + 1)] for j in range(NY + 1)]
for j in range(NY + 1):
    for i in range(NX + 1):
        grid[j][i].co.z = _z[j][i]
for j in range(NY):
    for i in range(NX):
        hbm.faces.new((grid[j][i], grid[j + 1][i], grid[j + 1][i + 1], grid[j][i + 1]))
hbm.normal_update()
for f in hbm.faces:
    if f.normal.z > 0:
        f.normal_flip()
hl = to_obj("Headliner", hbm, free=True)
smooth(hl, 60)
_hl_bm = bmesh.new()
_hl_bm.from_mesh(hl.data)
_hl_tree = BVHTree.FromBMesh(_hl_bm)
_hl_bm.free()


def _ceiling(x, y):
    y = min(max(y, hl_back + 0.05), hl_front - 0.05)
    hit = _hl_tree.ray_cast(Vector((x, y, cab.floor_z + 0.5)), Vector((0, 0, 1)))
    return hit[0].z if hit[0] is not None else cab.roof_z - 0.2


cab.ceiling = _ceiling
# pillars and any other body panel seen from inside: measured from the occupants' eyes once the cabin is built (7d)
print(f"  headliner y {hl_back:.2f}..{hl_front:.2f}")

# the door line again, now against what is left of the body. The first measurement (step 3) also saw the source's
# own door panels, which step 4 removes as hidden interior: on the X7 that put the kit's door tops 0.3-0.45 studs
# inboard of the real door, and the cabin liner crumpled into the gap along every window sill.
_wall_bm = bmesh.new()
for _o in scene.objects:
    if _o.type == "MESH" and _o.name.startswith(("Shell", "Trim", "Chrome", "Backing")):
        _t = _o.data.copy()
        _t.transform(_o.matrix_world)
        _wall_bm.from_mesh(_t)
        bpy.data.meshes.remove(_t)
_wall_tree = BVHTree.FromBMesh(_wall_bm)
_wall_bm.free()
_hb = inner_half_width(cab.belt_z - 0.12, _y0, _y1, tree=_wall_tree)
_hd = min(inner_half_width(z, _y0, _y1, pct=0.25, tree=_wall_tree) or 0.0
          for z in (cab.floor_z + 1.0, cab.floor_z + 1.5, cab.belt_z - 0.3))
if _hb and _hd:
    _hd -= 0.16
    _hb = min(_hb - 0.1, _hd + 0.05)
    print(f"  door line measured on the body: belt {cab.half_belt:.2f} -> {max(cab.half_belt, _hb):.2f}, "
          f"door {cab.half_door:.2f} -> {max(cab.half_door, _hd):.2f}")
    cab.half_belt, cab.half_door = max(cab.half_belt, _hb), max(cab.half_door, _hd)

def _wall_x(s, y, z):
    """|x| of the body's inside face at (y, z) on side s, looking out from 0.4 inboard of the belt line."""
    hit = _wall_tree.ray_cast(Vector((s * (cab.half_belt - 0.4), y, z)), Vector((s, 0, 0)), 0.9)
    return abs(hit[0].x) if hit[0] is not None else None


cab.wall_x = _wall_x         # the door tops: the body tucks in toward the A-pillar (Mareva: 2.29 where the belt is 2.37)
kit_style = "vintage" if STYLE == "vintage" else "modern"
cab.belts = False           # laid on the finished pillar trim instead (fit_belts, after the cabin liner)
info = interior_kit.build(style=kit_style, c=cab)
# defroster panel: closes the gap between the dash and the windshield base (else the engine bay shows through)
dy0, dy1 = cab.dash_front_y - 0.3, ws_bottom_y + 0.15   # stops short of the cowl gap
# ends inside the dark backing shell, measured over the dash it ramps back across: out to the skin they showed through
# the shut line at the A-pillar foot (Mareva)
_dw = interior_kit._fit_x(cab, cab.half_belt, (cab.face_y, cab.dash_front_y - 0.1, dy0 + 0.1, dy1 - 0.1), ws_bottom_z - 0.1)
defrost = interior_kit.cube("Defroster", (0, (dy0 + dy1) / 2, ws_bottom_z - 0.07), (2 * _dw, dy1 - dy0, 0.12), bevel=0.04)


def fit_under_windshield(o, y_back, step=0.2, clear=0.06):
    """The panel between the dash and the windshield base must close that gap all the way across, or the cabin
    liner fills what is left with lumps right in the driver's view. As one coarse box it could not follow the body:
    sliced every `step` across, the containment step (7b) bends each slice tight against the hull. Where a
    windshield's base rises towards the A-pillars, each slice also ramps from the dash top at its back edge up to
    `clear` under the glass base measured at its own x. Returns the largest lift."""
    # the base measured on the glass surface with rays, not from its vertices: the base edge has vertices only every
    # so often, and the front-most vertex of a band without one is high up the glass (that made spikes)
    from mathutils.bvhtree import BVHTree as _BVH
    vs, ps = [], []
    for f in ws:
        ps.append(list(range(len(vs), len(vs) + len(f.verts))))
        vs.extend(v.co.copy() for v in f.verts)
    wst = _BVH.FromPolygons(vs, ps, epsilon=0.0)
    top = max(v.z for v in ws_v) + 1.0
    base = []                                        # (x, y, z) of the glass base, every `step` across the car
    for i in range(int(2 * cab.half_belt / step) + 1):
        x = -cab.half_belt + i * step
        y = ws_bottom_y + 0.05
        while y > ws_top_y:
            hit = wst.ray_cast(Vector((x, y, top)), Vector((0, 0, -1)), 2 * top)
            if hit[0] is not None:
                base.append((x, y, hit[0].z))
                break
            y -= 0.02
    if len(base) < 2:
        return 0.0

    def at(x):
        x = min(max(x, base[0][0]), base[-1][0])
        i = next((k for k in range(1, len(base)) if base[k][0] >= x), len(base) - 1)
        a, b = base[i - 1], base[i]
        t = min(1.0, max(0.0, (x - a[0]) / max(b[0] - a[0], 1e-6)))
        return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t

    bm = bmesh.new()
    bm.from_mesh(o.data)
    width = max(v.co.x for v in bm.verts) - min(v.co.x for v in bm.verts)
    along_x = [e for e in bm.edges if abs(e.verts[0].co.x - e.verts[1].co.x) > 0.5 * width]
    bmesh.ops.subdivide_edges(bm, edges=along_x, cuts=max(1, int(width / step)), use_grid_fill=True)
    top0 = max(v.co.z for v in bm.verts)
    most = 0.0
    for v in bm.verts:
        yb, zb = at(v.co.x)
        lift = max(0.0, zb - clear - top0)
        t = min(1.0, max(0.0, (v.co.y - y_back) / max(yb - y_back, 0.1)))
        v.co.z += lift * t
        most = max(most, lift)
    bm.to_mesh(o.data)
    bm.free()
    return most


print(f"  defroster panel ramps up to {fit_under_windshield(defrost, dy0):.2f} studs to meet the windshield base")
BENDABLE = [liner_low, defrost, scene.objects["Carpet"]]

# ----------------------------------------------------------------------------- 7b. keep every interior part inside the body
# Generic containment: a vertex of any cabin part must sit inside the exterior hull, measured by rays cast from the
# cabin centre line outwards (sideways), from below (up) and from the cabin centre (forwards / backwards).
# Long edges are split first so big boxes (floor, defroster) can bend around wheel arches and sills.
from mathutils.bvhtree import BVHTree  # noqa: E402

EXTERIOR_PREFIX = ("Shell", "Trim", "Chrome", "Glass", "Plate", "Light_", "Wheel_")
ext_bm = bmesh.new()
for o in scene.objects:
    if o.type == "MESH" and o.name.startswith(EXTERIOR_PREFIX):
        tmp = o.data.copy()
        tmp.transform(o.matrix_world)
        ext_bm.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)
hull = BVHTree.FromBMesh(ext_bm)
ext_bm.free()
MARGIN = 0.08
cab_cy = (ws_bottom_y + ((cab.rear_seat_y - 1.6) if cab.rear else (cab.seat_y - 1.6))) / 2


def clamp_axis(p, origin, direction):
    """Distance along direction from origin to the hull, or None."""
    hit = hull.ray_cast(origin, direction)
    return None if hit[0] is None else (hit[0] - origin).dot(direction)


moved_total = {}
for o in BENDABLE:
    bm = bmesh.new()
    bm.from_mesh(o.data)
    long_edges = [e for e in bm.edges if e.calc_length() > 0.45]
    if long_edges:
        bmesh.ops.subdivide_edges(bm, edges=long_edges, cuts=2, use_grid_fill=True)
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    moved = 0
    for v in bm.verts:
        p = v.co.copy()
        sx = 1.0 if p.x >= 0 else -1.0
        d = clamp_axis(p, Vector((0.0, p.y, p.z)), Vector((sx, 0, 0)))          # sideways
        if d is not None and abs(p.x) > d - 0.02:
            p.x = sx * max(0.0, d - MARGIN)
        d = clamp_axis(p, Vector((p.x, p.y, cab.floor_z + 0.2)), Vector((0, 0, 1)))   # up
        if d is not None and p.z > cab.floor_z + 0.2 + d - 0.02:
            z_new = cab.floor_z + 0.2 + d - MARGIN
            if o is defrost and p.z - z_new > 0.5:
                # a panel far below the defroster, not the skin above it (Volta Q's firewall, kept because it is seen
                # through the empty engine bay) dragged it down 2 studs into a crumpled sheet: test from just under it
                d = clamp_axis(p, Vector((p.x, p.y, p.z - 0.3)), Vector((0, 0, 1)))
                z_new = p.z - 0.3 + d - MARGIN if d is not None and d < 0.3 + 0.02 else p.z
            p.z = z_new
        sy = 1.0 if p.y >= cab_cy else -1.0                                       # forward / back
        d = clamp_axis(p, Vector((p.x, cab_cy, p.z)), Vector((0, sy, 0)))
        if d is not None and abs(p.y - cab_cy) > d - 0.02:
            p.y = cab_cy + sy * max(0.0, d - MARGIN)
        if (p - v.co).length > 1e-4:
            v.co = p
            moved += 1
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bm.to_mesh(o.data)
    bm.free()
    if moved:
        moved_total[o.name] = moved
print("  containment: vertices pulled inside the body", moved_total)
import visibility  # noqa: E402
_ext0 = [o for o in scene.objects if o.type == "MESH" and o.name.startswith(EXTERIOR_PREFIX)]
# below the belt only body panels surround the door skin, and their seams are backed: any view of it is a fault
print("  door skin", visibility.cull_visible(_ext0 + [backing], [liner_low], aperture=0.0,
                                           where=lambda c: c.z < cab.belt_z - 0.4))
interior_kit.join([scene.objects["Interior"], liner_low], "Interior")

# ----------------------------------------------------------------------------- 7c'. glass edges: where each window edge meets the body
def _glass_edge_targets(max_w=0.6):
    """Every boundary edge of the glass and, per edge vertex, the nearest body point beyond the edge or outward of
    the glass (where a slot between them closes). Returns (glass bmesh, boundary edges, {vert: (body point, glass
    normal out)}, body tree, all-parts tree, owners, exterior names) or None,
    used by close_glass_edge_slots."""
    gl = [x for x in scene.objects if x.type == "MESH" and x.name.startswith("Glass")]
    body = [x for x in scene.objects if x.type == "MESH" and x.name.startswith(EXTERIOR_PREFIX)
            and not x.name.startswith(("Glass", "Wheel_"))]
    if not gl or not body:
        return None

    def tree_of(objs):
        vs, ps, own = [], [], []
        for x in objs:
            b0 = len(vs)
            vs.extend(x.matrix_world @ v.co for v in x.data.vertices)
            for p in x.data.polygons:
                ps.append([b0 + i for i in p.vertices])
                own.append(x.name)
        return BVHTree.FromPolygons(vs, ps, epsilon=0.0), own
    body_tree, _ = tree_of(body)
    ext_names = {x.name for x in scene.objects if x.type == "MESH" and x.name.startswith(EXTERIOR_PREFIX)}
    all_tree, all_own = tree_of([x for x in scene.objects if x.type == "MESH"
                                 and not x.name.startswith(("Marker_", "Preview_"))])
    gbm = bmesh.new()
    for x in gl:
        tmp = x.data.copy()
        tmp.transform(x.matrix_world)
        gbm.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)
    bmesh.ops.remove_doubles(gbm, verts=gbm.verts, dist=0.002)
    gbm.normal_update()
    ys = [w[0].y for w in wheel_info.values()] or [0.0]
    zc = (cab.floor_z + cab.belt_z) / 2

    def outward(p, n):
        out = p - Vector((0.0, min(max(p.y, min(ys)), max(ys)), zc))
        return n if n.dot(out) >= 0 else -n
    edges = [e for e in gbm.edges if e.is_boundary and e.calc_length() > 1e-4]
    vdir = {}                                    # per boundary vertex: glass normal (out) and in-plane direction
    for e in edges:
        f = e.link_faces[0]
        m = (e.verts[0].co + e.verts[1].co) / 2
        ng = outward(m, f.normal.copy())
        t = (e.verts[1].co - e.verts[0].co).cross(ng).normalized()
        if t.dot(m - f.calc_center_median()) < 0:
            t = -t
        for v in e.verts:
            a = vdir.setdefault(v, [Vector(), Vector()])
            a[0] += ng
            a[1] += t
    target = {}
    for v, (ng, t) in vdir.items():
        if ng.length < 1e-6 or t.length < 1e-6:
            continue
        ng, t = ng.normalized(), t.normalized()
        best = None
        for q, _, _, dist in body_tree.find_nearest_range(v.co, max_w):
            r = q - v.co
            # beyond the edge, or outward of the glass (the X7's roof lip overhangs its rear window's top edge),
            # never behind the glass
            ahead, outw = r.dot(t), r.dot(ng)
            beyond = ahead > 0.02 and outw > -1.5 * ahead
            over = outw > 0.02 and ahead > -outw       # outward, at most 45 degrees back over the glass
            if (beyond or over) and (best is None or dist < best[1]):
                best = (q.copy(), dist)
        if best is not None:
            target[v] = (best[0], ng)
    return gbm, edges, target, body_tree, all_tree, all_own, ext_names


# ----------------------------------------------------------------------------- 7d. cabin liner where occupants see the body
# Roblox draws one side of a face, so a body panel seen from inside is a hole (sky through the A-pillar). The liner is
# the boundary of the cabin's sealed air, kept where bare body (or a hole) would show: one smooth surface, the same
# from every seat. (Built from one eye's depth map, or from copies of the source's panels, it looked right from that
# eye only and broke into shards from the others.) See cabin_liner.py.
import cabin_liner  # noqa: E402
import interior_audit  # noqa: E402
interior_kit.join([scene.objects["Interior"], defrost], "Interior")   # dash colour; a wall for the liner
_walls = []
for _o in scene.objects:
    if _o.type != "MESH" or _o.name.startswith(("Marker_", "Preview_", "Wheel_")):
        continue
    _walls.append((_o, cabin_liner.GLASS if _o.name.startswith("Glass") else
                   cabin_liner.BODY if _o.name.startswith(EXTERIOR_PREFIX + ("Backing",)) else cabin_liner.COVER))
_gy = [v.co.y for v in glass_bm.verts]
# rear cut: the back of the body, not the rear glass. A hatch's boot floor runs on behind the lowest point of the
# tailgate glass and the rear seats see it; a sedan's trunk is sealed off by the seat back, so it gets no liner.
_rear_y = min(min(_gy) - 0.3, min((o.matrix_world @ v.co).y for o in scene.objects if o.name == "Shell" for v in o.data.vertices))
_cowl = (ws_bottom_y - 0.9, ws_bottom_z + 0.25)
_liner, _why = cabin_liner.build(
    _walls, [e for _, e in interior_audit.eyes_of(scene)],
    box=((_rear_y, cab.floor_z - 0.3), (ws_bottom_y + 0.4, cab.roof_z + 1.5)),
    belt_z=cab.belt_z, cowl=_cowl)
if _liner is None:
    print(f"  WARNING no cabin liner: {_why}. Occupants will see through the body: fix the model or the seam closing")
else:
    # pillars and roof rails: one smooth moulded sheet with clean window openings in place of the liner's upper part
    # there (the voxel surface came out crumpled). See greenhouse_trim.py.
    import greenhouse_trim

    _tree, _lab, _ = cabin_liner._wall_tree([w for w in _walls if w[1] in (cabin_liner.BODY, cabin_liner.GLASS)])
    _sheet, _gh = greenhouse_trim.build(_tree, [l == cabin_liner.GLASS for l in _lab], cab.belt_z, min(_gy),
                                        ws_bottom_y, _liner["upper"])
    if _sheet is None:
        print(f"  no greenhouse trim: {_gh}")
    else:
        print(f"  greenhouse trim replaces {_gh} upper liner faces")
        _o = to_obj("Headliner_Trim", _sheet, free=True)
        for _p in _o.data.polygons:
            _p.use_smooth = True
        tag_source(_o, "liner")
        interior_kit.join([scene.objects["Headliner"], _o], "Headliner")
        # the liner the sill rule keeps over the dash's ends bulges in front of the sheet: drop_dash_lump() decides
        _lay = _liner["upper"].faces.layers.int.new("dash_lump")
        for _f in _liner["upper"].faces:
            _c = _f.calc_center_median()
            _f[_lay] = int(_c.y >= cab.face_y and _c.z >= cab.dash_top - 0.03)
    for _key, _part in (("upper", "Headliner"), ("lower", "Interior")):
        _o = to_obj(_part + "_Liner", _liner[_key], free=True)
        for _p in _o.data.polygons:
            _p.use_smooth = True
        tag_source(_o, "liner")
        print(f"  cabin liner ({_part.lower()} colour): {len(_o.data.polygons)} faces")
        interior_kit.join([scene.objects[_part], _o], _part)


def fit_belts(w=0.2, t=0.04, clear=0.01, step=0.2):
    """Seat belts run down the B-pillar trim. The kit placed them from the door line, a fixed distance in: on a car
    whose greenhouse leans in (Volta Q) the strap stood 0.15-0.2 studs off the pillar, a loose rod in the rear
    occupants' view. Each belt is laid on the pillar trim as it was built: rays out from the cabin centre line every
    `step` up the pillar meet the trim (Headliner: liner and greenhouse sheet); below the belt line, or where a ray
    finds no trim facing it, the strap keeps the kit's door line. Returns the strap's largest move."""
    hl = scene.objects.get("Headliner")
    if hl is None:
        return 0.0
    _m = hl.data.copy()
    _m.transform(hl.matrix_world)
    _bm = bmesh.new()
    _bm.from_mesh(_m)
    bpy.data.meshes.remove(_m)
    tree = BVHTree.FromBMesh(_bm)
    _bm.free()
    y = cab.b_pillar_y + 0.1
    moved = 0.0
    straps = []
    for s in (-1, 1):
        z0, z1 = cab.floor_z + 1.2, interior_kit.ceil(cab, s * (cab.half_belt - 0.15), cab.b_pillar_y) - 0.25
        x0, x1 = s * (cab.half_door - 0.2), s * (cab.half_belt - 0.15)
        n = max(2, int((z1 - z0) / step) + 1)
        pts = []
        for i in range(n + 1):
            z = z0 + (z1 - z0) * i / n
            x = x0 + (x1 - x0) * i / n                    # the kit's straight strap
            if z > cab.belt_z:
                h = tree.ray_cast(Vector((0, y, z)), Vector((s, 0, 0)))
                if h[0] is not None and h[1].x * s < 0:   # the trim's front, facing the cabin
                    xt = h[0].x - s * (t / 2 + clear)
                    moved = max(moved, abs(xt - x))
                    x = xt
            pts.append(Vector((x, y, z)))
        bm = bmesh.new()
        rings = [[bm.verts.new(p + Vector((dx, dy, 0))) for dx, dy in ((-t / 2, -w / 2), (t / 2, -w / 2), (t / 2, w / 2), (-t / 2, w / 2))]
                 for p in pts]
        for a, b in zip(rings, rings[1:]):
            for k in range(4):
                bm.faces.new((a[k], a[(k + 1) % 4], b[(k + 1) % 4], b[k]))
        bm.faces.new(rings[0][::-1])
        bm.faces.new(rings[-1])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        straps.append(to_obj("Belt", bm, free=True))
    interior_kit.join([scene.objects["Interior"]] + straps, "Interior")
    return moved


if kit_style == "vintage":
    print("  no shoulder belts (vintage: lap-belt era; the dark strap read as a slab in the close cameras)")
else:
    print(f"  seat belts laid on the pillar trim (moved up to {fit_belts():.2f} studs from the door line)")

# ----------------------------------------------------------------------------- 7b'. window edges meet the body
def close_glass_edge_slots(max_w=0.6):
    """Where a window's edge stops short of the body (the X7's rear glass ends below the roof lip), the slot between
    them shows the cabin from outside. Closing it by darkening the cabin faces behind it fails: the occupants see the
    same faces. So the slot itself gets a dark strip from the glass edge to the nearest body, facing out. One-sided:
    from inside it is a back face and hides nothing. Only strips with open air outside and the cabin behind are kept.
    Returns the number of strip faces added to Trim."""
    got = _glass_edge_targets(max_w)
    if got is None or not scene.objects.get("Trim"):
        return 0
    gbm, edges, target, body_tree, all_tree, all_own, ext_names = got
    sphere = []                                  # view directions: 96 spread over the sphere
    for i in range(96):
        z = 1 - 2 * (i + 0.5) / 96
        rr = math.sqrt(max(0.0, 1 - z * z))
        sphere.append(Vector((rr * math.cos(2.39996 * i), rr * math.sin(2.39996 * i), z)))
    quads = []
    dbg = Vector(tuple(map(float, os.environ["CC_STRIP_DEBUG"].split(",")))) if os.environ.get("CC_STRIP_DEBUG") else None
    for e in edges:
        a, b = e.verts
        if dbg is not None and ((a.co + b.co) / 2 - dbg).length < 0.3:
            print("   strip debug edge", tuple(round(x, 2) for x in (a.co + b.co) / 2), "targets", a in target, b in target)
        if a not in target or b not in target:
            continue
        qa, ng = target[a]
        qb = target[b][0]
        quad = [a.co.copy(), b.co.copy(), qb, qa]
        c = sum(quad, Vector()) / 4
        nq = (quad[1] - quad[0]).cross(quad[3] - quad[0])
        if nq.length < 1e-8:
            continue
        nq = nq.normalized()
        if nq.dot(ng) < 0:
            nq = -nq
            quad.reverse()

        # along a sight line from open air through the strip's place, the first thing behind it is the cabin
        # (not glass, not body): only then does an outsider see in through the slot
        def sees_in(p, n):
            for d in sphere:
                if d.dot(n) > 0.05 and all_tree.ray_cast(p + d * 0.01, d, 30.0)[0] is None:
                    hit = all_tree.ray_cast(p - d * 0.01, -d, 3.0)
                    if hit[0] is None or all_own[hit[2]] not in ext_names:
                        return True
            return False
        far = c.lerp((quad[2] + quad[3]) / 2, 0.6)
        # face the side the outside sight lines come from: usually the glass's outside, but a slot under an
        # overhanging lip opens backwards (the X7's rear window top)
        for n_try, flip_q in ((nq, False), (-nq, True)):
            if sees_in(c, n_try) or sees_in(far, n_try):
                quads.append(quad[::-1] if flip_q else quad)
                break
        else:
            if dbg is not None and (c - dbg).length < 0.3:
                print("   strip debug: not seen in", tuple(round(x, 2) for x in c), "nq", tuple(round(x, 2) for x in nq))
    gbm.free()
    if not quads:
        return 0
    trim = scene.objects["Trim"]
    bm = bmesh.new()
    bm.from_mesh(trim.data)
    lay = bm.faces.layers.int.get("src_tag") or bm.faces.layers.int.new("src_tag")
    inv = trim.matrix_world.inverted()
    fresh = []
    for quad in quads:
        vs = [bm.verts.new(inv @ q) for q in quad]
        fresh += vs
        f = bm.faces.new(vs)
        f[lay] = SRC_TAGS["seal"]
        f.smooth = False
    bmesh.ops.remove_doubles(bm, verts=fresh, dist=0.001)     # neighbouring strips share their corners
    bm.to_mesh(trim.data)
    bm.free()
    return len(quads)


print(f"  window edges: {close_glass_edge_slots()} strip faces close slots between glass and body")

def end_walls():
    """Downloads often come without an engine or a floor pan (or they are dropped with the mechanics): through an
    open grille the view runs down the empty bay into the footwells, and under the rear bumper it runs along the
    underside onto the boot floor (Bastion X: the final cull then took the carpet's top there, and the occupants saw
    the road through the floor). A real car shows its dark radiator and its rear valance there: one quad per end,
    just beyond the tyres, between the wheel houses, from below the axle up to the body above, facing out. Built
    before the final cull, so the cull counts them as body."""
    trim = scene.objects.get("Trim")
    if not trim or not wheel_houses:
        return None
    _b = bmesh.new()
    for n in ("Shell", "Trim", "Chrome"):
        if scene.objects.get(n):
            _b.from_mesh(scene.objects[n].data)
    tree = BVHTree.FromBMesh(_b)
    _b.free()
    out, walls = {}, []
    for name, sign in (("radiator", 1), ("valance", -1)):
        end = [(wc, x_in, wr) for wc, s, x_in, wr, _r in wheel_houses if wc.y * sign > 0]
        if not end:
            continue
        wc, x_in, wr = max(end, key=lambda h: h[0].y * sign)
        y = wc.y + sign * (wr + 0.1)
        hw = min(h[1] for h in end) - 0.05
        tops = [tree.ray_cast(Vector((x, y, wc.z)), Vector((0, 0, 1)), 20.0)[0] for x in (-hw * 0.8, 0.0, hw * 0.8)]
        z1 = min((h.z for h in tops if h is not None), default=cab.belt_z) - 0.08
        z0 = wc.z - 0.7 * wr
        if z1 <= z0:
            continue
        bm = bmesh.new()
        f = bm.faces.new([bm.verts.new(p) for p in ((-hw, y, z0), (hw, y, z0), (hw, y, z1), (-hw, y, z1))])
        f.normal_update()
        if f.normal.y * sign < 0:
            f.normal_flip()
        o = to_obj(name.title(), bm, free=True)
        tag_source(o, "backing")
        walls.append(o)
        out[name] = (round(y, 2), round(2 * hw, 2), round(z1 - z0, 2))
    if walls:
        interior_kit.join([trim] + walls, "Trim")
    return out


print("  end walls (y, width, height):", end_walls())

# ----------------------------------------------------------------------------- 7c. last line of defence
# Whatever the source model looks like, no cabin face may be visible from outside the closed car (glass counted as
# a wall). Ray-traced from ~50 view directions with Roblox's one-sided drawing; offending faces are removed.
import visibility  # noqa: E402
_ext = [o for o in scene.objects if o.type == "MESH" and o.name.startswith(EXTERIOR_PREFIX)]
_inn = [o for o in scene.objects if o.type == "MESH" and not o.name.startswith(EXTERIOR_PREFIX + ("Marker_", "Backing"))]
print("  kept out of wheel houses", {o.name: k for o in _inn if (k := keep_out_of_wheel_houses(o))})
_inn.append(backing)                       # the backing may only show through seams, never poke out
print("  culled", visibility.cull_visible(_ext, _inn, seal=("Headliner",), back_seal=("Headliner", "Interior"),
                                         protect_tags=(SRC_TAGS["liner"],)))
tag_source(scene.objects.get("WindowSeal"), "seal")


def drop_seen_from(o, eyes, move_to=None, only=None):
    """Delete faces of o whose front side an occupant can see (glass is see-through; like Roblox, a face seen from
    behind is not drawn, so it neither shows nor hides anything). For the dark backing: it may close seams for the
    outside view, it must never show inside the cabin. move_to(centre, normal) -> part name: hand those faces to that
    part instead (the window seal is lining seen from outside: what the occupants see of it keeps the liner's colour).
    only: test just these face indices."""
    occ = [x for x in scene.objects if x.type == "MESH" and not x.name.startswith(("Glass", "Marker_", "Preview_"))]
    vs, ps, own, nrm = [], [], [], []
    for x in occ:
        b = len(vs)
        mw_x = x.matrix_world
        nm = mw_x.to_3x3().inverted_safe().transposed()
        vs.extend(mw_x @ v.co for v in x.data.vertices)
        for p in x.data.polygons:
            ps.append([b + i for i in p.vertices])
            own.append((x.name, p.index))
            nrm.append((nm @ p.normal).normalized())
    t = BVHTree.FromPolygons(vs, ps, epsilon=0.0)
    mw = o.matrix_world
    nmo = mw.to_3x3().inverted_safe().transposed()
    kill = []

    def first_front(e, d, dist):
        org = e.copy()
        for _ in range(32):
            hit = t.ray_cast(org, d, dist + 0.01 - (org - e).length)
            if hit[0] is None:
                return None
            if nrm[hit[2]].dot(d) < 0:
                return own[hit[2]]
            org = hit[0] + d * 1e-3
        return None
    for p in o.data.polygons:
        if only is not None and p.index not in only:
            continue
        n = (nmo @ p.normal).normalized()
        c = mw @ p.center
        pts = [c] + [c.lerp(mw @ o.data.vertices[i].co, 0.85) for i in p.vertices]
        for e in eyes:
            if any(n.dot(q - e) < 0 and first_front(e, (q - e).normalized(), (q - e).length) == (o.name, p.index)
                   for q in pts):
                kill.append(p.index)
                break
    if kill and move_to:
        nm = mw.to_3x3().inverted_safe().transposed()
        groups = {}
        for i in kill:
            p = o.data.polygons[i]
            groups.setdefault(move_to(mw @ p.center, (nm @ p.normal).normalized()), set()).add(i)
        for target, ks in groups.items():
            if not scene.objects.get(target):
                continue
            part = bmesh.new()
            part.from_mesh(o.data)
            part.faces.ensure_lookup_table()
            bmesh.ops.delete(part, geom=[f for f in part.faces if f.index not in ks], context="FACES")
            part.transform(o.matrix_world)
            piece = to_obj(target + "_moved", part, free=True)
            tag_source(piece, "seal_inside")
            weld_tag(interior_kit.join([scene.objects[target], piece], target), SRC_TAGS["seal_inside"])
    if kill:
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bm.faces.ensure_lookup_table()
        bmesh.ops.delete(bm, geom=[bm.faces[i] for i in kill], context="FACES")
        bm.to_mesh(o.data)
        bm.free()
    return len(kill)


def weld_tag(o, tag, dist=1e-4):
    """Faces handed back to a part arrive as a loose island: weld them to the faces they were cut from, or the
    shading breaks along every seam (the greenhouse trim's A-pillar edges came out wrinkled)."""
    bm = bmesh.new()
    bm.from_mesh(o.data)
    lay = bm.faces.layers.int.get("src_tag")
    mine = {v for f in bm.faces if f[lay] == tag for v in f.verts}
    tm = bmesh.ops.find_doubles(bm, verts=list(bm.verts), dist=dist)["targetmap"]
    bmesh.ops.weld_verts(bm, targetmap={a: b for a, b in tm.items() if a in mine or b in mine})
    bm.to_mesh(o.data)
    bm.free()


_occupants = [e for _, e in interior_audit.eyes_of(scene)]
print(f"  backing faces an occupant sees the front of: {drop_seen_from(backing, _occupants)} removed")
if scene.objects.get("WindowSeal"):
    # in the headliner's colour the seal faces on the dash top along the windshield base showed as light stripes
    _seal_part = lambda c, n: "Headliner" if cabin_liner.headliner_side(c, n, cab.belt_z, _cowl) else "Interior"
    print(f"  window seal faces an occupant sees: {drop_seen_from(scene.objects['WindowSeal'], _occupants, _seal_part)}"
          " given back the colour of the liner around them")
_split = bool(os.environ.get("CC_SPLIT_DEBUG"))    # audits: keep the backing and the window seal apart
if _split:
    backing.name = "DebugBacking"
    if scene.objects.get("WindowSeal"):
        scene.objects["WindowSeal"].name = "DebugSeal"
else:
    interior_kit.join([scene.objects.get("Trim"), backing], "Trim")     # no Trim role (the ZIS): the backing becomes it
    interior_kit.join([scene.objects["Trim"], scene.objects.get("WindowSeal")], "Trim")



def take_flag(o, name):
    """Faces marked with an int attribute by an earlier step; the attribute is removed."""
    a = o.data.attributes.get(name)
    if a is None:
        return None
    flag = [0] * len(o.data.polygons)
    a.data.foreach_get("value", flag)
    o.data.attributes.remove(a)
    return {i for i, v in enumerate(flag) if v}


def short_runs(o, faces, min_len):
    """Faces of the edge-connected runs in `faces` whose vertices all lie within min_len of each other."""
    by_edge = {}
    for i in faces:
        for k in o.data.polygons[i].edge_keys:
            by_edge.setdefault(k, []).append(i)
    out, seen = set(), set()
    for i0 in faces:
        if i0 in seen:
            continue
        run, todo = [], [i0]
        seen.add(i0)
        while todo:
            i = todo.pop()
            run.append(i)
            for k in o.data.polygons[i].edge_keys:
                for j in by_edge[k]:
                    if j not in seen:
                        seen.add(j)
                        todo.append(j)
        co = [o.data.vertices[v].co for i in run for v in o.data.polygons[i].vertices]
        if max((p - q).length for p in co for q in co) < min_len:
            out.update(run)
    return out


def drop_unseen(o, cand, trim_drawn=False):
    """Drop the candidate faces of o that no occupant needs: a face goes only if every occupant who sees its front
    sees, in its place, a drawn cabin part or glass, never bare body or open air. Tested on the finished cabin (a
    face a later cull removes cannot vouch). trim_drawn: the model's own Trim faces (src_tag 0: cowl, window frames)
    count as drawn; its backing and the paint shell never do."""
    if cand is None:
        return None
    if not cand:
        return "0 of 0"
    vs, ps, ok, nrm = [], [], [], []      # ok: a drawn cabin part, or glass (seeing out is intended)
    for x in scene.objects:
        if x.type != "MESH" or x.name.startswith(("Marker_", "Preview_")):
            continue
        mw_x, nm = x.matrix_world, x.matrix_world.to_3x3().inverted_safe().transposed()
        good = not x.name.startswith(EXTERIOR_PREFIX + ("Backing",))
        tags = [-1] * len(x.data.polygons)
        if trim_drawn and x.name == "Trim" and x.data.attributes.get("src_tag"):
            x.data.attributes["src_tag"].data.foreach_get("value", tags)
        for p in x.data.polygons:
            if x == o and p.index in cand:
                continue
            ps.append(list(range(len(vs), len(vs) + len(p.vertices))))
            vs.extend(mw_x @ x.data.vertices[i].co for i in p.vertices)
            ok.append(None if x.name.startswith("Glass") else
                      good or (x.name == "Trim" and tags[p.index] == SRC_TAGS["source"]))
            nrm.append((nm @ p.normal).normalized())
    t = BVHTree.FromPolygons(vs, ps, epsilon=0.0)

    def shows_ok(e, d):
        org = e.copy()
        for _ in range(32):
            hit = t.ray_cast(org, d, 50.0)
            if hit[0] is None:
                return False                                # open air: a hole
            if ok[hit[2]] is None or nrm[hit[2]].dot(d) < 0:
                return ok[hit[2]] is not False              # glass, or the first drawn face
            org = hit[0] + d * 1e-3                         # seen from behind: not drawn, looked through
        return False
    mw, nmo = o.matrix_world, o.matrix_world.to_3x3().inverted_safe().transposed()
    kill = []
    for i in cand:
        p = o.data.polygons[i]
        n, c = (nmo @ p.normal).normalized(), mw @ p.center
        pts = [c] + [c.lerp(mw @ o.data.vertices[k].co, 0.85) for k in p.vertices]
        if all(shows_ok(e, (q - e).normalized()) for e in _occupants for q in pts if n.dot(q - e) < 0):
            kill.append(i)
    # a ray between the samples still found the gap through a dropped neighbour of a kept face: those stay as well
    held = {v for i in cand - set(kill) for v in o.data.polygons[i].vertices}
    kill = [i for i in kill if not held.intersection(o.data.polygons[i].vertices)]
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.faces[i] for i in kill], context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bm.to_mesh(o.data)
    bm.free()
    return f"{len(kill)} of {len(cand)}"


_hl = scene.objects.get("Headliner")
if _hl is not None:
    # The liner the greenhouse trim's sill rule keeps over the dash's ends bulges in front of the trim: a lump at each
    # A-pillar foot. Over an open gap between the dash end and the door it stays (dropping it all: Mareva leaks
    # 0.32 -> 0.34).
    print(f"  liner over the dash's ends: {drop_unseen(_hl, take_flag(_hl, 'dash_lump'))} faces dropped (the rest close a gap)")
    # Then, on what is left, trim-lip runs the culls cut shorter than 0.3 studs (a light flag at the windshield's
    # corner). A separate pass: judged together, the lips changed which dash-end faces stay (Lumo leaks 0.20 -> 0.21).
    _lips = take_flag(_hl, "lip")
    print(f"  short trim lips: {drop_unseen(_hl, short_runs(_hl, _lips or set(), 0.3), trim_drawn=True)} faces dropped")

    def loose_scraps(o, max_area=0.3):
        """Faces of edge-connected pieces under max_area: liner the culls cut loose from the rest (Nordvik: a flap
        at the B-pillar foot that poked through the front seat's back)."""
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bm.faces.ensure_lookup_table()
        seen, out = set(), set()
        for f0 in bm.faces:
            if f0.index in seen:
                continue
            isl, st = [], [f0]
            seen.add(f0.index)
            while st:
                f = st.pop()
                isl.append(f)
                for e in f.edges:
                    for g in e.link_faces:
                        if g.index not in seen:
                            seen.add(g.index)
                            st.append(g)
            if sum(f.calc_area() for f in isl) < max_area:
                out |= {f.index for f in isl}
        bm.free()
        return out
    # A third pass, after the other two (judged with them it would change what they keep: lesson 45)
    print(f"  loose liner scraps: {drop_unseen(_hl, loose_scraps(_hl))} faces dropped")


def drop_generated_crumbs(min_area=0.06):
    """Last debris pass (lesson 13): culling and joins after the liner and backing were built can leave a generated
    fragment (liner, backing, seal) on its own. An occupant sees it as a loose shard. Same island rule as the audit
    (vertices merged by position); the source's own faces (tag 0) are left alone. Only what an occupant sees goes:
    an unseen fragment of backing or seal may still close a seam for the outside view."""
    out = {}
    for name in ("Headliner", "Interior", "Trim"):
        o = scene.objects.get(name)
        if not o or not o.data.attributes.get("src_tag"):
            continue
        area = interior_audit._islands(o)
        tags = [0] * len(o.data.polygons)
        o.data.attributes["src_tag"].data.foreach_get("value", tags)
        small = {i for i, t in enumerate(tags) if t != SRC_TAGS["source"] and area[i] < min_area}
        if small:
            out[name] = drop_seen_from(o, _occupants, only=small)
    return out


print("  loose generated fragments removed", drop_generated_crumbs())


def drop_source_shards(max_area=0.06):
    """A loose scrap of the source body (a piece under max_area: slivers of the ZIS's window frame beside the driver)
    that an occupant sees reads as a floating shard, the audit's crumb. When no view from outside sees it either it is
    no detail of the car, only debris left behind the trim: drop it. Runs before the back copies, which would copy it.
    Glass counts as opaque here: a scrap seen from outside only through a window is cabin debris too."""
    body = [o for o in scene.objects if o.type == "MESH" and o.name.startswith(EXTERIOR_PREFIX)
            and not o.name.startswith(("Glass", "Wheel_", "Light_"))]
    glass = [o for o in scene.objects if o.type == "MESH" and o.name.startswith("Glass")]
    isl = interior_audit._islands_by_part(body)
    vis, out = None, {}
    for o in body:
        tags = [0] * len(o.data.polygons)
        if o.data.attributes.get("src_tag"):
            o.data.attributes["src_tag"].data.foreach_get("value", tags)
        small = [i for i, t in enumerate(tags) if t == SRC_TAGS["source"] and isl[o.name][i] < max_area]
        if not small:
            continue
        vis = vis or visibility.Visibility(body + glass, [], n_dirs=64)
        first = vis.owner.index((o.name, 0))
        mw, me = o.matrix_world, o.data
        nm = mw.to_3x3().inverted_safe().transposed()
        hidden = set()
        for i in small:
            p = me.polygons[i]
            c, n = mw @ p.center, (nm @ p.normal).normalized()
            pts = [c] + [c.lerp(mw @ me.vertices[k].co, 0.9) for k in p.vertices]
            if not any(vis._escapes(q, d, first + i) for d in vis.dirs if n.dot(d) > 0.08 for q in pts):
                hidden.add(i)
        if hidden:
            out[o.name] = drop_seen_from(o, _occupants, only=hidden)
    return out


print("  loose source shards seen only by occupants, removed:", drop_source_shards())


def fronts_for_backs_seen_from_outside(step=0.05):
    """A source panel the viewer meets from its back first (a cowl lip that curls under, a single-sided panel the
    download drew both sides of): Roblox does not draw it, so the view goes straight through. Each such face gets a
    flipped copy. A copy, not a flip: someone (an occupant at some angle) may see the front, and a flip would open a
    hole for them (Sprite's rear doors). Only the first face a ray meets counts: further in, a back belongs to the
    far side of the car."""
    objs = [o for o in scene.objects if o.type == "MESH" and not o.name.startswith(("Marker_", "Preview_"))]
    verts, polys, owner = [], [], []
    for o in objs:
        base = len(verts)
        verts.extend(o.matrix_world @ v.co for v in o.data.vertices)
        tags = [0] * len(o.data.polygons)
        if o.data.attributes.get("src_tag"):
            o.data.attributes["src_tag"].data.foreach_get("value", tags)
        nm = o.matrix_world.to_3x3().inverted_safe().transposed()
        cand = o.name.startswith(EXTERIOR_PREFIX) and not o.name.startswith(("Glass", "Wheel_"))
        area = interior_audit._islands(o) if cand else []
        for p in o.data.polygons:
            polys.append([base + i for i in p.vertices])
            # panels only: a small piece (a washer jet) is what the audit counts as a shard, so it stays as it was
            owner.append((o, p.index, (nm @ p.normal).normalized(),
                          cand and tags[p.index] == SRC_TAGS["source"] and area[p.index] >= 0.06))
    tree = BVHTree.FromPolygons(verts, polys, epsilon=0.0)
    back = {}

    def visit(i, d, _p):
        o, k, n, cand = owner[i]
        if cand and n.dot(d) < 0:
            back.setdefault(o, set()).add(k)
        return True                    # the first face met decides

    lo = Vector([min(v[i] for v in verts) for i in range(3)])
    hi = Vector([max(v[i] for v in verts) for i in range(3)])
    visibility.outside_rays(tree, lo, hi, visit, step)
    for ob, faces in back.items():
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        lay = bm.faces.layers.int.get("src_tag") or bm.faces.layers.int.new("src_tag")   # before any face lookup
        bm.faces.ensure_lookup_table()
        new = bmesh.ops.duplicate(bm, geom=[bm.faces[k] for k in faces])["geom"]
        nf = [g for g in new if isinstance(g, bmesh.types.BMFace)]
        bmesh.ops.reverse_faces(bm, faces=nf)
        for f in nf:
            f[lay] = SRC_TAGS["back_copy"]     # the audit measures it with the face it copies
        bm.normal_update()
        for v in {v for f in nf for v in f.verts}:     # off the original: a ray tracer can't tell coincident faces apart
            v.co += v.normal * 0.01
        bm.to_mesh(ob.data)
        bm.free()
    return {o.name: len(f) for o, f in back.items()}


print("  backs seen from outside, given a flipped copy:", fronts_for_backs_seen_from_outside())

# behind the rear seat back's top, up to the parcel shelf: the back stops short of a tall car's shelf and the slot
# between them shows the bare boot. Added last: as a wall or an occluder it would change how the liner closes seams
# and what the visibility passes cut (lesson 36). So nothing trims it: a band narrower than the rear bench, well above
# the wheel houses, or it shows through the body.
if cab.rear and scene.objects.get("Carpet"):
    _z0 = cab.floor_z + 1.8
    interior_kit.join([scene.objects["Carpet"], interior_kit.cube(
        "Bulkhead", (0, cab.rear_seat_y - 1.15, (_z0 + cab.belt_z + 0.05) / 2),
        (2 * cab.half_door - 0.6, 0.1, cab.belt_z + 0.05 - _z0))], "Carpet")


def fronts_for_backs_seen_from_inside(n_dirs=40000):
    """The inside twin of the pass above. An occupant whose view leaves the car through a body face met from behind
    sees daylight: Roblox draws neither side's back (Starter: a hairline between the cut liner's top and the rear
    window's base, where only the outward-facing shell lies). Each such face gets a flipped copy in the cabin's colour.
    Only views that leak count (stopped by glass or a drawn face, the view is fine), and only the first back met. Twice
    the audit's directions, so the copies are not fitted to the rays it counts. Added last, like the bulkhead."""
    objs = [o for o in scene.objects if o.type == "MESH" and not o.name.startswith(("Marker_", "Preview_"))]
    verts, polys, owner = [], [], []
    for o in objs:
        base = len(verts)
        verts.extend(o.matrix_world @ v.co for v in o.data.vertices)
        nm = o.matrix_world.to_3x3().inverted_safe().transposed()
        body = o.name.startswith(EXTERIOR_PREFIX) and not o.name.startswith(("Glass", "Wheel_"))
        for p in o.data.polygons:
            polys.append([base + i for i in p.vertices])
            owner.append((o, p.index, (nm @ p.normal).normalized(), o.name.startswith("Glass"), body))
    tree = BVHTree.FromPolygons(verts, polys, epsilon=0.0)
    far = (Vector([max(v[i] for v in verts) for i in range(3)]) - Vector([min(v[i] for v in verts) for i in range(3)])).length * 2
    back = {}
    for _, e in interior_audit.eyes_of(scene):
        for d in interior_audit._fib_dirs(n_dirs):
            org, first = e.copy(), None
            for _ in range(24):
                hit = tree.ray_cast(org, d, far)
                if hit[0] is None:                      # out: a leak through the first back met
                    if first is not None:
                        back.setdefault(first[0], set()).add(first[1])
                    break
                o, k, n, glass, body = owner[hit[2]]
                if glass or n.dot(d) < 0:
                    break                               # seeing out through glass, or a drawn face: fine
                if first is None and body:
                    first = (o, k)
                org = hit[0] + d * 1e-3
    pieces = []
    for ob, faces in back.items():
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        bm.faces.ensure_lookup_table()
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.index not in faces], context="FACES")
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
        bm.transform(ob.matrix_world)
        bm.normal_update()
        for v in bm.verts:                              # off the original, toward the cabin
            v.co += v.normal * 0.01
        piece = to_obj("BackCopy_" + ob.name, bm, free=True)
        tag_source(piece, "back_copy")                  # the audit measures it with the face it copies
        pieces.append(piece)
    if pieces:      # a copy seen from outside (under the floor, through the sill: Mareva) would be a new fault there
        ext = [o for o in scene.objects if o.type == "MESH" and o.name.startswith(EXTERIOR_PREFIX)]
        print("  back copies seen from outside:", visibility.cull_visible(ext, pieces, n_dirs=600, aperture=0.0, log=lambda s: None))
    if pieces and scene.objects.get("Interior"):
        interior_kit.join([scene.objects["Interior"]] + pieces, "Interior")
    return {o.name: len(f) for o, f in back.items()}


print("  backs seen from inside, given a flipped copy:", fronts_for_backs_seen_from_inside())

# ----------------------------------------------------------------------------- 8. report, save, export
for o in [o for o in scene.objects if o.type == "MESH" and not o.name.startswith(("Marker_", "Preview_"))]:
    split_for_meshpart(o)
objs = [o for o in scene.objects if o.type == "MESH"]
total = 0
for o in sorted(objs, key=lambda o: o.name):
    n = tri_count(o)
    total += n
    flag = "  <-- over 20k MeshPart limit" if n > 20000 else ""
    if n > 1500 or flag:
        print(f"  {o.name:24}{n:>7}{flag}")
print(f"  {'TOTAL':24}{total:>7}")
lo3 = Vector([min(v.co[i] for o in objs for v in o.data.vertices) for i in range(3)])
hi3 = Vector([max(v.co[i] for o in objs for v in o.data.vertices) for i in range(3)])
print("size studs", [round(h - l, 2) for l, h in zip(lo3, hi3)])
# what the occupants see, measured: holes through the body and loose shards (WARNING when over the limits)
interior_audit.audit(scene)
_want = length_m * spm
if _want and abs((hi3.y - lo3.y) - _want) > 0.35:     # something hangs off the car (or the body was cut short)
    print(f"  WARNING length {hi3.y - lo3.y:.2f} studs, expected {_want:.2f}: a part sticks out or is missing")
bpy.ops.object.select_all(action="DESELECT")
for o in objs:
    o.select_set(True)
bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, STEM + ".fbx"), use_selection=True, object_types={"MESH"},
                         axis_forward="-Z", axis_up="Y", apply_unit_scale=True, apply_scale_options="FBX_SCALE_NONE",
                         mesh_smooth_type="OFF", add_leaf_bones=False, bake_anim=False)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, STEM + ".blend"))

prev_dir = os.path.join(ROOT, "blender", "exports", "preview")


def screen_image(name, path, center, w, h, extra=Matrix.Identity(4)):
    if not os.path.exists(path):
        return
    bpy.ops.mesh.primitive_plane_add(size=1)
    pl = bpy.context.active_object
    pl.name = name
    pl.scale = (w, h, 1)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    pl.matrix_world = Matrix.Translation(center) @ extra @ Matrix.Rotation(math.radians(90), 4, "X")
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.remove(nt.nodes["Principled BSDF"])
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = bpy.data.images.load(path)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = 1.4
    nt.links.new(tex.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], nt.nodes["Material Output"].inputs["Surface"])
    pl.data.materials.append(m)


for key, img in (("display", "screen_gps_wide.png"), ("cluster", "screen_cluster.png"), ("passenger", "screen_passenger.png")):
    if key in info:
        sc_c, sc_w, sc_h = info[key]
        screen_image("Preview_" + key, os.path.join(prev_dir, img), sc_c, sc_w, sc_h)
pc, pyaw = info["phone"]
screen_image("Preview_phone", os.path.join(prev_dir, "screen_phone_gps.png" if kit_style == "vintage" else "screen_phone.png"),
             pc + pyaw @ Vector((0, -0.05, 0)), 0.27, 0.5, pyaw)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, STEM + "_preview.blend"))
print("CONVERT_DONE", STEM)
