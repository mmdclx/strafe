import CoreGraphics
import Carbon

final class KeystrokeBrowserController: BrowserNavigating {
    private let postEvent: (CGEvent) -> Void
    private let postToProcess: (CGEvent, pid_t) -> Void

    init(
        postEvent: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) },
        postToProcess: @escaping (CGEvent, pid_t) -> Void = { $0.postToPid($1) }
    ) {
        self.postEvent = postEvent
        self.postToProcess = postToProcess
    }

    func navigateLeft() {
        postKey(CGKeyCode(kVK_Tab), flags: [.maskControl, .maskShift], using: postEvent)
        Log.debug(Log.navigation, "Navigate left")
    }

    func navigateRight() {
        postKey(CGKeyCode(kVK_Tab), flags: .maskControl, using: postEvent)
        Log.debug(Log.navigation, "Navigate right")
    }

    func closeActiveTab(processID: pid_t) {
        postKey(CGKeyCode(kVK_ANSI_W), flags: .maskCommand) { event in
            postToProcess(event, processID)
        }
        Log.debug(Log.navigation, "Close active tab")
    }

    private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags, using post: (CGEvent) -> Void) {
        guard let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else {
            return
        }

        keyDown.flags = flags
        keyUp.flags = flags

        post(keyDown)
        post(keyUp)
    }
}
