"""Apply five selected Y-Bot FBX clips to the existing pet animation bank.
Run with Blender Python: apply_selection.py clip_directory current_resources output_directory.
"""
import json
import sys
from pathlib import Path
from shutil import copyfile

import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

assets, current, output = map(Path,sys.argv[1:4])
output.mkdir(parents=True, exist_ok=True)
selected = {'SideSit':'Sitting_7','Jump':'Joyful_Jump','Clap':'Clapping',
            'Annoyed':'Annoyed_Head_Shake','VendingKick':'Kicking_8'}
meta=json.loads((current/'pet.json').read_text())
bones=meta['bones']
indices={b['name']:i for i,b in enumerate(bones)}
def idx(name): return indices['mixamorig:'+name]
data=np.fromfile(current/'motion.bin','<f4')
def original(c):
    return data[c['offset']:c['offset']+len(bones)*10*c['frames']].reshape(-1,len(bones),10)
old={c['name']:original(c) for c in meta['clips']}
rest=np.array([b['rest'] for b in bones],dtype='<f4')
bind=[Matrix(np.array(b['inverse']).reshape(4,4).T.tolist()).inverted() for b in bones]
axes=Matrix(((1,0,0,0),(0,0,1,0),(0,-1,0,0),(0,0,0,1)))
def q(row):
    x,y,z,w=row
    return Quaternion((w,x,y,z)).normalized()
def put(row,r): row[:]=[r.x,r.y,r.z,r.w]
guide={'Hips':'Spine','Spine':'Spine1','Spine1':'Spine2','Spine2':'Neck','Neck':'Head','Head':'HeadTop_End'}
for side in ['Left','Right']:
    for seq in (['Shoulder','Arm','ForeArm','Hand','HandMiddle1'],['UpLeg','Leg','Foot','ToeBase','Toe_End']):
        for a,b in zip(seq,seq[1:]):guide[side+a]=side+b
    for finger in ('Thumb','Index','Middle','Ring','Pinky'):
        for k in (1,2,3):guide[side+'Hand'+finger+str(k)]=side+'Hand'+finger+str(k+1)

def bring_palms_together(pose,frames):
    # Keep the captured elbow plane and palm rotation while fitting the contact
    # to this character's upper/lower arm lengths.
    delta=frames[idx('LeftHandMiddle1')].translation-frames[idx('RightHandMiddle1')].translation
    gap=delta.length
    closure=min(1,max(0,(.085-gap)/.035))
    shift=delta.normalized()*max(0,gap-.014)*.5*closure*closure*(3-2*closure)
    for side,sign in (('Left',-1),('Right',1)):
        a,b,h=[idx(side+s) for s in ('Arm','ForeArm','Hand')]
        shoulder,elbow,wrist=[frames[k].translation for k in (a,b,h)]
        direction=wrist+sign*shift-shoulder
        la=(elbow-shoulder).length;lb=(wrist-elbow).length
        distance=min(la+lb-1e-6,max(abs(la-lb)+1e-6,direction.length))
        axis=direction.normalized();pole=elbow-shoulder
        pole=(pole-axis*axis.dot(pole)).normalized()
        along=(la*la-lb*lb+distance*distance)/(2*distance)
        new_elbow=shoulder+along*axis+pole*max(0,la*la-along*along)**.5
        new_wrist=shoulder+axis*distance
        upper=(elbow-shoulder).rotation_difference(new_elbow-shoulder)@frames[a].to_quaternion()
        lower=(wrist-elbow).rotation_difference(new_wrist-new_elbow)@frames[b].to_quaternion()
        put(pose[a,3:7],frames[bones[a]['parent']].to_quaternion().inverted()@upper)
        put(pose[b,3:7],upper.inverted()@lower)
        put(pose[h,3:7],lower.inverted()@frames[h].to_quaternion())

def seated_skirt(pose,frames):
    # Lift the front pleats across the seated thighs and let the rear hang
    # over the seat edge. The auxiliary bones are independent of the knees.
    pelvis=frames[idx('Hips')].translation
    for k,b in enumerate(bones):
        front=b['name'].startswith('SkirtFollow_')
        if not front and not b['name'].startswith('SkirtBack_'):continue
        pivot=pelvis+Vector((0,.012,.015) if front else (0,-.002,-.008))
        rot=Quaternion((1,0,0),np.deg2rad(-73 if front else -10))@bind[k].to_quaternion()
        size=bind[k].to_scale();size.x*=1.07
        desired=Matrix.LocRotScale(pivot,rot,size)
        loc,orient,scale=(frames[b['parent']].inverted()@desired).decompose()
        pose[k,:3]=loc;put(pose[k,3:7],orient);pose[k,7:10]=scale

def retarget(clip, file, dance=False):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene=bpy.context.scene
    scene.render.fps=30
    bpy.ops.import_scene.fbx(filepath=str(assets/(file+'.fbx')),anim_offset=0)
    rig=next(o for o in scene.objects if o.type=='ARMATURE')
    for o in scene.objects:
        if o.type=='MESH':o.hide_viewport=True
    ad=rig.animation_data;ad.use_nla=False
    a=next(a for a in bpy.data.actions if len(a.fcurves)>50)
    ad.action=a;ad.action_slot=a.slots[0]
    first,last=map(round,a.frame_range); world=axes@rig.matrix_world
    source={b.name:world@b.matrix_local for b in rig.data.bones}
    pairs={}
    for n,k in indices.items():
        if n not in source:continue
        src=source[n];child='mixamorig:'+guide.get(n.split(':')[-1],'')
        align=Quaternion()
        if child in source and child in indices:
            target_axis=bind[indices[child]].translation-bind[k].translation
            source_axis=source[child].translation-src.translation
            align=target_axis.rotation_difference(source_axis)
        pairs[k]=(rig.pose.bones[n],src.to_quaternion().inverted()@align@bind[k].to_quaternion())
    hip=idx('Hips');ratio=bind[hip].translation.y/source['mixamorig:Hips'].translation.y
    poses=np.tile(rest,(last-first+1,1,1))
    if 'Seat_Prop' in indices and clip!='SideSit':poses[:,indices['Seat_Prop'],7:10]=.00001
    poses[:,indices['Coin_Prop']]=old['Clap'][0,indices['Coin_Prop']]
    feet=[idx(s+n) for s in ('Left','Right') for n in ('Foot','ToeBase')]
    contacts=feet
    if dance:
        contacts=feet+[idx(s+n) for s in ('Left','Right') for n in ('Hand','HandMiddle4','ForeArm','Leg')]
        contacts=[k for k in contacts+[idx('HeadTop_End')] if k in pairs]
    floor=min(bind[k].translation.y for k in feet)
    source_floor=[];mapped_floor=[]
    for f,pose in enumerate(poses):
        scene.frame_set(first+f)
        frames={};worlds={}
        for k,b in enumerate(bones):
            parent=b['parent']
            if k in pairs:
                pb,offset=pairs[k];m=world@pb.matrix
                rot=m.to_quaternion()@offset
                put(pose[k,3:7],worlds[parent].inverted()@rot if parent>=0 else rot)
                if k==hip:
                    if f==0: start=m.translation.copy()
                    pose[k,:3]=(m.translation.x*ratio-start.x*ratio,m.translation.y*ratio,(m.translation.z-start.z)*ratio)
            else:
                local=q(pose[k,3:7]);rot=worlds[parent]@local if parent>=0 else local
            # Keep the user's open jump hands and the closing kick fists.
            if clip in ('Jump','VendingKick') and 'Hand' in b['name'] and b['name'][-1].isdigit():
                phases=old[clip];p=round(f*(len(phases)-1)/max(1,len(poses)-1))
                pose[k,3:7]=phases[p,k,3:7];rot=worlds[parent]@q(pose[k,3:7])
            worlds[k]=rot
            local=Matrix.LocRotScale(Vector(pose[k,:3]),q(pose[k,3:7]),Vector(pose[k,7:10]))
            frames[k]=frames[parent]@local if parent>=0 else local
        if clip=='Clap':bring_palms_together(pose,frames)
        if clip=='SideSit':seated_skirt(pose,frames)
        if dance:
            # A breaking move can be supported by a hand, elbow, or head.
            source_floor.append(min((world@pairs[k][0].matrix).translation.y*ratio for k in contacts))
            mapped_floor.append(min(frames[k].translation.y for k in contacts)-floor)
        else:
            source_floor.append(min(((world@pairs[k][0].matrix).translation.y-source[bones[k]['name']].translation.y)*ratio for k in feet))
            mapped_floor.append(min(frames[k].translation.y-bind[k].translation.y for k in feet))
    flight=np.asarray(source_floor)-min(source_floor) if clip=='Jump' or dance else 0
    poses[:,hip,1]+=flight-np.asarray(mapped_floor)
    if dance or (assets/'catalog.json').exists():
        poses[:,hip,0]=poses[0,hip,0]
        poses[:,hip,2]=poses[0,hip,2]
    print(clip,file,len(poses),'hip range',poses[:,hip,1].min(),poses[:,hip,1].max(),flush=True)
    return poses

if __name__ == "__main__":
    packed=[];offset=0
    for c in meta['clips']:
        key=c['name'];poses=retarget(key,selected[key]) if key in selected else old[key]
        c.update(offset=offset,frames=len(poses));offset+=poses.size;packed.append(poses)
    from seat_mesh import write_chair
    if 'Seat_Prop' not in indices:
        write_chair(output,meta,packed)
    else:
        for ext in ('vertex','tri','bone','weight'):
            copyfile(current/('chair.'+ext),output/('chair.'+ext))
    np.concatenate(packed).astype('<f4').tofile(output/'motion.bin')
    (output/'pet.json').write_text(json.dumps(meta,separators=(',',':')))
