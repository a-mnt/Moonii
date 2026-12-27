import Foundation

/// AES-128 en mode CBC, sans remplissage. Seuls quelques centaines d'octets par fichier sont chiffrés.
struct AES128 {
    private static let sbox: [UInt8] = {
        var box = [UInt8](repeating: 0, count: 256)
        var p: UInt8 = 1, q: UInt8 = 1
        repeat {
            p = p ^ (p << 1) ^ (p & 0x80 != 0 ? 0x1B : 0)
            q ^= q << 1; q ^= q << 2; q ^= q << 4
            if q & 0x80 != 0 { q ^= 0x09 }
            func rotl(_ v: UInt8, _ n: UInt8) -> UInt8 { v << n | v >> (8 - n) }
            box[Int(p)] = q ^ rotl(q, 1) ^ rotl(q, 2) ^ rotl(q, 3) ^ rotl(q, 4) ^ 0x63
        } while p != 1
        box[0] = 0x63
        return box
    }()
    private static let inverse: [UInt8] = {
        var inv = [UInt8](repeating: 0, count: 256)
        for (i, v) in sbox.enumerated() { inv[Int(v)] = UInt8(i) }
        return inv
    }()

    private let keys: [UInt8]

    init(key: [UInt8]) throws {
        guard key.count == 16 else { throw MooniiError("Clé de l'appareil invalide.") }
        var w = key
        var rcon: UInt8 = 1
        while w.count < 176 {
            var t = Array(w[(w.count - 4)...])
            if w.count % 16 == 0 {
                t = [Self.sbox[Int(t[1])] ^ rcon, Self.sbox[Int(t[2])], Self.sbox[Int(t[3])], Self.sbox[Int(t[0])]]
                rcon = Self.x2(rcon)
            }
            for b in t { w.append(w[w.count - 16] ^ b) }
        }
        keys = w
    }

    private static func x2(_ v: UInt8) -> UInt8 { v << 1 ^ (v & 0x80 != 0 ? 0x1B : 0) }

    private func addKey(_ s: inout [UInt8], _ round: Int) { for i in 0..<16 { s[i] ^= keys[round * 16 + i] } }

    private func encryptBlock(_ s: inout [UInt8]) {
        addKey(&s, 0)
        for round in 1...10 {
            var t = s
            for c in 0..<4 { for r in 0..<4 { t[c * 4 + r] = Self.sbox[Int(s[((c + r) % 4) * 4 + r])] } }
            if round < 10 {
                for c in 0..<4 {
                    let a = Array(t[c * 4..<c * 4 + 4]), all = a[0] ^ a[1] ^ a[2] ^ a[3]
                    for r in 0..<4 { t[c * 4 + r] = a[r] ^ all ^ Self.x2(a[r] ^ a[(r + 1) % 4]) }
                }
            }
            s = t
            addKey(&s, round)
        }
    }

    private func decryptBlock(_ s: inout [UInt8]) {
        for round in stride(from: 10, through: 1, by: -1) {
            addKey(&s, round)
            if round < 10 {
                for c in 0..<4 {
                    var a = Array(s[c * 4..<c * 4 + 4])
                    let u = Self.x2(Self.x2(a[0] ^ a[2])), v = Self.x2(Self.x2(a[1] ^ a[3]))
                    a[0] ^= u; a[2] ^= u; a[1] ^= v; a[3] ^= v
                    let all = a[0] ^ a[1] ^ a[2] ^ a[3]
                    for r in 0..<4 { s[c * 4 + r] = a[r] ^ all ^ Self.x2(a[r] ^ a[(r + 1) % 4]) }
                }
            }
            var t = s
            for c in 0..<4 { for r in 0..<4 { t[((c + r) % 4) * 4 + r] = Self.inverse[Int(s[c * 4 + r])] } }
            s = t
        }
        addKey(&s, 0)
    }

    func encryptCBC(_ data: [UInt8], iv: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [], previous = iv
        out.reserveCapacity(data.count)
        for o in stride(from: 0, to: data.count - data.count % 16, by: 16) {
            var block = Array(data[o..<o + 16])
            for i in 0..<16 { block[i] ^= previous[i] }
            encryptBlock(&block)
            out += block
            previous = block
        }
        return out
    }

    func decryptCBC(_ data: [UInt8], iv: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [], previous = iv
        out.reserveCapacity(data.count)
        for o in stride(from: 0, to: data.count - data.count % 16, by: 16) {
            let source = Array(data[o..<o + 16])
            var block = source
            decryptBlock(&block)
            for i in 0..<16 { block[i] ^= previous[i] }
            out += block
            previous = source
        }
        return out
    }
}

enum StoryCipher {
    /// Chiffre les `length` premiers octets, en complétant avec des zéros si le fichier est court.
    static func encryptHead(_ data: Data, key: [UInt8], iv: [UInt8], length: Int = 512) throws -> Data {
        guard !data.isEmpty else { return data }
        var data = Data(data)
        var count = min(length, data.count)
        if count % 16 != 0 {
            let padding = 16 - data.count % 16
            data.append(Data(count: padding))
            count += padding
        }
        let head = try AES128(key: key).encryptCBC(Array(data.prefix(count)), iv: iv)
        return Data(head) + data.dropFirst(count)
    }

    /// Inverse de `encryptHead`. Les zéros ajoutés à un fichier court restent.
    static func decryptHead(_ data: Data, key: [UInt8], iv: [UInt8]) throws -> Data {
        let count = min(512, data.count)
        guard count % 16 == 0 else { throw MooniiError("Fichier chiffré incomplet sur la boîte.") }
        return Data(try AES128(key: key).decryptCBC(Array(data.prefix(count)), iv: iv)) + data.dropFirst(count)
    }

    static func decryptAll(_ data: Data, key: [UInt8], iv: [UInt8]) throws -> Data {
        guard data.count % 16 == 0 else { throw MooniiError("Fichier chiffré incomplet dans le pack.") }
        return Data(try AES128(key: key).decryptCBC(Array(data), iv: iv))
    }

    /// Inverse l'ordre des octets par groupes de quatre.
    static func swapped(_ b: [UInt8]) -> [UInt8] {
        stride(from: 0, to: b.count, by: 4).flatMap { b[$0..<min($0 + 4, b.count)].reversed() }
    }

    private static let genericKey: [UInt32] = [0x91BD7A0A, 0xA75440A9, 0xBBD49D6C, 0xE0DCC0E3]

    /// Déchiffre l'en-tête XXTEA (512 octets) des packs Lunii v1/v2.
    static func decryptLuniiV2Head(_ data: Data) throws -> Data {
        let count = min(512, data.count)
        guard count >= 8 else { return data }
        guard count % 4 == 0 else { throw MooniiError("Fichier chiffré incomplet dans le pack.") }
        return tea(Array(data.prefix(count)), genericKey, encrypt: false) + data.dropFirst(count)
    }

    /// Chiffre un en-tête pour une Lunii v1/v2, en complétant un fichier court avec des zéros.
    static func encryptLuniiV2Head(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        var data = Data(data)
        if data.count < 512 { while data.count % 4 != 0 || data.count < 8 { data.append(0) } }
        return tea(Array(data.prefix(512)), genericKey, encrypt: true) + data.dropFirst(512)
    }

    static func words(_ bytes: [UInt8]) -> [UInt32] { stride(from: 0, to: bytes.count, by: 4).map { UInt32(bytes.le32($0)) } }

    /// XXTEA. `bytes` : au moins 8 octets, multiple de 4.
    static func tea(_ bytes: [UInt8], _ key: [UInt32]? = nil, encrypt: Bool) -> Data {
        let key = key ?? genericKey
        var v = words(bytes)
        let n = v.count, delta: UInt32 = 0x9E3779B9, rounds = 1 + 52 / n
        func mix(_ z: UInt32, _ y: UInt32, _ sum: UInt32, _ p: Int) -> UInt32 {
            let a = (z >> 5 ^ y << 2) &+ (y >> 3 ^ z << 4)
            let b = (sum ^ y) &+ (key[(p & 3) ^ Int(sum >> 2 & 3)] ^ z)
            return a ^ b
        }
        if encrypt {
            var sum: UInt32 = 0
            for _ in 0..<rounds {
                sum = sum &+ delta
                for p in 0..<n { v[p] = v[p] &+ mix(v[(p + n - 1) % n], v[(p + 1) % n], sum, p) }
            }
        } else {
            var sum = UInt32(rounds) &* delta
            for _ in 0..<rounds {
                for p in stride(from: n - 1, through: 0, by: -1) { v[p] = v[p] &- mix(v[(p + n - 1) % n], v[(p + 1) % n], sum, p) }
                sum = sum &- delta
            }
        }
        var out = Data()
        for word in v { out.appendLE32(Int(word)) }
        return out
    }
}
