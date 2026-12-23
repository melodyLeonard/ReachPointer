"""Convert the official GazeTR Hybrid checkpoint to a local, BGR Core ML model."""
from pathlib import Path
import hashlib, sys
import torch
import coremltools as ct
import numpy as np
from PIL import Image

root = Path(sys.argv[1])
for name, digest in {
    'model.py': 'aee3578b4feea5727d10f3acf3bac9f8f3303b3c651d8f50f05f42a88385c4ea',
    'resnet.py': '7ea045951e10b04e91f06e204f1e7098826e315ee2e8ec6b56ecffd65a8839e6',
    'weights.pt': '5d7da0d42c6147ab7b095ad028fed04f91fb9c218fac2f13cc0e0adc11bc16f8',
}.items():
    if hashlib.sha256((root/name).read_bytes()).hexdigest() != digest:
        raise ValueError(name)
sys.path.insert(0,str(root.resolve()))
import model
net = model.Model()
weights = torch.load(root/'weights.pt',map_location='cpu',weights_only=True)
net.load_state_dict({k.removeprefix('module.'):v for k,v in weights.items()})
net.eval()

class Export(torch.nn.Module):
    def __init__(self):
        super().__init__()
        self.net = net
    def forward(self, face):
        n = self.net
        x = n.base_model(face).flatten(2).permute(2,0,1)
        x = n.encoder(torch.cat([n.cls_token,x],0),n.pos_embedding.weight)[0]
        return torch.cat([n.feed(x),x],1)

with torch.no_grad():
    m = Export().eval()
    x = torch.zeros(1,3,224,224)
    traced = torch.jit.trace(m,x)
    ml = ct.convert(traced,inputs=[ct.ImageType(name='face',shape=x.shape,
        color_layout=ct.colorlayout.BGR,scale=1/255)],outputs=[ct.TensorType(name='features')],
        minimum_deployment_target=ct.target.macOS14)
    ml.author='Yihua Cheng and Feng Lu, GazeTR-Hybrid. Reach Pointer Core ML conversion'
    ml.license='CC BY-NC-SA 4.0, see GazeTR-NOTICE'
    for seed in range(3):
        rgb = np.random.default_rng(seed).integers(0,256,(224,224,3),dtype=np.uint8)
        inp = torch.from_numpy(rgb[:,:,::-1].copy()).permute(2,0,1)[None].float()/255
        y = ml.predict({'face':Image.fromarray(rgb)})['features']
        ref = m(inp).numpy()
        print('angle max error', abs(y[:,:2]-ref[:,:2]).max(), 'feature max error',abs(y-ref).max())
        assert np.isfinite(y).all() and abs(y[:,:2]-ref[:,:2]).max()<0.005 and abs(y-ref).max()<0.05
    ml.save('GazeTR.mlpackage')
