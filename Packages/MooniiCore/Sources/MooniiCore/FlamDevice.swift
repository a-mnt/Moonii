import Foundation

/// Flam. Portage du pilote `device_flam.py` de Lunii.QT (GPL v3).
public final class FlamDevice: StoryDevice, @unchecked Sendable {
    let storyKey: [UInt8]
    let storyIV: [UInt8]
    let keyFile: Data

    public static func isFlam(_ volume: URL) -> Bool {
        FileManager.default.fileExists(atPath: volume.appendingPathComponent(".mdf").path)
    }

    public init(root: URL) throws {
        let unreadable = MooniiError("Les informations de la Flam (.mdf) sont illisibles.")
        let metadata = try Data(contentsOf: root.appendingPathComponent(".mdf"))
        let b = Array(metadata)
        guard b.count >= 0x6E else { throw unreadable }
        func text(_ range: Range<Int>) -> String {
            String(decoding: b[range].prefix { $0 != 0 }, as: UTF8.self)
        }
        let versions = text(2..<50).replacingOccurrences(of: "main: ", with: "").split(whereSeparator: \.isNewline)
        let firmware = versions.first.map { String($0.split(separator: "-").first ?? "?") } ?? "?"
        guard let snu = Hex.bytes(text(50..<74)), snu.count == 7 || snu.count == 8 else { throw unreadable }
        let serial = String(Hex.string(snu).uppercased().drop { $0 == "0" })
        let hexSerial = Array(Hex.string(snu).utf8)

        let secret = Array(b[0x4E..<0x6E])
        if firmware.hasPrefix("1.") {
            keyFile = Data(secret)
            storyKey = Array((hexSerial + [0, 0]).prefix(16))
            storyIV = [UInt8](repeating: 0, count: 8) + hexSerial.prefix(8)
        } else {
            storyKey = Array(secret[0..<16])
            storyIV = Array(secret[16..<32])
            keyFile = Data(Array((hexSerial + [UInt8](repeating: 0, count: 10)).prefix(24)) + hexSerial.prefix(8))
        }
        super.init(root: root, firmware: firmware, serial: serial, model: "Flam", metadata: metadata)
    }

    /// Les histoires au format Lunii demandent un firmware 2.
    public var acceptsLuniiStories: Bool { !firmware.hasPrefix("1.") }

    override var lists: [URL] { ["list", "list.hidden"].map { root.appendingPathComponent("etc/library/" + $0) } }
    override var metadataSuffix: String { ".mdf" }
    override func folder(_ id: UUID, hidden: Bool) -> URL {
        root.appendingPathComponent(hidden ? "str.hidden" : "str").appendingPathComponent(id.lower)
    }
    override func decode(_ data: Data) throws -> [UUID] {
        try String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { return nil }
            guard let id = UUID(loose: text) else { throw MooniiError("La liste des histoires de la Flam est abîmée. Moonii n'y touche pas.") }
            return id
        }
    }
    override func encode(_ ids: [UUID]) -> Data { Data(ids.map { $0.lower + "\n" }.joined().utf8) }
    override func listsWritten() { try? fm.removeItem(at: root.appendingPathComponent("usr/0/library.cache")) }
    override var hasStoryFolders: Bool {
        ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("str").path)) ?? []).contains { UUID(loose: $0) != nil }
    }
    override func describe(_ story: inout DeviceStory, in dir: URL) {
        if story.isLuniiFormat, let info = try? Data(contentsOf: dir.appendingPathComponent("info")),
           info.count < 4096, let text = String(data: info, encoding: .utf8) {
            story.infoTitle = text.split(whereSeparator: \.isNewline).first.map(String.init)
        }
    }
    override func check(_ story: PreparedStory) throws {
        if story.needsFirmware2 && !acceptsLuniiStories {
            throw MooniiError("Cette histoire demande une Flam en firmware 2. La vôtre est en \(firmware).")
        }
    }
    override func isPersonal(_ dir: URL) -> Bool {
        fm.fileExists(atPath: dir.appendingPathComponent("ni").path) && (try? Data(contentsOf: dir.appendingPathComponent("key"))) == keyFile
    }
    override func plain(_ data: Data) throws -> Data {
        try StoryCipher.decryptHead(data, key: StoryCipher.swapped(storyKey), iv: StoryCipher.swapped(storyIV))
    }
}
