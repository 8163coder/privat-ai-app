import SwiftUI
import LocalAuthentication

@main struct PrivatAIApp: App {
    @State private var t = Tilstand()
    #if os(iOS)
    init() { ompTitler() }
    #endif
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-visprove") { Prove(t: t, hva: ProcessInfo.processInfo.arguments.dropFirst(i + 1).first ?? "") } else { Rot().environment(t).omp() }
            #else
            Rot().environment(t).omp()
            #endif
        }
    }
}

extension View { func omp() -> some View { preferredColorScheme(.dark).tint(Omp.blaa).fontDesign(.monospaced) } }
#if DEBUG
/// Skjermene med oppdiktet innhold, så byggejobben kan ta bilder uten server.
struct Prove: View {
    let t: Tilstand; let hva: String
    var body: some View {
        Group {
            switch hva {
            case "ny": NavigationStack { NyOppgaveView(prosjekt: true) { _ in } }
            case "chat": NavigationStack { ChatView(prove: t) }
            case "liste": Hoved()
            case "innst": Innstillinger()
            default: NavigationStack { OppdragView(prove: t) }
            }
        }.environment(t).omp().onAppear {
            t.meg = Meg(navn: "prove", admin: true); UserDefaults.standard.set("kode", forKey: "side")
            t.oppgaver = [("Bygg en side for utgifter", "kjorer"), ("Rydd i gamle testfiler", "ferdig")].enumerated().map { Oppgave(id: "\($0)", tekst: $1.0, nett: false, status: $1.1, feil: nil, prosjekt: true, endret: 0) }
        }
    }
    init(t: Tilstand, hva: String) { self.t = t; self.hva = hva; t.prove = true }
}
#endif
struct Rot: View {
    @Environment(Tilstand.self) private var t
    @Environment(\.scenePhase) private var fase
    @AppStorage("laas") private var laas = false
    @State private var aapen = false
    @State private var spor = false
    var body: some View {
        @Bindable var t = t
        ZStack {
            if !t.innlogget { InnloggingView() }
            else if laas && !aapen { Laast(las: lasOpp) }
            else { Hoved() }
            // Skjuler samtalene i appveksleren
            if fase != .active && t.innlogget && !spor { Rectangle().fill(Omp.bunn).ignoresSafeArea().overlay { Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary) } }
        }
        .alert("Obs", isPresented: Binding { t.feil != nil } set: { if !$0 { t.feil = nil } }) { Button("OK") {} } message: { Text(t.feil ?? "") }
        .sheet(isPresented: Binding { t.nyKode != nil } set: { if !$0 { t.nyKode = nil } }) { KodeView(kode: t.nyKode ?? "") { t.nyKode = nil } }
        .onChange(of: fase) { _, f in
            if f == .background { aapen = false }
            if f == .active && laas && !aapen && t.innlogget { lasOpp() }
        }
    }
    private func lasOpp() {
        guard !spor else { return }
        spor = true
        Task {
            defer { spor = false }
            let k = LAContext()
            // Uten kode på telefonen finnes det ingen lås å bruke
            guard k.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { aapen = true; return }
            aapen = (try? await k.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Lås opp samtalene dine")) ?? false
        }
    }
}

struct Laast: View {
    let las: () -> Void
    var body: some View {
        VStack(spacing: 20) {
            Logo()
            Button("Lås opp", action: las).buttonStyle(Ompknapp()).frame(maxWidth: 220)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Omp.bunn)
    }
}

struct KodeView: View {
    let kode: String; let ferdig: () -> Void
    @State private var kopiert = false
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "key.fill").font(.system(size: 40)).foregroundStyle(.tint)
            Text("Ta vare på denne koden").font(.title2.bold())
            Text("Glemmer du passordet, er koden eneste vei inn til samtalene dine. Ingen andre kan hente dem fram, og koden vises bare nå.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            Text(kode).font(.title3.monospaced().bold()).textSelection(.enabled).padding().background(Omp.flate, in: .rect(cornerRadius: 8))
            Button(kopiert ? "Kopiert" : "Kopier koden") { kopier(kode); kopiert = true }
            Button("Jeg har lagret koden", action: ferdig).buttonStyle(Ompknapp())
        }.padding(28).frame(maxHeight: .infinity).background(Omp.bunn).interactiveDismissDisabled()
    }
}

func kopier(_ s: String) {
    #if os(iOS)
    UIPasteboard.general.string = s
    #endif
}
