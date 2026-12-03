import Foundation
import CoreMIDI

final class MIDIRemoteInput {
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var connected: Set<MIDIEndpointRef> = []
    private var pressedControls: Set<String> = []
    private let receive: (String) -> Void

    init(receive: @escaping (String) -> Void) {
        self.receive = receive
        let status = MIDIClientCreateWithBlock("TiCi Remote" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        guard status == noErr else { return }
        let opened = MIDIInputPortCreateWithProtocol(client, "TiCi Keys" as CFString, ._1_0, &port) { [weak self] list, _ in
            Self.read(list) { event in
                DispatchQueue.main.async { self?.deliver(event) }
            }
        }
        if opened == noErr { refresh() }
    }

    private func refresh() {
        guard port != 0 else { return }
        let available = Set((0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { $0 != 0 })
        for removed in connected.subtracting(available) { MIDIPortDisconnectSource(port, removed); connected.remove(removed) }
        for added in available.subtracting(connected) where MIDIPortConnectSource(port, added, nil) == noErr {
            connected.insert(added)
        }
    }

    private func deliver(_ event: MIDIButtonEvent) {
        let key = event.key
        if event.isControl {
            if event.pressed {
                guard pressedControls.insert(key).inserted else { return }
            } else { pressedControls.remove(key) }
        }
        if event.pressed { receive(key) }
    }

    private static func read(_ list: UnsafePointer<MIDIEventList>, emit: (MIDIButtonEvent) -> Void) {
        let firstOffset = MemoryLayout<MIDIEventList>.offset(of: \.packet) ?? 8
        let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words) ?? 12
        var packet = UnsafeRawPointer(list).advanced(by: firstOffset).assumingMemoryBound(to: MIDIEventPacket.self)
        for _ in 0..<list.pointee.numPackets {
            let count = Int(packet.pointee.wordCount)
            guard count <= 64 else { return }
            let words = UnsafeRawPointer(packet).advanced(by: wordsOffset).assumingMemoryBound(to: UInt32.self)
            var index = 0
            while index < count {
                let word = words[index]
                if let event = MIDIButtonEvent(word: word) { emit(event) }
                switch word >> 28 {
                case 0...2, 6, 7: index += 1
                case 3, 4, 8, 9, 10: index += 2
                case 11, 12: index += 3
                default: index += 4
                }
            }
            packet = UnsafeRawPointer(packet).advanced(by: wordsOffset + count * MemoryLayout<UInt32>.stride)
                .assumingMemoryBound(to: MIDIEventPacket.self)
        }
    }

    deinit {
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
    }
}
