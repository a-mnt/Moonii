import Foundation

/// Lecture directe d'un fichier de la boîte, sans le cache du système : ce qui est relu vient bien du disque.
enum DeviceReader {
    struct Fault: Error { let code: Int32 }

    static func read(_ url: URL, _ chunk: (Data) throws -> Bool) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw Fault(code: errno) }
        defer { close(fd) }
        #if canImport(Darwin)
        _ = fcntl(fd, F_NOCACHE, 1)
        #endif
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = buffer.withUnsafeMutableBytes { systemRead(fd, $0.baseAddress!, $0.count) }
            if count < 0 { if errno == EINTR { continue }; throw Fault(code: errno) }
            if count == 0 { return }
            if try !chunk(Data(buffer[0..<count])) { return }
        }
    }

    /// Vrai si les deux fichiers ont exactement le même contenu.
    static func same(_ source: URL, _ target: URL, control: TransferControl, progress: (Int) -> Void) throws -> Bool {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var done = 0, equal = true
        try read(target) { piece in
            try control.checkpoint()
            guard let expected = try input.read(upToCount: piece.count), expected == piece else { equal = false; return false }
            done += piece.count
            progress(done)
            return true
        }
        guard equal else { return false }
        return try input.read(upToCount: 1)?.isEmpty ?? true
    }
}

#if canImport(Darwin)
import Darwin
private func systemRead(_ fd: Int32, _ p: UnsafeMutableRawPointer, _ n: Int) -> Int { Darwin.read(fd, p, n) }
#else
import Glibc
private func systemRead(_ fd: Int32, _ p: UnsafeMutableRawPointer, _ n: Int) -> Int { Glibc.read(fd, p, n) }
#endif

/// Essai de la connexion : lit une partie de la boîte, sans rien y écrire.
public enum BoxTest {
    public enum Verdict: Equatable, Sendable {
        case good, slow
        /// Des lectures ont échoué puis réussi, ou n'ont pas donné deux fois le même résultat.
        case unstable
        /// Le disque a disparu pendant la lecture.
        case vanished
        /// Les mêmes fichiers échouent à chaque essai.
        case damaged(Int)
        case unreadable(String)
        case empty
    }

    public struct Report: Equatable, Sendable {
        public let verdict: Verdict
        public let bytes: Int, files: Int
        public let seconds: TimeInterval
        /// Erreurs du système rencontrées, avec leur nombre.
        public let faults: [String: Int]
        public var rate: Double { seconds > 0 ? Double(bytes) / seconds : 0 }

        public var title: String {
            switch verdict {
            case .good: "La connexion est bonne"
            case .slow: "La connexion marche, mais elle est lente"
            case .unstable: "La connexion est instable"
            case .vanished: "La boîte se déconnecte pendant la lecture"
            case .damaged(let count): count == 1 ? "Un fichier de la boîte est illisible" : "\(count) fichiers de la boîte sont illisibles"
            case .unreadable: "Le contenu de la boîte n'est pas lisible"
            case .empty: "Il n'y a rien à lire sur ce disque"
            }
        }
        public var advice: [String] {
            let cable = ["Essayez un autre câble, court, dont vous savez qu'il transmet des données.",
                         "Changez de prise, sans adaptateur. Si la boîte est branchée directement, essayez à travers un hub USB 2.0, et inversement.",
                         "Chargez complètement la boîte."]
            switch verdict {
            case .good: return ["Vous pouvez copier des histoires normalement."]
            case .slow: return ["Les copies prendront plus de temps. Un autre câble ou une autre prise peut suffire."] + cable.prefix(2)
            case .unstable, .vanished:
                return cable + ["N'écrivez rien sur la boîte tant que ce test échoue. Si rien n'y fait, essayez-la sur un autre ordinateur."]
            case .damaged:
                return ["Supprimez puis recopiez l'histoire qui se lit mal sur la boîte.",
                        "Si d'autres fichiers deviennent illisibles, sauvegardez vos histoires : la mémoire de la boîte s'use peut-être."]
            case .unreadable(let reason): return [reason]
            case .empty: return ["Vérifiez que vous avez choisi le disque de la boîte."]
            }
        }
        /// À coller dans un message. Ni numéro de série ni nom d'histoire.
        public var text: String {
            var lines = [title, "Lu : \(Format.bytes(bytes)) dans \(files) fichiers, en \(Format.duration(seconds)), soit \(Format.rate(rate))"]
            lines += faults.sorted { $0.key < $1.key }.map { "Erreur « \($0.key) » : \($0.value) fois" }
            return lines.joined(separator: "\n")
        }
    }

    /// En dessous, une copie devient pénible.
    static let slowRate = 200_000.0

    public static func run(_ volume: URL, limit: Int = 48_000_000, time: TimeInterval = 40, control: TransferControl,
                           progress: (Double, Int) -> Void) throws -> Report {
        var bytes = 0, files = 0, faults: [String: Int] = [:], flaky = false, damaged = 0
        var checks: [(URL, UInt32)] = []
        let began = Date()
        func report(_ verdict: Verdict) -> Report {
            Report(verdict: verdict, bytes: bytes, files: files, seconds: Date().timeIntervalSince(began) - control.pausedDuration, faults: faults)
        }
        func note(_ code: Int32) { faults[String(cString: strerror(code)), default: 0] += 1 }
        func alive() -> Bool { [.flam, .lunii].contains(BoxProbe.look(at: volume)) }

        let probe = BoxProbe.look(at: volume)
        if let reason = probe.explanation(volume: volume.lastPathComponent) {
            if case .failed(let code) = probe { note(code) }
            return report(.unreadable(reason))
        }
        let ignored: Set<String> = [".Spotlight-V100", ".Trashes", ".fseventsd", ".TemporaryItems"]
        var list: [(url: URL, size: Int, rank: String)] = []
        var broken = false
        if let walk = FileManager.default.enumerator(at: volume, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [],
                                                     errorHandler: { _, _ in broken = true; return true }) {
            for case let url as URL in walk {
                try control.checkpoint()
                if ignored.contains(url.lastPathComponent) { walk.skipDescendants(); continue }
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
                      let size = values.fileSize, size > 0 else { continue }
                // Ordre mélangé mais toujours le même : l'essai touche des endroits variés du disque.
                list.append((url, size, SHA1.hex(url.path)))
            }
        }
        if broken { flaky = alive(); if !flaky { return report(.vanished) } }
        guard !list.isEmpty else { return report(.empty) }
        list.sort { $0.rank < $1.rank }
        let goal = min(limit, list.reduce(0) { $0 + $1.size })

        /// nil : lecture impossible.
        func sum(_ url: URL, counting: Bool) throws -> UInt32? {
            var content = Data()
            do {
                try DeviceReader.read(url) { piece in
                    try control.checkpoint()
                    if counting {
                        bytes += piece.count
                        progress(min(0.95, max(Double(bytes) / Double(goal), Date().timeIntervalSince(began) / time)), bytes)
                    }
                    if content.count < 2_000_000 { content += piece }
                    return true
                }
                return CRC32.of(content)
            } catch let fault as DeviceReader.Fault {
                note(fault.code)
                return nil
            }
        }

        for file in list {
            guard bytes < goal, Date().timeIntervalSince(began) - control.pausedDuration < time, damaged < 5 else { break }
            if let value = try sum(file.url, counting: true) {
                files += 1
                if checks.count < 6 { checks.append((file.url, value)) }
                continue
            }
            // Une vraie déconnexion met un instant à se voir.
            Thread.sleep(forTimeInterval: 1)
            guard alive() else { return report(.vanished) }
            if try sum(file.url, counting: false) == nil {
                guard alive() else { return report(.vanished) }
                damaged += 1
            } else { flaky = true }
        }
        for (url, value) in checks where try sum(url, counting: false) != value { flaky = true }
        progress(1, bytes)
        guard alive() else { return report(.vanished) }
        if flaky { return report(.unstable) }
        if damaged > 0 { return report(.damaged(damaged)) }
        let done = report(.good)
        return bytes > 1_000_000 && done.rate < slowRate ? report(.slow) : done
    }
}
