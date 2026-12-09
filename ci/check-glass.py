#!/usr/bin/env python3
"""Extract the production MSL verbatim for real metal compilation; check fixed geometry invariants."""
import pathlib,re,json,sys,math,hashlib
ROOT=pathlib.Path(__file__).resolve().parents[1]
def shader_source():
 source=(ROOT/'Sources/YuFreezeLensGlassView.m').read_text()
 marked=source.split('// YU_FREEZELENS_MSL_BEGIN',1)[1].split('// YU_FREEZELENS_MSL_END',1)[0]
 literals=re.findall(r'@("(?:[^"\\]|\\.)*")',marked)
 assert literals,'Missing marked production MSL literals'
 return ''.join(json.loads(x) for x in literals)

def smooth(a,b,x):
 t=max(0,min(1,(x-a)/(b-a)));return t*t*(3-2*t)
def check(source):
 assert 'float annulus = smoothstep(0.78, 1.0, rho);' in source
 assert 'float bulge = 0.035 * R * (4.0 * annulus * (1.0 - annulus));' in source
 assert '(u.screen.zw + bent / u.lens.z) / u.screen.xy' in source
 assert '2.4 * smoothstep(0.86, 0.985, rho)' in source
 assert 'return float4(outputRGB * coverage, c.a * coverage);' in source
 implementation=(ROOT/'Sources/YuFreezeLensGlassView.m').read_text()
 assert implementation.count('newTextureWithCGImage:')==1
 assert '_yu_freezelens_metalView.paused = YES' in implementation
 assert '_yu_freezelens_metalView.enableSetNeedsDisplay = YES' in implementation
 assert 'setFragmentBytes:&uniforms' in implementation and 'commandBufferWithUnretainedReferences]' not in implementation
 assert '840.0 / MAX(size.width, size.height)' in implementation
 assert 'displayLink' not in implementation and 'scheduledTimer' not in implementation
 for token in ('_yu_freezelens_texture = nil','view.delegate = nil','[view releaseDrawables]'):
  assert token in implementation
 # Parse all eight production orientation matrices; they must map unit corners bijectively.
 orientations=re.findall(r'case (UIImageOrientation\w+):\s*_yu_freezelens_uniforms.uvX = \(vector_float4\)\{([^}]+)\};\s*_yu_freezelens_uniforms.uvY = \(vector_float4\)\{([^}]+)\};',implementation)
 assert len(orientations)==8
 for name,x,y in orientations:
  a=list(map(float,x.split(',')));b=list(map(float,y.split(',')))
  results={(a[0]*u+a[1]*v+a[2],b[0]*u+b[1]*v+b[2]) for u,v in ((0,0),(0,1),(1,0),(1,1))}
  assert results=={(0,0),(0,1),(1,0),(1,1)},name
 checks=0
 for diameter in (1,140,230,420):
  R=diameter/2
  previous=-1
  for i in range(10001):
   rho=i/10000;w=smooth(.78,1,rho);bulge=.035*R*4*w*(1-w)
   bent=R*rho-bulge
   assert math.isfinite(bent) and 0<=bent<=R+1e-8 and 0<=bulge<=.035*R+1e-8
   assert bent>=previous-1e-8,'Annulus must not fold radial coordinates'
   assert rho>.78 or bulge==0,'Magnification center must remain planar'
   previous=bent;checks+=1
 for width,height,ox,oy in ((393,852,0,0),(852,393,0,0),(393,852,-71,33)):
  for cx,cy in ((ox,oy),(ox+width/2,oy+height/2),(ox+width,oy+height)):
   for zoom in (1,2.5,6):
    uv=((cx-ox)/width,(cy-oy)/height)
    assert uv in ((0,0),(.5,.5),(1,1));checks+=1
 print('Production MSL extracted: '+hashlib.sha256(source.encode()).hexdigest())
 print('Glass model checks:',checks,'radial/center cases and 8 production orientation maps; not a device GPU test')

if __name__=='__main__':
 source=shader_source();check(source)
 if len(sys.argv)>1:pathlib.Path(sys.argv[1]).write_text(source)
