import Foundation
#if os(macOS)
import AppKit
#endif
import AVFoundation

/// Asset names follow the Blender roster. Each model has its own edited performance.
public enum RoarSoundbank {
    public static let all = DinosaurCatalog.all.map(fileName)
    public static func fileName(for species: DinosaurSpecies) -> String {
        "roar-" + (species.id.hasPrefix("gen-") ? String(species.id.dropFirst(4)) : species.id)
    }
}

/// Decides when a dinosaur roars. Pure state machine, no audio involved.
///
/// A roar fires when the jaw crosses from clearly closed to clearly open. Hysteresis keeps
/// a mouth held open from retriggering, and the cooldown blocks double-fires when the jaw
/// value jitters around the thresholds.
public final class RoarTrigger {
    /// Jaw value below which the mouth counts as closed (re-arms the trigger).
    public var closedThreshold: Float = 0.22
    /// Jaw value above which the mouth counts as open (fires once per closing→opening cycle).
    public var openThreshold: Float = 0.50
    /// Minimum time between two roars of the same dinosaur.
    public var cooldown: TimeInterval = 0.45

    private var armed = true
    private var lastFired: TimeInterval = -.infinity

    public init() {}

    public func reset() {
        armed = true
        lastFired = -.infinity
    }

    /// Feeds one jaw value. Returns true exactly once per closed→open crossing.
    public func update(jawOpen: Float, now: TimeInterval) -> Bool {
        if armed && jawOpen >= openThreshold && now - lastFired >= cooldown {
            armed = false
            lastFired = now
            return true
        }
        if jawOpen <= closedThreshold {
            armed = true
        }
        return false
    }
}

/// Limits how many roars sound at once. Pure decision logic, testable without audio.
///
/// Policy: at most `maxConcurrent` roars play at the same time. When the limit is reached,
/// a new roar is delayed by `staggerDelay` seconds (the engine re-asks then); a roar that
/// starts on top of others is attenuated so the sum stays listenable.
public final class RoarScheduler {
    public var maxConcurrent: Int = 2
    public var staggerDelay: TimeInterval = 0.20
    /// Volume of a roar that overlaps `n` already playing roars (n = 0 → 1.0).
    public var overlapVolume: [Float] = [1.0, 0.65, 0.45, 0.35]

    public init() {}

    /// Returns nil when the request should be dropped (it has already been delayed
    /// `maxDelays` times and the stage is still full), otherwise delay + volume.
    public func request(now: TimeInterval, activeCount: Int, delaysSoFar: Int = 0,
                        maxDelays: Int = 3) -> (delay: TimeInterval, volume: Float)? {
        guard activeCount < maxConcurrent else {
            guard delaysSoFar < maxDelays else { return nil }
            return (staggerDelay, volume(forOverlapping: maxConcurrent - 1))
        }
        return (0, volume(forOverlapping: activeCount))
    }

    public func volume(forOverlapping count: Int) -> Float {
        guard count >= 0, count < overlapVolume.count else { return overlapVolume.last ?? 0.35 }
        return overlapVolume[count]
    }
}

/// Plays roar audio files. One player instance per file, prepared ahead of time so the
/// first roar does not pay the file-open cost.
public protocol RoarSoundPlaying: AnyObject {
    /// Starts playback of `fileName` (without extension) at `volume` (0…1).
    /// Returns false when the file is missing or could not be played.
    @discardableResult
    func play(fileName: String, volume: Float) -> Bool
    /// Number of currently playing roars.
    var activeCount: Int { get }
    /// Looping menu music. Default implementation does nothing, so test doubles need not
    /// implement it.
    func setMenuMusicActive(_ active: Bool)
    func setSoundtrack(_ name: String?)
    @discardableResult func playEffect(_ trick: StageTrick) -> Bool
}

extension RoarSoundPlaying {
    @discardableResult public func playEffect(_ trick: StageTrick) -> Bool { false }
    public func setMenuMusicActive(_ active: Bool) {}
    public func setSoundtrack(_ name: String?) { setMenuMusicActive(name == "bgm-menu") }
}

/// Real audio engine. Runs fine headless (no audible output device is required to construct
/// it; playback silently goes nowhere when the system has no output).
///
/// Each sound file owns a small pool of players: re-triggering the same roar while it is
/// still sounding must not cut the previous playback short.
public final class RoarAudioEngine: NSObject, RoarSoundPlaying {

    public static let shared = RoarAudioEngine()

    /// Players per file — enough for the two-concurrent limit plus one delayed retry.
    private static let poolSize = 3

    private var pools: [String: [AVAudioPlayer]] = [:]
    private var active: [AVAudioPlayer] = []
    private let lock = NSLock()

    override public init() {
        super.init()
    }

    // All player state is protected by lock, including delegate callbacks.
    private var music: AVAudioPlayer?
    private var fading: AVAudioPlayer?
    private var track: String?
    private var ducked = false
    private var cues: [StageTrick.Channel:(action:StageTrick, player:AVAudioPlayer)] = [:]
    private var fadingCues: [StageTrick.Channel:AVAudioPlayer] = [:]

    public var playingEffects: Set<StageTrick> {
        lock.withLock { Set(cues.values.filter { $0.player.isPlaying }.map { $0.action }) }
    }

    private func retire(_ channel: StageTrick.Channel) {
        guard let old = cues.removeValue(forKey:channel)?.player else { return }
        fadingCues.removeValue(forKey:channel)?.stop()
        if !old.isPlaying { return }
        fadingCues[channel] = old
        old.setVolume(0,fadeDuration:0.15)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.17) { [weak self,weak old] in
            guard let self, let old else { return }
            self.lock.withLock {
                if self.fadingCues[channel] === old {
                    self.fadingCues.removeValue(forKey:channel)?.stop()
                }
            }
        }
    }

    @discardableResult
    public func playEffect(_ trick: StageTrick) -> Bool {
        lock.withLock {
            guard let name = trick.soundName else {
                for key in Array(cues.keys) { retire(key) }
                return true
            }
            let channel = trick.channel
            retire(channel)
            guard let url = ResourceLocator.soundURL(named:name),
                  let next = try? AVAudioPlayer(contentsOf:url) else { return false }
            let volume = channel.volume(ducked:ducked)
            let fade = trick == .snow || trick == .rain
            next.volume = fade ? 0 : volume
            guard next.play() else { return false }
            if fade { next.setVolume(volume,fadeDuration:0.24) }
            cues[channel] = (trick,next)
            return true
        }
    }

    public var currentTrack: String? { lock.withLock { track } }
    public var isDucked: Bool { lock.withLock { ducked } }

    private func pooledPlayer(fileName: String) -> AVAudioPlayer? {
        if let player = pools[fileName]?.first(where: { !$0.isPlaying }) { return player }
        guard (pools[fileName]?.count ?? 0) < Self.poolSize,
              let url = ResourceLocator.soundURL(named: fileName),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.prepareToPlay()
        player.delegate = self
        pools[fileName, default: []].append(player)
        return player
    }

    private var musicLevel: Float { track == "bgm-menu" ? 0.38 : 0.32 }

    private func balance() {
        active.removeAll { !$0.isPlaying }
        let speaking = !active.isEmpty
        guard ducked != speaking else { return }
        ducked = speaking
        if speaking { fading?.stop() }
        for (channel,cue) in cues where cue.player.isPlaying {
            cue.player.setVolume(channel.volume(ducked:speaking),fadeDuration:speaking ? 0.045 : 0.44)
        }
        music?.setVolume(speaking ? 0.055 : musicLevel, fadeDuration: speaking ? 0.045 : 0.62)
    }

    @discardableResult
    public func play(fileName: String, volume: Float) -> Bool {
        lock.withLock {
            active.removeAll { !$0.isPlaying }
            guard let player = pooledPlayer(fileName: fileName) else { return false }
            player.currentTime = 0
            // Leave headroom for two calls, one at 65%, plus the ducked score.
            player.volume = min(max(volume, 0), 1) * 0.74
            let ok = player.play()
            if ok { active.append(player) }
            balance()
            return ok
        }
    }

    public var activeCount: Int {
        lock.withLock { balance(); return active.count }
    }

    public func setMenuMusicActive(_ active: Bool) {
        setSoundtrack(active ? "bgm-menu" : nil)
    }

    public func setSoundtrack(_ name: String?) {
        lock.withLock {
            if name == track && (name == nil || music?.isPlaying == true) { return }
            fading?.stop()
            fading = music
            if let old = music {
                old.setVolume(0, fadeDuration: 0.36)
                DispatchQueue.main.asyncAfter(deadline: .now()+0.39) { [weak self, weak old] in
                    guard let self, let old else { return }
                    self.lock.withLock {
                        if self.fading === old { old.stop(); self.fading = nil }
                    }
                }
            }
            track = nil
            music = nil
            guard let name, let url = ResourceLocator.soundURL(named: name),
                  let next = try? AVAudioPlayer(contentsOf: url) else { return }
            next.numberOfLoops = -1
            next.volume = 0.001
            guard next.play() else { return }
            music = next
            track = name
            balance()
            next.setVolume(ducked ? 0.055 : musicLevel, fadeDuration: 0.44)
        }
    }

    public var isMenuMusicPlayingForTesting: Bool {
        lock.withLock { track == "bgm-menu" && music?.isPlaying == true }
    }

    public func stopAllForTesting() {
        lock.withLock {
            for cue in cues.values { cue.player.stop() }
            for player in fadingCues.values { player.stop() }
            cues = [:]
            fadingCues = [:]
            for player in active { player.stop() }
            active.removeAll()
            music?.stop()
            fading?.stop()
            track = nil
            music = nil
            fading = nil
            ducked = false
        }
    }
}

extension RoarAudioEngine: AVAudioPlayerDelegate {
    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        lock.withLock { balance() }
    }
}

extension StageTrick {
    public var soundName: String? {
        switch self {
        case .clear: return nil
        case .christmas: return "fx-christmas"
        case .rain: return "fx-rain"
        case .snow: return "fx-snow"
        case .fireworks: return "fx-fireworks"
        case .bubbles: return "fx-bubbles"
        case .petals: return "fx-petals"
        case .hearts: return "fx-hearts"
        case .jump: return "fx-jump"
        case .dance: return "fx-dance"
        case .guests: return "fx-guests"
        case .grow: return "fx-grow"
        case .shrink: return "fx-shrink"
        case .spin: return "fx-spin"
        case .photo: return "fx-photo"
        }
    }

    enum Channel {
        case particles, motion, shutter
        func volume(ducked: Bool) -> Float {
            switch self {
            case .particles: return ducked ? 0.11 : 0.49
            case .motion: return ducked ? 0.16 : 0.52
            case .shutter: return ducked ? 0.43 : 0.72
            }
        }
    }
    var channel: Channel {
        switch self {
        case .rain, .snow, .fireworks, .bubbles, .petals, .hearts, .christmas: return .particles
        case .photo: return .shutter
        default: return .motion
        }
    }
}
