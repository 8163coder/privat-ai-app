import SwiftUI

/// Logoen fra omp, i de samme fargene.
struct Logo: View {
    var body: some View {
        Text(" ████████████\n   ██  ██\n   ██  ██\n   ▒▒  ██\n       ██").font(.system(size: 13, design: .monospaced)).lineSpacing(-2)
            .foregroundStyle(LinearGradient(colors: [Omp.blaa, Omp.lilla, Omp.f(0xF84FCC)], startPoint: .topLeading, endPoint: .bottomTrailing)).fixedSize().accessibilityHidden(true)
    }
}
struct Velkomst: View {
    let overskrift: Text; let under: String
    var body: some View { VStack(spacing: 12) { Logo(); overskrift; Text(under).foregroundStyle(Omp.svak).multilineTextAlignment(.center) }.font(.footnote).padding().frame(maxWidth: .infinity) }
}
struct Ompfelt: ViewModifier {
    func body(content: Content) -> some View { content.font(.body.monospaced()).padding(.horizontal, 12).padding(.vertical, 11).background(Omp.flate, in: .rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).stroke(Omp.strek) } }
}
/// Hovedknapp med ramme, som i omp.
struct Ompknapp: ButtonStyle {
    @Environment(\.isEnabled) private var paa
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.bold().foregroundStyle(Omp.blaa).frame(maxWidth: .infinity, minHeight: 46).background(Omp.blaa.opacity(configuration.isPressed ? 0.25 : 0.06), in: .rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).stroke(Omp.blaa) }.opacity(paa ? 1 : 0.4)
    }
}
/// Faner som på nettsiden, i stedet for telefonens egne.
struct Faner<V: Hashable>: View {
    let navn: String; @Binding var valgt: V; let valg: [(V, String)]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(valg, id: \.0) { v, n in
                Button { valgt = v } label: { Text(n).font(.footnote.monospaced()).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(v == valgt ? Omp.blaa : Omp.tekst).frame(maxWidth: .infinity, minHeight: 40).background(v == valgt ? Omp.blaa.opacity(0.14) : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityAddTraits(v == valgt ? .isSelected : [])
            }
        }.padding(3).overlay { RoundedRectangle(cornerRadius: 8).stroke(Omp.strek) }.accessibilityElement(children: .contain).accessibilityLabel(navn)
    }
}
#if os(iOS)
/// Titlene øverst følger ikke skriften ellers, så de settes for hele appen.
@MainActor func ompTitler() {
    func skrift(_ s: UIFont.TextStyle) -> UIFont { let d = UIFontDescriptor.preferredFontDescriptor(withTextStyle: s); return UIFont(descriptor: (d.withDesign(.monospaced) ?? d).withSymbolicTraits(.traitBold) ?? d, size: 0) }
    UINavigationBar.appearance().largeTitleTextAttributes = [.font: skrift(.title2)]
    UINavigationBar.appearance().titleTextAttributes = [.font: skrift(.subheadline)]
}
#endif
extension View {
    /// Mørk flate og fast bredde på bokstavene, på alle sider.
    func ompside() -> some View { scrollContentBackground(.hidden).background(Omp.bunn).foregroundStyle(Omp.tekst).fontDesign(.monospaced) }
    func ompfelt() -> some View { modifier(Ompfelt()) }
}
/// Ordene som aldri skal på nett. Må fylles ut før AI-en får internett.
struct VernordView: View {
    @Environment(Tilstand.self) private var t
    @Environment(\.dismiss) private var lukk
    @State private var tekst = ""; @State private var feil: String?; @State private var hentet = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Skriv ett per linje: navnet ditt, adresse, telefon, firma, brukernavn. Oppgaver med internett blir nektet hvis de inneholder noe av det. E-post, telefonnummer, fødselsnummer og passord stoppes uansett.").foregroundStyle(Omp.svak)
                TextField("Fullt navn\nadresse\ntelefonnummer", text: $tekst, axis: .vertical).lineLimit(6...16).autocorrectionDisabled().ompfelt().disabled(!hentet)
                Text("Listen lagres kryptert, og AI-en får aldri se den.").font(.caption).foregroundStyle(Omp.svak)
                if let feil { Text(feil).foregroundStyle(Omp.rod) }
                Button("Lagre") { Task { await lagre() } }.buttonStyle(Ompknapp()).disabled(!hentet)
            }.font(.footnote).padding()
        }.ompside().navigationTitle("Aldri på nett")
        .task { do { let l: [String] = try await t.api.kall("GET", "/vernord"); tekst = l.joined(separator: "\n"); hentet = true } catch { feil = error.localizedDescription } }
    }
    private func lagre() async {
        let o = tekst.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if o.contains(where: { $0.count < 3 }) { feil = "Hvert ord må ha minst tre tegn."; return }
        do { let _: [String] = try await t.api.kall("PUT", "/vernord", ["ord": o]); lukk() } catch { feil = error.localizedDescription }
    }
}
