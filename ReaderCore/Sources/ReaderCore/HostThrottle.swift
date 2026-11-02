import Foundation

/// Runs a background refresh of many series a few at a time, and fewer at a time for any one site, so refreshing a
/// whole Library doesn't trip a source's rate limit.
public enum HostThrottle {
    /// Calls `work` for every item: at most `total` at once, and at most `perHost` at once for items with the same
    /// `host`. Items start in the order given, skipping over ones whose host is busy. Once the task is cancelled, items
    /// not yet started are left out and the call returns when the running ones finish.
    public static func run<Item: Sendable>(
        _ items: [Item], total: Int = 3, perHost: Int = 1,
        host: @escaping @Sendable (Item) -> String,
        _ work: @escaping @Sendable (Item) async -> Void
    ) async {
        let total = max(1, total)
        let perHost = max(1, perHost)
        await withTaskGroup(of: String.self) { group in
            var waiting = items
            var busy: [String: Int] = [:]
            var running = 0
            while true {
                var index = 0
                while !Task.isCancelled, running < total, index < waiting.count {
                    let item = waiting[index]
                    let key = host(item)
                    guard busy[key, default: 0] < perHost else {
                        index += 1
                        continue
                    }
                    waiting.remove(at: index)
                    busy[key, default: 0] += 1
                    running += 1
                    group.addTask {
                        await work(item)
                        return key
                    }
                }
                guard let finished = await group.next() else { break }
                busy[finished, default: 1] -= 1
                running -= 1
            }
        }
    }
}
