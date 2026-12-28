import SwiftUI

/// The page slider standing up, for the modes where the pages go down. The first page is at the top.
struct SidePageBar: View {
    @Binding var value: Double
    let pageCount: Int
    /// Called with true when a drag starts and false when it ends, like Slider's.
    let onEditing: (Bool) -> Void

    @State private var isDragging = false

    private static let knob: CGFloat = 26

    var body: some View {
        GeometryReader { space in
            let track = max(space.size.height - Self.knob, 0)
            let filled = track * CGFloat(min(max(value / Double(max(pageCount - 1, 1)), 0), 1))
            ZStack(alignment: .top) {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.secondary.opacity(0.35))
                    .frame(width: 4)
                    .padding(.vertical, Self.knob / 2)
                Capsule().fill(Color.accentColor)
                    .frame(width: 4, height: filled)
                    .padding(.top, Self.knob / 2)
                Circle().fill(.white)
                    .shadow(radius: 2)
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(y: filled)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !isDragging {
                            isDragging = true
                            onEditing(true)
                        }
                        value = Double(Self.page(at: drag.location.y - Self.knob / 2, height: track, pageCount: pageCount))
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEditing(false)
                    }
            )
        }
        .frame(width: 34)
        .frame(maxHeight: 420)
        .accessibilityElement()
        .accessibilityLabel("Page")
        .accessibilityValue("\(Int(value) + 1) of \(pageCount)")
        .accessibilityAdjustableAction { direction in
            let step: Double = direction == .increment ? 1 : -1
            onEditing(true)
            value = min(max(value + step, 0), Double(max(pageCount - 1, 0)))
            onEditing(false)
        }
    }

    /// The page for a place on the bar, `height` being the way from the first page to the last.
    static func page(at position: CGFloat, height: CGFloat, pageCount: Int) -> Int {
        guard height > 0, pageCount > 1 else { return 0 }
        return Int((min(max(position / height, 0), 1) * CGFloat(pageCount - 1)).rounded())
    }
}
