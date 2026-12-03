import SwiftUI
import UIKit

enum ScriptFormatting: Equatable { case bold, italic, underline, color(PromptColor) }

struct RichScriptEditor: UIViewRepresentable {
    let initial: Script
    let command: ScriptFormatting?
    let revision: Int
    var focusRevision: Int
    var onEdit: (NSAttributedString) -> Void
    var onSelection: (Int) -> Void
    var onReplace: (NSRange, String, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.attributedText = RichScriptText.attributed(initial)
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "scriptBody"
        view.accessibilityLabel = L("提词正文")
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.focusRevision != focusRevision {
            coordinator.focusRevision = focusRevision
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
        guard coordinator.revision != revision, let command else { return }
        coordinator.revision = revision
        coordinator.apply(command, to: view)
        let snapshot = NSAttributedString(attributedString: view.attributedText)
        DispatchQueue.main.async { coordinator.parent.onEdit(snapshot) }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichScriptEditor
        var revision = 0
        var focusRevision = 0
        init(_ parent: RichScriptEditor) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) { parent.onEdit(NSAttributedString(attributedString: textView.attributedText)) }
        func textViewDidChangeSelection(_ textView: UITextView) { parent.onSelection(textView.selectedRange.location) }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            parent.onReplace(range, text, textView.text)
            return true
        }

        func apply(_ command: ScriptFormatting, to view: UITextView) {
            let range = view.selectedRange
            guard range.location != NSNotFound else { return }
            let storage = view.textStorage
            let first = range.length > 0 ? storage.attributes(at: range.location, effectiveRange: nil) : view.typingAttributes
            let trait: UIFontDescriptor.SymbolicTraits = command == .bold ? .traitBold : .traitItalic
            let insertTrait = !(first[.font] as? UIFont ?? .preferredFont(forTextStyle: .body)).fontDescriptor.symbolicTraits.contains(trait)
            let underline = (first[.underlineStyle] as? Int ?? 0) == 0
            func changed(_ input: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
                var attrs = input
                switch command {
                case .bold, .italic:
                    let font = attrs[.font] as? UIFont ?? .preferredFont(forTextStyle: .body)
                    var traits = font.fontDescriptor.symbolicTraits
                    if insertTrait { traits.insert(trait) } else { traits.remove(trait) }
                    if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) { attrs[.font] = UIFont(descriptor: descriptor, size: font.pointSize) }
                case .underline: attrs[.underlineStyle] = underline ? NSUnderlineStyle.single.rawValue : 0
                case .color(let color): attrs[.foregroundColor] = color == .warmWhite ? UIColor.label : Design.promptColor(color)
                }
                return attrs
            }
            if range.length == 0 { view.typingAttributes = changed(first); return }
            var edits: [([NSAttributedString.Key: Any], NSRange)] = []
            storage.enumerateAttributes(in: range) { attrs, part, _ in edits.append((changed(attrs), part)) }
            storage.beginEditing()
            for (attrs, part) in edits { storage.setAttributes(attrs, range: part) }
            storage.endEditing()
            view.selectedRange = range
        }
    }
}
