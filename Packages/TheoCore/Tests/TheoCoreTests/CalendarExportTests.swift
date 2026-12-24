import Foundation
import Testing
@testable import TheoCore

@Suite("Tasks with a time in the calendar")
struct CalendarExportTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    private func task(_ title: String = "Send the offer", inHours hours: Double = 3, time: Bool = true,
                      estimate: Double = 0, done: Bool = false, deleted: Bool = false, notes: String = "") -> CalendarExport.Source {
        CalendarExport.Source(taskID: id, title: title, description: notes, due: now.addingTimeInterval(hours * 3600),
                              dueHasTime: time, estimate: estimate, isDone: done, isDeleted: deleted)
    }

    private func found(_ entry: CalendarExport.Entry, eventID: String = "E1") -> CalendarExport.Found {
        CalendarExport.Found(eventID: eventID, taskID: entry.taskID, title: entry.title, start: entry.start, end: entry.end)
    }

    @Test func lengthFollowsThePowerHours() {
        #expect(CalendarExport.duration(estimate: 0) == 30 * 60)
        #expect(CalendarExport.duration(estimate: 1) == 60 * 60)
        #expect(CalendarExport.duration(estimate: 0.25) == 15 * 60)
        #expect(CalendarExport.duration(estimate: 0.1) == 15 * 60)
        #expect(CalendarExport.duration(estimate: 20) == 8 * 3600)
    }

    @Test func onlyTasksWithATimeGetOne() {
        #expect(CalendarExport.entry(for: task(time: false)) == nil)
        #expect(CalendarExport.entry(for: task(deleted: true)) == nil)
        let entry = CalendarExport.entry(for: task(estimate: 0.5, notes: "Prices from the sheet"))
        #expect(entry?.title == "Send the offer")
        let minutes = entry.map { $0.end.timeIntervalSince($0.start) / 60 } ?? 0
        #expect(minutes.rounded() == 30)
        #expect(entry?.notes == "Prices from the sheet\n\nTheo: theo://task/11111111-2222-3333-4444-555555555555")
        #expect(CalendarExport.entry(for: task(done: true))?.title == "✓ Send the offer")
    }

    @Test func theLinkInTheNotesNamesTheTask() {
        #expect(CalendarExport.taskID(in: "Agenda\n\nTheo: theo://task/11111111-2222-3333-4444-555555555555") == id)
        #expect(CalendarExport.taskID(in: "Lunch with the team") == nil)
        #expect(CalendarExport.taskID(in: nil) == nil)
    }

    @Test func aNewTaskIsAddedOnce() {
        let plan = CalendarExport.plan([task()], links: [:], found: [], now: now)
        #expect(plan.changes.count == 1)
        if case .add(let entry) = plan.changes.first {
            #expect(entry.taskID == id)
        } else {
            Issue.record("expected an add")
        }
        // Written and linked: nothing more to do.
        let entry = CalendarExport.entry(for: task())!
        let link = CalendarExport.Link(eventID: "E1", start: entry.start, written: entry.fingerprint)
        let again = CalendarExport.plan([task()], links: [id: link], found: [found(entry)], now: now)
        #expect(again.changes.isEmpty)
        #expect(again.links[id] == link)
    }

    @Test func aChangedTaskUpdatesItsAppointment() {
        let before = CalendarExport.entry(for: task())!
        let link = CalendarExport.Link(eventID: "E1", start: before.start, written: before.fingerprint)
        let moved = task(inHours: 5)
        let plan = CalendarExport.plan([moved], links: [id: link], found: [found(before)], now: now)
        #expect(plan.changes == [.update(eventID: "E1", CalendarExport.entry(for: moved)!)])
        #expect(plan.links[id]?.start == moved.due)
    }

    @Test func anEditInTheCalendarIsLeftAlone() {
        let entry = CalendarExport.entry(for: task())!
        let link = CalendarExport.Link(eventID: "E1", start: entry.start, written: entry.fingerprint)
        // Moved by an hour in the calendar; the task didn't change.
        let edited = CalendarExport.Found(eventID: "E1", taskID: id, title: entry.title,
                                          start: entry.start.addingTimeInterval(3600), end: entry.end.addingTimeInterval(3600))
        #expect(CalendarExport.plan([task()], links: [id: link], found: [edited], now: now).changes.isEmpty)
    }

    @Test func deletedInTheCalendarStaysAwayUntilTheTimeChanges() {
        let entry = CalendarExport.entry(for: task())!
        let link = CalendarExport.Link(eventID: "E1", start: entry.start, written: entry.fingerprint)
        let plan = CalendarExport.plan([task()], links: [id: link], found: [], now: now)
        #expect(plan.changes.isEmpty)
        #expect(plan.links[id] == link)
        let later = CalendarExport.plan([task(inHours: 26)], links: [id: link], found: [], now: now)
        #expect(later.changes.count == 1)
    }

    @Test func noTimeOrDeletedRemovesIt() {
        let entry = CalendarExport.entry(for: task())!
        let link = CalendarExport.Link(eventID: "E1", start: entry.start, written: entry.fingerprint)
        for gone in [task(time: false), task(deleted: true)] {
            let plan = CalendarExport.plan([gone], links: [id: link], found: [found(entry)], now: now)
            #expect(plan.changes == [.remove(eventID: "E1")])
            #expect(plan.links.isEmpty)
        }
    }

    @Test func finishingAddsATickAndNothingNew() {
        let entry = CalendarExport.entry(for: task())!
        let link = CalendarExport.Link(eventID: "E1", start: entry.start, written: entry.fingerprint)
        let plan = CalendarExport.plan([task(done: true)], links: [id: link], found: [found(entry)], now: now)
        #expect(plan.changes == [.update(eventID: "E1", CalendarExport.entry(for: task(done: true))!)])
        // A task finished before it ever had an appointment doesn't get one.
        #expect(CalendarExport.plan([task(done: true)], links: [:], found: [], now: now).changes.isEmpty)
    }

    @Test func thePastIsNotFilledIn() {
        #expect(CalendarExport.plan([task(inHours: -30)], links: [:], found: [], now: now).changes.isEmpty)
        #expect(CalendarExport.plan([task(inHours: -2)], links: [:], found: [], now: now).changes.count == 1)
    }

    @Test func anotherDevicesAppointmentIsTakenOverNotCopied() {
        // Written by the device that added before: found by its link, read the same.
        let entry = CalendarExport.entry(for: task())!
        let plan = CalendarExport.plan([task()], links: [:], found: [found(entry, eventID: "OTHER")], now: now)
        #expect(plan.changes.isEmpty)
        #expect(plan.links[id]?.eventID == "OTHER")
        // A second copy of the same task's appointment goes.
        let twice = CalendarExport.plan([task()], links: [:], found: [found(entry, eventID: "A"), found(entry, eventID: "B")], now: now)
        #expect(twice.changes == [.remove(eventID: "B")])
        #expect(twice.links[id]?.eventID == "A")
    }

    @Test func aPickedCalendarThatsGoneIsNeverSwappedSilently() {
        #expect(CalendarExport.choice(picked: "gone", usable: ["work"]) == .missing)
        #expect(CalendarExport.choice(picked: nil, usable: ["work"]) == .pickDefault)
        #expect(CalendarExport.choice(picked: "", usable: ["work"]) == .pickDefault)
        #expect(CalendarExport.choice(picked: "work", usable: ["work"]) == .use("work"))
        #expect(CalendarExport.choice(picked: "work", usable: []) == .missing)
    }

    @Test func aWriterThatWentQuietIsCalledOut() {
        let day: TimeInterval = 24 * 3600
        let recent = CalendarExport.otherWriterNote(name: "iPhone", lastSeen: now.addingTimeInterval(-day), now: now)
        #expect(recent.contains("adds them now"))
        let quiet = CalendarExport.otherWriterNote(name: "iPhone", lastSeen: now.addingTimeInterval(-5 * day), now: now)
        #expect(quiet.contains("hasn't for a while"))
        let unknown = CalendarExport.otherWriterNote(name: "iPhone", lastSeen: nil, now: now)
        #expect(unknown.contains("reinstalled"))
        // The writer is named like this device: it may be this one, before Theo was reinstalled.
        let sameKind = CalendarExport.otherWriterNote(name: "iPhone", lastSeen: now.addingTimeInterval(-day), now: now, sameKind: true)
        #expect(sameKind.contains("another iPhone"))
        #expect(sameKind.contains("reinstalled"))
    }

    @Test func anUnknownTasksAppointmentStays() {
        // Its task may still be on its way from iCloud.
        let stranger = CalendarExport.Found(eventID: "E9", taskID: UUID(), title: "Plan the trip", start: now, end: now)
        #expect(CalendarExport.plan([task()], links: [:], found: [stranger], now: now).changes.filter {
            if case .remove = $0 { return true } else { return false }
        }.isEmpty)
    }
}
