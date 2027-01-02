import Foundation

/// Sites that said they get too many requests (HTTP 429), and when to ask them again.
struct SiteRests: Equatable {
    private struct Rest: Equatable {
        var until: Date
        var refusals: Int
    }

    private var rests: [String: Rest] = [:]
    /// Asked for one page at a time from now on.
    private(set) var gentle: Set<String> = []

    static let mostRefusals = 5
    /// Waiting longer than this by itself would look like the app is stuck.
    static let longestWait: Double = 600

    /// Returns false when it's no use to go on by itself. `wait` is what the site asked for, in seconds.
    mutating func refused(by site: String, wait: Double?, now: Date = Date()) -> Bool {
        let refusals = (rests[site]?.refusals ?? 0) + 1
        gentle.insert(site)
        guard refusals <= Self.mostRefusals, (wait ?? 0) <= Self.longestWait else {
            rests[site] = nil
            return false
        }
        // 30 seconds, then a minute, two, four and eight.
        let seconds = wait ?? 30 * pow(2, Double(refusals - 1))
        rests[site] = Rest(until: now.addingTimeInterval(max(seconds, 0)), refusals: refusals)
        return true
    }

    /// The site sent something again.
    mutating func worked(_ site: String) { rests[site] = nil }

    mutating func clear() { rests = [:] }

    /// Nil when the site may be asked now.
    func end(for site: String, now: Date = Date()) -> Date? {
        guard let until = rests[site]?.until, until > now else { return nil }
        return until
    }
}

extension HTTPURLResponse {
    /// How many seconds the site asks to wait: it sends a number or a date.
    var secondsToWait: Double? { value(forHTTPHeaderField: "Retry-After").flatMap { Self.seconds(inRetryAfter: $0) } }

    static func seconds(inRetryAfter text: String, now: Date = Date()) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let seconds = Double(trimmed) { return seconds.isFinite && seconds >= 0 ? seconds : nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: trimmed).map { max($0.timeIntervalSince(now), 0) }
    }
}
