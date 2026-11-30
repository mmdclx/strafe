struct GestureRoutingOutcome {
    enum Disposition {
        case sent, preview, accessibilityRequired, unsupportedApp, noFrontmostApp
    }
    let event: GestureEvent
    let disposition: Disposition
    let bundleID: String?
}

@MainActor
final class GestureEventRouter {
    private let frontmostQuery: FrontmostAppQuerying
    private let browserNavigator: BrowserNavigating
    private let permissionChecker: PermissionChecking

    init(frontmostQuery: FrontmostAppQuerying, browserNavigator: BrowserNavigating, permissionChecker: PermissionChecking) {
        self.frontmostQuery = frontmostQuery
        self.browserNavigator = browserNavigator
        self.permissionChecker = permissionChecker
    }

    @discardableResult
    func handle(_ event: GestureEvent) -> Bool {
        route(event).disposition == .sent
    }

    func route(_ event: GestureEvent) -> GestureRoutingOutcome {
        guard permissionChecker.isTrusted() else {
            Log.debug(Log.permissions, "Gesture ignored - accessibility not trusted")
            return GestureRoutingOutcome(event: event, disposition: .accessibilityRequired, bundleID: frontmostQuery.frontmostApp()?.bundleID)
        }
        guard let app = frontmostQuery.frontmostApp() else {
            return GestureRoutingOutcome(event: event, disposition: .noFrontmostApp, bundleID: nil)
        }
        let supportedApps = event == .closeTab ? AppConstants.tabCloseBrowsers : AppConstants.supportedBrowsers
        guard supportedApps.contains(app.bundleID) else {
            return GestureRoutingOutcome(event: event, disposition: app.bundleID == AppConstants.bundleId ? .preview : .unsupportedApp, bundleID: app.bundleID)
        }

        switch event {
        case .left:
            browserNavigator.navigateLeft()
        case .right:
            browserNavigator.navigateRight()
        case .closeTab:
            browserNavigator.closeActiveTab(processID: app.processID)
        }
        return GestureRoutingOutcome(event: event, disposition: .sent, bundleID: app.bundleID)
    }
}
