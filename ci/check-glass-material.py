#!/usr/bin/env python3
"""Source-pinned material models, not UIKit/Metal execution or a visual device acceptance test."""
import importlib.util,math,pathlib
ROOT=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('glass',ROOT/'ci/check-glass.py');glass=importlib.util.module_from_spec(spec);spec.loader.exec_module(glass)
s=glass.shader_source();checks=0
for token in ('float3 spectrum = float3(0.0, c.g, 0.0);','for (int i = 1; i <= 3; ++i)',
 'spectrum.r += w * p.r;','spectrum.g += (1.0 - w) * (p.g + m.g);','spectrum.b += w * m.b;',
 'spectrum / float3(2.0, 3.0, 2.0)','0.9659258, sa = -0.2588190',
 'film = 0.024 * filmBand * pow(abs(facing), 6.0)',
 'filmBand = exp(-pow((rho - 0.968) / 0.024, 2.0))'):
 assert token in s,token
weights=[i/3 for i in (1,2,3)]
assert abs(sum(weights)-2)<1e-12 and abs(1+2*sum(1-w for w in weights)-3)<1e-12
# Opaque constant fields are neutral through the seven wavelength taps (reflection is a distinct light term).
for value in (0,.01,.1,.5,1):
 out=(sum(value*w for w in weights)/2,(value+sum(2*value*(1-w) for w in weights))/3,sum(value*w for w in weights)/2)
 assert max(abs(x-value) for x in out)<1e-12;checks+=1
# A contrast edge traversing the spectral band does generate different channels.
def sample(x):return 1 if x>0 else 0
positive=[sample(w) for w in weights];negative=[sample(-w) for w in weights]
red=sum(w*p for w,p in zip(weights,positive))/2
blue=sum(w*p for w,p in zip(weights,negative))/2
assert red-blue>.9;checks+=1
# Unchanged center ScaleToFill at every zoom, including a partly offscreen lens.
for width,height in ((393,852),(852,393),(390,844)):
 for cx,cy in ((0,0),(width/2,height/2),(width,height)):
  for zoom in (1,2.5,6):
   for dx,dy in ((0,0),(10,0),(0,10)):
    R=115;rho=math.hypot(dx,dy)/R;depth=glass.smooth(0,.24,1-rho);bulge=min(7.5,.065*R)*(1-math.sqrt((2-depth)*depth))
    assert bulge==0
    nx=dx/max(math.hypot(dx,dy),.0001);ny=dy/max(math.hypot(dx,dy),.0001)
    uv=((cx+(dx-nx*bulge)/zoom)/width,(cy+(dy-ny*bulge)/zoom)/height)
    expected=(cx/width+dx/(zoom*width),cy/height+dy/(zoom*height))
    assert max(abs(a-b) for a,b in zip(uv,expected))<1e-12;checks+=1
# Thin-film term is local on the edge and two light lobes, not a constant rainbow stroke.
for rho in [i/1000 for i in range(1001)]:
 for facing in (-1,-.7,-.3,0,.3,.7,1):
  band=math.exp(-((rho-.968)/.024)**2);film=.024*band*abs(facing)**6
  assert 0<=film<=.024
  if rho<=.76:assert film<1e-32
  if facing==0:assert film==0
  phase=4.4*facing+30*(rho-.968)
  colors=[.5+.5*math.cos(phase+c) for c in (0,2.094395,4.188790)]
  assert all(0<=c<=1 for c in colors);checks+=1
# Bounded bitmap dimensions: guard rejects >64MiB without multiplying unchecked sizes.
for w,h in ((1,1),(1179,2556),(4096,4096),(4097,4097),(8192,8192),(8193,1)):
 accepted=0<w<=8192 and 0<h<=8192 and w<=16777216//h
 assert not accepted or w*h*4<=64*1024*1024;checks+=1
implementation=(ROOT/'Sources/YuFreezeLensGlassView.m').read_text()
opaqueGate=implementation.index('if (!yu_freezelens_IsOpaqueSnapshotContext(snapshotContext))')
upload=implementation.index('replaceRegion:MTLRegionMake2D')
assert opaqueGate<upload
assert 'data[y * row + x * 4 + 3] != 255' in implementation;checks+=2
print('Glassify-adapted material MODEL:',checks,'weighted-fringe/center/light/memory checks; not a device GPU test')
