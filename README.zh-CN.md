<div align="center">
  <img src="docs/media/logo.png" width="112" alt="恐龙岛">
  <h1>HiDinosaur · 恐龙岛</h1>
  <p><strong>你眨眼，霸王龙也眨眼。你一笑，整群恐龙跳起舞。</strong></p>
  <p>用表情和手势演一场 3D 恐龙秀，最多三人同台。</p>
  <p><a href="README.md">English</a> · 简体中文</p>
  <a href="https://github.com/mocobk/HiDinosaur/releases/latest"><img alt="下载 Mac 版" src="https://img.shields.io/badge/下载_Mac_版-13%2B-087F74?style=for-the-badge&logo=apple"></a>
  <a href="#安装与构建"><img alt="在 iPhone 或 iPad 上运行" src="https://img.shields.io/badge/iPhone_%26_iPad-16%2B-254669?style=for-the-badge"></a>
  <p></p>
  <a href="docs/play.mp4"><img src="docs/media/island.gif" width="800" alt="从春日花田跳到夏日海岸，约上伙伴在落日草原和圣诞小镇同台表演"></a>
  <p><a href="docs/play.mp4">看 20 秒有声演示</a> · <a href="docs/gallery.png">认识 30 位搭档</a> · <a href="docs/photos.mp4">看 iPhone 连拍录屏</a></p>
</div>

## 第一次上岛，先接三份礼物

选一只喜欢的恐龙，点 **演示模式 → 三人同台**。打开 **玩法 → 圣诞礼物**，舞台就会变成下雪的小镇。点开第一份礼物，恐龙会蹦起来。第二份让它转一圈，第三份会把小伙伴们都请来跳舞。全程可以不开摄像头。

[![在恐龙岛挑选自己的搭档](docs/media/home.jpg)](docs/home.png)

## 把你的动作借给恐龙

点 **开始互动** 并允许使用摄像头。让脸、肩膀和双手都进入画面，慢慢转头，再试试张嘴。朋友走进画面后，各自控制自己的恐龙，最先入场且仍被追踪的玩家负责触发全场特效。

<p align="center"><img src="docs/media/tracking.gif" width="720" alt="Vision 分析公开视频中的表情和手部动作，驱动霸王龙"></p>

上图是跟踪测试界面，Apple Vision 处理的是[预录的 CC0 视频](NOTICE.md)。首页四季短片使用脚本驱动应用的 3D 舞台，声音经过离线混音。

| 试试这个动作 | 舞台上的变化 |
| --- | --- |
| 在画面左边或右边挥手 | 左边下雨，右边下雪 |
| 张开双手，快速合掌 | 烟花升空 |
| 举起左拳，放下后再举右拳 | 先吹出彩虹泡泡，再召唤四只小恐龙 |
| 保持笑容约 0.7 秒 | 伙伴们跟着音乐跳八拍舞 |
| 一手比 V，一手摊开，举到脸旁 | 戴上圣诞帽，伸手接礼物 |
| 在脸旁单手比 V 一秒 | 三秒倒计时，拍一张合影 |

[![三位玩家和四只来访的小恐龙在圣诞小镇合影](docs/media/hats-group.jpg)](docs/hats-group.png)

## 喊一声「拍照」，留住这一幕

<p align="center">
  <img src="docs/media/phone-playbook.jpg" width="29%" alt="玩法面板">
  <img src="docs/media/phone-christmas.jpg" width="29%" alt="圣诞礼物雨">
  <img src="docs/media/album.gif" width="29%" alt="iPhone 倒计时连拍、照片叠放和相册翻页">
</p>

拖动舞台找角度，双指捏合或用滚轮拉近镜头。说「换场景」在九个地方旅行，说「跳舞」再说「拍照」，就能抓拍舞步。点左下角的照片翻看，也可以从相册重新打开。[完整玩法、普通话口令与动作图解 →](GUIDE.zh-CN.md)

**隐私与权限**　摄像头画面在设备上处理。照片只保存 3D 舞台，Mac 存到 `~/Pictures/HiDinosaur/`，iOS 存到应用文稿，授权后另存一份到系统相册。语音默认开启，首次使用会请求权限。普通话识别优先在本机进行，设备不支持时系统可能将语音发送给 Apple。应用不保存录音。可以拒绝授权或点麦克风关闭语音。

## 安装与构建

**Mac**　[下载 DMG](https://github.com/mocobk/HiDinosaur/releases/latest)，将应用拖入「应用程序」。支持 macOS 13 及以上的 Apple 芯片和 Intel 机型。安装包采用临时签名，未经 Apple 公证，系统可能拦截。也可以在装有 Xcode 16.4 的 Mac 上从源码构建。

```sh
git clone --depth 1 https://github.com/mocobk/HiDinosaur.git
cd HiDinosaur
./Scripts/build_app.sh
open build/HiDinosaur.app
```

**iPhone 和 iPad**　用 Xcode 打开 [HiDinosaurIOS.xcodeproj](iOS/HiDinosaurIOS.xcodeproj)，选择 **HiDinosaurIOS** 和 iOS 16 以上模拟器运行。真机需要选择自己的开发团队和唯一的 Bundle Identifier。未签名 IPA 不能直接安装。

## 拆开恐龙岛看看

[![30 位史前伙伴图鉴](docs/media/gallery.jpg)](docs/gallery.png)

- [SwiftUI](Sources/HiDinosaurAppShared) 在三个平台共享玩法、相册与应用状态。[Vision](Sources/HiDinosaurCore/Tracking) 分析表情和动作，[SceneKit](Sources/HiDinosaurCore/Stage) 实时驱动角色骨骼。
- [30 份可编辑的 Blender 源文件](Art/Blender)、[生成脚本](tools/blender)、带骨骼的 GLB 和 540 帧旋转预览都随仓库提供。运行应用无需安装 Blender。
- 试听 [30 种叫声](docs/voices.m4a)和 [14 种互动音效](docs/effects.m4a)，了解[九首场景音乐的制作过程](docs/AUDIO.md)。
- 在仓库根目录运行 `swift test`。更多复测命令见[测试报告](docs/TEST_REPORT.md)。

[MIT 许可证](LICENSE) · [素材来源与第三方授权](NOTICE.md) · [反馈问题](https://github.com/mocobk/HiDinosaur/issues)
