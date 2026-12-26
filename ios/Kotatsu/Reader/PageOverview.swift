import SwiftUI

/// What the page slider is about to jump to: a small picture with the page's number.
struct PagePreview: View {
    let page: Page
    let count: Int

    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 6) {
            PageThumbnail(image: image)
                .frame(width: 110, height: 156)
            Text("\(page.index + 1) / \(count)")
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .task {
            // Sliding quickly passes many pages; only one that's stayed on is loaded.
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            image = try? await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: PageThumbnail.maxWidth)
        }
        .accessibilityHidden(true)
    }
}

/// Every page of the chapter as small pictures, to find a scene again.
struct PageOverview: View {
    let pages: [Page]
    let currentPage: Int
    let bookmarked: Set<Int>
    let onSelect: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 12) {
                        ForEach(pages, id: \.index) { page in
                            Button {
                                onSelect(page.index)
                                dismiss()
                            } label: {
                                PageOverviewCell(page: page, isCurrent: page.index == currentPage, isBookmarked: bookmarked.contains(page.index))
                            }
                            .buttonStyle(.plain)
                            .id(page.index)
                        }
                    }
                    .padding()
                }
                .onAppear { proxy.scrollTo(currentPage, anchor: .center) }
            }
            .navigationTitle("Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct PageOverviewCell: View {
    let page: Page
    let isCurrent: Bool
    let isBookmarked: Bool

    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 4) {
            PageThumbnail(image: image)
                .aspectRatio(0.7, contentMode: .fit)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.caption)
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(Color.accentColor, in: Circle())
                            .padding(4)
                    }
                }
            Text("\(page.index + 1)")
                .font(.caption2.monospacedDigit().weight(isCurrent ? .bold : .regular))
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
        }
        .contentShape(Rectangle())
        .task {
            // Scrolling past quickly shouldn't download every page on the way.
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard image == nil, !Task.isCancelled else { return }
            image = try? await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: PageThumbnail.maxWidth)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page.index + 1)" + (isBookmarked ? ", bookmarked" : ""))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

/// The top of a page, because webtoon pages can be many screens tall.
private struct PageThumbnail: View {
    static let maxWidth: CGFloat = 330

    let image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.2)
            .overlay(alignment: .top) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
