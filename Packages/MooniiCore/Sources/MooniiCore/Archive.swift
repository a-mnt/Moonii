import CZlib
import Foundation

/// Contenu d'un pack, quel que soit son conteneur.
public protocol StoryArchive {
    /// Fichiers du pack (sans les dossiers), chemins relatifs avec « / ».
    var names: [String] { get }
    func size(_ name: String) -> Int
    func read(_ name: String) throws -> Data
}

func isSafePath(_ path: String) -> Bool {
    !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0")
        && !path.split(separator: "/", omittingEmptySubsequences: false).contains { $0 == ".." || $0.isEmpty }
}

public final class ZipReader: StoryArchive {
    private struct Entry { var method, packed, size, offset: Int; var crc: UInt32 }
    private let file: FileHandle
    private var entries: [String: Entry] = [:]
    public private(set) var names: [String] = []
    private static let damaged = MooniiError("Ce fichier zip est illisible ou incomplet.")

    public init(_ url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        let length = Int(try file.seekToEnd())
        let tailSize = min(length, 65_557)
        let tail = try chunk(length - tailSize, tailSize)
        guard tail.count >= 22, let end = stride(from: tail.count - 22, through: 0, by: -1)
            .first(where: { tail.le32($0) == 0x06054B50 }) else { throw Self.damaged }
        let directorySize = tail.le32(end + 12), directoryOffset = tail.le32(end + 16)
        guard directoryOffset + directorySize <= length else { throw Self.damaged }
        let dir = try chunk(directoryOffset, directorySize)
        var o = 0
        while o + 46 <= dir.count, dir.le32(o) == 0x02014B50 {
            let nameLength = dir.le16(o + 28), extra = dir.le16(o + 30), comment = dir.le16(o + 32)
            guard o + 46 + nameLength <= dir.count else { throw Self.damaged }
            let raw = dir[o + 46..<o + 46 + nameLength]
            let name = String(bytes: raw, encoding: .utf8) ?? String(bytes: raw, encoding: .isoLatin1) ?? ""
            if !name.hasSuffix("/"), !name.hasPrefix("__MACOSX/") {
                guard isSafePath(name) else { throw MooniiError("Ce pack contient un chemin de fichier interdit.") }
                guard dir.le16(o + 8) & 1 == 0 else { throw MooniiError("Ce zip est protégé par un mot de passe.") }
                if entries[name] == nil { names.append(name) }
                entries[name] = Entry(method: dir.le16(o + 10), packed: dir.le32(o + 20), size: dir.le32(o + 24),
                                      offset: dir.le32(o + 42), crc: UInt32(dir.le32(o + 16)))
            }
            o += 46 + nameLength + extra + comment
        }
        guard !names.isEmpty else { throw Self.damaged }
    }

    deinit { try? file.close() }

    private func chunk(_ offset: Int, _ count: Int) throws -> [UInt8] {
        try file.seek(toOffset: UInt64(offset))
        let data = count == 0 ? Data() : try file.read(upToCount: count) ?? Data()
        guard data.count == count else { throw Self.damaged }
        return Array(data)
    }

    public func size(_ name: String) -> Int { entries[name]?.size ?? 0 }

    public func read(_ name: String) throws -> Data {
        guard let e = entries[name], e.size < 1 << 30, e.packed < 1 << 30 else { throw Self.damaged }
        let header = try chunk(e.offset, 30)
        guard header.le32(0) == 0x04034B50 else { throw Self.damaged }
        let packed = Data(try chunk(e.offset + 30 + header.le16(26) + header.le16(28), e.packed))
        let data: Data
        switch e.method {
        case 0:
            data = packed
        case 8 where e.size == 0:
            data = Data()
        case 8:
            var out = Data(count: e.size)
            let written = out.withUnsafeMutableBytes { o in
                packed.withUnsafeBytes { i in
                    moonii_inflate_raw(i.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                                       o.bindMemory(to: UInt8.self).baseAddress!, e.size)
                }
            }
            guard written == e.size else { throw Self.damaged }
            data = out
        default:
            throw MooniiError("Méthode de compression zip non prise en charge.")
        }
        guard CRC32.of(data) == e.crc else { throw Self.damaged }
        return data
    }
}

/// Pack déjà extrait dans un dossier (utilisé pour les .7z).
public final class DirectoryArchive: StoryArchive {
    private let root: URL
    public let names: [String]

    public init(_ url: URL) throws {
        root = url.resolvingSymlinksInPath()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            throw MooniiError("Dossier du pack illisible.")
        }
        var found: [String] = []
        for case let file as URL in walk {
            let values = try file.resourceValues(forKeys: Set(keys))
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            found.append(file.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/"))
        }
        names = found.sorted()
    }

    public func size(_ name: String) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(name).path)[.size] as? NSNumber)?.intValue ?? 0
    }
    public func read(_ name: String) throws -> Data { try Data(contentsOf: root.appendingPathComponent(name)) }
}

/// Écrit un zip sans compression : MP3 et PNG sont déjà compressés.
final class ZipWriter {
    private let handle: FileHandle
    private var directory = Data()
    private var offset = 0
    private var count = 0

    init(_ url: URL) throws {
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    func add(_ name: String, _ data: Data) throws {
        guard offset + data.count < 0xFFFF_0000 else { throw MooniiError("Pack trop gros : 4 Go au maximum.") }
        let raw = Data(name.utf8), crc = Int(CRC32.of(data))
        var common = Data()
        common.appendLE16(20); common.appendLE16(0x0800); common.appendLE16(0)
        common.appendLE16(0); common.appendLE16(0x21) // 1er janvier 1980 : même pack, mêmes octets
        common.appendLE32(crc); common.appendLE32(data.count); common.appendLE32(data.count)
        common.appendLE16(raw.count); common.appendLE16(0)
        var local = Data()
        local.appendLE32(0x04034B50); local += common; local += raw
        directory.appendLE32(0x02014B50); directory.appendLE16(20); directory += common
        directory.appendLE16(0); directory.appendLE16(0); directory.appendLE16(0)
        directory.appendLE32(0); directory.appendLE32(offset); directory += raw
        try handle.write(contentsOf: local)
        try handle.write(contentsOf: data)
        offset += local.count + data.count
        count += 1
    }

    func finish() throws {
        var end = Data()
        end.appendLE32(0x06054B50); end.appendLE16(0); end.appendLE16(0)
        end.appendLE16(count); end.appendLE16(count)
        end.appendLE32(directory.count); end.appendLE32(offset); end.appendLE16(0)
        try handle.write(contentsOf: directory + end)
        try handle.close()
    }
}
