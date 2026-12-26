# HiDinosaur 2.4 验收记录

2026 年 12 月 19 日在 Apple M4 Pro、macOS 15.5、Xcode 16.4、Blender 5.3.1 上完成。移动端使用 iOS 18.6 的 iPhone 16 Pro 与 iPad Pro 11 英寸 M4 模拟器。下表为最终验收结果，复测记录见下文。测试未开启物理摄像头或麦克风，语音测试从系统听写返回的文字开始模拟。

| 范围 | 结果 | 检查内容 |
| --- | ---: | --- |
| [Swift 单元及回归测试](verification/swift-test.txt) | 95/95 | 普通话口令、转屏与镜像、表情与姿态平滑、摄像头帧回调、模型解析、追踪、换景和角色绑定 |
| [核心端到端](verification/e2e-report.json) | 101/101 | 30 个角色依次选中、头部响应与离屏出图，单人和多人进出、遮挡与抖动、挥手、音效触发、预览坐标和权限状态 |
| [打包后的 Mac 应用](verification/autotest-report.json) | 38/38 | 启动、预览、选择、换角、三人同台、换景、旋转缩放、3 秒倒计时存图、脚本化权限拒绝和帧率采样 |
| [iPhone 应用](verification/ios-autotest-iphone-report.json) · [iPad 应用](verification/ios-autotest-ipad-report.json) | 各 38/38 | 在模拟器启动实际应用，脚本驱动交互、照片写入应用文稿和异常路径 |
| [XCUITest](verification/ios-uitest-report.json) | 各 8/8 | 语音默认开启与切换、横竖屏提示居中、右拳识别、轻点隐藏与 3 秒超时、真实界面点击与滑动，图鉴末项、循环到首项、三人演示、切景、放大、复位、返回、玩法面板、召唤伙伴、烟花、下雪、圣诞礼物、四季开关、四个方向的旋转请求以及连拍、卡片预览、左右翻页和相册重开 |
| [iOS 适配汇总](verification/ios-e2e-report.json) | 31 通过，3 未运行 | 含布局、资源和上述模拟器结果检查，存在重复覆盖，不作累加 |
| [Blender 资源审计](asset-audit.json) | 30/30 | 沿用 2.3 未变更的模型与审计结果，逐个重开 .blend，验证 UV、内嵌贴图、骨骼、导出网格、立绘和 540 张转动预览 |

**未运行的三项**为 iPhone / iPad 真机安装与触控、真实摄像头与系统权限弹窗、签名 IPA 的安装验证。照片测试使用本地测试目录或模拟器文稿目录，未写入个人相册。Mac 在 Apple 芯片上运行测试，验证了 Intel 架构存在，未在 Intel 硬件上运行。

## 2.4 语音、摄像头与移动端交互

- **语音默认开启** 在打包后的 Mac 应用和两台 iOS 模拟器上运行 P16 至 P18。进入舞台后听取口令，先注入「跳」，再注入「跳舞」，验证[舞台反馈](voice-dance.png)。注入「不要拍照」不启动倒计时。「帮我拍张照」的中间结果和最终结果只生成一张照片。打开玩法时暂停，关闭语音后不执行，重新开启后可触发烟花，退场后停止。
- **口令覆盖** 单元测试逐一解析 15 个玩法的名称和 27 个动作图示的名称，逐个将 15 个玩法交给舞台执行。另验证了无人入镜时举手、切换视角、回正、拆礼物以及取消尚未执行的口令。测试输入是模拟听写文本，未测真人口音、噪声、麦克风采集或系统语音识别服务。
- **画中画与手势** 预览和帧输出都使用当前窗口方向。前后摄像头采用同一个配置，预览镜像，输出给 Vision 的像素不镜像，关键点只翻转一次。单元测试验证四种朝向、不同帧比例的裁切映射、左右拳效果。应用 P14 和 P15 检查[左拳](recognized.png)和[右拳](right-fist.png)。模拟器在竖屏、两种横屏之间连续旋转，检查相机方向值和[右拳图示](ipad-landscape.png)。模拟测试不能确认物理镜头输出及实际画面是否对齐。
- **居中和轻点隐藏** 在 iPhone、iPad 的竖屏、左横屏和右横屏上检查[提示区域](phone-centered.png)与窗口的水平中心偏差不超过 3 点。轻点舞台唤醒按钮，切换麦克风后控件仍在，再点舞台立即隐藏。重新唤醒后静置 3.46 秒，确认按钮自动收起。

## 圣诞互动与沉浸视口

- **圣诞帽** 从模型的眼部间距、头骨和眼睛高度计算帽檐定位。角、颈盾、头冠和羽毛另外调整，三角龙与厚鼻龙的帽尖朝前折。逐个检查 30 只恐龙在两组转头、俯仰、歪头、张嘴和侧倾组合下的头骨与帽子相对变换，并渲染了[正面](hats-front.jpg)、[侧面](hats-side.jpg)、[低头转侧](hats-tilt.jpg)共 90 个画面，抽查帽檐与角冠交界。P13 检查换景后摘帽和[三名玩家加四只访客](hats-group.png)全部戴帽。有限姿势检查无法穷举所有角度和动作组合。
- **礼盒** S18 到 S20 检查张掌接取、握拳不触发、手不动不重复领取、暂停时无法领取、三档奖励、换景清空。单元测试检查三种宽高比、礼盒打开后消失并补发。复核横屏截图时发现礼盒会挡住访客，已让礼盒在宽屏时下移并缩小。[弹跳](catch.png) · [四位访客共舞](gift-party.png) · [手机模拟器](phone-party.png)
- **隐藏与唤醒** U4b 向本应用窗口派发鼠标移动事件，验证进入时隐藏、移动后出现、静置后再次隐藏。XCUITest 在 iPhone 和 iPad 模拟器上检查首次进入、轻点唤醒、延时隐藏和三次领奖。拍照测试从视口边缘唤醒，避免点击正在飞入左下角的照片。[无操作栏](immersive.png) · [唤醒后](controls.png)
- **识别回显** P14 通过脚本化摄像头连续发送 30 帧左拳，检查 [实时动作与提示](recognized.png) 同步、手势消退后去除动作卡片。U4c 单独渲染 [27 个动作图示](motions.png)，逐一对比渲染结果。另以单元测试检查左右拳、双手组合、保持进度、微笑与中断输入。截图中标注「模拟输入」的框只在自动测试时显示合成关键点，正常摄像头模式在该处显示本机预览。

## 既有功能回归

- **动作** 逐个加载 30 个角色，检查抬手高度、横向摆幅与下颌角度。短臂、四足、翼和鳍分别取肩部到末端的方向，短臂在高举时沿臂长方向伸展。截图复核后修正了爪子被脸部挡住、变大时头顶出画的问题。可对照[向内挥手](wave-in.png)与[向外挥手](wave-out.png)。
- **动作触发** 核心 S1 至 S17 覆盖左右拳、不同手型组合、挥手、合掌、交叉时掌心短暂丢失、表情、弹跳和舞蹈、举手转身、换季和恢复舞台。S9 模拟肩部抖动与短暂偏转，镜头转角均为 0。持续转身时转动 1.419 弧度，放手后减速停在 1.529 弧度。单元测试另用左右各 9.25% 的肩宽收缩和手腕点代替掌心，验证较小转身可触发。合成输入通过不代表真实环境的识别率。
- **连拍与相册** Mac 与两台模拟器分别运行 P1 至 P14。应用以合成指尖构造 V 手势并经过真实手部分析、倒计时、舞台渲染和 PNG 写入。检查两张照片各自保存、快门启动次数、点开旧照片、前后翻页、停留和卡片消失后仍能浏览。另用 XCUITest 实际点按、滑动、关闭与立即重开。回归修复了 Mac 上目录枚举与保存路径不同导致的选图错误，以及 iPhone 上关闭时动画对下一次点击的影响。
- **圣诞小镇** S17 验证一手比 V 配合另一手张开后切换圣诞小镇，检查礼盒节点和切换场景后的清理。P12 验证应用包内背景音乐与铃声同时播放，换景后礼物和铃声停止。另用 XCUITest 从玩法进入并截图。
- **音频** 对 30 个叫声、9 首场景音乐及 14 个互动音效进行[离线解码和测量](verification/audio.json)，53 份内容的摘要均不同，峰值均小于满刻度。另有菜单音乐。用 AVAudioPlayer 测试伴奏衰减、跨曲保持衰减、吼叫结束后恢复、环境声替换、快门与动作声并存以及清场。未测物理扬声器的声压和音色。
- **演示** 沿用 2.3 的 [20 秒预览](play.mp4) 用脚本化动作驱动实际舞台离屏渲染，共 600 帧。音频依据播放调度事件离线混合。2.3 的[连拍回看](photos.mp4) 取自 iPhone 模拟器运行 XCUITest 的录屏，模拟器录屏不含系统音频，视频中的两次快门声根据闪光时刻用包内 WAV 补入。另有一份 20 秒的真实视频输入测试，方法见下节。

## 复测记录

- 首轮口令覆盖检查发现「快速合掌」的「快」被当成请求前缀。现在先匹配完整名称，再处理前缀，同时回归「请快速合掌」「快点拍照」。
- iPhone 首轮界面测试从横屏转回竖屏后立即发出点击，事件执行用时超过 5 秒，检查时按钮已自动收起。脚本改为转屏后等待 0.85 秒再定位，产品自动隐藏时间仍为 3 秒。
- iOS 适配检查 B2 发现 SDK 的采集方向枚举能接收无效原始值。现在只接收 1 至 4，额外对 -1、0、5 测试竖屏回退。运行中的窗口暂时报告未知方向时保留原先朝向。
- Mac 有一轮在初始采样时控件已经显示，窗口截图显示缩放为 0.81 倍，U4b 与 U7 未通过。真实窗口会接收鼠标与滚轮事件，这一轮没有记录到具体的事件来源。保持应用二进制和测试断言不变，重新启动完整测试。上表采用重新运行的结果。
- iPhone 本轮执行记录显示 8 项通过、0 项失败。Xcode 在测试结束后写入本地 .xcresult 时提示活动日志导入失败。两台模拟器的控制台记录和独立导出的各 21 张截图均已核对，详见[用例用时和截图摘要](verification/ios-ui-runs.txt)。

## 识别与渲染

- **连续视频** 使用工程自带的 CC0 手语视频，按 30 fps 解码 20 秒，全部 600 帧送入 Vision，经过表情提取、动作映射、平滑与舞台渲染。输出 MP4 经 ffprobe 核对为 1280 × 720、600 帧。600 帧检出人脸，519 帧检出手。检出数量只描述这段素材，不代表识别准确率。片段中偏航估计保持为 0，另用侧脸照片验证镜像方向，再用合成输入逐个验证 30 个角色转头。详见[视频输入统计](verification/video.json)和核心报告 G1、G1b、G2、C10。
- **性能采样** 在打包后的 Mac 应用中，通过 SceneKit 绘制回调采样三人模拟舞台。3.99 秒内记录 474 次渲染完成回调，平均每秒 118.5 次，回调间隔 P95 为 9.44 ms。动作更新定时器目标为 60 Hz，渲染回调次数不能等同于不同姿态的数量。指标来自 U15 单次短时运行，不包含实时摄像头推理开销，不能外推到移动设备或长时间运行。视频测试按源时间戳离线处理，不用于测帧率。
- **素材核对** 每个 GLB 的顶点数为 21,407 至 38,843，三角形为 40,072 至 72,360，骨骼均为 16 根。30 组几何摘要、30 组皮肤纹理摘要分别唯一。逐个比对了源文件内嵌贴图、外置 PNG 和 GLB 中的图像字节。
- **安装包核对** DMG 通过 hdiutil 校验并只读挂载，包内应用与实测应用逐文件一致，codesign 严格校验通过，包含 arm64 和 x86_64。未签名设备 IPA 通过压缩包完整性检查。Mac 和 iOS 包内的 604 个 ModelsHD 文件与 54 个音频文件与项目资源逐字节相同。

## 界面证据

[圣诞礼物](christmas.png) · [iPhone 圣诞小镇](phone-christmas.png) · [iPhone 沉浸视口](phone-immersive.png) · [iPad 圣诞小镇](ipad-christmas.png) · [叠放照片](photo-stack.png) · [iPhone 连拍](phone-stack.png) · [相册预览](album.png) · [七只同台](festival.png) · [Mac 玩法](playbook.png) · [iPhone 玩法](phone-playbook.png) · [Mac 选角](home.png) · [Mac 三人舞台](group.png) · [iPhone 选角](iphone.png) · [iPad 同台](ipad.png) · [全角色图鉴](gallery.png)

[verification](verification) 保存本次运行的用例结果，已简化本地绝对路径。自动化原始日志、各角色舞台截帧和旋转截图保留在工作区的 e2e-output、autotest-output 和 ios-e2e-output 目录，未随安装包分发。

## 复测

在项目根目录执行。Mac 的窗口渲染采样需要前台可见窗口。没有可见桌面时可在启动命令末尾追加 `--offscreen`，运行独立的三人离屏渲染采样。带有自动测试参数的应用会使用脚本化摄像头和模拟听写。

```sh
swift test -c release
swift run -c release hidinosaur-e2e ./e2e-output
swift run -c release hidinosaur-e2e ./e2e-output/hat-check --hat-sheet
./Scripts/build_app.sh
open -n -W build/HiDinosaur.app --args --autotest "$PWD/autotest-output"
hdiutil verify dist/HiDinosaur-2.4.0.dmg
codesign --verify --deep --strict build/HiDinosaur.app
/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python-exit-code 1 --python tools/blender/audit.py
```

iOS 模拟器脚本接收本地两台模拟器的 UDID，依次构建、安装、运行应用检查和 XCUITest，最后生成汇总报告。

```sh
xcrun simctl list devices available
./Scripts/simulator_test.sh "$PHONE" "$PAD"
./Scripts/build_ios_ipa.sh
unzip -tq dist/HiDinosaur-2.4.0-ios-unsigned.ipa
```

以下命令需要 ffmpeg。视频测试工具绘制自己的诊断界面，用于检查识别和动作映射。应用的实际界面见上方截图。

```sh
mkdir -p e2e-output
swift run -c release hidinosaur-demo --video Tests/Fixtures/sign-language-cc0.webm \
  --seconds 20 --fps 30 --out e2e-output/vision-video-24.mp4 --stats e2e-output/video.json
ffprobe -loglevel error -show_entries stream=nb_frames,duration,width,height e2e-output/vision-video-24.mp4
```
