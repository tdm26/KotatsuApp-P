import Foundation

/// What a site says about whether a title goes on, whatever its language.
enum SiteStatus: String {
    case ongoing = "Ongoing", completed = "Completed", hiatus = "On hiatus", cancelled = "Cancelled", upcoming = "Upcoming"

    init?(_ text: String?) {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), let found = Self.known[text] else { return nil }
        self = found
    }

    /// The words sites put in front of the status.
    static func isLabel(_ text: String) -> Bool {
        let text = text.lowercased()
        return ["status", "statut", "estado", "situação", "durum", "stato", "статус", "trạng thái", "tình trạng", "الحالة", "สถานะ", "状态", "狀態", "상태"].contains(where: text.contains)
    }

    private static let known: [String: SiteStatus] = {
        let words: [(SiteStatus, [String])] = [
            (.ongoing, ["ongoing", "on going", "on-going", "publishing", "releasing", "updating", "en curso", "en emisión", "en emision", "publicándose", "publicandose",
                        "activo", "ativo", "em andamento", "em lançamento", "lançando", "em curso", "en cours", "en cours de publication", "in corso",
                        "devam ediyor", "devam edi̇yor", "devam ediyor.", "güncel", "berjalan", "продолжается", "онгоинг", "выпускается", "trwa", "w trakcie",
                        "đang tiến hành", "đang cập nhật", "đang ra", "مستمرة", "مستمر", "مستمره", "กำลังดำเนินการ", "ยังไม่จบ", "ต่อเนื่อง", "连载中", "連載中", "進行中", "연재중", "연재"]),
            (.completed, ["completed", "complete", "finished", "ended", "end", "completo", "completa", "completado", "completada", "concluído", "concluido", "concluída", "finalizado",
                          "finalizada", "terminado", "terminé", "terminée", "fini", "complet", "completato", "concluso", "finito", "tamamlandı", "tamamlandi", "tamamlandi̇", "bitti", "bi̇tti̇",
                          "final", "fi̇nal", "tamat", "selesai", "завершен", "завершён", "завершено", "завершена", "zakończone", "zakończona", "hoàn thành", "đã hoàn thành",
                          "مكتمل", "مكتملة", "مكتمله", "منتهية", "จบแล้ว", "จบ", "已完结", "完结", "完結", "完了", "완결"]),
            (.hiatus, ["hiatus", "on hiatus", "on hold", "on-hold", "paused", "en pausa", "pausado", "pausada", "pausa", "em pausa", "hiato", "em hiato", "en pause", "in pausa",
                       "ara verildi", "ara veri̇ldi̇", "заморожен", "приостановлен", "tạm ngưng", "tạm dừng", "متوقف", "متوقفة", "متوقفه", "หยุดชั่วคราว", "휴재"]),
            (.cancelled, ["cancelled", "canceled", "dropped", "abandoned", "discontinued", "cancelado", "cancelada", "abandonado", "abandonada", "abandonné", "abandonnée", "annulé",
                          "droppato", "cancellato", "interrotto", "iptal", "i̇ptal", "iptal edildi", "i̇ptal edildi", "bırakıldı", "заброшен", "ملغي", "ملغية", "متروك", "ยกเลิก"]),
            (.upcoming, ["upcoming", "coming soon", "not yet released", "próximamente", "em breve", "yakında", "قادم قريبًا", "قادم قريبا"])
        ]
        return words.reduce(into: [:]) { known, entry in for word in entry.1 { known[word] = entry.0 } }
    }()
}
