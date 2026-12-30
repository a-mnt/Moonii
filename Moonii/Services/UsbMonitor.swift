#if canImport(AppKit)
import Foundation
import IOKit
import MooniiCore
import Observation

/// Repère une boîte branchée en USB dont macOS n'arrive pas à ouvrir le disque. Lecture seule.
@MainActor @Observable
final class UsbMonitor {
    static let shared = UsbMonitor()
    struct Trouble: Equatable { let box: UsbBox, verdict: UsbHealth.Verdict }
    private(set) var trouble: Trouble?
    @ObservationIgnored private var health: [UsbBox: UsbHealth] = [.lunii: UsbHealth(), .flam: UsbHealth()]

    /// Une coupure peut ne durer qu'un instant : un regard par seconde.
    func watch(_ model: AppModel) async {
        while !Task.isCancelled {
            let seen = Self.plugged(), time = ProcessInfo.processInfo.systemUptime
            var found: Trouble?
            for box in [UsbBox.lunii, .flam] {
                // Un disque présent, même illisible, a déjà sa propre explication.
                let mounted = model.boxes.contains { $0.kind == (box == .flam ? .flam : .lunii) || ($0.device == nil && $0.url.lastPathComponent.uppercased().hasPrefix(box.rawValue.uppercased())) }
                health[box]?.observe(seen[box] ?? [], mounted: mounted, at: time)
                if let verdict = health[box]?.verdict, verdict != .fine { found = Trouble(box: box, verdict: verdict) }
            }
            if trouble != found { trouble = found }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private static func plugged() -> [UsbBox: Set<UInt64>] {
        var iterator: io_iterator_t = 0, found: [UsbBox: Set<UInt64>] = [:]
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return found }
            defer { IOObjectRelease(service) }
            func number(_ key: String) -> Int {
                (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? 0
            }
            guard let box = UsbBox(vendor: number("idVendor"), product: number("idProduct")) else { continue }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &id)
            found[box, default: []].insert(id)
        }
    }
}

extension UsbMonitor.Trouble {
    var title: String {
        verdict == .unstable ? "\(box.rawValue) détectée, mais la liaison USB est instable" : "\(box.rawValue) branchée, mais son disque ne s'ouvre pas"
    }
    var short: String { verdict == .unstable ? "\(box.rawValue) instable" : "\(box.rawValue) sans disque" }
    var text: String {
        (verdict == .unstable ? "Le Mac voit la boîte, puis la perd avant d'avoir pu lire ses histoires." : "Le Mac voit la boîte en USB, mais aucun disque n'apparaît.")
            + """


            À essayer dans l'ordre :
            1. Débranchez-la, éteignez-la, rallumez-la, puis rebranchez-la.
            2. Changez de prise, sans adaptateur, avec un câble court.
            3. Débranchez le chargeur et les autres appareils du Mac.
            4. Passez par un hub USB 2.0 : il renforce la liaison.

            Si rien n'y fait, essayez Moonii sur un iPhone ou un iPad. N'acceptez pas de réparer ou d'effacer le disque.
            """
    }
}
#endif
