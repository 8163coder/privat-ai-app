import Foundation
import Observation

@MainActor @Observable final class Tilstand {
    var api: API
    var meg: Meg?
    var innlogget: Bool
    var samtaler: [Samtale] = []
    var oppgaver: [Oppgave] = []
    var nyKode: String?          // gjenopprettingskoden vises én gang
    var feil: String?

    #if DEBUG
    var prove = false
    #endif
    init(api: API = API(token: Nokkelring.les())) { self.api = api; innlogget = api.token != nil }

    func tatt(_ i: Innlogging) {
        guard Nokkelring.lagre(i.token) else { feil = "Innloggingen kunne ikke lagres på telefonen."; return }
        api.token = i.token; meg = Meg(navn: i.navn, admin: i.admin); nyKode = i.gjenopprettingskode; samtaler = []; oppgaver = []; innlogget = true
    }
    func loggUt(server: Bool = true) async {
        if server { _ = try? await api.kall("POST", "/ut", som: Tomt.self) }
        Nokkelring.lagre(nil); api.token = nil; meg = nil; samtaler = []; oppgaver = []; nyKode = nil; innlogget = false
    }
    /// Viser feil til brukeren. 401 betyr at økten er borte, og da logges enheten ut.
    func vis(_ e: Error) {
        if e is CancellationError { return }
        if let f = e as? APIFeil, f.kode == 401, innlogget { Task { await loggUt(server: false) }; feil = "Du er logget ut. Logg inn igjen."; return }
        feil = e.localizedDescription
    }
    func oppdater() async {
        #if DEBUG
        if prove { return }
        #endif
        do {
            meg = try await api.kall("GET", "/meg")
            samtaler = try await api.kall("GET", "/samtaler")
        } catch { vis(error) }
    }
    func oppdaterOppgaver() async {
        #if DEBUG
        if prove { return }
        #endif
        guard meg?.admin == true else { return }
        do { oppgaver = try await api.kall("GET", "/oppgaver") } catch { vis(error) }
    }
    func slett(_ o: Oppgave) async {
        do { _ = try await api.kall("DELETE", "/oppgaver/\(o.id)", som: Tomt.self); oppgaver.removeAll { $0.id == o.id } } catch { vis(error) }
    }
    func slett(_ s: Samtale) async {
        do { _ = try await api.kall("DELETE", "/samtaler/\(s.id)", som: Tomt.self); samtaler.removeAll { $0.id == s.id } } catch { vis(error) }
    }
    func gjorOm(_ s: Samtale, _ t: String) async {
        do { _ = try await api.kall("PATCH", "/samtaler/\(s.id)", ["tittel": t], som: Tomt.self); await oppdater() } catch { vis(error) }
    }
}

@MainActor @Observable final class Chat {
    var id: String?
    var tittel = "Ny samtale"
    var meldinger: [Melding] = []
    var svar = ""
    var status: String?          // nil = ingenting pågår
    var utkast = ""
    var vedlegg: [Vedlegg] = []
    private var sendtVedlegg: [Vedlegg] = []
    var feil: String?
    var info: String?            // hvilken modell som svarer når skjermkortet er delt
    var laster = false
    private var jobb: Task<Void, Never>?
    private let t: Tilstand
    init(_ t: Tilstand, _ s: Samtale? = nil) { self.t = t; id = s?.id; tittel = s?.tittel ?? "Ny samtale" }

    /// Henter samtalen, og kobler seg på svaret igjen hvis serveren fortsatt skriver.
    func hent() async {
        guard let id, jobb == nil else { return }
        laster = meldinger.isEmpty; defer { laster = false }
        do {
            let s: FullSamtale = try await t.api.kall("GET", "/samtaler/\(id)")
            guard jobb == nil else { return }
            meldinger = s.meldinger; tittel = s.tittel; svar = ""
            if s.svarer { folg(fortsett: true) }
        } catch { meld(error) }
    }
    var kanSende: Bool { !vedlegg.contains { $0.laster } && (!vedlegg.isEmpty || !utkast.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    func leggVed(_ urler: [URL]) async {
        for u in urler {
            guard vedlegg.count < 5 else { feil = "Du kan legge ved fem filer om gangen."; return }
            let v = Vedlegg(navn: String(u.lastPathComponent.prefix(120))); vedlegg.append(v)
            do {
                let d = try await Task.detached { () throws -> Data in
                    let apen = u.startAccessingSecurityScopedResource(); defer { if apen { u.stopAccessingSecurityScopedResource() } }
                    if let n = try u.resourceValues(forKeys: [.fileSizeKey]).fileSize, n > 15_000_000 { throw APIFeil(kode: 413, tekst: "Filen er for stor. Grensen er 15 MB.") }
                    return try Data(contentsOf: u)
                }.value
                let t = try await self.t.api.lesFil(v.navn, d)
                if let i = vedlegg.firstIndex(where: { $0.id == v.id }) { vedlegg[i].tekst = t.tekst; vedlegg[i].kuttet = t.kuttet; vedlegg[i].laster = false }
            } catch { vedlegg.removeAll { $0.id == v.id }; meld(error) }
        }
    }
    func send(tenk: String, modell: String = "auto") {
        guard kanSende, jobb == nil else { return }
        let skrevet = utkast.trimmingCharacters(in: .whitespacesAndNewlines), tekst = skrevet.isEmpty ? "Oppsummer det viktigste i filen." : skrevet
        sendtVedlegg = vedlegg; vedlegg = []
        utkast = ""; feil = nil; info = nil; svar = ""; status = "sender"
        meldinger.append(Melding(id: -1, rolle: "user", tekst: tekst + sendtVedlegg.map { "\u{1e}\($0.navn)\n\($0.tekst)" }.joined(), avbrutt: false))
        folg(fortsett: false, tekst: tekst, tenk: tenk, modell: modell)
    }
    private func folg(fortsett: Bool, tekst: String = "", tenk: String = "low", modell: String = "auto") {
        status = status ?? "tenker"
        jobb = Task { [weak self] in
            await self?.kjor(fortsett: fortsett, tekst: tekst, tenk: tenk, modell: modell)
            self?.jobb = nil; self?.status = nil
        }
    }
    private func kjor(fortsett: Bool, tekst: String, tenk: String, modell: String) async {
        var fortsett = fortsett, mottatt = fortsett, forsok = 0
        if id == nil {
            do { let s: Samtale = try await t.api.kall("POST", "/samtaler"); id = s.id }
            catch { angre(tekst); meld(error); return }
        }
        guard let id else { return }
        while true {
            do {
                if fortsett { svar = "" }   // strømmen starter forfra med hele teksten
                let s = fortsett ? t.api.strom("GET", "/samtaler/\(id)/strom") : t.api.strom("POST", "/samtaler/\(id)/meldinger", ["tekst": tekst, "tenk": tenk, "modell": modell, "filer": sendtVedlegg.map { ["navn": $0.navn, "tekst": $0.tekst] }])
                for try await h in s {
                    mottatt = true; forsok = 0
                    switch h {
                    case .status(let x): status = x
                    case .info(let x): info = x
                    case .tekst(let x): svar += x; status = "skriver"
                    case .slutt(_, let f): feil = f
                    }
                }
                break
            } catch let f as APIFeil where f.kode == 0 || f.kode >= 502 && f.kode != 503 || (fortsett && f.kode == 404) {
                // Nettet røk. Spør serveren hva som faktisk skjedde, i stedet for å gjette eller sende dobbelt.
                forsok += 1
                try? await Task.sleep(for: .seconds(min(forsok, 5)))
                if let n: FullSamtale = try? await t.api.kall("GET", "/samtaler/\(id)") {
                    let kjent = mottatt || n.meldinger.filter { $0.rolle == "user" }.count >= meldinger.filter { $0.rolle == "user" }.count
                    if n.svarer { fortsett = true; continue }
                    if !kjent { angre(tekst); feil = f.tekst }
                    break
                }
                if forsok >= 6 { if !mottatt { angre(tekst) }; feil = f.tekst; return }
                fortsett = fortsett || mottatt
                if !fortsett { fortsett = true }    // aldri send samme melding på nytt av seg selv
            } catch { if !mottatt { angre(tekst) }; meld(error); break }
            if Task.isCancelled { return }
        }
        if let n: FullSamtale = try? await t.api.kall("GET", "/samtaler/\(id)") { meldinger = n.meldinger; tittel = n.tittel; svar = "" }
        else if !svar.isEmpty { meldinger.append(Melding(id: -2, rolle: "assistant", tekst: svar, avbrutt: false)); svar = "" }
        await t.oppdater()
    }
    private func angre(_ tekst: String) {
        if meldinger.last?.id == -1 { meldinger.removeLast() }
        if utkast.isEmpty { utkast = tekst }
        vedlegg = sendtVedlegg + vedlegg
    }
    private func meld(_ e: Error) {
        if e is CancellationError { return }
        if (e as? APIFeil)?.kode == 401 { t.vis(e) } else { feil = e.localizedDescription }
    }
    func stopp() async {
        guard let id else { return }
        do { _ = try await t.api.kall("POST", "/samtaler/\(id)/stopp", som: Tomt.self) } catch { meld(error) }
    }
}
