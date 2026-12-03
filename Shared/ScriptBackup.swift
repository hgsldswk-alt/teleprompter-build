import Foundation

struct ScriptBackup: Codable {
    static let fileExtension = "ticibackup"
    static let type = "com.hgsldswk.teleprompter.backup"
    static let limit = 80 * 1024 * 1024
    let version: Int
    let scripts: [Script]

    static func encode(_ scripts: [Script]) throws -> Data {
        let data = try JSONEncoder().encode(Self(version: 1, scripts: scripts))
        guard data.count <= limit else { throw ImportError.tooLarge }
        return data
    }

    static func read(_ url: URL) throws -> [Script] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else { throw ImportError.tooLarge }
        return try decode(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func decode(_ data: Data) throws -> [Script] {
        guard data.count <= limit else { throw ImportError.tooLarge }
        let archive = try JSONDecoder().decode(Self.self, from: data)
        guard archive.version == 1 else { throw DIYTransferError.newer }
        return archive.scripts.map {
            var added = $0
            added.id = UUID()
            return added
        }
    }
}
