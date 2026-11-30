import CoreGraphics
import Foundation
import Testing
@testable import Strafe

struct CloseTabGestureTests {
    @Test func slideFiresOnceAndRearmsWhenTheMovingFingersLift() {
        let gesture = SlideSequence()
        gesture.begin()
        #expect(gesture.frame(10.19, [gesture.middle(down: 0.08), gesture.ring(down: 0.09)]) == nil)
        // The framework may reorder contacts while they move.
        #expect(gesture.frame(10.22, [gesture.ring(down: 0.16), gesture.middle(down: 0.15)]) == .closeTab)
        #expect(gesture.frame(10.24, [gesture.middle(down: 0.2), gesture.ring(down: 0.21)]) == nil)
        #expect(gesture.frame(10.25, [gesture.middle(phase: .breaking), gesture.ring(phase: .leaving)]) == nil)
        gesture.frame(10.34, [gesture.middle(), gesture.ring()])
        #expect(gesture.frame(10.44, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == .closeTab)
    }

    @Test func staggeredTouchdownTakesPrecedenceOverATabSwitch() {
        let gesture = SlideSequence()
        gesture.frame(10)
        gesture.frame(10.1, [gesture.middle()])
        gesture.frame(10.13, [gesture.middle(), gesture.ring()])
        #expect(gesture.frame(10.2, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == .closeTab)
        #expect(gesture.frame(10.25, [gesture.middle(down: 0.16)]) == nil)
        #expect(gesture.frame(10.28) == nil)
    }

    @Test func abortedSlideCannotFinishAsATabSwitch() {
        let gesture = SlideSequence()
        gesture.frame(10)
        gesture.frame(10.1, [gesture.middle()])
        gesture.frame(10.13, [gesture.middle(), gesture.ring()])
        #expect(gesture.frame(10.16, [gesture.middle()]) == nil)
        #expect(gesture.frame(10.19) == nil)
        gesture.frame(10.3, [gesture.middle()])
        #expect(gesture.frame(10.34) == .right)
    }

    @Test func simultaneousThreeFingerSwipeDoesNotCloseATab() {
        let gesture = SlideSequence()
        gesture.frame(10, [gesture.middle(), gesture.ring()])
        #expect(gesture.frame(10.22, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == nil)
    }

    @Test func inRangeContactDoesNotCountAsAnEstablishedAnchor() {
        let gesture = SlideSequence()
        gesture.frame(10, anchor: .hovering)
        gesture.frame(10.1, [gesture.middle(), gesture.ring()])
        #expect(gesture.frame(10.22, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == nil)
    }

    @Test func earlyAndLateJoiningFingersDoNotArmTheSlide() {
        let early = SlideSequence()
        early.frame(10)
        early.frame(10.01, [early.middle(), early.ring()])
        #expect(early.frame(10.22, [early.middle(down: 0.16), early.ring(down: 0.16)]) == nil)

        let late = SlideSequence()
        late.frame(10)
        late.frame(10.1, [late.middle()])
        late.frame(10.3, [late.middle(), late.ring()])
        #expect(late.frame(10.4, [late.middle(down: 0.16), late.ring(down: 0.16)]) == nil)
    }

    @Test func bothFingersMustSlideDownAndMostlyVertically() {
        let gesture = SlideSequence()
        gesture.begin()
        #expect(gesture.frame(10.2, [gesture.middle(down: -0.16), gesture.ring(down: -0.16)]) == nil)
        #expect(gesture.frame(10.3, [gesture.middle(right: 0.23), gesture.ring(right: 0.23)]) == nil)
        #expect(gesture.frame(10.4, [gesture.middle(down: 0.16, right: 0.13), gesture.ring(down: 0.16)]) == nil)
        #expect(gesture.frame(10.5, [gesture.middle(down: 0.16), gesture.ring(down: -0.16)]) == nil)
    }

    @Test func oneFingerSlidingAheadDoesNotQualifyAfterTheOtherCatchesUp() {
        let gesture = SlideSequence()
        gesture.begin()
        #expect(gesture.frame(10.19, [gesture.middle(down: 0.16), gesture.ring(down: 0.04)]) == nil)
        #expect(gesture.frame(10.22, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == nil)
    }

    @Test func movingOrLiftingTheAnchorCancelsUntilTheSlidingFingersLift() {
        let gesture = SlideSequence()
        gesture.begin()
        #expect(gesture.frame(10.16, [gesture.middle(), gesture.ring()], anchorDown: 0.05) == nil)
        #expect(gesture.frame(10.22, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == nil)

        let lifted = SlideSequence()
        lifted.begin()
        #expect(lifted.frame(10.16, [lifted.middle(), lifted.ring()], anchor: .breaking) == nil)
        #expect(lifted.frame(10.22, [lifted.middle(down: 0.16), lifted.ring(down: 0.16)]) == nil)
    }

    @Test func additionalAndReplacedContactsCancelTheSlide() {
        for hasFourthContact in [false, true] {
            let gesture = SlideSequence()
            gesture.begin()
            let replacement = gesture.ring(id: 4, down: 0.16)
            var contacts = [gesture.middle(down: 0.16), replacement]
            if hasFourthContact { contacts.append(gesture.ring(down: 0.16)) }
            #expect(gesture.frame(10.2, contacts) == nil)
            #expect(gesture.frame(10.22, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == nil)
        }
    }

    @Test func staleSlideDoesNotCloseATab() {
        let gesture = SlideSequence()
        gesture.begin()
        #expect(gesture.frame(11, [gesture.middle(down: 0.16), gesture.ring(down: 0.16)]) == nil)
    }
}

private final class SlideSequence {
    let classifier = GestureClassifier()

    func begin() {
        frame(10)
        frame(10.1, [middle(), ring()])
    }

    @discardableResult
    func frame(
        _ now: TimeInterval,
        _ sliders: [TouchSample] = [],
        anchor phase: TouchPhase = .touching,
        anchorDown: CGFloat = 0
    ) -> GestureEvent? {
        let anchor = TouchSample(id: 1, position: CGPoint(x: 0.3, y: 0.5 - anchorDown), phase: phase)
        return classifier.process(samples: [anchor] + sliders, now: now, includeDebugState: false).0
    }

    func middle(down: CGFloat = 0, right: CGFloat = 0, phase: TouchPhase = .touching) -> TouchSample {
        TouchSample(id: 2, position: CGPoint(x: 0.5 + right, y: 0.65 - down), phase: phase)
    }

    func ring(id: Int = 3, down: CGFloat = 0, right: CGFloat = 0, phase: TouchPhase = .touching) -> TouchSample {
        TouchSample(id: id, position: CGPoint(x: 0.65 + right, y: 0.62 - down), phase: phase)
    }
}
