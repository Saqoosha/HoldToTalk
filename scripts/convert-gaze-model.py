# Builds Resources/Gaze.mlpackage from github.com/yakhyo/gaze-estimation (MIT).
# Needs: a clone of that repo in ./repo, its mobileone_s0.pt in ./m, and
# torch, coremltools, onnxruntime, pillow. Run from a scratch folder.
import sys, numpy as np, torch, coremltools as ct, onnxruntime as ort
sys.path.insert(0, "repo")
import importlib.util as u; _s = u.spec_from_file_location("mo", "repo/models/mobileone.py"); mo = u.module_from_spec(_s); _s.loader.exec_module(mo); mobileone_s0 = mo.mobileone_s0
get_model = lambda a, b, inference_mode: mobileone_s0(pretrained=False, num_classes=b, inference_mode=inference_mode)
net = get_model("mobileone_s0", 90, inference_mode=True); net.load_state_dict(torch.load("m/mobileone_s0.pt", map_location="cpu")); net.eval()
class Gaze(torch.nn.Module):
    """RGB 0..1 in, yaw and pitch in degrees out."""
    def __init__(s, n):
        super().__init__(); s.n = n
        s.register_buffer("mean", torch.tensor([.485, .456, .406]).view(1, 3, 1, 1)); s.register_buffer("std", torch.tensor([.229, .224, .225]).view(1, 3, 1, 1))
        s.register_buffer("idx", torch.arange(90, dtype=torch.float32))
    def forward(s, x):
        y, p = s.n((x - s.mean) / s.std)
        f = lambda v: (torch.softmax(v, 1) * s.idx).sum(1) * 4 - 180
        return f(y), f(p)
m = Gaze(net).eval(); ex = torch.rand(1, 3, 448, 448)
traced = torch.export.export(m, (ex,)).run_decompositions({})
ml = ct.convert(traced, inputs=[ct.ImageType(name="image", shape=(1, 3, 448, 448), scale=1 / 255, color_layout=ct.colorlayout.RGB)],
                outputs=[ct.TensorType(name="yaw"), ct.TensorType(name="pitch")], minimum_deployment_target=ct.target.macOS15, compute_precision=ct.precision.FLOAT16)
ml.short_description = "Gaze direction (MobileOne S0, Gaze360). github.com/yakhyo/gaze-estimation, MIT"
ml.save("m/Gaze.mlpackage")
# compare with the ONNX model on random-ish smooth pictures
from PIL import Image
o = ort.InferenceSession("m/mobileone_s0_gaze.onnx"); i = np.arange(90)
dec = lambda v: float((np.exp(v[0] - v.max()) / np.exp(v[0] - v.max()).sum() * i).sum() * 4 - 180)
rng = np.random.default_rng(0); d = []
for k in range(8):
    base = rng.random((14, 14, 3)); img = np.array(Image.fromarray((base * 255).astype(np.uint8)).resize((448, 448), Image.BILINEAR))
    x = ((img.astype(np.float32) / 255 - [.485, .456, .406]) / [.229, .224, .225]).astype(np.float32).transpose(2, 0, 1)[None]
    a = o.run(None, {"input": x}); b = ml.predict({"image": Image.fromarray(img)})
    d.append((dec(a[0]) - float(np.ravel(b["yaw"])[0]), dec(a[1]) - float(np.ravel(b["pitch"])[0])))
print("onnx minus coreml (deg):", np.round(d, 2).tolist())
