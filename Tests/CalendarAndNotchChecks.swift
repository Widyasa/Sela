// Run from the project root without launching Sela.
// mkdir -p build
// xcrun swiftc -swift-version 6 $(find Sources -name '*.swift' ! -name App.swift) Tests/CalendarAndNotchChecks.swift -o build/CalendarAndNotchChecks
// build/CalendarAndNotchChecks
import SwiftUI

@main
enum CalendarAndNotchChecks {
    @MainActor
    static func main() {
        checkSelection()
        checkOutline()
        print("Calendar and notch checks passed.")
    }

    @MainActor
    private static func checkSelection() {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: .now)!
        let day23 = calendar.date(byAdding: .day, value: 22, to: month.start)!
        let day22 = calendar.date(byAdding: .day, value: -1, to: day23)!
        let model = NotchCalendar(now: day23.addingTimeInterval(-1))
        precondition(model.selected == day22)

        model.syncDay(at: day23)
        precondition(model.today == day23 && model.selected == day23)
        model.select(day22)
        model.syncDay(at: day23.addingTimeInterval(60))
        precondition(model.today == day23 && model.selected == day22)
        model.syncDay(at: day23, resetSelection: true)
        precondition(model.selected == day23)

        model.syncDay(at: month.end)
        precondition(model.month == month.end && model.selected == month.end)
        precondition(model.days.compactMap { $0 }.first == month.end)
    }

    private static func checkOutline() {
        for (width, height, radius) in [(197.0, 32.0, 8.0), (560, 267, 38), (764, 474, 38)] {
            let shoulder = NotchOutline.shoulderWidth(for: height)
            let rect = CGRect(x: 0, y: 0, width: width + 2 * shoulder, height: height)
            let outline = NotchOutline(bottomRadius: radius)
            for inset in [0.0, 0.4] {
                let path = outline.inset(by: inset).path(in: rect)
                path.forEach { element in
                    if case .closeSubpath = element { preconditionFailure("Rim must stay open at the screen edge") }
                }
                for x in [shoulder * 0.8, rect.width - shoulder * 0.8] {
                    precondition(path.contains(CGPoint(x: x, y: 1)))
                    precondition(!path.contains(CGPoint(x: x, y: height / 2)))
                }
            }
        }
    }
}
