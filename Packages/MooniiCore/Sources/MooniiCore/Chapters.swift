import Foundation

/// Chapitres d'un livre audio (`.m4b`, `.m4a`).
public struct AudioChapter: Equatable, Sendable {
    public let title: String
    public let start: TimeInterval
    public init(title: String, start: TimeInterval) { self.title = title; self.start = start }
}

public enum AudioChapters {
    private struct Box { let type: String; let body: Range<Int> }

    /// Liste vide quand le fichier n'a pas de chapitres, ou n'est pas un MPEG-4.
    public static func read(_ url: URL) -> [AudioChapter] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd(), let moov = moov(file, size) else { return [] }
        let marks = track(moov, file, size) ?? nero(moov) ?? []
        // Titres vides et doublons de position.
        var list: [AudioChapter] = []
        for (index, mark) in marks.sorted(by: { $0.start < $1.start }).enumerated() {
            if let last = list.last, mark.start - last.start < 1 { continue }
            let title = mark.title.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            list.append(AudioChapter(title: title.isEmpty ? "Chapitre \(index + 1)" : title, start: mark.start))
        }
        return list
    }

    /// Pochette enregistrée dans le fichier.
    public static func cover(_ url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd(), let b = moov(file, size), let meta = find(b, 0..<b.count, "udta", "meta"), meta.count > 4,
              let data = find(b, meta.lowerBound + 4..<meta.upperBound, "ilst", "covr", "data"), data.count > 8 else { return nil }
        return Data(b[data.lowerBound + 8..<data.upperBound])
    }

    /// Le sommaire du fichier peut se trouver à la fin : on saute par-dessus le son.
    private static func moov(_ file: FileHandle, _ size: UInt64) -> [UInt8]? {
        var at: UInt64 = 0
        while at + 8 <= size {
            guard (try? file.seek(toOffset: at)) != nil, let head = try? file.read(upToCount: 16), head.count >= 8 else { return nil }
            let b = [UInt8](head)
            var length = UInt64(be32(b, 0)), skip: UInt64 = 8
            if length == 1, b.count == 16 { length = be64(b, 8); skip = 16 } else if length == 0 { length = size - at }
            guard length >= skip, length <= size - at else { return nil }
            if b[4..<8].elementsEqual("moov".utf8) {
                guard length < 200_000_000, (try? file.seek(toOffset: at + skip)) != nil, let data = try? file.read(upToCount: Int(length - skip)) else { return nil }
                return [UInt8](data)
            }
            at += length
        }
        return nil
    }

    private static func be32(_ b: [UInt8], _ i: Int) -> Int { i + 4 <= b.count && i >= 0 ? Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) : 0 }
    private static func be64(_ b: [UInt8], _ i: Int) -> UInt64 { UInt64(be32(b, i)) << 32 | UInt64(be32(b, i + 4)) }

    private static func boxes(_ b: [UInt8], _ range: Range<Int>) -> [Box] {
        var at = range.lowerBound, list: [Box] = []
        while at + 8 <= range.upperBound {
            var length = be32(b, at), skip = 8
            if length == 1 { length = Int(clamping: be64(b, at + 8)); skip = 16 } else if length == 0 { length = range.upperBound - at }
            guard length >= skip, length <= range.upperBound - at else { break }
            list.append(Box(type: String(decoding: b[at + 4..<at + 8], as: UTF8.self), body: at + skip..<at + length))
            at += length
        }
        return list
    }
    private static func find(_ b: [UInt8], _ range: Range<Int>, _ path: String...) -> Range<Int>? {
        var range = range
        for type in path {
            guard let next = boxes(b, range).first(where: { $0.type == type }) else { return nil }
            range = next.body
        }
        return range
    }

    /// Piste de texte désignée comme liste des chapitres, écrite par la plupart des logiciels.
    private static func track(_ b: [UInt8], _ file: FileHandle, _ size: UInt64) -> [AudioChapter]? {
        let tracks = boxes(b, 0..<b.count).filter { $0.type == "trak" }
        func identifier(_ track: Box) -> Int? {
            find(b, track.body, "tkhd").map { be32(b, $0.lowerBound + (b[$0.lowerBound] == 1 ? 20 : 12)) }
        }
        let wanted = Set(tracks.flatMap { track -> [Int] in
            guard let list = find(b, track.body, "tref", "chap") else { return [] }
            return stride(from: list.lowerBound, to: list.upperBound - 3, by: 4).map { be32(b, $0) }
        })
        for track in tracks where identifier(track).map(wanted.contains) == true {
            // Un livre peut aussi avoir une piste d'images par chapitre : seul le texte compte.
            guard let kind = find(b, track.body, "mdia", "hdlr"), kind.count >= 12,
                  ["text", "sbtl"].contains(String(decoding: b[kind.lowerBound + 8..<kind.lowerBound + 12], as: UTF8.self)),
                  let head = find(b, track.body, "mdia", "mdhd"), let table = find(b, track.body, "mdia", "minf", "stbl"),
                  let times = find(b, table, "stts"), let sizes = find(b, table, "stsz"), let groups = find(b, table, "stsc") else { continue }
            let scale = Double(be32(b, head.lowerBound + (b[head.lowerBound] == 1 ? 20 : 12)))
            let count = be32(b, sizes.lowerBound + 8), fixed = be32(b, sizes.lowerBound + 4)
            guard scale > 0, count > 0, count < 20_000 else { continue }

            var starts: [Double] = [], clock = 0
            for i in 0..<min(count, be32(b, times.lowerBound + 4)) {
                let entry = times.lowerBound + 8 + i * 8, length = be32(b, entry + 4)
                for _ in 0..<min(be32(b, entry), count - starts.count) { starts.append(Double(clock) / scale); clock += length }
            }
            var chunks: [UInt64] = []
            if let short = find(b, table, "stco") { chunks = (0..<min(count, be32(b, short.lowerBound + 4))).map { UInt64(be32(b, short.lowerBound + 8 + $0 * 4)) } }
            else if let long = find(b, table, "co64") { chunks = (0..<min(count, be32(b, long.lowerBound + 4))).map { be64(b, long.lowerBound + 8 + $0 * 8) } }
            let rules = (0..<min(count, be32(b, groups.lowerBound + 4))).map { (first: be32(b, groups.lowerBound + 8 + $0 * 12), each: be32(b, groups.lowerBound + 12 + $0 * 12)) }

            var list: [AudioChapter] = [], sample = 0
            for (c, offset) in chunks.enumerated() {
                var at = offset
                for _ in 0..<(rules.last { $0.first <= c + 1 }?.each ?? 1) where sample < min(count, starts.count) {
                    let length = fixed > 0 ? fixed : be32(b, sizes.lowerBound + 12 + sample * 4)
                    guard at < size, length < 65_536 else { return nil }
                    if length >= 2, (try? file.seek(toOffset: at)) != nil, let data = try? file.read(upToCount: length) {
                        list.append(AudioChapter(title: text([UInt8](data)), start: starts[sample]))
                    }
                    at += UInt64(length)
                    sample += 1
                }
            }
            if !list.isEmpty { return list }
        }
        return nil
    }

    private static func text(_ b: [UInt8]) -> String {
        guard b.count >= 2 else { return "" }
        let end = min(b.count, 2 + (Int(b[0]) << 8 | Int(b[1]))), body = Array(b[2..<end])
        if body.count >= 2, [[0xFE, 0xFF], [0xFF, 0xFE]].contains(Array(body[0..<2])) { return String(data: Data(body), encoding: .utf16) ?? "" }
        return String(decoding: body, as: UTF8.self)
    }

    /// Liste « Nero », limitée à 255 chapitres.
    private static func nero(_ b: [UInt8]) -> [AudioChapter]? {
        guard let list = find(b, 0..<b.count, "udta", "chpl"), list.count > 9 else { return nil }
        // Version 1 : quatre octets réservés, puis le nombre de chapitres.
        var at = list.lowerBound + (b[list.lowerBound] == 1 ? 8 : 4)
        let count = Int(b[at])
        at += 1
        var out: [AudioChapter] = []
        for _ in 0..<count {
            guard at + 9 <= list.upperBound else { break }
            let start = Double(be64(b, at)) / 10_000_000, length = Int(b[at + 8])
            at += 9
            guard at + length <= list.upperBound else { break }
            out.append(AudioChapter(title: String(decoding: b[at..<at + length], as: UTF8.self), start: start))
            at += length
        }
        return out.isEmpty ? nil : out
    }
}
