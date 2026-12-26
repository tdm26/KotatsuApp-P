import SwiftUI

/// The cover's colours, fading out behind the top of a title page.
struct CoverBackdrop: View {
    static let isOnKey = "kotatsu.theme.cover-backdrop"

    let url: URL?
    @AppStorage(isOnKey) private var isOn = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var picture: UIImage?

    var body: some View {
        Color(.systemGroupedBackground)
            .overlay(alignment: .top) {
                if isOn, !reduceTransparency, let picture {
                    // Tiny and stretched, so only the colours are left.
                    Image(uiImage: picture)
                        .resizable()
                        .interpolation(.medium)
                        .frame(height: 420)
                        .blur(radius: 50, opaque: true)
                        .opacity(colorScheme == .dark ? 0.45 : 0.35)
                        .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                        .transition(.opacity)
                }
            }
            .clipped()
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .task(id: url) {
                guard isOn, let url else { return }
                let small = try? await ImageLoader.shared.image(for: url, maxWidth: 40)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { picture = small }
            }
    }
}
