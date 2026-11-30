import Foundation

enum GestureEvent {
    case left
    case right
    case closeTab
}

@MainActor
protocol GestureDetecting: AnyObject {
    var onGesture: ((GestureEvent) -> Void)? { get set }
    func start()
    func stop()
}

@MainActor
protocol BrowserNavigating: AnyObject {
    func navigateLeft()
    func navigateRight()
    func closeActiveTab(processID: pid_t)
}

@MainActor
protocol PermissionChecking: AnyObject {
    func isTrusted() -> Bool
    func promptIfNeeded()
}

@MainActor
protocol FrontmostAppQuerying: AnyObject {
    func frontmostApp() -> FrontmostApp?
}

struct FrontmostApp {
    let bundleID: String
    let processID: pid_t
}
