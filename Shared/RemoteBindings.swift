import Foundation
import UIKit

enum RemoteAction: String, Codable, CaseIterable {
    case play, previous, next, faster, slower, record
    var title: String {
        switch self {
        case .play: return L("开始或暂停提词")
        case .previous: return L("上一段")
        case .next: return L("下一段")
        case .faster: return L("加快滚动")
        case .slower: return L("减慢滚动")
        case .record: return L("开始或停止录制")
        }
    }
}

struct RemoteBindings: Codable, Equatable {
    private(set) var keys: [String: RemoteAction] = [
        UIKeyCommand.inputUpArrow: .previous, UIKeyCommand.inputDownArrow: .next,
        UIKeyCommand.inputPageUp: .previous, UIKeyCommand.inputPageDown: .next,
        " ": .next, "\r": .play
    ]

    func action(for key: String) -> RemoteAction? { keys[key] }

    @discardableResult mutating func assign(_ key: String, to action: RemoteAction, replace: Bool = false) -> Bool {
        guard !key.isEmpty, key.count <= 64, replace || keys[key] == nil || keys[key] == action else { return false }
        keys[key] = action
        return true
    }

    mutating func remove(_ key: String) { keys.removeValue(forKey: key) }
}

struct MIDIButtonEvent: Equatable {
    let key: String
    let isControl: Bool
    let pressed: Bool

    init?(word: UInt32) {
        guard word >> 28 == 2 else { return nil }
        let status = (word >> 20) & 0xF
        guard status == 9 || status == 11 else { return nil }
        let channel = ((word >> 16) & 0xF) + 1
        let number = (word >> 8) & 0x7F
        let value = word & 0x7F
        isControl = status == 11
        pressed = isControl ? value >= 64 : value > 0
        key = "midi:\(channel):\(isControl ? "CC" : "Note") \(number)"
    }
}
