import Foundation
import XCTest
@testable import DisplayDomain

final class SingleInstancePolicyTests: XCTestCase {
    /// Regression for Guydada/OpenDisplay-Lenovo#2: macOS wraps PIDs around ~99998.
    /// An older running instance (PID 83618, t0) must still win over a newly launched upgrade
    /// (PID 3579, t0 + 1200s) instead of letting both instances run concurrently.
    func testPIDWraparoundYieldsToOlderHighPIDSibling() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let older = RunningInstanceInfo(
            processIdentifier: 83_618,
            launchDate: t0,
            bundlePath: "/opt/homebrew/Cellar/opendisplay-lenovo/1.0.0/OpenDisplay.app"
        )
        let current = RunningInstanceInfo(
            processIdentifier: 3_579,
            launchDate: t0.addingTimeInterval(1_200),
            bundlePath: "/opt/homebrew/Cellar/opendisplay-lenovo/1.0.1/OpenDisplay.app"
        )

        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: current, siblings: [older, current]),
            .yieldToOlderSibling(older: older, bundlePathDiffers: true)
        )
        // Reverse perspective: the older instance must proceed.
        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: older, siblings: [older, current]),
            .proceed
        )
    }

    func testNormalLaunchOrderYieldsToEarlierSibling() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let older = RunningInstanceInfo(
            processIdentifier: 1_200,
            launchDate: t0,
            bundlePath: "/Applications/OpenDisplay.app"
        )
        let current = RunningInstanceInfo(
            processIdentifier: 4_500,
            launchDate: t0.addingTimeInterval(30),
            bundlePath: "/Applications/OpenDisplay.app/"
        )

        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: current, siblings: [older, current]),
            .yieldToOlderSibling(older: older, bundlePathDiffers: false)
        )
        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: older, siblings: [older, current]),
            .proceed
        )
    }

    func testSimultaneousLaunchBreaksTieDeterministicallyByLowestPID() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let lowPID = RunningInstanceInfo(processIdentifier: 4_100, launchDate: t0)
        let highPID = RunningInstanceInfo(processIdentifier: 4_101, launchDate: t0)

        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: lowPID, siblings: [lowPID, highPID]),
            .proceed
        )
        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: highPID, siblings: [lowPID, highPID]),
            .yieldToOlderSibling(older: lowPID, bundlePathDiffers: false)
        )
    }

    /// Exhaustive strict weak ordering (irreflexivity, antisymmetry, transitivity) across mixed
    /// dated/undated and wrapped-PID triples — guarantees zero cycles and order-independent winners.
    func testComparatorIsStrictlyTransitiveAcrossMixedDatedAndUndatedTriples() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let items = [
            RunningInstanceInfo(processIdentifier: 83_618, launchDate: t0),
            RunningInstanceInfo(processIdentifier: 3_579, launchDate: t0.addingTimeInterval(1_200)),
            RunningInstanceInfo(processIdentifier: 5_000, launchDate: nil),
            RunningInstanceInfo(processIdentifier: 100, launchDate: nil),
            RunningInstanceInfo(processIdentifier: 4_000, launchDate: t0),
        ]

        for a in items {
            XCTAssertFalse(SingleInstancePolicy.isOlder(a, than: a))
            for b in items where a.processIdentifier != b.processIdentifier {
                let ab = SingleInstancePolicy.isOlder(a, than: b)
                let ba = SingleInstancePolicy.isOlder(b, than: a)
                XCTAssertNotEqual(ab, ba, "Antisymmetry failed for \(a.processIdentifier) vs \(b.processIdentifier)")
                for c in items where c.processIdentifier != a.processIdentifier && c.processIdentifier != b.processIdentifier {
                    if ab && SingleInstancePolicy.isOlder(b, than: c) {
                        XCTAssertTrue(
                            SingleInstancePolicy.isOlder(a, than: c),
                            "Transitivity failed for \(a.processIdentifier) < \(b.processIdentifier) < \(c.processIdentifier)"
                        )
                    }
                }
            }
        }

        // Across all subsets, exactly one element must proceed when evaluated consistently.
        let survivors = items.filter {
            SingleInstancePolicy.evaluate(current: $0, siblings: items) == .proceed
        }
        XCTAssertEqual(survivors.count, 1)
        XCTAssertEqual(survivors.first?.processIdentifier, 4_000)
    }

    func testTerminatedAndSelfSiblingsAreIgnored() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let terminatedOlder = RunningInstanceInfo(
            processIdentifier: 100,
            launchDate: t0,
            isTerminated: true
        )
        let current = RunningInstanceInfo(
            processIdentifier: 5_000,
            launchDate: t0.addingTimeInterval(60)
        )

        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: current, siblings: [terminatedOlder, current]),
            .proceed
        )
    }

    func testSelectsOldestSiblingWhenMultipleAreActive() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let oldest = RunningInstanceInfo(processIdentifier: 95_000, launchDate: t0)
        let middle = RunningInstanceInfo(processIdentifier: 2_000, launchDate: t0.addingTimeInterval(60))
        let current = RunningInstanceInfo(processIdentifier: 3_000, launchDate: t0.addingTimeInterval(120))

        XCTAssertEqual(
            SingleInstancePolicy.evaluate(current: current, siblings: [middle, current, oldest]),
            .yieldToOlderSibling(older: oldest, bundlePathDiffers: false)
        )
    }

    /// Kernel-enforced flock guarantees sequential-launch exclusion even across PID wraparound,
    /// missing launchDates, and equal launchDates, and releases cleanly once the holder exits.
    func testSingleInstanceLockBlocksSecondAcquireAndAllowsAfterRelease() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opendisplay-lock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lockURL = dir.appendingPathComponent("dev.opendisplay.app.lock")

        guard case let .acquired(firstLock) = SingleInstanceLock.tryAcquire(at: lockURL) else {
            return XCTFail("Expected first lock acquisition to succeed")
        }

        if case .alreadyHeld = SingleInstanceLock.tryAcquire(at: lockURL) {
            // expected
        } else {
            XCTFail("Expected second acquisition to observe .alreadyHeld")
        }

        firstLock.release()
        guard case let .acquired(secondLock) = SingleInstanceLock.tryAcquire(at: lockURL) else {
            return XCTFail("Expected acquisition to succeed after prior holder released lock")
        }
        secondLock.release()
    }

    func testSingleInstanceLockRefusesSymlinkTarget() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opendisplay-symlink-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let target = dir.appendingPathComponent("real.txt")
        try Data("ok".utf8).write(to: target)
        let symlink = dir.appendingPathComponent("dev.opendisplay.app.lock")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: target)

        if case let .unavailable(reason) = SingleInstanceLock.tryAcquire(at: symlink) {
            XCTAssertTrue(reason.contains("open failed"), "Expected descriptive open error, got: \(reason)")
        } else {
            XCTFail("Expected O_NOFOLLOW to refuse symlink lock path")
        }
    }

    /// Regression for concurrent lock-aware startup interleaving:
    /// Older lock-aware contender A (PID 100, t0) and newer contender B (PID 101, t0 + 0.05s)
    /// launch simultaneously in `App.init()` (`isFinishedLaunching == false`). B wins `flock`;
    /// A observes `.alreadyHeld` and exits; B evaluates siblings while A is still visible in the
    /// snapshot. B MUST survive and retain the lock (exactly 1 survivor, never 0).
    func testConcurrentLockAwareContendersAlwaysLeaveExactlyOneSurvivor() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opendisplay-race-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lockURL = dir.appendingPathComponent("dev.opendisplay.app.lock")

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let contenderA = RunningInstanceInfo(
            processIdentifier: 100,
            launchDate: t0,
            isTerminated: false,
            isFinishedLaunching: false
        )
        let contenderB = RunningInstanceInfo(
            processIdentifier: 101,
            launchDate: t0.addingTimeInterval(0.05),
            isTerminated: false,
            isFinishedLaunching: false
        )

        // Step 1: B acquires lock first; inside its siblingsProvider, A simultaneously hits
        // arbitrate(), sees .alreadyHeld, and yields.
        var outcomeA: SingleInstanceArbitrationOutcome?
        let outcomeB = SingleInstanceCoordinator.arbitrate(
            lockURL: lockURL,
            current: contenderB,
            siblingsProvider: {
                outcomeA = SingleInstanceCoordinator.arbitrate(
                    lockURL: lockURL,
                    current: contenderA,
                    siblingsProvider: { [contenderA, contenderB] }
                )
                return [contenderA, contenderB]
            }
        )

        // A must have yielded to B.
        guard case .yield = outcomeA else {
            return XCTFail("Expected older contender A to yield after seeing .alreadyHeld")
        }
        // B must proceed and retain the lock!
        guard case let .proceed(lockB, degraded) = outcomeB else {
            return XCTFail("Expected lock winner B to survive (0-survivor regression!)")
        }
        XCTAssertNil(degraded)
        XCTAssertTrue(lockB?.isHeld == true, "Winner B must retain the kernel lock")
        lockB?.release()
    }

    /// Legacy compatibility: an already-launched pre-lock 1.0.0 release (PID 83618, t0,
    /// `isFinishedLaunching == true`) holds no lock file. A lock-aware 1.0.1 upgrade (PID 3579,
    /// t0 + 1200s) acquires the lock, detects the established incumbent, releases the lock, and
    /// yields cleanly with `bundlePathDiffers == true`.
    func testLockAwareUpgradeYieldsToEstablishedPreLockIncumbentAndReleasesLock() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opendisplay-legacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lockURL = dir.appendingPathComponent("dev.opendisplay.app.lock")

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let legacyIncumbent = RunningInstanceInfo(
            processIdentifier: 83_618,
            launchDate: t0,
            isTerminated: false,
            isFinishedLaunching: true,
            bundlePath: "/opt/homebrew/Cellar/opendisplay-lenovo/1.0.0/OpenDisplay.app"
        )
        let upgradeNewcomer = RunningInstanceInfo(
            processIdentifier: 3_579,
            launchDate: t0.addingTimeInterval(1_200),
            isTerminated: false,
            isFinishedLaunching: false,
            bundlePath: "/opt/homebrew/Cellar/opendisplay-lenovo/1.0.1/OpenDisplay.app"
        )

        let outcome = SingleInstanceCoordinator.arbitrate(
            lockURL: lockURL,
            current: upgradeNewcomer,
            siblingsProvider: { [legacyIncumbent, upgradeNewcomer] }
        )

        guard case let .yield(olderPID, bundlePathDiffers, degraded) = outcome else {
            return XCTFail("Expected upgrade newcomer to yield to established pre-lock incumbent")
        }
        XCTAssertEqual(olderPID, 83_618)
        XCTAssertTrue(bundlePathDiffers)
        XCTAssertNil(degraded)

        // Confirm the yielding newcomer released the lock so a subsequent launch after quitting
        // the legacy copy can acquire it cleanly.
        guard case let .acquired(nextLock) = SingleInstanceLock.tryAcquire(at: lockURL) else {
            return XCTFail("Yielding newcomer must release its temporary lock before exiting")
        }
        nextLock.release()
    }

    /// Regression: an established pre-lock incumbent (`isFinishedLaunching == true`)
    /// with a missing or tied launch timestamp must STILL displace a newly launching upgrade even
    /// under PID wraparound (83618 vs 3579).
    func testLockAwareUpgradeYieldsToFinishedLegacyIncumbentWithMissingOrTiedTimestamp() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opendisplay-legacy-ts-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lockURL = dir.appendingPathComponent("dev.opendisplay.app.lock")

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        for (label, legacyDate) in [("missing", nil as Date?), ("tied", t0)] {
            let legacy = RunningInstanceInfo(
                processIdentifier: 83_618,
                launchDate: legacyDate,
                isTerminated: false,
                isFinishedLaunching: true
            )
            let newcomer = RunningInstanceInfo(
                processIdentifier: 3_579,
                launchDate: t0,
                isTerminated: false,
                isFinishedLaunching: false
            )
            let outcome = SingleInstanceCoordinator.arbitrate(
                lockURL: lockURL,
                current: newcomer,
                siblingsProvider: { [legacy, newcomer] }
            )
            guard case let .yield(olderPID, _, degraded) = outcome else {
                return XCTFail("Expected yield for \(label) timestamp legacy incumbent")
            }
            XCTAssertEqual(olderPID, 83_618, "Wrong incumbent for \(label) case")
            XCTAssertNil(degraded)
            // Lock must be released cleanly before yielding.
            guard case let .acquired(checkLock) = SingleInstanceLock.tryAcquire(at: lockURL) else {
                return XCTFail("Expected lock released after \(label) yield")
            }
            checkLock.release()
        }
    }

    /// Coordinator preserves lock-unavailable diagnostic reason on both proceed and yield paths.
    func testCoordinatorPreservesDegradedLockReason() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opendisplay-degraded-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Passing a directory path as lockURL forces open() to fail with EISDIR.
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let current = RunningInstanceInfo(processIdentifier: 5_000, launchDate: t0)
        let older = RunningInstanceInfo(processIdentifier: 4_000, launchDate: t0.addingTimeInterval(-60))

        let proceedOutcome = SingleInstanceCoordinator.arbitrate(
            lockURL: dir,
            current: current,
            siblingsProvider: { [current] }
        )
        guard case let .proceed(lock, proceedReason) = proceedOutcome else {
            return XCTFail("Expected degraded proceed")
        }
        XCTAssertNil(lock)
        XCTAssertTrue(proceedReason?.contains("open failed") == true, "Got: \(String(describing: proceedReason))")

        let yieldOutcome = SingleInstanceCoordinator.arbitrate(
            lockURL: dir,
            current: current,
            siblingsProvider: { [older, current] }
        )
        guard case let .yield(olderPID, _, yieldReason) = yieldOutcome else {
            return XCTFail("Expected degraded yield")
        }
        XCTAssertEqual(olderPID, 4_000)
        XCTAssertTrue(yieldReason?.contains("open failed") == true, "Got: \(String(describing: yieldReason))")

        let nilURLOutcome = SingleInstanceCoordinator.arbitrate(
            lockURL: nil,
            current: current,
            siblingsProvider: { [current] }
        )
        guard case let .proceed(nilLock, nilReason) = nilURLOutcome else {
            return XCTFail("Expected degraded proceed when lockURL is nil")
        }
        XCTAssertNil(nilLock)
        XCTAssertEqual(nilReason, "applicationSupportDirectory unavailable")
    }
}
