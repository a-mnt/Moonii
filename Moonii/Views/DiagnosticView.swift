import MooniiCore
import SwiftUI

/// Test de la connexion avec la boîte : lecture seule.
struct DiagnosticView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let box: Box
    @State private var control = TransferControl()
    @State private var progress = TestProgress()
    @State private var report: BoxTest.Report?
    @State private var problem: String?
    @State private var copied = false

    private func start() {
        control = TransferControl()
        progress = TestProgress()
        report = nil
        problem = nil
        copied = false
        model.test(box, control: control, progress: progress) { result in
            switch result {
            case .success(let found): report = found
            case .failure(let error) where error is CancellationError: break
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    private var good: Bool { report?.verdict == .good }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Tester la connexion").font(.ui(20, .bold)).accessibilityAddTraits(.isHeader)
            if let report {
                VStack(alignment: .leading, spacing: 10) {
                    Label(report.title, systemImage: good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.ui(16, .bold)).foregroundStyle(good ? Palette.strong : Palette.danger)
                    if report.bytes > 0 {
                        Text("\(Format.bytes(report.bytes)) lus en \(Format.duration(report.seconds)), soit \(Format.rate(report.rate)).").foregroundStyle(Palette.muted)
                    }
                    ForEach(report.advice, id: \.self) { advice in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "arrow.right").font(.ui(11, .bold)).foregroundStyle(Palette.muted).padding(.top, 2)
                            Text(advice).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if let problem {
                Text(problem).foregroundStyle(Palette.danger).fixedSize(horizontal: false, vertical: true)
            } else {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let now = progress.get()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lecture d'une partie de la boîte…").fontWeight(.semibold)
                        Bar(value: now.fraction, height: 12)
                        Text(Format.bytes(now.bytes) + " lus").foregroundStyle(Palette.muted).monospacedDigit()
                    }
                }
            }
            Text("Ce test lit la boîte pendant moins d'une minute. Il n'y écrit rien.").font(.ui(12)).foregroundStyle(Palette.muted)
            if Machine.isPhone { Spacer(minLength: 0) }
            HStack {
                if let report {
                    Button(copied ? "Copié" : "Copier le rapport") {
                        Clipboard.copy("Moonii \(Machine.version), \(Machine.system) \(ProcessInfo.processInfo.operatingSystemVersionString)\n\(box.name)\n" + report.text)
                        copied = true
                    }
                    .buttonStyle(SoftButton(fill: .white))
                }
                Spacer()
                if report != nil || problem != nil {
                    Button("Recommencer") { start() }.buttonStyle(SoftButton(fill: .white))
                    Button("Fermer") { dismiss() }.buttonStyle(LampButton()).keyboardShortcut(.defaultAction)
                } else {
                    Button("Annuler") { dismiss() }.buttonStyle(SoftButton(fill: .white)).keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(22)
        .sheetSize(500)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .background(Palette.soft)
        .preferredColorScheme(.light)
        .task { start() }
        .onDisappear { control.cancel() }
    }
}
