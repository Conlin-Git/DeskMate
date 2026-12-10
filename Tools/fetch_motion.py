"""Fetch authoring inputs to a local directory. Only retargeted tracks ship."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
from pathlib import Path
import subprocess
from urllib.parse import quote

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("output", type=Path)
parser.add_argument("--dances", action="store_true")
options = parser.parse_args()
options.output.mkdir(parents=True, exist_ok=True)
existing = json.loads((root/"Assets/catalog.json").read_text())
if options.dances:
    manifest = json.loads((root/"Assets/mixamo-dances.json").read_text())
    names = [item["key"] for item in manifest if item["key"] not in existing]
    folders = ("animation_motion","animation","animation_motion_ybot")
else:
    names = list(existing)
    folders = ("animation_motion_ybot","animation_motion")


def valid(path):
    if path.is_file() and path.stat().st_size > 10000:
        with path.open("rb") as stream:
            return stream.read(12) == b"Kaydara FBX "
    return False


def fetch(name):
    path = options.output/(name+".fbx")
    if valid(path):
        return path
    for folder in folders:
        url = "https://huggingface.co/datasets/Linzhan/Mixamo-Animations-Characters/resolve/main/"
        url += folder+"/"+quote(path.name)+"?download=1"
        part = path.with_suffix("."+folder+".part")
        for _ in range(3):
            resume = ["--continue-at","-"] if part.exists() and part.stat().st_size else []
            call = subprocess.run(["curl","-fsSL","--connect-timeout","15","--max-time","150",
                                   *resume,url,"-o",str(part)],capture_output=True)
            if call.returncode == 0 and valid(part):
                part.replace(path)
                return path
            if call.returncode == 33 and resume:
                part.unlink(missing_ok=True)
                continue
            if call.returncode not in (18,28,56):
                break
    raise RuntimeError(name)


errors = []
with ThreadPoolExecutor(max_workers=12 if options.dances else 6) as pool:
    futures = [pool.submit(fetch, name) for name in names]
    for future in as_completed(futures):
        try:
            path = future.result()
            print(path.stem,path.stat().st_size,flush=True)
        except RuntimeError as error:
            errors.append(str(error))
if errors:
    parser.exit(1,"未能下载的动作："+"、".join(sorted(errors))+"\n")
