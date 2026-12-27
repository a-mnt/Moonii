import Foundation

/// Lunii v1, v2 et v3. Portage du pilote `device_lunii.py` de Lunii.QT (GPL v3).
public final class LuniiDevice: StoryDevice, @unchecked Sendable {
    enum Keys {
        /// v1 et v2 : clé générique pour les fichiers, clé de la boîte pour l'autorisation `bt`.
        case tea(device: [UInt32])
        /// v3 : clé, vecteur et autorisation tirés du fichier d'identité.
        case aes(key: [UInt8], iv: [UInt8], bt: Data)
    }
    let keys: Keys

    public static func isLunii(_ volume: URL) -> Bool {
        FileManager.default.fileExists(atPath: volume.appendingPathComponent(".md").path)
    }

    /// `backups` : dossiers où chercher une ancienne copie du fichier d'identité, quand celui de la boîte est d'une version inconnue.
    public init(root: URL, backups: [URL] = []) throws {
        let metadata = try Data(contentsOf: root.appendingPathComponent(".md"))
        let b = Array(metadata)
        let unreadable = MooniiError("Les informations de la Lunii (.md) sont illisibles.")
        guard b.count >= 0x60 else { throw unreadable }
        let version = b.le16(0)
        if (1...5).contains(version), b.count == 512 {
            let serial = String(Hex.string(b[10..<18]).uppercased().drop { $0 == "0" })
            let secret = Array(StoryCipher.tea(Array(b[0x100..<0x200]), encrypt: false))
            keys = .tea(device: StoryCipher.words(Array(secret[8..<16] + secret[0..<8])))
            let usb = (b.le16(18), b.le16(20))
            let model = usb == (0x0483, 0xA341) ? "Lunii v2" : usb.0 == 0x0C45 ? "Lunii v1" : "Lunii"
            super.init(root: root, firmware: "\(b.le16(6)).\(b.le16(8))", serial: serial.isEmpty ? "0" : serial, model: model, metadata: metadata)
            return
        }
        func text(_ bytes: [UInt8]) -> String { String(decoding: bytes[0x1A..<0x28], as: UTF8.self) }
        guard let snu = Hex.bytes(text(b)), snu.count == 7 else { throw unreadable }
        let serial = String(Hex.string(snu).uppercased().drop { $0 == "0" })
        var source = b
        if !([6, 7].contains(Int(b[0])) && [112, 128].contains(b.count)) {
            // Identité d'une version plus récente : les clés d'une ancienne copie restent valables pour cette boîte.
            let old = backups.flatMap { folder in [6, 7].map { folder.appendingPathComponent("\(serial).v\($0).md") } }
                .compactMap { try? Array(Data(contentsOf: $0)) }.first { $0.count >= 0x60 && [6, 7].contains(Int($0[0])) && text($0) == text(b) }
            guard let old else {
                throw MooniiError("Cette Lunii v3 utilise une version d'identité que Moonii ne connaît pas (\(b[0])). Rien n'a été modifié.")
            }
            source = old
        }
        let hex = Array(Hex.string(snu).utf8)
        if source[0] == 6 {
            keys = .aes(key: hex + [0, 0], iv: [UInt8](repeating: 0, count: 8) + Array(hex.prefix(8)), bt: Data(source[0x40..<0x60]))
        } else {
            keys = .aes(key: Array(source[0x40..<0x50]), iv: Array(source[0x50..<0x60]),
                        bt: Data(hex + [UInt8](repeating: 0, count: 10) + Array(hex.prefix(8))))
        }
        let digits = [2, 4, 6].map { String(Int(b[$0] & 0x0F)) }
        super.init(root: root, firmware: digits.joined(separator: "."), serial: serial, model: "Lunii v3", metadata: metadata)
    }

    override var lists: [URL] { [".pi", ".pi.hidden"].map { root.appendingPathComponent($0) } }
    override var metadataSuffix: String { ".md" }
    static func short(_ id: UUID) -> String { String(id.uuidString.suffix(8)) }
    override func folder(_ id: UUID, hidden: Bool) -> URL {
        root.appendingPathComponent(hidden ? ".content.hidden" : ".content").appendingPathComponent(Self.short(id))
    }
    override func decode(_ data: Data) throws -> [UUID] {
        guard data.count % 16 == 0 else { throw MooniiError("La liste des histoires de la Lunii est abîmée. Moonii n'y touche pas.") }
        let b = Array(data)
        return stride(from: 0, to: b.count, by: 16).compactMap { UUID(bytes: Array(b[$0..<$0 + 16])) }
    }
    override func encode(_ ids: [UUID]) -> Data { Data(ids.flatMap(\.bytes)) }
    override var hasStoryFolders: Bool {
        ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(".content").path)) ?? []).contains { $0.count == 8 && Hex.bytes($0) != nil }
    }
    override func check(_ story: PreparedStory) throws {
        // Le dossier ne porte que la fin de l'identifiant : deux histoires ne doivent pas se le partager.
        if let other = try stories().first(where: { $0.id != story.uuid && Self.short($0.id) == Self.short(story.uuid) }) {
            throw MooniiError("Cette histoire occuperait le même dossier qu'une autre déjà présente (\(Self.short(other.id))).")
        }
    }

    /// Chiffrement des 512 premiers octets, sauf `ni` et `nm`.
    func cipher(_ data: Data) throws -> Data {
        switch keys {
        case .tea: StoryCipher.encryptLuniiV2Head(data)
        case .aes(let key, let iv, _): try StoryCipher.encryptHead(data, key: StoryCipher.swapped(key), iv: StoryCipher.swapped(iv))
        }
    }

    /// Fichier d'autorisation. Sur v1 et v2, il dépend du début de `ri` une fois chiffré.
    func authorization(ri: Data) -> Data {
        switch keys {
        case .aes(_, _, let bt): return bt
        case .tea(let device):
            var head = Array(ri.prefix(64))
            while head.count % 4 != 0 || head.count < 8 { head.append(0) }
            return StoryCipher.tea(head, device, encrypt: true)
        }
    }

    override func isPersonal(_ dir: URL) -> Bool {
        guard case .aes(_, _, let bt) = keys else { return false }
        return (try? Data(contentsOf: dir.appendingPathComponent("bt"))) == bt
    }
    override func plain(_ data: Data) throws -> Data {
        guard case .aes(let key, let iv, _) = keys else { return try StoryCipher.decryptLuniiV2Head(data) }
        return try StoryCipher.decryptHead(data, key: StoryCipher.swapped(key), iv: StoryCipher.swapped(iv))
    }
}
