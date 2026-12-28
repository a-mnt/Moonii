import MooniiCore
import SwiftUI

/// Page des créations ou des transferts, selon la file affichée.
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    let queue: TransferQueue
    private var creating: Bool { queue.kind == .creation }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: creating ? "Créations" : "Transferts", subtitle: summary,
                       symbol: creating ? "wand.and.stars" : "arrow.down.to.line") {
                if creating {
                    link("Depuis un podcast", "dot.radiowaves.left.and.right", .podcast)
                    link("Depuis mes MP3", "music.note", .mp3)
                } else {
                    link("Audiothèque", "books.vertical", .library)
                }
            }
            ScrollView {
                VStack(spacing: 14) {
                    if let job = queue.running { RunningCard(job: job, kind: queue.kind) }
                    if queue.jobs.isEmpty {
                        VStack(spacing: 8) {
                            Text(creating ? "Aucune création" : "Aucun transfert").font(.ui(20, .bold))
                            Text(creating ? "Créez un pack depuis un podcast ou vos MP3 : sa fabrication s'affichera ici."
                                : "Choisissez un pack dans l'audiothèque et envoyez-le vers votre boîte : sa copie s'affichera ici.").foregroundStyle(Palette.muted)
                        }
                        .padding(40)
                        .frame(maxWidth: .infinity)
                        .card()
                    }
                    if !queue.waiting.isEmpty { group("Ensuite", queue.waiting) }
                    if !queue.finished.isEmpty { group("Terminés", queue.finished, clear: true) }
                }
            }
        }
    }

    /// Bouton jaune vers une autre page.
    private func link(_ title: String, _ symbol: String, _ route: Route) -> some View {
        Button { model.route = route } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                Text(title)
            }
        }
        .buttonStyle(LampButton())
    }

    private var summary: String {
        let waiting = queue.waiting.count
        if queue.running == nil { return creating ? "Aucune création en cours" : "Aucun transfert en cours" }
        return waiting == 0 ? "1 en cours" : "1 en cours, \(waiting) en attente"
    }

    private func group(_ title: String, _ jobs: [TransferJob], clear: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).fontWeight(.semibold)
                Spacer()
                if clear { Button("Tout retirer") { model.discard(queue.finished, from: queue) }.buttonStyle(SoftButton()) }
            }
            ForEach(jobs) { JobLine(job: $0, queue: queue) }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct RunningCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.slim) private var slim
    let job: TransferJob
    let kind: JobKind
    /// Lue une seule fois : la carte se redessine quatre fois par seconde.
    @State private var cover: PlatformImage?
    /// La copie va vers une Lunii, ou en vient.
    private var lunii: Bool {
        if case .box(_, let name) = job.target { return name.hasPrefix("Lunii") }
        if case .box(let serial, _) = job.source { return model.boxes.first { $0.id == serial }?.kind == .lunii }
        if case .story(let serial, _) = job.source { return model.boxes.first { $0.id == serial }?.kind == .lunii }
        return false
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let s = job.monitor.snapshot()
            VStack(alignment: .leading, spacing: slim ? 18 : 22) {
                if slim { drawing(s.overall).frame(maxWidth: .infinity) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.heading).foregroundStyle(Palette.pale).lineLimit(1)
                    Text(s.paused ? "En pause" : "Reste " + s.remaining).font(.ui(38, .bold))
                    Text(s.elapsed + " écoulées depuis le début").foregroundStyle(Palette.pale)
                    if Machine.isTouch {
                        Text(kind == .creation ? "Gardez Moonii à l'écran jusqu'à la fin." : "Gardez Moonii à l'écran et la boîte branchée jusqu'à la fin.")
                            .foregroundStyle(Palette.pale).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.trailing, slim ? 0 : 320)
                // Place du dessin.
                .frame(minHeight: slim ? nil : 172)
                VStack(spacing: 8) {
                    HStack { Text("Progression totale"); Spacer(); Text("\(Int(s.overall * 100)) %") }.fontWeight(.semibold)
                    Bar(value: s.overall, height: 14)
                }
                VStack(spacing: 6) {
                    HStack { Text(s.stage).fontWeight(.semibold); Spacer(); Text("\(Int(s.fraction * 100)) %") }
                    Bar(value: s.fraction, fill: Palette.pale)
                    HStack {
                        Text([s.left, s.file].filter { !$0.isEmpty }.joined(separator: ", ")).lineLimit(1)
                        Spacer()
                        Text(s.right)
                    }
                    .foregroundStyle(Palette.pale)
                }
                Row(spacing: 22) {
                    ForEach(s.steps) { step in
                        HStack(spacing: 6) {
                            Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(step.done || step.current ? Palette.lamp : Palette.border)
                            Text(step.title).fontWeight(step.current ? .bold : .regular)
                            Text(step.time).foregroundStyle(Palette.pale)
                        }
                        .fixedSize()
                    }
                }
                HStack(spacing: 8) {
                    RoundIcon(symbol: s.paused ? "play.fill" : "pause.fill", label: s.paused ? "Reprendre" : "Pause", fill: Palette.lamp, size: 36) {
                        if s.paused { job.control.resume() } else { job.control.pause() }
                    }
                    Button("Annuler") { model.confirmCancel(job, kind) }.buttonStyle(SoftButton(fill: .white, text: Palette.danger))
                }
            }
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(slim ? 18 : 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topTrailing) {
                if !slim { drawing(s.overall).padding(.top, 24).padding(.trailing, 28) }
            }
            .background(Palette.panel)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .task(id: job.id) { cover = job.cover.flatMap(PlatformImage.init(data:)) }
    }

    @ViewBuilder
    private func drawing(_ glow: Double) -> some View {
        if kind == .creation { MakingView(glow: glow, cover: cover) } else { BoxesView(glow: glow, cover: cover, lunii: lunii) }
    }
}

private struct JobLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.slim) private var slim
    let job: TransferJob
    let queue: TransferQueue

    private var details: (text: String, bad: Bool) {
        switch job.state {
        case .waiting:
            if case .box = job.target { return (Format.bytes(job.expectedBytes) + " environ, copie d'environ " + Format.duration(job.copyEstimate), false) }
            return (Format.bytes(job.expectedBytes) + " environ", false)
        case .running: return ("En cours", false)
        case .done: return (job.summary, false)
        case .alreadyThere: return ("Cette histoire est déjà sur la boîte.", false)
        case .cancelled(let reason): return (reason, false)
        case .failed(let reason): return (reason, true)
        }
    }

    var body: some View {
        if slim {
            VStack(alignment: .leading, spacing: 8) {
                names
                FlowLayout { buttons }
            }
            .padding(.vertical, 4)
        } else {
            HStack(spacing: 14) {
                names
                buttons
            }
            .frame(minHeight: 48)
        }
    }

    private var names: some View {
        HStack(spacing: 14) {
            CoverView(image: job.cover.flatMap(PlatformImage.init(data:)), size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.heading).fontWeight(.semibold).lineLimit(slim ? 2 : 1)
                Text(details.text).foregroundStyle(details.bad ? Palette.danger : Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch job.state {
        case .alreadyThere: Button("Remplacer") { queue.retry(job, replacing: true) }.buttonStyle(SoftButton())
        case .failed, .cancelled: Button("Réessayer") { queue.retry(job) }.buttonStyle(SoftButton())
        case .done:
            if case .file(let url) = job.target {
                Button(Files.label) { Files.show(url) }.buttonStyle(SoftButton())
            }
            if let pack = model.packs.first(where: { $0.id.standardizedFileURL == job.packFile?.standardizedFileURL }), pack.editable, queue.kind == .creation {
                Button("Essayer") { model.trying = pack }.buttonStyle(SoftButton())
            }
        default: EmptyView()
        }
        if job.draft != nil, job.state != .running { Button("Reprendre") { model.resume(job) }.buttonStyle(SoftButton()) }
        if job.state != .running { Button("Retirer") { model.discard([job], from: queue) }.buttonStyle(SoftButton()) }
    }
}
