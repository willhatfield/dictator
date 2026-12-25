"""One-time optional benchmarking dependencies. Never run by Dictator."""
from pathlib import Path
import json, subprocess, hashlib
root = Path(__file__).resolve().parents[1] / ".bench"
root.mkdir(exist_ok=True)
models = {
    "mlx-community/whisper-large-v3-turbo":"a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb",
    "mlx-community/Qwen3-0.6B-4bit":"73e3e38d981303bc594367cd910ea6eb48349da8",
    "mlx-community/Qwen3-1.7B-4bit":"3b1b1768f8f8cf8351c712464f906e86c2b8269e",
    "mlx-community/Qwen3-4B-4bit":"4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25",
    "argmaxinc/whisperkit-coreml":"0f63a7800b00dd0226abd051b906c246e1907482",
    "mlx-community/Qwen2.5-0.5B-Instruct-4bit":"a5339a4131f135d0fdc6a5c8b5bbed2753bbe0f3"
}
def fetch(url, path):
    subprocess.run(["curl","-fsSL","--proto","=https","--retry","3",url,"-o",str(path)],check=True)
for repo, rev in models.items():
    name = repo.split("/")[-1]
    manifest = root / (name + ".json")
    fetch(f"https://huggingface.co/api/models/{repo}/revision/{rev}?blobs=true", manifest)
    info = json.loads(manifest.read_text())
    for item in info["siblings"]:
        file = item["rfilename"]
        if repo.startswith("argmax"):
            if not file.startswith("openai_whisper-large-v3-v20240930_turbo_632MB/"): continue
        elif not file.endswith((".json",".txt",".safetensors")): continue
        path = root / name / file
        path.parent.mkdir(exist_ok=True,parents=True)
        if path.is_file() and path.stat().st_size == item["size"]: continue
        print(name,file,flush=True)
        temp = path.with_name(path.name+".tmp")
        fetch(f"https://huggingface.co/{repo}/resolve/{info['sha']}/{file}",temp)
        if temp.stat().st_size != item["size"]: raise ValueError(file)
        if 'lfs' in item:
            with temp.open("rb") as stream:
                if hashlib.file_digest(stream,"sha256").hexdigest() != item['lfs']['sha256']: raise ValueError(file)
        temp.replace(path)
