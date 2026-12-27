import AppKit
import SwiftUI

@main
struct MooniiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("Moonii", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1020, minHeight: 740)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Paramètres…") { model.route = .settings }.keyboardShortcut(",")
            }
            CommandGroup(after: .appInfo) {
                Button("Rechercher les mises à jour…") { Task { await Updater.shared.check() } }.disabled(Updater.shared.checking)
            }
            CommandGroup(replacing: .newItem) {
                Button("Importer un pack…") { model.choosingPack = model.selectedBox }
                    .keyboardShortcut("i")
                    .disabled(model.selectedBox == nil)
                Button("Pack depuis un podcast") { model.route = .podcast }.keyboardShortcut("1")
                Button("Pack depuis mes MP3") { model.route = .mp3 }.keyboardShortcut("2")
                Button("Audiothèque") { model.route = .library }.keyboardShortcut("3")
                Button("Créations") { model.route = .creations }.keyboardShortcut("4")
                Button("Transferts") { model.route = .transfers }.keyboardShortcut("5")
            }
            CommandMenu("Boîte") {
                Button("Rechercher les boîtes branchées") { model.scan() }.keyboardShortcut("r")
                Button("Éjecter") { if let box = model.selectedBox { model.eject(box) } }
                    .keyboardShortcut("e")
                    .disabled(model.selectedBox == nil)
                Divider()
                Button("Télécharger les titres officiels") { model.refreshCatalog() }
                Button("Afficher les sauvegardes de listes") { NSWorkspace.shared.open(Storage.backups) }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var running: [TransferJob] { [AppModel.shared.queue.running, AppModel.shared.creations.running].compactMap { $0 } }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { running.isEmpty }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.shared.saveDrafts()
        guard !running.isEmpty else { return .terminateNow }
        var texts: [String] = []
        if let job = AppModel.shared.creations.running { texts.append("La création de « \(job.title) » sera perdue.") }
        if let job = AppModel.shared.queue.running {
            texts.append("« \(job.title) » ne sera pas sur la boîte. Les histoires déjà présentes ne risquent rien.")
        }
        let alert = NSAlert()
        alert.messageText = running.count > 1 ? "Une création et un transfert sont en cours"
            : AppModel.shared.queue.running == nil ? "Une création est en cours" : "Un transfert est en cours"
        alert.informativeText = "Si vous quittez maintenant :\n" + texts.joined(separator: "\n")
        alert.addButton(withTitle: "Continuer")
        alert.addButton(withTitle: "Quitter")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        running.forEach { $0.control.cancel() }
        // Laisse aux travaux le temps d'effacer leurs dossiers provisoires.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
