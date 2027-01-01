import AppKit
import SwiftUI

// Only the URL field intercepts paste. Typing, undo and filename edits never start a lookup.
private final class LinkEditor: NSTextView {
    var onPaste: (() -> Void)?
    override func paste(_ sender: Any?) { onPaste?() }
    override func pasteAsPlainText(_ sender: Any?) { onPaste?() }
}

private final class LinkCell: NSTextFieldCell {
    let editor = LinkEditor()
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor.isFieldEditor = true
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        return editor
    }
}

struct LinkField: NSViewRepresentable {
    @ObservedObject var model: Dashboard
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: Dashboard
        init(_ model: Dashboard) { self.model = model }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            model.link = field.stringValue
            model.error = ""
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
            model.enqueue(preview: true)
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        let cell = LinkCell(textCell: "")
        field.cell = cell
        cell.editor.onPaste = { [weak model] in model?.paste() }
        field.placeholderString = "Paste an X post or direct file link"
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        DispatchQueue.main.async {
            if let window = field.window, !(window.firstResponder is NSTextView) {
                window.makeFirstResponder(field)
            }
        }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != model.link {
            field.stringValue = model.link
            if let editor = field.currentEditor(), editor.string != model.link {
                editor.string = model.link
            }
        }
    }
}
