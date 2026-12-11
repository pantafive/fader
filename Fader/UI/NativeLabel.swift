import AppKit
import SwiftUI

/// AppKit-backed single-line label so text uses macOS's native Cocoa text
/// stack (crisp font smoothing and vibrancy on 1x non-Retina external displays,
/// matching Apple's Control Center Sound/Bluetooth menus).
struct NativeLabel: NSViewRepresentable {
    let text: String
    var font: NSFont = .systemFont(ofSize: 13, weight: .regular)
    var color: NSColor = .labelColor

    func makeNSView(context _: Context) -> NSTextField {
        let field = PassthroughTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.allowsDefaultTighteningForTruncation = true
        // Hugs its text like a SwiftUI Text, so a trailing label stays at the
        // trailing edge and a badge right after a name sits next to it; low
        // compression resistance still lets a long name truncate.
        field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        return field
    }

    func updateNSView(_ field: NSTextField, context _: Context) {
        if field.stringValue != text { field.stringValue = text }
        if field.font != font { field.font = font }
        if field.textColor != color { field.textColor = color }
    }
}

/// AppKit-backed app icon view so macOS selects the best `.icns` mipmap and
/// applies high-quality downsampling on 1x displays instead of SwiftUI
/// linearly downscaling the 512pt bitmap.
struct NativeAppIcon: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context _: Context) -> NSImageView {
        let view = PassthroughImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.imageAlignment = .alignCenter
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: NSImageView, context _: Context) {
        if view.image !== image {
            view.image = image
        }
    }
}

/// Display-only AppKit views: a click or drag on them belongs to the SwiftUI
/// row around them (switch device, reorder, context menu), so they never
/// claim a hit.
final class PassthroughTextField: NSTextField {
    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}

final class PassthroughImageView: NSImageView {
    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}
