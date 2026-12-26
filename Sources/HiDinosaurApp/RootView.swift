import SwiftUI
import AppKit
import AVFoundation
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif

struct RootView: View {
    @ObservedObject var model: AppViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            switch model.mode {
            case .selecting:
                Island(model: model)
                    .transition(.opacity)
            case .interacting:
                InteractionView(model: model)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 980, minHeight: 660)
        .animation(.easeInOut(duration: 0.25), value: model.mode)
        .background(GeometryReader { metrics in
            Color.clear.onChange(of: metrics.size) { value in
                model.controller.stage.setViewportAspect(value.width / max(1,value.height))
            }.onAppear { model.controller.stage.setViewportAspect(metrics.size.width / max(1,metrics.size.height)) }
        })
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of:scenePhase) { phase in
            if phase == .background { model.setVoicePaused(true) }
            if phase == .active { model.setVoicePaused(false) }
        }
    }
}

// MARK: - Interaction

struct InteractionView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
        ZStack {
            StageView(scene: model.controller.stage.scene,
                      pointOfView: model.controller.stage.cameraNode,
                      onMagnify: { factor in
                          guard factor != 0 else { return }
                          model.zoom(by: Float(1 + factor))
                      },
                      onScroll: { delta in
                          guard delta != 0 else { return }
                          model.zoom(by: Float(1 + delta * 0.004))
                      },
                      onActivity: { model.revealControls() },
                      onTap: { model.tapStage($0) },
                      onDrag: { dx, dy in
                          model.rotateStage(dx: dx, dy: dy)
                      })
                .ignoresSafeArea()

            VStack {
                if model.controlsVisible { topBar.transition(.opacity) }
                Spacer()
                hintBar
            }
            .padding(.horizontal, 16)

            // 3-2-1 shutter countdown, dead centre of the viewport.
            if let count = model.photoCountdown {
                Text("\(count)")
                    .font(.system(size: 120, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 10)
                    .padding(30)
                    .background(.black.opacity(0.25), in: Circle())
                    .transition(.scale.combined(with: .opacity))
                    .id(count)   // re-triggers the pop animation each second
            }

            // Saved-photo toast.
            if let saved = model.photoSavedHint {
                Text(saved)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(radius: 6)
                    .frame(maxHeight:.infinity,alignment:.bottom)
                    .padding(.bottom, 72)
            }
        }
        .overlay(alignment: .leading) {
            // Zoom rail: vertically centred on the left viewport edge, out of the
            // dinosaur's way.
            if model.controlsVisible {
                zoomRail
                    .frame(maxHeight:.infinity,alignment:.center)
                    .padding(.leading,17)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            cameraPreviewCorner
        }
        .animation(.easeInOut(duration:0.19),value:model.controlsVisible)
        .onExitCommand {
            if model.albumOpen { model.closeAlbum() }
            else if model.showPlaybook { model.showPlaybook = false }
            else { model.back() }
        }
        .overlay { PhotoTray(model:model) }
        .overlay { Playbook(model:model) }
        .overlay { PhotoAlbum(model:model) }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                if model.albumOpen { model.closeAlbum() }
                else if model.showPlaybook { model.showPlaybook = false }
                else { model.back() }
            } label: {
                Label("返回选择", systemImage: "chevron.left")
                    .foregroundStyle(.white).padding(.horizontal, 17).frame(height: 44)
                    .background(Color.jungle, in: Capsule())
            }

            HStack(spacing: 14) {
                Text(model.species?.nameZh ?? "").font(.system(size: 18, weight: .heavy))
                Divider().frame(height: 18)
                Button { model.controller.cycleBackground() } label: {
                    Label(model.backgroundName ?? "切换场景", systemImage: "photo.on.rectangle")
                }.help("切换场景")
            }
            .padding(.horizontal, 18).frame(height: 44)
            .background(.white.opacity(0.94), in: Capsule())

            PlayButton(model:model)
            AlbumButton(model:model)
            VoiceButton(model:model)
            Spacer()

            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 13) {
                        Toggle("演示模式",isOn: Binding(get: { model.useSimulatedInput },set: model.setSimulatedInput))
                            .toggleStyle(.switch).tint(Color.jungle)
                        Divider().frame(height: 18)
                        if model.useSimulatedInput {
                            Button { model.groupDemo.toggle() } label: {
                                Label(model.groupDemo ? "单人演示" : "三人同台",systemImage: model.groupDemo ? "person.fill" : "person.3.fill")
                            }
                        } else {
                            Menu {
                                if model.cameraDevices.isEmpty { Text("未检测到摄像头") }
                                ForEach(model.cameraDevices) { device in
                                    Button { model.selectDevice(device.id) } label: {
                                        Text(device.name)
                                        if model.selectedDeviceID == device.id { Image(systemName: "checkmark") }
                                    }
                                }
                                Divider()
                                Button("重新检测摄像头") { model.refreshCameraDevices() }
                            } label: { Label("摄像头",systemImage: "video.fill") }
                            .menuStyle(.borderlessButton).fixedSize()
                        }
                    }.padding(.horizontal, 17).frame(height: 44)
                     .background(.white.opacity(0.94),in: Capsule())

                    Button { model.takePhoto() } label: {
                        Label(model.photoCountdown == nil ? "拍照" : "拍摄中",systemImage: model.photoCountdown == nil ? "camera.fill" : "timer")
                            .padding(.horizontal,19).frame(height: 44)
                            .background(Color.mango,in: Capsule())
                    }
                    .disabled(model.photoCountdown != nil)
                    .help("倒计时 3 秒后保存到图片文件夹")
                }
                HStack(spacing: 14) {
                    Label(model.faceVisible ? "面部已识别" : "等待面部",systemImage: "face.smiling")
                    Label("\(model.handCount)",systemImage: "hand.raised.fill")
                    Label("\(min(model.trackedPersonCount,3)) / 3",systemImage: "person.2.fill")
                    if let latency = model.latencyMs {
                        Label(String(format: "%.0f ms",latency),systemImage: "bolt.fill")
                    }
                }
                .font(.system(size: 12,weight: .semibold,design: .rounded))
                .foregroundStyle(.white).padding(.horizontal,14).frame(height: 30)
                .background(Color.dinoInk.opacity(0.78),in: Capsule())

                if model.slotSummary.count > 1 {
                    Text(model.slotSummary.joined(separator: "   "))
                        .font(.caption.bold()).padding(.vertical,7).padding(.horizontal,12)
                        .background(.white.opacity(0.9),in: Capsule())
                }
            }
        }
        .foregroundStyle(Color.dinoInk)
        .buttonStyle(SpringPress())
        .font(.system(size: 14,weight: .bold))
        .shadow(color: Color.dinoInk.opacity(0.14), radius: 6,y: 3)
        .padding(.top,17)
    }

    /// Status hint bar pinned to the very bottom of the viewport (5 px above the edge).
    private var hintBar: some View {
        VStack(spacing: 6) {
            if let hint = model.stageHint {
                HStack(spacing: 10) {
                    if model.listening {
                        Image(systemName:"mic.fill").foregroundStyle(Color.jungle)
                            .accessibilityLabel("正在聆听")
                    }
                    if let cue = model.hintCue, model.voiceNotice == nil {
                        MotionIcon(cue,height:29).padding(.horizontal,6).padding(.vertical,2)
                            .background(Color.dinoInk,in:RoundedRectangle(cornerRadius:10))
                    } else if !model.listening {
                        Image(systemName: model.useSimulatedInput || model.faceVisible ? "sparkles" : "exclamationmark.triangle")
                    }
                    Text(hint)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    if !model.useSimulatedInput && model.controlsVisible {
                        switch model.cameraState {
                        case .permissionDenied, .permissionRestricted:
                            Button("打开系统设置") { model.openPrivacySettings() }
                                .buttonStyle(.bordered)
                            Button("重试") { model.retryCamera() }
                                .buttonStyle(.bordered)
                        case .unavailable, .failed:
                            Button("重试") { model.retryCamera() }
                                .buttonStyle(.bordered)
                        default:
                            EmptyView()
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: model.useSimulatedInput ? 362 : 490)
            }
        }
        .padding(.bottom, 16)
    }

    /// Vertical zoom rail on the left viewport edge.
    private var zoomRail: some View {
        VStack(spacing: 10) {
            Button { model.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(SpringPress()).help("放大")
            VerticalSlider(value: Binding(
                get: { Double(model.zoomScale) },
                set: { model.setZoom(Float($0)) }
            ), range: 0.5...3.0)
                .frame(height: 132)
            Button { model.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(SpringPress()).help("缩小")
            Button("重置") { model.zoomReset() }
                .buttonStyle(SpringPress()).font(.callout.bold()).foregroundStyle(Color.jungle)
            Text(String(format: "%.2f×", model.zoomScale))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .buttonStyle(SpringPress()).font(.system(size: 17, weight: .bold))
        .background(.white.opacity(0.93),in: Capsule())
        .foregroundStyle(Color.dinoInk).shadow(color: .dinoInk.opacity(0.18),radius: 6,y: 3)
    }

    @ViewBuilder
    private var cameraPreviewCorner: some View {
        if !model.useSimulatedInput && model.cameraState == .running {
            VStack(spacing:7) {
                MotionBadge(model:model,width:200)
                Group {
                    if let session = (model.controller.cameraSource as? CameraTrackingSource)?.session {
                        CameraPreviewView(session:session,overlay:model.previewOverlay)
                    } else if model.controller.cameraSource is ScriptedCameraSource {
                        ScriptedPreview(model:model)
                    }
                }
                .frame(width:200,height:150)
                .overlay(RoundedRectangle(cornerRadius:12).stroke(.white.opacity(0.66),lineWidth:1.5))
                .shadow(radius:6)
            }
            .padding(.trailing,12).padding(.bottom,47)
            .allowsHitTesting(false)
        }
    }
}

/// Minimal vertical slider (the horizontal `Slider` rotated by `rotationEffect` keeps its
/// horizontal hit-test frame on macOS, so dragging feels broken; this one is drag-native).
struct VerticalSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var height: CGFloat = 132

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let h = max(geo.size.height, 1)
            let trackHeight = h - 18   // room for the knob at both ends
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color(nsColor: .quaternaryLabelColor))
                    .frame(width: 6, height: trackHeight)
                Capsule()
                    .fill(Color.jungle)
                    .frame(width: 6, height: trackHeight * CGFloat(fraction))

                Circle()
                    .fill(Color.white)
                    .shadow(radius: 2)
                    .frame(width: 16, height: 16)
                    .shadow(color: Color.dinoInk.opacity(0.32),radius: 3)
                    .offset(y: 8 - trackHeight * CGFloat(fraction))
            }
            .frame(width: geo.size.width, height: h)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let fromBottom = h - 9 - min(max(g.location.y, 0), h)
                        let frac = min(max(fromBottom / max(trackHeight, 1), 0), 1)
                        value = range.lowerBound + (range.upperBound - range.lowerBound) * Double(frac)
                    }
            )
        }
        .frame(width: 22, height: height)
        .accessibilityLabel("缩放")
    }
}
