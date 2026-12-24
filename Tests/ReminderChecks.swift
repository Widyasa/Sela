// Runs without opening Reminders, requesting permission or reading the user's tasks.
// xcrun swiftc -swift-version 6 $(find Sources -name '*.swift' ! -name App.swift) Tests/ReminderChecks.swift -o build/ReminderChecks
// build/ReminderChecks
import Foundation

@main
enum ReminderChecks {
    typealias Item = LocalTodos.Item

    static func main() throws {
        let legacy = #"[{"id":"0931654E-32A1-457A-8FB3-896ACC2FF626","title":"Draft","done":false}]"#
        var local = try JSONDecoder().decode([Item].self, from: Data(legacy.utf8))[0]
        precondition(local.reminderID == nil && local.merged(with: nil) == local)

        let day = Calendar.current.startOfDay(for: Date.now)
        var reminder = Item(id: local.id, title: local.title, due: day, reminderID: "one")
        local.reminderID = reminder.reminderID
        local.changes = [.new]
        precondition(local.merged(with: nil) == local)
        precondition(local.merged(with: reminder) == reminder)
        local = reminder
        precondition(local.merged(with: nil) == nil)

        // A local completion must not undo a title or date edited in Reminders.
        local.done = true
        local.mark(.done)
        reminder.title = "Revised"
        reminder.due = nil
        let pending = try JSONDecoder().decode(Item.self, from: JSONEncoder().encode(local))
        let merged = pending.merged(with: reminder)!
        precondition(merged.title == reminder.title && merged.due == nil && merged.done)
        precondition(merged.changes == nil && merged.reminderID == reminder.reminderID)
        precondition(merged.merged(with: merged) == merged)

        var edited = reminder
        edited.title = "Final"
        edited.mark(.title)
        edited.due = day
        edited.mark(.due)
        let withCompletion = edited.merged(with: merged)!
        precondition(withCompletion.title == edited.title && withCompletion.due == day && withCompletion.done)
        precondition(edited.merged(with: nil) == edited)

        // Keep all-day tasks untimed and preserve the time on existing timed reminders.
        let components = local.dueComponents(preserving: nil)!
        precondition(components.calendar?.identifier == .gregorian && components.hour == nil)
        precondition(Calendar.current.isDate(components.date!, inSameDayAs: day))
        let timed = DateComponents(timeZone: .current, hour: 14, minute: 45)
        let rescheduled = local.dueComponents(preserving: timed)!
        precondition(rescheduled.hour == 14 && rescheduled.minute == 45 && rescheduled.timeZone == timed.timeZone)
        precondition(reminder.dueComponents(preserving: timed) == nil)

        local.mark(.deleted)
        precondition(local.deleted && local.merged(with: reminder) == nil && local.merged(with: nil) == nil)
        print("Reminder checks passed.")
    }
}
