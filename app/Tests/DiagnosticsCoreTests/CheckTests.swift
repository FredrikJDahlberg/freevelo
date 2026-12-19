import Foundation
import Testing
import VeloCore
@testable import DiagnosticsCore

/// The checks against a simulated trainer, whose clock takes no real time.
@MainActor @Suite struct CheckTests {
    private func connected(
        _ faults: SimulatedTrainer.Faults = .init()
    ) async throws -> (SimulatedTrainer, DiagnosticSession, CheckRunner) {
        let trainer = SimulatedTrainer(clock: .virtual, faults: faults)
        let session = DiagnosticSession()
        session.connect(to: trainer)
        #expect(try await session.waitUntilReady(within: 10))
        return (trainer, session, CheckRunner(session: session))
    }

    private let flatRoad = ControlCommand.flatRoad.data

    @Test func sendsNothingByItself() async throws {
        let (trainer, session, checks) = try await connected()
        try await session.wait(5)
        await checks.run(.services)
        await checks.run(.connection)
        #expect(checks.reports[.services]?.verdict == .passed)
        #expect(checks.reports[.connection]?.verdict == .passed)
        await session.disconnect()
        #expect(session.link == .disconnected)
        #expect(trainer.received.isEmpty)
    }

    @Test func refusesCommandsWithoutControl() async throws {
        let (_, session, _) = try await connected()
        let refused = await session.send(.mode(.erg(watts: 100)))
        guard case .reply(0x05, _) = refused else {
            Issue.record("Unexpected outcome: \(refused)")
            return
        }
        #expect(session.targets.isEmpty)
        #expect(await session.send(.requestControl).succeeded)
        #expect(await session.send(.mode(.erg(watts: 100))).succeeded)
        #expect(session.targets.last?.watts == 100)
        #expect(session.mayHoldLoad)
        #expect(await session.send(.flatRoad).succeeded)
        #expect(!session.mayHoldLoad)
    }

    @Test func passesAWorkingTrainer() async throws {
        let (trainer, session, checks) = try await connected()
        for kind in CheckKind.allCases {
            await checks.run(kind)
            #expect(checks.reports[kind]?.verdict == .passed, "\(kind): \(checks.reports[kind]?.results ?? [])")
            #expect(session.link == .ready)
        }
        #expect(!session.mayHoldLoad)
        #expect(checks.running == nil)
        #expect(trainer.received.contains(ControlCommand.mode(.erg(watts: 180)).data))
        #expect(checks.reports[.reconnect]?.results.filter { $0.verdict == .passed }.count == 3)
    }

    @Test func releasesBeforeDisconnecting() async throws {
        let (trainer, session, _) = try await connected()
        await session.send(.requestControl)
        await session.send(.mode(.erg(watts: 200)))
        let start = session.now
        await session.disconnect()
        #expect(session.link == .disconnected)
        #expect(trainer.received.last == flatRoad)
        #expect(session.now - start > 3)
    }

    @Test func noticesARefusalAfterAFastRelease() async throws {
        var faults = SimulatedTrainer.Faults()
        faults.refusesControlAfterFastRelease = true
        let (_, _, safe) = try await connected(faults)
        await safe.run(.reconnect)
        #expect(safe.reports[.reconnect]?.verdict == .passed)

        let (_, _, fast) = try await connected(faults)
        fast.options.releasePause = 0
        await fast.run(.reconnect)
        let last = try #require(fast.reports[.reconnect]?.results.last)
        #expect(last.verdict == .failed)
        #expect(last.detail.contains("4 requests") && last.detail.contains("0x80"))
    }

    @Test func reportsCommandsWithoutAReply() async throws {
        var faults = SimulatedTrainer.Faults()
        faults.ignoredOperations = [0x05]
        let (trainer, session, checks) = try await connected(faults)
        await checks.run(.control)
        let failed = checks.reports[.control]?.results.filter { $0.verdict == .failed }
        #expect(failed?.map(\.title) == ["Target of 100 W"])
        // The target may have been taken all the same.
        #expect(trainer.received.last == flatRoad)
        #expect(!session.mayHoldLoad)
    }

    @Test func failsAnInaccurateErg() async throws {
        var faults = SimulatedTrainer.Faults()
        faults.powerError = 40
        let (trainer, _, checks) = try await connected(faults)
        await checks.run(.erg)
        let steps = checks.reports[.erg]?.results.filter { $0.verdict != .information } ?? []
        #expect(steps.count == 3)
        #expect(steps.allSatisfy { $0.verdict == .failed && $0.detail.contains("Never settled") })
        #expect(trainer.received.last == flatRoad)
    }

    @Test func takesTheLoadOffWhenTheRiderStops() async throws {
        var faults = SimulatedTrainer.Faults()
        faults.riderStopsAfter = 25
        let (trainer, session, checks) = try await connected(faults)
        await checks.run(.erg)
        #expect(checks.reports[.erg]?.results.last?.detail.contains("stopped pedaling") == true)
        #expect(trainer.received.last == flatRoad)
        #expect(!session.mayHoldLoad)
    }

    @Test func setsNoLoadWhenNobodyPedals() async throws {
        var faults = SimulatedTrainer.Faults()
        faults.riderStopsAfter = 0
        let (trainer, _, checks) = try await connected(faults)
        await checks.run(.erg)
        #expect(checks.reports[.erg]?.verdict == .failed)
        #expect(!trainer.received.contains { $0.first == 0x05 })
    }

    @Test func noticesLostLinksAndSilence() async throws {
        var faults = SimulatedTrainer.Faults()
        faults.losesLinkAfter = 20
        let (_, session, checks) = try await connected(faults)
        await checks.run(.connection)
        #expect(session.link == .disconnected)
        #expect(checks.reports[.connection]?.results.last?.title == "Link")
        #expect(checks.reports[.connection]?.verdict == .failed)
        #expect(session.traffic.contains { $0.kind == .problem && $0.text.contains("last signal") })

        faults = SimulatedTrainer.Faults()
        faults.dataStopsAfter = 30
        let (_, _, silent) = try await connected(faults)
        await silent.run(.connection)
        let failed = silent.reports[.connection]?.results.filter { $0.verdict == .failed }
        #expect(failed?.map(\.title) == ["Indoor Bike Data", "Cycling Power Measurement"])
    }

    @Test func stoppingTakesTheLoadOff() async throws {
        let (trainer, session, checks) = try await connected()
        checks.start(.erg)
        while !session.mayHoldLoad { await Task.yield() }
        await checks.stop()
        #expect(checks.running == nil)
        #expect(checks.reports[.erg]?.wasStopped == true)
        #expect(trainer.received.last == flatRoad)
        #expect(!session.mayHoldLoad)
    }

    @Test func writesAReport() async throws {
        let (_, session, checks) = try await connected()
        await checks.run(.services)
        let text = DiagnosticReport.text(session: session, checks: checks)
        #expect(text.contains("simulated trainer, not a real one"))
        #expect(text.contains("- Firmware Revision: 1.0"))
        #expect(text.contains("### Services"))
        #expect(text.contains("- Passed: Fitness Machine service. Found."))
        #expect(text.contains("Control Point (`2AD9`): indicate, write"))
    }
}
