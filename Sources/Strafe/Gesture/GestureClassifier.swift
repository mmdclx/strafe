import Foundation
import CoreGraphics

enum TouchPhase: String {
    case starting
    case making
    case touching
    case breaking
    case lingering
    case leaving
    case hovering

    var isDown: Bool {
        self == .making || self == .touching
    }

    var isEnding: Bool {
        self == .breaking || self == .leaving
    }
}

struct TouchSample {
    let id: Int
    let position: CGPoint
    let phase: TouchPhase
}

struct TouchDebugInfo {
    let id: Int
    let position: CGPoint
    let phase: TouchPhase
    let movedBeyondRest: Bool
    let movedBeyondScroll: Bool
    let travel: CGFloat
}

struct GestureDebugState {
    let touches: [TouchDebugInfo]
    let restingId: Int?
    let tapCandidateId: Int?
    let tapCandidateDeltaX: Float?
    let tapCandidateTravel: CGFloat?
    let restingTravel: CGFloat?
    let scrollSuppressed: Bool
    let lastTriggerAge: TimeInterval
    let tapLocked: Bool
    let tapCandidateAge: TimeInterval?
    let restingMissingAge: TimeInterval?
    // Present only on a recognized release frame, before the tapping contact is removed.
    var recognizedContact: CGPoint? = nil
}

final class GestureClassifier {
    private struct TouchInfo {
        let id: Int
        let startPosition: CGPoint
        var position: CGPoint
        var travel: CGFloat
        let downTime: TimeInterval
        var phase: TouchPhase
        var movedBeyondRest: Bool
        var movedBeyondScroll: Bool
    }

    private struct TapCandidate {
        let id: Int
        let restingId: Int
        let deltaX: Float
        let downTime: TimeInterval
    }

    private var activeTouches: [Int: TouchInfo] = [:]
    private var restingTouchId: Int?
    private var restingPosition: CGPoint?
    private var tapCandidate: TapCandidate?
    private var tapWaitingForRearm: Int?
    private var scrollSuppressed = false
    private var scrollSuppressedUntil: TimeInterval?
    private var lastTriggerTime: TimeInterval = 0
    private var tapLocked = false
    private var tapRearmAt: TimeInterval?
    private var restingMissingSince: TimeInterval?

    func process(samples: [TouchSample], now: TimeInterval, includeDebugState: Bool) -> (GestureEvent?, GestureDebugState?) {
        if samples.isEmpty {
            resetState()
            return (nil, includeDebugState ? debugState(now: now) : nil)
        }

        var currentIds = Set<Int>()
        currentIds.reserveCapacity(samples.count)
        var downIds: [Int] = []
        downIds.reserveCapacity(samples.count)
        var newDownId: Int?

        for sample in samples {
            currentIds.insert(sample.id)
            let previous = activeTouches[sample.id]
            let beganContact = sample.phase.isDown && previous?.phase.isDown != true
            if sample.phase.isDown {
                downIds.append(sample.id)
            }
            if beganContact {
                newDownId = sample.id
            }

            // A contact can enter range before pressing down, or press again with the same ID.
            if var info = previous, !beganContact {
                let travel = distance(sample.position, info.startPosition)
                if travel > CGFloat(AppConstants.restingMovementThreshold) {
                    info.movedBeyondRest = true
                }
                if travel > CGFloat(AppConstants.scrollMovementThreshold) {
                    info.movedBeyondScroll = true
                }

                info.position = sample.position
                info.travel = travel
                info.phase = sample.phase
                activeTouches[sample.id] = info
            } else {
                activeTouches[sample.id] = TouchInfo(
                    id: sample.id,
                    startPosition: sample.position,
                    position: sample.position,
                    travel: 0,
                    downTime: now,
                    phase: sample.phase,
                    movedBeyondRest: false,
                    movedBeyondScroll: false
                )
            }
        }

        var endedIds: [Int] = []
        endedIds.reserveCapacity(max(activeTouches.count - currentIds.count, 0))
        for id in activeTouches.keys where !currentIds.contains(id) {
            endedIds.append(id)
        }

        if downIds.count >= 2 {
            var movingTouches = 0
            for id in downIds where activeTouches[id]?.movedBeyondScroll == true {
                movingTouches += 1
                if movingTouches >= 2 {
                    scrollSuppressedUntil = now + AppConstants.scrollSuppressionSeconds
                    tapCandidate = nil
                    if tapLocked {
                        tapRearmAt = scrollSuppressedUntil
                    }
                    break
                }
            }
        }
        scrollSuppressed = scrollSuppressedUntil.map { now < $0 } ?? false
        if downIds.count <= 1 && !scrollSuppressed {
            scrollSuppressedUntil = nil
        }

        if tapCandidate == nil, let tapRearmAt, now >= tapRearmAt {
            tapLocked = false
            self.tapRearmAt = nil
        }

        var triggeredEvent: GestureEvent?
        var recognizedContact: CGPoint?

        if let candidate = tapCandidate {
            let originalRestIsDown = downIds.contains(candidate.restingId)
            let tapIsDown = downIds.contains(candidate.id)
            let expectedDownCount = tapIsDown ? 2 : 1
            if !originalRestIsDown || downIds.count != expectedDownCount {
                tapCandidate = nil
                scheduleTapRearm(now: now, restingIsDown: originalRestIsDown)
            } else if !tapIsDown {
                if shouldTriggerTap(candidate: candidate, now: now) {
                    triggeredEvent = candidate.deltaX < 0 ? .left : .right
                    if includeDebugState { recognizedContact = activeTouches[candidate.id]?.position }
                    lastTriggerTime = now
                }
                tapCandidate = nil
                scheduleTapRearm(now: now, restingIsDown: true)
            }
        }

        // Acquire or replace an anchor only when there is a single down contact.
        let soleContact = downIds.count == 1 ? activeTouches[downIds[0]] : nil
        if let restingId = restingTouchId, downIds.contains(restingId) {
            restingPosition = activeTouches[restingId]?.position
            restingMissingSince = nil
        } else if let soleContact,
                  restingPosition.map({ distance(soleContact.position, $0) <= AppConstants.restingReacquireThreshold }) ?? true {
            restingTouchId = soleContact.id
            restingPosition = soleContact.position
            restingMissingSince = nil
        } else if restingTouchId != nil {
            let missingSince = restingMissingSince ?? now
            restingMissingSince = missingSince
            if now - missingSince > AppConstants.restingGraceSeconds {
                restingTouchId = nil
                restingPosition = nil
                restingMissingSince = nil
            }
        }

        for endedId in endedIds {
            activeTouches.removeValue(forKey: endedId)
        }

        let restingIsDown = restingTouchId.map { downIds.contains($0) } ?? false
        let waitingTapId = tapWaitingForRearm
        tapWaitingForRearm = nil
        let minimumRestAge = max(AppConstants.restingMinAgeSeconds, AppConstants.tapMinDelaySeconds)
        if let restingId = restingTouchId,
           restingIsDown,
           let restingInfo = activeTouches[restingId],
           downIds.count == 2,
           let tapId = newDownId ?? waitingTapId, tapId != restingId,
           downIds.contains(tapId),
           let tapInfo = activeTouches[tapId],
           newDownId != nil || (tapInfo.phase == .making && !tapInfo.movedBeyondRest),
           !scrollSuppressed,
           tapCandidate == nil,
           !restingInfo.movedBeyondRest,
           tapInfo.downTime - restingInfo.downTime >= minimumRestAge {
            if tapLocked {
                // A new pair can wait out rearm while the second contact is still beginning.
                if tapInfo.phase == .making {
                    tapWaitingForRearm = tapId
                }
            } else {
                let deltaX = Float(tapInfo.position.x - restingInfo.position.x)
                tapCandidate = TapCandidate(id: tapId, restingId: restingId, deltaX: deltaX, downTime: tapInfo.downTime)
                tapLocked = true
            }
        }

        if let candidate = tapCandidate,
           let candidateInfo = activeTouches[candidate.id] {
            if candidateInfo.movedBeyondScroll || candidateInfo.travel > CGFloat(AppConstants.tapCandidateMaxTravel) {
                tapCandidate = nil
                scrollSuppressedUntil = now + AppConstants.scrollSuppressionSeconds
                scrollSuppressed = true
                scheduleTapRearm(now: now, restingIsDown: restingIsDown, delay: AppConstants.scrollSuppressionSeconds)
            }
        }

        if let candidate = tapCandidate,
           now - candidate.downTime > AppConstants.tapMaxDurationSeconds {
            tapCandidate = nil
            scheduleTapRearm(now: now, restingIsDown: restingIsDown)
        }

        var snapshot = includeDebugState ? debugState(now: now) : nil
        snapshot?.recognizedContact = recognizedContact
        return (triggeredEvent, snapshot)
    }

    private func shouldTriggerTap(candidate: TapCandidate, now: TimeInterval) -> Bool {
        PerformanceMetrics.shared.recordGestureCandidateEvaluation()
        guard let candidateInfo = activeTouches[candidate.id] else { return false }
        guard let restingInfo = activeTouches[candidate.restingId], !restingInfo.movedBeyondRest else { return false }
        guard candidateInfo.travel <= CGFloat(AppConstants.tapCandidateMaxTravel) else { return false }
        guard now - lastTriggerTime >= AppConstants.cooldownSeconds else { return false }
        guard now - candidate.downTime <= AppConstants.tapMaxDurationSeconds else { return false }
        guard abs(candidate.deltaX) >= AppConstants.minTapDelta else { return false }
        guard !scrollSuppressed else { return false }

        return true
    }

    private func scheduleTapRearm(now: TimeInterval, restingIsDown: Bool, delay: TimeInterval? = nil) {
        let resolvedDelay = delay ?? (restingIsDown ? AppConstants.tapRearmSeconds : AppConstants.tapReleaseGraceSeconds)
        tapRearmAt = now + resolvedDelay
    }

    private func resetState() {
        activeTouches.removeAll()
        restingTouchId = nil
        restingPosition = nil
        tapCandidate = nil
        tapWaitingForRearm = nil
        scrollSuppressed = false
        scrollSuppressedUntil = nil
        tapLocked = false
        tapRearmAt = nil
        restingMissingSince = nil
    }

    private func debugState(now: TimeInterval) -> GestureDebugState {
        let touches = activeTouches.values.map { info in
            TouchDebugInfo(
                id: info.id,
                position: info.position,
                phase: info.phase,
                movedBeyondRest: info.movedBeyondRest,
                movedBeyondScroll: info.movedBeyondScroll,
                travel: info.travel
            )
        }
        let lastTriggerAge = lastTriggerTime > 0 ? now - lastTriggerTime : -1
        let tapCandidateAge = tapCandidate.map { now - $0.downTime }
        let restingMissingAge = restingMissingSince.map { now - $0 }
        let tapCandidateTravel = tapCandidate.flatMap { activeTouches[$0.id]?.travel }
        let restingTravel = restingTouchId.flatMap { activeTouches[$0]?.travel }
        return GestureDebugState(
            touches: touches,
            restingId: restingTouchId,
            tapCandidateId: tapCandidate?.id,
            tapCandidateDeltaX: tapCandidate?.deltaX,
            tapCandidateTravel: tapCandidateTravel,
            restingTravel: restingTravel,
            scrollSuppressed: scrollSuppressed,
            lastTriggerAge: lastTriggerAge,
            tapLocked: tapLocked,
            tapCandidateAge: tapCandidateAge,
            restingMissingAge: restingMissingAge
        )
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
