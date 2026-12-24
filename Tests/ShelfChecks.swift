// xcrun swiftc -swift-version 6 $(find Sources -name '*.swift' ! -name App.swift) Tests/ShelfChecks.swift -o build/ShelfChecks && build/ShelfChecks
import Foundation

@main
enum ShelfChecks {
    static func main() {
        let text = ClipboardHistory.Item(id: UUID(), created: .now, kind: .text, text: "Café notes")
        let image = ClipboardHistory.Item(id: UUID(), created: .now, kind: .image, text: nil)
        let file = FileShelf.Item(id: UUID(), url: URL(filePath: "/Example/Café notes.pdf"), staged: false, bookmark: nil)
        precondition(text.matches("") && text.matches("CAFE") && !text.matches("pdf"))
        precondition(image.matches("screen") && !image.matches("notes"))
        precondition(file.matches("") && file.matches("CAFE") && file.matches(".PDF") && !file.matches("Example"))

        let floating = ShelfPages(size: CGSize(width: 600, height: 182), items: 13, compact: false, feature: .clipboard)
        precondition(floating.rows == 1 && floating.capacity == 4 && floating.count == 4)
        precondition(floating.width * 4 + 3 * 8 == 600)
        let integrated = ShelfPages(size: CGSize(width: 220, height: 126), items: 17, compact: true, feature: .clipboard)
        precondition(integrated.rows == 4 && integrated.capacity == 4 && integrated.count == 5)
        let narrow = ShelfPages(size: .zero, items: 0, compact: false, feature: .files)
        precondition(narrow.count == 0 && narrow.capacity == 1 && narrow.width == 0)
        print("Shelf checks passed.")
    }
}
