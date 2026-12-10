"""Run using Blender's Python with bpy and numpy. One clip per file for lazy loading."""
import json, sys
from pathlib import Path
import importlib.util

sources, base, output = map(Path, sys.argv[1:4])
output.mkdir(parents=True, exist_ok=True)
sys.argv[1:4]=map(str,(sources,base,output))
spec=importlib.util.spec_from_file_location('apply_selection',Path(__file__).with_name('apply_selection.py'))
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
for key in json.loads((sources/'catalog.json').read_text()):
    clip=sources/(key+'.fbx')
    dst=output/(key+'.clip')
    if dst.exists() or not clip.is_file(): continue
    poses=module.retarget(key,key)
    data=poses.astype('<f4')
    if len(data)<2 or not module.np.isfinite(data).all(): raise ValueError(key)
    temporary=dst.with_suffix('.part')
    temporary.write_bytes(data.tobytes())
    temporary.replace(dst)
