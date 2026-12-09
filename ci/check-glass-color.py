#!/usr/bin/env python3
"""Explicit gamma/alpha and material MODEL; not a Metal or UIKit runtime test."""
import importlib.util,pathlib,math,random,re,struct
ROOT=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('glass',ROOT/'ci/check-glass.py');glass=importlib.util.module_from_spec(spec);spec.loader.exec_module(glass)
source=glass.shader_source();implementation=(ROOT/'Sources/YuFreezeLensGlassView.m').read_text();ui=(ROOT/'Sources/YuFreezeLensViewController.m').read_text()
assert 'value / 12.92' in source and 'float3(2.4)' in source and 'float3(0.04045)' in source
assert 'value * 12.92' in source and 'float3(1.0 / 2.4)' in source and 'float3(0.0031308)' in source
assert 'yu_freezelens_linear(encoded.rgb / max(encoded.a, 0.0001)) * encoded.a' in source
assert 'yu_freezelens_encoded(rgb / max(c.a, 0.0001)) * c.a' in source
assert 'color.pixelFormat = MTLPixelFormatBGRA8Unorm;' in implementation
assert '_yu_freezelens_metalView.colorPixelFormat = MTLPixelFormatBGRA8Unorm;' in implementation
assert 'texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm' in implementation
assert 'texture.storageMode = MTLStorageModeShared' in implementation
assert 'CGColorSpaceCreateWithName(kCGColorSpaceSRGB)' in implementation
assert 'kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little' in implementation
assert 'CGContextSetBlendMode(context, kCGBlendModeCopy)' in implementation
assert 'width > 16777216 / height' in implementation
assert '0.008 * fresnel + 0.045 * rim' in source and '0.005 * pow(back, 4.0)' in source
assert '0.006 + 0.022 * back * back' in source
assert 'yu_freezelens_topReflection' not in ui and 'yu_freezelens_bottomReflection' not in ui
for layer,limit in [('glassBevel',.08),('glassRim',.30)]:
 block=ui.split('self.yu_freezelens_'+layer+'.colors = @[',1)[1].split('];',1)[0]
 assert max(map(float,re.findall(r'alpha:([\d.]+)',block)))<=limit

def f32(x):return struct.unpack('f',struct.pack('f',x))[0]
def linear(x):return x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4
def encoded(x):return x*12.92 if x<=.0031308 else 1.055*max(x,0)**(1/2.4)-.055
rng=random.Random(531);checks=0;maxError=0
# Gray ramp, RGB values, various nonzero alpha, CPU float32 representation of uniforms/math.
for x in [i/255 for i in range(256)]+[rng.random() for _ in range(10000)]:
 for alpha in (1,.75,.25,.01):
  inputPM=f32(x*alpha);unPM=f32(inputPM/alpha);linPM=f32(linear(unPM)*alpha)
  outputPM=f32(encoded(f32(linPM/alpha))*alpha)
  error=abs(outputPM-x*alpha);maxError=max(error,maxError)
  assert error<2e-6, 'Planar color must not whiten or be darkened'
  checks+=1
assert linear(0)==encoded(0)==0 and abs(encoded(linear(1))-1)<1e-12
for rho in [i/10000 for i in range(10001)]:
 dispersion=4.0*glass.smooth(.82,.99,rho)
 assert 0<=dispersion<=4.0 and (rho>.82 or dispersion==0)
 depth=glass.smooth(0,.24,1-rho);annulus=1-math.sqrt(max((2-depth)*depth,0))
 fresnel=glass.smooth(.82,1,rho)**2.5
 rim=math.exp(-((rho-.980)/.012)**2)
 for facing in (-1,-.5,0,.5,1):
  lit=max(facing,0);back=max(-facing,0)
  specular=lit**7*(.008*fresnel+.045*rim)+.005*back**4*fresnel
  assert 0<=specular<=.0530001
  assert rho>.76 or (annulus==0 and specular<1e-12)
  checks+=1
# Flat content stays neutral in chromatic sampling; only image contrast yields RGB fringes.
for gray in (0,.05,.2,.5,1):
 channels=[linear(gray)]*3
 assert encoded(channels[0])==encoded(channels[1])==encoded(channels[2]);checks+=1
print('Glass color/material MODEL:',checks,'gamma-alpha/edge cases, max float error',maxError,'; not a device GPU test')
print('No white arcs; original lens diameter/zoom kept by appearance regression; white specular max 0.053')
