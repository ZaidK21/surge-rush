"""
Ray-traced "can you see this from outside the car?" test, as Roblox draws it.

Rules (same as the game): a face is drawn only from its front side, so a ray from the viewer passes through any
face whose back it meets. Glass counts as a closed wall (the cabin behind glass is meant to be seen; this test is
about parts poking out of the body or showing through gaps in it). Viewers are never below the road.

    vis = Visibility(exterior_objs, interior_objs)
    faces = vis.visible(obj)   # {face_index: number_of_view_directions_that_see_it}
"""
import math

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree


def sphere_dirs(n, min_z=-0.02):
    """Roughly even directions on the sphere (Fibonacci), viewers at or above road height."""
    out = []
    ga = math.pi * (3 - math.sqrt(5))
    for i in range(n):
        z = 1 - 2 * (i + 0.5) / n
        r = math.sqrt(max(0.0, 1 - z * z))
        d = Vector((math.cos(ga * i) * r, math.sin(ga * i) * r, z))
        if d.z >= min_z:
            out.append(d)
    return out


# The views that matter most, always tested on top of the even spread: the game's chase camera (behind, a little
# above, swinging to either side), the showroom 3/4 views, straight side / front / rear, and from above. An opening
# visible only from a narrow cone of directions can fall between the even ones.
CANON_DIRS = [Vector(d).normalized() for d in (
    (0, -1, 0.25), (0.45, -1, 0.3), (-0.45, -1, 0.3), (0, -1, 0.55), (1, -1.2, 0.45), (-1, -1.2, 0.45),
    (1, 1.2, 0.45), (-1, 1.2, 0.45), (1, 0, 0.15), (-1, 0, 0.15), (1, 0, 0.4), (-1, 0, 0.4), (1, 0.3, 0.9),
    (-1, 0.3, 0.9), (0, 1, 0.25), (0, -1, 0.1), (0.05, 0.05, 1), (1, 0.6, 0.05), (-1, 0.6, 0.05),
    (1, -0.6, 0.05), (-1, -0.6, 0.05))]


def outside_rays(tree, lo, hi, visit, step=0.05, dirs=None):
    """Parallel rays from every view direction over the box lo..hi, from outside toward it. visit(bvh index, d,
    hit point) is called for each face a ray meets, nearest first, until it returns True (the ray stops) or the ray
    leaves. d points from the face toward the viewer. The cost follows the box's size, not the face count."""
    box = [Vector((x, y, z)) for x in (lo.x, hi.x) for y in (lo.y, hi.y) for z in (lo.z, hi.z)]
    mid = (lo + hi) / 2
    reach = (hi - lo).length + 1.0
    for d in dirs or sphere_dirs(96) + CANON_DIRS:
        u = d.orthogonal().normalized()
        v = d.cross(u)
        us, vs = [(p - mid).dot(u) for p in box], [(p - mid).dot(v) for p in box]
        for i in range(int((max(us) - min(us)) / step) + 1):
            for j in range(int((max(vs) - min(vs)) / step) + 1):
                o = mid + u * (min(us) + i * step) + v * (min(vs) + j * step) + d * reach
                for _ in range(24):
                    hit = tree.ray_cast(o, -d, 2 * reach)
                    if hit[0] is None or visit(hit[2], d, hit[0]):
                        break
                    o = hit[0] - d * 1e-3


class Visibility:
    """aperture: a face only counts as visible when it can be seen through an opening at least this wide (studs).
    Panel seams narrower than that are closed by the dark backing shell, so what shows through them is not a fault."""

    def __init__(self, exterior, interior, glass_prefix="Glass", n_dirs=96, aperture=0.12, near=0.015):
        self.aperture = aperture
        self.near = near     # a face this close in front still z-fights with ours at game distances: it does not hide it
        verts, polys, self.normals, self.opaque_both, self.owner = [], [], [], [], []
        self.objs = list(interior)
        self.n_ext = sum(len(o.data.polygons) for o in exterior)   # BVH indices below this are body faces
        for o in list(exterior) + list(interior):
            me = o.data
            mw = o.matrix_world
            nm = mw.to_3x3().inverted_safe().transposed()
            base = len(verts)
            verts.extend(mw @ v.co for v in me.vertices)
            glass = o.name.startswith(glass_prefix)
            for p in me.polygons:
                polys.append([base + i for i in p.vertices])
                self.normals.append((nm @ p.normal).normalized())
                self.opaque_both.append(glass)
                self.owner.append((o.name, p.index))
        self.tree = BVHTree.FromPolygons(verts, polys, epsilon=0.0)
        self.dirs = sphere_dirs(n_dirs) + CANON_DIRS

    def _escapes(self, origin, d, self_idx):
        """0 hidden, 1 seen through a narrow seam only, 2 seen through an opening at least `aperture` wide."""
        if not self._ray_escapes(origin, d, self_idx):
            return 0
        if self.aperture <= 0:
            return 2
        u = d.orthogonal().normalized()
        v = d.cross(u)
        a = self.aperture / 2
        return 2 if all(self._ray_escapes(origin + off, d, self_idx) for off in (u * a, -u * a, v * a, -v * a)) else 1

    def outside_body(self, c, n):
        """A ray from the face along its own normal leaves without meeting any body face: the face pokes out."""
        o = c + n * 1e-3
        for _ in range(24):
            hit = self.tree.ray_cast(o, n, 200.0)
            if hit[0] is None:
                return True
            if hit[2] < self.n_ext:
                return False
            o = hit[0] + n * 1e-3
        return False

    def _ray_escapes(self, origin, d, self_idx):
        o = origin + d * max(1e-3, self.near)
        for _ in range(24):
            hit = self.tree.ray_cast(o, d, 200.0)
            if hit[0] is None:
                return True
            i = hit[2]
            if i != self_idx and (self.opaque_both[i] or self.normals[i].dot(d) > 0):
                return False           # the viewer sees the front of this face (or glass): it hides ours
            o = hit[0] + d * 1e-3
        return False

    def visible(self, obj, min_dot=0.08):
        """{face index: (view directions that see its front side, of which through a wide opening)}"""
        mw = obj.matrix_world
        nm = mw.to_3x3().inverted_safe().transposed()
        # BVH polygon index of this object's faces (owner list is in build order)
        first = self.owner.index((obj.name, 0)) if obj.data.polygons else 0
        out = {}
        vs = obj.data.vertices
        obj.data.calc_loop_triangles()
        tris = {}
        for t in obj.data.loop_triangles:
            tris.setdefault(t.polygon_index, []).append([mw @ vs[i].co for i in t.vertices])
        for p in obj.data.polygons:
            c = mw @ p.center
            n = (nm @ p.normal).normalized()
            pts = [c] + [c.lerp(mw @ vs[i].co, 0.96) for i in p.vertices]   # corners: slivers along an edge
            for a, b, cc in tris.get(p.index, []):      # a point every ~0.15 studs: big faces can show at one end
                m = max(1, min(5, math.ceil(math.sqrt(((b - a).cross(cc - a)).length / 2 / 0.02))))
                for i in range(m):
                    for j in range(m - i):
                        pts.append(a + (b - a) * ((i + 1 / 3) / m) + (cc - a) * ((j + 1 / 3) / m))
            k_any = k_wide = 0
            poke = False
            for d in self.dirs:
                if n.dot(d) <= min_dot:
                    continue
                best = 0
                for q in pts:
                    e = self._escapes(q, d, first + p.index)
                    if e and not poke and self.outside_body(q, n):
                        poke = True
                    best = max(best, e)
                    if best == 2:
                        break
                k_any += best > 0
                k_wide += best > 1
            if k_any:
                out[p.index] = (k_any, k_wide, k_wide > 0 or poke, poke)
        return out


def inside_hull(tree, p, need=5):
    """True when rays from p in the 6 axis directions mostly hit the body (p is inside it, not poking out)."""
    hits = 0
    for d in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)):
        if tree.ray_cast(p, Vector(d), 200.0)[0] is not None:
            hits += 1
    return hits >= need


def exterior_tree(objs):
    bm = bmesh.new()
    for o in objs:
        tmp = o.data.copy()
        tmp.transform(o.matrix_world)
        bm.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)
    t = BVHTree.FromBMesh(bm)
    bm.free()
    return t


def drop_debris(bm, max_faces=4, max_area=0.06):
    """Delete loose crumbs (islands of a few faces smaller than max_area) from bm: what is left of a part after faces
    round it were cut away. They read as shards hanging in the cabin. Returns the count. Faces belong together when
    they share an edge by position (welded or not); touching at one corner does not hold a crumb on."""
    key = {v: (round(v.co.x, 3), round(v.co.y, 3), round(v.co.z, 3)) for v in bm.verts}
    par = {}

    def find(k):
        while par.setdefault(k, k) != k:
            par[k] = par[par[k]]
            k = par[k]
        return k
    owner = {}
    for f in bm.faces:
        find(f)
        for e in f.edges:
            ek = tuple(sorted((key[e.verts[0]], key[e.verts[1]])))
            if ek in owner:
                par[find(f)] = find(owner[ek])
            else:
                owner[ek] = f
    isl = {}
    for f in bm.faces:
        isl.setdefault(find(f), []).append(f)
    crumbs = [f for fs in isl.values() if len(fs) <= max_faces and sum(f.calc_area() for f in fs) < max_area
              for f in fs]
    if crumbs:
        bmesh.ops.delete(bm, geom=crumbs, context="FACES")
    return len(crumbs)


def cull_visible(exterior, interior, passes=6, n_dirs=96, aperture=0.12, max_edge=0.6, where=None, log=print,
                 seal=None, back_seal=None, protect_tags=()):
    """Delete interior faces that can be seen from outside the closed car through an opening wider than aperture
    (they poke through the body, or sit in an opening such as a wheel arch). A face seen from outside faces away
    from the cabin, so the cabin view does not lose it. Repeats, since removing one face can reveal the one behind
    it. where(centre) -> bool limits which faces may be removed. Returns {object name: faces removed}.
    seal: names of parts (trim around the windows) whose faces seen from outside are not deleted but moved to a new
    dark object "WindowSeal" (it reads as the rubber seal round a window, from outside and from inside: no hole).
    back_seal: names of parts whose back, seen from outside through a gap, gets a dark outward copy (default: seal).
    protect_tags: src_tag values never deleted. The cabin liner lies inside the sealed cabin by construction: seen
    from outside only through a gap into the cabin, so deleting it would only open the hole it closes. In a seal
    part such faces become window seal (dark from outside); elsewhere they stay as they are."""
    seal = set(seal or ())
    back_seal = set(back_seal) if back_seal is not None else seal
    seal_bm = bmesh.new()
    for o in interior:          # small faces: removing one that shows must not open a big hole in the cabin
        bm = bmesh.new()
        bm.from_mesh(o.data)
        for _ in range(5):
            long_edges = [e for e in bm.edges if e.calc_length() > max_edge]
            if not long_edges:
                break
            bmesh.ops.subdivide_edges(bm, edges=long_edges, cuts=1)
            bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
        bm.to_mesh(o.data)
        bm.free()
    removed = {}
    seal_obj = None
    for k in range(passes):
        vis = Visibility(list(exterior) + ([seal_obj] if seal_obj else []), interior, n_dirs=n_dirs, aperture=aperture)
        n_pass = 0
        for o in interior:
            seen = vis.visible(o)
            if not seen:
                continue
            tags = [0] * len(o.data.polygons)
            if protect_tags and o.data.attributes.get("src_tag") is not None:
                o.data.attributes["src_tag"].data.foreach_get("value", tags)
            kill = [i for i, (_, _, bad, _) in seen.items()
                    if bad and (o.name in seal or tags[i] not in protect_tags)
                    and (where is None or where(o.matrix_world @ o.data.polygons[i].center))]
            # through the body itself: never kept, not even as seal (a protected face is sealed, never deleted)
            pokes = {i for i in kill if seen[i][3] and tags[i] not in protect_tags}
            if not kill:
                continue
            bm = bmesh.new()
            bm.from_mesh(o.data)
            bm.faces.ensure_lookup_table()
            if o.name in seal:
                part = bm.copy()
                part.faces.ensure_lookup_table()
                ks = set(kill) - pokes
                bmesh.ops.delete(part, geom=[f for f in part.faces if f.index not in ks], context="FACES")
                part.transform(o.matrix_world)
                tmp = bpy.data.meshes.new("tmp")
                part.to_mesh(tmp)
                part.free()
                seal_bm.from_mesh(tmp)
                bpy.data.meshes.remove(tmp)
                if seal_obj is None:
                    seal_obj = bpy.data.objects.new("WindowSeal", bpy.data.meshes.new("WindowSeal"))
                    bpy.context.scene.collection.objects.link(seal_obj)
                seal_bm.to_mesh(seal_obj.data)
            bmesh.ops.delete(bm, geom=[bm.faces[i] for i in kill], context="FACES_ONLY")
            bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
            n_crumbs = drop_debris(bm) if o.name in seal else 0
            if n_crumbs:
                removed[o.name + " crumbs"] = removed.get(o.name + " crumbs", 0) + n_crumbs
            bm.to_mesh(o.data)
            bm.free()
            removed[o.name] = removed.get(o.name, 0) + len(kill)
            n_pass += len(kill)
        log(f"  visibility pass {k + 1}: removed {n_pass} faces seen from outside")
        if not n_pass:
            break
    for o in interior:          # merge the extra flat triangles back (same look, same triangle budget as before)
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.dissolve_limit(bm, angle_limit=math.radians(1.0), verts=bm.verts, edges=bm.edges,
                                 delimit={"MATERIAL", "SHARP"})
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4], quad_method="BEAUTY",
                              ngon_method="BEAUTY")
        if o.name in seal:      # the merge can leave a crumb on its own too
            n_crumbs = drop_debris(bm)
            if n_crumbs:
                removed[o.name + " crumbs"] = removed.get(o.name + " crumbs", 0) + n_crumbs
        bm.to_mesh(o.data)
        bm.free()
    # The back of a seal part (the top of the headliner) shows from outside through the gap between a window's edge
    # and the roof: faces are one-sided, so the eye goes straight through it into the cabin. A dark outward copy of
    # those faces closes the gap; from inside it is a back face, so the cabin view is unchanged.
    n_back = 0
    for o in [o for o in interior if o.name in back_seal and o.data.polygons]:
        flip = o.copy()
        flip.data = o.data.copy()
        bpy.context.scene.collection.objects.link(flip)
        bm = bmesh.new()
        bm.from_mesh(flip.data)
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
        bm.to_mesh(flip.data)
        bm.free()
        others = [x for x in interior if x is not o]
        vis = Visibility(list(exterior) + ([seal_obj] if seal_obj else []), others + [flip], n_dirs=n_dirs,
                         aperture=aperture)
        seen = vis.visible(flip)
        ks = {i for i, (_, _, bad, poke) in seen.items() if bad and not poke}
        if ks:
            bm = bmesh.new()
            bm.from_mesh(flip.data)
            bm.faces.ensure_lookup_table()
            bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.index not in ks], context="FACES")
            bm.transform(flip.matrix_world)
            tmp = bpy.data.meshes.new("tmp")
            bm.to_mesh(tmp)
            bm.free()
            seal_bm.from_mesh(tmp)
            bpy.data.meshes.remove(tmp)
            if seal_obj is None:
                seal_obj = bpy.data.objects.new("WindowSeal", bpy.data.meshes.new("WindowSeal"))
                bpy.context.scene.collection.objects.link(seal_obj)
            seal_bm.to_mesh(seal_obj.data)
            n_back += len(ks)
        me = flip.data
        bpy.data.objects.remove(flip, do_unlink=True)
        bpy.data.meshes.remove(me)
    if n_back:
        log(f"  {n_back} seal faces whose back shows through a gap: dark outward copy added")
    seal_bm.free()
    if seal_obj is not None:
        removed["WindowSeal (kept, dark)"] = len(seal_obj.data.polygons)
    return removed


def hidden_skin(objs, occluders, region, n_dirs=64, log=print):
    """Delete faces of objs (inside region(centre)) that no outside viewer can reach from either side: they are
    leftovers of the source model's own interior (door cards, pillar covers), not body skin. Every face of
    objs + occluders blocks the view here, whichever way it faces. Returns {object name: faces removed}."""
    allo = list(objs) + [o for o in occluders if o not in objs]
    vis = Visibility([], allo, n_dirs=n_dirs, aperture=0.0)
    vis.opaque_both = [True] * len(vis.opaque_both)
    removed = {}
    for o in objs:
        first = vis.owner.index((o.name, 0)) if o.data.polygons else 0
        mw = o.matrix_world
        vs = o.data.vertices
        kill = []
        for p in o.data.polygons:
            c = mw @ p.center
            if not region(c):
                continue
            pts = [c] + [c.lerp(mw @ vs[i].co, 0.9) for i in p.vertices]
            seen = False
            for d in vis.dirs:
                for q in pts:
                    if vis._ray_escapes(q, d, first + p.index):
                        seen = True
                        break
                if seen:
                    break
            if not seen:
                kill.append(p.index)
        if kill:
            bm = bmesh.new()
            bm.from_mesh(o.data)
            bm.faces.ensure_lookup_table()
            bmesh.ops.delete(bm, geom=[bm.faces[i] for i in kill], context="FACES_ONLY")
            bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
            bm.to_mesh(o.data)
            bm.free()
            removed[o.name] = len(kill)
    log(f"  hidden source interior removed: {removed}")
    return removed
