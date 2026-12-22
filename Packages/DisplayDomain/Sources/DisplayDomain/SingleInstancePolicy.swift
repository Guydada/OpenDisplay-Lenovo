import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Snapshot of a running app instance used to arbitrate single-instance ownership.
///
/// INVARIANT: Primary exclusion uses a kernel-enforced nonblocking `flock(LOCK_EX | LOCK_NB)`
/// (`SingleInstanceLock`) held for process lifetime, making lock ownership authoritative among
/// lock-aware contenders regardless of PID wraparound (~99998) or launch timestamps.
/// Compatibility fallback yields to any already-launched (`isFinishedLaunching == true`) non-self
/// sibling when the kernel lock was acquired, preventing any 0-survivor race with a concurrent
/// lock-aware contender that has not yet exited from `App.init()`.
public struct RunningInstanceInfo: Equatable, Sendable {
    public let processIdentifier: Int32
    public let launchDate: Date?
    public let isTerminated: Bool
    public let isFinishedLaunching: Bool
    public let bundlePath: String?

    public init(
        processIdentifier: Int32,
        launchDate: Date?,
        isTerminated: Bool = false,
        isFinishedLaunching: Bool = true,
        bundlePath: String? = nil
    ) {
        self.processIdentifier = processIdentifier
        self.launchDate = launchDate
        self.isTerminated = isTerminated
        self.isFinishedLaunching = isFinishedLaunching
        self.bundlePath = bundlePath
    }
}

/// Outcome of single-instance arbitration at app launch.
public enum SingleInstanceDecision: Equatable, Sendable {
    /// No older active sibling exists; this process owns the singleton.
    case proceed
    /// An older active sibling is already running; this process should notify it and exit.
    case yieldToOlderSibling(older: RunningInstanceInfo, bundlePathDiffers: Bool)
}

/// Process-lifetime nonblocking advisory file lock (`flock`) that enforces single-instance
/// ownership at the OS kernel level regardless of PID wraparound or `NSRunningApplication.launchDate`
/// availability.
///
/// WHY: Pure heuristic comparisons over `NSRunningApplication` snapshots cannot enforce exclusion
/// across sequential launches when `launchDate` is missing or tied. Holding an open
/// `flock(LOCK_EX | LOCK_NB)` descriptor for process lifetime guarantees at most one lock-aware
/// survivor and automatically releases on exit or `SIGKILL`.
public final class SingleInstanceLock: @unchecked Sendable {
    public enum AcquisitionResult: Sendable {
        /// Lock acquired; keep the returned handle alive for the entire process lifetime.
        case acquired(SingleInstanceLock)
        /// Another live process already holds the exclusive lock.
        case alreadyHeld
        /// Lock file could not be opened or locked; carries a human-readable diagnostic reason so
        /// callers can log degraded exclusion and fall back to sibling-based arbitration.
        case unavailable(String)
    }

    private let lockQueue = DispatchQueue(label: "dev.opendisplay.single-instance-lock")
    private var fileDescriptor: Int32
    public let lockPath: String

    /// Whether the underlying file descriptor is currently held open.
    public var isHeld: Bool {
        lockQueue.sync { fileDescriptor >= 0 }
    }

    private init(fileDescriptor: Int32, lockPath: String) {
        self.fileDescriptor = fileDescriptor
        self.lockPath = lockPath
    }

    deinit {
        release()
    }

    /// Explicitly releases the underlying file descriptor (idempotent).
    public func release() {
        lockQueue.sync {
            guard fileDescriptor >= 0 else { return }
            _ = flock(fileDescriptor, LOCK_UN)
            _ = close(fileDescriptor)
            fileDescriptor = -1
        }
    }

    /// Attempts to acquire a nonblocking exclusive lock at `lockURL`.
    public static func tryAcquire(at lockURL: URL) -> AcquisitionResult {
        let dirURL = lockURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: dirURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return .unavailable("createDirectory failed: \(error.localizedDescription)")
        }

        let path = lockURL.path
        let flags = O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW
        let fd = open(path, flags, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            let err = errno
            return .unavailable("open failed (errno \(err): \(String(cString: strerror(err))))")
        }

        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            return .acquired(SingleInstanceLock(fileDescriptor: fd, lockPath: path))
        }

        let err = errno
        _ = close(fd)
        if err == EWOULDBLOCK || err == EAGAIN {
            return .alreadyHeld
        }
        return .unavailable("flock failed (errno \(err): \(String(cString: strerror(err))))")
    }
}

/// Pure single-instance arbitration policy shared by the macOS app and cross-platform SwiftPM tests.
///
/// WHY: Comparing raw PIDs (`sibling.pid < mine`) breaks after macOS wraps PIDs around ~99998.
/// `isOlder(_:than:)` uses the strict lexicographic key `(launchDate == nil ? 1 : 0, launchDate, pid)`,
/// guaranteeing irreflexivity, antisymmetry, and transitivity across all distinct PIDs.
public enum SingleInstancePolicy {
    private static func sortKey(_ info: RunningInstanceInfo) -> (Int, Double, Int32) {
        if let date = info.launchDate {
            return (0, date.timeIntervalSinceReferenceDate, info.processIdentifier)
        }
        return (1, 0, info.processIdentifier)
    }

    /// Strict total order on distinct PIDs: dated instances precede undated instances; earlier
    /// `launchDate` precedes later `launchDate`; ties break deterministically by lowest PID.
    public static func isOlder(_ candidate: RunningInstanceInfo, than current: RunningInstanceInfo) -> Bool {
        guard candidate.processIdentifier != current.processIdentifier else { return false }
        return sortKey(candidate) < sortKey(current)
    }

    /// Evaluates whether `current` may proceed or must yield to an older active sibling.
    ///
    /// When `yieldToAnyFinishedSibling` is `true` (used by a process still in `App.init()` that
    /// holds the kernel lock), *any* live non-self sibling with `isFinishedLaunching == true` is
    /// already an established pre-lock incumbent and wins unconditionally regardless of timestamp
    /// availability or ties; `isOlder` selects the oldest among multiple finished incumbents.
    /// When `false` (degraded fallback without a kernel lock), only strictly older siblings win.
    public static func evaluate(
        current: RunningInstanceInfo,
        siblings: [RunningInstanceInfo],
        yieldToAnyFinishedSibling: Bool = false
    ) -> SingleInstanceDecision {
        let olderSiblings = siblings.filter {
            !$0.isTerminated
                && $0.processIdentifier != current.processIdentifier
                && (yieldToAnyFinishedSibling ? $0.isFinishedLaunching : isOlder($0, than: current))
        }
        guard let oldest = olderSiblings.min(by: { isOlder($0, than: $1) }) else {
            return .proceed
        }
        return .yieldToOlderSibling(
            older: oldest,
            bundlePathDiffers: bundlePathsDiffer(oldest.bundlePath, current.bundlePath)
        )
    }

    /// Picks the best diagnostic sibling when `SingleInstanceLock` already proved another instance
    /// is active (handles upgrades where the incumbent has a different bundle path).
    public static func diagnosticIncumbent(
        current: RunningInstanceInfo,
        siblings: [RunningInstanceInfo]
    ) -> (sibling: RunningInstanceInfo, bundlePathDiffers: Bool)? {
        let active = siblings.filter {
            !$0.isTerminated && $0.processIdentifier != current.processIdentifier
        }
        guard let chosen = active.min(by: { isOlder($0, than: $1) }) else {
            return nil
        }
        return (chosen, bundlePathsDiffer(chosen.bundlePath, current.bundlePath))
    }

    /// Compares two optional bundle paths after standardization.
    public static func bundlePathsDiffer(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs = normalizedPath(lhs), let rhs = normalizedPath(rhs) else {
            return false
        }
        return lhs != rhs
    }

    private static func normalizedPath(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: raw).standardizedFileURL.path
    }
}

/// Complete launch-time arbitration outcome combining kernel lock ownership and legacy sibling
/// fallback, extracted so both the app entry point and unit tests run the exact same state machine.
public enum SingleInstanceArbitrationOutcome: Sendable {
    /// Proceed with launch, retaining `lock` (if acquired) for the process lifetime.
    /// `degradedLockReason` is non-nil only when the lock file was unavailable and fallback ran.
    case proceed(lock: SingleInstanceLock?, degradedLockReason: String?)
    /// Yield to an existing incumbent and exit before creating application state.
    case yield(olderPID: Int32?, bundlePathDiffers: Bool, degradedLockReason: String?)
}

/// Executes the authoritative lock-first, legacy-compatible single-instance protocol.
///
/// INVARIANT: Acquires the kernel `flock` *before* evaluating siblings. Lock holders yield to any
/// already-launched (`isFinishedLaunching == true`) non-self sibling, which cannot be a concurrent
/// lock-aware contender stuck in `App.init()`, eliminating the 0-survivor race while keeping
/// compatibility with pre-lock releases.
public enum SingleInstanceCoordinator {
    public static func arbitrate(
        lockURL: URL?,
        current: RunningInstanceInfo,
        siblingsProvider: () -> [RunningInstanceInfo]
    ) -> SingleInstanceArbitrationOutcome {
        var acquiredLock: SingleInstanceLock?
        var degradedReason: String?

        if let lockURL {
            switch SingleInstanceLock.tryAcquire(at: lockURL) {
            case let .acquired(lock):
                acquiredLock = lock
            case .alreadyHeld:
                let siblings = siblingsProvider()
                let diag = SingleInstancePolicy.diagnosticIncumbent(current: current, siblings: siblings)
                return .yield(
                    olderPID: diag?.sibling.processIdentifier,
                    bundlePathDiffers: diag?.bundlePathDiffers ?? false,
                    degradedLockReason: nil
                )
            case let .unavailable(reason):
                degradedReason = reason
            }
        } else {
            degradedReason = "applicationSupportDirectory unavailable"
        }

        // Snapshot siblings strictly AFTER lock acquisition so we never act on pre-lock state.
        // When we hold the kernel lock, any already-launched (`isFinishedLaunching == true`)
        // non-self sibling is an established pre-lock incumbent and wins unconditionally (even if
        // its timestamp is missing or tied); concurrent lock-aware contenders in `App.init()` have
        // `isFinishedLaunching == false` and will exit on `.alreadyHeld`.
        let siblings = siblingsProvider()
        let yieldToAnyFinished = acquiredLock != nil
        if case let .yieldToOlderSibling(older, bundlePathDiffers) = SingleInstancePolicy.evaluate(
            current: current,
            siblings: siblings,
            yieldToAnyFinishedSibling: yieldToAnyFinished
        ) {
            acquiredLock?.release()
            return .yield(
                olderPID: older.processIdentifier,
                bundlePathDiffers: bundlePathDiffers,
                degradedLockReason: degradedReason
            )
        }

        return .proceed(lock: acquiredLock, degradedLockReason: degradedReason)
    }
}
