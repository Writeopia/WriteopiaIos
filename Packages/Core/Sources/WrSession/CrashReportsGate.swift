/// The crash reporter behind `CrashReportsGate`.
@MainActor
public protocol CrashReporter: AnyObject {
    /// Whether reports are sent. The reporter remembers it between launches.
    var isCollectionEnabled: Bool { get set }
    /// Starts catching crashes. False when the app was built without a configuration.
    func start() -> Bool
    /// Deletes the reports of previous launches that weren't sent, then calls `onDiscarded`.
    func discardUnsentReports(onDiscarded: @escaping @MainActor () -> Void)
}

/// Lets crash reports out only while they are allowed, like the `CrashReportsGate` of the Android
/// app. The reporter isn't even started before that.
///
/// With the collection off, the reporter still keeps the crashes on the device and sends them once
/// it is turned on. A crash of the private space must never be sent, so what was kept is deleted
/// before turning the collection on.
@MainActor
public final class CrashReportsGate {
    private enum State {
        case notStarted
        case discarding
        case started
        case unavailable
    }

    private let reporter: CrashReporter
    private var state = State.notStarted
    private var isAllowed = false

    public init(reporter: CrashReporter) {
        self.reporter = reporter
    }

    public func setAllowed(_ allowed: Bool) {
        isAllowed = allowed
        switch state {
        case .notStarted:
            if allowed { start() }
        case .started:
            reporter.isCollectionEnabled = allowed
        case .discarding, .unavailable:
            // `isAllowed` is applied when the discard ends.
            break
        }
    }

    private func start() {
        guard reporter.start() else {
            state = .unavailable
            return
        }
        // It was on in the last launch: the unsent reports are of a connected workspace.
        if reporter.isCollectionEnabled {
            state = .started
            return
        }
        state = .discarding
        reporter.discardUnsentReports { [weak self] in
            guard let self else { return }
            state = .started
            reporter.isCollectionEnabled = isAllowed
        }
    }
}
