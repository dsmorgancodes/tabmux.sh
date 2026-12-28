import Foundation
import Testing
@testable import TabmuxCore

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private func after(_ days: Double) -> Date { start.addingTimeInterval(days * 86_400) }

@Test func trialLastsFourteenDays() {
    let trial = Trial(started: start)
    #expect(trial.daysLeft(at: start) == 14)
    #expect(trial.daysLeft(at: after(0.5)) == 14)
    #expect(trial.daysLeft(at: after(1)) == 13)
    #expect(trial.daysLeft(at: after(13.99)) == 1)
    #expect(trial.daysLeft(at: after(14)) == 0)
    #expect(trial.daysLeft(at: after(400)) == 0)
}

@Test func turningTheClockBackAddsNothing() {
    var trial = Trial(started: start)
    trial.see(after(10))
    #expect(trial.daysLeft(at: after(2)) == 4)
    trial.see(after(2))
    #expect(trial.daysLeft(at: after(2)) == 4)
    #expect(trial.daysLeft(at: after(-30)) == 4)
}

@Test func deletingOneCopyDoesNotRestartTheTrial() {
    var old = Trial(started: start)
    old.see(after(9))
    let new = Trial(started: after(9))
    #expect(new.combined(with: old) == old)
    #expect(old.combined(with: new) == old)
}
