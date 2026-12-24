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
        checkLayouts()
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
        let compact = CGSize(width: 197, height: 32)
        let expanded = CGSize(width: 764, height: 486)
        var outline = NotchOutline(size: compact)
        let start = outline.animatableData
        let delta = NotchOutline(size: expanded).animatableData - start
        for step in 0...20 {
            var progress = delta
            progress.scale(by: Double(step) / 20)
            outline.animatableData = start + progress
            let height = outline.size.height
            let shoulder = NotchOutline.shoulderWidth(for: height)
            let rect = CGRect(x: 0, y: 0, width: outline.size.width + 2 * shoulder, height: height)
            let path = outline.path(in: rect)
            let bounds = path.boundingRect
            precondition(abs(bounds.minX - rect.minX) < 0.001 && abs(bounds.maxX - rect.maxX) < 0.001)
            precondition(abs(bounds.minY - rect.minY) < 0.001 && abs(bounds.maxY - rect.maxY) < 0.001)
            precondition(path.contains(CGPoint(x: rect.midX, y: rect.maxY - 1)))
            for x in [shoulder * 0.8, rect.width - shoulder * 0.8] {
                precondition(path.contains(CGPoint(x: x, y: 1)))
                precondition(!path.contains(CGPoint(x: x, y: height / 2)))
            }
        }
        let shifted = NotchOutline(size: compact, shift: 14)
        let canvas = CGRect(origin: .zero, size: expanded)
        precondition(shifted.path(in: canvas).boundingRect.midX == canvas.midX - 14)
    }

    private static func checkLayouts() {
        for screen in [CGSize(width: 1280, height: 670), CGSize(width: 1512, height: 950)] {
            let dashboard = SelaLayout.floating.expandedSize(for: .dashboard, topInset: 32, available: screen)
            for feature in [NotchFeature.clipboard, .files, .notes, .todo] {
                let panel = SelaLayout.floating.expandedSize(for: feature, topInset: 32, available: screen)
                precondition(panel.width > dashboard.width && panel.height > dashboard.height)
                precondition(panel.width + 2 * NotchOutline.shoulderWidth(for: panel.height) <= screen.width)
                precondition(panel.height <= screen.height)
            }
        }
    }
}
