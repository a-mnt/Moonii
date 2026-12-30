import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Premier regard sur un volume : une boîte, autre chose, ou un disque que le Mac n'arrive pas à lire.
public enum BoxProbe: Equatable, Sendable {
    case flam, lunii
    /// Le volume se lit, mais il lui manque la fiche d'identité d'une boîte. `names` : ce qu'on y voit.
    case other(names: [String])
    /// macOS interdit la lecture à l'application.
    case denied
    /// La lecture échoue ; `code` est l'erreur du système.
    case failed(code: Int32)

    public static func look(at volume: URL) -> BoxProbe {
        var trouble: Int32?
        for (name, kind) in [(".mdf", BoxProbe.flam), (".md", .lunii)] {
            var info = stat()
            let path = volume.appendingPathComponent(name).path
            if stat(path, &info) != 0 {
                if errno != ENOENT { trouble = errno }
                continue
            }
            // macOS peut montrer un fichier tout en interdisant de l'ouvrir : on lit vraiment un octet.
            let file = open(path, O_RDONLY)
            guard file >= 0 else { return failure(errno) }
            defer { close(file) }
            var byte: UInt8 = 0
            return read(file, &byte, 1) < 0 ? failure(errno) : kind
        }
        // Un disque abîmé ou interdit peut aussi répondre « fichier absent » : on vérifie que la racine se lit.
        guard let folder = opendir(volume.path) else { return failure(errno) }
        defer { closedir(folder) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(folder) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
            }
            if name != ".", name != ".." { names.append(name) }
            errno = 0
        }
        if errno != 0 { return failure(errno) }
        if let trouble { return failure(trouble) }
        return .other(names: names.sorted())
    }

    private static func failure(_ code: Int32) -> BoxProbe {
        code == EPERM || code == EACCES ? .denied : .failed(code: code)
    }

    /// Explication à montrer, `nil` pour une boîte reconnue.
    public func explanation(volume: String) -> String? {
        switch self {
        case .flam, .lunii: return nil
        case .denied:
            return "\(Machine.system) empêche Moonii de lire « \(volume) ». Pour l'autoriser, \(Machine.filesSetting)."
        case .failed(let code):
            return "\(Machine.the) voit « \(volume) » mais n'arrive pas à lire son contenu (erreur \(code) : \(String(cString: strerror(code)))). Éjectez la boîte, débranchez-la, rallumez-la, puis rebranchez-la, si possible avec un autre câble ou sur une autre prise. Moonii n'a rien modifié."
        case .other(let names):
            if names.contains(".content") || names.contains(".pi") {
                return "« \(volume) » contient bien des histoires de Lunii, mais son fichier d'identité (.md) manque. Sans lui, Moonii ne peut pas y copier d'histoires. Moonii n'a rien modifié."
            }
            if names.isEmpty { return "« \(volume) » est vide : le fichier d'identité de la boîte (.md ou .mdf) n'y est pas." }
            let seen = names.prefix(8).joined(separator: ", ") + (names.count > 8 ? "…" : "")
            return "« \(volume) » n'a pas de fichier d'identité de boîte (.md ou .mdf). Moonii y voit : \(seen)."
        }
    }

    /// Le nom du volume laisse penser à une boîte : une lecture impossible mérite alors d'être signalée.
    public static func looksLikeBox(_ volume: URL) -> Bool {
        // Le système ajoute un numéro quand deux volumes portent le même nom : « LUNII 1 ».
        let name = volume.lastPathComponent.lowercased().filter { $0.isLetter }
        return name == "lunii" || name == "flam"
    }
}
