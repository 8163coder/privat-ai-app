import SwiftUI
import UniformTypeIdentifiers

/// Kode og oppgaver på AI-maskinen. En oppgave gjøres én gang på en blank maskin. Et kodeprosjekt blir liggende, og samtalen fortsetter.
struct Oppgave: Codable, Identifiable, Hashable {
    let id: String; var tekst: String; var nett: Bool; var status: String; var feil: String?; var prosjekt: Bool; var endret: Double
    var aktiv: Bool { ["ko", "starter", "kjorer", "rydder"].contains(status) }
    var statustekst: String {
        switch status {
        case "ko": "I kø"; case "starter": "Starter maskinen …"; case "kjorer": "Jobber"; case "rydder": "Henter filer …"
        case "ferdig": prosjekt ? "Klar for neste melding" : "Ferdig"; case "stoppet": "Stoppet"; case "feil": "Feilet"; default: status
        }
    }
}
struct Hend: Codable, Equatable {
    var t = ""; var x = ""; var kode: Int?; var sek: Double?; var tid: Bool?; var sti: String?; var bevis: String?
    var om: String?; var endret: Bool?; var feil: String?; var plan: [Fase]?; var sid: String?; var metode: String?; var valg: [Valgt]?; var besvart: String?; var v: String?; var mal: String?; var ok: Bool?; var stat: Stat?
    struct Stat: Codable, Equatable { var brukt: Int?; var vindu: Int?; var fart: Double?; var tenk: String?; var plan: Bool? }
    struct Fase: Codable, Equatable { let navn: String; let steg: [Steg] }
    struct Steg: Codable, Equatable { let x: String; let s: String }
    struct Valgt: Codable, Equatable { let x: String; let om: String }
}
struct Oppgavefil: Codable, Identifiable, Hashable { let id: String; let slag: String; let navn: String; let n: Int }
struct FullOppgave: Codable { let tekst: String; let nett: Bool; let status: String; let feil: String?; let prosjekt: Bool; let endret: Double; let aktiv: Bool; let hendelser: [Hend]; let filer: [Oppgavefil] }
struct Maskin: Codable { let klar: Bool; let vpn: String }
struct NyId: Codable { let id: String }
struct SiSvar: Codable { let startet: Bool? }

@MainActor @Observable final class Oppdrag {
    var stat: Hend.Stat?; var sistNytt = Date.now
    var o: Oppgave; var hend: [Hend] = []; var filer: [Oppgavefil] = []; var feil: String?; var utkast = ""; var vedlegg: [URL] = []; var sender = false; var bilder: [String: Data] = [:]
    private var jobb: Task<Void, Never>?
    private let t: Tilstand
    init(_ t: Tilstand, _ o: Oppgave) { self.t = t; self.o = o }
    var ro: Bool { o.prosjekt && ["ferdig", "stoppet", "feil"].contains(o.status) }

    #if DEBUG
    var prove = false
    #endif
    func start() {
        #if DEBUG
        if prove { return }
        #endif
        guard jobb == nil else { return }; jobb = Task { [weak self] in await self?.folg(); self?.jobb = nil } }
    func lukk() { jobb?.cancel(); jobb = nil }
    private func folg() async {
        var forsok = 0
        while !Task.isCancelled {
            do {
                let f: FullOppgave = try await t.api.kall("GET", "/oppgaver/\(o.id)")
                o.status = f.status; o.feil = f.feil; o.tekst = f.tekst; o.nett = f.nett; o.prosjekt = f.prosjekt; filer = f.filer
                if !f.aktiv { hend = f.hendelser; feil = nil; await hentBilder(); await t.oppdaterOppgaver(); return }
                hend = []
                for try await d in t.api.raa("/oppgaver/\(o.id)/strom") {
                    forsok = 0; feil = nil; ta(d)
                }
            } catch let e as APIFeil where e.kode == 401 { t.vis(e); return }
            catch is CancellationError { return }
            catch { forsok += 1; if forsok > 30 { feil = error.localizedDescription; return } }
            try? await Task.sleep(for: .milliseconds(700 * max(1, min(forsok, 5))))
        }
    }
    func ta(_ d: [String: Any]) {
        guard let i = d["i"] as? Int else {
            if let s = d["status"] as? String { o.status = s }
            if let v = d["stat"] as? [String: Any], let j = try? JSONSerialization.data(withJSONObject: v) { stat = try? JSONDecoder().decode(Hend.Stat.self, from: j) }
            o.feil = d["feil"] as? String; return
        }
        guard i >= 0, i <= hend.count else { return }
        if i == hend.count { hend.append(Hend()) }
        hend[i].x += d["d"] as? String ?? ""; sistNytt = .now
        if let v = d["v"] as? String { hend[i].v = v }
        if let v = d["mal"] as? String { hend[i].mal = v }
        if let v = d["ok"] as? Bool { hend[i].ok = v }
        if let v = d["t"] as? String { hend[i].t = v }
        if let v = d["kode"] as? Int { hend[i].kode = v }
        if let v = d["sek"] as? Double { hend[i].sek = v }
        if let v = d["tid"] as? Bool { hend[i].tid = v }
        if let v = d["sti"] as? String { hend[i].sti = v }
        if let v = d["bevis"] as? String { hend[i].bevis = v }
        if let v = d["om"] as? String { hend[i].om = v }
        if let v = d["endret"] as? Bool { hend[i].endret = v }
        if let v = d["feil"] as? String { hend[i].feil = v }
        if let v = d["sid"] as? String { hend[i].sid = v }
        if let v = d["metode"] as? String { hend[i].metode = v }
        if let v = d["besvart"] as? String { hend[i].besvart = v }
        if let v = d["plan"], let j = try? JSONSerialization.data(withJSONObject: v) { hend[i].plan = try? JSONDecoder().decode([Hend.Fase].self, from: j) }
        if let v = d["valg"], let j = try? JSONSerialization.data(withJSONObject: v) { hend[i].valg = try? JSONDecoder().decode([Hend.Valgt].self, from: j) }
    }
    private func hentBilder() async {
        bilder = [:]
        for f in filer.filter({ $0.slag == "ut" && $0.n < 8_000_000 && ["png", "jpg", "jpeg"].contains(($0.navn as NSString).pathExtension.lowercased()) }).prefix(6) {
            if let d = try? await t.api.hentFil(o.id, f.id) { bilder[f.id] = d }
        }
    }
    func send() async {
        let tekst = utkast.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sender, !tekst.isEmpty || !vedlegg.isEmpty else { return }
        sender = true; defer { sender = false }; feil = nil
        do {
            while let u = vedlegg.first { try await t.api.sendFil(o.id, u); vedlegg.removeFirst() }
            let s: SiSvar = try await t.api.kall("POST", "/oppgaver/\(o.id)/si", ["tekst": tekst.isEmpty ? "Se på filene jeg la ved." : tekst])
            utkast = ""
            if s.startet == true { o.status = "ko"; lukk(); start() }
        } catch { vis(error) }
    }
    /// Hva den gjør akkurat nå, som i statuslinjen til omp.
    func gjor(_ naa: Date) -> String {
        if o.status != "kjorer" { return o.statustekst }; if venter { return "Venter på svar fra deg" }
        guard let h = hend.last else { return "Leser meldingen" }
        switch h.t {
        case "bruker": return "Leser meldingen"
        case "tanke", "tekst": return naa.timeIntervalSince(sistNytt) > 1.5 ? "Skriver kode eller kommando" : h.t == "tanke" ? "Tenker" : "Svarer"
        case "ut" where h.kode == nil: return "Kjører kommandoen"
        case "steg" where h.ok == false: return "Jobber"
        default: return "Leser resultatet"
        }
    }
    var venter: Bool { o.aktiv && hend.contains { $0.t == "sporsmal" && $0.besvart == nil } }
    func svar(_ h: Hend, _ d: [String: Any]) async { do { _ = try await t.api.kall("POST", "/oppgaver/\(o.id)/svar", d.merging(["sid": h.sid ?? ""]) { a, _ in a }, som: Tomt.self) } catch { vis(error) } }
    func stopp() async { do { _ = try await t.api.kall("POST", "/oppgaver/\(o.id)/stopp", som: Tomt.self) } catch { vis(error) } }
    private func vis(_ e: Error) { if e is CancellationError { return }; if (e as? APIFeil)?.kode == 401 { t.vis(e) } else { feil = e.localizedDescription } }
}

struct NyOppgaveView: View {
    @Environment(Tilstand.self) private var t
    let prosjekt: Bool; let laget: (Oppgave) -> Void
    @State private var tekst = ""; @State private var filer: [URL] = []; @State private var nett = false; @State private var timer = 1
    @State private var maskin: Maskin?; @State private var feil: String?; @State private var starter = false; @State private var velger = false
    private var nettinfo: String {
        if !filer.isEmpty { return "Sperret, fordi du har lagt ved filer. Filer kan avsløre hvem du er." }
        switch maskin?.vpn { case "ok": return prosjekt ? "Alt går gjennom VPN. Da kan du aldri legge filer inn i dette prosjektet." : "Alt går gjennom VPN. Da kan du ikke legge ved filer."
        case "nede": return "VPN er nede akkurat nå, så nettet er stengt."; default: return "VPN er ikke satt opp ennå, så nettet er stengt." }
    }
    @State private var vern = false
    private static let tips = ["Start med /plan, så får du godkjenne planen først.", "Skriv til den mens den jobber. Den får det med seg.", "/compact korter ned en lang samtale.", "Lukk appen når du vil. Den jobber videre."]
    @State private var tips = Self.tips.randomElement()!
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Velkomst(overskrift: Text("omp \(Text("◒ Muse Glimmer").foregroundStyle(Omp.lilla)) \(Text(maskin?.vpn == "ok" ? "· vpn på" : maskin?.vpn == "nede" ? "· vpn nede" : "· uten nett").foregroundStyle(maskin?.vpn == "ok" ? Omp.gronn : Omp.svak))"), under: "Tips: " + tips)
                Boks(tittel: Text(prosjekt ? "Hva skal vi bygge?" : "Hva skal AI-en gjøre?").foregroundStyle(Omp.blaa)) {
                    TextField(prosjekt ? "Lag en nettside der jeg kan føre utgifter, med mørk modus og søk." : "Finn ut hvilke servere denne appen snakker med.", text: $tekst, axis: .vertical).lineLimit(5...14).font(.body.monospaced())
                }
                Text(prosjekt ? "Prosjektet blir liggende på AI-ens egen maskin. Den koder, tester og lagrer selv, også når telefonen er av." : "Den jobber på en blank maskin som slettes etterpå.").foregroundStyle(Omp.svak)
                Boks(tittel: Text("Filer").foregroundStyle(Omp.svak)) {
                    ForEach(filer, id: \.self) { u in HStack { Text(u.lastPathComponent).foregroundStyle(Omp.gul).lineLimit(1); Spacer(); Button("Fjern", systemImage: "xmark") { filer.removeAll { $0 == u } }.labelStyle(.iconOnly) } }
                    Button { velger = true } label: { Text("+ Legg ved filer").frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(nett ? Omp.svak : Omp.blaa).disabled(nett)
                }
                Button { nett.toggle() } label: {
                    HStack(alignment: .top, spacing: 10) { Text(nett ? "[x]" : "[ ]").foregroundStyle(nett ? Omp.gronn : Omp.svak); VStack(alignment: .leading, spacing: 3) { Text("La den bruke internett"); Text(nettinfo).foregroundStyle(Omp.svak).multilineTextAlignment(.leading) } }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.plain).disabled(!filer.isEmpty || maskin?.vpn != "ok").accessibilityAddTraits(nett ? .isSelected : [])
                HStack { Text("Høyeste tid"); Spacer(); Menu { Picker("Høyeste tid", selection: $timer) { Text("1 time").tag(1); Text("3 timer").tag(3); Text("8 timer").tag(8); Text("Hele døgnet").tag(24) } } label: { Text((timer == 1 ? "1 time" : timer == 24 ? "Hele døgnet" : "\(timer) timer") + " ▾").foregroundStyle(Omp.blaa).frame(minHeight: 44) } }
                if let feil { Text(feil).foregroundStyle(Omp.rod) }
                Button { Task { await start() } } label: { HStack { if starter { ProgressView() }; Text(starter ? "Starter …" : prosjekt ? "Start prosjektet" : "Start oppgaven") } }.buttonStyle(Ompknapp())
                    .disabled(starter || tekst.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.font(.footnote).padding().frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .ompside().scrollDismissesKeyboard(.interactively)
        .onChange(of: nett) { _, paa in if paa { Task { let l: [String]? = try? await t.api.kall("GET", "/vernord"); if l?.isEmpty != false { nett = false; vern = true } } } }
        .sheet(isPresented: $vern) { NavigationStack { VernordView() } }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationTitle(prosjekt ? "Nytt prosjekt" : "Ny oppgave")
        .task {
            #if DEBUG
            if t.prove { return }
            #endif
            maskin = try? await t.api.kall("GET", "/maskin"); if maskin?.klar == false { feil = "AI-maskinen er ikke tilgjengelig akkurat nå." } }
        .fileImporter(isPresented: $velger, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in if case .success(let u) = r { filer += u.filter { !filer.contains($0) }; filer = Array(filer.prefix(20)); nett = false } }
    }
    private func start() async {
        starter = true; feil = nil; defer { starter = false }; var id: String?
        do {
            let n: NyId = try await t.api.kall("POST", "/oppgaver", ["tekst": tekst, "nett": nett, "timer": timer, "prosjekt": prosjekt]); id = n.id
            for u in filer { try await t.api.sendFil(n.id, u) }
            _ = try await t.api.kall("POST", "/oppgaver/\(n.id)/start", som: Tomt.self)
            await t.oppdaterOppgaver()
            laget(Oppgave(id: n.id, tekst: tekst, nett: nett, status: "ko", feil: nil, prosjekt: prosjekt, endret: Date().timeIntervalSince1970))
        } catch {
            if let id { _ = try? await t.api.kall("DELETE", "/oppgaver/\(id)", som: Tomt.self) }
            if (error as? APIFeil)?.kode == 401 { t.vis(error) } else { feil = error.localizedDescription }
        }
    }
}

struct OppdragView: View {
    @Environment(\.scenePhase) private var fase
    @Environment(Tilstand.self) private var t
    @State private var c: Oppdrag
    @AppStorage("tenking") private var tenking = true
    @State private var velger = false; @State private var stoppe = false; @State private var delt: Delt?
    init(_ t: Tilstand, _ o: Oppgave) { _c = State(initialValue: Oppdrag(t, o)) }
    #if DEBUG
    /// Oppdiktet prosjekt, så byggejobben kan ta bilde av visningen uten server.
    init(prove t: Tilstand) {
        let o = try! JSONDecoder().decode(Oppgave.self, from: Data(#"{"id":"prove","tekst":"Bygg en side for utgifter","nett":false,"timer":1,"status":"kjorer","prosjekt":true,"endret":0}"#.utf8)), c = Oppdrag(t, o); c.prove = true
        c.stat = Hend.Stat(brukt: 12400, vindu: 86000, fart: 41, tenk: "high")
        c.hend = [Hend(t: "tanke", x: "Brukeren vil ha en enkel side. Den må huske data, så jeg bruker localStorage."), Hend(t: "steg", x: "", v: "read", mal: "index.html", ok: true), Hend(t: "tekst", x: "Jeg retter summen i **index.html**."),
            Hend(t: "fil", x: " 12 const L = hent();\n-13 let sum = L.map(x => x.belop);\n+13 let sum = L.map(x => Number(x.belop));", sti: "index.html", endret: true),
            Hend(t: "kommando", x: "python3 test.py --alle", om: "Tester siden"), Hend(t: "ut", x: "3 bestått, 1 feilet", kode: 1, sek: 1.3),
            Hend(t: "plan", plan: [.init(navn: "Bygg", steg: [.init(x: "Lag siden", s: "completed"), .init(x: "Test siden", s: "in_progress")])]), Hend(t: "tanke", x: "Én test feiler fortsatt. Jeg ser på hvorfor summen blir feil.")]
        _c = State(initialValue: c)
    }
    #endif
    struct Delt: Identifiable { let id = UUID(); let url: URL }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HendView(h: Hend(t: "bruker", x: c.o.tekst), siste: false)
                let inn = c.filer.filter { $0.slag != "ut" }
                if !inn.isEmpty { Text("Filer: " + inn.map(\.navn).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(c.hend.enumerated()), id: \.offset) { i, h in if h.t == "tanke", !tenking { EmptyView() } else if h.t == "sporsmal", h.besvart == nil, c.o.aktiv { SporsmalView(h: h) { d in await c.svar(h, d) } } else { HendView(h: h, siste: c.o.aktiv && i == c.hend.count - 1) } }
                if let f = c.o.feil ?? c.feil { Label(f, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red) }
                if !c.o.aktiv { utfiler }
            }.padding().frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .background(Omp.bunn).foregroundStyle(Omp.tekst).fontDesign(.monospaced).font(.footnote).environment(\.colorScheme, .dark)
        .defaultScrollAnchor(.bottom).scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { if c.ro || c.o.aktiv && c.o.status != "rydder" { felt } }
        .navigationTitle(String(c.o.tekst.prefix { $0 != "\n" }.prefix(60)))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            Button(tenking ? "Skjul tenkingen" : "Vis tenkingen", systemImage: tenking ? "brain.fill" : "brain") { tenking.toggle() }
            if c.o.aktiv && c.o.status != "rydder" { Button("Stopp", systemImage: "stop.circle") { stoppe = true } }
        }
        .confirmationDialog("Stoppe arbeidet?", isPresented: $stoppe, titleVisibility: .visible) { Button("Stopp", role: .destructive) { Task { await c.stopp() } } } message: { Text(c.o.prosjekt ? "Koden blir liggende, og du kan fortsette etterpå." : "Filer den alt har laget, blir hentet. Så nullstilles maskinen.") }
        .fileImporter(isPresented: $velger, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in if case .success(let u) = r { c.vedlegg = Array((c.vedlegg + u).prefix(20)) } }
        #if os(iOS)
        .sheet(item: $delt) { d in Deling(url: d.url).onDisappear { try? FileManager.default.removeItem(at: d.url.deletingLastPathComponent()) } }
        #endif
        .onAppear { c.start() }.onDisappear { c.lukk() }
        .onChange(of: fase) { _, f in if f == .active { c.start() } }
    }
    @ViewBuilder private var utfiler: some View {
        let ut = c.filer.filter { $0.slag == "ut" }
        if !ut.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(c.o.prosjekt ? "Filer i prosjektet nå" : "Filer den laget").bold()
                #if os(iOS)
                ForEach(ut) { f in if let d = c.bilder[f.id], let b = UIImage(data: d) { Image(uiImage: b).resizable().scaledToFit().frame(maxHeight: 420).clipShape(.rect(cornerRadius: 10)).accessibilityLabel(f.navn) } }
                #endif
                ForEach(ut) { f in
                    HStack { Text(f.navn).lineLimit(1); Text(ByteCountFormatter.string(fromByteCount: Int64(f.n), countStyle: .file)).font(.caption).foregroundStyle(.secondary); Spacer(); Button("Hent", systemImage: "square.and.arrow.up") { Task { await hent(f) } }.labelStyle(.iconOnly) }
                }
            }.padding().overlay { RoundedRectangle(cornerRadius: 14).stroke(Omp.strek) }
        }
    }
    private func hent(_ f: Oppgavefil) async {
        do {
            let d = try await t.api.hentFil(c.o.id, f.id), m = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true)
            let u = m.appending(path: (f.navn as NSString).lastPathComponent); try d.write(to: u, options: .completeFileProtection); delt = Delt(url: u)
        } catch { c.feil = error.localizedDescription }
    }
    private var felt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Statuslinje(c: c)
            if !c.vedlegg.isEmpty { ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(c.vedlegg, id: \.self) { u in HStack(spacing: 6) { Image(systemName: "doc"); Text(u.lastPathComponent).lineLimit(1); Button { c.vedlegg.removeAll { $0 == u } } label: { Image(systemName: "xmark") }.accessibilityLabel("Fjern \(u.lastPathComponent)") }.font(.callout).padding(.horizontal, 10).padding(.vertical, 6).background(.quaternary.opacity(0.6), in: .capsule) } } } }
            HStack(alignment: .bottom, spacing: 10) {
                if c.ro && !c.o.nett { Button { velger = true } label: { Image(systemName: "plus.circle.fill").font(.system(size: 34)).symbolRenderingMode(.hierarchical) }.accessibilityLabel("Legg ved fil") }
                TextField(c.ro ? "Hva vil du ha gjort nå?" : "Si noe til den underveis", text: $c.utkast, axis: .vertical).lineLimit(1...7).padding(.horizontal, 14).padding(.vertical, 10).font(.body.monospaced()).background(Omp.flate, in: .rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).stroke(Omp.strek) }
                Button { Task { await c.send() } } label: { if c.sender { ProgressView().frame(width: 34, height: 34) } else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)) } }.accessibilityLabel("Send").disabled(c.sender || c.vedlegg.isEmpty && c.utkast.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(.horizontal).padding(.vertical, 8).frame(maxWidth: 760).frame(maxWidth: .infinity).foregroundStyle(Omp.tekst).background(Omp.bunn).environment(\.colorScheme, .dark)
    }
}

/// Fargene omp bruker i terminalen.
enum Omp {
    static func f(_ h: UInt) -> Color { Color(red: Double(h >> 16) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
    static let bunn = f(0x0B0D10), flate = f(0x141920), tekst = f(0xE5E5E7), svak = f(0x8D94A3), tanke = f(0x9CA3B0), strek = f(0x2A3038), blaa = f(0x00B4FF), gronn = f(0x00FF88), gul = f(0xDCBE73), lilla = f(0x9370FF), rod = f(0xFF5963)
}
/// Boks med tittel i rammen, som i omp.
struct Boks<Innhold: View>: View {
    let tittel: Text; var ramme = Omp.strek; var fot: Text?; @ViewBuilder let innhold: Innhold
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { innhold }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .overlay { RoundedRectangle(cornerRadius: 7).stroke(ramme) }
            .overlay(alignment: .topLeading) { tittel.lineLimit(1).padding(.horizontal, 6).background(Omp.bunn).padding(.horizontal, 10).alignmentGuide(.top) { $0.height / 2 } }
            .overlay(alignment: .bottomLeading) { (fot ?? Text("")).font(.caption).padding(.horizontal, fot == nil ? 0 : 6).background(Omp.bunn).padding(.horizontal, 10).alignmentGuide(.bottom) { $0.height / 2 } }
            .padding(.vertical, 6)
    }
}
struct Statuslinje: View {
    let c: Oppdrag
    @State private var gjor = ""; @State private var siden = Date.now
    var body: some View {
        let s = c.stat ?? c.hend.last { $0.stat != nil }?.stat, p = s?.vindu.map { Double(s?.brukt ?? 0) / Double(max($0, 1)) * 100 } ?? 0
        VStack(alignment: .leading, spacing: 5) {
            if c.o.aktiv {
                TimelineView(.periodic(from: .now, by: 0.12)) { k in
                    let n = c.gjor(k.date), t = Int(k.date.timeIntervalSince(n == gjor ? siden : k.date))
                    Text("\(String(Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")[Int(k.date.timeIntervalSinceReferenceDate / 0.12) % 10])) \(n) … \(t < 60 ? "\(max(t, 0)) s" : "\(t / 60) min \(t % 60) s")").foregroundStyle(Omp.blaa).monospacedDigit().accessibilityLabel(n)
                        .onChange(of: n, initial: true) { _, ny in if ny != gjor { gjor = ny; siden = .now } }
                }
            }
            HStack(spacing: 8) {
                Text("π").foregroundStyle(Omp.svak); Text("◒ Muse Glimmer").foregroundStyle(Omp.lilla).fixedSize()
                if s?.plan == true { Text("plan").foregroundStyle(Omp.gul) }
                Rectangle().fill(Omp.strek).frame(minWidth: 0).frame(height: 1)
                if let f = s?.fart { Text("\(Int(f)) tok/s").foregroundStyle(Omp.svak).fixedSize() }
                Text(String(format: "%.1f", p).replacingOccurrences(of: ".", with: ",") + " %").foregroundStyle(p > 75 ? Omp.gul : Omp.lilla).fixedSize().accessibilityLabel("Samtalen er \(Int(p)) prosent full")
            }
        }.font(.caption.monospaced())
    }
}
struct HendView: View {
    let h: Hend; let siste: Bool
    @State private var apen = false
    private func linjer(_ n: Int, slutt: Bool = false) -> String { let L = h.x.split(separator: "\n", omittingEmptySubsequences: false); return apen || L.count <= n ? h.x : (slutt ? L.suffix(n) : L.prefix(n)).joined(separator: "\n") }
    private var mer: Bool { h.x.split(separator: "\n", omittingEmptySubsequences: false).count > 12 }
    private var visMer: some View { Button(apen ? "Vis mindre" : "Vis alt") { apen.toggle() }.foregroundStyle(Omp.svak).buttonStyle(.plain).frame(minHeight: 30) }
    private var diff: Text {
        linjer(12).split(separator: "\n", omittingEmptySubsequences: false).enumerated().reduce(Text("")) { a, e in let l = e.element; return Text("\(a)\(Text((e.offset == 0 ? "" : "\n") + l).foregroundStyle(l.hasPrefix("+") ? Omp.gronn : l.hasPrefix("-") ? Omp.rod : Omp.tekst))") }
    }
    var body: some View {
        switch h.t {
        case "bruker": Text(h.x).textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(Omp.flate).overlay(alignment: .leading) { Rectangle().fill(Omp.lilla).frame(width: 3) }
        case "tekst": Boble(rolle: "assistant", tekst: h.x, avbrutt: false)
        case "tanke": Text(h.x).italic().foregroundStyle(Omp.tanke).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        case "steg":
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(h.feil != nil ? "✘ " : h.ok == false ? "◌ " : "✓ ").foregroundStyle(h.feil != nil ? Omp.rod : h.ok == false ? Omp.blaa : Omp.gronn))\(Text(h.v.map { $0.prefix(1).uppercased() + $0.dropFirst().replacingOccurrences(of: "_", with: " ") } ?? h.x).bold()) \(Text(h.mal ?? "").foregroundStyle(Omp.gul))")
                if let f = h.feil { Text(f).foregroundStyle(Omp.svak).padding(.leading, 16) }
            }
        case "sporsmal": Text("? Ask" + (h.besvart == "ja" ? " · besvart" : " · ikke besvart")).foregroundStyle(Omp.svak)
        case "plan":
            let alle = (h.plan ?? []).flatMap(\.steg)
            Boks(tittel: Text("\(Text("☑ Todo ").foregroundStyle(Omp.blaa))\(Text("\(alle.filter { $0.s == "completed" }.count)/\(alle.count)").foregroundStyle(Omp.svak))")) {
                ForEach(Array(alle.enumerated()), id: \.offset) { _, s in Text("\(Text(s.s == "completed" ? "☑ " : "☐ ").foregroundStyle(s.s == "completed" ? Omp.gronn : s.s == "in_progress" ? Omp.blaa : Omp.svak))\(Text(s.x).foregroundStyle(s.s == "in_progress" ? Omp.blaa : Omp.svak))") }
            }
        case "kommando":
            Boks(tittel: Text(h.om.flatMap { $0.isEmpty ? nil : $0 } ?? "Bash").foregroundStyle(Omp.tanke)) {
                Text("\(Text("$ ").foregroundStyle(Omp.gronn))\(linjer(12))").textSelection(.enabled); if mer { visMer }
            }
        case "ut":
            let feilet = (h.kode ?? 0) != 0, sek = String(format: "%.1f", h.sek ?? 0).replacingOccurrences(of: ".", with: ",")
            Boks(tittel: Text("Output"), ramme: feilet ? Omp.rod : Omp.strek, fot: Text(h.kode == nil ? (siste ? "kjører …" : "avbrutt") : "⏱\u{FE0E} \(sek) s" + (h.tid == true ? " · tidsgrense" : feilet ? " · ✘ \(h.kode ?? 0)" : "")).foregroundStyle(feilet ? Omp.rod : Omp.svak)) {
                if h.x.isEmpty { Text("(ingen utskrift)").foregroundStyle(Omp.svak) } else { Text(linjer(12, slutt: true)).foregroundStyle(Omp.tanke).textSelection(.enabled); if mer { visMer } }
            }
        case "fil":
            Boks(tittel: Text("\(Text(h.feil != nil ? "✘ " : "✎ ").foregroundStyle(h.feil != nil ? Omp.rod : Omp.blaa))\(Text(h.endret == true ? "Edit: " : "Write: ").foregroundStyle(h.feil != nil ? Omp.rod : Omp.blaa))\(Text(h.sti ?? "…").foregroundStyle(Omp.gul))"), ramme: h.feil != nil ? Omp.rod : Omp.strek) {
                if let f = h.feil { Text(f).foregroundStyle(Omp.rod) } else { Group { if h.endret == true { diff } else { Text(linjer(12)) } }.textSelection(.enabled); if mer { visMer } }
            }
        case "svar":
            VStack(alignment: .leading, spacing: 8) {
                Boble(rolle: "assistant", tekst: h.x, avbrutt: false)
                if let s = h.sek { Text("⏱\u{FE0E} " + (s < 60 ? "\(Int(s)) s" : "\(Int(s) / 60) min \(Int(s) % 60) s")).font(.caption.monospaced()).foregroundStyle(Omp.svak) }
                if let b = h.bevis, !b.isEmpty { Text(b).foregroundStyle(Omp.svak) }
            }
        default: Text(h.x).foregroundStyle(Omp.svak)
        }
    }
}
/// Et spørsmål fra omp. Skjemaet er skrevet av modellen som HTML, så vi leser bare feltene og bygger egne. Ingenting av HTML-en vises eller kjøres.
struct Felt: Identifiable { let id: Int; var slag: String; var navn: String; var tekst: String; var valg: [(v: String, t: String)] = []; var krav = false }
final class Skjemaleser: NSObject, XMLParserDelegate {
    var felt: [Felt] = []; private var tekst = ""; private var merke: Int?; private var velger: Int?; private var opsjon: String?; var forvalg: [String: Set<String>] = [:]
    static func les(_ html: String) -> Skjemaleser {
        let l = Skjemaleser(); var s = html   // HTML er ikke alltid gyldig XML: lukk enkle tagger og sett verdier på nakne attributter
        s = s.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: #"&(?!(amp|lt|gt|quot|apos|#\d+);)"#, with: "&amp;", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s(required|checked|selected|multiple|disabled|autofocus)(?=[\s/>])(?!=)"#, with: " $1=\"1\"", options: .regularExpression)
        s = s.replacingOccurrences(of: #"=([^\s"'>/]+)"#, with: "=\"$1\"", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<(input|br|hr|img)\b((?:[^>"']|"[^"]*"|'[^']*')*?)/?>"#, with: "<$1$2/>", options: .regularExpression)
        let p = XMLParser(data: Data(("<r>" + s + "</r>").utf8)); p.delegate = l; p.parse(); l.tom(); return l
    }
    private func tom() {
        let t = tekst.split(whereSeparator: \.isWhitespace).joined(separator: " "); tekst = ""; if t.isEmpty { return }
        if let m = merke, felt.indices.contains(m) { if felt[m].slag == "valg" || felt[m].slag == "flere", let i = felt[m].valg.indices.last { felt[m].valg[i].t = t } else { felt[m].tekst = t }; merke = nil } else { felt.append(Felt(id: felt.count, slag: "tekst", navn: "", tekst: t)) }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { tekst += s }
    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        let n = a["name"] ?? "", ty = a["type"] ?? "text"
        switch e.lowercased() {
        case "input" where ty == "radio" || ty == "checkbox":
            if merke != nil { tom() } else if felt.last?.navn != n { tom() }
            let i = felt.firstIndex { $0.navn == n && $0.slag != "skjult" } ?? { felt.append(Felt(id: felt.count, slag: ty == "radio" ? "valg" : "flere", navn: n, tekst: "")); return felt.count - 1 }()
            felt[i].valg.append((a["value"] ?? "on", a["value"] ?? "")); if a["checked"] != nil { forvalg[n, default: []].insert(a["value"] ?? "on") }; if a["required"] != nil { felt[i].krav = true }; merke = i
        case "input", "textarea":
            if ["submit", "button", "reset", "image", "file"].contains(ty) { return }
            if ty != "hidden" { tom() }
            felt.append(Felt(id: felt.count, slag: ty == "hidden" ? "skjult" : ["number", "range"].contains(ty) ? "tall" : "skriv", navn: n, tekst: a["placeholder"] ?? "", krav: a["required"] != nil)); if let v = a["value"] { forvalg[n] = [v] }
        case "select": tom(); felt.append(Felt(id: felt.count, slag: a["multiple"] == nil ? "valg" : "flere", navn: n, tekst: "", krav: a["required"] != nil)); velger = felt.count - 1
        case "option": tekst = ""; opsjon = a["value"] ?? ""; if a["selected"] != nil, let v = velger { forvalg[felt[v].navn, default: []].insert(opsjon!) }
        case "label", "p", "legend", "li", "fieldset", "h1", "h2", "h3", "h4", "div": tom()
        default: break
        }
    }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        switch e.lowercased() {
        case "option": let t = tekst.trimmingCharacters(in: .whitespacesAndNewlines); tekst = ""; if let v = velger { felt[v].valg.append((opsjon.flatMap { $0.isEmpty ? nil : $0 } ?? t, t)) }
        case "select": velger = nil; tekst = ""
        case "label", "p", "legend", "li", "h1", "h2", "h3", "h4", "div": tom()
        default: break
        }
    }
}
struct SporsmalView: View {
    let h: Hend; let svar: ([String: Any]) async -> Void
    private let skjema: Skjemaleser?
    @State private var valgt: [String: Set<String>]; @State private var skrevet: [String: String]; @State private var fri = ""; @State private var sender = false; @State private var mangler = false
    init(h: Hend, svar: @escaping ([String: Any]) async -> Void) {
        self.h = h; self.svar = svar; let s = h.metode == "form" ? Skjemaleser.les(h.x) : nil; skjema = s; var v: [String: Set<String>] = [:], t: [String: String] = [:]
        for f in s?.felt ?? [] { if f.slag == "valg" || f.slag == "flere" { v[f.navn] = s!.forvalg[f.navn] ?? [] } else if !f.navn.isEmpty { t[f.navn] = s!.forvalg[f.navn]?.first ?? "" } }
        _valgt = State(initialValue: v); _skrevet = State(initialValue: t); _fri = State(initialValue: h.metode == "editor" ? h.om ?? "" : "")
    }
    private func send(_ d: [String: Any]) { sender = true; Task { await svar(d); sender = false } }
    private func data() -> [String: Any]? {
        var ut: [String: Any] = [:]
        for f in skjema?.felt ?? [] where !f.navn.isEmpty {
            switch f.slag {
            case "valg", "flere":
                var v = Array(valgt[f.navn] ?? []); if let a = skrevet["annet." + f.navn], !a.trimmingCharacters(in: .whitespaces).isEmpty { v = f.slag == "valg" ? [a] : v + [a] }
                if f.krav && v.isEmpty { return nil }; if f.slag == "flere" && f.valg.count > 1 { ut[f.navn] = v } else if let x = v.first { ut[f.navn] = x }
            case "tall": if let n = Double((skrevet[f.navn] ?? "").replacingOccurrences(of: ",", with: ".")) { ut[f.navn] = n } else if f.krav { return nil }
            case "tekst": break
            default: let x = skrevet[f.navn] ?? ""; if f.krav && x.trimmingCharacters(in: .whitespaces).isEmpty && f.slag != "skjult" { return nil }; if f.slag != "skjult" || ut[f.navn] == nil { ut[f.navn] = x }
            }
        }
        return ut
    }
    private func tekst(_ n: String) -> Binding<String> { Binding { skrevet[n] ?? "" } set: { skrevet[n] = $0 } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("? Ask").foregroundStyle(Omp.blaa)
            switch h.metode {
            case "form":
                ForEach(skjema?.felt ?? []) { f in
                    switch f.slag {
                    case "tekst": Text(f.tekst)
                    case "valg", "flere":
                        ForEach(Array(f.valg.enumerated()), id: \.offset) { _, v in
                            let paa = valgt[f.navn]?.contains(v.v) == true
                            Button { if f.slag == "valg" { valgt[f.navn] = [v.v]; skrevet["annet." + f.navn] = "" } else if paa { valgt[f.navn]?.remove(v.v) } else { valgt[f.navn, default: []].insert(v.v) } } label: { Label(v.t, systemImage: f.slag == "valg" ? (paa ? "largecircle.fill.circle" : "circle") : (paa ? "checkmark.square.fill" : "square")).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).accessibilityAddTraits(paa ? .isSelected : [])
                        }
                        if f.valg.count > 1 { TextField("Noe annet …", text: tekst("annet." + f.navn)).textFieldStyle(.roundedBorder) }
                    case "skriv", "tall": if !f.tekst.isEmpty { Text(f.tekst).font(.callout).foregroundStyle(.secondary) }; TextField(f.tekst, text: tekst(f.navn), axis: .vertical).textFieldStyle(.roundedBorder)
                    default: EmptyView()
                    }
                }
                if mangler { Text("Fyll ut det som mangler.").foregroundStyle(.red) }
                HStack { Button("Velg selv") { send([:]) }; Spacer(); Button("Svar") { if let d = data() { mangler = false; send(["data": d]) } else { mangler = true } }.buttonStyle(.borderedProminent) }
            case "select":
                Text(h.x)
                ForEach(Array((h.valg ?? []).enumerated()), id: \.offset) { _, v in Button { send(["verdi": v.x]) } label: { Text(["Approve and execute": "Godkjenn og sett i gang", "Refine plan": "Endre planen først"][v.x] ?? v.x).frame(maxWidth: .infinity) }.buttonStyle(.bordered) }
            case "confirm": Text(h.x).bold(); Text(h.om ?? ""); HStack { Button("Nei") { send(["ja": false]) }; Spacer(); Button("Ja") { send(["ja": true]) }.buttonStyle(.borderedProminent) }
            default: Text(h.x); TextField("Svar", text: $fri, axis: .vertical).textFieldStyle(.roundedBorder); HStack { Button("Avbryt") { send([:]) }; Spacer(); Button("Svar") { send(["verdi": fri]) }.buttonStyle(.borderedProminent) }
            }
        }.disabled(sender).padding().frame(maxWidth: .infinity, alignment: .leading).overlay { RoundedRectangle(cornerRadius: 14).stroke(.tint) }
    }
}
#if os(iOS)
struct Deling: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}
#endif
