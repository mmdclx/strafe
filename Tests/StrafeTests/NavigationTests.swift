import Carbon
import CoreGraphics
import Testing
@testable import Strafe

@MainActor
struct NavigationTests {
    // Keep the product's expected allowlist explicit so accidental removals
    // cannot silently reduce the set of apps exercised by these tests.
    @Test(arguments: ["com.google.Chrome", "com.apple.Safari", "com.apple.finder", "com.apple.Terminal"])
    func supportedAppsProduceCorrectTabShortcuts(bundleID: String) {
        var events: [CGEvent] = []
        let navigator = KeystrokeBrowserController(postEvent: { events.append($0) })
        let router = GestureEventRouter(frontmostQuery: FrontmostStub(bundleID),
                                        browserNavigator: navigator,
                                        permissionChecker: PermissionStub(trusted: true))
        #expect(router.handle(.left))
        #expect(router.handle(.right))
        #expect(events.count == 4)
        #expect(events.map(\.type) == [.keyDown, .keyUp, .keyDown, .keyUp])
        #expect(events.allSatisfy { $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Tab) })
        #expect(events.map(\.flags) == [[.maskControl, .maskShift], [.maskControl, .maskShift], .maskControl, .maskControl])
    }

    @Test(arguments: [nil, "org.mozilla.firefox", "com.apple.TextEdit", "com.mmdclx.Strafe"] as [String?])
    func unsupportedOrMissingFrontmostAppProducesNoKeys(bundleID: String?) {
        var events: [CGEvent] = []
        let router = GestureEventRouter(frontmostQuery: FrontmostStub(bundleID),
                                        browserNavigator: KeystrokeBrowserController(postEvent: { events.append($0) }),
                                        permissionChecker: PermissionStub(trusted: true))
        #expect(!router.handle(.left))
        #expect(!router.handle(.right))
        #expect(events.isEmpty)
    }

    @Test func permissionsAndFrontmostAppAreRecheckedForEveryGesture() {
        var events: [CGEvent] = []
        let permission = PermissionStub(trusted: false)
        let frontmost = FrontmostStub("com.apple.Safari")
        let router = GestureEventRouter(frontmostQuery: frontmost,
                                        browserNavigator: KeystrokeBrowserController(postEvent: { events.append($0) }),
                                        permissionChecker: permission)
        #expect(!router.handle(.right))
        #expect(events.isEmpty)
        permission.trusted = true
        #expect(router.handle(.right))
        #expect(events.count == 2)
        frontmost.bundleID = "com.apple.TextEdit"
        #expect(!router.handle(.left))
        #expect(events.count == 2)
        frontmost.bundleID = "com.apple.Safari"
        permission.trusted = false
        #expect(!router.handle(.left))
        #expect(events.count == 2)
    }

    @Test func routingExplainsEveryNonDispatchWithoutPostingKeys() {
        var events: [CGEvent] = []
        let permission = PermissionStub(trusted: true)
        let frontmost = FrontmostStub(AppConstants.bundleId)
        let router = GestureEventRouter(frontmostQuery: frontmost,
                                        browserNavigator: KeystrokeBrowserController(postEvent: { events.append($0) }),
                                        permissionChecker: permission)
        #expect(router.route(.right).disposition == .preview)
        frontmost.bundleID = "com.apple.TextEdit"
        #expect(router.route(.right).disposition == .unsupportedApp)
        frontmost.bundleID = nil
        #expect(router.route(.right).disposition == .noFrontmostApp)
        permission.trusted = false
        #expect(router.route(.right).disposition == .accessibilityRequired)
        #expect(events.isEmpty)
        frontmost.bundleID = "com.apple.Safari"
        permission.trusted = true
        let sent = router.route(.left)
        #expect(sent.disposition == .sent)
        #expect(sent.bundleID == "com.apple.Safari")
        #expect(events.count == 2)
    }

    @Test(arguments: ["com.google.Chrome", "com.apple.Safari"])
    func closeTabTargetsOnlyTheFrontmostBrowser(bundleID: String) {
        var globalEvents: [CGEvent] = []
        var targetedEvents: [(CGEvent, pid_t)] = []
        let navigator = KeystrokeBrowserController(
            postEvent: { globalEvents.append($0) },
            postToProcess: { targetedEvents.append(($0, $1)) }
        )
        let frontmost = FrontmostStub(bundleID)
        let router = GestureEventRouter(frontmostQuery: frontmost,
                                        browserNavigator: navigator,
                                        permissionChecker: PermissionStub(trusted: true))

        #expect(router.route(.closeTab).disposition == .sent)
        #expect(globalEvents.isEmpty)
        #expect(targetedEvents.map { $0.1 } == [frontmost.processID, frontmost.processID])
        let events = targetedEvents.map { $0.0 }
        #expect(events.map(\.type) == [.keyDown, .keyUp])
        #expect(events.allSatisfy { $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_W) })
        #expect(events.map(\.flags) == [.maskCommand, .maskCommand])
    }

    @Test func closeTabChecksPermissionAndItsOwnAppAllowlist() {
        var events: [CGEvent] = []
        let frontmost = FrontmostStub("com.apple.Safari")
        let permission = PermissionStub(trusted: false)
        let router = GestureEventRouter(frontmostQuery: frontmost,
                                        browserNavigator: KeystrokeBrowserController(
                                            postEvent: { events.append($0) },
                                            postToProcess: { event, _ in events.append(event) }),
                                        permissionChecker: permission)

        #expect(router.route(.closeTab).disposition == .accessibilityRequired)
        permission.trusted = true
        for bundleID in ["com.apple.finder", "com.apple.Terminal", "org.mozilla.firefox"] {
            frontmost.bundleID = bundleID
            #expect(router.route(.closeTab).disposition == .unsupportedApp)
        }
        frontmost.bundleID = AppConstants.bundleId
        #expect(router.route(.closeTab).disposition == .preview)
        frontmost.bundleID = nil
        #expect(router.route(.closeTab).disposition == .noFrontmostApp)
        #expect(events.isEmpty)
    }
}

@MainActor
private final class PermissionStub: PermissionChecking {
    var trusted: Bool
    init(trusted: Bool) { self.trusted = trusted }
    func isTrusted() -> Bool { trusted }
    func promptIfNeeded() {}
}

@MainActor
private final class FrontmostStub: FrontmostAppQuerying {
    var bundleID: String?
    let processID: pid_t = 123
    init(_ bundleID: String?) { self.bundleID = bundleID }
    func frontmostApp() -> FrontmostApp? {
        bundleID.map { FrontmostApp(bundleID: $0, processID: processID) }
    }
}
