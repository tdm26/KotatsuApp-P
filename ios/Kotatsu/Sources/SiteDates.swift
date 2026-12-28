import Foundation

/// Chapter dates on WordPress sites: either relative ("2 days ago") or in the site's pattern.
enum WordPressDates {
    static func parse(_ raw: String?, pattern: String?, language: String, now: Date = Date()) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let relative = relativeDate(raw.lowercased(), now: now) { return relative }
        // Digits mean a date; anything else is a label such as "New".
        guard raw.contains(where: \.isNumber) else { return nil }
        let locales = [language == "multi" ? "en_US_POSIX" : language, "en_US_POSIX"]
        for pattern in [pattern ?? "MMMM d, yyyy"] + commonPatterns {
            for locale in locales {
                guard let date = formatter(pattern, locale: locale).date(from: raw) else { continue }
                // Two-digit years read as "yyyy" and the like: another pattern fits better.
                guard let year = gregorian.dateComponents([.year], from: date).year, year >= 1950 else { continue }
                // Thai sites may count years the Buddhist way, 543 ahead.
                return year > 2400 ? gregorian.date(byAdding: .year, value: -543, to: date) : date
            }
        }
        return nil
    }

    /// Sites change how they write dates. None of these can be mistaken for another one.
    private static let commonPatterns = ["MMMM d, yyyy", "d MMMM yyyy", "d MMMM, yyyy", "d 'de' MMMM 'de' yyyy", "yyyy-MM-dd", "yyyy/MM/dd", "dd.MM.yyyy"]
    private static let gregorian = Calendar(identifier: .gregorian)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]

    /// Kept, because making one for every chapter is slow on titles with thousands of them.
    private static func formatter(_ pattern: String, locale: String) -> DateFormatter {
        lock.withLock {
            let key = locale + "|" + pattern
            if let found = formatters[key] { return found }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: locale)
            // Otherwise the phone's own calendar counts, or for Thai the Buddhist one.
            formatter.calendar = gregorian
            formatter.dateFormat = pattern
            formatters[key] = formatter
            return formatter
        }
    }

    // MARK: "2 days ago"

    private static let today: Set<String> = ["today", "hoy", "hoje", "bugün", "oggi", "heute", "dzisiaj", "dziś", "сегодня", "اليوم", "الآن", "วันนี้", "今天", "今日", "오늘"]
    private static let todayPhrases = ["just now", "aujourd'hui", "aujourd’hui", "hari ini", "baru saja", "hôm nay"]
    private static let yesterday: Set<String> = ["yesterday", "ayer", "ontem", "hier", "dün", "kemarin", "ieri", "gestern", "wczoraj", "вчера", "أمس", "เมื่อวาน", "昨天", "昨日", "어제"]
    private static let agoWords: Set<String> = ["ago", "hace", "há", "atrás", "atras", "lalu", "önce", "temu", "fa", "vor"]
    private static let agoPhrases = ["il y a", "منذ", "قبل", "แล้ว", "trước", "назад", "前", "전"]

    /// How the words for each unit start. The longest one that fits counts, so "minggu" (week) isn't "min" (minute).
    private static let unitStarts: [(unit: Calendar.Component, starts: [String])] = [
        (.second, ["sec", "seg", "sek", "detik", "san", "giây", "секунд", "วินาที", "ثاني", "ثوان", "秒", "초"]),
        (.minute, ["min", "menit", "dak", "phút", "мин", "นาที", "دقيق", "دقائق", "分", "분"]),
        (.hour, ["hour", "hr", "hora", "heure", "jam", "saat", "giờ", "час", "ชั่วโมง", "ساع", "godz", "stunde", "ora", "ore", "時間", "小时", "小時", "시간"]),
        (.day, ["day", "día", "dia", "jour", "hari", "gün", "ngày", "день", "дн", "วัน", "يوم", "أيام", "ايام", "dzień", "dni", "giorn", "tag", "日", "天", "일"]),
        (.weekOfYear, ["week", "semana", "semaine", "minggu", "hafta", "tuần", "недел", "สัปดาห์", "อาทิตย์", "أسبوع", "اسبوع", "أسابيع", "اسابيع",
                       "tydz", "tyg", "settiman", "woche", "週", "周", "주"]),
        (.month, ["month", "monat", "mes", "mês", "mois", "bulan", "ay", "tháng", "месяц", "เดือน", "شهر", "أشهر", "اشهر", "شهور", "miesi",
                  "月", "ヶ月", "か月", "ケ月", "カ月", "个月", "個月", "개월", "달"]),
        (.year, ["year", "año", "ano", "an", "tahun", "yıl", "năm", "год", "лет", "ปี", "سن", "عام", "أعوام", "rok", "lat", "jahr", "年", "년"])
    ]

    private static func unitNamed(_ word: String) -> Calendar.Component? {
        var best: (unit: Calendar.Component, length: Int)?
        for (unit, starts) in unitStarts {
            for start in starts where start.count > best?.length ?? 0 && word.hasPrefix(start) { best = (unit, start.count) }
        }
        return best?.unit
    }

    /// Takes lowercase text.
    static func relativeDate(_ text: String, now: Date) -> Date? {
        let words = text.split { !$0.isLetter }.map(String.init)
        if words.contains(where: today.contains) || todayPhrases.contains(where: text.contains) { return now }
        if words.contains(where: yesterday.contains) || text.contains("hôm qua") { return gregorian.date(byAdding: .day, value: -1, to: now) }
        guard words.contains(where: agoWords.contains) || agoPhrases.contains(where: text.contains) else { return nil }
        // "3 days": the word after the number. Without one ("an hour ago") the last word that is a unit.
        if let start = text.firstIndex(where: \.isNumber) {
            let end = text[start...].firstIndex { !$0.isNumber } ?? text.endIndex
            let number = text[start..<end].reduce(0) { min($0, 100_000) * 10 + ($1.wholeNumberValue ?? 0) }
            guard let unit = text[end...].split(whereSeparator: { !$0.isLetter }).lazy.compactMap({ unitNamed(String($0)) }).first else { return nil }
            return gregorian.date(byAdding: unit, value: -number, to: now)
        }
        guard let word = words.last(where: { unitNamed($0) != nil }), let unit = unitNamed(word) else { return nil }
        // Arabic has a form of its own for two of something.
        return gregorian.date(byAdding: unit, value: word.hasSuffix("ين") ? -2 : -1, to: now)
    }
}
