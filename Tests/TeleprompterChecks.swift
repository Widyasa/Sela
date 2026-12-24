// xcrun swiftc -swift-version 6 $(find Sources -name '*.swift' ! -name App.swift) Tests/TeleprompterChecks.swift -o build/TeleprompterChecks
import Foundation

@main
enum TeleprompterChecks {
    @MainActor
    static func main() {
        let suite = "Sela.TeleprompterChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Teleprompter(defaults: defaults)
        checkResize(model, extra: 85)
        model.draft = "Sample script"
        model.startReading()
        checkResize(model, extra: 0)

        model.adjustSpeed(by: 5)
        precondition(model.speed == 45 && Teleprompter(defaults: defaults).speed == 45)
        model.adjustSpeed(by: 100)
        precondition(model.speed == 120)
        model.adjustSpeed(by: -200)
        precondition(model.speed == 10)

        model.updateReadingArea(.init(textHeight: 1_000, viewportHeight: 218))
        model.scroll(by: 100, at: 1)
        model.scroll(by: -30, at: 1.1)
        model.tick(at: 1.8)
        precondition(model.offset == 70)
        model.tick(at: 2)
        precondition(model.offset > 70 && model.isPlaying)
        model.togglePlayback()
        model.scroll(by: -500, at: 3)
        precondition(model.offset == 0)
        model.scroll(by: 500, at: 4)
        model.tick(at: 6)
        precondition(model.offset == 500 && !model.isPlaying)
        model.updateReadingArea(.init(textHeight: 2_000, viewportHeight: 218))
        precondition(model.offset == 1_000)
        model.scroll(by: 5_000, at: 7)
        precondition(model.offset == 1_800)
        model.togglePlayback()
        precondition(model.isPlaying && model.offset == 0)
        model.updateReadingArea(.init(textHeight: 100, viewportHeight: 218))
        precondition(!model.isPlaying && model.offset == 0)
        print("Teleprompter checks passed.")
    }

    @MainActor
    private static func checkResize(_ model: Teleprompter, extra: CGFloat) {
        let bounds = CGRect(x: -1440, y: 30, width: 1440, height: 900)
        let frame = CGRect(x: -1050, y: 280, width: 600, height: 250 + extra)
        for x in [-1.0, 1.0] {
            for y in [-1.0, 1.0] {
                let start = CGPoint(x: x < 0 ? frame.minX : frame.maxX, y: y < 0 ? frame.minY : frame.maxY)
                func drag(_ distance: CGFloat) -> CGRect {
                    let point = CGPoint(x: start.x + x * distance, y: start.y + y * distance)
                    return model.resizedFrame(frame, from: start, to: point, in: bounds)
                }
                let resized = drag(80)
                precondition(resized.size == CGSize(width: 680, height: 330 + extra))
                precondition(x < 0 ? resized.maxX == frame.maxX : resized.minX == frame.minX)
                precondition(y < 0 ? resized.maxY == frame.maxY : resized.minY == frame.minY)
                precondition(drag(-1_000).size == CGSize(width: 400, height: 220 + extra))
                precondition(bounds.contains(drag(1_000)))
            }
        }
    }
}
