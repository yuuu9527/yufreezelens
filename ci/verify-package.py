#!/usr/bin/env python3
"""Run in CI and again on the downloaded artifact. No runtime claims."""
import os,sys,pathlib,subprocess,tempfile,struct,plistlib,hashlib,json,io,tarfile,re

def out(*args):return subprocess.check_output(args).decode().strip()
def paths(root):return [pathlib.Path(x) for x in out('rg','--files','--hidden','-uuu',str(root)).splitlines()]
def signature(data,offset,size):
 blob=data[offset:offset+size];magic,length,count=struct.unpack_from('>III',blob);assert magic==0xfade0cc0 and length<=size
 found=0
 for i in range(count):
  kind,start=struct.unpack_from('>II',blob,12+8*i)
  if kind not in (0,0x1000,0x1001,0x1002,0x1003,0x1004):continue
  cd=blob[start:];magic,length,version,flags,hofs,iofs,special,slots,limit=struct.unpack_from('>9I',cd)
  assert magic==0xfade0c02 and length<=len(cd)
  hsize,htype,platform,power=struct.unpack_from('>4B',cd,36);page=1<<power
  algorithms={1:hashlib.sha1,2:hashlib.sha256,3:hashlib.sha256,4:hashlib.sha384}
  assert htype in algorithms and hsize>0 and 0<limit<=offset and slots==(limit+page-1)//page and hofs+slots*hsize<=length
  for index in range(slots):
   expected=cd[hofs+index*hsize:hofs+(index+1)*hsize]
   actual=algorithms[htype](data[index*page:min((index+1)*page,limit)]).digest()[:hsize]
   assert actual==expected,'Code signature page hash mismatch'
  found+=1
 assert found>0
 return found

def macho(path, substrate=True):
 data=path.read_bytes();assert data[:4]==b'\xca\xfe\xba\xbe';n=struct.unpack_from('>I',data,4)[0];assert n==2
 results=[]
 for index in range(n):
  cpu,sub,off,size,align=struct.unpack_from('>5I',data,8+index*20);assert cpu==0x100000c and off+size<=len(data)
  d=data[off:off+size];magic,cpu2,sub2,kind,commands,length,flags,reserved=struct.unpack_from('<8I',d);assert magic==0xfeedfacf and cpu==cpu2 and sub==sub2
  pos=32;minimum=None;deps=[];signed=False
  for _ in range(commands):
   command,length=struct.unpack_from('<II',d,pos);assert length>=8 and pos+length<=len(d)
   if command==0x1d:
    a,b=struct.unpack_from('<II',d,pos+8);assert a+b<=len(d);signature(d,a,b);signed=True
   if command==0x32:minimum=struct.unpack_from('<I',d,pos+12)[0]
   if command==0x25:minimum=struct.unpack_from('<I',d,pos+8)[0]
   if command in (0xc,0x80000018,0x8000001f,0x80000023):
    o=struct.unpack_from('<I',d,pos+8)[0];deps.append(d[pos+o:pos+length].split(b'\0')[0].decode())
   pos+=length
  assert minimum==0xf0000 and signed
  assert kind==(6 if substrate else 2), 'Expected dylib/application Mach-O type'
  if substrate:
   assert '@loader_path/.jbroot/usr/lib/libsubstrate.dylib' in deps,'Expected actual Roothide substrate link path'
  else:
   assert all('substrate' not in dep.lower() for dep in deps),'Registration app must not depend on injection'
   assert '/System/Library/Frameworks/UIKit.framework/UIKit' in deps
  assert all('/var/jb/' not in dep for dep in deps)
  results.append({'cpuSubtype':hex(sub),'minIOS':'15.0','codePageHashes':True,'dependencies':deps})
 assert {x['cpuSubtype'] for x in results}=={'0x0','0x80000002'}
 return results

def main():
 packages=[p for p in paths('packages') if p.suffix=='.deb'] if len(sys.argv)==1 else [pathlib.Path(sys.argv[1])]
 assert len(packages)==1
 package=packages[0]
 control=(pathlib.Path(__file__).resolve().parents[1]/'control').read_text()
 versions=[line.split(':',1)[1].strip() for line in control.splitlines() if line.startswith('Version:')]
 assert len(versions)==1
 base=re.fullmatch(r'(\d+\.\d+\.\d+)(?:-\d+)?',versions[0]);assert base
 version=base.group(1)+'-'+os.environ['GITHUB_RUN_NUMBER']
 assert tuple(out('dpkg-deb','-f',str(package),f) for f in ('Package','Version','Architecture'))==('com.yu.freezelens',version,'iphoneos-arm64e')
 assert out('dpkg-deb','-f',str(package),'Name')=='鱼鱼放大镜'
 assert out('dpkg-deb','-f',str(package),'Depends')=='mobilesubstrate'
 binaries={}
 with tempfile.TemporaryDirectory() as tmp:
  subprocess.run(['dpkg-deb','-x',str(package),tmp],check=True);files=paths(tmp)
  for name,filter in [('YuFreezeLens',['com.apple.springboard']),('YuFreezeLensURL',['com.apple.springboard','com.apple.UIKit','com.apple.ActionKit','com.apple.shortcuts'])]:
   dll=[p for p in files if p.name==name+'.dylib'];plists=[p for p in files if p.name==name+'.plist'];assert len(dll)==len(plists)==1
   assert plistlib.loads(plists[0].read_bytes())=={'Filter':{'Bundles':filter}}
   binaries[name]=macho(dll[0])
   if name=='YuFreezeLens':
    assert b'YuFreezeLensViewController' in dll[0].read_bytes() and b'_UICreateScreenUIImage' in dll[0].read_bytes()
    assert b'YuFreezeLensGlassView' in dll[0].read_bytes()
    assert b'yu_freezelens_encoded' in dll[0].read_bytes()
    assert b'yu_freezelens_normalized_srgb_snapshot' in dll[0].read_bytes()
    assert b'replaceRegion:mipmapLevel:withBytes:bytesPerRow:' in dll[0].read_bytes()
    assert b'spectrum / float3(2.0, 3.0, 2.0)' in dll[0].read_bytes()
    assert b'filmBand' in dll[0].read_bytes()
    assert b'newTextureViewWithPixelFormat:' not in dll[0].read_bytes()
    assert b'yu_freezelens_topReflection' not in dll[0].read_bytes()
    assert b'yu_freezelens_bottomReflection' not in dll[0].read_bytes()
    assert b'com.yu.freezelens.diagnostic.core.v1' in dll[0].read_bytes()
    assert b'com.yu.freezelens.diagnostic.probe.v1' in dll[0].read_bytes()
    for slices in binaries[name]:
     assert '/System/Library/Frameworks/Metal.framework/Metal' in slices['dependencies']
     assert '/System/Library/Frameworks/MetalKit.framework/MetalKit' in slices['dependencies']
   else:
    assert b'yufreezelens' in dll[0].read_bytes() and b'openURL:configuration:completionHandler:' in dll[0].read_bytes()
    assert b'applicationOpenURL:' in dll[0].read_bytes() and b'SpringBoard' in dll[0].read_bytes()
    assert b'YuFreezeLensViewController' not in dll[0].read_bytes()
    assert b'com.yu.freezelens.diagnostic.sbbridge.v1' in dll[0].read_bytes()
    assert b'com.yu.freezelens.diagnostic.shortcutbridge.v1' in dll[0].read_bytes()
    assert b'_dyld_register_func_for_add_image' in dll[0].read_bytes()
  registration=[p for p in files if p.name=='YuFreezeLensRegistration'];assert len(registration)==1
  binaries['YuFreezeLensRegistration']=macho(registration[0],substrate=False)
  info=registration[0].parent/'Info.plist';assert info in files
  manifest=plistlib.loads(info.read_bytes())
  assert manifest['CFBundleIdentifier']=='com.yu.freezelens.urlregistration'
  assert manifest['SBAppTags']==['hidden']
  assert manifest['CFBundleURLTypes'][0]['CFBundleURLSchemes']==['yufreezelens']
  assert b'YuFreezeLensRegistrationDelegate' in registration[0].read_bytes()
  assert b'_UICreateScreenUIImage' not in registration[0].read_bytes()
  assert b'yu_freezelens_beginProbe' in registration[0].read_bytes()
  assert b'com.yu.freezelens.diagnostic.probe.v1' in registration[0].read_bytes()
  assert b'com.yu.freezelens.trigger' not in registration[0].read_bytes()
  assert len([p for p in files if p.suffix=='.dylib'])==2
  docs=pathlib.Path(__file__).resolve().parents[1]/'layout/usr/share/doc/com.yu.freezelens'
  for name in ('Glassify-LICENSE','Glassify-NOTICE'):
   packaged=[p for p in files if p.name==name];assert len(packaged)==1
   assert packaged[0].read_bytes()==(docs/name).read_bytes(),'Material license/notice mismatch'
  assert all(p.suffix not in {'.jpg','.mp4','.zip','.env','.py','.xm','.m','.h'} for p in files)
 with tempfile.TemporaryDirectory() as tmp:
  subprocess.run(['dpkg-deb','-e',str(package),tmp],check=True)
  for name in ('postinst','prerm'):
   script=pathlib.Path(tmp)/name
   source=pathlib.Path(__file__).resolve().parents[1]/'layout/DEBIAN'/name
   assert script.read_bytes()==source.read_bytes() and script.stat().st_mode&0o111
 with tarfile.open(fileobj=io.BytesIO(subprocess.check_output(['dpkg-deb','--fsys-tarfile',str(package)]))) as archive:
  entries=archive.getmembers();assert all(p.uid==0 and p.gid==0 for p in entries)
 report={'package':package.name,'version':version,'sha256':hashlib.sha256(package.read_bytes()).hexdigest(),'bytes':package.stat().st_size,'binaries':binaries,'rootOwned':True,'runtimeTested':False}
 print(json.dumps(report,ensure_ascii=False,indent=2))
if __name__=='__main__':main()
