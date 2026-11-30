import Foundation
import CoreGraphics

/// Recognizes a stationary contact followed by two coordinated downward slides.
final class CloseTabGestureRecognizer {
    struct Result {
        let blocksTaps: Bool
        let recognized: Bool
    }

    private enum State {
        case idle
        case resting(TouchSample, since: TimeInterval)
        case joining(anchor: TouchSample, firstSlider: TouchSample, since: TimeInterval)
        case sliding(anchor: TouchSample, firstSlider: TouchSample, secondSlider: TouchSample, since: TimeInterval)
        case blockedUntilLift

        var blocksTaps: Bool {
            switch self {
            case .sliding, .blockedUntilLift: true
            default: false
            }
        }
    }

    private var state = State.idle
    private var contacts: [TouchSample] = []

    func process(samples: [TouchSample], now: TimeInterval) -> Result {
        contacts.removeAll(keepingCapacity: true)
        for sample in samples where sample.phase == .making || sample.phase == .touching {
            contacts.append(sample)
            if contacts.count == 4 { break }
        }
        let blocksTaps = state.blocksTaps || contacts.count >= 3
        let noMatch = Result(blocksTaps: blocksTaps, recognized: false)

        if contacts.count <= 1 {
            if let contact = contacts.first {
                if case let .resting(anchor, _) = state, anchorIsStill(anchor) {
                    return noMatch
                }
                state = .resting(contact, since: now)
            } else {
                state = .idle
            }
            return noMatch
        }
        if contacts.count > 3 {
            state = .blockedUntilLift
            return noMatch
        }

        switch state {
        case .idle:
            if blocksTaps { state = .blockedUntilLift }
        case let .resting(anchor, since):
            guard now - since >= AppConstants.restingMinAgeSeconds, anchorIsStill(anchor),
                  let firstSlider = contacts.first(where: { $0.id != anchor.id }) else {
                state = blocksTaps ? .blockedUntilLift : .idle
                return noMatch
            }
            if contacts.count == 2 {
                state = .joining(anchor: anchor, firstSlider: firstSlider, since: now)
            } else if let secondSlider = contacts.first(where: { $0.id != anchor.id && $0.id != firstSlider.id }) {
                state = .sliding(anchor: anchor, firstSlider: firstSlider, secondSlider: secondSlider, since: now)
            } else {
                state = .blockedUntilLift
            }
        case let .joining(anchor, firstSlider, since):
            guard now - since <= AppConstants.closeSlideJoinSeconds, anchorIsStill(anchor),
                  let firstPosition = position(of: firstSlider.id),
                  distance(firstSlider.position, firstPosition) <= AppConstants.closeSlideJoinMaxTravel else {
                state = blocksTaps ? .blockedUntilLift : .idle
                return noMatch
            }
            if contacts.count == 3,
               let secondSlider = contacts.first(where: { $0.id != anchor.id && $0.id != firstSlider.id }) {
                state = .sliding(anchor: anchor, firstSlider: firstSlider, secondSlider: secondSlider, since: now)
            }
        case let .sliding(anchor, firstSlider, secondSlider, since):
            guard contacts.count == 3, now - since <= AppConstants.closeSlideMaxDurationSeconds,
                  anchorIsStill(anchor),
                  let firstPosition = position(of: firstSlider.id),
                  let secondPosition = position(of: secondSlider.id) else {
                state = .blockedUntilLift
                return noMatch
            }
            // The input's Y coordinate increases toward the far edge of the trackpad.
            let firstDown = firstSlider.position.y - firstPosition.y
            let secondDown = secondSlider.position.y - secondPosition.y
            guard abs(firstDown - secondDown) <= AppConstants.closeSlideMaxTravelDifference else {
                state = .blockedUntilLift
                return noMatch
            }
            if movedDown(firstDown, sideways: firstPosition.x - firstSlider.position.x),
               movedDown(secondDown, sideways: secondPosition.x - secondSlider.position.x) {
                state = .blockedUntilLift
                return Result(blocksTaps: true, recognized: true)
            }
        case .blockedUntilLift:
            break
        }
        return noMatch
    }

    private func position(of id: Int) -> CGPoint? {
        contacts.first(where: { $0.id == id })?.position
    }

    private func anchorIsStill(_ anchor: TouchSample) -> Bool {
        guard let current = position(of: anchor.id) else { return false }
        return distance(anchor.position, current) <= AppConstants.closeSlideAnchorMaxTravel
    }

    private func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(first.x - second.x, first.y - second.y)
    }

    private func movedDown(_ down: CGFloat, sideways: CGFloat) -> Bool {
        return down >= AppConstants.closeSlideMinDownTravel &&
            abs(sideways) <= down * AppConstants.closeSlideMaxHorizontalRatio
    }
}
