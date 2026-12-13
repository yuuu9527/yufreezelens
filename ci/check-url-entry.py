#!/usr/bin/env python3
"""Pin material, real URL metadata, and install-script arguments; not actual device registration."""
import pathlib,plistlib,hashlib,subprocess,tempfile,os,json
ROOT=pathlib.Path(__file__).resolve().parents[1]
for name,digest in {
 'Sources/YuFreezeLensGlassView.m':'ff0efea0032c293012651057eb7b133e8af2377382a706a0441ef77791898ca6',
 'Sources/YuFreezeLensViewController.m':'3a9abe70aa73a308229035ac9016c5d65f2ca1285461062c4cbc76c314c4c58c'
}.items():
 assert hashlib.sha256((ROOT/name).read_bytes()).hexdigest()==digest,'5.3.2 material/UI must remain unchanged: '+name
info=plistlib.loads((ROOT/'URLRegistration/Info.plist').read_bytes())
assert info['CFBundleIdentifier']=='com.yu.freezelens.urlregistration'
assert info['CFBundleExecutable']=='YuFreezeLensRegistration' and info['CFBundlePackageType']=='APPL'
assert info['MinimumOSVersion']=='15.0' and info['SBAppTags']==['hidden']
assert info['CFBundleURLTypes']==[{'CFBundleTypeRole':'Viewer','CFBundleURLName':'com.yu.freezelens.url','CFBundleURLSchemes':['yufreezelens']}]
filters=plistlib.loads((ROOT/'YuFreezeLensURL.plist').read_bytes())
assert filters=={'Filter':{'Bundles':['com.apple.springboard','com.apple.UIKit','com.apple.ActionKit','com.apple.shortcuts']}}
app=(ROOT/'URLRegistration/main.m').read_text()
assert 'UIApplicationMain(' in app and 'openURL:(NSURL *)url options:' in app
assert all(t not in app for t in ('yu_freezelens_sendURL','_UICreateScreenUIImage','Metal','notify_post','applicationOpenURL:')),'Registration diagnostic must not capture its own UI or recurse'
with tempfile.TemporaryDirectory() as tmp:
 d=pathlib.Path(tmp);capture=d/'args.json';fake=d/'uicache'
 fake.write_text('#!'+os.sys.executable+'\nimport os,sys,json,pathlib\npathlib.Path(os.environ["YU_FREEZELENS_UICACHE_SPY"]).write_text(json.dumps(sys.argv[1:]))\n')
 fake.chmod(0o755)
 env={**os.environ,'PATH':str(d)+':'+os.environ['PATH'],'YU_FREEZELENS_UICACHE_SPY':str(capture)}
 for script,reason,expected in (('postinst','configure',['-p','/Applications/YuFreezeLensRegistration.app']),('prerm','remove',['-u','/Applications/YuFreezeLensRegistration.app'])):
  path=ROOT/'layout/DEBIAN'/script
  assert path.stat().st_mode&0o111
  subprocess.run(['/bin/sh',str(path),reason],env=env,check=True)
  assert json.loads(capture.read_text())==expected
  capture.unlink()
  subprocess.run(['/bin/sh',str(path),'upgrade'],env=env,check=True)
  assert not capture.exists(),'Do not unregister on upgrade'
print('URL entry checks: material pinned, real hidden scheme metadata, explicit host filters, four mocked installer paths; not device uicache/injection')
