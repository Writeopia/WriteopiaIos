import Testing
import WrSession

@MainActor
@Suite struct CrashReportsGateTests {
    @Test func theReporterIsNotStartedInThePrivateSpace() {
        let reporter = FakeReporter()
        CrashReportsGate(reporter: reporter).setAllowed(false)
        #expect(reporter.calls.isEmpty)
    }

    @Test func reportsKeptBeforeConnectingAreDeletedBeforeTheCollectionIsOn() {
        let reporter = FakeReporter()
        let gate = CrashReportsGate(reporter: reporter)

        gate.setAllowed(true)
        #expect(reporter.calls == ["start", "discard"])

        reporter.finishDiscard()
        #expect(reporter.calls == ["start", "discard", "enabled=true"])
    }

    @Test func reportsOfAConnectedWorkspaceSurviveTheNextLaunch() {
        let reporter = FakeReporter(enabledInLastLaunch: true)
        CrashReportsGate(reporter: reporter).setAllowed(true)
        #expect(reporter.calls == ["start"])
        #expect(reporter.isCollectionEnabled)
    }

    @Test func leavingTheConnectedWorkspaceTurnsTheCollectionOff() {
        let reporter = FakeReporter(enabledInLastLaunch: true)
        let gate = CrashReportsGate(reporter: reporter)

        gate.setAllowed(true)
        gate.setAllowed(false)
        #expect(!reporter.isCollectionEnabled)

        gate.setAllowed(true)
        #expect(reporter.calls == ["start", "enabled=false", "enabled=true"])
    }

    @Test func leavingWhileTheOldReportsAreDeletedKeepsTheCollectionOff() {
        let reporter = FakeReporter()
        let gate = CrashReportsGate(reporter: reporter)

        gate.setAllowed(true)
        gate.setAllowed(false)
        reporter.finishDiscard()
        #expect(!reporter.isCollectionEnabled)
    }

    @Test func nothingIsCalledOnAReporterWithoutConfiguration() {
        let reporter = FakeReporter(isAvailable: false)
        let gate = CrashReportsGate(reporter: reporter)

        gate.setAllowed(true)
        gate.setAllowed(false)
        #expect(reporter.calls == ["start"])
    }
}

@MainActor
private final class FakeReporter: CrashReporter {
    private(set) var calls: [String] = []
    private let isAvailable: Bool
    private var onDiscarded: (@MainActor () -> Void)?
    var isCollectionEnabled: Bool {
        didSet { calls.append("enabled=\(isCollectionEnabled)") }
    }

    init(isAvailable: Bool = true, enabledInLastLaunch: Bool = false) {
        self.isAvailable = isAvailable
        isCollectionEnabled = enabledInLastLaunch
    }

    func start() -> Bool {
        calls.append("start")
        return isAvailable
    }

    func discardUnsentReports(onDiscarded: @escaping @MainActor () -> Void) {
        calls.append("discard")
        self.onDiscarded = onDiscarded
    }

    func finishDiscard() { onDiscarded?() }
}
