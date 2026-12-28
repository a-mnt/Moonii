import Foundation
import MooniiCore

/// Dossier de l'audiothèque. Il ne range que l'affichage : les fichiers des packs ne bougent pas, les travaux en file les retrouvent toujours.
struct PackFolder: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Noms des fichiers de packs. Un pack est dans un seul dossier.
    var files: [String] = []
}

/// Demande de nom, pour un nouveau dossier ou pour en renommer un.
struct FolderNaming: Identifiable {
    let id = UUID()
    var folder: PackFolder?
    var packs: [PackInfo] = []
    /// Appelé avec le nouveau dossier.
    var then: (@MainActor (UUID) -> Void)?
}

extension AppModel {
    static let foldersFile = "dossiers"

    func contents(of folder: PackFolder) -> [PackInfo] {
        let files = Set(folder.files)
        return packs.filter { files.contains($0.id.lastPathComponent) }
    }
    func folder(of pack: PackInfo) -> PackFolder? { folders.first { $0.files.contains(pack.id.lastPathComponent) } }

    /// `folder` nil : remet les packs à la racine.
    func move(_ files: [String], to folder: UUID?) {
        let moved = Set(files)
        for index in folders.indices {
            folders[index].files.removeAll { moved.contains($0) }
            if folders[index].id == folder { folders[index].files += files }
        }
    }
    func move(_ packs: [PackInfo], to folder: UUID?) { move(packs.map(\.id.lastPathComponent), to: folder) }

    /// Crée ou renomme. Deux dossiers ne portent jamais le même nom.
    func name(_ naming: FolderNaming, _ text: String) {
        let base = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return }
        let taken = Set(folders.filter { $0.id != naming.folder?.id }.map { $0.name.lowercased() })
        var name = base, number = 2
        while taken.contains(name.lowercased()) { name = "\(base) \(number)"; number += 1 }
        if let old = naming.folder {
            if let index = folders.firstIndex(where: { $0.id == old.id }) { folders[index].name = name }
        } else {
            let folder = PackFolder(name: name)
            folders.append(folder)
            move(naming.packs, to: folder.id)
            naming.then?(folder.id)
        }
    }

    /// Les packs reviennent à la racine : rien n'est effacé.
    func remove(_ folder: PackFolder) {
        func run() {
            folders.removeAll { $0.id == folder.id }
            if openFolder == folder.id { openFolder = nil }
        }
        let count = contents(of: folder).count
        guard count > 0 else { return run() }
        notice = Notice(title: "Supprimer le dossier « \(folder.name) » ?",
                        text: (count == 1 ? "Son pack revient" : "Ses \(count) packs reviennent") + " à la racine de l'audiothèque. Aucun pack n'est supprimé.",
                        action: ("Supprimer le dossier", { run() }))
    }
}
