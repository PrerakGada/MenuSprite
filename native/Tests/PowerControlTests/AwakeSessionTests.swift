import Foundation
import Testing
@testable import PowerControl

@Test func manualExpiryClearsTheSessionAndSleepOnlyPausesIt() {
    var session = AwakeSession()
    let now = Date(timeIntervalSince1970: 100)
    session.start(duration: 10, now: now)
    session.expire(now: now.addingTimeInterval(9)); #expect(session.manual)
    session.expire(now: now.addingTimeInterval(10)); #expect(!session.manual && session.deadline == nil)
    #expect(session.pauseReason(locked:false,pauseWhenLocked:true,acOnly:false,externalPower:nil) == nil)
    // A sleep pauses Keep Awake; it is still on after waking (27 Nov: it used to be found off).
    session.start(duration: 0, now: now); session.sleep()
    #expect(session.manual)
    #expect(session.pauseReason(locked:false,pauseWhenLocked:false,acOnly:false,externalPower:true) != nil)
    session.wake()
    #expect(session.manual && session.pauseReason(locked:false,pauseWhenLocked:false,acOnly:false,externalPower:true) == nil)
    // A timed session whose time ran out during the sleep ends on wake.
    session.start(duration: 10, now: now); session.sleep(); session.wake()
    session.expire(now: now.addingTimeInterval(3600))
    #expect(!session.manual && session.deadline == nil)
}
@Test func inactiveLockedAndUnknownPowerStatesPauseAwakeRequests() {
    var session = AwakeSession(); session.start(duration: 0)
    session.sessionActive = false
    #expect(session.pauseReason(locked:false,pauseWhenLocked:false,acOnly:false,externalPower:true) != nil)
    session.sessionActive = true
    #expect(session.pauseReason(locked:true,pauseWhenLocked:true,acOnly:false,externalPower:true) != nil)
    #expect(session.pauseReason(locked:true,pauseWhenLocked:false,acOnly:false,externalPower:true) == nil)
    for external in [false, nil] as [Bool?] {
        #expect(session.pauseReason(locked:false,pauseWhenLocked:false,acOnly:true,externalPower:external) != nil)
    }
    #expect(session.pauseReason(locked:false,pauseWhenLocked:false,acOnly:true,externalPower:true) == nil)
}

@Test func persistenceRestoresIndefiniteAndUnexpiredTimedSessionsAndDropsExpired() throws {
    let now = Date(timeIntervalSince1970: 1_000)

    // Indefinite session survives restart.
    var original = AwakeSession()
    original.start(duration: 0, now: now)
    let encodedIndefinite = try JSONEncoder().encode(original.persistence)
    let decodedIndefinite = try JSONDecoder().decode(AwakePersistence.self, from: encodedIndefinite)
    var restored = AwakeSession()
    let restoredIndefinite = restored.restore(decodedIndefinite, now: now.addingTimeInterval(86_400))
    #expect(restoredIndefinite && restored.manual && restored.deadline == nil)

    // Timed session survives restart while still before its deadline.
    original.start(duration: 3_600, now: now)
    let timed = original.persistence
    var restoredTimed = AwakeSession()
    let restoredBeforeDeadline = restoredTimed.restore(timed, now: now.addingTimeInterval(1_800))
    #expect(restoredBeforeDeadline && restoredTimed.manual && restoredTimed.deadline == now.addingTimeInterval(3_600))

    // Timed session that expired while MenuSprite/Mac was off is not restarted.
    var expiredTimed = AwakeSession()
    let restoredAfterDeadline = expiredTimed.restore(timed, now: now.addingTimeInterval(3_600))
    #expect(!restoredAfterDeadline && !expiredTimed.manual && expiredTimed.deadline == nil)

    // Explicitly stopped session stays off.
    original.cancelManual()
    var stopped = AwakeSession()
    let restoredStopped = stopped.restore(original.persistence, now: now)
    #expect(!restoredStopped && !stopped.manual)
}
