import Foundation
import AVFoundation
import Speech
#if canImport(HiDinosaurAVSafety)
import HiDinosaurAVSafety
#endif

/// All state transitions run on the main queue. A tap only forwards audio
/// to its own request. Late callbacks from a previous visit have no effect.
public final class MandarinListener {
    public enum Event {
        case starting, listening(local:Bool), failed(String), command(VoiceCommand)
    }
    public var onEvent: ((Event) -> Void)?
    private var generation = 0
    private var engine: AVAudioEngine?
    private var speech: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var retry: DispatchWorkItem?
    private var timeout: DispatchWorkItem?
    private var settle: DispatchWorkItem?
    private var failures = 0
    private var installed = false
    private var transcript = VoiceTranscript()
    private let scripted: Bool
    public private(set) var active = false
    private var candidate = ""
    private var lastSegmentStart: Double?
    private var observers = [NSObjectProtocol]()

    public init(scripted:Bool = false) {
        self.scripted = scripted
    }

    public func start() {
        guard !active else { return }
        active = true
        generation += 1
        failures = 0
        transcript = VoiceTranscript()
        let id = generation
        if scripted { onEvent?(.listening(local:true)); return }
        onEvent?(.starting)
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.generation == id, self.active else { return }
                guard status == .authorized else { return self.fail("请在系统设置中允许语音识别") }
                AVCaptureDevice.requestAccess(for:.audio) { [weak self] granted in
                    DispatchQueue.main.async {
                        guard let self, self.generation == id, self.active else { return }
                        guard granted else { return self.fail("请在系统设置中允许麦克风") }
                        self.prepare()
                    }
                }
            }
        }
    }

    private func prepare() {
        guard let recognizer = SFSpeechRecognizer(locale:Locale(identifier:"zh-CN")) else {
            return fail("系统暂不支持普通话识别")
        }
        speech = recognizer
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker,.allowBluetooth,.mixWithOthers])
            try session.setActive(true)
        } catch {
            return fail("音频设备不可用，请重试")
        }
        let token = NotificationCenter.default.addObserver(forName:AVAudioSession.interruptionNotification,
            object:session,queue:.main) { [weak self] note in
            if let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               type == AVAudioSession.InterruptionType.began.rawValue, self?.active == true {
                self?.fail("语音已中断，点麦克风重开")
            }
        }
        observers.append(token)
        #endif
        listen()
    }

    private func listen() {
        guard active, let speech else { return }
        guard speech.isAvailable else { return fail("普通话识别暂不可用，请稍后重试") }
        generation += 1
        let id = generation
        let audio = AVAudioEngine()
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = speech.supportsOnDeviceRecognition
        next.shouldReportPartialResults = true
        next.taskHint = .dictation
        next.contextualStrings = VoiceCommand.hints
        request = next
        engine = audio
        transcript.newRequest()
        lastSegmentStart = nil
        let input = audio.inputNode
        let format = input.outputFormat(forBus:0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return fail("未找到可用的麦克风") }
        let exception = AVSafetyPerform {
            input.installTap(onBus:0,bufferSize:1024,format:nil) { buffer,_ in next.append(buffer) }
        }
        guard exception == nil else { return fail("无法连接麦克风，请重试") }
        installed = true
        let observer = NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,
            object:audio,queue:.main) { [weak self] _ in
            guard let self, self.generation == id, self.active else { return }
            self.restart(after:0.38)
        }
        observers.append(observer)
        task = speech.recognitionTask(with:next) { [weak self] result,error in
            DispatchQueue.main.async {
                guard let self, self.active, self.generation == id else { return }
                if let result {
                    self.failures = 0
                    let pieces = result.bestTranscription.segments
                    var start = pieces.startIndex
                    for i in pieces.indices.dropFirst() {
                        let prior = pieces[i-1]
                        if pieces[i].timestamp-prior.timestamp-prior.duration >= 0.45 { start = i }
                    }
                    if start < pieces.endIndex {
                        let mark = pieces[start].timestamp
                        if let prior = self.lastSegmentStart, mark-prior > 0.35 { self.transcript.newRequest() }
                        self.lastSegmentStart = mark
                        self.receive(pieces[start...].map(\.substring).joined(),final:result.isFinal)
                    } else {
                        self.receive(result.bestTranscription.formattedString,final:result.isFinal)
                    }
                    if result.isFinal { self.restart(after:0.18); return }
                }
                if let error {
                    // Silence is normal on an open stage. Other repeated failures should
                    // stop capture and expose a retry instead of looping indefinitely.
                    let ns = error as NSError
                    if !(ns.domain == "kAFAssistantErrorDomain" && ns.code == 1110) { self.failures += 1 }
                    if self.failures >= 3 { self.fail("语音识别不可用，请检查普通话听写或网络") }
                    else { self.restart(after:0.55) }
                }
            }
        }
        do {
            audio.prepare()
            try audio.start()
        } catch { return fail("麦克风启动失败，请检查设备") }
        let renew = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id else { return }
            self.restart(after:0.15)
        }
        timeout = renew
        DispatchQueue.main.asyncAfter(deadline:.now()+52,execute:renew)
        onEvent?(.listening(local:next.requiresOnDeviceRecognition))
    }

    /// The simulator drives the same partial/final path without permission dialogs.
    public func simulate(_ words:String, final:Bool) {
        guard scripted && active else { return }
        receive(words,final:final)
        if final { transcript.newRequest() }
    }

    private func receive(_ words:String, final:Bool) {
        if !final && candidate == words { return }
        candidate = words
        settle?.cancel()
        let id = generation
        let commit = { [weak self] in
            guard let self, self.generation == id, self.active, self.candidate == words,
                  let command = self.transcript.accept(words,at:ProcessInfo.processInfo.systemUptime) else { return }
            self.onEvent?(.command(command))
        }
        if final {
            commit()
            candidate = ""
        } else {
            let work = DispatchWorkItem(block:commit)
            settle = work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.32,execute:work)
        }
    }

    private func restart(after delay:Double) {
        guard active else { return }
        closeStream()
        let id = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id else { return }
            self.listen()
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }

    private func closeStream() {
        generation += 1
        candidate = ""
        retry?.cancel()
        timeout?.cancel()
        settle?.cancel()
        if let audio = engine {
            if let observer = observers.popLast() { NotificationCenter.default.removeObserver(observer) }
            audio.stop()
            if installed { audio.inputNode.removeTap(onBus:0); installed = false }
            request?.endAudio()
            task?.cancel()
        }
        engine = nil
        task = nil
        request = nil
    }

    public func stop() {
        guard active else { return }
        active = false
        closeStream()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        if speech != nil { PlatformSupport.configureAudioSession() }
        speech = nil
        transcript = VoiceTranscript()
    }

    private func fail(_ message:String) {
        stop()
        onEvent?(.failed(message))
    }

    deinit { stop() }
}
