"""Join unmodified speech samples from the pinned FluidAudio test suite. See README for attribution."""
from pathlib import Path
import wave
base = Path(__file__).resolve().parents[1]
source = base / ".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary"
target = base / ".bench/fixtures"
target.mkdir(exist_ok=True,parents=True)
clips = [
    ("quilter-possessive","Nor is Mister Quilter's manner less interesting than his matter."),
    ("sort-of-shell","The moisture on your hands will react with the outer layers, which will feel funny and form a sort of shell."),
    ("quilter","Mister Quilter is the apostle of the middle classes, and we are glad to welcome his gospel."),
    ("solanki","Police superintendent Chandra Shekhar Solanki said the accused appeared in court with covered faces."),
]
for name, indices in [("short",[0]),("medium",[1]),("long",[2,0,3,1,2,0,1,3])]:
    with wave.open(str(target/(name+".wav")), "wb") as out:
        out.setparams((1,2,16000,0,'NONE','not compressed'))
        for i in indices:
            with wave.open(str(source/(clips[i][0]+".wav")), "rb") as inp:
                assert inp.getparams()[:3] == (1,2,16000)
                out.writeframes(inp.readframes(inp.getnframes()))
    (target/(name+".txt")).write_text(" ".join(clips[i][1] for i in indices)+"\n")
