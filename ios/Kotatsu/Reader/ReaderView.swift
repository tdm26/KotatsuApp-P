import SwiftUI
import UIKit

struct ReaderView: View {
    let manga: Manga
    @StateObject private var viewModel: ReaderViewModel
    @EnvironmentObject private var settings: ReaderSettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var showControls = true
    @State private var mode: ReaderMode = .webtoon
    @State private var webtoonPosition: Int?
    @State private var sliderValue: Double = 0
    @State private var didStart = false

    init(manga: Manga, chapter: Chapter, chapters: [Chapter]?, repository: MangaRepository?, progressStore: ReadingProgressStore, downloads: DownloadManager) {
        self.manga = manga
        _viewModel = StateObject(wrappedValue: ReaderViewModel(
            manga: manga,
            chapter: chapter,
            chapters: chapters,
            repository: repository,
            progressStore: progressStore,
            downloads: downloads
        ))
    }

    var body: some View {
        ZStack {
            settings.background.color.ignoresSafeArea()

            if viewModel.isLoading {
                ProgressView("Loading pages")
                    .tint(.white)
                    .foregroundStyle(.gray)
            } else if let errorMessage = viewModel.errorMessage {
                VStack {
                    StateMessage(title: "Could not open chapter", message: errorMessage, actionTitle: "Try again") {
                        await start()
                    }
                    if let url = viewModel.verificationURL {
                        VerifyInBrowserButton(url: url) { await start() }
                            .padding(.bottom, 40)
                    }
                }
            } else if !viewModel.pages.isEmpty {
                if mode == .webtoon {
                    webtoonReader
                } else {
                    pagedReader
                }
            }

            if showControls {
                controls
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(showControls ? .automatic : .hidden)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .task {
            guard !didStart else { return }
            didStart = true
            mode = settings.mode(for: manga.key)
            await start()
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: viewModel.currentPage) { _, value in sliderValue = Double(value) }
    }

    private func start() async {
        await viewModel.load()
        webtoonPosition = viewModel.restoredPageIndex
        sliderValue = Double(viewModel.restoredPageIndex)
        viewModel.finishRestoringPosition()
    }

    private func open(_ chapter: Chapter) {
        Task {
            await viewModel.open(chapter)
            webtoonPosition = 0
            sliderValue = 0
        }
    }

    // MARK: Webtoon

    private var webtoonReader: some View {
        ScrollView {
            LazyVStack(spacing: settings.webtoonGaps ? 8 : 0) {
                ForEach(viewModel.pages) { page in
                    ReaderPageImage(page: page, maxWidth: 1800, zoomable: false, onTap: { _ in showControls.toggle() })
                        .id(page.index)
                }
                chapterEndFooter
                    .id(-1)
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $webtoonPosition, anchor: .top)
        .onChange(of: webtoonPosition) { _, value in
            if let value, value >= 0 { viewModel.recordPage(value) }
        }
        .ignoresSafeArea(edges: .horizontal)
    }

    // MARK: Paged

    private var pagedSelection: Binding<Int> {
        Binding(
            get: { viewModel.currentPage },
            set: { newValue in
                if newValue < viewModel.pages.count {
                    viewModel.recordPage(newValue)
                } else {
                    viewModel.currentPage = newValue
                }
            }
        )
    }

    private var pagedReader: some View {
        let ordered = mode == .rightToLeft ? Array(viewModel.pages.reversed()) : viewModel.pages
        return TabView(selection: pagedSelection) {
            if mode == .rightToLeft {
                chapterEndFooter.tag(viewModel.pages.count)
            }
            ForEach(ordered) { page in
                ReaderPageImage(page: page, maxWidth: 3000, zoomable: true, onTap: handlePagedTap)
                    .tag(page.index)
            }
            if mode != .rightToLeft {
                chapterEndFooter.tag(viewModel.pages.count)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
        .id(mode)
    }

    private func handlePagedTap(_ x: CGFloat) {
        guard settings.tapToTurn else {
            showControls.toggle()
            return
        }
        let forward: Bool
        if x < 0.3 {
            forward = mode == .rightToLeft
        } else if x > 0.7 {
            forward = mode != .rightToLeft
        } else {
            showControls.toggle()
            return
        }
        let target = viewModel.currentPage + (forward ? 1 : -1)
        guard target >= 0, target <= viewModel.pages.count else { return }
        withAnimation { pagedSelection.wrappedValue = target }
    }

    // MARK: End of chapter

    private var chapterEndFooter: some View {
        VStack(spacing: 16) {
            Text("End of \(viewModel.chapter.displayTitle)")
                .font(.headline)
            if let next = viewModel.nextChapter {
                Button {
                    open(next)
                } label: {
                    Label("Next: \(next.displayTitle)", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("You're all caught up.")
                    .foregroundStyle(.secondary)
            }
            Button("Back to chapters") { dismiss() }
                .buttonStyle(.bordered)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 320)
        .padding()
        .background(Color.black)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.title3.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Close reader")
                VStack(alignment: .leading, spacing: 2) {
                    Text(manga.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(viewModel.chapter.displayTitle).lineLimit(1)
                        if viewModel.isOffline {
                            Image(systemName: "arrow.down.circle.fill").accessibilityLabel("Downloaded")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Picker("Reading mode", selection: Binding(
                        get: { mode },
                        set: { newMode in
                            mode = newMode
                            settings.setMode(newMode, for: manga.key)
                            webtoonPosition = viewModel.currentPage
                        }
                    )) {
                        ForEach(ReaderMode.allCases) { item in
                            Label(item.title, systemImage: item.systemImage).tag(item)
                        }
                    }
                    Toggle("Tap sides to turn pages", isOn: $settings.tapToTurn)
                    Toggle("Gaps between webtoon pages", isOn: $settings.webtoonGaps)
                    Picker("Background", selection: $settings.background) {
                        ForEach(ReaderBackground.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Image(systemName: "textformat.size")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Reader settings")
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            Spacer()

            HStack(spacing: 12) {
                Button {
                    if let previous = viewModel.previousChapter { open(previous) }
                } label: {
                    Image(systemName: "backward.end.fill")
                }
                .disabled(viewModel.previousChapter == nil)
                .accessibilityLabel("Previous chapter")

                if viewModel.pages.count > 1 {
                    Slider(
                        value: $sliderValue,
                        in: 0...Double(viewModel.pages.count - 1),
                        step: 1
                    ) { editing in
                        if !editing { jump(to: Int(sliderValue)) }
                    }
                    .environment(\.layoutDirection, mode == .rightToLeft ? .rightToLeft : .leftToRight)
                } else {
                    Spacer()
                }

                Text("\(min(viewModel.currentPage, max(viewModel.pages.count - 1, 0)) + 1)/\(max(viewModel.pages.count, 1))")
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 52)

                Button {
                    if let next = viewModel.nextChapter { open(next) }
                } label: {
                    Image(systemName: "forward.end.fill")
                }
                .disabled(viewModel.nextChapter == nil)
                .accessibilityLabel("Next chapter")
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
        }
        .transition(.opacity)
    }

    private func jump(to page: Int) {
        if mode == .webtoon {
            webtoonPosition = page
        } else {
            pagedSelection.wrappedValue = page
        }
        viewModel.recordPage(page)
    }
}

/// Loads one page image with progress, retry and an error message.
struct ReaderPageImage: View {
    let page: Page
    let maxWidth: CGFloat
    let zoomable: Bool
    var onTap: (CGFloat) -> Void

    @State private var image: UIImage?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                if zoomable {
                    ZoomableImageView(image: image, onTap: onTap)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { onTap(0.5) }
                }
            } else if let error {
                VStack(spacing: 10) {
                    Label("Page \(page.index + 1) unavailable", systemImage: "photo.badge.exclamationmark")
                        .font(.headline)
                    Text(error)
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Try again") { attempt += 1 }
                        .buttonStyle(.borderedProminent)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 420)
                .padding()
                .contentShape(Rectangle())
                .onTapGesture { onTap(0.5) }
            } else {
                ProgressView("Page \(page.index + 1)")
                    .tint(.white)
                    .foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, minHeight: 520)
                    .contentShape(Rectangle())
                    .onTapGesture { onTap(0.5) }
            }
        }
        .task(id: "\(page.url.absoluteString)#\(attempt)") {
            error = nil
            do {
                image = try await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: maxWidth)
            } catch is CancellationError {
                return
            } catch {
                // One automatic retry for flaky connections, then show the error.
                if let retried = try? await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: maxWidth) {
                    image = retried
                } else {
                    self.error = error.userMessage
                }
            }
        }
        .accessibilityLabel("Page \(page.index + 1)")
    }
}
