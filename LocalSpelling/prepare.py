"""Build the offline, finite byte-pair table from the pinned Qwen tokenizer.
No modeling packages or external requests. The app never launches Python.
"""
import hashlib
import json
from pathlib import Path
import struct
import sys

model = Path(sys.argv[1])
destination = Path(sys.argv[2])
source = (model / "tokenizer.json").read_bytes()
if hashlib.sha256(source).hexdigest() != "aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4":
    raise ValueError("Unexpected tokenizer version")
with (model / "model.safetensors").open("rb") as weights:
    digest = hashlib.sha256()
    for part in iter(lambda: weights.read(1 << 20), b""):
        digest.update(part)
if digest.hexdigest() != "392e8d466d56100ada00eb82031fb854297fc9e389b7d303eba3af114e87bce2":
    raise ValueError("Unexpected model revision")
bpe = json.loads(source)["model"]
vocabulary = bpe["vocab"]
scalar = list(range(33, 127)) + list(range(161, 173)) + list(range(174, 256))
others = [b for b in range(256) if b not in scalar]
encoding = {n:n for n in scalar}
encoding.update({b:i + 256 for i, b in enumerate(others)})
with destination.open("wb") as table:
    table.write(struct.pack("<256I", *(vocabulary[chr(encoding[i])] for i in range(256))))
    for left,right in bpe["merges"]:
        table.write(struct.pack("<III", vocabulary[left], vocabulary[right], vocabulary[left + right]))
print("Compiled", len(bpe["merges"]), "Qwen byte-pair merges.")

