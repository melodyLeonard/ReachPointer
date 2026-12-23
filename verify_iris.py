"""Compare Core ML outputs with a direct NumPy evaluation of the original weights."""
from convert_iris import *
for seed in (1,2):
 image=np.random.default_rng(seed).random((64,64,3)).astype(np.float32)
 tensors={0:image}
 for op in ops:
  k=kind(op);i=op.InputsAsNumpy();x=tensors[i[0]]
  if k.endswith('CONV_2D'):
   depth=k.startswith('DEPTH')
   opt=options(op,f.DepthwiseConv2DOptions if depth else f.Conv2DOptions)
   w=weights(i[1]);filt=w.shape[1];s=opt.StrideH()
   size=shape(op.Outputs(0))[1]
   pad=max(0,(size-1)*s+filt-len(x))
   x=np.pad(x,((pad//2,pad-pad//2),(pad//2,pad-pad//2),(0,0)))
   a=np.lib.stride_tricks.sliding_window_view(x,(filt,filt),axis=(0,1))[::s,::s]
   y=(np.einsum('ijchw,hwc->ijc',a,w[0]) if depth else np.einsum('ijchw,ohwc->ijo',a,w))+weights(i[2])
  elif k=='PRELU':y=np.where(x<0,x*weights(i[1]),x)
  elif k=='ADD':y=x+tensors[i[1]]
  elif k=='PAD':y=np.concatenate([x,np.zeros_like(x)],axis=2)
  elif k=='MAX_POOL_2D':y=x.reshape(len(x)//2,2,len(x)//2,2,-1).max((1,3))
  elif k=='RESHAPE':y=x.flatten()
  tensors[op.Outputs(0)]=y
 out=net.predict({'image':image.transpose(2,0,1).astype(float)})
 for i in g.OutputsAsNumpy():
  delta=np.max(abs(out[key(i)]-tensors[i]))
  print(key(i),delta)
  assert delta<0.01
