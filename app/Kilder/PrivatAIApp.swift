import SwiftUI
import LocalAuthentication

@main struct PrivatAIApp: App {
    @State private var t = Tilstand()
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-visprove") { NavigationStack { OppdragView(prove: t) }.environment(t) } else { Rot().environment(t) }
            #else
            Rot().environment(t)
            #endif
        }
    }
}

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
            if fase != .active && t.innlogget && !spor { Rectangle().fill(.background).ignoresSafeArea().overlay { Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary) } }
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
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
            Button("Lås opp", action: las).buttonStyle(.borderedProminent).controlSize(.large)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
            Text(kode).font(.title3.monospaced().bold()).textSelection(.enabled).padding().background(.quaternary, in: .rect(cornerRadius: 12))
            Button(kopiert ? "Kopiert" : "Kopier koden") { kopier(kode); kopiert = true }
            Button("Jeg har lagret koden", action: ferdig).buttonStyle(.borderedProminent).controlSize(.large)
        }.padding(28).interactiveDismissDisabled()
    }
}

func kopier(_ s: String) {
    #if os(iOS)
    UIPasteboard.general.string = s
    #endif
}
