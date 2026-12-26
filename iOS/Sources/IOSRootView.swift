import SwiftUI
import UIKit
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif
#if canImport(HiDinosaurIOSAdaptation)
import HiDinosaurIOSAdaptation
#endif

/// Root of the iOS app. Mirrors the Mac two-screen state machine, but adapts the HUD,
/// grid and control placement to size classes, safe areas and orientation.
struct IOSRootView: View {
    @ObservedObject var model: AppViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        GeometryReader { geo in
            let compact = IOSLayoutPolicy.isCompact(width: geo.size.width,
                horizontalSizeClass: horizontalSizeClass == .compact ? 1 : 2)
            ZStack {
                switch model.mode {
                case .selecting:
                    Island(model: model)
                        .transition(.opacity)
                case .interacting:
                    IOSInteractionView(model: model, compact: compact, size: geo.size, insets: geo.safeAreaInsets)
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.easeInOut(duration: 0.25), value: model.mode)
            .onChange(of: geo.size.width) { _ in applyViewport(size: geo.size) }
            .onChange(of: geo.size.height) { _ in applyViewport(size: geo.size) }
            .onAppear { applyViewport(size: geo.size) }
        }
        // Do NOT ignore the safe area here: the HUD needs real safe-area insets so its
        // buttons stay below the status bar / Dynamic Island. The stage view alone
        // ignores the safe area to render edge-to-edge behind the HUD.
    }

    private func applyViewport(size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        model.controller.stage.setViewportAspect(IOSLayoutPolicy.stageAspect(width: size.width, height: size.height))
    }
}

// MARK: - Interaction
//
// Chrome is edge-anchored and single-row: one top tool row, one bottom utility row, one
// hint pill. No vertical rail, no stacked translucent panels, no duplicated permission
// text. Estimated HUD footprint is asserted in `hidinosaur-ios-e2e` (A6/A7).

struct IOSInteractionView: View {
    @ObservedObject var model: AppViewModel
    let compact: Bool
    let size: CGSize
    /// Diagnostics only: the root view already lays out inside the safe area, so these
    /// insets must NOT be added again as padding (that pushed the back button ~70 pt down).
    let insets: EdgeInsets

    var body: some View {
        ZStack {
            IOSStageView(scene: model.controller.stage.scene,
                         pointOfView: model.controller.stage.cameraNode,
                         onTap: { model.tapStage($0) },
                         onPinch: { factor in
                             model.revealControls()
                             guard factor != 0 else { return }
                             model.zoom(by: Float(factor))
                         },
                         onDrag: { dx, dy in
                             model.revealControls()
                             model.rotateStage(dx: dx, dy: dy)
                         },
                         onAspect: { bounds in
                             guard bounds.width > 0, bounds.height > 0 else { return }
                             model.controller.stage.setViewportAspect(
                                IOSLayoutPolicy.stageAspect(width: bounds.width, height: bounds.height))
                         })
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if model.controlsVisible {
                    topRow.simultaneousGesture(TapGesture().onEnded { model.revealControls() })
                    HStack { PlayButton(model:model); AlbumButton(model:model); VoiceButton(model:model) }
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                    if !compact {
                        statusPill.allowsHitTesting(false).frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
                    }
                }
                Spacer()
                utilityRow
                if !showsPermissionCard {
                    hintBar
                        .padding(.top, 10)
                        .animation(.easeInOut(duration: 0.2), value: model.hint)
                }
            }
            .padding(.top, compact ? 3 : 4)
            .padding(.bottom, 6)
            .padding(.horizontal, compact ? 12 : 20)

            if let count = model.photoCountdown {
                Text("\(count)")
                    .font(.system(size: compact ? 76 : 100, weight: .bold, design: .rounded))
                    .foregroundStyle(IOSChrome.icon)
                    .frame(width: compact ? 120 : 150, height: compact ? 120 : 150)
                    .background(GlassBackground(shape: Circle()))
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
                    .id(count)
            }

            if let saved = model.photoSavedHint {
                VStack {
                    Spacer()
                    GlassTextPill {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(IOSChrome.active)
                        Text(saved).font(.caption).lineLimit(2)
                    }
                    .allowsHitTesting(false)
                    .padding(.bottom, compact ? 88 : 96)
                }
            }

            if showsPermissionCard {
                // Anchored to the lower third, not the centre: the dinosaur is the content.
                VStack { Spacer(); permissionCard }
                    .padding(.bottom, compact ? 100 : 120)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration:0.18),value:model.controlsVisible)
        .overlay { PhotoTray(model:model) }
        .overlay { Playbook(model:model) }
        .overlay { PhotoAlbum(model:model) }
        .animation(.easeInOut(duration: 0.22), value: showsPermissionCard)
    }

    private var showsPermissionCard: Bool {
        guard !model.useSimulatedInput else { return false }
        switch model.cameraState {
        case .permissionDenied, .permissionRestricted: return true
        default: return false
        }
    }

    // MARK: Top row

    private var topRow: some View {
        HStack(spacing: 10) {
            GlassCircleButton(icon: "chevron.left", label: "返回选择", compact: compact) {
                model.back()
            }

            Spacer(minLength: 0)

            if !compact { titlePill.allowsHitTesting(false) }

            Spacer(minLength: 0)

            toolCapsule
        }
    }

    private var titlePill: some View {
        GlassTextPill {
            Text(model.species?.nameZh ?? "").font(.subheadline.weight(.semibold))
            Text("·").foregroundStyle(IOSChrome.dim)
            Text(model.backgroundName ?? "-").font(.caption).foregroundStyle(IOSChrome.dim)
        }
    }

    private var toolCapsule: some View {
        GlassToolCapsule {
            GlassCircleButton(icon: model.photoCountdown == nil ? "camera.fill" : "timer",
                              label: "拍照", compact: compact,
                              disabled: model.photoCountdown != nil) {
                model.takePhoto()
            }
            GlassDivider()
            GlassCircleButton(icon: model.menuMusicEnabled ? "speaker.wave.2" : "speaker.slash",
                              label: "开关背景音乐", compact: compact) {
                model.menuMusicEnabled.toggle()
            }
            GlassDivider()
            GlassCircleButton(icon: "photo.on.rectangle", label: "切换场景", compact: compact) {
                model.controller.cycleBackground()
            }
            GlassDivider()
            GlassCircleButton(icon: "wand.and.stars", label: "演示模式开关",
                              active: model.useSimulatedInput, compact: compact,
                              value: model.useSimulatedInput ? "开" : "关") {
                model.setSimulatedInput(!model.useSimulatedInput)
            }
            if model.useSimulatedInput {
                GlassDivider()
                GlassCircleButton(icon: "person.3.fill", label: "三人同台", active: model.groupDemo, compact: compact,
                                  value: model.groupDemo ? "开" : "关") {
                    model.groupDemo.toggle()
                }
            } else {
                GlassDivider()
                cameraMenu
            }
        }
    }

    private var cameraMenu: some View {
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
        } label: {
            GlassCircleLabel(icon: "video.fill", compact: compact)
        }
        .accessibilityLabel("摄像头")
    }

    private var statusPill: some View {
        GlassTextPill {
            statusItem(icon: "face.smiling",
                       text: model.faceVisible ? "已识别" : "未识别",
                       dimmed: !model.faceVisible)
            Text("·").foregroundStyle(IOSChrome.dim)
            statusItem(icon: "hand.raised", text: "\(model.handCount)")
            Text("·").foregroundStyle(IOSChrome.dim)
            statusItem(icon: "person.2",
                       text: "\(model.trackedPersonCount)/\(AppController.maxDinosaurs)")
            if let latency = model.latencyMs {
                Text("·").foregroundStyle(IOSChrome.dim)
                Text(String(format: "%.0f ms", latency)).monospacedDigit()
            }
        }
        .font(.caption2.weight(.medium))
    }

    private func statusItem(icon: String, text: String, dimmed: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(text)
        }
        .foregroundStyle(dimmed ? IOSChrome.dim : IOSChrome.icon)
    }

    // MARK: Bottom utility row

    private var utilityRow: some View {
        HStack(alignment: .bottom, spacing: 10) {
            if model.controlsVisible && model.prints.isEmpty {
                zoomCapsule.simultaneousGesture(TapGesture().onEnded { model.revealControls() })
            }
            Spacer(minLength: 0)
            cameraPreviewCorner
        }
    }

    private var zoomCapsule: some View {
        GlassToolCapsule {
            GlassCircleButton(icon: "minus.magnifyingglass", label: "缩小", compact: compact) {
                model.zoomOut()
            }
            GlassValueLabel(text: String(format: "%.1f×", model.zoomScale), compact: compact)
            GlassCircleButton(icon: "plus.magnifyingglass", label: "放大", compact: compact) {
                model.zoomIn()
            }
            GlassDivider()
            GlassCircleButton(icon: "arrow.counterclockwise", label: "重置缩放与旋转",
                              compact: compact) {
                model.zoomReset()
            }
        }
    }

    @ViewBuilder
    private var cameraPreviewCorner: some View {
        if !model.useSimulatedInput && model.cameraState == .running {
            let preview = IOSLayoutPolicy.previewSize(compact:compact)
            VStack(spacing:5) {
                MotionBadge(model:model,width:preview.width)
                Group {
                    if let session = (model.controller.cameraSource as? CameraTrackingSource)?.session {
                        IOSCameraPreviewView(session:session,overlay:model.previewOverlay,
                                             layout:model.cameraLayout)
                    } else if model.controller.cameraSource is ScriptedCameraSource {
                        ScriptedPreview(model:model)
                            .accessibilityElement(children:.ignore)
                            .accessibilityLabel("模拟取景")
                            .accessibilityValue(String(model.cameraLayout.orientation.rawValue))
                    }
                }
                .frame(width:preview.width,height:preview.height)
                .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:14,style:.continuous).stroke(IOSChrome.hairline,lineWidth:1))
                .shadow(color:.black.opacity(0.25),radius:8,y:3)
            }.allowsHitTesting(false)
        }
    }

    // MARK: Hint

    private var hintHasAction: Bool {
        guard model.controlsVisible else { return false }
        switch model.cameraState {
        case .unavailable, .failed: return true
        default: return false
        }
    }

    @ViewBuilder
    private var hintBar: some View {
        if let hint = model.stageHint {
            GlassTextPill {
                if model.listening {
                    Image(systemName:"mic.fill").foregroundStyle(Color.jungle)
                        .accessibilityLabel("正在聆听")
                }
                if let cue = model.hintCue, model.voiceNotice == nil {
                    MotionIcon(cue,height:compact ? 24 : 29).padding(.horizontal,4).padding(.vertical,1)
                        .background(Color.dinoInk,in:RoundedRectangle(cornerRadius:9))
                } else if !model.listening {
                    Image(systemName:model.useSimulatedInput || model.faceVisible ? "sparkles" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.useSimulatedInput ? IOSChrome.active : IOSChrome.icon)
                }
                Text(hint)
                    .multilineTextAlignment(.center)
                    .font(.caption)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                if case .unavailable = model.cameraState, model.controlsVisible {
                    Button("重试") { model.retryCamera() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSChrome.active)
                } else if case .failed = model.cameraState, model.controlsVisible {
                    Button("重试") { model.retryCamera() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSChrome.active)
                }
            }
            .accessibilityElement(children:.contain)
            .accessibilityIdentifier("舞台提示")
            .allowsHitTesting(hintHasAction)
            .frame(maxWidth: compact ? .infinity : 460, alignment: .center)
            .frame(maxWidth:.infinity, alignment:.center)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// One compact card for denied/revoked permission. The hint pill is hidden in this
    /// state so the same message is never shown twice, and there is no oversized icon.
    private var permissionCard: some View {
        VStack(spacing: 12) {
            Text("摄像头权限未开启")
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(IOSChrome.icon)
            Text(model.cameraState == .permissionRestricted
                 ? "摄像头访问受系统限制，无法使用。"
                 : "在「设置 › 隐私与安全性 › 摄像头」中允许 HiDinosaur，或直接体验演示模式。")
                .font(.footnote)
                .foregroundStyle(IOSChrome.dim)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            HStack(spacing: 14) {
                Button("打开设置") { model.openPrivacySettings() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("重试") { model.retryCamera() }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 32)
                    .foregroundStyle(IOSChrome.icon)
                Button("演示模式") { model.setSimulatedInput(true) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 32)
                    .foregroundStyle(IOSChrome.active)
            }
        }
        .padding(16)
        .frame(maxWidth: 330)
        .background(GlassBackground(shape: RoundedRectangle(cornerRadius: IOSChrome.cardRadius,
                                                            style: .continuous)))
        .padding(.horizontal, 20)
    }
}
