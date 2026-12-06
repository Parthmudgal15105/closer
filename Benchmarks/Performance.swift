import AppKit
import Darwin
import Combine
import CloserCore
import CloserPlatform

/// Read-only native workload. Never requests termination or writes production preferences.
@main struct Performance {
    @MainActor static func main() {
        let suite = "local.closer.benchmark.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var checksum = 0
        let clock = ContinuousClock()
        func measure(_ name: String, iterations: Int = 100, _ body: () -> Void) {
            for _ in 0..<10 { body() }
            var samples: [Double] = []
            for _ in 0..<50 {
                let start = clock.now
                for _ in 0..<iterations { body() }
                let d = start.duration(to: clock.now).components
                samples.append((Double(d.seconds) * 1e6 + Double(d.attoseconds) / 1e12) / Double(iterations))
            }
            samples.sort()
            print("\(name): median_us=\(samples[25]) p95_us=\(samples[47]) min_us=\(samples[0]) max_us=\(samples[49]) samples=50 iterations=\(iterations)")
        }
        let start = clock.now
        let store = AppStore(defaults: defaults)
        print("first_store_duration=\(start.duration(to: clock.now)) apps=\(store.applications.count) thermal=\(ProcessInfo.processInfo.thermalState.rawValue)")
        measure("refresh", iterations: 10) { store.refresh(); checksum += store.applications.count }
        measure("info_scan") { for app in store.applications { checksum += app.info.name.count } }
        store.query = "no matching application benchmark"
        measure("search_scope") {
            checksum += store.visible.count + store.selectedCount + store.hiddenSelectedCount
                + store.eligibleOutsideSearchCount + store.pendingOutsideSearchCount
            checksum += store.canSelectVisible ? 1 : 0
        }
        store.query = ""
        measure("unfiltered_scope") {
            checksum += store.visible.count + store.selectedCount + store.hiddenSelectedCount
                + store.eligibleOutsideSearchCount
        }
        var publications = 0
        let subscription = store.objectWillChange.sink { publications += 1 }
        for _ in 0..<10 { store.refresh() }
        subscription.cancel()
        print("unchanged_refresh_publications=\(publications) checksum=\(checksum)")
        if let value = ProcessInfo.processInfo.environment["CLOSER_BENCH_STRESS_SECONDS"],
           let seconds = Double(value), seconds > 0 {
            let end = Date().addingTimeInterval(seconds)
            var passes = 0
            while Date() < end {
                store.refresh()
                store.query = passes.isMultiple(of: 2) ? "no matching application benchmark" : ""
                checksum += store.visible.count + store.eligibleOutsideSearchCount
                passes += 1
                if passes.isMultiple(of: 100) { RunLoop.current.run(until: Date()) }
            }
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            print("stress_seconds=\(seconds) passes=\(passes) peak_rss_bytes=\(usage.ru_maxrss) checksum=\(checksum)")
        }
    }
}
