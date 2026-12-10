"""Fit the Xbot run and headShake from the three.js Mixamo example to the pet rig.
Usage: Blender Python retarget_motion.py Xbot.glb baked_resources output_resources
The source mesh and skin are never copied.
"""
import json
import struct
import sys
from pathlib import Path

import numpy as np
import bpy  # Initialize Blender’s bundled mathutils module.
from mathutils import Matrix, Quaternion, Vector

source, baked, output = map(Path, sys.argv[1:4])
output.mkdir(parents=True, exist_ok=True)
blob = source.read_bytes()
size = struct.unpack_from('<I', blob, 12)[0]
gltf = json.loads(blob[20:20+size])
binary = memoryview(blob)[28+size:]

def accessor(index):
    a = gltf['accessors'][index]
    view = gltf['bufferViews'][a['bufferView']]
    assert a['componentType'] == 5126 and 'byteStride' not in view
    cols = {'SCALAR': 1, 'VEC3': 3, 'VEC4': 4}[a['type']]
    return np.frombuffer(binary, '<f4', a['count']*cols,
                         view.get('byteOffset',0)+a.get('byteOffset',0)).reshape(-1,cols)

def quat(values):
    x,y,z,w = values
    return Quaternion((w,x,y,z)).normalized()

def store_quat(target,q):
    target[:] = [q.x,q.y,q.z,q.w]

nodes = gltf['nodes']
source_index = {v['name']:i for i,v in enumerate(nodes)}
parents = {i:p for p,node in enumerate(nodes) for i in node.get('children',[])}
def source_pose(tracks=None,time=0):
    world = {}
    def visit(i):
        if i in world: return world[i]
        v = nodes[i]
        def channel(prop,default):
            if not tracks or (i,prop) not in tracks: return v.get(prop,default)
            times,values = tracks[i,prop]
            n = max(0,min(len(times)-2,int(np.searchsorted(times,time,side='right'))-1))
            m = min(n+1,len(times)-1)
            t = np.clip((time-times[n])/max(1e-9,times[m]-times[n]),0,1)
            if prop=='rotation':
                q=quat(values[n]).slerp(quat(values[m]),t)
                return [q.x,q.y,q.z,q.w]
            return values[n]+(values[m]-values[n])*t
        mat=Matrix.LocRotScale(Vector(channel('translation',(0,0,0))),quat(channel('rotation',(0,0,0,1))),Vector(channel('scale',(1,1,1))))
        world[i]=visit(parents[i])@mat if i in parents else mat
        return world[i]
    return [visit(i) for i in range(len(nodes))]

def channels(name):
    clip=next(c for c in gltf['animations'] if c['name']==name)
    tracks={}
    for c in clip['channels']:
        sampler=clip['samplers'][c['sampler']]
        tracks[c['target']['node'],c['target']['path']]=(accessor(sampler['input']).ravel(),accessor(sampler['output']))
    return tracks,max(t[-1] for t,_ in tracks.values())

meta=json.loads((baked/'pet.json').read_text())
bones=meta['bones']; names=[b['name'] for b in bones]; count=len(bones)
data=np.fromfile(baked/'motion.bin','<f4')
bind=[Matrix(np.asarray(b['inverse']).reshape(4,4).T.tolist()).inverted() for b in bones]
src_bind=source_pose()
body=['Hips','Spine','Spine1','Spine2','Neck','Head']
for side in ['Left','Right']:
    body += [side+n for n in ('Shoulder','Arm','ForeArm','Hand','UpLeg','Leg','Foot','ToeBase')]
children={'Hips':'Spine','Spine':'Spine1','Spine1':'Spine2','Spine2':'Neck','Neck':'Head','Head':'HeadTop_End'}
for s in ['Left','Right']:
    for a,b in [('Shoulder','Arm'),('Arm','ForeArm'),('ForeArm','Hand'),('Hand','HandMiddle1'),('UpLeg','Leg'),('Leg','Foot'),('Foot','ToeBase')]:
        children[s+a]=s+b
def name(n):return 'mixamorig:'+n
corrections={}
for n in body:
    k=names.index(name(n));j=source_index[name(n)];align=Quaternion()
    if n in children:
        child=name(children[n])
        target=bind[names.index(child)].translation-bind[k].translation
        reference=src_bind[source_index[child]].translation-src_bind[j].translation
        align=target.rotation_difference(reference)
    corrections[k]=(j,src_bind[j].to_quaternion().inverted()@align@bind[k].to_quaternion())
hip=names.index(name('Hips')); sh=source_index[name('Hips')]
ratio=bind[hip].translation.y/src_bind[sh].translation.y
def retarget_run(old):
    tracks,duration=channels('run');frames=round(duration*30)+1
    new=old[np.rint(np.linspace(0,len(old)-1,frames)).astype(int)].copy()
    ends=[source_pose(tracks,t)[sh].translation for t in (0,duration)]
    for f,pose in enumerate(new):
        t=f/(frames-1);src=source_pose(tracks,t*duration)
        worlds={}
        for k,b in enumerate(bones):
            parent=b['parent']
            if k in corrections:
                j,offset=corrections[k];rot=src[j].to_quaternion()@offset
                local=worlds[parent].inverted()@rot if parent>=0 else rot
                store_quat(pose[k,3:7],local)
            else:
                local=quat(pose[k,3:7]);rot=worlds[parent]@local if parent>=0 else local
            worlds[k]=rot
        root=src[sh].translation
        travel=root-ends[0].lerp(ends[1],t)
        pose[hip,:3]=[bind[hip].translation.x+travel.x*ratio,root.y*ratio,bind[hip].translation.z+travel.z*ratio]
    for side in ('Left','Right'):
        wrist=names.index(name(side+'Hand'))
        neutral=quat(bones[wrist]['rest'][3:7])
        for pose in new:
            store_quat(pose[wrist,3:7],neutral.slerp(quat(pose[wrist,3:7]),0.28))
        shape_hand(new,side,'fist')
    new[-1]=new[0]
    return new

def add_head_shake(poses):
    tracks,duration=channels('headShake')
    for n in ('Neck','Head'):
        j=source_index[name(n)];k=names.index(name(n))
        def local(t):
            pose=source_pose(tracks,t)
            return pose[parents[j]].to_quaternion().inverted()@pose[j].to_quaternion()
        ref=local(0)
        basis=src_bind[j].to_quaternion().inverted()@bind[k].to_quaternion()
        for f,p in enumerate(poses):
            t=f/(len(poses)-1)
            delta=basis.inverted()@ref.inverted()@local(t*duration)@basis
            amount=0.32*np.sin(t*np.pi)**2
            store_quat(p[k,3:7],quat(p[k,3:7])@Quaternion().slerp(delta,amount))

def shape_hand(poses,side,kind):
    def index(joint):return names.index(name(side+'Hand'+joint))
    origin=bind[index('')].translation
    long=(bind[index('Middle1')].translation-origin).normalized()
    across=(bind[index('Index1')].translation-bind[index('Pinky1')].translation).normalized()
    normal=long.cross(across).normalized()
    if normal.y>0:normal.negate()
    for finger,total,spread in zip(('Thumb','Index','Middle','Ring','Pinky'),
                                    (37,72,78,82,80),(0,5,1,-4,-9)):
        for joint in (1,2,3):
            k=index(finger+str(joint));child=index(finger+str(joint+1))
            base=quat(bones[k]['rest'][3:7]);inv=bind[k].to_quaternion().inverted()
            d=bind[child].translation-bind[k].translation
            toward=normal if finger!='Thumb' else (-across+normal*.6).normalized()
            axis=inv@d.cross(toward).normalized()
            for f,pose in enumerate(poses):
                if kind=='kick':
                    t=min(1,f/17,(len(poses)-1-f)/18);amount=0.12+0.88*t*t*(3-2*t)
                else:amount=1
                bend=(total*(.73,1,.65)[joint-1]*amount if kind!='open' else (3 if finger=='Thumb' else 0))
                fan=Quaternion(inv@normal,np.deg2rad(spread*(1 if side=='Left' else -1))) if kind=='open' and joint==1 else Quaternion()
                store_quat(pose[k,3:7],base@fan@Quaternion(axis,np.deg2rad(bend)))

def brush_hair(poses):
    arm,fore,hand=[names.index(name('Right'+s)) for s in ('Arm','ForeArm','Hand')]
    rest_hand=quat(bones[hand]['rest'][3:7])
    radial=(Vector(bones[names.index(name('RightHandIndex1'))]['rest'][:3])-
            Vector(bones[names.index(name('RightHandPinky1'))]['rest'][:3])).normalized()
    # Directions in model space. The elbow leads below and in front of the ear,
    # so the fingertips sweep along the outside of the temple.
    keys=[(0,(-.19,-1,-.04),(-.05,-1,.13)),(12,(-.31,-.87,.37),(-.06,-.45,.89)),
          (24,(-.30,-.46,.84),(.17,.90,-.18)),(34,(-.25,-.10,.96),(.27,.82,-.55)),
          (44,(-.38,-.10,.92),(.37,.73,-.64)),(51,(-.49,-.12,.86),(.42,.69,-.68)),
          (58,(-.53,-.28,.79),(.42,.69,-.64)),(72,(-.39,-.78,.48),(.08,-.20,.97)),
          (86,(-.19,-1,-.04),(-.05,-1,.13))]
    for frame,pose in enumerate(poses):
        a,b=next((a,b) for a,b in zip(keys,keys[1:]) if a[0]<=frame<=b[0])
        t=(frame-a[0])/(b[0]-a[0]);t=t*t*(3-2*t)
        weight=min(1,frame/26,(len(poses)-1-frame)/29);weight=weight*weight*(3-2*weight)
        def world_rotation(k):
            local=quat(pose[k,3:7]);parent=bones[k]['parent']
            return world_rotation(parent)@local if parent>=0 else local
        for j,(joint,child) in enumerate(((arm,fore),(fore,hand)),1):
            aim=Vector(a[j]).normalized().slerp(Vector(b[j]).normalized(),t)
            axis=Vector(bones[child]['rest'][:3]).normalized()
            rest=quat(bones[joint]['rest'][3:7]);parent=world_rotation(bones[joint]['parent'])
            local_aim=(parent@rest).inverted()@aim
            roll=Quaternion(axis,np.deg2rad(-20*weight)) if joint==fore else Quaternion()
            store_quat(pose[joint,3:7],rest@axis.rotation_difference(local_aim)@roll)
        store_quat(pose[hand,3:7],rest_hand@Quaternion(radial,np.deg2rad(-7*weight)))
        for finger in ('Thumb','Index','Middle','Ring','Pinky'):
            for joint in (1,2,3):
                k=names.index(name('RightHand'+finger+str(joint)))
                r=quat(bones[k]['rest'][3:7])
                store_quat(pose[k,3:7],r.slerp(quat(pose[k,3:7]),0.35))

chunks=[];offset=0
for clip in meta['clips']:
    old=clip['offset'];poses=data[old:old+clip['frames']*count*10].reshape(-1,count,10).copy()
    if clip['name']=='Run':poses=retarget_run(poses)
    if clip['name']=='Annoyed':add_head_shake(poses)
    if clip['name']=='HairBrush':brush_hair(poses)
    if clip['name'] in ('VendingKick','Jump'):
        for side in ('Right','Left'):
            shape_hand(poses,side,'kick' if clip['name']=='VendingKick' else 'open')
    clip.update(offset=offset,frames=len(poses));offset+=poses.size;chunks.append(poses)
np.concatenate(chunks).astype('<f4').tofile(output/'motion.bin')
(output/'pet.json').write_text(json.dumps(meta,separators=(',',':')))
