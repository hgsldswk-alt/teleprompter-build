import UIKit

enum RichScriptText {
    static func attributed(_ script: Script) -> NSAttributedString {
        if let data = script.richText, let rich = try? read(data), rich.string == script.body { return rich }
        return NSAttributedString(string: script.body, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
    }

    static func read(_ data: Data) throws -> NSAttributedString {
        try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
    }

    static func rtf(_ text: NSAttributedString) throws -> Data {
        try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }
}
