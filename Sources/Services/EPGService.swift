import Foundation
import SwiftUI

/// Un programma della guida EPG (orari in secondi Unix).
struct EPGProgramme: Hashable {
    let start: TimeInterval
    let stop: TimeInterval
    let title: String
}

/// Indice immutabile costruito dal file XMLTV.
struct EPGIndex {
    var programmes: [String: [EPGProgramme]] = [:]   // id canale -> programmi ordinati per inizio
    var byId: [String: String] = [:]                 // id in minuscolo -> id reale
    var byName: [String: String] = [:]               // nome normalizzato -> id reale

    var isEmpty: Bool { programmes.isEmpty }
}

/// EPG "in onda ora" per i canali Live.
/// - Ricava l'URL XMLTV dalla lista M3U salvata (endpoint Xtream `xmltv.php`).
/// - Scarica la guida in background, la salva nei Documenti e la ricarica ogni 6 ore.
@MainActor
final class EPGService: ObservableObject {
    /// Cambia ogni minuto (e dopo ogni aggiornamento) per ridisegnare la voce "in onda".
    @Published private(set) var tick = Date()
    @Published private(set) var isSyncing = false

    private var index = EPGIndex()
    private var resolveCache: [String: String] = [:]
    private var missCache: Set<String> = []
    private var timer: Timer?

    private let savedUrlKey = "tessytv_saved_m3u_url"
    private let lastSyncKey = "tessytv_last_epg_sync"
    private let refreshInterval: TimeInterval = 6 * 3600
    private let cacheURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        cacheURL = docs.appendingPathComponent("tessytv_epg.xml")
        loadCachedGuide()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.tick = Date()
                self.syncIfNeeded()
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self?.syncIfNeeded()
        }
    }

    // MARK: - Interrogazione

    /// Programma in onda e successivo per un canale (identificato dal titolo).
    func nowNext(for channelTitle: String, at date: Date = Date()) -> (now: EPGProgramme?, next: EPGProgramme?) {
        guard !index.isEmpty, let cid = resolve(channelTitle), let list = index.programmes[cid], !list.isEmpty else {
            return (nil, nil)
        }
        let t = date.timeIntervalSince1970
        // ricerca binaria: ultimo programma con start <= t
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if list[mid].start <= t { lo = mid + 1 } else { hi = mid }
        }
        let i = lo - 1
        let current: EPGProgramme? = (i >= 0 && list[i].start <= t && t < list[i].stop) ? list[i] : nil
        let next: EPGProgramme? = (i + 1 < list.count) ? list[i + 1] : nil
        return (current, next)
    }

    func nowPlaying(for channelTitle: String) -> EPGProgramme? {
        nowNext(for: channelTitle).now
    }

    private func resolve(_ title: String) -> String? {
        if let hit = resolveCache[title] { return hit }
        if missCache.contains(title) { return nil }
        let key = EPGService.normalizeName(title)
        if let cid = index.byName[key] {
            resolveCache[title] = cid
            return cid
        }
        missCache.insert(title)
        return nil
    }

    // MARK: - Sincronizzazione

    func syncIfNeeded(force: Bool = false) {
        guard !isSyncing else { return }
        let last = UserDefaults.standard.double(forKey: lastSyncKey)
        let stale = Date().timeIntervalSince1970 - last > refreshInterval
        guard force || stale || index.isEmpty else { return }
        guard let url = epgURL() else { return }

        isSyncing = true
        Task {
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 120
                req.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: req)
                let parsed = await Task.detached(priority: .utility) {
                    EPGService.parse(data: data)
                }.value
                if !parsed.isEmpty {
                    try? data.write(to: cacheURL, options: .atomic)
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastSyncKey)
                    apply(parsed)
                }
            } catch {
                print("EPG: aggiornamento guida non riuscito: \(error.localizedDescription)")
            }
            isSyncing = false
        }
    }

    private func loadCachedGuide() {
        let url = cacheURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        Task {
            let parsed = await Task.detached(priority: .utility) { () -> EPGIndex in
                guard let data = try? Data(contentsOf: url) else { return EPGIndex() }
                return EPGService.parse(data: data)
            }.value
            if !parsed.isEmpty && index.isEmpty {
                apply(parsed)
            }
        }
    }

    private func apply(_ newIndex: EPGIndex) {
        index = newIndex
        resolveCache = [:]
        missCache = []
        tick = Date()
    }

    /// URL XMLTV derivato dalla lista M3U salvata (formato Xtream `get.php?username=..&password=..`).
    private func epgURL() -> URL? {
        guard let saved = UserDefaults.standard.string(forKey: savedUrlKey),
              var comps = URLComponents(string: saved.trimmingCharacters(in: .whitespacesAndNewlines)),
              comps.path.lowercased().hasSuffix("get.php") else { return nil }
        let items = comps.queryItems ?? []
        guard let user = items.first(where: { $0.name == "username" })?.value, !user.isEmpty else { return nil }
        let pwd = items.first(where: { $0.name == "password" })?.value ?? ""
        comps.path = String(comps.path.dropLast("get.php".count)) + "xmltv.php"
        comps.queryItems = [URLQueryItem(name: "username", value: user), URLQueryItem(name: "password", value: pwd)]
        return comps.url
    }

    // MARK: - Normalizzazione nomi

    nonisolated static func normalizeName(_ name: String) -> String {
        var s = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // prefissi tipo "IT: " / "IT | "
        s = s.replacingOccurrences(of: #"^[a-z]{2}\s*[:|\-]\s*"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b(fhd|uhd|hd|sd|4k|hevc|h265|1080p?|720p?|backup|bk)\b"#, with: " ", options: .regularExpression)
        return s.replacingOccurrences(of: "[^a-z0-9]+", with: "", options: .regularExpression)
    }

    nonisolated static func normalizeId(_ cid: String) -> String {
        let stripped = cid.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\.[A-Za-z]{2,3}$"#, with: "", options: .regularExpression)
        return normalizeName(stripped)
    }

    // MARK: - Parsing XMLTV

    nonisolated static func parse(data: Data) -> EPGIndex {
        let delegate = XMLTVParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        var idx = EPGIndex()
        let now = Date().timeIntervalSince1970
        let windowStart = now - 3600
        for (cid, list) in delegate.programmes {
            let kept = list.filter { $0.stop > windowStart }.sorted { $0.start < $1.start }
            if !kept.isEmpty { idx.programmes[cid] = kept }
        }
        let allIds = Array(idx.programmes.keys) + delegate.channels.map { $0.id }
        for cid in allIds {
            if idx.byId[cid.lowercased()] == nil { idx.byId[cid.lowercased()] = cid }
            let n = normalizeId(cid)
            if !n.isEmpty, idx.byName[n] == nil { idx.byName[n] = cid }
        }
        for ch in delegate.channels {
            let n = normalizeName(ch.name)
            if !n.isEmpty, idx.byName[n] == nil { idx.byName[n] = ch.id }
        }
        return idx
    }
}

/// Delegate SAX per i file XMLTV (<channel>/<display-name> e <programme>/<title>).
private final class XMLTVParserDelegate: NSObject, XMLParserDelegate {
    var channels: [(id: String, name: String)] = []
    var programmes: [String: [EPGProgramme]] = [:]

    private var currentChannelId: String?
    private var progChannel: String?
    private var progStart: TimeInterval?
    private var progStop: TimeInterval?
    private var progTitle: String?
    private var text = ""
    private var capturing = false

    private lazy var tzFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMddHHmmss Z"
        return f
    }()
    private lazy var localFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    private func parseTime(_ value: String?) -> TimeInterval? {
        guard let v = value?.trimmingCharacters(in: .whitespaces), v.count >= 14 else { return nil }
        let base = String(v.prefix(14))
        let rest = v.dropFirst(14).trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty, let tz = rest.split(separator: " ").first,
           let d = tzFormatter.date(from: base + " " + String(tz)) {
            return d.timeIntervalSince1970
        }
        return localFormatter.date(from: base)?.timeIntervalSince1970
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "channel":
            currentChannelId = attributeDict["id"]
        case "display-name":
            if currentChannelId != nil { text = ""; capturing = true }
        case "programme":
            progChannel = attributeDict["channel"]
            progStart = parseTime(attributeDict["start"])
            progStop = parseTime(attributeDict["stop"])
            progTitle = nil
        case "title":
            if progChannel != nil && progTitle == nil { text = ""; capturing = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "display-name":
            if capturing, let cid = currentChannelId {
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { channels.append((id: cid, name: name)) }
            }
            capturing = false
        case "channel":
            currentChannelId = nil
        case "title":
            if capturing {
                progTitle = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            capturing = false
        case "programme":
            if let cid = progChannel, let s = progStart, let e = progStop,
               let t = progTitle, !t.isEmpty {
                programmes[cid, default: []].append(EPGProgramme(start: s, stop: e, title: t))
            }
            progChannel = nil; progStart = nil; progStop = nil; progTitle = nil
        default:
            break
        }
    }
}
