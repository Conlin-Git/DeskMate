"""Fetch authoring inputs to a temporary directory. Only baked tracks ship."""
import concurrent.futures, json, pathlib, subprocess, sys
root = pathlib.Path(__file__).resolve().parents[1]
dest = pathlib.Path(sys.argv[1])
dest.mkdir(parents=True, exist_ok=True)
def fetch(name):
    path = dest / (name + '.fbx')
    for folder in ('animation_motion_ybot', 'animation_motion'):
        url = 'https://huggingface.co/datasets/Linzhan/Mixamo-Animations-Characters/resolve/main/' + folder + '/' + path.name
        if not path.exists() or not path.read_bytes().startswith(b'Kaydara FBX'):
            part = path.with_suffix('.part')
            if subprocess.run(['curl','-fsSL','--retry','2','--max-time','360',url,'-o',str(part)]).returncode: continue
            if not part.read_bytes().startswith(b'Kaydara FBX'): continue
            part.replace(path)
        print(name, path.stat().st_size, flush=True)
        return
    raise RuntimeError(name)
with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
    list(pool.map(fetch, json.loads((root/'Assets/catalog.json').read_text())))
