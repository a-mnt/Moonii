#if canImport(AppKit)
import AppKit
#endif
import MooniiCore
import SwiftUI

@main
struct MooniiApp: App {
    @State private var model = AppModel.shared
    #if canImport(AppKit)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Moonii", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1020, minHeight: 740)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)
        .commands { MooniiCommands(model: model) }
    }
    #else
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.light)
                .onOpenURL { url in if let file = Panels.received(url) { model.openFiles([file]) } }
        }
        .commands { MooniiCommands(model: model) }
        .onChange(of: phase) { _, now in
            switch now {
            case .active:
                Awake.renew()
                model.scan()
            case .background: model.saveDrafts() // iPadOS peut fermer Moonii sans prévenir
            default: break
            }
        }
    }
    #endif
}

/// Menus, et raccourcis pour un iPad avec clavier.
struct MooniiCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Paramètres…") { model.route = .settings }.keyboardShortcut(",")
        }
        #if canImport(AppKit)
        CommandGroup(after: .appInfo) {
            Button("Rechercher les mises à jour…") { Task { await Updater.shared.check() } }.disabled(Updater.shared.checking)
        }
        #endif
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
            Button(Machine.isTouch ? "Débrancher" : "Éjecter") { if let box = model.selectedBox { model.eject(box) } }
                .keyboardShortcut("e")
                .disabled(model.selectedBox == nil)
            Divider()
            Button("Sauvegarder toute la boîte…") { if let box = model.selectedBox { model.backupBox(box) } }.disabled(model.selectedBox?.device == nil)
            Button("Tester la connexion…") { if let box = model.selectedBox { model.startTest(box) } }.disabled(model.selectedBox == nil)
            Divider()
            Button("Télécharger les titres officiels") { model.refreshCatalog() }
            #if canImport(AppKit)
            Button("Afficher les sauvegardes de listes") { NSWorkspace.shared.open(Storage.backups) }
            #endif
        }
    }
}

#if canImport(AppKit)
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var running: [TransferJob] { [AppModel.shared.queue.running, AppModel.shared.creations.running].compactMap { $0 } }

    /// Packs ouverts depuis le Finder ou déposés sur l'icône.
    func application(_ application: NSApplication, open urls: [URL]) { AppModel.shared.openFiles(urls.filter(\.isFileURL)) }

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
#endif
