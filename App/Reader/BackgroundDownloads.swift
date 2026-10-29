import Foundation
import os

/// The app's one background URLSession: transfers keep going while the app is suspended or the phone is locked,
/// and iOS wakes the app when they finish. The system runs up to three at once per host and queues the rest.
final class BackgroundDownloads: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = BackgroundDownloads()
    static let identifier = "com.fattystack.reader.downloads"

    private struct Waiter {
        let destination: URL
        let continuation: CheckedContinuation<URLResponse, Error>
        var moveError: Error?
    }

    private var session: URLSession! // set once in init
    private let waiters = OSAllocatedUnfairLock(initialState: [Int: Waiter]())
    /// Tags this launch's tasks. One a previous launch left running has no waiter here, so it is cancelled.
    private let launch = UUID().uuidString
    /// Set when the session delivered its events before anyone waited for them.
    private let events = OSAllocatedUnfairLock(initialState: (delivered: false, waiting: [CheckedContinuation<Void, Never>]()))

    private override init() {
        super.init()
        session = URLSession(configuration: Self.configuration(), delegate: self, delegateQueue: nil)
        let launch = launch
        session.getAllTasks { tasks in
            for task in tasks where task.taskDescription != launch { task.cancel() }
        }
    }

    private static func configuration() -> URLSessionConfiguration {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITestOPDSFixture") {
            // A background session skips URL protocols, so the fixture servers need an in-process session.
            let config = URLSessionConfiguration.default
            config.protocolClasses = [OPDSFixtureProtocol.self]
            config.httpMaximumConnectionsPerHost = 3
            return config
        }
        #endif
        let config = URLSessionConfiguration.background(withIdentifier: identifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.httpMaximumConnectionsPerHost = 3
        // Each request carries its own credentials or cookies; nothing is stored, so servers and sources never share any.
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        return config
    }

    /// Downloads `request` into `destination` (replacing it) and returns the response, whatever its status.
    /// Throws for transport failures, and a URL cancellation error when the caller is cancelled.
    // shortcut: tasks submitted while the app is in the background are discretionary, so the queue submits everything it can up front.
    func download(_ request: URLRequest, to destination: URL) async throws -> URLResponse {
        let started = OSAllocatedUnfairLock<URLSessionDownloadTask?>(initialState: nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.downloadTask(with: request)
                task.taskDescription = launch
                waiters.withLock { $0[task.taskIdentifier] = Waiter(destination: destination, continuation: continuation) }
                started.withLock { $0 = task }
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: {
            started.withLock { $0 }?.cancel()
        }
    }

    /// Returns once the session has handed over the events iOS woke the app for.
    func eventsDelivered() async {
        await withCheckedContinuation { continuation in
            let ready = events.withLock { state in
                if state.delivered { state.delivered = false; return true }
                state.waiting.append(continuation)
                return false
            }
            if ready { continuation.resume() }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let id = downloadTask.taskIdentifier
        guard let destination = waiters.withLock({ $0[id]?.destination }) else { return }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            waiters.withLock { $0[id]?.moveError = error }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let waiter = waiters.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error = error ?? waiter.moveError { waiter.continuation.resume(throwing: error) }
        else if let response = task.response { waiter.continuation.resume(returning: response) }
        else { waiter.continuation.resume(throwing: URLError(.badServerResponse)) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let waiting = events.withLock { state in
            let waiting = state.waiting
            state = (waiting.isEmpty, [])
            return waiting
        }
        for continuation in waiting { continuation.resume() }
    }
}
