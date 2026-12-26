import Foundation
import CoreGraphics

/// Turns a stream of multi-person tracking frames into **stable identities**.
///
/// Detection alone is frame-local: Vision reports "a face here, a face there" with no notion
/// of who is who. Re-assigning dinosaurs by detection order every frame would make dinosaurs
/// swap species and jump slots whenever two people move, so this tracker keeps one record per
/// person and matches detections to records by proximity.
///
/// Matching is greedy nearest-first with a maximum capture radius. A person who disappears
/// for a moment (leaned behind someone, partial occlusion, a dropped detection) keeps their
/// identity for `identityTimeout` seconds; only after that is the record closed and the slot
/// freed by the controller. While missing, the record still carries its last known face so
/// the dinosaur holds a relaxed pose instead of freezing mid-expression.
public final class PersonTracker {

    /// One tracked person with a stable id.
    public struct Person: Equatable {
        /// Stable within one interaction session; ids are never reused.
        public let id: Int
        /// Last observed face. Stale (from `lastSeen`) when `missingFor > 0`.
        public var face: FaceSample
        /// Hands assigned to this person (nearest-face heuristic).
        public var hands: [HandSample]
        /// Body joints assigned to this person, when the source provides them.
        public var body: BodySample?
        public var firstSeen: TimeInterval
        public var lastSeen: TimeInterval
        /// Seconds since the last successful match. 0 for a person seen in the current frame.
        public var missingFor: TimeInterval
        /// True when this person was matched to a detection in the latest frame.
        public var isPresent: Bool { missingFor == 0 }

        public init(id: Int, face: FaceSample, hands: [HandSample], body: BodySample?,
                    firstSeen: TimeInterval, lastSeen: TimeInterval, missingFor: TimeInterval) {
            self.id = id
            self.face = face
            self.hands = hands
            self.body = body
            self.firstSeen = firstSeen
            self.lastSeen = lastSeen
            self.missingFor = missingFor
        }
    }

    /// How long an unseen person keeps their identity (and their dinosaur).
    public var identityTimeout: TimeInterval = 1.2
    /// Maximum face-centroid travel (fraction of the frame) that still counts as the same
    /// person between two frames. At 30 fps a person rarely moves further than 0.2/frame.
    public var matchDistance: CGFloat = 0.24
    /// A face smaller than this fraction of the frame area is treated as background noise.
    public var minimumFaceArea: CGFloat = 0.008

    private var people: [Person] = []
    private var nextID = 0
    private var lastUpdate: TimeInterval = 0

    public init() {}

    /// Currently tracked people, ordered by id (oldest first).
    public var all: [Person] { people }

    public func reset() {
        people = []
        nextID = 0
        lastUpdate = 0
    }

    /// Feeds one frame and returns the tracked people after the update.
    @discardableResult
    public func update(frame: TrackingFrame, timestamp: TimeInterval) -> [Person] {
        let dt = lastUpdate == 0 ? 0 : max(0, min(timestamp - lastUpdate, 1.0))
        lastUpdate = timestamp

        // Candidate faces: big enough to be a real participant, largest first.
        let candidates = frame.faces
            .filter { $0.boundingBox.width * $0.boundingBox.height >= minimumFaceArea }
            .sorted { $0.boundingBox.width * $0.boundingBox.height
                        > $1.boundingBox.width * $1.boundingBox.height }

        var matchedPerson: [Int: Bool] = [:]
        var handsByPerson: [Int: [HandSample]] = [:]
        var bodyByPerson: [Int: BodySample] = [:]

        // 1. Faces → people (greedy, nearest pair first).
        struct Pair { let personIndex: Int; let faceIndex: Int; let distance: CGFloat }
        var pairs: [Pair] = []
        for (pi, person) in people.enumerated() {
            for (fi, face) in candidates.enumerated() {
                let d = CGPointDistance(person.face.boundingBox.center, face.boundingBox.center)
                if d <= matchDistance {
                    pairs.append(Pair(personIndex: pi, faceIndex: fi, distance: d))
                }
            }
        }
        pairs.sort { $0.distance < $1.distance }
        var takenPerson = Set<Int>()
        var takenFace = Set<Int>()
        for pair in pairs where !takenPerson.contains(pair.personIndex) && !takenFace.contains(pair.faceIndex) {
            takenPerson.insert(pair.personIndex)
            takenFace.insert(pair.faceIndex)
            let face = candidates[pair.faceIndex]
            people[pair.personIndex].face = face
            people[pair.personIndex].lastSeen = timestamp
            people[pair.personIndex].missingFor = 0
            matchedPerson[pair.personIndex] = true
        }

        // 2. Unmatched faces → new people.
        for (fi, face) in candidates.enumerated() where !takenFace.contains(fi) {
            let person = Person(id: nextID, face: face, hands: [], body: nil,
                                firstSeen: timestamp, lastSeen: timestamp, missingFor: 0)
            nextID += 1
            people.append(person)
            matchedPerson[people.count - 1] = true
        }

        // 3. Bodies → nearest person by face centre (or torso centre as fallback).
        for body in frame.bodies {
            let target = body.position(of: .nose) ?? body.centre ?? faceCentreFallback(frame)
            guard let pi = nearestPersonIndex(to: target) else { continue }
            if bodyByPerson[pi] == nil { bodyByPerson[pi] = body }
        }

        // 4. Hands → nearest person, matched by global greedy pairing (cheapest pair first,
        //    one hand feeds one dinosaur, at most two hands per person). Hand-by-hand greedy
        //    would let a hand standing between two people repeatedly go to the same one.
        struct HandPair { let handIndex: Int; let personIndex: Int; let distance: CGFloat }
        var handPairs: [HandPair] = []
        for (hi, hand) in frame.hands.enumerated() {
            for (pi, person) in people.enumerated() {
                let centre = person.face.boundingBox.center
                let d = CGPointDistance(centre, hand.position)
                if d <= 0.6 {
                    handPairs.append(HandPair(handIndex: hi, personIndex: pi, distance: d))
                }
            }
        }
        handPairs.sort { $0.distance < $1.distance }
        var handAssigned = Set<Int>()
        var personHandCount: [Int: Int] = [:]
        for pair in handPairs
        where !handAssigned.contains(pair.handIndex)
                && (personHandCount[pair.personIndex] ?? 0) < 2 {
            if handsByPerson[pair.personIndex] == nil { handsByPerson[pair.personIndex] = [] }
            handsByPerson[pair.personIndex]!.append(frame.hands[pair.handIndex])
            handAssigned.insert(pair.handIndex)
            personHandCount[pair.personIndex, default: 0] += 1
        }

        // 5. Age and prune.
        var survivors: [Person] = []
        for i in 0..<people.count {
            if matchedPerson[i] != true {
                people[i].missingFor += dt
                // The held face relaxes: an expression frozen for a second looks broken.
                people[i].face.jawOpen = 0
                people[i].face.smile = 0
            } else {
                // Assign screen sides within each participant, even off centre.
                var hands = (handsByPerson[i] ?? []).sorted { $0.position.x < $1.position.x }
                for j in hands.indices {
                    let onLeft = hands.count == 2 ? j == 0 : hands[j].position.x < people[i].face.boundingBox.midX
                    hands[j].side = onLeft ? .left : .right
                }
                people[i].hands = hands
                people[i].body = bodyByPerson[i]
            }
            if people[i].missingFor <= identityTimeout {
                survivors.append(people[i])
            }
        }
        people = survivors
        return people
    }

    private func nearestPersonIndex(to point: CGPoint) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (i, person) in people.enumerated() {
            // The face is the identity anchor: hands are usually raised near head height,
            // while a torso centre can sit far below them and would break the match.
            let centre = person.face.boundingBox.center
            let d = CGPointDistance(centre, point)
            if best == nil || d < best!.distance { best = (i, d) }
        }
        guard let best, best.distance <= 0.6 else { return nil }
        return best.index
    }

    private func faceCentreFallback(_ frame: TrackingFrame) -> CGPoint {
        frame.faces.first?.boundingBox.center ?? CGPoint(x: 0.5, y: 0.5)
    }
}

private func CGPointDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
}

extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}
