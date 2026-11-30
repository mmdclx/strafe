import AppKit

final class FrontmostAppQuery: FrontmostAppQuerying {
    func frontmostApp() -> FrontmostApp? {
        let startedAt = PerformanceMetrics.startTimestamp()
        defer { PerformanceMetrics.shared.recordFrontmostQuery(startedAt: startedAt) }
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
              app.processIdentifier > 0 else { return nil }
        return FrontmostApp(bundleID: bundleID, processID: app.processIdentifier)
    }
}
