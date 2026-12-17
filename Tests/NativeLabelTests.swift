import AppKit
import SwiftUI
import Testing

@MainActor
@Suite("NativeLabel")
struct NativeLabelTests {
    /// Lays the view out at a fixed width and returns the hosting view.
    private func host(_ view: some View, width: CGFloat) -> NSHostingView<some View> {
        let hosting = NSHostingView(rootView: view.frame(width: width, height: 30))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 30)
        hosting.layoutSubtreeIfNeeded()
        return hosting
    }

    private func fields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields(in: $0) }
    }

    @Test("hugs its text instead of filling the row")
    func hugsText() throws {
        let hosting = host(HStack { Text("Input"); Spacer(); NativeLabel(text: "Shure MV7") }, width: 300)
        let field = try #require(fields(in: hosting).first)
        #expect(field.frame.width < 100)
        #expect(field.convert(field.bounds, to: hosting).maxX > 290)
    }

    @Test("two labels in a row keep their own widths")
    func twoLabels() {
        let hosting = host(HStack { NativeLabel(text: "Input"); Spacer(); NativeLabel(text: "Shure MV7") }, width: 300)
        let widths = fields(in: hosting).map(\.frame.width)
        #expect(widths.count == 2)
        #expect(widths.allSatisfy { $0 < 100 })
    }

    @Test("a long name truncates within the row")
    func truncates() throws {
        let name = String(repeating: "Very Long Device Name ", count: 6)
        let hosting = host(HStack { NativeLabel(text: name); Spacer() }, width: 120)
        let field = try #require(fields(in: hosting).first)
        #expect(field.frame.width <= 120)
    }

    @Test("clicks fall through to the SwiftUI row")
    func passesHits() throws {
        let hosting = host(HStack { NativeLabel(text: "AirPods Pro"); Spacer() }, width: 300)
        let field = try #require(fields(in: hosting).first)
        let center = NSPoint(x: field.bounds.midX, y: field.bounds.midY)
        #expect(field.hitTest(field.convert(center, to: field.superview)) == nil)
        #expect(PassthroughImageView().hitTest(.zero) == nil)
    }
}
