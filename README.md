# 鱼鱼放大镜 · FreezeLens

Roothide 隐根专用越狱插件。URL 触发一次整屏截图，显示为不可穿透的静态画面，再用可拖动圆镜查看不同位置。**定格的是显示画面，不会暂停 App、后台视频或声音。** 不将截图保存到文件、照片或网络。

## 使用

安装 deb 后重启桌面，并彻底退出、重新打开快捷指令。确保隐根工具允许 SpringBoard 和快捷指令执行进程注入插件。

快捷指令添加两个动作：

1. **URL**：填入 `yufreezelens://freeze`
2. **打开 URL**：打开上一步的 URL

3. 安装时包脚本调用隐根环境的 `uicache -p /Applications/YuFreezeLensRegistration.app` 注册 `yufreezelens`。注册需要该环境提供 uicache；安装脚本失败时不要当成安装完成。覆盖安装后重启桌面，彻底退出重开快捷指令，以刷新旧的“不支持 URL”检查结果。

OneStepX 的“打开链接”可填写同一 URL；它优先使用的 `SpringBoard applicationOpenURL:` 已加入运行时 ABI 守卫的独立拦截。仅对 `yufreezelens` 消耗请求，其他链接仍交还原方法。若要等动作面板收起，可试 `yufreezelens://freeze?delay=0.5`；是否能在具体真机进程注入、延迟后是否恰好截到目标界面仍需验收。

要定格其他 App，须在目标界面通过背面轻点、辅助触控等方式后台运行这个快捷指令。**在快捷指令编辑页面直接点运行，截图会是当时显示的快捷指令页面。** 插件没有桌面图标或设置面板。5.3.3 内置隐藏的轻量 App，仅提供系统 URL 注册，正常触发在调用端或 SpringBoard 就被消耗，不切换前台。若打开诊断页面，只能确认链接已注册且此次没有被前置拦截；不能直接归因于注入开关。5.3.4 会用随机挑战读取 SpringBoard 核心、SpringBoard URL 桥和快捷指令 URL 桥的当前回应，显示已安装入口数量及类是否存在。未收到回应也可能是通知域隔离、进程未运行或旧版本；入口数量只证明已安装，不证明本次调用经过。核心回应不保证截图 API 或锁屏监听就绪。诊断 App 永不发送 freeze、不截取自身画面；仍打开本页时请提供完整页面截图。

- 单指拖动圆镜：查看定格画面的对应位置。
- 双指捏合圆镜：1–6 倍缩放，默认 2.5 倍。
- **镜片圆圈外的触摸会透传到底层界面**，冻结画面仍保持不变，可继续触发 OneStepX 等屏幕手势；圆圈内起手仍归放大镜拖动/捏合。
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
- 轻量 URL 桥与图片 UI 分离，只截获 `yufreezelens`；其他 URL 原样交还原方法。覆盖 UIKit 与 LaunchServices 同步/异步打开路径，以及 OneStepX 使用的 `SpringBoard applicationOpenURL:`（分别适配 void/BOOL 返回 ABI）。明确覆盖 SpringBoard、UIKit、ActionKit 和快捷指令宿主；先验证目标 selector 和基本 ABI。真实 `CFBundleURLTypes` 由隐藏注册组件提供，不伪造 LS 应用对象。
- Darwin notify 使用固定版本状态字，只有受限数值和 freeze/close 两个动作。没有任意文件路径、代码执行或截图传输。通知送达只表示请求已提交，不代表截图成功。
- 圆镜和背景仍来自同一张静态截图；Metal 对上传一次的纹理按需绘制。5.3.2 参考 Glassify 的有符号距离镜面曲线与七采样色散：中心 0.76R 内保持原倍率，外圈柔化折射位移最多 `min(7.5pt, 0.065R)`，外沿最多 4pt 的局部 RGB 色散采用旋转后的采样方向，不画固定彩虹圈。
- 将截图一次性转换为明确的 sRGB、BGRA8 预乘像素后上传 UNORM 纹理；临时 CPU 位图立即释放，不在拖动时重复转换。shader 显式做一次 sRGB 解码和编码；中心不额外提亮、不加白色遮罩。方向性细高光和两段微弱彩色环境反射使深色背景仍保留玻璃边缘；**镜内上下两条白弧线不恢复**。圆形、直径与倍率规则不变，不缩小镜片或底图。
- 单个临时非 key UIWindow 保持冻结画面覆盖普通宿主窗口，层级设为 `UIWindowLevelNormal + 1`，低于更高层级的系统/操作面板；圆镜和右上角关闭按钮接管自身区域，其余触摸透传，方便在镜片开启时继续触发屏幕手势。OneStepX 面板能否覆盖显示还取决于其实际窗口层级，需真机确认。手势若从圆镜圆形区域起手仍由放大镜处理。此为 **iOS 26 Liquid Glass 风格的自定义渲染**，不是在 iOS16 调用 iOS26 原生 UIGlassEffect，也不承诺与系统材质逐像素相同。
- 不重新截图、不读取实时背景、不生成拖动逐帧 CPU 位图、不持续启动渲染计时器。Metal 不可用、转换失败或截图含真实透明像素时保留原图放大和高光倒角，降级时没有 GPU 折射；透明源不叠加第二个半透明图层，避免重复 alpha 合成。
- 锁屏 API 和监听必须可用才允许截图。延迟请求用 generation 取消，关闭后不会旧回调重开。

## 构建与验证

公开仓库通过 GitHub Actions 使用固定 `roothide/theos`、iPhoneOS16.5 SDK，双架构 arm64/arm64e，最低系统 15.0。新增液态玻璃渲染为 `5.3.0`，材质去白雾/减弯曲修正为 `5.3.1`，Glassify 参考材质及截图纹理兼容修正为 `5.3.2`，OneStepX 与快捷指令 URL 入口修正为 `5.3.3`，钩子动态装载/幂等安装和实际回应诊断为 `5.3.4`；`5.3.5` 保持冻结截图与玻璃材质不变，降低窗口层级并让圆镜外触摸透传，方便放大镜打开时继续触发 OneStepX 手势。CI 从 control 的三段语义版本读取并追加构建号，不再固定版本。

CI 直接执行生产 URL 解析/状态字代码回归、提取实际 URL 钩子的 macOS 原生 void/BOOL/转发/ABI 夹具（通知传输用 spy，不是真机注入），10 个基线文件哈希锁定、6 个既有手势方法字节一致性检查，并断言低层级窗口与圆镜外触摸透传；单独检查 Main 原核心启动调用仍执行一次，以及 dyld 回调只合并主队列重扫、不在加载锁中 hook。URL 原生测试模拟类暂不可用→可用、重复安装不递归；诊断 nonce/status/响应由 notify spy 验证，不替代设备通知通信。5.3.2 材质渲染文件整体 SHA 不变。另检查隐藏注册组件 plist 与安装/卸载脚本的模拟 uicache 参数。继续执行玻璃几何/方向映射与七采样材质模型检查；在 macOS CoreGraphics 实际运行提取的生产像素规范化函数，检查 sRGB/P3、预乘/非预乘 alpha、灰度 8/16 位及非对称行序。提取实际嵌入的 MSL 着色器并用 Xcode Metal 2.0 编译和链接；再进行双架构 SDK 语法检查、Theos 编译和 deb 验证：包身份、真实隐根依赖路径、两模块过滤器、Metal/MetalKit 链接、arm64e ptrauth v2、代码页签名哈希及数字 root 所有者。

**编译和离线检查不等于真机验证。** iOS16.1 上 URL 实际执行进程是否允许注入、Darwin 通知域、私有截图 API、横屏方向及系统手势仍需设备测试。DRM/安全内容可能是黑屏，插件不尝试绕过系统保护。

接口证据：iOS16 runtime [LSApplicationWorkspace](https://github.com/qingralf/iOS16-Runtime-Headers/blob/main/Frameworks/CoreServices.framework/LSApplicationWorkspace.h)；异步回调为 NSDictionary/NSError，而非 BOOL，参考 [OpenSwiftUI 类型声明](https://github.com/OpenSwiftUIProject/OpenSwiftUI/blob/32fc2a4b9f28c11540e840ba130b68ef1739305d/Sources/COpenSwiftUI/Shims/CoreServices/Private/LSApplicationWorkspace.h)。

## 材质参考与许可

局部镜面曲线与加权 RGB 采样改编自 [dotdot911/Glassify](https://github.com/dotdot911/Glassify)，参考提交 `a8e52aa9c015502fb68d5f81687698f11df6977d`，Copyright © 2026 Hung Phan，Apache-2.0。源码及 deb 附带完整 [许可证](layout/usr/share/doc/com.yu.freezelens/Glassify-LICENSE) 和 [修改归属说明](layout/usr/share/doc/com.yu.freezelens/Glassify-NOTICE)。本插件没有集成整个 Glassify 框架，也没有其实时 backdrop、内容 portal 或 lift 动画；这是适配，不是逐像素复刻，更不是物理光学模拟。

by 鱼教兽
