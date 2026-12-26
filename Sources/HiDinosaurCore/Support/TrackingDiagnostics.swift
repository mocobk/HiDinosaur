import Foundation
import QuartzCore

/// Opt-in file diagnostics for the camera → Vision → controller pipeline.
///
/// Unified logging is not readable from every shell context, and the pipeline has several
/// silent drop points (no frames delivered, Vision request throwing, controller discarding
/// frames). Enabling `HIDINOSAUR_DIAG=<path>` writes one line per decision so the failing
/// stage can be identified from evidence instead of inference. Disabled by default: no file
/// is created and every call is a single boolean check.
public enum TrackingDiagnostics {

    private static let path: String? = ProcessInfo.processInfo.environment["HIDINOSAUR_DIAG"]

    public static var isEnabled: Bool { path != nil }

    private static let lock = NSLock()
    private static var handle: FileHandle?
    private static var counters: [String: Int] = [:]

    private static func ensureHandle() -> FileHandle? {
        if let handle { return handle }
        guard let path else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        let opened = FileHandle(forWritingAtPath: path)
        handle = opened
        return opened
    }

    /// Appends one diagnostic line. Cheap no-op when diagnostics are off.
    public static func note(_ message: String) {
        guard path != nil else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let handle = ensureHandle() else { return }
        let line = String(format: "[%.3f] %@\n", CACurrentMediaTime(), message)
        if let data = line.data(using: .utf8) {
            handle.seekToEndOfFile()
            handle.write(data)
        }
    }

    /// Counts an event and logs it the first time plus every 120th occurrence, so a running
    /// session does not flood the file while a one-off failure is never missed.
    public static func count(_ key: String, _ detail: @autoclosure () -> String = "") {
        guard path != nil else { return }
        lock.lock()
        let next = (counters[key] ?? 0) + 1
        counters[key] = next
        let shouldLog = next == 1 || next % 120 == 0
        lock.unlock()
        guard shouldLog else { return }
        note("\(key) #\(next)\(detail().isEmpty ? "" : " — \(detail())")")
    }

    /// Writes all counters once, for a snapshot of where frames are being lost.
    public static func dumpCounters(_ label: String) {
        guard path != nil else { return }
        lock.lock()
        let snapshot = counters
        lock.unlock()
        let body = snapshot.isEmpty
            ? "(none)"
            : snapshot.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        note("\(label): \(body)")
    }
}
