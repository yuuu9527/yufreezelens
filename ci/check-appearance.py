#!/usr/bin/env python3
"""Pin visual/gesture baselines and assert lens-outside touch passthrough."""
import pathlib,hashlib,re,sys
ROOT=pathlib.Path(__file__).resolve().parents[1]
EXPECTED={'Sources/YuFreezeLensBroker.h': 'c0d752e24383d75557c74e2906fd8bae9c991431a97aebfccd6bb9939a8a1538', 'Sources/YuFreezeLensBroker.m': '52eab8c2d6d18d9bfcd639e3914967bab38d422f8cdc01c811a7f6cde98f4a9a', 'Sources/YuFreezeLensCommand.h': 'cbfb996f87250457f913dd0d284dfe71c962b2268071e026176eba33cd8466e8', 'Sources/YuFreezeLensCommand.m': '0e2b23fa66c8479133c0d372653f988780d8688c93e65caa282ed4a2c730dcd8', 'Sources/YuFreezeLensViewController.h': 'e6d3c037b7afe39588c7dcfd317c9f202674cf87528b240d1b56ef7aa0ed5c69', 'Hooks/YuFreezeLensMain.xm': '4547f807addf280ae32add010027ea55af5e9f78fee82338683c84b69c4a8fe2', 'Hooks/YuFreezeLensURL.xm': 'cb2ffa152f475dfc23e7b30458a7506972ea954942cbde72f4026392cdf65f03', 'YuFreezeLens.plist': '22957c2b6df0a9dd9c7deba18639321701aadf1e6452b86d9be434e48c7f454f', 'YuFreezeLensURL.plist': '7b88718a1cf30e3023f0430d1481f0a35466cd9580cf0f9e444ac7071e303e7f', 'YuFreezeLensBuild.mk': '10c2b10df07085949c3001989a27417859db48e1095f5810324b84e352319a51', 'build.sh': 'b41e1866a2eae3bdfa309c64d6e9566f92fcb16c113dd07e54b0bba37366dd7e', 'tweak.json': 'a3af9fc1b1b7dcdbc8c06af2f818d31565f73af52bb41137d8db2e3bbb94dca9', 'ci/test-command.m': '1fb4bac2baec4c3e5b0b9c1baaa405ad6e39755c924cb100e806b5a8ed185f2c'}
# Filled from the delivered 5.2.0-3 sources, not from the modified working tree.
# 5.3.3 intentionally repairs these two URL-entry files; check-url-entry.py and
# the extracted native hook fixture validate them separately. Do not re-pin the core.
# 5.3.3 repairs URL entry; 5.3.4 adds read-only core liveness telemetry.
# 5.3.5 pins the new z-order and lens-outside touch routing below.
for relative in ('Hooks/YuFreezeLensURL.xm', 'YuFreezeLensURL.plist', 'Hooks/YuFreezeLensMain.xm'):
 EXPECTED.pop(relative)


def check():
 for relative,digest in EXPECTED.items():
  assert hashlib.sha256((ROOT/relative).read_bytes()).hexdigest()==digest,relative+' changed outside appearance scope'
 ui=(ROOT/'Sources/YuFreezeLensViewController.m').read_text()
 broker=(ROOT/'Sources/YuFreezeLensBroker.m').read_text()
 assert 'window.windowLevel = UIWindowLevelNormal + 1.0;' in broker
 assert 'window.accessibilityViewIsModal = NO;' in broker
 assert '@interface YuFreezeLensPassthroughView : UIView' in ui
 assert 'hypot(lensPoint.x - CGRectGetMidX(lens.bounds)' in ui
 assert 'return insideLens || insideClose;' in ui
 assert 'self.view.accessibilityViewIsModal = NO;' in ui
 assert 'self.view.userInteractionEnabled = YES;' in ui
 assert 'self.rainbow' not in ui and 'colorWithRed:' not in ui
 assert 'YuFreezeLensGlassView' in ui and 'yu_freezelens_glassBevel' in ui
 assert 'yu_freezelens_updateForBounds:b center:self.sampleCenter zoom:z diameter:self.effectiveDiameter' in ui
 assert 'frame = CGRectMake(half - (self.lens.center.x - CGRectGetMinX(b)) * z,' in ui
 assert 'half - (self.lens.center.y - CGRectGetMinY(b)) * z,' in ui
 assert 'self.lens.layer.shadowPath' in ui and 'self.lensContent.clipsToBounds = YES' in ui
 assert 'yu_freezelens_releaseResources' in ui
 assert 'yu_freezelens_topReflection' not in ui and 'yu_freezelens_bottomReflection' not in ui
 assert 'bezierPathWithArcCenter:' not in ui, 'No decorative white arcs'
 assert '_requestedDiameter = requested > 0.0 ? yu_freezelens_Clamp(requested, 140.0, 420.0) : 230.0;' in ui
 assert 'self.effectiveDiameter = MIN(self.requestedDiameter, available);' in ui
 assert '_zoom = yu_freezelens_Clamp(yu_freezelens_Number(zoom, 2.0), 1.0, 6.0);' in ui
 for name,digest in GESTURES.items():
  needle='- ('+name
  start=ui.index(needle)
  end=ui.index('\n}',start)+2
  assert hashlib.sha256(ui[start:end].encode()).hexdigest()==digest,'Existing gesture changed: '+name
 print('Visual/gesture invariants: '+str(len(EXPECTED))+' pinned files, '+str(len(GESTURES))+' unchanged gesture methods, and lens-outside passthrough')

GESTURES={'void)yu_freezelens_panLens:': 'f2b8f66f2c1ce65ae3a0b9adbf7c083d9ddc9335aa6aac5d9f2b6e613708e4b6', 'void)yu_freezelens_pinchLens:': '33ca9db8d6c51ccb029cbd315ca4b0fd2cb819b107dddba4e6221b9774d992b4', 'void)yu_freezelens_setLensZoom:': 'e3ce691d79f24f86dffe296c8bc7de7b5403e309e5920d147b81d9fab8bb0275', 'void)yu_freezelens_clampAndRememberCenter': '58c7b4fe5cc0eb0b46b8595a39fa9f3d7673011dffd861bed21e3ea0892e758d', 'BOOL)gestureRecognizer:': '41967ae3bea8f9c84c175227856dd45e1656320ecb4971678cda01dd139af1c4', 'void)yu_freezelens_doubleTapLens:': 'ea90b0c19e54af8d92faaa90805cbe3fe779f76f92c4937b755749ef120704f3'}
if __name__=='__main__':check()
