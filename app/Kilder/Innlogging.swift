import SwiftUI

struct InnloggingView: View {
    enum Modus: String, CaseIterable { case inn = "Logg inn", ny = "Ny bruker", glemt = "Glemt passord" }
    @Environment(Tilstand.self) private var t
    @State private var modus = Modus.inn
    @State private var navn = ""
    @State private var passord = ""
    @State private var kode = ""
    @State private var jobber = false
    @State private var feil: String?
    private var klar: Bool { navn.count >= 2 && !passord.isEmpty && (modus == .inn || !kode.isEmpty) && !jobber }
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Logo().padding(.top, 60)
                Text("Privat AI").font(.title3.bold())
                Picker("", selection: $modus) { ForEach(Modus.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden()
                VStack(spacing: 12) {
                    if modus == .ny { felt("Invitasjonskode", $kode) }
                    felt("Brukernavn", $navn).textContentType(.username)
                    if modus == .glemt { felt("Gjenopprettingskode", $kode) }
                    SecureField(modus == .inn ? "Passord" : "Nytt passord (minst 10 tegn)", text: $passord)
                        #if os(iOS)
                        .textContentType(modus == .inn ? .password : .newPassword)
                        #endif
                        .ompfelt().onSubmit { if klar { send() } }
                }
                if let feil { Text(feil).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center) }
                Button(action: send) { Group { if jobber { ProgressView() } else { Text(modus == .glemt ? "Lag nytt passord" : modus.rawValue).bold() } }}
                    .buttonStyle(Ompknapp()).disabled(!klar)
                Text(modus == .ny ? "Du får invitasjonskoden av den som driver serveren." : "Samtalene krypteres med ditt passord og ligger på en privat server.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(24).frame(maxWidth: 460).frame(maxWidth: .infinity)
        }
        .ompside()
        .onChange(of: modus) { feil = nil; kode = ""; passord = "" }
    }
    private func felt(_ n: String, _ b: Binding<String>) -> some View {
        TextField(n, text: b).autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .ompfelt()
    }
    private func send() {
        jobber = true; feil = nil
        let n = navn.trimmingCharacters(in: .whitespaces)
        #if os(iOS)
        let enhet = UIDevice.current.model
        #else
        let enhet = "Mac"
        #endif
        Task {
            defer { jobber = false }
            do {
                let i: Innlogging
                switch modus {
                case .inn: i = try await t.api.kall("POST", "/inn", ["navn": n, "passord": passord, "enhet": enhet])
                case .ny: i = try await t.api.kall("POST", "/registrer", ["invitasjon": kode, "navn": n, "passord": passord, "enhet": enhet])
                case .glemt: i = try await t.api.kall("POST", "/gjenopprett", ["kode": kode, "navn": n, "nytt": passord, "enhet": enhet])
                }
                passord = ""; t.tatt(i)
            } catch { feil = error.localizedDescription }
        }
    }
}
