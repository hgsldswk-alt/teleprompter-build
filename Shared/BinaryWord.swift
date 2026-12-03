import Foundation

enum BinaryWord {
    static func text(_ data: Data) throws -> String {
        let compound = try Compound(data)
        let word = try compound.stream("WordDocument")
        guard try word.number(0, 2) == 0xA5EC, try word.number(2, 2) >= 0x00C1 else { throw ImportError.unreadable }
        let flags = try word.number(10, 2)
        guard flags & 0x8100 == 0 else { throw ImportError.unreadable }
        let table = try compound.stream(flags & 0x0200 != 0 ? "1Table" : "0Table")
        let lw = 34 + (try word.number(32, 2)) * 2
        guard try word.number(lw, 2) >= 4 else { throw ImportError.unreadable }
        let length = try word.number(lw + 14, 4)
        guard length <= TextImporter.maxXMLSize else { throw ImportError.textTooLarge }
        if length == 0 { return "" }
        let fc = lw + 2 + (try word.number(lw, 2)) * 4
        guard try word.number(fc, 2) > 33 else { throw ImportError.unreadable }
        let slot = fc + 2 + 33 * 8
        let clx = try table.section(word.number(slot, 4), word.number(slot + 4, 4))
        var cursor = 0
        while try clx.number(cursor, 1) == 1 { cursor += 3 + (try clx.number(cursor + 1, 2)) }
        guard try clx.number(cursor, 1) == 2 else { throw ImportError.unreadable }
        let size = try clx.number(cursor + 1, 4)
        guard size >= 16, (size - 4) % 12 == 0 else { throw ImportError.unreadable }
        let pieces = try clx.section(cursor + 5, size)
        let count = (size - 4) / 12
        var previous = 0
        var result: [UInt16] = []
        for index in 0..<count {
            let start = try pieces.number(index * 4, 4)
            let end = try pieces.number((index + 1) * 4, 4)
            guard start == previous, end >= start else { throw ImportError.unreadable }
            let characters = min(end, length) - start
            let position = try pieces.number((count + 1) * 4 + index * 8 + 2, 4)
            let compressed = position & 0x4000_0000 != 0
            let offset = position & 0x3FFF_FFFF
            let bytes = try word.section(compressed ? offset / 2 : offset, characters * (compressed ? 1 : 2))
            if compressed {
                if let string = String(data: bytes.data, encoding: .windowsCP1252) { result.append(contentsOf: string.utf16) }
                else { result.append(contentsOf: bytes.data.map { UInt16($0) }) }
            } else {
                for index in 0..<characters { result.append(UInt16(try bytes.number(index * 2, 2))) }
            }
            if end >= length { break }
            previous = end
        }
        guard result.count == length else { throw ImportError.unreadable }
        var fieldCodes: [Bool] = []
        var hiddenDepth = 0
        return String(decoding: result.filter { unit in
            switch unit {
            case 0x13: fieldCodes.append(true); hiddenDepth += 1; return false
            case 0x14:
                if fieldCodes.last == true { fieldCodes[fieldCodes.count - 1] = false; hiddenDepth -= 1 }
                return false
            case 0x15:
                if fieldCodes.popLast() == true { hiddenDepth -= 1 }
                return false
            default: return hiddenDepth == 0 && (unit >= 32 || [7, 9, 10, 11, 12, 13].contains(unit))
            }
        }.map { [7, 11, 13].contains($0) ? 10 : $0 }, as: UTF16.self)
    }

    private struct Bytes {
        let data: Data
        func number(_ offset: Int, _ length: Int) throws -> Int {
            guard offset >= 0, offset <= data.count - length else { throw ImportError.unreadable }
            return (0..<length).reduce(0) { value, index in
                value | (Int(data[data.startIndex + offset + index]) << (8 * index))
            }
        }
        func section(_ offset: Int, _ length: Int) throws -> Bytes {
            guard offset >= 0, length >= 0, offset <= data.count - length else { throw ImportError.unreadable }
            return Bytes(data: data[(data.startIndex + offset)..<(data.startIndex + offset + length)])
        }
    }

    private struct Compound {
        let source: Bytes
        let sectorSize: Int
        let entries: [Int]
        let directory: Bytes
        let miniEntries: [Int]
        let miniData: Bytes
        private static let end = 0xFFFF_FFFE

        init(_ data: Data) throws {
            let file = Bytes(data: data)
            let signature = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
            guard data.starts(with: signature), try file.number(28, 2) == 0xFFFE,
                  try file.number(32, 2) == 6, try file.number(56, 4) == 4096 else { throw ImportError.unreadable }
            let shift = try file.number(30, 2)
            guard shift == 9 || shift == 12 else { throw ImportError.unreadable }
            let size = 1 << shift
            func sector(_ id: Int) throws -> Bytes { try file.section((id + 1) * size, size) }
            let count = try file.number(44, 4)
            let difCount = try file.number(72, 4)
            guard count > 0, count <= data.count / size, difCount <= data.count / size else { throw ImportError.unreadable }
            var fatSectors = try (0..<109).map { try file.number(76 + $0 * 4, 4) }.filter { $0 < Self.end }
            var difID = try file.number(68, 4)
            var visited: Set<Int> = []
            for _ in 0..<difCount {
                guard visited.insert(difID).inserted else { throw ImportError.unreadable }
                let block = try sector(difID)
                for index in 0..<(size / 4 - 1) {
                    let id = try block.number(index * 4, 4)
                    if id < Self.end { fatSectors.append(id) }
                }
                difID = try block.number(size - 4, 4)
            }
            guard fatSectors.count == count, Set(fatSectors).count == count else { throw ImportError.unreadable }
            var fat: [Int] = []
            for id in fatSectors {
                let block = try sector(id)
                for index in 0..<(size / 4) { fat.append(try block.number(index * 4, 4)) }
            }
            let directory = try Self.chain(start: file.number(48, 4), table: fat, limit: data.count, unit: size, block: sector)
            guard try directory.number(66, 1) == 5 else { throw ImportError.unreadable }
            let miniFATSize = try file.number(64, 4)
            guard miniFATSize <= data.count / size else { throw ImportError.unreadable }
            let minifat = try Self.chain(start: file.number(60, 4), table: fat, limit: miniFATSize * size, unit: size, block: sector)
            let rootSize = try directory.number(120, 4)
            guard rootSize <= data.count else { throw ImportError.unreadable }
            miniData = try Self.chain(start: directory.number(116, 4), table: fat, limit: rootSize, unit: size, block: sector)
            miniEntries = try (0..<(minifat.data.count / 4)).map { try minifat.number($0 * 4, 4) }
            entries = fat
            sectorSize = size
            source = file
            self.directory = directory
        }

        func stream(_ name: String) throws -> Bytes {
            for offset in stride(from: 0, to: directory.data.count, by: 128) {
                guard try directory.number(offset + 66, 1) == 2 else { continue }
                let bytes = try directory.number(offset + 64, 2)
                guard bytes >= 2, bytes <= 64, bytes % 2 == 0,
                      String(data: try directory.section(offset, bytes - 2).data, encoding: .utf16LittleEndian) == name else { continue }
                let size = try directory.number(offset + 120, 4)
                let start = try directory.number(offset + 116, 4)
                guard size <= source.data.count else { throw ImportError.unreadable }
                let data: Bytes
                if size < 4096 {
                    data = try Self.chain(start: start, table: miniEntries, limit: size, unit: 64) {
                        try miniData.section($0 * 64, 64)
                    }
                } else {
                    data = try Self.chain(start: start, table: entries, limit: size, unit: sectorSize) {
                        try source.section(($0 + 1) * sectorSize, sectorSize)
                    }
                }
                guard data.data.count == size else { throw ImportError.unreadable }
                return data
            }
            throw ImportError.unreadable
        }

        private static func chain(start: Int, table: [Int], limit: Int, unit: Int, block: (Int) throws -> Bytes) throws -> Bytes {
            var id = start
            var data = Data()
            var visited: Set<Int> = []
            while id != end, data.count < limit {
                guard table.indices.contains(id), visited.insert(id).inserted else { throw ImportError.unreadable }
                let next = try block(id)
                data.append(contentsOf: next.data.prefix(min(unit, limit - data.count)))
                id = table[id]
            }
            return Bytes(data: data)
        }
    }
}
