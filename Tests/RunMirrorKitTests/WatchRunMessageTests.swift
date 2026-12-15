//
//  WatchRunMessageTests.swift
//  RunMirrorKitTests
//
//  What crosses between phone and watch survives the trip, the watch counts
//  down from the state alone, and the save rule tells an app's own workouts
//  from everyone else's.
//

import XCTest
@testable import RunMirrorKit

final class WatchRunMessageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func state(endsAt: Date?, paused: Int? = nil) -> WatchRunState {
        WatchRunState(runID: "r", status: .running, planName: "evening", exercise: "seiza", side: "",
                      isResting: false, restLabel: "", next: "kiza", nextIsNewRound: false,
                      round: 1, rounds: 2, durationSec: 40, endsAt: endsAt, pausedRemainingSec: paused,
                      segment: 3, saveToHealth: true, sentAt: now)
    }

    func testStateRoundTrips() {
        let s = state(endsAt: now.addingTimeInterval(30))
        XCTAssertEqual(WatchRunMessage.state(in: WatchRunMessage.encode(s)), s)
        XCTAssertTrue(WatchRunMessage.isRunMessage(WatchRunMessage.encode(s)))
    }

    /// The watch's "what's the run now?" is the run's, and nothing else.
    func testStateRequestIsARunMessage() {
        let request = WatchRunMessage.encodeStateRequest()
        XCTAssertTrue(WatchRunMessage.isStateRequest(request))
        XCTAssertTrue(WatchRunMessage.isRunMessage(request))
        XCTAssertNil(WatchRunMessage.state(in: request))
        XCTAssertNil(WatchRunMessage.command(in: request))
        XCTAssertFalse(WatchRunMessage.isStateRequest(WatchRunMessage.encode(.toggle)))
    }

    /// Every try of one press carries the same id, and when it was pressed.
    func testCommandCarriesIDAndSentAt() {
        let message = WatchRunMessage.encode(.toggle, id: "abc", sentAt: now)
        XCTAssertEqual(WatchRunMessage.command(in: message), .toggle)
        XCTAssertEqual(WatchRunMessage.commandID(in: message), "abc")
        XCTAssertEqual(WatchRunMessage.commandSentAt(in: message), now)
        XCTAssertNil(WatchRunMessage.commandID(in: WatchRunMessage.encode(.toggle)))
    }

    /// ⏯ pauses on the wrist at once, keeping what was left.
    func testToggleGuessPauses() throws {
        let running = state(endsAt: now.addingTimeInterval(12))
        let guess = try XCTUnwrap(running.applying(.toggle, at: now))
        XCTAssertTrue(guess.isPaused)
        XCTAssertEqual(guess.pausedRemainingSec, 12)
        XCTAssertGreaterThan(guess.sentAt, running.sentAt)
    }

    /// …and resumes from where it was.
    func testToggleGuessResumes() throws {
        let paused = state(endsAt: nil, paused: 12)
        let guess = try XCTUnwrap(paused.applying(.toggle, at: now))
        XCTAssertFalse(guess.isPaused)
        XCTAssertEqual(guess.endsAt, now.addingTimeInterval(12))
        XCTAssertNil(guess.pausedRemainingSec)
    }

    /// Only ⏯ on a run that's going is guessed.
    func testOnlyToggleIsGuessed() {
        let running = state(endsAt: now.addingTimeInterval(12))
        XCTAssertNil(running.applying(.forward, at: now))
        XCTAssertNil(running.applying(.back, at: now))
        var finished = running
        finished.status = .finished
        XCTAssertNil(finished.applying(.toggle, at: now))
    }

    func testSidesRoundTrip() {
        var s = state(endsAt: now.addingTimeInterval(30))
        s.sides = [.init(name: "Right", label: "R", status: .done),
                   .init(name: "Left", label: "L", status: .current)]
        XCTAssertEqual(WatchRunMessage.state(in: WatchRunMessage.encode(s))?.sides, s.sides)
    }

    /// A phone that predates sides still drives a watch that knows them.
    func testAStateWithoutSidesDecodesWithNone() throws {
        let s = state(endsAt: now.addingTimeInterval(30))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "sides"))
        let old = try JSONSerialization.data(withJSONObject: json)
        let decoded = try XCTUnwrap(WatchRunMessage.state(in: [WatchRunMessage.stateKey: old]))
        XCTAssertEqual(decoded.sides, [])
        XCTAssertEqual(decoded, s)
    }

    func testCommandsHeartRateAndNotesRoundTrip() {
        XCTAssertEqual(WatchRunMessage.command(in: WatchRunMessage.encode(WatchRunCommand.back)), .back)
        XCTAssertEqual(WatchRunMessage.heartRate(in: WatchRunMessage.encode(heartRate: 64)), 64)
        let note = WatchWorkoutNote(runID: "r", text: "not saved")
        XCTAssertEqual(WatchRunMessage.workoutNote(in: WatchRunMessage.encode(note)), note)
        XCTAssertNil(WatchRunMessage.state(in: WatchRunMessage.encode(heartRate: 64)))
    }

    func testOtherFeaturesMessagesArentTheRuns() {
        XCTAssertFalse(WatchRunMessage.isRunMessage(["sitActive": true]))
        XCTAssertFalse(WatchRunMessage.isRunMessage(["checkIn": "tap", "t": 1.0]))
        XCTAssertFalse(WatchRunMessage.isRunMessage(["streaming": true]))
    }

    func testCountsDownFromEndsAtRoundingUp() {
        let s = state(endsAt: now.addingTimeInterval(30))
        XCTAssertFalse(s.isPaused)
        XCTAssertEqual(s.remainingSec(at: now), 30)
        XCTAssertEqual(s.remainingSec(at: now.addingTimeInterval(12.5)), 18)
        XCTAssertEqual(s.remainingSec(at: now.addingTimeInterval(99)), 0)
    }

    func testPausedHoldsWhatWasLeft() {
        let s = state(endsAt: nil, paused: 12)
        XCTAssertTrue(s.isPaused)
        XCTAssertEqual(s.remainingSec(at: now.addingTimeInterval(500)), 12)
    }

    func testOwnSourceAppIsTheAsker() {
        typealias W = WatchWorkoutSaveRule.OtherWorkout
        XCTAssertEqual(W(start: now, end: now, bundleID: "x", sourceApp: "meditate", ownSourceApp: "meditate").source,
                       .ownApp)
        XCTAssertEqual(W(start: now, end: now, bundleID: "x", sourceApp: "bioMechanic", ownSourceApp: "meditate").source,
                       .other)
        XCTAssertEqual(W(start: now, end: now, bundleID: "com.sphericalwave.jiujitsu.flow", sourceApp: nil,
                         ownSourceApp: "meditate").source, .flow)
    }

    func testOwnWorkoutDoesntBlockSaving() {
        let end = now.addingTimeInterval(600)
        let readings = stride(from: 0.0, to: 600, by: 5).map { now.addingTimeInterval($0) }
        let mine = WatchWorkoutSaveRule.OtherWorkout(start: now, end: end, source: .ownApp)
        XCTAssertEqual(WatchWorkoutSaveRule.decide(enabled: true, start: now, end: end, activeDuration: 600,
                                                   heartRateTimes: readings, others: [mine]), .save)
        let theirs = WatchWorkoutSaveRule.OtherWorkout(start: now, end: end, source: .other)
        XCTAssertEqual(WatchWorkoutSaveRule.decide(enabled: true, start: now, end: end, activeDuration: 600,
                                                   heartRateTimes: readings, others: [theirs]), .recordedElsewhere)
    }

    // MARK: Long pause

    func testLongPauseStages() {
        XCTAssertEqual(LongPause.stage(pausedFor: 9 * 60, promptAfterMin: 10, endAfterMin: 30), .none)
        XCTAssertEqual(LongPause.stage(pausedFor: 10 * 60, promptAfterMin: 10, endAfterMin: 30), .prompt)
        XCTAssertEqual(LongPause.stage(pausedFor: 30 * 60, promptAfterMin: 10, endAfterMin: 30), .end)
        // 0 turns a stage off.
        XCTAssertEqual(LongPause.stage(pausedFor: 60 * 60, promptAfterMin: 10, endAfterMin: 0), .prompt)
        XCTAssertEqual(LongPause.stage(pausedFor: 60 * 60, promptAfterMin: 0, endAfterMin: 0), .none)
    }

    /// Counted from when the phone paused; a running run, or a paused one
    /// from a phone that doesn't say when, is never in one.
    func testStateLongPause() {
        var s = state(endsAt: nil, paused: 12)
        XCTAssertEqual(s.longPause(at: now.addingTimeInterval(3600)), .none)
        s.pausedAt = now
        XCTAssertEqual(s.longPause(at: now.addingTimeInterval(11 * 60)), .prompt)
        XCTAssertEqual(s.longPause(at: now.addingTimeInterval(31 * 60)), .end)
        s.status = .left
        XCTAssertEqual(s.longPause(at: now.addingTimeInterval(31 * 60)), .none)
        var running = state(endsAt: now.addingTimeInterval(30))
        running.pausedAt = now
        XCTAssertEqual(running.longPause(at: now.addingTimeInterval(31 * 60)), .none)
    }

    /// ⏯ guessed on the wrist pauses from now, and resuming clears it.
    func testTogglingSetsPausedAt() {
        let paused = state(endsAt: now.addingTimeInterval(30)).applying(.toggle, at: now)
        XCTAssertEqual(paused?.pausedAt, now)
        XCTAssertNil(paused?.applying(.toggle, at: now)?.pausedAt)
    }

    /// A phone from before the long pause sends none of it: the defaults.
    func testOldStateDecodesWithLongPauseDefaults() throws {
        var s = state(endsAt: nil, paused: 12)
        s.pausedAt = now
        s.pausePromptMin = 5
        XCTAssertEqual(WatchRunMessage.state(in: WatchRunMessage.encode(s))?.pausePromptMin, 5)
        let data = try XCTUnwrap(WatchRunMessage.encode(s)[WatchRunMessage.stateKey] as? Data)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "pausedAt")
        json.removeValue(forKey: "pausePromptMin")
        json.removeValue(forKey: "pauseEndMin")
        let old = try JSONSerialization.data(withJSONObject: json)
        let decoded = try XCTUnwrap(WatchRunMessage.state(in: [WatchRunMessage.stateKey: old]))
        XCTAssertNil(decoded.pausedAt)
        XCTAssertEqual(decoded.pausePromptMin, WatchWorkoutSettings.defaultPausePromptMin)
        XCTAssertEqual(decoded.pauseEndMin, WatchWorkoutSettings.defaultPauseEndMin)
    }

    // MARK: - Rated sets

    private let request = WatchSetLogRequest(id: "set-1", exercise: "shinbox twist", reps: 6, rpt: 8, rpe: 6,
                                             rpd: 2, suggestion: .progress, progressTo: "table lift",
                                             regressTo: nil)

    /// A run waiting for a set to be logged carries what to log, and survives
    /// the trip.
    func testStateWithLogRequestRoundTrips() {
        var s = state(endsAt: nil, paused: 0)
        s.log = request
        XCTAssertEqual(WatchRunMessage.state(in: WatchRunMessage.encode(s))?.log, request)
    }

    /// A phone that predates rated runs sends no log, and that's no log.
    func testStateWithoutLogDecodesNil() throws {
        let s = state(endsAt: now)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        json.removeValue(forKey: "log")
        let decoded = try JSONDecoder().decode(WatchRunState.self,
                                               from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.log)
    }

    /// A set logged on the watch goes like a command: an id and when it was
    /// sent, so a retry is acted on once and a stale one not at all.
    func testSetLogRoundTripsWithIDAndSentAt() {
        let log = WatchSetLog(requestID: "set-1", reps: 7, rpt: 9, rpe: 7, rpd: 1, decision: .progress)
        let message = WatchRunMessage.encode(log, id: "press-1", sentAt: now)
        XCTAssertEqual(WatchRunMessage.setLog(in: message), log)
        XCTAssertEqual(WatchRunMessage.commandID(in: message), "press-1")
        XCTAssertEqual(WatchRunMessage.commandSentAt(in: message), now)
        XCTAssertTrue(WatchRunMessage.isRunMessage(message))
        XCTAssertNil(WatchRunMessage.command(in: message))
        XCTAssertNil(WatchRunMessage.setLog(in: WatchRunMessage.encode(.toggle)))
    }

    /// An isometric hold survives the trip; a request without the flag
    /// (an older phone) is a set of reps.
    func testIsometricRequestRoundTrips() throws {
        var hold = request
        hold.isometric = true
        var s = state(endsAt: nil, paused: 0)
        s.log = hold
        XCTAssertEqual(WatchRunMessage.state(in: WatchRunMessage.encode(s))?.log?.isHold, true)
        let old = try JSONDecoder().decode(WatchSetLogRequest.self, from: JSONEncoder().encode(request))
        XCTAssertFalse(old.isHold)
    }
}
