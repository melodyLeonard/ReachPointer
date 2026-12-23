import numpy as np,tflite as f,collections
model=f.Model.GetRootAsModel(open(__import__('sys').argv[1],'rb').read(),0)
g=model.Subgraphs(0)
name={v:k for k,v in vars(f.BuiltinOperator).items() if isinstance(v,int)}
ops=[g.Operators(i) for i in range(g.OperatorsLength())]
kind=lambda op:name[model.OperatorCodes(op.OpcodeIndex()).BuiltinCode()]
shape=lambda i:list(g.Tensors(i).ShapeAsNumpy())
import coremltools as ct
from coremltools.models import datatypes as dt
from coremltools.models.neural_network import NeuralNetworkBuilder
import hashlib
assert hashlib.sha256(open(__import__('sys').argv[1],'rb').read()).hexdigest()=='d1744d2a09c25f501d39eba4faff47e53ecca8852c5ce19bce8eeac39357521f'
builder=NeuralNetworkBuilder([('image',dt.Array(3,64,64))],[('contour',dt.Array(213)),('iris',dt.Array(15))])
def weights(i):
 return np.frombuffer(model.Buffers(g.Tensors(i).Buffer()).DataAsNumpy(),np.float32).reshape(shape(i))
def key(i):return {0:'image',384:'contour',385:'iris'}.get(i,'n'+str(i))
def options(op,cls):
 obj=cls();v=op.BuiltinOptions();obj.Init(v.Bytes,v.Pos);return obj
for op in ops:
 k=kind(op);i=op.InputsAsNumpy();x=key(i[0]);y=key(op.Outputs(0))
 if k.endswith('CONV_2D'):
  depth=k.startswith('DEPTH')
  opt=options(op,f.DepthwiseConv2DOptions if depth else f.Conv2DOptions)
  assert opt.FusedActivationFunction()==0
  w=weights(i[1]).transpose((1,2,0,3) if depth else (1,2,3,0))
  h,l,c,o=w.shape
  builder.add_convolution(y,c,o,h,l,opt.StrideH(),opt.StrideW(),'same' if opt.Padding()==0 else 'valid',o if depth else 1,w,weights(i[2]),True,input_name=x,output_name=y)
 elif k=='PRELU':builder.add_activation(y,'PRELU',x,y,params=weights(i[1]).flatten())
 elif k=='ADD':builder.add_elementwise(y,list(map(key,i)),y,'ADD')
 elif k=='PAD':
  builder.add_activation('zeros','LINEAR',x,'zeros',params=[0.,0.])
  builder.add_elementwise(y,[x,'zeros'],y,'CONCAT')
 elif k=='MAX_POOL_2D':
  opt=options(op,f.Pool2DOptions)
  builder.add_pooling(y,opt.FilterHeight(),opt.FilterWidth(),opt.StrideH(),opt.StrideW(),'MAX','VALID',x,y)
 elif k=='RESHAPE':builder.add_flatten(y,0,x,y)
 else:raise ValueError(k)
builder.spec.description.metadata.shortDescription='MediaPipe iris_landmark converted from TensorFlow Lite for Reach Pointer'
ct.utils.save_spec(builder.spec,'Iris.mlmodel')
net=ct.models.MLModel('Iris.mlmodel',compute_units=ct.ComputeUnit.CPU_ONLY)
print(net.predict({'image':np.full((3,64,64),0.5)})['iris'])
