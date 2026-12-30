import SwiftUI
import UniformTypeIdentifiers

enum Valg: Hashable { case ny(UUID), samtale(Samtale), nyOppgave(UUID, Bool), oppgave(String) }

struct Hoved: View {
    @Environment(Tilstand.self) private var t
    @State private var valgt: Valg?
    @State private var sok = ""
    @State private var innst = false
    @AppStorage("side") private var side = "samtaler"
    @State private var slettes: Oppgave?
    @State private var apnet: Oppgave?
    private var visning: String { t.meg?.admin == true ? side : "samtaler" }
    private var oppgaveliste: [Oppgave] { t.oppgaver.filter { $0.prosjekt == (visning == "kode") } }
    @State private var endres: Samtale?
    @State private var nyTittel = ""
    private var treff: [Samtale] { sok.isEmpty ? t.samtaler : t.samtaler.filter { $0.tittel.localizedCaseInsensitiveContains(sok) } }
    var body: some View {
        NavigationSplitView {
            List(selection: $valgt) {
                if t.meg?.admin == true { Picker("Visning", selection: $side) { Text("Samtaler").tag("samtaler"); Text("Kode").tag("kode"); Text("Oppgaver").tag("oppgaver") }.pickerStyle(.segmented).listRowSeparator(.hidden).listRowBackground(Omp.bunn).selectionDisabled() }
                if visning != "samtaler" {
                    ForEach(oppgaveliste) { o in
                        NavigationLink(value: Valg.oppgave(o.id)) { VStack(alignment: .leading, spacing: 3) { Text(o.tekst).lineLimit(2); Text(o.statustekst + (o.nett ? " · nett" : "")).font(.caption).foregroundStyle(o.aktiv ? Omp.blaa : Omp.svak) } }.listRowBackground(Omp.bunn)
                            .swipeActions { Button("Slett", systemImage: "trash") { slettes = o }.tint(.red) }
                    }
                } else { ForEach(treff) { s in
                    NavigationLink(value: Valg.samtale(s)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.tittel).lineLimit(1)
                            Text(Date(timeIntervalSince1970: s.endret), format: .relative(presentation: .named)).font(.caption).foregroundStyle(Omp.svak)
                        }
                    }.listRowBackground(Omp.bunn)
                    .swipeActions { Button("Slett", systemImage: "trash", role: .destructive) { slett(s) } }
                    .contextMenu {
                        Button("Gi nytt navn", systemImage: "pencil") { nyTittel = s.tittel; endres = s }
                        Button("Slett", systemImage: "trash", role: .destructive) { slett(s) }
                    }
                } }
            }
            .listStyle(.plain).ompside()
            .confirmationDialog(slettes?.prosjekt == true ? "Slette prosjektet?" : "Slette oppgaven?", isPresented: Binding { slettes != nil } set: { if !$0 { slettes = nil } }, titleVisibility: .visible, presenting: slettes) { o in
                Button("Slett for alltid", role: .destructive) { if valgt == .oppgave(o.id) { valgt = nil }; Task { await t.slett(o) } }
            } message: { o in Text(o.prosjekt ? "All koden, samtalen og filene blir borte." : "Loggen og filene blir borte.") }
            .overlay { if visning != "samtaler" { if oppgaveliste.isEmpty { ContentUnavailableView(visning == "kode" ? "Ingen prosjekter ennå" : "Ingen oppgaver ennå", systemImage: visning == "kode" ? "chevron.left.forwardslash.chevron.right" : "checklist", description: Text("Trykk på blyanten for å starte.")).allowsHitTesting(false) } } else if t.samtaler.isEmpty { ContentUnavailableView("Ingen samtaler ennå", systemImage: "bubble.left", description: Text("Trykk på blyanten for å starte.")) } }
            .navigationTitle(visning == "kode" ? "Kode" : visning == "oppgaver" ? "Oppgaver" : "Samtaler").searchable(text: $sok, prompt: "Søk i titler")
            .refreshable { await t.oppdater(); await t.oppdaterOppgaver() }
            .onChange(of: visning) { Task { await t.oppdaterOppgaver() } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Innstillinger", systemImage: "gearshape") { innst = true } }
                ToolbarItem(placement: .primaryAction) { Button(visning == "kode" ? "Nytt prosjekt" : visning == "oppgaver" ? "Ny oppgave" : "Ny samtale", systemImage: "square.and.pencil") { valgt = visning == "samtaler" ? .ny(UUID()) : .nyOppgave(UUID(), visning == "kode") } }
            }
        } detail: {
            switch valgt {
            case .ny(let u): ChatView(t, nil).id(u)
            case .samtale(let s): ChatView(t, s).id(s.id)
            case .nyOppgave(let u, let p): NyOppgaveView(prosjekt: p) { o in apnet = o; valgt = .oppgave(o.id) }.id(u)
            case .oppgave(let id): if let o = t.oppgaver.first(where: { $0.id == id }) ?? (apnet?.id == id ? apnet : nil) { OppdragView(t, o).id(id) }
            case nil: Velkomst(overskrift: Text("Velg noe i listen").bold(), under: "eller start noe nytt").frame(maxHeight: .infinity).background(Omp.bunn)
            }
        }
        .task { await t.oppdater(); await t.oppdaterOppgaver() }
        .sheet(isPresented: $innst) { Innstillinger() }
        .alert("Nytt navn", isPresented: Binding { endres != nil } set: { if !$0 { endres = nil } }) {
            TextField("Navn", text: $nyTittel)
            Button("Avbryt", role: .cancel) {}
            Button("Lagre") { if let s = endres, !nyTittel.isEmpty { let n = String(nyTittel.prefix(100)); Task { await t.gjorOm(s, n) } } }
        }
    }
    private func slett(_ s: Samtale) {
        if case .samtale(let v) = valgt, v.id == s.id { valgt = nil }
        Task { await t.slett(s) }
    }
}

struct ChatView: View {
    @Environment(\.scenePhase) private var fase
    @State private var c: Chat
    @AppStorage("tenk") private var tenk = "low"
    @AppStorage("modell") private var modell = "skriving"
    @State private var velger = false
    @FocusState private var skriver: Bool
    init(_ t: Tilstand, _ s: Samtale?) { _c = State(initialValue: Chat(t, s)) }
    #if DEBUG
    init(prove t: Tilstand) { let c = Chat(t, nil); c.tittel = "Forklar omp"; c.meldinger = [Melding(id: 1, rolle: "user", tekst: "Hva er forskjellen på Kode og Oppgaver?", avbrutt: false), Melding(id: 2, rolle: "assistant", tekst: "**Kode** er for prosjekter du fortsetter på. `Oppgaver` er for engangsjobber.\n\n```\n/plan lag en nettside\n```", avbrutt: false)]; _c = State(initialValue: c) }
    #endif
    private var statustekst: String? {
        switch c.status { case nil, "skriver": nil; case "ko": "Venter i kø …"; case "sender": "Sender …"; case "opptatt": "Skjermkortet er opptatt. Du er neste i køen …"; case "laster": "Gjør klar modellen …"; default: "Tenker …" }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(Array(c.meldinger.enumerated()), id: \.offset) { _, m in Boble(rolle: m.rolle, tekst: m.tekst, avbrutt: m.avbrutt) }
                if let i = c.info { Text(i).font(.caption).foregroundStyle(.secondary) }
                if !c.svar.isEmpty { Boble(rolle: "assistant", tekst: c.svar, avbrutt: false) }
                if let s = statustekst { HStack(spacing: 8) { ProgressView(); Text(s).foregroundStyle(.secondary) } }
                if let f = c.feil { Label(f, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red) }
            }.padding().frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .ompside().font(.footnote).defaultScrollAnchor(.bottom).scrollDismissesKeyboard(.interactively)
        .overlay {
            if c.laster { ProgressView() }
            else if c.meldinger.isEmpty && c.status == nil { Velkomst(overskrift: Text("Hva lurer du på?").bold(), under: "Alt du skriver blir på din egen server.") }
        }
        .safeAreaInset(edge: .bottom) { felt }
        .navigationTitle(c.tittel)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            Menu {
                Picker("Modell", selection: $modell) { Text("Skriving og filer").tag("skriving"); Text("Koding").tag("koding") }
                Picker("Tenking", selection: $tenk) { Text("Rask").tag("low"); Text("Vanlig").tag("medium"); Text("Grundig (tregere)").tag("high") }
            } label: { Label("Modell og tenking", systemImage: tenk == "low" ? "hare" : tenk == "medium" ? "brain" : "tortoise") }
        }
        .task { await c.hent() }
        .fileImporter(isPresented: $velger, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            switch r { case .success(let u): Task { await c.leggVed(u) }; case .failure(let e): c.feil = e.localizedDescription }
        }
        .onChange(of: fase) { _, f in if f == .active { Task { await c.hent() } } }
    }
    private var felt: some View {
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) { Text("π").foregroundStyle(Omp.svak); Text(modell == "koding" ? "◒ Muse Glimmer" : "◒ Gemma").foregroundStyle(Omp.lilla).fixedSize(); Rectangle().fill(Omp.strek).frame(height: 1); Text(tenk == "low" ? "rask" : tenk == "medium" ? "vanlig" : "grundig").foregroundStyle(Omp.svak).fixedSize() }.font(.caption)
        if !c.vedlegg.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack { ForEach(c.vedlegg) { v in
                    HStack(spacing: 6) {
                        if v.laster { ProgressView().controlSize(.small) } else { Image(systemName: "doc.text") }
                        Text(v.navn + (v.kuttet ? " (bare starten)" : "")).lineLimit(1)
                        Button { c.vedlegg.removeAll { $0.id == v.id } } label: { Image(systemName: "xmark") }.accessibilityLabel("Fjern \(v.navn)")
                    }.font(.callout).padding(.horizontal, 10).padding(.vertical, 6).background(.quaternary.opacity(0.6), in: .capsule)
                } }
            }
        }
        HStack(alignment: .bottom, spacing: 10) {
            Button { velger = true } label: { Image(systemName: "plus.circle.fill").font(.system(size: 34)).symbolRenderingMode(.hierarchical) }.accessibilityLabel("Legg ved fil")
            TextField("Skriv en melding", text: $c.utkast, axis: .vertical).lineLimit(1...7).focused($skriver)
                .ompfelt()
            if c.status != nil {
                Button { Task { await c.stopp() } } label: { Image(systemName: "stop.circle.fill").font(.system(size: 34)) }.accessibilityLabel("Stopp svaret")
            } else {
                Button { c.send(tenk: tenk, modell: modell) } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)) }.accessibilityLabel("Send")
                    .disabled(!c.kanSende)
            }
        }
        }.padding(.horizontal).padding(.vertical, 8).frame(maxWidth: 760).frame(maxWidth: .infinity).fontDesign(.monospaced).background(Omp.bunn)
    }
}

struct Boble: View {
    let rolle: String; let tekst: String; let avbrutt: Bool
    var body: some View {
        if rolle == "user" {
            let deler = tekst.components(separatedBy: "\u{1e}")
            VStack(alignment: .leading, spacing: 6) {
                Text(deler[0]).textSelection(.enabled)
                ForEach(Array(deler.dropFirst().enumerated()), id: \.offset) { _, f in Label(String(f.prefix { $0 != "\n" }), systemImage: "doc.text").font(.callout).foregroundStyle(.secondary) }
            }.padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(Omp.flate).overlay(alignment: .leading) { Rectangle().fill(Omp.lilla).frame(width: 3) }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(Del.del(tekst).enumerated()), id: \.offset) { _, d in
                    if d.kode { Kodeblokk(tekst: d.tekst) } else { Text(Del.markdown(d.tekst)).textSelection(.enabled) }
                }
                if avbrutt { Text("Svaret ble avbrutt.").font(.caption).foregroundStyle(.secondary) }
            }.contextMenu { Button("Kopier svaret", systemImage: "doc.on.doc") { kopier(tekst) } }
        }
    }
}

struct Kodeblokk: View {
    let tekst: String
    var body: some View {
        ScrollView(.horizontal) { Text(tekst).font(.footnote.monospaced()).textSelection(.enabled).padding(12).padding(.trailing, 36) }
            .overlay { RoundedRectangle(cornerRadius: 7).stroke(Omp.strek) }
            .overlay(alignment: .topTrailing) { Button { kopier(tekst) } label: { Image(systemName: "doc.on.doc").padding(10) }.accessibilityLabel("Kopier koden") }
    }
}

struct Del: Equatable {
    let kode: Bool; let tekst: String
    /// Deler svaret i vanlig tekst og kodeblokker. En blokk som ikke er lukket ennå, vises som kode.
    static func del(_ s: String) -> [Del] {
        var ut: [Del] = [], buf: [Substring] = [], iKode = false
        func tom() {
            let t = buf.joined(separator: "\n"); buf = []
            let r = iKode ? t : t.trimmingCharacters(in: .newlines)
            if !r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ut.append(Del(kode: iKode, tekst: r)) }
        }
        for l in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if l.drop(while: { $0 == " " }).hasPrefix("```") { tom(); iKode.toggle() } else { buf.append(l) }
        }
        tom(); return ut
    }
    static func markdown(_ s: String) -> AttributedString {
        let linjer = s.split(separator: "\n", omittingEmptySubsequences: false).map { l -> String in
            let t = l.drop(while: { $0 == "#" })
            if t.count < l.count, t.first == " " { return "**" + t.dropFirst().replacingOccurrences(of: "**", with: "") + "**" }
            let inn = l.prefix(while: { $0 == " " }), r = l.dropFirst(inn.count)
            if r.hasPrefix("- ") || r.hasPrefix("* ") { return inn + "•  " + r.dropFirst(2) }
            return String(l)
        }.joined(separator: "\n")
        guard var ut = try? AttributedString(markdown: linjer, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(s) }
        for r in ut.runs { if let i = r.inlinePresentationIntent { if i.contains(.code) { ut[r.range].foregroundColor = Omp.gul } else if i.contains(.stronglyEmphasized) { ut[r.range].foregroundColor = Omp.f(0xD06FED) } } }   // samme farger som omp
        return ut
    }
}
