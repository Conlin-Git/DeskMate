"""Bake the user's animated FBX for the native desktop viewer. Run with Blender bpy."""
import json
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix

source, output = map(Path, sys.argv[-2:])
output.mkdir(parents=True, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = 30
bpy.ops.import_scene.fbx(filepath=str(source), anim_offset=0)
rig = next(o for o in scene.objects if o.type == 'ARMATURE')
rig.animation_data.action = None
rig.animation_data.use_nla = False
bones = list(rig.data.bones)
by_name = {b.name: i for i, b in enumerate(bones)}
axes = Matrix(((1,0,0,0), (0,0,1,0), (0,-1,0,0), (0,0,0,1)))
world = axes @ rig.matrix_world
def trs(mat):
    t, r, s = mat.decompose()
    return [*t, r.x, r.y, r.z, r.w, *s]
def local_pose(mat, parent):
    return parent.inverted_safe() @ mat if parent is not None else world @ mat
meta = {'bones': [], 'clips': [], 'meshes': []}
for b in bones:
    bind = world @ b.matrix_local
    meta['bones'].append(dict(name=b.name, parent=by_name[b.parent.name] if b.parent else -1,
        rest=trs(local_pose(b.matrix_local, b.parent.matrix_local if b.parent else None)),
        inverse=np.asarray(bind.inverted()).T.flatten().tolist()))

meshes = [o for o in scene.objects if o.type == 'MESH']
for o in meshes:
    o.hide_viewport = True
pose = [rig.pose.bones[b.name] for b in bones]
motion = bytearray()
for a in sorted(bpy.data.actions, key=lambda a: a.name):
    if not a.slots or len(a.fcurves) < 100:
        continue
    name = a.name.split('|')[-1]
    rig.animation_data.action = a
    rig.animation_data.action_slot = a.slots[0]
    first, last = map(round, a.frame_range)
    meta['clips'].append(dict(name=name, offset=len(motion)//4, frames=last-first+1))
    for frame in range(first, last+1):
        scene.frame_set(frame)
        rows = [trs(local_pose(p.matrix, p.parent.matrix if p.parent else None)) for p in pose]
        motion.extend(np.asarray(rows,dtype='<f4').tobytes())
(output/'motion.bin').write_bytes(motion)
rig.animation_data.action = None
rig.data.pose_position = 'REST'
scene.frame_set(0)
for o in meshes:
    o.hide_viewport = False
    for mod in list(o.modifiers):
        if mod.type == 'ARMATURE':
            o.modifiers.remove(mod)
    bpy.context.view_layer.objects.active = o
    chair = o.vertex_groups.get("Seat_Prop") is not None and o.name.startswith("Chair")
    body = len(o.data.vertices) > 1000 and not chair
    if body:
        dec = o.modifiers.new('Desktop display resolution','DECIMATE')
        dec.ratio = min(1, 95000 / len(o.data.polygons))
        dec.use_collapse_triangulate = True
        bpy.ops.object.modifier_apply(modifier=dec.name)
    mesh = o.data
    mesh.calc_loop_triangles()
    mw = axes @ o.matrix_world
    normal_mat = mw.to_3x3().inverted().transposed()
    uvs = mesh.uv_layers.active
    positions, weights, indices = [], [], []
    vertices, triangles = {}, []
    skin = {}
    for tri in mesh.loop_triangles:
        for vi, li in zip(tri.vertices, tri.loops):
            uv = tuple(uvs.data[li].uv) if uvs else (0,0)
            key = (vi, uv)
            if key not in vertices:
                vertices[key] = len(vertices)
                v = mesh.vertices[vi]
                normal = (normal_mat @ v.normal).normalized()
                positions.append([*(mw @ v.co), *normal, *uv])
                if vi not in skin:
                    links = [(g.weight, by_name[o.vertex_groups[g.group].name]) for g in v.groups
                             if o.vertex_groups[g.group].name in by_name and g.weight > 0]
                    links = sorted(links,reverse=True)[:4]
                    assert links, (o.name, vi)
                    total = sum(w for w,_ in links)
                    skin[vi] = ([(w/total) for w,_ in links]+[0.]*(4-len(links)),
                                [i for _,i in links]+[0]*(4-len(links)))
                w, ids = skin[vi]
                weights.append(w); indices.append(ids)
            triangles.append(vertices[key])
    name = 'chair' if chair else ('character' if body else 'coin')
    for ext, arr, dt in [('vertex',positions,'<f4'),('weight',weights,'<f4'),
                         ('bone',indices,'<u2'),('tri',triangles,'<u4')]:
        np.asarray(arr,dtype=dt).tofile(output/(name+'.'+ext))
    meta['meshes'].append(dict(name=name, vertices=len(vertices), triangles=len(triangles)//3))
    print(name, len(vertices), len(triangles)//3,flush=True)
images=[im for im in bpy.data.images if im.packed_file and '20260108.jpeg' in im.name.lower()]
assert images and len(meta['clips']) == 10
(output/'uniform.jpg').write_bytes(bytes(images[0].packed_file.data))
(output/'pet.json').write_text(json.dumps(meta, separators=(',',':')))
