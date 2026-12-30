import SwiftUI

/// GC6 of the NVIDIA GPU, in the Mux Switch tab: the state, what is missing, and the change in an EFI. Nothing is changed before it is listed.
struct GC6Box: View {
    @ObservedObject private var mux = MuxSwitch.shared
    @ObservedObject private var lang = BarPrefs.shared
    @AppStorage("signer") private var signer = ""
    @State private var facts = GC6Facts(args: currentArgs())
    @State private var owner: String?
    @State private var ready = false
    @State private var folder: EFIFolder?
    @State private var plan: GC6Plan?
    @State private var note = Loc("")
    @State private var failed = false
    @State private var busy = false
    @State private var askKexts = false
    @State private var askEFI = false
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        let needs = ready ? gc6Needs(facts) : [], l = gc6Line(facts), old = gc6Old(facts.args)
        GroupBox(L("GC6 da NVIDIA (beta)", "NVIDIA GC6 (beta)")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: l.status.icon).font(.title2).foregroundStyle(l.status.color)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(l.title.shown).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                        ForEach(Array(l.detail.enumerated()), id: \.offset) { _, d in grey(d.shown) } }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) } else if l.retry { Button(L("Tentar de novo…", "Try again…"), action: retry) }
                }
                grey(L("A placa NVIDIA dorme quando nada a usa, e desliga se o notebook permitir. Beta, testado em dois notebooks: experimente antes por um pendrive.",
                       "The NVIDIA GPU sleeps when nothing uses it, and powers off if the laptop allows it. Beta, tested on two laptops: try it from a USB stick first."))
                ForEach(Array(needs.enumerated()), id: \.offset) { _, n in need(n) }
                if ready && facts.status == nil && !needs.contains(.noGPU) { info(L("Só depois de ligado uma vez dá para saber se este notebook permite desligar a placa.", "Only after it was on once can the app tell if this laptop allows the GPU to power off.")) }
                if !old.isEmpty { warn(L("Boot-args antigos, que o nvrmgc6 dispensa: ", "Older boot arguments, not needed with nvrmgc6: ") + old.joined(separator: " ") + L(". Ligar o GC6 os tira da EFI escolhida.", ". Turning GC6 on takes them out of the EFI you choose.")) }
                if let o = owner { warn(L("Outro driver já corta a energia desta placa (\(o)). O da NVIDIA usa esse caminho.", "Another driver already switches this GPU's power (\(o)). The NVIDIA one goes through it.")) }
                if ready && !needs.contains(.noGPU) { Divider(); efi(gc6CanTurnOn(needs)) }
                if !note.shown.isEmpty { Label(note.shown, systemImage: (failed ? Status.failure : .ok).icon).foregroundStyle((failed ? Status.failure : .ok).color).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: mux.busy) {   // again after the kexts were replaced
            let r = await Task.detached { (readGC6Facts(), gc6Owner()) }.value
            facts = r.0; owner = r.1; ready = true }
        .onReceive(tick) { _ in let s = readGC6(), n = gc6Starts(); if s != facts.status { facts.status = s }; if n != facts.starts { facts.starts = n } }
        .confirmationDialog(L("Trocar duas kexts do NullMoth?", "Replace two of NullMoth's kexts?"), isPresented: $askKexts) { Button(L("Trocar", "Replace")) { mux.kexts(true, signer: signer, newerThan: "0.3.0") } } message: {
            Text(L("São as mesmas do Mux Switch, com o GC6. As de agora ficam guardadas. Vale depois de reiniciar.", "They are the ones of the Mux Switch, with GC6. The present ones are kept. It takes effect after a restart.")) }
    }

    @ViewBuilder private func efi(_ canTurnOn: Bool) -> some View {
        HStack {
            Text(folder.map { $0.oc.path } ?? L("Escolha o pendrive, ou uma cópia da EFI, para ligar ou desligar.", "Choose the USB stick, or a copy of the EFI, to turn it on or off.")).lineLimit(2).truncationMode(.middle).foregroundStyle(folder == nil ? .secondary : .primary)
            Spacer(); Button(L("Escolher…", "Choose…"), action: choose) }
        if let f = folder, let p = plan {
            Text(p.on ? L("O GC6 está desligado nesta EFI. Para ligar:", "GC6 is off in this EFI. To turn it on:") : L("O GC6 está ligado nesta EFI. Para desligar:", "GC6 is on in this EFI. To turn it off:")).bold()
            ForEach(Array(p.changes.enumerated()), id: \.offset) { _, c in Text("• " + c.shown).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(p.warnings.enumerated()), id: \.offset) { _, c in warn(c.shown) }
            HStack {
                grey(L("O config.plist de antes fica guardado ao lado. A EFI do disco interno nunca é alterada: depois de um bom teste, copie você mesmo.",
                       "The earlier config.plist is kept beside it. The internal disk's EFI is never changed: after a good test, copy it there yourself."))
                Spacer()
                Button(p.on ? L("Ligar nesta EFI…", "Turn on in this EFI…") : L("Desligar nesta EFI…", "Turn off in this EFI…")) { askEFI = true }.disabled(p.changes.isEmpty || p.on && !canTurnOn) }
            .confirmationDialog(L("Mudar a EFI em \(f.oc.path)?", "Change the EFI in \(f.oc.path)?"), isPresented: $askEFI) { Button(p.on ? L("Ligar", "Turn on") : L("Desligar", "Turn off")) { change(f, p) } }
        }
    }
    @ViewBuilder private func need(_ n: GC6Need) -> some View {
        switch n {
        case .noGPU: warn(L("Só para notebook com placa NVIDIA.", "Only for a laptop with an NVIDIA GPU."))
        case .kexts: HStack { warn(L("Falta o driver NVRM com GC6. O oficial do NullMoth não tem.", "The NVRM driver with GC6 is missing. NullMoth's official one does not have it.")); Spacer(); Button(L("Instalar…", "Install…")) { askKexts = true }.disabled(mux.busy) }
        case .oldDriver: warn(L("Falta o driver XeGfx 0.3.1 ou mais novo: atualize na aba Instalar.", "XeGfx driver 0.3.1 or newer is missing: update it in the Install tab."))
        case .nvidiaOff: warn(L("O driver da NVIDIA está desligado nesta partida (-nvoff).", "The NVIDIA driver is off in this start (-nvoff)."))
        case .restart: warn(L("O driver da NVIDIA em uso ainda é o de antes: reinicie.", "The NVIDIA driver in use is still the earlier one: restart."))
        case .key: HStack { info(L("Falta o boot-arg nvrmgc6=1 na EFI, e reiniciar.", "The boot argument nvrmgc6=1 is missing in the EFI, and then a restart.")); Spacer()
            Button(L("Copiar", "Copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("nvrmgc6=1", forType: .string) } }
        }
    }
    private func grey(_ s: String) -> some View { Text(s).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    private func warn(_ s: String) -> some View { Label(s, systemImage: Status.warning.icon).foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true) }
    private func info(_ s: String) -> some View { Label(s, systemImage: Status.info.icon).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true) }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.directoryURL = URL(fileURLWithPath: "/Volumes")
        p.message = L("Escolha o pendrive, ou a pasta EFI dele", "Choose the USB stick, or its EFI folder")
        guard p.runModal() == .OK, let u = p.url else { return }
        note = Loc(""); folder = nil; plan = nil
        do { folder = try EFIFolder(u); try look() } catch { fail(error) } }
    private func look() throws { plan = try folder.map { try $0.planGC6(on: !$0.gc6) } }
    private func change(_ f: EFIFolder, _ p: GC6Plan) {
        do {
            try f.applyGC6(p); failed = false
            note = p.on ? Loc("Ligado nesta EFI. Reinicie por ela.", "Turned on in this EFI. Restart from it.") : Loc("Desligado nesta EFI. Vale depois de reiniciar.", "Turned off in this EFI. It takes effect after a restart.")
            try look() } catch { fail(error) } }
    private func retry() {
        let prompt = L("O XeGfx Setup vai permitir o GC6 na próxima partida.", "XeGfx Setup will allow GC6 at the next start."); busy = true
        Task { @MainActor in
            do { _ = try await Task.detached { try asRoot(gc6RetryScript, prompt: prompt) }.value; note = Loc("Pronto. A próxima partida tenta de novo.", "Done. The next start tries it again."); failed = false } catch { fail(error) }
            facts.starts = gc6Starts(); busy = false } }
    private func fail(_ e: Error) { note = (e as? EFIError)?.text ?? Loc(e.localizedDescription); failed = true }
}
