# 鱼鱼放大镜 · FreezeLens

Roothide 隐根专用越狱插件。URL 触发一次整屏截图，显示为不可穿透的静态画面，再用可拖动圆镜查看不同位置。**定格的是显示画面，不会暂停 App、后台视频或声音。** 不将截图保存到文件、照片或网络。

## 使用

安装 deb 后重启桌面，并彻底退出、重新打开快捷指令。确保隐根工具允许 SpringBoard 和快捷指令执行进程注入插件。

快捷指令添加两个动作：

1. **URL**：填入 `yufreezelens://freeze`
2. **打开 URL**：打开上一步的 URL

要定格其他 App，须在目标界面通过背面轻点、辅助触控等方式后台运行这个快捷指令。**在快捷指令编辑页面直接点运行，截图会是当时显示的快捷指令页面。** 新插件没有图标或设置面板，也不注册一个会抢占前台的空白跳转 App。

- 单指拖动圆镜：查看定格画面的对应位置。
- 双指捏合圆镜：1–6 倍缩放，默认 2.5 倍。
- 点右上角 ×，或双击圆镜：关闭。
- 已打开时再次触发 freeze 保留第一次定格，不截取自己的镜片。
- 锁屏、熄屏、旋转、尺寸变化、内存告警时关闭并释放截图。

URL 示例：

```text
yufreezelens://freeze
yufreezelens://freeze?zoom=3&size=250
yufreezelens://freeze?zoom=2.5&size=230&x=0.5&y=0.5&delay=0.5
yufreezelens://close
```

`size` 为镜片直径，140–420 pt，并受屏幕宽度限制；`x/y` 为初始中心归一化位置（0–1）；`delay` 为可选截图等待（0–2 秒，0.1 秒步进，默认 0）。需要让触发菜单先消失时再加 delay，等待期间仍会播放视频。参数错、重复或未知时拒绝，不启动别的 App。

## 实现

- 截图/圆镜服务仅注入 SpringBoard。使用可选 `_UICreateScreenUIImage` 获取合成显示，而不是渲染 SpringBoard 自己的视图；接口缺失、失败或截图方向比例不符时不创建遮挡窗口。
- 轻量 URL 桥与图片 UI 分离，只截获 `yufreezelens`；其他 URL 原样交还原方法。覆盖 UIKit 与 LaunchServices 同步/异步打开路径，先验证目标 selector 和基本 ABI。
- Darwin notify 使用固定版本状态字，只有受限数值和 freeze/close 两个动作。没有任意文件路径、代码执行或截图传输。通知送达只表示请求已提交，不代表截图成功。
- 圆镜和背景共享同一张静态图片；拖动/捏合只更新几何，不重复截图、不生成逐帧位图、不使用实时背景模糊。
- 单个临时非 key UIWindow，镜外触摸阻断；玻璃彩边、细高光和阴影，不宣称等同参考照片的真实光学折射效果。
- 锁屏 API 和监听必须可用才允许截图。延迟请求用 generation 取消，关闭后不会旧回调重开。

## 构建与验证

公开仓库通过 GitHub Actions 使用固定 `roothide/theos`、iPhoneOS16.5 SDK，双架构 arm64/arm64e，最低系统 15.0。包版本为 `5.2.0-<run_number>`。

CI 直接执行生产 URL 解析/状态字代码回归，再进行双架构 SDK 语法检查、Theos 编译和 deb 验证：包身份、真实隐根依赖路径、两模块过滤器、arm64e ptrauth v2、代码页签名哈希及数字 root 所有者。

**编译和离线检查不等于真机验证。** iOS16.1 上 URL 实际执行进程是否允许注入、Darwin 通知域、私有截图 API、横屏方向及系统手势仍需设备测试。DRM/安全内容可能是黑屏，插件不尝试绕过系统保护。

接口证据：iOS16 runtime [LSApplicationWorkspace](https://github.com/qingralf/iOS16-Runtime-Headers/blob/main/Frameworks/CoreServices.framework/LSApplicationWorkspace.h)；异步回调为 NSDictionary/NSError，而非 BOOL，参考 [OpenSwiftUI 类型声明](https://github.com/OpenSwiftUIProject/OpenSwiftUI/blob/32fc2a4b9f28c11540e840ba130b68ef1739305d/Sources/COpenSwiftUI/Shims/CoreServices/Private/LSApplicationWorkspace.h)。

by 鱼教兽
