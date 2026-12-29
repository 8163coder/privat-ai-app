import Foundation
import Security

struct Samtale: Codable, Identifiable, Hashable { let id: String; var tittel: String; var endret: Double }
struct Melding: Codable, Identifiable, Hashable { let id: Int; let rolle: String; var tekst: String; var avbrutt: Bool }
struct Vedlegg: Identifiable, Hashable { let id = UUID(); let navn: String; var tekst = ""; var kuttet = false; var laster = true }
struct Filtekst: Codable { let tekst: String; let kuttet: Bool }
struct FullSamtale: Codable { let id: String; let tittel: String; let meldinger: [Melding]; let svarer: Bool }
struct Innlogging: Codable { let token: String; let navn: String; let admin: Bool; let gjenopprettingskode: String? }
struct Meg: Codable { let navn: String; let admin: Bool }
struct Enhet: Codable, Identifiable { let id: Int; let enhet: String; let sist: Double; let denne: Bool }
struct Bruker: Codable, Identifiable { let id: Int; let navn: String; let admin: Int; let sperret: Int }
struct Invitasjon: Codable { let kode: String; let timer: Int }
struct Tomt: Codable {}

struct APIFeil: LocalizedError, Equatable {
    let kode: Int; let tekst: String
    var errorDescription: String? { tekst }
    static let nett = APIFeil(kode: 0, tekst: "Får ikke kontakt med serveren. Sjekk nettet og prøv igjen.")
}
enum Hendelse: Equatable { case status(String), info(String), tekst(String), slutt(status: String, feil: String?) }

/// Token ligger bare i nøkkelringen på denne enheten, og følger ikke med i sikkerhetskopier.
enum Nokkelring {
    private static let sok: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "privat-ai", kSecAttrAccount as String: "token"]
    static func les() -> String? {
        var ut: CFTypeRef?
        let q = sok.merging([kSecReturnData as String: true]) { a, _ in a }
        guard SecItemCopyMatching(q as CFDictionary, &ut) == errSecSuccess, let d = ut as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    @discardableResult static func lagre(_ t: String?) -> Bool {
        SecItemDelete(sok as CFDictionary)
        guard let t else { return true }
        let q = sok.merging([kSecValueData as String: Data(t.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { a, _ in a }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

struct API {
    static let standard = URL(string: "https://chat.elm-as.com")!
    var base = API.standard
    var token: String?
    static let okt: URLSession = {
        let k = URLSessionConfiguration.ephemeral   // ingenting mellomlagres på disk
        k.timeoutIntervalForRequest = 60; k.timeoutIntervalForResource = 3600; k.waitsForConnectivity = false
        return URLSession(configuration: k)
    }()

    private func foresporsel(_ metode: String, _ sti: String, _ kropp: [String: Any]?) throws -> URLRequest {
        guard let u = URL(string: "/api" + sti, relativeTo: base) else { throw APIFeil.nett }
        var r = URLRequest(url: u); r.httpMethod = metode
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let kropp { r.httpBody = try JSONSerialization.data(withJSONObject: kropp); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }
    private static func feil(_ d: Data, _ svar: URLResponse) -> APIFeil? {
        guard let h = svar as? HTTPURLResponse else { return .nett }
        if (200..<300).contains(h.statusCode) { return nil }
        let t = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["detail"] as? String
        return APIFeil(kode: h.statusCode, tekst: t ?? (h.statusCode >= 500 ? "Serveren er utilgjengelig akkurat nå. Prøv igjen om litt." : "Noe gikk galt (\(h.statusCode))."))
    }
    /// Serveren gjør filen om til tekst. Selve filen lagres ikke.
    func lesFil(_ navn: String, _ data: Data) async throws -> Filtekst {
        var tegn = CharacterSet.alphanumerics; tegn.insert(charactersIn: "-._~")
        var r = try foresporsel("POST", "/les-fil?navn=" + (navn.addingPercentEncoding(withAllowedCharacters: tegn) ?? "fil"), nil)
        r.httpBody = data; r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return try await utfor(r)
    }
    private func sjekk(_ d: Data, _ s: URLResponse) throws { if let f = API.feil(d, s) { throw f } }
    /// Filer til AI-maskinen sendes rått fra disk, så store filer ikke fyller minnet.
    func sendFil(_ oppgave: String, _ u: URL) async throws {
        let apen = u.startAccessingSecurityScopedResource(); defer { if apen { u.stopAccessingSecurityScopedResource() } }
        let n = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if n > 95_000_000 { throw APIFeil(kode: 413, tekst: "\(u.lastPathComponent) er for stor. Grensen er 95 MB.") }
        var tegn = CharacterSet.alphanumerics; tegn.insert(charactersIn: "-._~")
        var r = try foresporsel("POST", "/oppgaver/\(oppgave)/filer?navn=" + (String(u.lastPathComponent.prefix(120)).addingPercentEncoding(withAllowedCharacters: tegn) ?? "fil"), nil)
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type"); r.timeoutInterval = 600
        do { let (d, s) = try await API.okt.upload(for: r, fromFile: u); try sjekk(d, s) } catch let f as APIFeil { throw f } catch is CancellationError { throw CancellationError() } catch { throw APIFeil.nett }
    }
    func hentFil(_ oppgave: String, _ fil: String) async throws -> Data {
        do { let (d, s) = try await API.okt.data(for: try foresporsel("GET", "/oppgaver/\(oppgave)/filer/\(fil)", nil)); try sjekk(d, s); return d } catch let f as APIFeil { throw f } catch is CancellationError { throw CancellationError() } catch { throw APIFeil.nett }
    }
    /// Hendelsene fra en oppgave, én JSON per linje. Slutter når oppgaven er ferdig.
    func raa(_ sti: String) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { k in
            let o = Task {
                do {
                    let (b, s) = try await API.okt.bytes(for: try foresporsel("GET", sti, nil))
                    if let h = s as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { var d = Data(); for try await x in b { d.append(x); if d.count > 20_000 { break } }; throw API.feil(d, s) ?? .nett }
                    for try await l in b.lines where l.hasPrefix("data: ") { if let d = try? JSONSerialization.jsonObject(with: Data(l.dropFirst(6).utf8)) as? [String: Any] { k.yield(d) } }
                    k.finish()
                } catch let f as APIFeil { k.finish(throwing: f) }
                catch { k.finish(throwing: Task.isCancelled ? CancellationError() : APIFeil.nett) }
            }
            k.onTermination = { _ in o.cancel() }
        }
    }
    func kall<T: Decodable>(_ metode: String, _ sti: String, _ kropp: [String: Any]? = nil, som: T.Type = T.self) async throws -> T {
        try await utfor(try foresporsel(metode, sti, kropp))
    }
    private func utfor<T: Decodable>(_ r: URLRequest) async throws -> T {
        do {
            let (d, s) = try await API.okt.data(for: r)
            if let f = API.feil(d, s) { throw f }
            return try JSONDecoder().decode(T.self, from: d)
        } catch let f as APIFeil { throw f }
        catch is CancellationError { throw CancellationError() }
        catch { if (error as? URLError)?.code == .cancelled { throw CancellationError() }; throw APIFeil.nett }
    }
    /// Leser svaret bit for bit. Kaster `APIFeil.nett` hvis forbindelsen ryker før «slutt».
    func strom(_ metode: String, _ sti: String, _ kropp: [String: Any]? = nil) -> AsyncThrowingStream<Hendelse, Error> {
        AsyncThrowingStream { k in
            let o = Task {
                do {
                    let (b, s) = try await API.okt.bytes(for: try foresporsel(metode, sti, kropp))
                    if let h = s as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                        var d = Data(); for try await x in b { d.append(x); if d.count > 20_000 { break } }
                        throw API.feil(d, s) ?? .nett
                    }
                    var navn = ""
                    for try await l in b.lines {
                        if l.hasPrefix("event: ") { navn = String(l.dropFirst(7)) }
                        else if l.hasPrefix("data: "), let h = API.tolk(navn, Data(l.dropFirst(6).utf8)) {
                            k.yield(h); if case .slutt = h { k.finish(); return }
                        }
                    }
                    throw APIFeil.nett
                } catch let f as APIFeil { k.finish(throwing: f) }
                catch { k.finish(throwing: Task.isCancelled ? CancellationError() : APIFeil.nett) }
            }
            k.onTermination = { _ in o.cancel() }
        }
    }
    static func tolk(_ navn: String, _ d: Data) -> Hendelse? {
        let v = try? JSONSerialization.jsonObject(with: d, options: .fragmentsAllowed)
        switch navn {
        case "status": return (v as? String).map(Hendelse.status)
        case "info": return (v as? String).map(Hendelse.info)
        case "tekst": return (v as? String).map(Hendelse.tekst)
        case "slutt": guard let o = v as? [String: Any], let s = o["status"] as? String else { return nil }; return .slutt(status: s, feil: o["feil"] as? String)
        default: return nil
        }
    }
}
