import Foundation

/// Decides which load errors a screen may show. A load that was only cancelled (a newer load replaced it, or the
/// screen closed) is not a failure and must never reach an error banner or alert.
public enum LoadFailure {
    /// True for the ways Swift and URLSession report a cancelled request.
    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    /// The reason to show for `error`, or nil when the load was only cancelled.
    /// Call it from a `catch`, where `Task.isCancelled` says whether this very load was cancelled.
    public static func reason(_ error: Error, cancelled: Bool = Task.isCancelled) -> String? {
        cancelled || isCancellation(error) ? nil : error.localizedDescription
    }
}
