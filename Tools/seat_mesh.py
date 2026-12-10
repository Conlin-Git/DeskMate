"""Build the wooden chair used by the seated clip in both the FBX and the app."""
import bpy
import numpy as np
from mathutils import Vector

def write_chair(output,meta,clips):
    identity=[0,0,0,0,0,0,1,1,1,1]
    chair_index=len(meta['bones'])
    meta['bones'].append(dict(name='Seat_Prop',parent=-1,rest=identity,inverse=np.eye(4).flatten().tolist()))
    positions=[];triangles=[]
    def rail(center,size):
        # Author in pet coordinates (Y up, Z forward).
        bpy.ops.mesh.primitive_cube_add(size=1)
        o=bpy.context.object;o.dimensions=size
        bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
        bevel=o.modifiers.new('Soft edges','BEVEL');bevel.width=min(.009,min(size)*.22);bevel.segments=3
        bpy.ops.object.modifier_apply(modifier=bevel.name)
        mesh=o.data;mesh.calc_loop_triangles()
        for tri in mesh.loop_triangles:
            for v in tri.vertices:
                co=mesh.vertices[v].co+Vector(center)
                positions.append([*co,*tri.normal,0,0]);triangles.append(len(positions)-1)
        bpy.data.objects.remove(o,do_unlink=True)
    rail((0,.28,.033),(.30,.027,.27))
    for x in (-.124,.124):
        rail((x,.136,.137),(.021,.272,.022))
        rail((x,.262,-.082),(.022,.524,.023))
    rail((0,.503,-.082),(.266,.067,.024))
    count=len(positions)
    for ext,arr,dt in [('vertex',positions,'<f4'),('tri',triangles,'<u4'),
                       ('bone',[[chair_index,0,0,0]]*count,'<u2'),('weight',[[1,0,0,0]]*count,'<f4')]:
        np.asarray(arr,dtype=dt).tofile(output/('chair.'+ext))
    meta['meshes'].append(dict(name='chair',vertices=count,triangles=count//3))
    offset=0
    for i,(desc,clip) in enumerate(zip(meta['clips'],clips)):
        chan=np.tile(identity,(len(clip),1,1)).astype('<f4')
        if desc['name']!='SideSit':chan[:,:,7:10]=.00001
        clips[i]=np.concatenate([clip,chan],axis=1)
        desc['offset']=offset;offset+=clips[i].size
