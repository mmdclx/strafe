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

    var isBeginning: Bool {
        self == .starting || self == .making
    }

    var isEnding: Bool {
        self == .breaking || self == .leaving
    }

    var isStable: Bool {
        self == .touching || self == .lingering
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
        var lastUpdate: TimeInterval
        var phase: TouchPhase
        var lastPhase: TouchPhase?
        var movedBeyondRest: Bool
        var movedBeyondScroll: Bool
    }

    private struct TapCandidate {
        let id: Int
        let deltaX: Float
        let downTime: TimeInterval
    }

    private var activeTouches: [Int: TouchInfo] = [:]
    private var restingTouchId: Int?
    private var restingPosition: CGPoint?
    private var restingDownTime: TimeInterval?
    private var tapCandidate: TapCandidate?
    private var scrollSuppressed = false
    private var scrollSuppressedUntil: TimeInterval?
    private var lastTriggerTime: TimeInterval = 0
    private var tapLocked = false
    private var tapRearmAt: TimeInterval?
    private var restingMissingSince: TimeInterval?
    private let closeTabGesture = CloseTabGestureRecognizer()

    func process(samples: [TouchSample], now: TimeInterval, includeDebugState: Bool) -> (GestureEvent?, GestureDebugState?) {
        let closeTab = closeTabGesture.process(samples: samples, now: now)
        if samples.isEmpty {
            resetState()
            return (nil, includeDebugState ? debugState(now: now) : nil)
        }

        var currentIds = Set<Int>()
        currentIds.reserveCapacity(samples.count)
        var newIds: [Int] = []
        newIds.reserveCapacity(samples.count)

        for sample in samples {
            currentIds.insert(sample.id)
            if var info = activeTouches[sample.id] {
                let travel = distance(sample.position, info.startPosition)
                if travel > CGFloat(AppConstants.restingMovementThreshold) {
                    info.movedBeyondRest = true
                }
                if travel > CGFloat(AppConstants.scrollMovementThreshold) {
                    info.movedBeyondScroll = true
                }

                info.position = sample.position
                info.travel = travel
                info.lastUpdate = now
                info.lastPhase = info.phase
                info.phase = sample.phase
                activeTouches[sample.id] = info
            } else {
                activeTouches[sample.id] = TouchInfo(
                    id: sample.id,
                    startPosition: sample.position,
                    position: sample.position,
                    travel: 0,
                    downTime: now,
                    lastUpdate: now,
                    phase: sample.phase,
                    lastPhase: nil,
                    movedBeyondRest: false,
                    movedBeyondScroll: false
                )
                newIds.append(sample.id)
            }
        }

        var endedIds: [Int] = []
        endedIds.reserveCapacity(max(activeTouches.count - currentIds.count, 0))
        for id in activeTouches.keys where !currentIds.contains(id) {
            endedIds.append(id)
        }

        if currentIds.count >= 2 {
            var movingTouches = 0
            for info in activeTouches.values where info.movedBeyondScroll {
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
        if currentIds.count <= 1 && !scrollSuppressed {
            scrollSuppressedUntil = nil
        }

        if tapCandidate == nil, let tapRearmAt, now >= tapRearmAt {
            tapLocked = false
            self.tapRearmAt = nil
        }

        if restingTouchId == nil {
            if let stable = oldestStableTouch() {
                restingTouchId = stable.id
                restingPosition = stable.position
                restingDownTime = stable.downTime
            } else if let earliest = oldestTouch() {
                restingTouchId = earliest.id
                restingPosition = earliest.position
                restingDownTime = earliest.downTime
            }
        }

        if let restingId = restingTouchId, !currentIds.contains(restingId) {
            if let restingPosition,
               let closest = closestTouch(to: restingPosition),
               distance(closest.position, restingPosition) <= AppConstants.restingReacquireThreshold {
                restingTouchId = closest.id
                restingDownTime = closest.downTime
                self.restingPosition = closest.position
                restingMissingSince = nil
            } else {
                if restingMissingSince == nil {
                    restingMissingSince = now
                }
                if let missingSince = restingMissingSince,
                   now - missingSince > AppConstants.restingGraceSeconds {
                    restingTouchId = nil
                    restingDownTime = nil
                    restingPosition = nil
                    tapCandidate = nil
                    tapLocked = false
                    tapRearmAt = nil
                    restingMissingSince = nil
                }
            }
        } else if let restingId = restingTouchId, let restingInfo = activeTouches[restingId] {
            restingMissingSince = nil
            restingPosition = restingInfo.position
            restingDownTime = restingInfo.downTime
        }

        var triggeredEvent: GestureEvent?
        var recognizedContact: CGPoint?

        if closeTab.blocksTaps && tapCandidate != nil {
            tapCandidate = nil
            scheduleTapRearm(now: now, currentIds: currentIds)
        }

        if let candidate = tapCandidate {
            let candidateEnded = endedIds.contains(candidate.id)
            let candidatePhaseEnding = activeTouches[candidate.id]?.phase.isEnding == true
            if candidateEnded || candidatePhaseEnding {
                if shouldTriggerTap(candidate: candidate, now: now, currentIds: currentIds) {
                    triggeredEvent = candidate.deltaX < 0 ? .left : .right
                    if includeDebugState { recognizedContact = activeTouches[candidate.id]?.position }
                    lastTriggerTime = now
                    tapLocked = true
                }
                tapCandidate = nil
                scheduleTapRearm(now: now, currentIds: currentIds)
            }
        }

        for endedId in endedIds {
            activeTouches.removeValue(forKey: endedId)
        }

        if let restingId = restingTouchId,
           let restingInfo = activeTouches[restingId],
           !closeTab.blocksTaps,
           !scrollSuppressed,
           tapCandidate == nil,
           !tapLocked,
           !restingInfo.movedBeyondRest {
            if let restingDownTime, now - restingDownTime >= AppConstants.restingMinAgeSeconds {
                if let candidateInfo = selectCandidate(restingId: restingId, newIds: newIds) {
                    let deltaX = Float(candidateInfo.position.x - restingInfo.position.x)
                    tapCandidate = TapCandidate(id: candidateInfo.id, deltaX: deltaX, downTime: candidateInfo.downTime)
                    tapLocked = true
                    tapRearmAt = nil
                }
            }
        }

        if let candidate = tapCandidate,
           let candidateInfo = activeTouches[candidate.id] {
            if candidateInfo.movedBeyondScroll || candidateInfo.travel > CGFloat(AppConstants.tapCandidateMaxTravel) {
                tapCandidate = nil
                scrollSuppressedUntil = now + AppConstants.scrollSuppressionSeconds
                scrollSuppressed = true
                scheduleTapRearm(now: now, currentIds: currentIds, delay: AppConstants.scrollSuppressionSeconds)
            }
        }

        if let candidate = tapCandidate,
           now - candidate.downTime > AppConstants.tapMaxDurationSeconds {
            tapCandidate = nil
            scheduleTapRearm(now: now, currentIds: currentIds)
        }

        var snapshot = includeDebugState ? debugState(now: now) : nil
        snapshot?.recognizedContact = recognizedContact
        return (closeTab.recognized ? .closeTab : triggeredEvent, snapshot)
    }

    private func selectCandidate(restingId: Int, newIds: [Int]) -> TouchInfo? {
        var newCandidate: TouchInfo?
        for id in newIds where id != restingId {
            guard let info = activeTouches[id], !info.movedBeyondRest else { continue }
            if let newCandidate, info.downTime <= newCandidate.downTime {
                continue
            }
            newCandidate = info
        }

        if let newCandidate {
            if let restingDownTime {
                let minDownTime = restingDownTime + AppConstants.tapMinDelaySeconds
                if newCandidate.downTime < minDownTime {
                    return nil
                }
            }
            return newCandidate
        }

        var fallbackCandidate: TouchInfo?
        for info in activeTouches.values {
            guard info.id != restingId, info.phase.isBeginning, !info.movedBeyondRest else { continue }
            if let fallbackCandidate, info.downTime <= fallbackCandidate.downTime {
                continue
            }
            fallbackCandidate = info
        }
        return fallbackCandidate
    }

    private func shouldTriggerTap(candidate: TapCandidate, now: TimeInterval, currentIds: Set<Int>) -> Bool {
        PerformanceMetrics.shared.recordGestureCandidateEvaluation()
        guard let candidateInfo = activeTouches[candidate.id] else { return false }
        guard candidateInfo.travel <= CGFloat(AppConstants.tapCandidateMaxTravel) else { return false }
        guard now - lastTriggerTime >= AppConstants.cooldownSeconds else { return false }
        guard now - candidate.downTime <= AppConstants.tapMaxDurationSeconds else { return false }
        guard abs(candidate.deltaX) >= AppConstants.minTapDelta else { return false }
        guard !scrollSuppressed else { return false }

        if let restingId = restingTouchId {
            guard currentIds.contains(restingId) else { return false }
            if let restingInfo = activeTouches[restingId], restingInfo.movedBeyondRest {
                return false
            }
        } else {
            return false
        }

        return true
    }

    private func scheduleTapRearm(now: TimeInterval, currentIds: Set<Int>, delay: TimeInterval? = nil) {
        let resolvedDelay: TimeInterval
        if let delay {
            resolvedDelay = delay
        } else if let restingId = restingTouchId, currentIds.contains(restingId) {
            resolvedDelay = AppConstants.tapRearmSeconds
        } else {
            resolvedDelay = AppConstants.tapReleaseGraceSeconds
        }
        tapRearmAt = now + resolvedDelay
    }

    private func resetState() {
        activeTouches.removeAll()
        restingTouchId = nil
        restingDownTime = nil
        restingPosition = nil
        tapCandidate = nil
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

    private func closestTouch(to position: CGPoint) -> TouchInfo? {
        activeTouches.values.min(by: { distance($0.position, position) < distance($1.position, position) })
    }

    private func oldestStableTouch() -> TouchInfo? {
        var result: TouchInfo?
        for info in activeTouches.values where info.phase.isStable {
            if let result, info.downTime >= result.downTime {
                continue
            }
            result = info
        }
        return result
    }

    private func oldestTouch() -> TouchInfo? {
        var result: TouchInfo?
        for info in activeTouches.values {
            if let result, info.downTime >= result.downTime {
                continue
            }
            result = info
        }
        return result
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
