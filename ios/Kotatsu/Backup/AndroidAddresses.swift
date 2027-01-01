import Foundation

/// Some sites are read through another door here than on Android, so the same title or chapter has another name.
/// Translates between the two for backups. Every other site uses the same address in both apps.
enum AndroidAddresses {
    private static let iken: Set = ["HIVECOMIC", "VORTEXSCANS"]
    private static let heanCMS: Set = ["OMEGASCANS"]
    private static let mangAdventure: Set = ["ARCRELIGHT", "ASSORTEDSCANS"]
    private static let guya = ["GUYACUBARI": "guya.cubari.moe", "DANKE": "danke.moe", "MAHOUSHOUJOBU": "mahoushoujobu.com"]
    private static let pizzaReader: Set = ["FMTEAM", "GTOTHEGREATSITE", "HASTATEAM", "HASTATEAM_READER", "HNISCANTRAD", "LUPITEAM", "PHOENIXSCANS", "TUTTOANIMEMANGA"]

    private static func last(_ address: String) -> String { address.split(separator: "/").last.map(String.init) ?? address }

    /// A title's id here, from what an Android backup has.
    static func mangaID(source: String, url: String, androidID: Int64, publicURL: String) -> String {
        // Already one of ours.
        if url.contains("|") { return url }
        if iken.contains(source) { return "\(androidID)|\(last(url))" }
        if heanCMS.contains(source) { return Int64(url) == nil || publicURL.isEmpty ? url : "\(url)|\(last(publicURL))" }
        if source == "REMANGA" || mangAdventure.contains(source) || guya[source] != nil { return last(url) }
        if pizzaReader.contains(source), url.hasPrefix("/api/") { return String(url.dropFirst(4)) }
        return url
    }

    /// The other way round, for a backup that Android can read.
    static func android(source: String, mangaID id: String) -> (id: Int64, url: String) {
        func hashed(_ url: String) -> (id: Int64, url: String) { (AndroidUID.generate(source: source, url: url), url) }
        let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
        if parts.count == 2, let number = Int64(parts[0]) {
            if iken.contains(source) { return (number, "/series/" + parts[1]) }
            if heanCMS.contains(source) { return (AndroidUID.generate(source: source, number: number), parts[0]) }
        }
        if source == "REMANGA" { return hashed("/manga/" + id) }
        if mangAdventure.contains(source) { return (AndroidUID.generate(source: source, url: id), "/reader/\(id)/") }
        if let host = guya[source] { return hashed("https://\(host)/api/series/\(id)") }
        if pizzaReader.contains(source) { return hashed("/api" + id) }
        if source == "FLAMECOMICS" || source.hasPrefix("WEBTOONS_"), let number = Int64(id) { return (AndroidUID.generate(source: source, number: number), id) }
        return hashed(id)
    }

    /// The codes Android may have for a chapter. The likeliest comes first.
    static func chapterCodes(source: String, chapterID id: String, host: String?) -> [Int64] {
        var codes: [Int64] = []
        func add(_ url: String) { codes.append(AndroidUID.generate(source: source, url: url)) }
        if source.hasPrefix("WEBTOONS_"), let items = URLComponents(string: id)?.queryItems,
           let title = items.first(where: { $0.name == "title_no" })?.value, let episode = items.first(where: { $0.name == "episode_no" })?.value {
            add("\(title)-\(episode)")
        }
        if source == "REMANGA" || mangAdventure.contains(source), let number = Int64(id) { codes.append(AndroidUID.generate(source: source, number: number)) }
        if pizzaReader.contains(source) { add("/api" + id) }
        if source == "KOMIIC" { add(last(id)) }
        if let host = guya[source] {
            let parts = id.split(separator: "|", maxSplits: 1)
            if parts.count == 2 { add("https://\(host)/api/series/\(parts[0])/\(parts[1])") }
        }
        let urls = BackupManager.candidateURLs(for: id)
        urls.forEach(add)
        // A few sites keep the whole address there.
        if let host { urls.filter { $0.hasPrefix("/") }.forEach { add("https://" + host + $0) } }
        return codes
    }
}
