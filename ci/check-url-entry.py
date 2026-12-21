#!/usr/bin/env python3
"""Pin glass material and the updated touch-routing UI baseline; verify real URL metadata."""
import pathlib,plistlib,hashlib,subprocess,tempfile,os,json
ROOT=pathlib.Path(__file__).resolve().parents[1]
for name,digest in {
 'Sources/YuFreezeLensGlassView.m':'ff0efea0032c293012651057eb7b133e8af2377382a706a0441ef77791898ca6',
 'Sources/YuFreezeLensViewController.m':'6adfe58d69afef4f66fe8647a04fc0adfd28e2cb67586b738e06ed093aadbb35'
}.items():
 assert hashlib.sha256((ROOT/name).read_bytes()).hexdigest()==digest,'Pinned material/touch-routing UI baseline changed: '+name
info=plistlib.loads((ROOT/'URLRegistration/Info.plist').read_bytes())
assert info['CFBundleIdentifier']=='com.yu.freezelens.urlregistration'
assert info['CFBundleExecutable']=='YuFreezeLensRegistration' and info['CFBundlePackageType']=='APPL'
assert info['MinimumOSVersion']=='15.0' and info['SBAppTags']==['hidden']
assert info['CFBundleURLTypes']==[{'CFBundleTypeRole':'Viewer','CFBundleURLName':'com.yu.freezelens.url','CFBundleURLSchemes':['yufreezelens']}]
filters=plistlib.loads((ROOT/'YuFreezeLensURL.plist').read_bytes())
assert filters=={'Filter':{'Bundles':['com.apple.springboard','com.apple.UIKit','com.apple.ActionKit','com.apple.shortcuts']}}
app=(ROOT/'URLRegistration/main.m').read_text()
assert 'UIApplicationMain(' in app and 'openURL:(NSURL *)url options:' in app
assert all(t not in app for t in ('yu_freezelens_sendURL','_UICreateScreenUIImage','Metal','applicationOpenURL:')),'Registration diagnostic must not capture its own UI or recurse'
assert app.count('notify_post(')==1 and 'notify_post(YU_FREEZELENS_PROBE)' in app
assert 'YU_FREEZELENS_NOTIFY' not in app, 'App must not post a freeze command'
assert 'yu_freezelens_probeMatches' in app and '未回应不等于开关未开启' in app
main=(ROOT/'Hooks/YuFreezeLensMain.xm').read_text()
assert main.count('[YuFreezeLensBroker yu_freezelens_start]')==1
assert 'dispatch_async(dispatch_get_main_queue()' in main and 'com.apple.springboard' in main
assert 'YU_FREEZELENS_CORE_REPLY' in main and '截图' not in main
hook=(ROOT/'Hooks/YuFreezeLensURL.xm').read_text()
assert 'if (*original) return;' in hook and '_dyld_register_func_for_add_image(yu_freezelens_imageAdded)' in hook
assert 'UIApplicationDidFinishLaunchingNotification' in hook and '__atomic_exchange_n' in hook
callback=hook.split('static void yu_freezelens_imageAdded(',1)[1].split('%ctor {',1)[0]
assert 'yu_freezelens_scheduleHookScan();' in callback and 'yu_freezelens_installProductionHooks();' not in callback
assert 'NSClassFromString(' not in callback and 'MSHookMessageEx(' not in callback
assert 'dispatch_after(' not in hook, 'No persistent retry polling'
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
