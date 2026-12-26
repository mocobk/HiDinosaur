import Foundation
import SceneKit

public enum AppMode: Equatable {
    case selecting
    case interacting
}

public enum InputMode: Equatable {
    case none
    /// Real camera + Vision.
    case live
    /// Simulated face / hand input (demo mode and automated tests).
    case simulated
}

/// One dinosaur shown on stage, bound to one tracked person.
public struct DinosaurSlotInfo: Equatable {
    /// 0 = centre, 1 = screen left, 2 = screen right.
    public let index: Int
    /// Stable id of the tracked person driving this dinosaur.
    public let personID: Int
    public let speciesID: String
    /// True for the primary person, i.e. the one that got the user-selected dinosaur.
    public let isPrimary: Bool
}

/// Owns the app state machine: selection → interaction → back, tracking input, pose mapping,
/// zoom and background. Supports up to three simultaneous people: the first participant is
/// driven by the user-selected dinosaur, later participants get a random species each.
/// Contains no UI code so that it can be driven headlessly by the E2E runner as well as by
/// the SwiftUI app.
public final class AppController {

    /// Maximum simultaneous dinosaurs on stage.
    public static let maxDinosaurs = 3
    /// A person whose face has been lost for longer than this no longer holds their
    /// identity (PersonTracker) — and shortly after, their dinosaur leaves the stage.
    public static let personTimeout: TimeInterval = 1.2

    public let stage = StageScene()

    public private(set) var mode: AppMode = .selecting
    public private(set) var species: DinosaurSpecies?
    public private(set) var inputMode: InputMode = .none
    public private(set) var cameraState: CameraTrackingSource.State = .idle
    public private(set) var faceVisible = false
    public private(set) var handCount = 0
    public private(set) var lastLatencyMs: Double?
    public private(set) var currentPose = DinosaurPose()
    public private(set) var backgroundTheme: BackgroundTheme?
    public private(set) var backgroundSeed: UInt64 = 1
    /// Theme used for the previous selection; the next pick never repeats it.
    public private(set) var lastThemeID: String?
    public private(set) var lastError: String?
    public private(set) var framesReceived = 0

    /// Current dinosaur slots, ordered by slot index. Empty until someone is tracked.
    public private(set) var slots: [DinosaurSlotInfo] = []
    /// Number of people tracked right now (including briefly-missed ones).
    public private(set) var trackedPersonCount = 0
    /// The newest tracking frame, for the camera-preview keypoint overlay.
    public private(set) var latestFrame: TrackingFrame?

    /// Called on the main queue whenever observable state changed.
    public var onChange: (() -> Void)?

    public let cameraSource: CameraControlling
    public let mockSource: MockTrackingSource

    private var gestures = StageGesture()
    private var spokenMotion: SpokenMotion?
    private var spokenTurn: (time:Double, direction:Float)?
    private var queuedGiftUntil = 0.0
    private var lastGestureSample: Double?
    private var staleTime = 0.0
    private var adventureTime = 0.0
    private var nextSeason = 0.0
    private var nextTip = 0.0
    private var seasonIndex = 0
    private var tip = ""
    private var tipCue: MotionCue?
    private var feedbackCue: MotionCue?
    private var observed: MotionCue?
    private var observedUntil = 0.0
    private var confirmedUntil = 0.0
    private var giftPrompt: Bool {
        showTips && stage.activeEffect == .christmas && adventureTime.truncatingRemainder(dividingBy:10) < 5
    }
    public var liveCue: MotionCue? {
        guard mode == .interacting, !gesturesPaused, adventureTime < observedUntil else { return nil }
        return observed
    }
    public var cueProgress: Double {
        guard let liveCue else { return 0 }
        if adventureTime < confirmedUntil { return 1 }
        return liveCue == gestures.observation ? gestures.progress : 0
    }
    public var hintCue: MotionCue? {
        if inputMode != .simulated && (!faceVisible || inputMode != .live) { return nil }
        if feedbackUntil > adventureTime { return feedbackCue }
        if giftPrompt { return .catchGift }
        if gestures.turningReady { return .bothUp }
        if showTips && !tip.isEmpty && adventureTime < nextTip-3 { return tipCue }
        return inputMode == .live && handCount == 0 ? .bothUp : nil
    }
    public private(set) var giftsOpened = 0
    private var giftLockUntil = 0.0
    private var lastHandCatch: CGPoint?
    private var feedback = ""
    private var feedbackUntil = 0.0
    private let seasons = [("春","meadow"), ("夏","ocean"), ("秋","savanna"), ("冬","ice")]
    public private(set) var seasonSeconds: Double = 30
    public private(set) var autoSeasons = false
    public private(set) var showTips = true
    public private(set) var lastTrick: StageTrick?
    public var gesturesPaused = false {
        didSet { if gesturesPaused { gestures.resetMotion(); observed = nil; confirmedUntil = 0 } }
    }
    public var onGesturePhoto: (() -> Void)?
    public var seasonName: String? { autoSeasons ? seasons[seasonIndex].0 : nil }
    public var stageMessage: String? {
        if mode != .interacting { return nil }
        if feedbackUntil > adventureTime { return feedback }
        if giftPrompt {
            return "点礼盒或用手掌接住 · 集齐 3 份开舞会"
        }
        if gestures.turningReady { return "转身调整视角 · 放下双手停住" }
        return showTips && !tip.isEmpty && adventureTime < nextTip-3 ? tip : nil
    }
    private let mapper = PoseMapper()
    private let personTracker = PersonTracker()
    private var compensator = LatencyCompensator()
    private var slotSmoother: [Int: AdaptivePoseSmoother] = [:]
    /// Smoother for the untracked-state placeholder dinosaur (slot 0 idles and marches).
    private var idleSmoother: AdaptivePoseSmoother?
    private var slotCompensator: [Int: LatencyCompensator] = [:]
    private var speciesByPerson: [Int: DinosaurSpecies] = [:]
    private var slotByPerson: [Int: Int] = [:]
    private var roarTriggerBySlot: [Int: RoarTrigger] = [:]
    private var roarScheduler = RoarScheduler()
    private var roarPlayer: RoarSoundPlaying?
    private var rigCache: [String: DinosaurRig] = [:]
    private var rng: any RandomNumberGenerator
    private var interactionStart: TimeInterval = 0
    private var usesSimulatedInput = false
    /// Which source is currently allowed to deliver frames. Frames that were already queued
    /// when the source changed are dropped instead of overwriting the input mode.
    private var expectedSource: InputMode = .none

    public init(rng: any RandomNumberGenerator = SystemRandomNumberGenerator(),
                cameraSource: CameraControlling = CameraTrackingSource(),
                mockSource: MockTrackingSource = MockTrackingSource(),
                roarPlayer: RoarSoundPlaying? = nil) {
        self.rng = rng
        self.cameraSource = cameraSource
        self.mockSource = mockSource
        // Nil means "the real thing". Tests inject a spy here; the app must NOT pass nil
        // explicitly or roars stay silent.
        self.roarPlayer = roarPlayer ?? RoarAudioEngine.shared

        cameraSource.onFrame = { [weak self] frame in
            DispatchQueue.main.async { self?.receive(frame: frame, from: .live) }
        }
        cameraSource.onStateChange = { [weak self] state in
            guard let self else { return }
            self.cameraState = state
            if case .running = state {
                if self.expectedSource == .live { self.inputMode = .live }
            } else if self.expectedSource == .live, self.inputMode == .live {
                // Permission revoked (or camera lost) while running: clear the stale live
                // mode so `hint` switches to the permission/retry guidance instead of
                // claiming "no face detected".
                self.inputMode = .none
            }
            self.notify()
        }
        mockSource.onFrame = { [weak self] frame in
            DispatchQueue.main.async { self?.receive(frame: frame, from: .simulated) }
        }
    }

    // MARK: - Selection

    /// All selectable dinosaurs.
    public var catalog: [DinosaurSpecies] { DinosaurCatalog.all }

    /// Enters interaction with `species`, matching a fresh random background. The selected
    /// dinosaur is reserved for the first detected participant.
    @discardableResult
    public func select(_ species: DinosaurSpecies) -> Bool {
        guard loadRig(for: species) != nil else {
            lastError = "无法加载模型 \(species.modelFile)：模型缺失或损坏"
            notify()
            return false
        }

        self.species = species
        idleSmoother = nil
        lastLatencyMs = nil
        stage.resetZoom()
        stage.resetOrbit()

        adventureTime = 0
        spokenMotion = nil; spokenTurn = nil; queuedGiftUntil = 0
        giftsOpened = 0
        giftLockUntil = 0
        lastHandCatch = nil
        feedbackUntil = 0
        tip = ""
        nextTip = 2
        lastTrick = nil
        stopEffects()
        stage.clearShow()
        // Start a new visit at a fresh theme, or at spring in automatic mode.
        seasonIndex = 0
        nextSeason = seasonSeconds
        let theme = (autoSeasons ? BackgroundFactory.themes.first { $0.id == seasons[0].1 } : nil)
            ?? BackgroundFactory.pick(excluding: lastThemeID, using: &rng)
        lastThemeID = theme.id
        backgroundTheme = theme
        backgroundSeed = rng.next()
        stage.setBackground(theme: theme, seed: backgroundSeed)
        if theme.id == "christmas" { stage.perform(.christmas) }

        mode = .interacting
        interactionStart = ProcessInfo.processInfo.systemUptime
        resetInteractionState()
        // Show the selected dinosaur right away: it idles in the centre slot until the
        // first participant is detected and takes it over.
        if let rig = loadRig(for: species) {
            stage.setDinosaurSlots([(0, rig)])
            lastStageSignature = "0:\(species.id)"
        }
        startTracking()
        notify()
        return true
    }

    public func backToSelection() {
        stopTracking()
        latestFrame = nil
        mode = .selecting
        stage.setDinosaurSlots([])
        stopEffects()
        stage.clearShow()
        stage.setBackground(theme: nil, seed: backgroundSeed)
        backgroundTheme = nil
        faceVisible = false
        handCount = 0
        lastLatencyMs = nil
        notify()
    }

    private func resetInteractionState() {
        gestures = StageGesture()
        observed = nil; observedUntil = 0; confirmedUntil = 0
        lastGestureSample = nil
        staleTime = 0
        compensator.reset()
        personTracker.reset()
        slotSmoother = [:]
        slotCompensator = [:]
        speciesByPerson = [:]
        slotByPerson = [:]
        roarTriggerBySlot = [:]
        slots = []
        trackedPersonCount = 0
        latestFrame = nil
        currentPose = DinosaurPose()
        stage.setDinosaurSlots([])
        faceVisible = false
        handCount = 0
        lastError = nil
    }

    /// Prepare only the selected model, outside the display clock. Each rig stays
    /// detached until the main actor adopts it, and a rapid swipe cancels adoption.
    @MainActor
    public func preparePreview(_ species: DinosaurSpecies) async {
        guard mode == .selecting, rigCache[species.id] == nil else { return }
        let candidate = await Task.detached(priority: .userInitiated) {
            try? DinosaurRig(species: species)
        }.value
        guard let candidate, !Task.isCancelled, mode == .selecting,
              rigCache[species.id] == nil else { return }
        cache(candidate, for: species)
    }

    private func loadRig(for species: DinosaurSpecies) -> DinosaurRig? {
        if let cached = rigCache[species.id] { return cached }
        guard let rig = try? DinosaurRig(species: species) else { return nil }
        cache(rig, for: species)
        return rig
    }

    private func cache(_ rig: DinosaurRig, for species: DinosaurSpecies) {
        if rigCache.count >= 5 {
            let visible = Set(slots.map(\.speciesID) + [self.species?.id ?? ""])
            if let unused = rigCache.keys.first(where: { !visible.contains($0) }) {
                rigCache.removeValue(forKey: unused)
            }
        }
        rigCache[species.id] = rig
    }

    // MARK: - Tracking input

    /// Switches between the real camera and simulated input.
    public func setSimulatedInput(_ simulated: Bool) {
        guard usesSimulatedInput != simulated else { return }
        usesSimulatedInput = simulated
        if mode == .interacting {
            resetInteractionState()
            lastStageSignature = ""
            refreshStage()
            startTracking()
        }
        notify()
    }

    public func retryCamera() {
        guard mode == .interacting else { return }
        stopTracking()
        startTracking()
    }

    /// Restarts only the input source after a foreground transition (iOS). Unlike
    /// `retryCamera()` this does not reconfigure the real camera when demo mode is active,
    /// and it is a no-op outside interaction.
    public func resumeTracking() {
        guard mode == .interacting else { return }
        if usesSimulatedInput {
            expectedSource = .simulated
            inputMode = .simulated
            mockSource.start()
        } else {
            startTracking()
        }
        notify()
    }

    private func startTracking() {
        stopTracking()
        // A new source must not inherit the previous one's velocity estimate.
        compensator.reset()
        if usesSimulatedInput {
            expectedSource = .simulated
            inputMode = .simulated
            mockSource.start()
        } else {
            expectedSource = .live
            inputMode = .none
            cameraSource.start()
        }
    }

    private func stopTracking() {
        gestures.resetMotion()
        latestFrame = nil
        mockSource.stop()
        cameraSource.stop()
        if inputMode == .simulated { inputMode = .none }
    }

    public func resetCameraMotion() {
        guard mode == .interacting, !usesSimulatedInput else { return }
        gestures.resetMotion()
        lastGestureSample = nil
        latestFrame = nil
        observed = nil
        confirmedUntil = 0
        slotSmoother.removeAll()
        slotCompensator.removeAll()
        compensator.reset()
        lastHandCatch = nil
    }

    private func receive(frame: TrackingFrame, from source: InputMode) {
        #if os(iOS)
        if let revision = frame.cameraRevision, let camera = cameraSource as? CameraTrackingSource,
           revision != camera.frameRevision { return }
        #endif
        guard mode == .interacting, source == expectedSource else {
            TrackingDiagnostics.count("controller.receive.dropped",
                                     "mode=\(mode) source=\(source) expected=\(expectedSource)")
            return
        }
        TrackingDiagnostics.count("controller.receive.accepted",
                                 "faces=\(frame.faces.count) hands=\(frame.hands.count)")
        latestFrame = frame
        framesReceived += 1
        inputMode = source
        lastLatencyMs = frame.latencyMs
    }

    // MARK: - Frame update

    /// Applies the newest tracking frame to every dinosaur. Call at display rate.
    ///
    /// The pose is extrapolated forward by the measured capture→analysis latency, so each
    /// dinosaur lands where its person is *now* rather than where they were when the frame
    /// that produced this pose was captured.
    public func update(dt: TimeInterval) {
        guard mode == .interacting else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let frame = latestFrame ?? TrackingFrame.empty(at: now)
        process(frame: frame, at: now, dt: dt, interactive: inputMode == .live)
    }

    /// Deterministic variant used by tests: applies an explicit tracking frame.
    public func apply(frame: TrackingFrame, dt: TimeInterval, time: TimeInterval) {
        guard mode == .interacting else { return }
        latestFrame = frame
        process(frame: frame, at: time, dt: dt, interactive: true)
    }

    private func process(frame: TrackingFrame, at now: TimeInterval, dt: TimeInterval, interactive: Bool) {
        let people = personTracker.update(frame: frame, timestamp: now)
        trackedPersonCount = people.count

        // The primary person is the oldest one still tracked; they keep the user-selected
        // dinosaur for as long as they are on stage.
        let primaryID = people.map(\.id).min()
        rebuildSlots(people: people, primaryID: primaryID)
        refreshStage()

        var primaryPose = DinosaurPose()
        for slot in slots {
            guard let personIndex = people.firstIndex(where: { $0.id == slot.personID }) else {
                continue
            }
            let person = people[personIndex]
            guard let rig = rigForSlot(slot) else { continue }

            // A briefly-missed person drives their dinosaur with an empty frame, so it
            // relaxes to idle instead of freezing mid-expression.
            let effectiveFrame = person.isPresent
                ? frameFor(person: person)
                : TrackingFrame.empty(at: frame.timestamp)

            var smoother = slotSmoother[slot.index] ?? AdaptivePoseSmoother()
            var compensator = slotCompensator[slot.index] ?? LatencyCompensator()
            let target = mapper.map(frame: effectiveFrame, time: now - person.firstSeen,
                                    species: rig.species)
            let compensated = compensator.extrapolate(target, timestamp: now,
                                                      latencyMs: frame.latencyMs)
            var pose = smoother.update(compensated, timestamp: now)
            if slot.personID == primaryID { spokenMotion?.apply(to:&pose,time:adventureTime) }
            slotSmoother[slot.index] = smoother
            slotCompensator[slot.index] = compensator
            stage.apply(pose: pose, toSlot: slot.index)
            fireRoarIfDue(slot: slot, pose: pose, rig: rig, now: now)

            if slot.personID == primaryID || slots.count == 1 {
                primaryPose = pose
            }
        }
        currentPose = primaryPose

        // Nobody on stage: the placeholder dinosaur in slot 0 still lives — it idles
        // (breathes, blinks) and marches in place, waiting for the first participant.
        if slots.isEmpty, let rig = stage.rig {
            let target = mapper.map(frame: TrackingFrame.empty(at: frame.timestamp),
                                    time: now, species: rig.species)
            var smoother = idleSmoother ?? AdaptivePoseSmoother()
            var pose = smoother.update(target, timestamp: now)
            spokenMotion?.apply(to:&pose,time:adventureTime)
            idleSmoother = smoother
            stage.apply(pose: pose, toSlot: 0)
            currentPose = pose
        }

        let step = max(0,min(dt,0.1))
        adventureTime += step
        if interactive, !gesturesPaused, lastGestureSample != frame.timestamp {
            lastGestureSample = frame.timestamp
            staleTime = 0
            let primary = people.first { $0.id == primaryID }
            let action = gestures.consume(primary,time:frame.timestamp)
            if let cue = gestures.observation, action != nil || adventureTime >= confirmedUntil {
                observed = cue
                observedUntil = adventureTime + (action == nil ? 0.22 : 0.85)
                if action != nil { confirmedUntil = adventureTime+0.55 }
            }
            if let action {
                perform(action)
                feedbackCue = gestures.observation
            }
            if stage.activeEffect == .christmas {
                let palms = primary?.hands.filter { !$0.victory && $0.openness > 0.58 && $0.confidence > 0.28 } ?? []
                if let last = lastHandCatch, !palms.contains(where: { hypot($0.position.x-last.x,$0.position.y-last.y)<0.13 }) {
                    lastHandCatch = nil
                }
                for hand in palms where lastHandCatch == nil {
                    if openGift(at:hand.position,byHand:true) { break }
                }
            }
        } else {
            staleTime += step
            if staleTime > 0.22 && gestures.turningReady { gestures.resetMotion() }
        }
        stage.updateShow(dt:step, turn:gestures.turnRate)
        if let move = spokenTurn {
            func curve(_ t:Double) -> Float {
                let u = Float(min(1,max(0,(t-move.time)/0.82)))
                return u*u*(3-2*u)
            }
            stage.rotate(byYaw:move.direction*(curve(adventureTime)-curve(adventureTime-step)) * .pi/3, elevation:0)
            if adventureTime-move.time >= 0.82 { spokenTurn = nil }
        }
        if let motion = spokenMotion, adventureTime-motion.start > 1.65 { spokenMotion = nil }
        if queuedGiftUntil > adventureTime && !gesturesPaused, let point = stage.giftCenters.first,
           openGift(at:point) { queuedGiftUntil = 0 }
        if autoSeasons && adventureTime >= nextSeason { advanceSeason() }
        if showTips && adventureTime >= nextTip {
            var options = StageTrick.allCases.dropLast().map { ($0.guide + " · " + $0.rawValue,$0.cue) }
            if inputMode != .simulated {
                options += [("双手举起张开，慢慢转肩 · 转动视角",.bothUp),
                            ("放下手，保持笑容 · 跳舞",.smile),("连续点头两次 · 弹跳",.doubleNod)]
            }
            if let choice = options.filter({ $0.0 != tip }).randomElement() {
                tip = choice.0
                tipCue = choice.1
            }
            nextTip = adventureTime+10
        }

        // Global status mirrors the primary person.
        if let primary = people.first(where: { $0.id == primaryID }) {
            faceVisible = primary.isPresent
        } else {
            faceVisible = false
        }
        handCount = people.reduce(0) { $0 + $1.hands.count }
    }

    /// Tracking frame for one person: their face, their hands, their body.
    private func frameFor(person: PersonTracker.Person) -> TrackingFrame {
        TrackingFrame(timestamp: 0, faces: [person.face],
                      bodies: person.body.map { [$0] } ?? [],
                      hands: person.hands, latencyMs: nil)
    }

    // MARK: - Slot assignment

    /// Person → slot policy. A person keeps their slot until they time out; freed slots are
    /// handed to newcomers lowest-first, so the centre is filled first and the sides spread
    /// out (less occlusion than clustering everyone in the centre).
    private func rebuildSlots(people: [PersonTracker.Person], primaryID: Int?) {
        let alive = Set(people.map(\.id))
        // Drop species and slots of people that are gone for good.
        for gone in speciesByPerson.keys.filter({ !alive.contains($0) }) {
            speciesByPerson.removeValue(forKey: gone)
            if let slot = slotByPerson.removeValue(forKey: gone) {
                slotSmoother.removeValue(forKey: slot)
                slotCompensator.removeValue(forKey: slot)
                roarTriggerBySlot.removeValue(forKey: slot)
                slots.removeAll { $0.personID == gone && $0.index == slot }
            }
        }

        for person in people {
            if slotByPerson[person.id] != nil { continue }
            // New participant: lowest free slot (0 centre, then sides).
            let usedSlots = Set(slotByPerson.values)
            let freeSlot = (0..<AppController.maxDinosaurs).first { !usedSlots.contains($0) }
            guard let slotIndex = freeSlot else { continue }   // stage is full: no new dinosaur

            // The first participant of the session gets the user-selected dinosaur; everyone
            // else gets a random one. Species never change once assigned.
            let species: DinosaurSpecies
            if speciesByPerson.isEmpty, let selected = self.species {
                species = selected
            } else {
                species = randomSpecies(excluding: Set(speciesByPerson.values.map(\.id)))
            }
            speciesByPerson[person.id] = species
            slotByPerson[person.id] = slotIndex
            slots.append(DinosaurSlotInfo(index: slotIndex, personID: person.id,
                                          speciesID: species.id, isPrimary: false))
        }

        // Refresh slot metadata (primary can change when the previous primary leaves) and
        // keep the list ordered by slot index.
        let trackedIDs = Set(people.map(\.id))
        slots = slots
            .filter { slot in trackedIDs.contains(slot.personID) }
            .map { slot in
                DinosaurSlotInfo(index: slot.index, personID: slot.personID,
                                 speciesID: speciesByPerson[slot.personID]?.id ?? slot.speciesID,
                                 isPrimary: slot.personID == primaryID)
            }
            .sorted { $0.index < $1.index }
    }

    /// Random species for a new participant, avoiding species already on stage so no two
    /// dinosaurs of the same kind show up together unless the catalogue is exhausted.
    private func randomSpecies(excluding usedIDs: Set<String>) -> DinosaurSpecies {
        let pool = DinosaurCatalog.all.filter { !usedIDs.contains($0.id) }
        let candidates = pool.isEmpty ? DinosaurCatalog.all : pool
        return candidates[Int(rng.next() % UInt64(candidates.count))]
    }

    /// The rig instance for a slot's species. Each slot needs its **own** rig instance: a
    /// rig is a scene sub-tree and can only be skinned and posed once.
    private func rigForSlot(_ slot: DinosaurSlotInfo) -> DinosaurRig? {
        guard let species = DinosaurCatalog.species(id: slot.speciesID) else { return nil }
        return loadRig(for: species)
    }

    /// Syncs the stage with the current slots. Called every frame; it only rebuilds the
    /// scene graph when the set of (slot, species) actually changed, so identical consecutive
    /// calls are free.
    ///
    /// While nobody is tracked (or the primary person has left), slot 0 still shows the
    /// user-selected dinosaur idling — entering the interaction screen must always show a
    /// dinosaur, matching the single-person behaviour.
    private var lastStageSignature: String = ""
    private func refreshStage() {
        var entries: [(Int, DinosaurRig?)] = []
        for slot in slots {
            entries.append((slot.index, rigForSlot(slot)))
        }
        var hasSlot0 = entries.contains { $0.0 == 0 }
        if !hasSlot0, let selected = species {
            entries.append((0, loadRig(for: selected)))
            hasSlot0 = true
        }
        let signature = entries.map { "\($0.0):\($0.1?.species.id ?? "-")" }.joined(separator: ",")
        guard signature != lastStageSignature else { return }
        lastStageSignature = signature
        stage.setDinosaurSlots(entries)
        notify()
    }

    // MARK: - Roar

    private func fireRoarIfDue(slot: DinosaurSlotInfo, pose: DinosaurPose,
                               rig: DinosaurRig, now: TimeInterval) {
        guard rig.hasJaw else { return }
        let trigger = roarTriggerBySlot[slot.index] ?? RoarTrigger()
        let fired = trigger.update(jawOpen: pose.jawOpen, now: now)
        roarTriggerBySlot[slot.index] = trigger
        guard fired else { return }
        TrackingDiagnostics.count("roar.fired", "slot=\(slot.index) species=\(slot.speciesID)")
        scheduleRoar(species: rig.species, attempt: 0)
    }

    /// Plays a roar through the scheduler: at most two at once, overlapping roars are
    /// attenuated, a roar that cannot start yet is retried after a short stagger and
    /// dropped if the stage stays full.
    private func scheduleRoar(species: DinosaurSpecies, attempt: Int) {
        let active = roarPlayer?.activeCount ?? 0
        guard let (delay, volume) = roarScheduler.request(
            now: ProcessInfo.processInfo.systemUptime,
            activeCount: active, delaysSoFar: attempt) else { return }
        let fileName = RoarSoundbank.fileName(for: species)
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.mode == .interacting, self.stage.slotSpeciesIDs.contains(species.id) else { return }
                self.scheduleRoar(species: species, attempt: attempt + 1)
            }
        } else {
            roarPlayer?.play(fileName: fileName, volume: volume)
        }
    }

    // MARK: - Zoom

    @discardableResult
    public func setZoom(_ scale: Float) -> Float {
        let value = stage.setZoom(scale)
        notify()
        return value
    }

    @discardableResult
    public func zoom(by factor: Float) -> Float {
        let value = stage.zoom(by: factor)
        notify()
        return value
    }

    @discardableResult
    public func stepZoom(_ direction: Int) -> Float {
        let value = stage.stepZoom(direction)
        notify()
        return value
    }

    public func resetZoom() {
        spokenTurn = nil
        gestures.resetMotion()
        stage.resetZoom()
        stage.resetOrbit()
        notify()
    }

    /// Menu tune on/off. The player may be a test double, which simply ignores this.
    public func setMenuMusic(_ active: Bool) {
        roarPlayer?.setMenuMusicActive(active)
    }

    public func syncMusic(enabled: Bool) {
        let track = mode == .selecting ? "bgm-menu" : backgroundTheme.map { "bgm-" + $0.id }
        roarPlayer?.setSoundtrack(enabled ? track : nil)
    }

    @discardableResult
    public func openGift(at point:CGPoint, byHand:Bool = false) -> Bool {
        guard mode == .interacting, !gesturesPaused, adventureTime >= giftLockUntil,
              stage.openGift(at:point,byHand:byHand) else { return false }
        giftsOpened += 1
        giftLockUntil = adventureTime + (byHand ? 0.78 : 0.28)
        if byHand { lastHandCatch = point }
        switch giftsOpened % 3 {
        case 1:
            perform(.jump)
            feedback = "接住礼物 1/3 · 弹跳惊喜"
        case 2:
            perform(.spin)
            feedback = "接住礼物 2/3 · 转一圈"
        default:
            if stage.guestIDs.isEmpty { perform(.guests) }
            perform(.dance)
            feedback = "集齐 3 份礼物 · 圣诞舞会"
        }
        feedbackCue = .catchGift
        if byHand {
            observed = .catchGift
            confirmedUntil = adventureTime+0.7
            observedUntil = adventureTime+0.9
        }
        feedbackUntil = adventureTime+2.2
        return true
    }

    public var effectsEnabled = true {
        didSet { if !effectsEnabled { stopEffects() } }
    }

    public func stopEffects() { roarPlayer?.playEffect(.clear) }

    @discardableResult
    public func playShutter() -> Bool { effectsEnabled && roarPlayer?.playEffect(.photo) == true }

    @discardableResult
    public func performVoice(_ command:VoiceCommand) -> Bool {
        guard mode == .interacting, !gesturesPaused else { return false }
        queuedGiftUntil = 0
        switch command {
        case .trick(let action):
            perform(action)
        case .motion(.catchGift):
            if stage.activeEffect != .christmas { perform(.christmas) }
            if let point = stage.giftCenters.first, openGift(at:point) { break }
            queuedGiftUntil = adventureTime+3.2
        case .motion(.turnLeft),.motion(.turnRight):
            spokenTurn = (adventureTime,command == .motion(.turnLeft) ? -1 : 1)
        case .motion(let cue):
            spokenMotion = SpokenMotion(cue:cue,start:adventureTime)
            if cue == .mouth && slots.isEmpty, let species { scheduleRoar(species:species,attempt:0) }
        case .nextScene: cycleBackground()
        case .resetView: resetZoom()
        case .seasons(let enabled): setSeasons(enabled)
        case .silence: return false // the microphone is owned by the view model
        }
        notify()
        return true
    }

    public func perform(_ action: StageTrick) {
        guard mode == .interacting else { return }
        if action != .photo && effectsEnabled { roarPlayer?.playEffect(action) }
        lastTrick = action
        feedbackCue = action.cue
        feedback = action.rawValue
        feedbackUntil = adventureTime+2.35
        switch action {
        case .christmas:
            lastHandCatch = nil
            if let scene = BackgroundFactory.themes.first(where: { $0.id == "christmas" }), backgroundTheme != scene {
                changeTheme(scene)
            }
            nextSeason = adventureTime+seasonSeconds
            stage.perform(action)
        case .photo:
            onGesturePhoto?()
        case .guests:
            let avoid = Set(stage.slotSpeciesIDs + stage.guestIDs)
            let cast = catalog.filter { !avoid.contains($0.id) }.shuffled(using:&rng)
            stage.perform(action, cast:Array(cast.prefix(4)))
            feedback = "四位小伙伴来啦"
        case .clear:
            spokenMotion = nil; spokenTurn = nil; queuedGiftUntil = 0
            giftsOpened = 0
            giftLockUntil = 0
            lastHandCatch = nil
            gestures.resetMotion()
            stage.perform(action)
        default:
            stage.perform(action)
        }
        notify()
    }

    public func setTips(_ enabled: Bool) {
        showTips = enabled
        nextTip = adventureTime
        notify()
    }

    public func setSeasonSeconds(_ seconds: Double) {
        seasonSeconds = max(1, min(120,seconds))
        nextSeason = adventureTime+seasonSeconds
        notify()
    }

    public func setSeasons(_ enabled: Bool) {
        guard mode == .interacting else { return }
        autoSeasons = enabled
        if enabled {
            seasonIndex = seasons.count-1
            advanceSeason()
        } else { notify() }
    }

    private func advanceSeason() {
        seasonIndex = (seasonIndex+1)%seasons.count
        let season = seasons[seasonIndex]
        nextSeason = adventureTime + max(1,seasonSeconds)
        if let theme = BackgroundFactory.themes.first(where:{ $0.id == season.1 }) {
            feedbackCue = nil
            feedback = season.0+" · "+theme.nameZh
            feedbackUntil = adventureTime+2.6
            changeTheme(theme)
        }
    }

    public func cycleBackground() {
        guard mode == .interacting, let old = backgroundTheme,
              let i = BackgroundFactory.themes.firstIndex(of: old) else { return }
        if autoSeasons { advanceSeason(); return }
        let options = BackgroundFactory.themes
        let next = options[(i + 1) % options.count]
        if next.id == "christmas" { perform(.christmas) }
        else { changeTheme(next) }
    }

    private func changeTheme(_ theme: BackgroundTheme) {
        if theme.id != "christmas" {
            queuedGiftUntil = 0
            giftsOpened = 0
            lastHandCatch = nil
            if stage.activeEffect == .christmas { stopEffects() }
        }
        backgroundTheme = theme
        lastThemeID = theme.id
        backgroundSeed = rng.next()
        stage.setBackground(theme: theme, seed: backgroundSeed)
        notify()
    }

    public var zoomScale: Float { stage.zoom.scale }

    // MARK: - Status

    /// A single user-facing hint, or nil when everything is fine.
    public var hint: String? {
        if mode == .selecting { return nil }
        if inputMode == .simulated, let stageMessage {
            return adventureTime >= feedbackUntil && !giftPrompt ? "演示 · 点「玩法」试试" + (tip.components(separatedBy:" · ").last ?? "互动") : stageMessage
        }
        if inputMode == .live && faceVisible, let stageMessage { return stageMessage }
        switch inputMode {
        case .simulated:
            return trackedPersonCount > 1
                ? "演示模式 · 模拟 \(trackedPersonCount) 人同台"
                : "演示模式 · 正在模拟表情和手势"
        case .none:
            switch cameraState {
            case .starting, .idle:
                return "正在启动摄像头…"
            case .permissionDenied:
                #if os(iOS)
                return "未获得摄像头权限。请在「设置 › 隐私与安全性 › 摄像头」中允许 HiDinosaur，或切换到演示模式。"
                #else
                return "未获得摄像头权限。请在「系统设置 › 隐私与安全性 › 摄像头」中允许 HiDinosaur。"
                #endif
            case .permissionRestricted:
                return "摄像头访问受系统限制，无法使用。"
            case .unavailable(let reason), .failed(let reason):
                return reason
            case .running:
                return nil
            }
        case .live:
            if !faceVisible {
                return "未检测到面部：请正对摄像头，并保持光线充足"
            }
            if handCount == 0 {
                return trackedPersonCount > 1
                    ? "已识别 \(trackedPersonCount) 人；举手可以和恐龙打招呼"
                    : "举起双手，和恐龙打个招呼吧"
            }
            return nil
        }
    }

    /// True when the current input is simulated rather than a real camera.
    public var isSimulated: Bool { inputMode == .simulated }

    private func notify() {
        if Thread.isMainThread {
            onChange?()
        } else {
            DispatchQueue.main.async { [weak self] in self?.onChange?() }
        }
    }
}
