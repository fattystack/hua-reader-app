import Foundation
import Testing
@testable import ReaderCore

@Suite struct CacheFreshnessTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aRecentListIsShownAsItIs() {
        #expect(!CacheFreshness.needsRefresh(fetchedAt: now.addingTimeInterval(-60), now: now))
        #expect(!CacheFreshness.needsRefresh(fetchedAt: now.addingTimeInterval(-(12 * 3600 - 1)), now: now))
    }

    @Test func twelveHoursOldAsksTheSource() {
        #expect(CacheFreshness.needsRefresh(fetchedAt: now.addingTimeInterval(-12 * 3600), now: now))
        #expect(CacheFreshness.needsRefresh(fetchedAt: now.addingTimeInterval(-3 * 86400), now: now))
    }

    @Test func nothingSavedAsksTheSource() {
        #expect(CacheFreshness.needsRefresh(fetchedAt: nil, now: now))
    }

    @Test func aPullAlwaysAsks() {
        #expect(CacheFreshness.needsRefresh(fetchedAt: now, forced: true, now: now))
    }

    @Test func aSaveInTheFutureAsks() {
        // The clock was set back after the save: the age can't be trusted.
        #expect(CacheFreshness.needsRefresh(fetchedAt: now.addingTimeInterval(3600), now: now))
    }

    @Test func anotherMaxAge() {
        #expect(CacheFreshness.needsRefresh(fetchedAt: now.addingTimeInterval(-700), now: now, maxAge: 600))
        #expect(!CacheFreshness.needsRefresh(fetchedAt: now.addingTimeInterval(-500), now: now, maxAge: 600))
    }
}

@Suite struct HostThrottleTests {
    /// Counts how many items run at once, overall and per host.
    actor Gauge {
        var running = 0
        var peak = 0
        var perHost: [String: Int] = [:]
        var hostPeak: [String: Int] = [:]
        var done: [Int] = []

        func begin(_ host: String) {
            running += 1
            peak = max(peak, running)
            perHost[host, default: 0] += 1
            hostPeak[host] = max(hostPeak[host] ?? 0, perHost[host] ?? 0)
        }

        func end(_ host: String, item: Int) {
            running -= 1
            perHost[host, default: 0] -= 1
            done.append(item)
        }
    }

    struct Item: Sendable {
        let id: Int
        let host: String
    }

    @Test func keepsToTheLimitsAndRunsEverything() async {
        let items = (0..<12).map { Item(id: $0, host: ["a", "a", "b", "c"][$0 % 4]) }
        let gauge = Gauge()
        await HostThrottle.run(items, total: 3, perHost: 1, host: { $0.host }) { item in
            await gauge.begin(item.host)
            try? await Task.sleep(for: .milliseconds(5))
            await gauge.end(item.host, item: item.id)
        }
        let peak = await gauge.peak
        let hostPeaks = await gauge.hostPeak
        let done = await gauge.done
        #expect(peak <= 3)
        #expect(hostPeaks.values.allSatisfy { $0 <= 1 })
        #expect(done.sorted() == Array(0..<12))
    }

    @Test func twoPerHostAllowsTwo() async {
        let items = (0..<6).map { Item(id: $0, host: "a") }
        let gauge = Gauge()
        await HostThrottle.run(items, total: 4, perHost: 2, host: { $0.host }) { item in
            await gauge.begin(item.host)
            try? await Task.sleep(for: .milliseconds(5))
            await gauge.end(item.host, item: item.id)
        }
        let hostPeaks = await gauge.hostPeak
        let done = await gauge.done
        #expect(hostPeaks["a"] == 2)
        #expect(done.count == 6)
    }

    @Test func nothingToDo() async {
        await HostThrottle.run([Item](), host: { $0.host }) { _ in Issue.record("no items, no work") }
    }

    @Test func cancelledBeforeStartingRunsNothing() async {
        let gauge = Gauge()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await HostThrottle.run((0..<5).map { Item(id: $0, host: "a") }, host: { $0.host }) { item in
                await gauge.begin(item.host)
                await gauge.end(item.host, item: item.id)
            }
        }
        await task.value
        let done = await gauge.done
        #expect(done.isEmpty)
    }
}
