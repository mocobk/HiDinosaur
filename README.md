<div align="center">
  <img src="docs/media/logo.png" width="112" alt="HiDinosaur">
  <h1>HiDinosaur</h1>
  <p><strong>Blink and your T. rex blinks. Smile and the whole herd dances.</strong></p>
  <p>Turn your face and hands into a 3D puppet show for up to three people.</p>
  <p>English · <a href="README.zh-CN.md">简体中文</a></p>
  <a href="https://github.com/mocobk/HiDinosaur/releases/latest"><img alt="Download for Mac" src="https://img.shields.io/badge/Download_for_Mac-13%2B-087F74?style=for-the-badge&logo=apple"></a>
  <a href="#build"><img alt="Build for iPhone and iPad" src="https://img.shields.io/badge/iPhone_%26_iPad-16%2B-254669?style=for-the-badge"></a>
  <p></p>
  <a href="docs/play.mp4"><img src="docs/media/island.gif" width="800" alt="A T. rex jumps in a meadow, a triceratops dances on the beach and three friends play at sunset before the holiday finale"></a>
  <p><a href="docs/play.mp4">Watch all 20 seconds with sound</a> · <a href="docs/gallery.png">Meet all 30 characters</a> · <a href="docs/photos.mp4">Watch the iPhone demo</a></p>
</div>

## Your first minute on the island

Pick a dinosaur. Choose **演示模式** (Demo) to play without the camera, then **三人同台** to bring two friends onstage. Tap **玩法** (Play) and try **圣诞礼物** (Christmas gifts). Catch three presents for a jump, a spin and a dance party.

[![Character picker with rotating previews](docs/media/home.jpg)](docs/home.png)

The interface is in Simplified Chinese. This guide translates the main controls. The optional voice commands use Mandarin.

## Make it move

Choose **开始互动** (Start) and allow camera access. Keep your face, shoulders and hands in view. Try turning your head slowly, then open your mouth. Each player controls their own character. The first tracked player leads shared effects.

<p align="center"><img src="docs/media/tracking.gif" width="720" alt="Vision maps hand and face landmarks from a prerecorded clip onto the animated T. rex"></p>

*Inside the tracker* · This diagnostic view runs Apple Vision on a [prerecorded CC0 clip](NOTICE.md). The opening montage uses scripted input on the app's 3D stage with an offline audio mix.

| Try this | Watch for |
| --- | --- |
| Wave on the left or right side of the frame | Rain on the left, snow on the right |
| Clap your hands | Fireworks |
| Raise your left fist, then relax and raise your right | Rainbow bubbles, then four little visitors |
| Hold a smile for a moment | An eight-count dance to the scene's music |
| Hold a V sign and an open palm beside your face | Christmas Town, Santa hats and falling presents |
| Hold one V sign by your face for a second | A three-second photo countdown |

[![Three players joined by four visitors in Christmas Town](docs/media/hats-group.jpg)](docs/hats-group.png)

## Take the stage with you

<p align="center">
  <img src="docs/media/phone-playbook.jpg" width="29%" alt="Tap a trick in the play menu">
  <img src="docs/media/phone-christmas.jpg" width="29%" alt="Catch presents in Christmas Town">
  <img src="docs/media/album.gif" width="29%" alt="iPhone photo countdown, stacking prints and album playback">
</p>

Drag to orbit, pinch or scroll to zoom, and tap the scene name to explore nine settings. Say **跳舞** (tiào wǔ, dance) or **拍照** (pāi zhào, take a photo). Tap the stack of prints to flip through your shots. The album button reopens them later.

**Privacy** · Camera tracking runs on the device. Photos contain only the rendered stage. They go to `~/Pictures/HiDinosaur/` on Mac or the app's Documents folder on iOS, with an optional copy in Photos. Voice starts enabled and requests permission. Speech recognition may use Apple servers if on-device recognition is unavailable. The app does not save recordings. Tap the microphone to switch it off or decline permission and play with gestures and buttons.

## Build

[Download the Mac DMG](https://github.com/mocobk/HiDinosaur/releases/latest) and drag HiDinosaur into Applications. The universal build supports Apple silicon and Intel. It is ad-hoc signed and unnotarized, so macOS may block it. To build locally with Xcode 16.4 on a Mac, run the following.

```sh
git clone --depth 1 https://github.com/mocobk/HiDinosaur.git
cd HiDinosaur
./Scripts/build_app.sh
open build/HiDinosaur.app
```

For **iPhone or iPad**, open [HiDinosaurIOS.xcodeproj](iOS/HiDinosaurIOS.xcodeproj) in Xcode. Run the **HiDinosaurIOS** scheme on an iOS 16+ simulator. For a physical device, choose your development team and a unique bundle identifier. The unsigned IPA requires signing.

## Behind the scenes

[![The cast of thirty prehistoric characters](docs/media/gallery.jpg)](docs/gallery.png)

- [SwiftUI](Sources/HiDinosaurAppShared) shares the play menu, album and state across platforms. [Vision tracking](Sources/HiDinosaurCore/Tracking) maps expressions and gestures to [SceneKit](Sources/HiDinosaurCore/Stage).
- [30 editable Blender files](Art/Blender) ship alongside [generation scripts](tools/blender), rigged GLBs and 540 preview frames. All runtime assets are included. You can build without Blender.
- Listen to [30 calls](docs/voices.m4a) and [14 effects](docs/effects.m4a), or explore the [nine scene scores](tools/audio/score.py).
- Run `swift test` from the repository root. See the [test report](docs/TEST_REPORT.md) and [full play guide](GUIDE.zh-CN.md) in Chinese.

[MIT](LICENSE) · [Asset credits and third-party terms](NOTICE.md) · [Report an issue](https://github.com/mocobk/HiDinosaur/issues)
