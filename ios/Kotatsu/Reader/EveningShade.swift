import SwiftUI

/// Makes pages warmer and darker in the evening, on top of the reader's own color filter.
enum EveningShade {
    static let isOnKey = "kotatsu.reader.evening.v1"
    static let fromKey = "kotatsu.reader.evening-from.v1"
    static let toKey = "kotatsu.reader.evening-to.v1"
    static let defaultFrom = 21
    static let defaultTo = 7

    /// `from` and `to` are hours; the evening usually runs past midnight. The same hour twice means all day.
    static func isEvening(hour: Int, from: Int, to: Int) -> Bool {
        if from == to { return true }
        return from < to ? (from..<to).contains(hour) : hour >= from || hour < to
    }

    static func label(hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

struct EveningShadeModifier: ViewModifier {
    @AppStorage(EveningShade.isOnKey) private var isOn = false
    @AppStorage(EveningShade.fromKey) private var from = EveningShade.defaultFrom
    @AppStorage(EveningShade.toKey) private var to = EveningShade.defaultTo

    func body(content: Content) -> some View {
        content.overlay {
            if isOn {
                // Checked every minute, so it also comes on in the middle of a chapter.
                TimelineView(.everyMinute) { context in
                    if EveningShade.isEvening(hour: Calendar.current.component(.hour, from: context.date), from: from, to: to) {
                        Color(red: 0.82, green: 0.66, blue: 0.48)
                    }
                }
                .blendMode(.multiply)
                .allowsHitTesting(false)
                .ignoresSafeArea()
            }
        }
    }
}

struct EveningShadeSettings: View {
    @AppStorage(EveningShade.isOnKey) private var isOn = false
    @AppStorage(EveningShade.fromKey) private var from = EveningShade.defaultFrom
    @AppStorage(EveningShade.toKey) private var to = EveningShade.defaultTo

    var body: some View {
        Section {
            Toggle("Warmer and darker in the evening", isOn: $isOn)
            if isOn {
                hourPicker("From", $from)
                hourPicker("Until", $to)
            }
        } header: {
            Text("Evening")
        } footer: {
            Text("Takes the glare off white pages at night, only while reading.")
        }
    }

    private func hourPicker(_ title: String, _ hour: Binding<Int>) -> some View {
        Picker(title, selection: hour) {
            ForEach(0..<24, id: \.self) { Text(EveningShade.label(hour: $0)).tag($0) }
        }
    }
}
