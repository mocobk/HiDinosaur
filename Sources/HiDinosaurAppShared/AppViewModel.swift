import Foundation
import SwiftUI
import Combine
import AVFoundation
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if os(iOS)
import UIKit
import Photos
#endif

/// Observable wrapper around `AppController` for the SwiftUI layer.
///
/// Shared verbatim by the macOS app and the iOS app; only the platform-facing edges
/// (activation notification, photo destination, camera orientation, lifecycle) branch.
/// Keeping this in one module means both apps run the same state machine and the same
/// user flows rather than two divergent copies.
public final class AppViewModel: ObservableObject {

    public let controller: AppController

    @Published public private(set) var season: String?
    @Published public private(set) var tipsEnabled = true
    @Published public var showPlaybook = false {
        didSet {
            controller.gesturesPaused = showPlaybook || albumOpen
            if !controller.gesturesPaused && oldValue { revealControls() }
            syncVoice()
        }
    }
    @Published public private(set) var mode: AppMode = .selecting
    @Published public private(set) var species: DinosaurSpecies?
    @Published public private(set) var hint: String?
    @Published public private(set) var liveCue: MotionCue?
    @Published public private(set) var cueProgress = 0.0
    @Published public private(set) var hintCue: MotionCue?
    @Published public private(set) var controlsVisible = false
    @Published public private(set) var voiceEnabled = true
    @Published public private(set) var listening = false
    @Published public private(set) var voiceError: String?
    @Published public private(set) var voiceNotice: String?
    private var noticeUntil: TimeInterval = 0
    private let listener: MandarinListener
    private var stageActive = false
    private var voicePaused = false
    private static let voiceKey = "HiDinosaur.voiceEnabled"
    private let scriptedVoice: Bool

    public var stageHint: String? {
        voiceNotice ?? hint ?? (listening ? "试试说「拍照」或「跳舞」" : nil)
    }

    public func toggleVoice() {
        revealControls()
        voiceEnabled = !voiceEnabled || voiceError != nil
        voiceError = nil
        if !scriptedVoice { UserDefaults.standard.set(voiceEnabled,forKey:Self.voiceKey) }
        announce(voiceEnabled ? "语音开启中…" : "语音已关闭")
        syncVoice()
    }

    private func announce(_ text:String) {
        noticeUntil = ProcessInfo.processInfo.systemUptime+2.4
        voiceNotice = text
    }

    private func syncVoice() {
        if voiceEnabled && stageActive && !voicePaused && !showPlaybook && !albumOpen &&
            controller.mode == .interacting && voiceError == nil {
            listener.start()
        } else {
            listener.stop()
            listening = false
        }
    }

    private func onVoice(_ event: MandarinListener.Event) {
        switch event {
        case .starting: break
        case .listening:
            if !listening { listening = true }
            if voiceNotice == "语音开启中…" { announce("试试说「拍照」或「跳舞」") }
        case .failed(let message):
            listening = false
            voiceError = message
            announce(message)
        case .command(let command):
            guard stageActive, listening, !voicePaused, !controller.gesturesPaused else { return }
            if command == .silence { toggleVoice(); return }
            if command == .trick(.photo) && photoCountdown != nil { return }
            if controller.performVoice(command) {
                announce("听到了 · " + command.title)
                refresh()
            }
        }
    }

    func simulateSpeech(_ words:String, final:Bool = true) {
        listener.simulate(words,final:final)
    }

    public func setVoicePaused(_ paused:Bool) {
        voicePaused = paused
        syncVoice()
    }

    private var controlsUntil: TimeInterval = 0

    public func revealControls() {
        guard controller.mode == .interacting && !albumOpen && !showPlaybook else { return }
        controlsUntil = ProcessInfo.processInfo.systemUptime+3
        if !controlsVisible { controlsVisible = true }
    }

    public func tapStage(_ point:CGPoint) {
        guard mode == .interacting, !albumOpen, !showPlaybook else { return }
        let opened = controller.openGift(at:point)
        #if os(iOS)
        if !opened && controlsVisible {
            controlsVisible = false
            return
        }
        #endif
        revealControls()
    }

    private func updateHUD() {
        if voiceNotice != nil && ProcessInfo.processInfo.systemUptime >= noticeUntil { voiceNotice = nil }
        if controlsVisible && !albumOpen && !showPlaybook && ProcessInfo.processInfo.systemUptime >= controlsUntil {
            controlsVisible = false
        }
        if liveCue != controller.liveCue { liveCue = controller.liveCue }
        if hintCue != controller.hintCue { hintCue = controller.hintCue }
        let progress = (controller.cueProgress*40).rounded()/40
        if cueProgress != progress { cueProgress = progress }
    }
    @Published public private(set) var inputMode: InputMode = .none
    @Published public private(set) var faceVisible = false
    @Published public private(set) var handCount = 0
    @Published public private(set) var zoomScale: Float = 1
    @Published public private(set) var cameraState: CameraTrackingSource.State = .idle
    @Published public private(set) var backgroundName: String?
    @Published public private(set) var latencyMs: Double?
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var cameraDevices: [CameraDeviceInfo] = []
    @Published public private(set) var slotSummary: [String] = []
    @Published public private(set) var trackedPersonCount = 0
    @Published public var selectedDeviceID: String?
    @Published public var groupDemo = false {
        didSet { controller.mockSource.demoCount = groupDemo ? 3 : 1 }
    }
    @Published public var useSimulatedInput: Bool = false {
        didSet { controller.setSimulatedInput(useSimulatedInput) }
    }

    /// Explicit setter for SwiftUI bindings. A `didSet` observer on an `@Published`
    /// property is not reliably invoked when SwiftUI writes through an `@ObservedObject`
    /// projected binding, so toggles must go through here instead of binding directly.
    public func setSimulatedInput(_ value: Bool) {
        if value != useSimulatedInput { useSimulatedInput = value }
    }
    /// Keypoint overlay for the camera preview, rebuilt from the latest tracking frame.
    @Published public private(set) var previewOverlay: PreviewOverlayData = .empty
    private var lastOverlayFrame: TrackingFrame?
    /// User-facing music switch. On by default; the toggle lives in the interaction top bar.
    @Published public var menuMusicEnabled: Bool = true {
        didSet {
            if oldValue != menuMusicEnabled {
                controller.syncMusic(enabled: menuMusicEnabled && !audioPaused)
            }
        }
    }
    /// 3-2-1 countdown for the photo shutter; nil when idle.
    @Published public private(set) var photoCountdown: Int?
    /// Toast text after a photo is saved (nil hides it).
    @Published public private(set) var photoSavedHint: String?
    private var photoTask: Task<Void, Never>?
    private var lastPhotoPath: String?
    @Published private(set) var prints: [InstantPrint] = []
    @Published private(set) var album: [URL] = []
    @Published private(set) var photoIndex = 0
    @Published public private(set) var albumOpen = false {
        didSet {
            controller.gesturesPaused = showPlaybook || albumOpen
            if !controller.gesturesPaused && oldValue { revealControls() }
            syncVoice()
        }
    }
    private(set) var shutterStarts = 0
    private static let isTesting = CommandLine.arguments.contains("--autotest") || CommandLine.arguments.contains("--autotest-hold")
    private static let photoDirectory: URL = {
        let fm = FileManager.default
        if CommandLine.arguments.contains("--autotest-hold") {
            return fm.temporaryDirectory.appendingPathComponent("HiDinosaur-UI-"+UUID().uuidString)
        }
        #if os(iOS)
        let base = fm.urls(for:.documentDirectory,in:.userDomainMask)[0]
        #else
        let base = isTesting ? fm.temporaryDirectory :
            (fm.urls(for:.picturesDirectory,in:.userDomainMask).first ?? fm.homeDirectoryForCurrentUser)
        #endif
        return base.appendingPathComponent("HiDinosaur",isDirectory:true)
    }()

    public func openAlbum(at url: URL? = nil) {
        let files = (try? FileManager.default.contentsOfDirectory(at:Self.photoDirectory,
            includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
        album = files.filter { $0.lastPathComponent.hasPrefix("HiDinosaur-") && $0.pathExtension == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        // Directory enumeration may resolve /var to /private/var on macOS. Within
        // this one folder the unique filename identifies the print on either path.
        photoIndex = url.flatMap { selected in
            album.firstIndex { $0.lastPathComponent == selected.lastPathComponent }
        } ?? max(0,album.count-1)
        albumOpen = true
    }

    func changePhoto(by delta: Int) {
        if album.indices.contains(photoIndex+delta) { photoIndex += delta }
    }

    public func closeAlbum() {
        albumOpen = false
        album = []
        photoIndex = 0
    }

    private func showPrint(url: URL, image: CGImage) {
        if controller.playShutter() { shutterStarts += 1 }
        prints.append(InstantPrint(id:url, image:image))
        if albumOpen { album.append(url) }
        // Allow the fly-in to finish before the five-second dwell time begins.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds:5_550_000_000)
            self?.prints.removeAll { $0.id == url }
        }
    }


    @Published public var effectsEnabled = true {
        didSet { controller.effectsEnabled = effectsEnabled }
    }
    private var audioPaused = false
    private var timer: Timer?
    private var lastTick: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var activateObserver: NSObjectProtocol?

    public struct CameraDeviceInfo: Identifiable, Equatable {
        public let id: String
        public let name: String
    }

    public init(controller: AppController) {
        self.controller = controller
        scriptedVoice = Self.isTesting || !(controller.cameraSource is CameraTrackingSource)
        listener = MandarinListener(scripted:scriptedVoice)
        if !scriptedVoice {
            voiceEnabled = UserDefaults.standard.object(forKey:Self.voiceKey) as? Bool ?? true
        }
        listener.onEvent = { [weak self] event in self?.onVoice(event) }
        if !CommandLine.arguments.contains("--autotest") { controller.mockSource.demoCount = 1 }
        controller.onGesturePhoto = { [weak self] in
            guard let self, !self.showPlaybook, !self.albumOpen else { return }
            self.takePhoto()
        }
        controller.onChange = { [weak self] in
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
        PlatformSupport.configureAudioSession()
        // Belt-and-braces: assert the desired music state once more right after init,
        // in case a very early refresh ran before the audio system was ready.
        if mode == .selecting {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.controller.syncMusic(enabled: self.menuMusicEnabled)
            }
        }
    }

    public var catalog: [DinosaurSpecies] { controller.catalog }

    public func start() {
        guard timer == nil else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let dt = now - self.lastTick
            self.lastTick = now
            guard self.controller.mode == .interacting else { return }
            self.controller.update(dt: dt)
            self.refreshLiveValues()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if controller.cameraSource is CameraTrackingSource { refreshCameraDevices() }

        // Returning from System Settings / iOS Settings after granting (or revoking)
        // camera access should just work.
        #if os(iOS)
        let activationName = UIApplication.didBecomeActiveNotification
        #else
        let activationName = NSApplication.didBecomeActiveNotification
        #endif
        activateObserver = NotificationCenter.default.addObserver(
            forName: activationName, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.handleDidBecomeActive() }
        }
    }

    public func stop() {
        setVoicePaused(true)
        timer?.invalidate()
        timer = nil
        if let activateObserver {
            NotificationCenter.default.removeObserver(activateObserver)
            self.activateObserver = nil
        }
    }

    /// Foreground entry: re-check authorization (iOS allows revoking it while the app is in
    /// the background), retry a stalled camera, and restart the display timer.
    public func handleDidBecomeActive() {
        if voicePaused { setVoicePaused(false) }
        if let camera = controller.cameraSource as? CameraTrackingSource {
            _ = camera.reevaluateAuthorization()
        }
        #if os(iOS)
        if mode == .interacting { controller.resumeTracking() }
        #else
        if mode == .interacting, !useSimulatedInput, inputMode == .none { retryCamera() }
        #endif
        if timer == nil { start() }
        controller.syncMusic(enabled:menuMusicEnabled)
    }

    /// SwiftUI scenePhase hook (iOS). The capture session cannot run in the background.
    public func handleScenePhase(_ phase: ScenePhase) {
        #if os(iOS)
        switch phase {
        case .background:
            audioPaused = true
            controller.stopEffects()
            controller.syncMusic(enabled: false)
            controller.cameraSource.stop()
            controller.mockSource.stop()
            stop()
        case .active:
            audioPaused = false
            handleDidBecomeActive()
        case .inactive:
            break
        @unknown default:
            break
        }
        #endif
    }

    #if os(iOS)
    @Published public private(set) var cameraLayout = StageCameraLayout(interfaceRawValue:1)
    public func updateCameraOrientation(interfaceOrientation: Int) {
        guard (1...4).contains(interfaceOrientation) else { return }
        let next = StageCameraLayout(interfaceRawValue:interfaceOrientation)
        guard next != cameraLayout else { return }
        cameraLayout = next
        controller.resetCameraMotion()
        (controller.cameraSource as? CameraTrackingSource)?.updateLayout(next)
        refreshOverlay()
    }
    #endif

    public func select(_ species: DinosaurSpecies) {
        controlsVisible = false
        stageActive = controller.select(species)
        voiceError = nil
        voiceNotice = nil
        refresh()
        syncVoice()
    }

    public func back() {
        stageActive = false
        syncVoice()
        voiceNotice = nil
        photoTask?.cancel()
        photoTask = nil
        photoCountdown = nil
        photoSavedHint = nil
        showPlaybook = false
        closeAlbum()
        prints.removeAll()
        controlsVisible = false
        controller.backToSelection()
        refresh()
    }

    public func zoomIn() { controller.stepZoom(1); refresh() }
    public func zoomOut() { controller.stepZoom(-1); refresh() }
    public func zoomReset() { controller.resetZoom(); refresh() }
    public func setZoom(_ value: Float) { controller.setZoom(value); refresh() }
    public func zoom(by factor: Float) { controller.zoom(by: factor); refresh() }

    /// Drag-to-rotate: horizontal drag orbits the dinosaur group a full 360°, vertical drag
    /// tips the camera elevation (clamped inside the stage). No `refresh()` — the stage
    /// nodes update directly at 60 fps and the HUD has nothing new to show.
    public func rotateStage(dx: CGFloat, dy: CGFloat) {
        guard abs(dx) > 0.01 || abs(dy) > 0.01 else { return }
        controller.stage.rotate(byYaw: Float(dx) * 0.01, elevation: Float(dy) * 0.008)
    }

    // MARK: Photo

    /// Starts the 3-second shutter countdown. When it reaches zero the current stage
    /// (dinosaur + background) is rendered off-screen and saved.
    public func takePhoto() {
        guard photoTask == nil else { return }   // ignore re-taps during a countdown
        photoSavedHint = nil
        photoTask = Task { @MainActor in
            for count in [3, 2, 1] {
                photoCountdown = count
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            photoCountdown = nil
            saveStagePhoto()
            photoTask = nil
        }
    }

    /// Renders the stage off-screen (dinosaur + background, no HUD) and writes a PNG.
    /// macOS saves to ~/Pictures/HiDinosaur; iOS saves to the app's Documents directory and,
    /// when photo-library-add permission is available, also into the system Photos album.
    /// Returns the saved path or nil on failure.
    @discardableResult
    public func saveStagePhoto() -> String? {
        let aspect = controller.stage.viewportAspect
        let photoSize = CGSize(width: min(1600, 1600 * aspect), height: min(1600, 1600 / aspect))
        let renderer = OffscreenRenderer(size: photoSize)
        guard let renderer,
              let image = renderer.snapshot(scene: controller.stage.scene,
                                            pointOfView: controller.stage.cameraNode),
              let cg = PlatformImage.cgImage(image), let data = PlatformImage.pngData(image) else {
            photoSavedHint = "照片生成失败，请重试"
            schedulePhotoHintClear()
            return nil
        }
        let dir = Self.photoDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let path = dir.appendingPathComponent("HiDinosaur-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).png")
        do {
            try data.write(to:path,options:.atomic)
        } catch {
            photoSavedHint = "保存失败：\(error.localizedDescription)"
            schedulePhotoHintClear()
            return nil
        }
        lastPhotoPath = path.path
        showPrint(url:path,image:cg)
        #if os(iOS)
        if !Self.isTesting {
            saveToPhotoLibrary(data) { [weak self] ok in
                guard !ok else { return }
                DispatchQueue.main.async {
                    guard self?.mode == .interacting else { return }
                    self?.photoSavedHint = "已存入应用相册，未写入系统照片"
                    self?.schedulePhotoHintClear()
                }
            }
        }
        #endif
        return path.path
    }

    #if os(iOS)
    /// Add-only photo library write. iOS 14+ requires `NSPhotoLibraryAddUsageDescription`;
    /// when denied, the Documents copy above is the working fallback.
    private func saveToPhotoLibrary(_ data: Data, completion: @escaping (Bool) -> Void) {
        guard let image = UIImage(data: data) else { completion(false); return }
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch status {
        case .authorized, .limited:
            writeToLibrary(image, completion: completion)
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                if newStatus == .authorized || newStatus == .limited {
                    self.writeToLibrary(image, completion: completion)
                } else {
                    completion(false)
                }
            }
        default:
            completion(false)
        }
    }

    private func writeToLibrary(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }) { success, _ in completion(success) }
    }
    #endif

    private func schedulePhotoHintClear() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            photoSavedHint = nil
        }
    }

    /// Test hook: the path of the most recent saved photo.
    public var lastSavedPhotoPath: String? { lastPhotoPath }

    public func retryCamera() {
        controller.retryCamera()
        refresh()
    }

    public func openPrivacySettings() {
        CameraTrackingSource.openPrivacySettings()
    }

    public func refreshCameraDevices() {
        cameraDevices = CameraTrackingSource.availableDevices().map {
            CameraDeviceInfo(id: $0.uniqueID, name: $0.localizedName)
        }
        if selectedDeviceID == nil {
            selectedDeviceID = AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.front)?.uniqueID
                ?? cameraDevices.first?.id
        }
    }

    public func selectDevice(_ id: String) {
        selectedDeviceID = id
        (controller.cameraSource as? CameraTrackingSource)?.selectDevice(id: id)
        #if os(iOS)
        controller.resetCameraMotion()
        refreshOverlay()
        #endif
        refresh()
    }

    public func refresh() {
        season = controller.seasonName
        tipsEnabled = controller.showTips
        if mode != controller.mode { controlsVisible = false }
        mode = controller.mode
        updateHUD()
        // Idempotent on ordinary updates. A scene change crossfades the score.
        controller.syncMusic(enabled: menuMusicEnabled && !audioPaused)
        species = controller.species
        hint = controller.hint
        inputMode = controller.inputMode
        faceVisible = controller.faceVisible
        handCount = controller.handCount
        zoomScale = controller.zoomScale
        cameraState = controller.cameraState
        if cameraState == .running, let id = (controller.cameraSource as? CameraTrackingSource)?.activeDevice?.uniqueID,
           selectedDeviceID != id { selectedDeviceID = id }
        backgroundName = controller.backgroundTheme?.nameZh
        latencyMs = controller.lastLatencyMs
        errorMessage = controller.lastError
        trackedPersonCount = controller.trackedPersonCount
        slotSummary = controller.slots.map { slot in
            let name = DinosaurCatalog.species(id: slot.speciesID)?.nameZh ?? slot.speciesID
            let position = ["中", "左", "右"][min(slot.index, 2)]
            return slot.isPrimary ? "\(position)·\(name)（你选的）" : "\(position)·\(name)"
        }
    }

    /// Cheap refresh used on every display tick.
    private func refreshLiveValues() {
        updateHUD()
        if faceVisible != controller.faceVisible { faceVisible = controller.faceVisible }
        if handCount != controller.handCount { handCount = controller.handCount }
        if abs(zoomScale - controller.zoomScale) > 0.001 { zoomScale = controller.zoomScale }
        if latencyMs != controller.lastLatencyMs?.rounded() { latencyMs = controller.lastLatencyMs?.rounded() }
        let newHint = controller.hint
        if hint != newHint { hint = newHint }
        if inputMode != controller.inputMode { inputMode = controller.inputMode }
        if cameraState != controller.cameraState { cameraState = controller.cameraState }
        if trackedPersonCount != controller.trackedPersonCount {
            trackedPersonCount = controller.trackedPersonCount
        }
        if !useSimulatedInput { refreshOverlay() }
    }

    /// Rebuilds the preview overlay only when the underlying frame actually changed.
    private func refreshOverlay() {
        let frame = controller.latestFrame
        guard frame != lastOverlayFrame else { return }
        lastOverlayFrame = frame
        guard let frame else {
            if previewOverlay != .empty { previewOverlay = .empty }
            return
        }
        var data = PreviewOverlayData()
        data.imageSize = frame.imageSize ?? PreviewGeometry.frameSize
        data.facePoints = frame.faces.map(\.landmarks).filter { !$0.isEmpty }
        data.faceRects = frame.faces.map(\.boundingBox)
        data.bodyJoints = frame.bodies.map { $0.joints.map(\.position) }
        if data != previewOverlay { previewOverlay = data }
    }
}

/// Overlay payload pushed into the camera preview each tick.
public struct PreviewOverlayData: Equatable {
    public var imageSize = PreviewGeometry.frameSize
    public var facePoints: [[CGPoint]] = []
    public var faceRects: [CGRect] = []
    public var bodyJoints: [[CGPoint]] = []

    public static let empty = PreviewOverlayData()
}
