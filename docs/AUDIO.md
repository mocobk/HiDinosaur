# 恐龙岛声音设计

[试听 30 个角色的叫声](voices.m4a) · [试听互动音效](effects.m4a) · [四个场景演示](play.mp4) · [测量数据](verification/audio.json)

## 角色

每个角色对应一个独立的 44.1 kHz、16 位单声道 WAV。30 段声音由动物叫声和原工程的音效素材分层设计，属于创作拟音。霸王龙用狮吼叠加低沉咆哮，三角龙采用马鹿的长鸣，翼龙突出鹰叫的高频，迅猛的小型角色加入渡鸦短促的叫声。不同物种分别设定音节长短、发声曲线、共鸣频段和回应声。完整参数见 [voices.py](../tools/audio/voices.py)。

以下录音来自 Wikimedia Commons。源文件页面标为公有领域，原始文件保存在 [tools/audio/raw](../tools/audio/raw)。

| 文件 | 录音和来源 |
| --- | --- |
| lion.ogg | [狮子，Info-farmer](https://commons.wikimedia.org/wiki/File:Lion_raring-sound1TamilNadu178.ogg) |
| elk.ogg | [美洲马鹿，Jim Pisarowicz / National Park Service](https://commons.wikimedia.org/wiki/File:American_Elk_Bugling.ogg) |
| raven.ogg | [渡鸦，Grand Teton National Park / National Park Service](https://commons.wikimedia.org/wiki/File:Common_Raven_Grand_Teton_National_Park.ogg) |
| hawk.ogg | [红肩鵟，G. McGrane](https://commons.wikimedia.org/wiki/File:Red-shouldered_Hawk.ogg) |
| wolf.ogg | [狼嚎，U.S. Fish and Wildlife Service](https://commons.wikimedia.org/wiki/File:Wolf_howls.ogg) |

原工程中的 CC0 素材取自 CaveboyTup 的 [T-rex Calls](https://opengameart.org/content/t-rex-calls)、trazzz123 的 [CC0 Deep Monster Roar](https://opengameart.org/content/cc0-deep-monster-roar)。菜单音乐沿用 OwlishMedia 的 [Happy Clappy Loop](https://opengameart.org/content/happy-clappy-loop)。

## 舞台

[score.py](../tools/audio/score.py) 为 9 个场景各编排了一首 16 小节的原创循环曲，分别使用不同速度、和声、主旋律和打击乐配比。丛林用木琴，海岸用钢鼓音色，冰原用铃音，星夜用玻璃音色。圣诞小镇采用每分钟 116 拍的[铃铛和雪橇铃合奏](../Sources/HiDinosaurCore/Resources/Sounds/bgm-christmas.m4a)。脚本把延迟与混响尾音绕回开头，输出 44.1 kHz 立体声 AAC。

[音频引擎](../Sources/HiDinosaurCore/Audio/RoarAudio.swift) 在换景时交叉淡化。独立音频文件的综合响度约为叫声 −16.8 LUFS、场景曲 −21.5 LUFS。场景音乐通常用 0.32 的线性音量，吼声响起时在 45 毫秒内降到 0.055，最后一段叫声结束后约 620 毫秒恢复。吼声音量上限为 0.74，第二路并发时再乘 0.65，最多同时播放两段。音乐开关独立控制伴奏。

## 互动音效

[effects.py](../tools/audio/effects.py) 使用分频噪声、扫频、共鸣和衰减包络合成 14 组 44.1 kHz 立体声 WAV。试听依次为太阳雨、下雪、烟花、彩虹泡泡、花瓣雨、爱心派对、弹跳、跳舞、转一圈、变大、变小、召唤伙伴、圣诞礼物、拍照。试听中超过 3 秒的片段已节选，应用内会完整播放。

- 雨声由远处的水声、散落在左右声道的雨点组成。风雪用低频风声和稀疏的高音铃声，音量较小。两段分别为 12 秒和 14 秒，与画面同步淡出。
- 烟花每轮三发，升空 0.44 秒后爆开。相邻两发间隔 0.68 秒，第二轮在 2.8 秒后左右对调。弹跳分别在约 0.9 秒和 1.32 秒落地，第二次更轻。
- 环境、动作、快门独立播放，只有换特效才会淡出上一种环境音。触发吼声后，环境声的线性音量从 0.49 降到 0.11，动作声从 0.52 降到 0.16，快门从 0.72 降到 0.43。音效不会占用两路吼声名额。可在玩法里单独关闭「互动音效」。
- 圣诞礼盒和金星分三轮出现，铃声与礼物的下落按 3.09 秒的周期衔接。离开圣诞小镇时一同淡出。
- 快门使用间隔约 87 毫秒的两组机械声，保存成功时播放。倒计时与失败路径保持安静。

## 再生成

使用 Python 3.12、NumPy、SciPy、SoundFile、pyloudnorm 和 ffmpeg。在项目根目录执行下列命令。已有音频资源随源码交付，运行应用无需安装这些工具。

```sh
mkdir -p build docs/verification
python3 tools/audio/voices.py
python3 tools/audio/score.py
python3 tools/audio/effects.py
python3 tools/audio/audit.py
swift run -c release hidinosaur-e2e e2e-output --play-preview
python3 tools/audio/mix_preview.py
```

演示用脚本输入驱动正式舞台渲染，按花田、海岸、草原、圣诞小镇依次展示，每段 5 秒。音轨按场景变化、互动音效和吼声触发时间离线混合。试玩中的换季间隔可选 15、30 或 60 秒。

## 试听顺序

| 起点 | 角色 | 文件 |
| --- | --- | --- |
| 00∶00 | 异特龙 | [roar-allosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-allosaurus.wav) |
| 00∶02 | 阿马加龙 | [roar-amargasaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-amargasaurus.wav) |
| 00∶05 | 甲龙 | [roar-ankylosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-ankylosaurus.wav) |
| 00∶07 | 重爪龙 | [roar-baryonyx.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-baryonyx.wav) |
| 00∶09 | 腕龙 | [roar-brachiosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-brachiosaurus.wav) |
| 00∶13 | 食肉牛龙 | [roar-carnotaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-carnotaurus.wav) |
| 00∶15 | 角鼻龙 | [roar-ceratosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-ceratosaurus.wav) |
| 00∶18 | 美颌龙 | [roar-compsognathus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-compsognathus.wav) |
| 00∶19 | 冠龙 | [roar-corythosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-corythosaurus.wav) |
| 00∶22 | 双脊龙 | [roar-dilophosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-dilophosaurus.wav) |
| 00∶25 | 梁龙 | [roar-diplodocus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-diplodocus.wav) |
| 00∶28 | 龙王龙 | [roar-dracorex.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-dracorex.wav) |
| 00∶30 | 埃德蒙顿甲龙 | [roar-edmontonia.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-edmontonia.wav) |
| 00∶33 | 似鸡龙 | [roar-gallimimus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-gallimimus.wav) |
| 00∶35 | 禽龙 | [roar-iguanodon.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-iguanodon.wav) |
| 00∶38 | 钉状龙 | [roar-kentrosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-kentrosaurus.wav) |
| 00∶40 | 小盗龙 | [roar-microraptor.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-microraptor.wav) |
| 00∶42 | 窃蛋龙 | [roar-oviraptor.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-oviraptor.wav) |
| 00∶44 | 肿头龙 | [roar-pachycephalosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-pachycephalosaurus.wav) |
| 00∶47 | 厚鼻龙 | [roar-pachyrhinosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-pachyrhinosaurus.wav) |
| 00∶49 | 副栉龙 | [roar-parasaurolophus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-parasaurolophus.wav) |
| 00∶52 | 蛇颈龙 | [roar-plesiosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-plesiosaurus.wav) |
| 00∶55 | 翼龙 | [roar-pterodactylus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-pterodactylus.wav) |
| 00∶58 | 棘龙 | [roar-spinosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-spinosaurus.wav) |
| 01∶01 | 剑龙 | [roar-stegosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-stegosaurus.wav) |
| 01∶04 | 戟龙 | [roar-styracosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-styracosaurus.wav) |
| 01∶06 | 镰刀龙 | [roar-therizinosaurus.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-therizinosaurus.wav) |
| 01∶08 | 霸王龙 | [roar-trex.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-trex.wav) |
| 01∶11 | 三角龙 | [roar-triceratops.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-triceratops.wav) |
| 01∶14 | 速龙 | [roar-velociraptor.wav](../Sources/HiDinosaurCore/Resources/Sounds/roar-velociraptor.wav) |
