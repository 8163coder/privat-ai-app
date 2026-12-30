import SwiftUI

struct Innstillinger: View {
    @Environment(Tilstand.self) private var t
    @Environment(\.dismiss) private var lukk
    @AppStorage("laas") private var laas = false
    @State private var enheter: [Enhet] = []
    @State private var gammelt = ""
    @State private var nytt = ""
    @State private var slettPassord = ""
    @State private var vilSlette = false
    @State private var melding: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Konto") { LabeledContent("Innlogget som", value: t.meg?.navn ?? "–"); Toggle("Lås appen med Face ID", isOn: $laas) }
                if t.meg?.admin == true { Section { NavigationLink("Brukere og invitasjoner") { AdminView() }; NavigationLink("Ord som aldri skal på nett") { VernordView() } } }
                Section("Bytt passord") {
                    SecureField("Nåværende passord", text: $gammelt); SecureField("Nytt passord (minst 10 tegn)", text: $nytt)
                    Button("Bytt passord") { gjor("Passordet er byttet. Andre enheter er logget ut.") { _ = try await t.api.kall("POST", "/passord", ["gammelt": gammelt, "nytt": nytt], som: Tomt.self); gammelt = ""; nytt = ""; await last() } }.disabled(gammelt.isEmpty || nytt.count < 10)
                }
                Section("Innloggede enheter") {
                    ForEach(enheter) { e in
                        HStack {
                            VStack(alignment: .leading) { Text(e.enhet); Text(e.denne ? "Denne enheten" : Date(timeIntervalSince1970: e.sist).formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            if !e.denne { Button("Logg ut", role: .destructive) { gjor(nil) { _ = try await t.api.kall("DELETE", "/enheter/\(e.id)", som: Tomt.self); await last() } }.buttonStyle(.borderless) }
                        }
                    }
                }
                Section {
                    Button("Logg ut") { lukk(); Task { await t.loggUt() } }
                    Button("Slett kontoen min", role: .destructive) { vilSlette = true }
                }
            }
            .ompside().navigationTitle("Innstillinger").toolbar { Button("Ferdig") { lukk() } }.task { await last() }
            .alert("Slette kontoen?", isPresented: $vilSlette) {
                SecureField("Passord", text: $slettPassord)
                Button("Avbryt", role: .cancel) { slettPassord = "" }
                Button("Slett for alltid", role: .destructive) { gjor(nil) { _ = try await t.api.kall("POST", "/slett-konto", ["passord": slettPassord], som: Tomt.self); lukk(); await t.loggUt(server: false) } }
            } message: { Text("Alle samtalene dine slettes og kan ikke hentes tilbake.") }
            .alert("Privat AI", isPresented: Binding { melding != nil } set: { if !$0 { melding = nil } }) { Button("OK") {} } message: { Text(melding ?? "") }
        }
    }
    private func last() async { do { enheter = try await t.api.kall("GET", "/enheter") } catch { feil(error) } }
    private func feil(_ e: Error) { if (e as? APIFeil)?.kode == 401 { lukk(); t.vis(e) } else if !(e is CancellationError) { melding = e.localizedDescription } }
    private func gjor(_ ok: String?, _ f: @escaping () async throws -> Void) { Task { do { try await f(); if let ok { melding = ok } } catch { feil(error) } } }
}

struct AdminView: View {
    @Environment(Tilstand.self) private var t
    @State private var brukere: [Bruker] = []
    @State private var kode: Invitasjon?
    @State private var slettes: Bruker?
    @State private var feil: String?
    var body: some View {
        List {
            Section {
                Button("Lag invitasjon", systemImage: "person.badge.plus") { gjor { kode = try await t.api.kall("POST", "/admin/invitasjon") } }
                if let k = kode { HStack { Text(k.kode).font(.title3.monospaced().bold()).textSelection(.enabled); Spacer(); ShareLink(item: "Invitasjon til Privat AI: \(k.kode)") } }
            } footer: { Text("Koden virker én gang og i 72 timer. Brukeren velger navn og passord selv.") }
            Section("Brukere") {
                ForEach(brukere) { b in
                    HStack {
                        Text(b.navn); if b.admin == 1 { Text("admin").font(.caption).foregroundStyle(.secondary) }; if b.sperret == 1 { Text("sperret").font(.caption).foregroundStyle(.red) }
                        Spacer()
                        if b.navn != t.meg?.navn {
                            Menu { Button(b.sperret == 1 ? "Åpne igjen" : "Sperr") { gjor { _ = try await t.api.kall("POST", "/admin/brukere/\(b.id)/sperr", ["sperret": b.sperret == 0], som: Tomt.self) } }
                                Button("Slett", role: .destructive) { slettes = b } } label: { Image(systemName: "ellipsis.circle") }
                        }
                    }
                }
            }
            if let feil { Text(feil).foregroundStyle(.red) }
        }
        .ompside().navigationTitle("Brukere").task { gjor {} }
        .confirmationDialog("Slette \(slettes?.navn ?? "") og alle samtalene?", isPresented: Binding { slettes != nil } set: { if !$0 { slettes = nil } }, titleVisibility: .visible) {
            Button("Slett for alltid", role: .destructive) { if let b = slettes { gjor { _ = try await t.api.kall("DELETE", "/admin/brukere/\(b.id)", som: Tomt.self) } } }
        }
    }
    private func gjor(_ f: @escaping () async throws -> Void) { Task { feil = nil; do { try await f(); brukere = try await t.api.kall("GET", "/admin/brukere") } catch { feil = error.localizedDescription } } }
}
