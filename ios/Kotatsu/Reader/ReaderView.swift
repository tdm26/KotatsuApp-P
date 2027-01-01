import SwiftUI
import UIKit

struct ReaderView: View {
    let manga: Manga
    /// Opens the same chapter from another site in place of this one.
    var onSwitchSite: ((ReaderRoute) -> Void)?
    @StateObject private var viewModel: ReaderViewModel
    @StateObject private var autoScroller = AutoScroller()
    @EnvironmentObject private var settings: ReaderSettingsStore
    @EnvironmentObject private var bookmarks: BookmarksStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @Environment(\.dismiss) private var dismiss

    @Environment(\.scenePhase) private var scenePhase
    @State private var showControls = true
    @State private var showSettings = false
    @State private var mode: ReaderMode = .webtoon
    @State private var webtoonPosition: Int?
    @State private var isSliding = false
    @State private var showPages = false
    /// Where the reader was before the slider or the page overview moved it, to go back.
    @State private var jumpedFrom: Int?
    @State private var verticalPosition: Int?
    @State private var sliderValue: Double = 0
    @State private var didStart = false
    @State private var autoScrollOn = false
    @State private var readsAloud = false
    @StateObject private var speaker = PageSpeaker()
    @StateObject private var translator = PageTranslator()
    @State private var toast: String?
    @State private var isShowingSpreads = false
    /// Pages of this chapter that are drawn as two pages at once.
    @State private var widePages: Set<Int> = []
    /// The panels found on each page, by the page's address.
    @State private var panels: [URL: [CGRect]] = [:]
    @State private var panelPlace = PanelPlace()
    /// The colour along the sides of each page, by its address, for the "Match the page" background.
    @State private var edges: [URL: PageEdge] = [:]
    /// How far the last page was zoomed in, for "Keep zoom".
    @State private var keptZoom: CGFloat = 1
    /// Pairs pages 1 and 2 instead of leaving the first alone, for chapters where the halves of a picture end up apart.
    @State private var pairsFromFirstPage = false
    @State private var screenSize: CGSize = .zero
    /// When the phone was last turned or unfolded: the strip moves about for a moment, which isn't reading.
    @State private var resizedAt = Date.distantPast
    /// The strip is on its way back to its place after a turn. On a busy phone that takes longer than the usual moment.
    @State private var isReturning = false
    @State private var resizeCount = 0
    @State private var placeBeforeResize: WebtoonStripState.Place?
    /// The pages slid elsewhere by themselves while the phone was turned.
    @State private var hasStrayed = false
    /// Counted up to build the sliding pages again, at the page being read.
    @State private var slidesBuild = 0
    @State private var strip = WebtoonStripState()
    @State private var stripZoom = StripZoom()
    @State private var pageScroller = PageScroller()
    @State private var pullBack = PullBack()
    @State private var pullOn = PullBack()
    @State private var pageKeeper = PageKeeper()
    @State private var sharedPage: SharedPage?
    @State private var pageText: PageText?
    @State private var translationText: String?
    @State private var noteDraft = ""
    @State private var showNoteEditor = false
    @State private var isWorkingOnPage = false
    @State private var showChapters = false
    @State private var showElsewhere = false
    @State private var showSimilar = false
    /// The Read next title opened from the end of the last chapter.
    @State private var readNext: Manga?
    /// Minutes until auto-scroll stops and the screen may lock; 0 is off.
    @State private var sleepMinutes = 0
    @State private var isAsleep = false

    init(manga: Manga, chapter: Chapter, chapters: [Chapter]?, startPage: Int? = nil, resume: Bool = false, repository: MangaRepository?, progressStore: ReadingProgressStore, downloads: DownloadManager,
         onSwitchSite: ((ReaderRoute) -> Void)? = nil) {
        self.manga = manga
        self.onSwitchSite = onSwitchSite
        _viewModel = StateObject(wrappedValue: ReaderViewModel(
            manga: manga,
            chapter: chapter,
            chapters: chapters,
            startPage: startPage,
            resume: resume,
            repository: repository,
            progressStore: progressStore,
            downloads: downloads,
            pageLists: .shared
        ))
    }

    var body: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()
                .animation(.easeInOut(duration: 0.25), value: backgroundColor)
                .task(id: readAloudKey) { await runReadAloud() }
                .onChange(of: readsAloud) { _, isOn in
                    if isOn {
                        autoScrollOn = false
                        speaker.begin()
                    } else {
                        speaker.end(keepsSession: settings.volumeButtons)
                    }
                }

            Group {
                if viewModel.isLoading {
                    ProgressView("Loading pages")
                        .tint(.white)
                        .foregroundStyle(.gray)
                } else if let errorMessage = viewModel.errorMessage {
                    VStack {
                        StateMessage(title: "Could not open chapter", message: errorMessage, actionTitle: "Try again") {
                            await start()
                        }
                        if onSwitchSite != nil {
                            Button("Look for this chapter on other sites") { showElsewhere = true }
                                .buttonStyle(.bordered)
                                .padding(.bottom, 40)
                        }
                        if let url = viewModel.verificationURL {
                            VerifyInBrowserButton(url: url, signIn: viewModel.needsSignIn) { await start() }
                                .padding(.bottom, 40)
                        }
                    }
                } else if !viewModel.pages.isEmpty {
                    switch activeMode {
                    case .webtoon: webtoonReader
                    case .vertical: verticalReader
                    case .leftToRight, .rightToLeft: pagedReader
                    }
                }
            }
            .modifier(ColorFilterModifier(filter: settings.colorFilter))
            .modifier(EveningShadeModifier())
            .modifier(PencilTurns(isEnabled: !showSettings) { forward in
                guard !viewModel.pages.isEmpty, !viewModel.isLoading else { return }
                autoScroller.pauseBriefly()
                turnPage(forward: forward)
            })

            VolumeButtonCatcher(isEnabled: settings.volumeButtons && !showSettings) { up in
                handleVolumeButton(up: up)
            }
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)

            // Off while a sheet or the note field is open, so typing there never turns pages.
            if !showSettings, !showChapters, !showElsewhere, !showPages, !showNoteEditor, sharedPage == nil, translationText == nil {
                ReaderKeyboard { handleKey($0) }
                GamepadReader(mode: activeMode) { handleKey($0) }
                if activeMode == .leftToRight || activeMode == .rightToLeft {
                    WheelTurns { forward in
                        guard !viewModel.pages.isEmpty, !viewModel.isLoading else { return }
                        turnPage(forward: forward)
                    }
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }
            }

            if !showControls && settings.showPageNumbers && !viewModel.pages.isEmpty && !viewModel.isLoading {
                pageNumberBadge
            }

            if showControls {
                // Always dark, like the pages' surroundings, so the buttons stay readable over any page.
                controls
                    .environment(\.colorScheme, .dark)
                    .tint(.white)
                    .onDisappear { jumpedFrom = nil }
            }

            if let toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .background {
            // Watches the reader's shape, so unfolding, rotating or resizing in split screen re-lays it out.
            GeometryReader { proxy in
                Color.clear
                    .onAppear { screenSize = proxy.size }
                    .onChange(of: proxy.size) { _, value in
                        // Turned again before the strip was at rest: the first place still counts.
                        if !isResizing { placeBeforeResize = activeMode == .webtoon ? strip.place(atWidth: screenSize.width) : nil }
                        screenSize = value
                        resizedAt = Date()
                        settleAfterResize()
                    }
            }
            .ignoresSafeArea()
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(showControls ? .automatic : .hidden)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.easeInOut(duration: 0.2), value: toast)
        .task {
            guard !didStart else { return }
            didStart = true
            // A title opened from History carries no tags; the library has them.
            let entry = LibraryStore.shared.entry(for: manga.key)
            let tags = manga.tags.isEmpty ? entry?.manga.tags ?? [] : manga.tags
            // In two categories, the first one in the library's order counts.
            let categories = LibraryStore.shared.categories.map(\.id).filter { entry?.categoryIDs.contains($0) == true }
            mode = settings.mode(for: manga.key, tags: tags, categories: categories)
            pullBack.onPull = { goToChapterBefore() }
            pullOn.onPull = { if isAtChapterEnd { goToNextChapter() } }
            if PageTranslator.isAvailable, PageTranslator.remembers(manga.key) { translator.turnOn() }
            autoScroller.onReachedEnd = { [weak viewModel] in
                guard let next = viewModel?.nextChapter else {
                    autoScrollOn = false
                    return
                }
                open(next)
            }
            await start()
        }
        .task(id: pagedAutoScrollKey) { await runPagedAutoScroll() }
        .sheet(item: $sharedPage) { ShareSheet(items: [$0.image]).presentationDetents([.medium, .large]) }
        .modifier(PageTranslationModifier(text: $translationText))
        .modifier(TranslatesPages(translator: translator, place: translationPlace, onPlace: translateNearbyPages, onTrouble: showToast))
        .sheet(item: $pageText) { PageWordsView(page: $0, title: manga.title) }
        .alert("Bookmark note", isPresented: $showNoteEditor) {
            TextField("Note", text: $noteDraft, axis: .vertical)
            Button("Save") { saveNote() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves this page as a bookmark with your note.")
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(mode: modeBinding, autoScrollOn: $autoScrollOn, sleepMinutes: $sleepMinutes)
                .environmentObject(settings)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showChapters) {
            ReaderChapterList(manga: manga, chapters: viewModel.chapters, currentID: viewModel.chapter.id) { chapter in
                showChapters = false
                if chapter.id != viewModel.chapter.id { open(chapter) }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showPages) { pageOverview }
        .sheet(isPresented: $showSimilar) { SimilarTitlesSheet(manga: manga) }
        .sheet(item: $readNext) { ReadNextSheet(manga: $0) }
        .sheet(isPresented: $showElsewhere) {
            ChapterElsewhereView(manga: manga, chapter: viewModel.chapter) { match in
                onSwitchSite?(ReaderRoute(manga: match.details.manga, chapter: match.chapter, chapters: match.details.chapters))
            }
        }
        .task(id: sleepMinutes) { await runSleepTimer() }
        .onChange(of: pageWidth, initial: true) { _, value in viewModel.pageWidth = value }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn
            RotationLock.shared.readerOpened(settings.rotation)
        }
        .onChange(of: settings.rotation) { _, value in RotationLock.shared.change(to: value) }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { savePlaceInPage() }
            if phase == .background {
                readsAloud = false
                viewModel.sendPlace()
            }
        }
        .onDisappear {
            if readsAloud { speaker.end(keepsSession: false) }
            savePlaceInPage()
            viewModel.sendPlace()
            RotationLock.shared.readerClosed()
            UIApplication.shared.isIdleTimerDisabled = false
            autoScroller.stop()
            ReadingStatsStore.shared.endSession()
            progressStore.announceQuietChanges()
            viewModel.cleanUpFinishedChapters(includingCurrent: true)
        }
        .onChange(of: viewModel.chapter.id) { _, _ in
            widePages = []
            pairsFromFirstPage = false
            jumpedFrom = nil
            panels = [:]
            edges = [:]
            pageKeeper.reset()
            panelPlace = PanelPlace(page: viewModel.currentPage)
        }
        .onChange(of: settings.keepScreenOn) { _, value in UIApplication.shared.isIdleTimerDisabled = value }
        .onChange(of: viewModel.currentPage) { _, value in
            sliderValue = Double(value)
            // After a swipe or a jump, start at the page's first panel.
            if panelPlace.page != value { panelPlace = PanelPlace(page: value) }
            wakeUp()
        }
        .onChange(of: autoScrollOn) { _, isOn in
            if isOn {
                readsAloud = false
                wakeUp()
            }
            updateAutoScroller()
        }
        .onChange(of: activeMode) { _, _ in
            // The layout switched (rotate, unfold, split screen): keep the reader on the same page.
            let page = min(viewModel.currentPage, max(viewModel.pages.count - 1, 0))
            webtoonPosition = page
            verticalPosition = page
            updateAutoScroller()
        }
        .onChange(of: settings.holdToScroll) { _, value in autoScroller.canHold = value }
        .onChange(of: settings.autoScrollSpeed) { _, _ in autoScroller.speed = settings.autoScrollPointsPerSecond }
    }

    /// What the screen shape turns the chosen mode into: a book when wide, a scroll down when tall.
    private var layout: AdaptiveLayout.Result {
        var result = AdaptiveLayout.resolve(chosen: mode, size: screenSize, enabled: settings.adaptiveLayout,
                                            keepsPages: settings.panelView || settings.pageTurn == .curl)
        if settings.panelView { result.book = false }
        return result
    }

    private var activeMode: ReaderMode { layout.mode }

    /// The pixel width pages are loaded at in the current layout.
    private var pageWidth: CGFloat {
        if activeMode == .webtoon { return Self.webtoonWidth }
        let isSpread = activeMode != .vertical && !settings.panelView && PageSpreads.areShown(book: layout.book, mode: settings.doublePages, size: screenSize, fillsWidth: settings.fillsWidth)
        return isSpread ? Self.spreadWidth : Self.singleWidth
    }

    private static let webtoonWidth: CGFloat = 1800
    private static let spreadWidth: CGFloat = 2000
    private static let singleWidth: CGFloat = 3000

    private var modeBinding: Binding<ReaderMode> {
        Binding(
            get: { mode },
            set: { newMode in
                let page = viewModel.currentPage
                mode = newMode
                settings.setMode(newMode, for: manga.key)
                webtoonPosition = page
                verticalPosition = page
            }
        )
    }

    private func start() async {
        guard await viewModel.load() else { return }
        webtoonPosition = viewModel.restoredPageIndex
        verticalPosition = viewModel.restoredPageIndex
        sliderValue = Double(viewModel.restoredPageIndex)
        viewModel.finishRestoringPosition()
    }

    private func open(_ chapter: Chapter, atEnd: Bool = false) {
        Task {
            strip.reset()
            guard await viewModel.open(chapter, atEnd: atEnd) else { return }
            let page = viewModel.restoredPageIndex
            webtoonPosition = page
            verticalPosition = page
            sliderValue = Double(page)
        }
    }

    /// Paging back from the first page goes on at the end of the chapter before.
    private func goToChapterBefore() {
        guard !viewModel.isLoading, !viewModel.pages.isEmpty else { return }
        guard let previous = viewModel.previousChapter else {
            // Until the list has loaded there's no telling.
            if viewModel.chapters.count > 1 { showToast("This is the first chapter") }
            return
        }
        autoScrollOn = false
        readsAloud = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(previous.displayTitle)
        open(previous, atEnd: true)
    }

    /// The "End of chapter" panel is being looked at.
    private var isAtChapterEnd: Bool {
        guard !viewModel.isLoading, !viewModel.pages.isEmpty else { return false }
        return activeMode == .webtoon ? hasReachedEnd : viewModel.currentPage >= viewModel.pages.count
    }

    /// Going on past the end of the chapter opens the next one.
    private func goToNextChapter() {
        guard let next = viewModel.nextChapter else {
            showToast("This is the last chapter")
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(next.displayTitle)
        open(next)
    }

    private func showToast(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if toast == message { toast = nil }
        }
    }

    // MARK: Sleep timer

    private func runSleepTimer() async {
        guard sleepMinutes > 0 else { return }
        try? await Task.sleep(for: .seconds(sleepMinutes * 60))
        guard !Task.isCancelled else { return }
        let what = readsAloud ? "reading aloud" : "auto-scroll"
        autoScrollOn = false
        readsAloud = false
        isAsleep = true
        UIApplication.shared.isIdleTimerDisabled = false
        showToast("Sleep timer: \(what) stopped")
        sleepMinutes = 0
    }

    /// Reading on after the sleep timer keeps the screen on again.
    private func wakeUp() {
        guard isAsleep else { return }
        isAsleep = false
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn
    }

    // MARK: Auto-scroll

    private func updateAutoScroller() {
        autoScroller.speed = settings.autoScrollPointsPerSecond
        autoScroller.canHold = settings.holdToScroll
        if autoScrollOn && activeMode == .webtoon {
            autoScroller.start()
        } else {
            autoScroller.stop()
        }
    }

    /// Paged modes turn the page on a timer instead of scrolling (Android's page dwell).
    private var pagedAutoScrollKey: String {
        guard autoScrollOn, activeMode.isPaged, !viewModel.isLoading else { return "off" }
        return "\(viewModel.chapter.id)#\(viewModel.currentPage)#\(panelPlace.panel)#\(settings.autoScrollSpeed)"
    }

    private func runPagedAutoScroll() async {
        guard pagedAutoScrollKey != "off" else { return }
        // A page's time is shared by its panels, but each is shown for at least a second.
        let share = settings.autoScrollPageSeconds / Double(panelCount)
        try? await Task.sleep(for: .seconds(max(share, 1)))
        guard !Task.isCancelled, autoScrollOn, activeMode.isPaged else { return }
        if stepPanel(forward: true) { return }
        let next = viewModel.currentPage + 1
        if next < viewModel.pages.count {
            withAnimation(turnAnimation) { goToPage(next) }
        } else if let nextChapter = viewModel.nextChapter {
            open(nextChapter)
        } else {
            autoScrollOn = false
            showToast("Auto-scroll stopped: last chapter")
        }
    }

    /// The last page with a clear colour decides, so the background doesn't jump at every full-page drawing.
    private var backgroundColor: Color {
        guard settings.background == .page, !viewModel.pages.isEmpty else { return settings.background.color }
        let current = min(viewModel.currentPage, viewModel.pages.count - 1)
        return viewModel.pages[...current].last { edges[$0.url] != nil }.flatMap { edges[$0.url]?.color } ?? settings.background.color
    }

    // MARK: Translation in place

    private var translationPlace: String {
        viewModel.isLoading || viewModel.pages.isEmpty ? "none" : "\(viewModel.chapter.id)#\(viewModel.currentPage)#\(activeMode.rawValue)"
    }

    /// The page being read comes first, then the next two so they're ready, and the one before to go back to.
    private func translateNearbyPages() {
        guard translator.isOn, !viewModel.isLoading, !viewModel.pages.isEmpty else { return }
        let current = min(viewModel.currentPage, viewModel.pages.count - 1)
        let near = [current, current + 1, current + 2, current - 1].filter { viewModel.pages.indices.contains($0) }
        translator.want(near.map { viewModel.pages[$0] }, strip: activeMode == .webtoon ? viewModel.pages : [], maxWidth: pageWidth, rightToLeft: mode == .rightToLeft)
    }

    // MARK: Read aloud

    private var readAloudKey: String {
        guard readsAloud, !viewModel.isLoading, !viewModel.pages.isEmpty else { return "off" }
        return "\(viewModel.chapter.id)#\(viewModel.currentPage)"
    }

    /// Reads the page's text and goes on to the next page, until it's switched off or the last chapter ends.
    private func runReadAloud() async {
        guard readAloudKey != "off" else { return }
        let current = min(viewModel.currentPage, viewModel.pages.count - 1)
        // In two-page view both pages are read before turning.
        let onScreen = (isShowingSpreads ? PageSpreads.spread(containing: current, in: spreads) : nil) ?? [current]
        for index in onScreen where index < viewModel.pages.count {
            let page = viewModel.pages[index]
            let image = try? await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: 3000)
            var bubbles: [SpeechBubble] = []
            if translator.isOn, let translated = await translator.words(on: page) {
                bubbles = translated
            } else if let image {
                bubbles = (try? await PageTextRecognizer.bubbles(in: image, rightToLeft: mode == .rightToLeft)) ?? []
            }
            guard !Task.isCancelled else { return }
            // Time to look at a page without words.
            if bubbles.isEmpty { try? await Task.sleep(for: .seconds(3)) }
            for bubble in bubbles {
                guard !Task.isCancelled else { return }
                if readsPanels { panelPlace = PanelPlace(page: index, panel: bubble.panel) }
                if let image { scrollStrip(to: bubble.top, page: index, image: image.size) }
                await speaker.speak(bubble.text)
            }
            guard !Task.isCancelled else { return }
        }
        let next = (onScreen.last ?? current) + 1
        if next < viewModel.pages.count {
            panelPlace = .entering(next, forward: true)
            withAnimation(turnAnimation) { goToPage(next) }
        } else if let chapter = viewModel.nextChapter {
            open(chapter)
        } else {
            readsAloud = false
            showToast("That was the last chapter")
        }
    }

    /// Brings the bubble being read into view on a long webtoon page.
    private func scrollStrip(to place: CGFloat, page: Int, image: CGSize) {
        guard activeMode == .webtoon, strip.topPage == page, image.width > 0, let scrollView = autoScroller.scrollView else { return }
        let height = scrollView.bounds.width * settings.webtoonWidth * image.height / image.width
        guard height > scrollView.bounds.height else { return }
        let pageTop = scrollView.contentOffset.y - strip.top.height
        let bottom = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let target = pageTop + max(1, place * height - scrollView.bounds.height * 0.3)
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: min(target, bottom)), animated: true)
    }

    // MARK: Webtoon

    private var webtoonReader: some View {
        ScrollView {
            LazyVStack(spacing: settings.webtoonGaps ? 8 : 0) {
                ForEach(viewModel.pages) { page in
                    pageImage(page, maxWidth: Self.webtoonWidth, zoomable: false, onSettled: {
                        strip.setSettled(page.index, $0)
                        recordEndIfReached()
                        if $0 { returnToPlaceInPage(page.index) }
                    })
                        // On each page, not around all of them: the scroll position would count the space
                        // as something to scroll past, and move the strip to the left edge.
                        .padding(.horizontal, stripMargin)
                        .id(page.index)
                        .onGeometryChange(for: WebtoonStripState.TopSlice?.self) { proxy in
                            let frame = proxy.frame(in: .scrollView)
                            guard frame.minY <= 1, frame.maxY > 1, frame.height > 0 else { return nil }
                            return WebtoonStripState.TopSlice(percent: Int(-frame.minY / frame.height * 100), height: frame.height, width: frame.width)
                        } action: { slice in
                            if let slice { strip.setTop(page.index, slice) }
                        }
                        .onGeometryChange(for: Bool.self) { proxy in
                            // On screen at all: auto-scroll waits while such a page is still loading.
                            let frame = proxy.frame(in: .scrollView)
                            let height = proxy.bounds(of: .scrollView)?.height ?? .greatestFiniteMagnitude
                            return frame.maxY > 0 && frame.minY < height
                        } action: { strip.setVisible(page.index, $0) }
                        .onGeometryChange(for: Bool.self) { proxy in
                            // The page at the top of the screen is the current page.
                            let frame = proxy.frame(in: .scrollView)
                            return frame.minY <= 1 && frame.maxY > 1
                        } action: { atTop in
                            // Auto-scroll moves the scroll view directly, which SwiftUI's scroll position
                            // doesn't see, so the page counter follows the strip here instead.
                            if atTop, autoScroller.isRunning || autoScroller.wasMovedByKeys, viewModel.currentPage != page.index, !hasReachedEnd {
                                viewModel.recordPage(page.index)
                            }
                        }
                        .onDisappear { strip.setVisible(page.index, false) }
                }
                chapterEndFooter
                    .padding(.horizontal, stripMargin)
                    .id(-1)
                    .onGeometryChange(for: Bool.self) { proxy in
                        let height = proxy.bounds(of: .scrollView)?.height ?? 0
                        return proxy.frame(in: .scrollView).minY < height
                    } action: { isVisible in
                        strip.isEndVisible = isVisible
                        recordEndIfReached()
                    }
                    .onDisappear { strip.isEndVisible = false }
            }
            .scrollTargetLayout()
            .background(ScrollViewLocator { scrollView in
                autoScroller.canHold = settings.holdToScroll
                autoScroller.scrollView = scrollView
                pullBack.attach(to: scrollView, edge: .top)
                pullOn.attach(to: scrollView, edge: .bottom)
                stripZoom.onMove = { [weak autoScroller] in autoScroller?.wasMovedByKeys = true }
                stripZoom.attach(to: scrollView)
                autoScroller.canAdvance = { [strip] in !strip.isWaitingForPages }
            })
        }
        .scrollPosition(id: $webtoonPosition, anchor: .top)
        .onChange(of: webtoonPosition) { _, value in
            if let value, value >= 0, !hasReachedEnd, !isResizing { viewModel.recordPage(value) }
        }
        .ignoresSafeArea(edges: .horizontal)
        .modifier(StripZoomed(zoom: stripZoom))
    }

    /// Pages of a webtoon can be many screens tall, so the page number alone isn't enough to continue from.
    private func savePlaceInPage() {
        guard activeMode == .webtoon, !viewModel.isLoading, !viewModel.pages.isEmpty else { return }
        viewModel.savePageOffset(strip.offset(in: viewModel.currentPage), page: viewModel.currentPage)
    }

    private func returnToPlaceInPage(_ page: Int) {
        Task {
            // The page takes its full height a moment after its picture has loaded.
            try? await Task.sleep(for: .milliseconds(300))
            guard activeMode == .webtoon, let offset = viewModel.takeRestoredOffset(for: page),
                  strip.topPage == page, strip.top.percent < 3 else { return }
            autoScroller.jump(byPoints: strip.top.height * offset)
        }
    }

    private var stripMargin: CGFloat { max(0, screenSize.width * (1 - settings.webtoonWidth) / 2) }

    private var isResizing: Bool { isReturning || Date().timeIntervalSince(resizedAt) < 0.8 }

    /// The page on top once the strip is at rest is the one being read.
    private func settleAfterResize() {
        resizeCount += 1
        let turn = resizeCount
        isReturning = activeMode == .webtoon
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if resizeCount == turn, let place = placeBeforeResize, activeMode == .webtoon { await returnTo(place) }
            try? await Task.sleep(for: .milliseconds(900))
            // Turned once more: that turn goes on from here.
            guard resizeCount == turn else { return }
            isReturning = false
            if hasStrayed, !isResizing {
                hasStrayed = false
                slidesBuild += 1
            }
            guard activeMode == .webtoon, !isResizing, !hasReachedEnd, !viewModel.isLoading,
                  let top = strip.topPage, top != viewModel.currentPage,
                  // Back where it was: the counter was right before. It's already on the next page when the top one is nearly gone.
                  top != placeBeforeResize?.page else { return }
            viewModel.recordPage(top)
        }
    }

    /// Pages get taller or shorter with the screen's width, and the strip then stops at another page.
    private func returnTo(_ place: WebtoonStripState.Place) async {
        // The height of pages further off is a guess until they're shown, and the layout can take a while.
        // So this goes on until the strip has stayed put for a moment.
        var calm = 0
        let turn = resizeCount
        for _ in 0..<14 where calm < 4 {
            // Turned once more, or a page was chosen in the meantime.
            guard resizeCount == turn, isReturning else { return }
            guard !viewModel.isLoading, let scrollView = autoScroller.scrollView, !scrollView.isDragging, !scrollView.isDecelerating else { return }
            resizedAt = Date()
            if strip.topPage == place.page, abs(strip.top.percent - place.percent) <= 1 {
                calm += 1
                try? await Task.sleep(for: .milliseconds(200))
                continue
            }
            calm = 0
            if strip.topPage != place.page {
                webtoonPosition = nil
                await Task.yield()
                webtoonPosition = place.page
                try? await Task.sleep(for: .milliseconds(200))
            }
            if strip.topPage == place.page {
                autoScroller.jump(byPoints: strip.top.height * CGFloat(place.percent - strip.top.percent) / 100)
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private var hasReachedEnd: Bool { strip.hasReachedEnd(pageCount: viewModel.pages.count) }

    private func recordEndIfReached() {
        guard hasReachedEnd else { return }
        Task {
            // Not when it's only passing by, such as while the phone is being turned.
            try? await Task.sleep(for: .milliseconds(250))
            while isResizing { try? await Task.sleep(for: .milliseconds(200)) }
            let last = viewModel.pages.count - 1
            if last >= 0, hasReachedEnd, viewModel.currentPage != last { viewModel.recordPage(last) }
        }
    }

    // MARK: Vertical paged

    private var verticalReader: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(viewModel.pages) { page in
                    pageImage(page, maxWidth: Self.singleWidth, zoomable: true, canKeepZoom: true)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(page.index)
                }
                chapterEndFooter
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(viewModel.pages.count)
            }
            .scrollTargetLayout()
            .background(ScrollViewLocator {
                pullBack.attach(to: $0, edge: .top)
                pullOn.attach(to: $0, edge: .bottom)
            })
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $verticalPosition)
        .onChange(of: verticalPosition) { _, value in
            guard let value else { return }
            if value < viewModel.pages.count {
                viewModel.recordPage(value)
            } else {
                viewModel.currentPage = value
            }
        }
        .ignoresSafeArea()
    }

    // MARK: Paged

    private var pagedSelection: Binding<Int> {
        Binding(
            get: { viewModel.currentPage },
            set: { newValue in
                guard !strays(to: newValue, from: viewModel.currentPage) else { return }
                if newValue < viewModel.pages.count {
                    viewModel.recordPage(newValue)
                } else {
                    viewModel.currentPage = newValue
                }
            }
        )
    }

    private var pagedReader: some View {
        GeometryReader { proxy in
            let active = !settings.panelView && PageSpreads.areShown(book: layout.book, mode: settings.doublePages, size: proxy.size, fillsWidth: settings.fillsWidth) && viewModel.pages.count > 1
            Group {
                if active { spreadReader } else { singlePageReader }
            }
            .onAppear { isShowingSpreads = active }
            .onChange(of: active) { _, value in isShowingSpreads = value }
        }
        .ignoresSafeArea()
    }

    private var spreads: [[Int]] { PageSpreads.make(count: viewModel.pages.count, coverAlone: !pairsFromFirstPage, wide: widePages) }

    /// A page turned out to be a double page. If that splits the spread on screen, reading goes on from its first page.
    private func noteWidePage(_ page: Int) {
        guard !widePages.contains(page) else { return }
        let before = PageSpreads.spread(containing: viewModel.currentPage, in: spreads)
        widePages.insert(page)
        if isShowingSpreads, let before, before.count > 1, before.contains(page) { viewModel.recordPage(before[0]) }
    }

    private func shiftPairs() {
        let current = min(viewModel.currentPage, viewModel.pages.count - 1)
        pairsFromFirstPage.toggle()
        // The spreads have other first pages now, so select the one that holds this page.
        goToPage(PageSpreads.spread(containing: current, in: spreads)?.first ?? current)
    }

    /// The first page of the spread being read.
    private var spreadOnScreen: Int {
        let current = viewModel.currentPage
        if current >= viewModel.pages.count { return current }
        return PageSpreads.spread(containing: current, in: spreads)?.first ?? current
    }

    /// While the phone is being turned, the sliding pages can end up somewhere else. Nobody turned a page then.
    private func strays(to page: Int, from current: Int) -> Bool {
        guard isResizing else { return false }
        if page != current { hasStrayed = true }
        return true
    }

    /// Selection by spread: the tag is the spread's first page; reading progress records its last page.
    private var spreadSelection: Binding<Int> {
        Binding(
            get: { spreadOnScreen },
            set: { newValue in
                // The layout also reports the spread it starts with; that isn't a turned page.
                guard newValue != spreadOnScreen, !strays(to: newValue, from: spreadOnScreen) else { return }
                guard newValue < viewModel.pages.count, let spread = PageSpreads.spread(containing: newValue, in: spreads) else {
                    // Past the last spread, so its second page was read too.
                    let last = viewModel.pages.count - 1
                    if viewModel.currentPage < last, spreadOnScreen == spreads.last?.first { viewModel.recordPage(last) }
                    viewModel.currentPage = newValue
                    return
                }
                viewModel.recordPage(spread.last ?? newValue)
            }
        )
    }

    @ViewBuilder
    private var spreadReader: some View {
        if settings.pageTurn == .curl {
            curlingPages(spreads.map { $0[0] }, selection: spreadSelection) { first in
                spreadPages(PageSpreads.spread(containing: first, in: spreads) ?? [first])
            }
        } else {
            slidingSpreads
        }
    }

    /// `pages` in reading order; the end of the chapter comes after them.
    private func curlingPages<Content: View>(_ pages: [Int], selection: Binding<Int>, @ViewBuilder content: @escaping (Int) -> Content) -> some View {
        let count = viewModel.pages.count
        let ordered = pages + [count]
        let isRightToLeft = activeMode == .rightToLeft
        return CurlingPages(items: isRightToLeft ? ordered.reversed() : ordered,
                            selection: selection.wrappedValue,
                            spineOnRight: isRightToLeft,
                            background: backgroundColor,
                            onSelect: { selection.wrappedValue = $0 }) { item in
            if item >= count { chapterEndFooter } else if item < viewModel.pages.count { content(item) }
        }
        .ignoresSafeArea()
        .id("curl-\(viewModel.chapter.id)-\(activeMode)-\(isShowingSpreads)-\(slidesBuild)")
    }

    private func spreadPages(_ spread: [Int]) -> some View {
        HStack(spacing: spread.count > 1 ? CGFloat(settings.spreadGap) : 0) {
            let ordered = activeMode == .rightToLeft ? Array(spread.reversed()) : spread
            ForEach(Array(ordered.enumerated()), id: \.element) { position, pageIndex in
                let isLeft = position == 0
                pageImage(viewModel.pages[pageIndex], maxWidth: Self.spreadWidth, zoomable: true,
                          side: spread.count == 1 ? .middle : isLeft ? .right : .left) { point in
                    // Report the tap as a position on the whole spread, so tap zones still work.
                    spread.count == 1 ? point : CGPoint(x: (isLeft ? 0 : 0.5) + point.x / 2, y: point.y)
                }
            }
        }
    }

    /// Finds the scroll view behind the sliding pages, from inside the first one or the end: whichever is built first.
    private var pullBackLocator: some View {
        ScrollViewLocator {
            pullBack.attach(to: $0, edge: activeMode == .rightToLeft ? .right : .left)
            pullOn.attach(to: $0, edge: activeMode == .rightToLeft ? .left : .right)
        }
    }

    private var slidingSpreads: some View {
        let list = activeMode == .rightToLeft ? Array(spreads.reversed()) : spreads
        return TabView(selection: spreadSelection) {
            if activeMode == .rightToLeft {
                chapterEndFooter.background { pullBackLocator }.tag(viewModel.pages.count)
            }
            ForEach(list, id: \.self) { spread in
                spreadPages(spread)
                    .background { if spread[0] == 0 { pullBackLocator } }
                    .tag(spread[0])
            }
            if activeMode != .rightToLeft {
                chapterEndFooter.background { pullBackLocator }.tag(viewModel.pages.count)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .id("spread-\(activeMode)-\(slidesBuild)")
    }

    @ViewBuilder
    private var singlePageReader: some View {
        if settings.pageTurn == .curl {
            curlingPages(Array(viewModel.pages.indices), selection: pagedSelection) { index in
                pageImage(viewModel.pages[index], maxWidth: Self.singleWidth, zoomable: true, canKeepZoom: true)
            }
        } else {
            slidingPages
        }
    }

    private var slidingPages: some View {
        let ordered = activeMode == .rightToLeft ? Array(viewModel.pages.reversed()) : viewModel.pages
        return TabView(selection: pagedSelection) {
            if activeMode == .rightToLeft {
                chapterEndFooter.background { pullBackLocator }.tag(viewModel.pages.count)
            }
            ForEach(ordered) { page in
                pageImage(page, maxWidth: Self.singleWidth, zoomable: true, canKeepZoom: true)
                    .background { if page.index == 0 { pullBackLocator } }
                    .tag(page.index)
            }
            if activeMode != .rightToLeft {
                chapterEndFooter.background { pullBackLocator }.tag(viewModel.pages.count)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
        .id("pages-\(activeMode)-\(slidesBuild)")
    }

    private func pageImage(_ page: Page, maxWidth: CGFloat, zoomable: Bool, canKeepZoom: Bool = false, side: PageSide = .middle, onSettled: ((Bool) -> Void)? = nil, tapPosition: @escaping (CGPoint) -> CGPoint = { $0 }) -> some View {
        ReaderPageImage(
            page: page,
            maxWidth: maxWidth,
            zoomable: zoomable,
            keeper: pageKeeper,
            translated: translator.pictures[page.url],
            isBookmarked: bookmarks.contains(mangaKey: manga.key, chapterID: viewModel.chapter.id, pageIndex: page.index),
            sharpness: settings.sharpness,
            cleans: settings.cleansScans,
            trim: pageTrim,
            panelOrder: readsPanels ? activeMode : nil,
            focus: focus(on: page),
            zoom: canKeepZoom && settings.keepsZoom && !readsPanels ? PageZoom(scale: keptZoom, fromRight: activeMode == .rightToLeft) { keptZoom = $0 } : nil,
            fillsFromRight: canKeepZoom && settings.fillsWidePages && !readsPanels ? activeMode == .rightToLeft : nil,
            fillsWidth: canKeepZoom && settings.fillsWidth && !readsPanels,
            side: side,
            onScrollView: canKeepZoom && settings.fillsWidth ? { pageScroller.add($0, for: page.url) } : nil,
            zoomsOnDoubleTap: settings.doubleTapZoom,
            onPanels: { panels[page.url] = $0 },
            onEdge: settings.background == .page ? { edges[page.url] = $0 } : nil,
            onTap: { point in
                autoScroller.pauseBriefly()
                if zoomable { handlePagedTap(tapPosition(point)) } else { handleStripTap(point) }
            },
            onBookmark: { toggleBookmark(page.index) },
            onSettled: onSettled,
            onSize: { if zoomable, PageSpreads.isWide($0) { noteWidePage(page.index) } }
        )
    }

    private var pageTrim: BorderTrim {
        switch activeMode {
        case .webtoon: return settings.trimWebtoonGaps ? .topAndBottom : .none
        case .vertical, .leftToRight, .rightToLeft: return settings.cropBorders ? .allSides : .none
        }
    }

    /// A volume button press: one page (or spread) forward or back.
    private func handleVolumeButton(up: Bool) {
        guard !viewModel.pages.isEmpty, !viewModel.isLoading else { return }
        autoScroller.pauseBriefly()
        turnPage(forward: up == settings.volumeButtonsInverted)
    }

    private func handleKey(_ key: ReaderKeyAction) {
        switch key {
        case .close: dismiss()
        case .controls: showControls.toggle()
        case .bookmark: toggleBookmark(viewModel.currentPage)
        case .nextChapter: if let next = viewModel.nextChapter { open(next) }
        case .previousChapter: if let previous = viewModel.previousChapter { open(previous) }
        case .left, .right, .up, .down, .space:
            guard !viewModel.pages.isEmpty, !viewModel.isLoading else { return }
            switch key.movement(in: activeMode) {
            case let .page(forward)?: turnPage(forward: forward)
            case let .scroll(part)?: autoScroller.scroll(byScreens: part)
            case nil: break
            }
        }
    }

    // MARK: Panel by panel

    private var readsPanels: Bool { settings.panelView && (activeMode == .leftToRight || activeMode == .rightToLeft) }

    /// 1 when the page is read as a whole.
    private var panelCount: Int {
        guard readsPanels, viewModel.pages.indices.contains(viewModel.currentPage) else { return 1 }
        return max(panels[viewModel.pages[viewModel.currentPage].url]?.count ?? 1, 1)
    }

    /// Goes to the page's next or previous panel. False when the page has to turn instead.
    private func stepPanel(forward: Bool) -> Bool {
        guard readsPanels, let next = panelPlace.step(forward: forward, count: panelCount) else { return false }
        panelPlace = next
        return true
    }

    private func focus(on page: Page) -> CGRect? {
        guard readsPanels, page.index == viewModel.currentPage, let found = panels[page.url], found.count > 1 else { return nil }
        return found[panelPlace.index(of: found.count)]
    }

    private func turnPage(forward: Bool) {
        if stepPanel(forward: forward) { return }
        if fillsWidth, viewModel.pages.indices.contains(viewModel.currentPage),
           pageScroller.scroll(viewModel.pages[viewModel.currentPage].url, forward: forward) { return }
        var target = viewModel.currentPage + (forward ? 1 : -1)
        // In two-page view, step a whole spread.
        if activeMode.isPaged, isShowingSpreads, let spread = PageSpreads.spread(containing: viewModel.currentPage, in: spreads) {
            target = forward ? (spread.last ?? viewModel.currentPage) + 1 : (spread.first ?? viewModel.currentPage) - 1
        }
        if target < 0 {
            // The first page of a webtoon can be long: go to its top first.
            if activeMode == .webtoon, let scrollView = autoScroller.scrollView, scrollView.contentOffset.y > 20 - scrollView.adjustedContentInset.top {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top), animated: true)
            } else {
                goToChapterBefore()
            }
            return
        }
        if forward, isAtChapterEnd {
            goToNextChapter()
            return
        }
        guard target <= viewModel.pages.count else { return }
        if activeMode == .webtoon, target == viewModel.pages.count {
            // The panel at the end of the strip.
            withAnimation { webtoonPosition = -1 }
            return
        }
        panelPlace = .entering(target, forward: forward)
        withAnimation(turnAnimation) { goToPage(target) }
    }

    /// One page at a time, as wide as a wide screen.
    private var fillsWidth: Bool { settings.fillsWidth && activeMode.isPaged && !isShowingSpreads && !readsPanels }

    private var turnAnimation: Animation? {
        // Pages sliding by are what "Reduce Motion" is there to stop.
        (settings.pageTurn == .instant || UIAccessibility.isReduceMotionEnabled) && activeMode != .webtoon ? nil : .default
    }

    /// `point` is on the screen, since a webtoon page can be much taller than it.
    private func handleStripTap(_ point: CGPoint) {
        guard settings.tapToScroll, !autoScroller.isRunning, screenSize.height > 0,
              let part = AutoScroller.tapScroll(at: point.y / screenSize.height) else {
            showControls.toggle()
            return
        }
        showControls = false
        autoScroller.scroll(byScreens: part)
    }

    private func handlePagedTap(_ point: CGPoint) {
        guard settings.tapToTurn else {
            showControls.toggle()
            return
        }
        let forward: Bool
        let chosen = settings.tapZones(for: activeMode)
        let zones = settings.leftHanded ? chosen.mirrored : chosen
        switch zones.action(at: point, rightToLeft: activeMode == .rightToLeft, edge: settings.tapEdge) {
        case .next: forward = true
        case .previous: forward = false
        case .menu:
            showControls.toggle()
            return
        case .none:
            return
        }
        turnPage(forward: forward)
    }

    private func goToPage(_ page: Int) {
        // Asked for, so it counts right after turning the phone too.
        resizedAt = .distantPast
        isReturning = false
        switch activeMode {
        case .webtoon: webtoonPosition = page
        case .vertical: verticalPosition = page
        case .leftToRight, .rightToLeft:
            if isShowingSpreads { spreadSelection.wrappedValue = page } else { pagedSelection.wrappedValue = page }
        }
    }

    private func toggleBookmark(_ pageIndex: Int) {
        guard pageIndex < viewModel.pages.count else { return }
        let added = bookmarks.toggle(manga: manga, chapter: viewModel.chapter, pageIndex: pageIndex,
                                     imageURL: viewModel.isOffline ? nil : viewModel.pages[pageIndex].url)
        showToast(added ? "Page \(pageIndex + 1) bookmarked" : "Bookmark removed")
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
                if let waiting = ReadNextList.shared.waiting(lastRead: { progressStore.progress(for: $0)?.updatedAt }).first(where: { $0.key != manga.key && !PrivateCategories.shared.hidden(in: library.entries).contains($0.key) }) {
                    Button {
                        readNext = waiting
                    } label: {
                        Label("Read next: \(PersonalLooks.shared.apply(waiting).title)", systemImage: "arrow.right.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
                if manga.sourceID != LocalRepository.source.id {
                    VStack(spacing: 4) {
                        Text("How was it?").font(.subheadline)
                        RatingStars(mangaKey: manga.key)
                    }
                    Button {
                        showSimilar = true
                    } label: {
                        Label("Find similar titles", systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                }
            }
            Button("Back to chapters") { dismiss() }
                .buttonStyle(.bordered)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 320)
        .padding()
        .frame(maxHeight: activeMode == .webtoon ? nil : .infinity)
        .background(Color.black)
        .contentShape(Rectangle())
        // Beside the buttons it's a page like any other.
        .onTapGesture(coordinateSpace: .global) { point in
            if activeMode == .webtoon {
                handleStripTap(point)
            } else if screenSize.width > 0, screenSize.height > 0 {
                handlePagedTap(CGPoint(x: point.x / screenSize.width, y: point.y / screenSize.height))
            }
        }
    }

    // MARK: Controls

    private var pageNumberBadge: some View {
        VStack {
            Spacer()
            HStack(spacing: 8) {
                Text("\(min(viewModel.currentPage, viewModel.pages.count - 1) + 1) / \(viewModel.pages.count)")
                if settings.showClock { ReaderClock() }
            }
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.55), in: Capsule())
                .padding(.bottom, 6)
        }
        .allowsHitTesting(false)
    }

    private var currentPageBookmarked: Bool {
        bookmarks.contains(mangaKey: manga.key, chapterID: viewModel.chapter.id, pageIndex: viewModel.currentPage)
    }

    /// The chosen tools, the menu with all of them, and settings; on the left for left-handed use.
    @ViewBuilder
    private var topActions: some View {
        ForEach(settings.barTools.filter(canUse)) { tool in
            Button {
                use(tool)
            } label: {
                Image(systemName: icon(of: tool))
                    .font(.title3)
                    .frame(width: 36, height: 36)
            }
            .disabled(viewModel.pages.isEmpty || isWorkingOnPage)
            .accessibilityLabel(title(of: tool))
            .contextMenu {
                if tool == .bookmark {
                    Button { use(.note) } label: { Label(ReaderTool.note.title, systemImage: ReaderTool.note.icon) }
                }
            }
        }
        Menu {
            // A button in the bar already.
            ForEach(ReaderTool.allCases.filter { canUse($0) && !($0 == .bookmark && settings.barTools.contains($0)) }) { tool in
                Button { use(tool) } label: { Label(title(of: tool), systemImage: icon(of: tool)) }
            }
            if isShowingSpreads {
                Button { shiftPairs() } label: {
                    Label("Pair pages differently", systemImage: "book.pages")
                }
            }
        } label: {
            Group {
                if isWorkingOnPage {
                    ProgressView()
                } else {
                    Image(systemName: readsAloud ? "speaker.wave.2.circle.fill" : "ellipsis.circle").font(.title3)
                }
            }
            .frame(width: 36, height: 36)
        }
        .disabled(viewModel.pages.isEmpty || isWorkingOnPage)
        .accessibilityLabel("Page tools")
        Button {
            showSettings = true
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.title3)
                .frame(width: 36, height: 36)
        }
        .accessibilityLabel("Reader settings")
    }

    private func canUse(_ tool: ReaderTool) -> Bool {
        switch tool {
        case .bubbles: return PageTranslator.isAvailable
        case .elsewhere: return onSwitchSite != nil
        default: return true
        }
    }

    private func title(of tool: ReaderTool) -> String {
        switch tool {
        case .bookmark where currentPageBookmarked: return "Remove bookmark"
        case .bubbles where translator.isOn: return "Show the original words"
        case .aloud where readsAloud: return "Stop reading aloud"
        default: return tool.title
        }
    }

    private func icon(of tool: ReaderTool) -> String {
        switch tool {
        case .bookmark where currentPageBookmarked: return "bookmark.fill"
        case .bubbles where translator.isOn: return "text.bubble.fill"
        case .aloud where readsAloud: return "speaker.slash"
        default: return tool.icon
        }
    }

    private func use(_ tool: ReaderTool) {
        switch tool {
        case .bookmark:
            toggleBookmark(viewModel.currentPage)
        case .share:
            withCurrentPage { sharedPage = SharedPage(image: $0) }
        case .savePicture:
            withCurrentPage { image in
                Task { showToast(await PhotoSaver.save(image) ? "Saved to Photos" : "Couldn't save. Allow Kotatsu to add photos in the Settings app.") }
            }
        case .cover:
            withCurrentPage { image in
                showToast(PersonalLooks.shared.setCover(image, for: manga.key) ? "This page is now the cover" : "The cover couldn't be saved")
            }
        case .translate:
            withCurrentPage { image in
                Task {
                    let text = (try? await PageTextRecognizer.text(in: image, rightToLeft: mode == .rightToLeft)) ?? ""
                    if text.isEmpty { showToast("No text found on this page") } else { translationText = text }
                }
            }
        case .bubbles:
            guard PageTranslator.isAvailable else { return }
            PageTranslator.remember(!translator.isOn, for: manga.key)
            if translator.isOn {
                translator.turnOff()
            } else {
                translator.turnOn()
                showControls = false
                showToast("Translating the speech bubbles")
            }
        case .words:
            withCurrentPage { image in
                Task {
                    let bubbles = (try? await PageTextRecognizer.bubbles(in: image, rightToLeft: mode == .rightToLeft)) ?? []
                    if bubbles.isEmpty { showToast("No text found on this page") } else { pageText = PageText(bubbles: bubbles.map(\.text)) }
                }
            }
        case .aloud:
            readsAloud.toggle()
            if readsAloud {
                showControls = false
                showToast("Reading aloud")
            }
        case .elsewhere:
            showElsewhere = true
        case .note:
            noteDraft = bookmarks.bookmark(mangaKey: manga.key, chapterID: viewModel.chapter.id, pageIndex: viewModel.currentPage)?.note ?? ""
            showNoteEditor = true
        }
    }

    /// Loads the page on screen (from the cache when it's already shown) and hands it over.
    private func withCurrentPage(_ use: @escaping (UIImage) -> Void) {
        let index = min(viewModel.currentPage, viewModel.pages.count - 1)
        guard index >= 0 else { return }
        let page = viewModel.pages[index]
        isWorkingOnPage = true
        Task {
            defer { isWorkingOnPage = false }
            do {
                use(try await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: 3000))
            } catch {
                showToast("Couldn't load this page")
            }
        }
    }

    private func saveNote() {
        let index = viewModel.currentPage
        guard index < viewModel.pages.count else { return }
        if !bookmarks.contains(mangaKey: manga.key, chapterID: viewModel.chapter.id, pageIndex: index) {
            bookmarks.toggle(manga: manga, chapter: viewModel.chapter, pageIndex: index,
                             imageURL: viewModel.isOffline ? nil : viewModel.pages[index].url)
        }
        bookmarks.setNote(noteDraft, mangaKey: manga.key, chapterID: viewModel.chapter.id, pageIndex: index)
        showToast("Page \(index + 1) bookmarked")
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: settings.barTools.count > 1 ? 4 : 12) {
                if settings.leftHanded {
                    topActions
                    Spacer()
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.title3.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Close reader")
                Button {
                    showChapters = true
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PersonalLooks.shared.title(for: manga.key, original: manga.title)).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(Color.primary)
                        HStack(spacing: 6) {
                            Text(viewModel.chapter.displayTitle).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                            if let left = ReadingStatsStore.shared.timeLeftText(pages: viewModel.pages.count - shownPage - 1, mangaKey: manga.key) {
                                Text(left).lineLimit(1).fixedSize()
                            }
                            if ReadingProgressStore.shared.isPrivate(manga.key) {
                                Image(systemName: "eyeglasses").accessibilityLabel("Reading privately")
                            }
                            if viewModel.isOffline {
                                Image(systemName: "arrow.down.circle.fill").accessibilityLabel("Downloaded")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows all chapters")
                Spacer()
                if !settings.leftHanded { topActions }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            if usesSidePageBar {
                HStack(spacing: 0) {
                    if !settings.leftHanded { Spacer() }
                    SidePageBar(value: $sliderValue, pageCount: viewModel.pages.count, onEditing: slide)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 24)
                    if settings.leftHanded { Spacer() }
                }
                .frame(maxHeight: .infinity)
            } else {
                Spacer()
            }

            aboveSlider

            HStack(spacing: 12) {
                Button {
                    autoScrollOn.toggle()
                    if autoScrollOn {
                        showControls = false
                        showToast("Auto-scroll on")
                    }
                } label: {
                    Image(systemName: autoScrollOn ? "pause.circle.fill" : "play.circle")
                        .font(.title2)
                }
                .disabled(viewModel.pages.isEmpty)
                .accessibilityLabel(autoScrollOn ? "Stop auto-scroll" : "Start auto-scroll")

                Button {
                    if let previous = viewModel.previousChapter { open(previous) }
                } label: {
                    Image(systemName: "backward.end.fill")
                }
                .disabled(viewModel.previousChapter == nil)
                .accessibilityLabel("Previous chapter")

                if viewModel.pages.count > 1, !usesSidePageBar {
                    Slider(
                        value: $sliderValue,
                        in: 0...Double(viewModel.pages.count - 1),
                        step: 1,
                        onEditingChanged: slide
                    )
                    .environment(\.layoutDirection, activeMode == .rightToLeft ? .rightToLeft : .leftToRight)
                } else {
                    Spacer()
                }

                Button { showPages = true } label: {
                    Text("\(shownPage + 1)/\(max(viewModel.pages.count, 1))")
                        .font(.caption.monospacedDigit())
                        .underline()
                        .frame(minWidth: 52, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .disabled(viewModel.pages.count < 2)
                .accessibilityLabel("Page \(shownPage + 1) of \(max(viewModel.pages.count, 1))")
                .accessibilityHint("Shows all pages")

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
        // Larger, the buttons leave no room for the title and the chapter.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .transition(.opacity)
    }

    /// A bar down the side fits the modes where the pages go down too.
    private var usesSidePageBar: Bool {
        settings.sidePageBar && viewModel.pages.count > 1 && (activeMode == .webtoon || activeMode == .vertical)
    }

    private func slide(_ editing: Bool) {
        autoScroller.pauseBriefly()
        isSliding = editing
        if !editing { jump(to: Int(sliderValue)) }
    }

    /// The page the slider is on while it's being dragged, otherwise the one being read.
    private var shownPage: Int {
        min(isSliding ? Int(sliderValue) : viewModel.currentPage, max(viewModel.pages.count - 1, 0))
    }

    @ViewBuilder
    private var aboveSlider: some View {
        if isSliding, viewModel.pages.indices.contains(shownPage) {
            PagePreview(page: viewModel.pages[shownPage], count: viewModel.pages.count)
                .id(shownPage)
                .padding(.bottom, 8)
        } else if let from = jumpedFrom, from != viewModel.currentPage {
            Button {
                jump(to: from)
                jumpedFrom = nil
            } label: {
                Label("Back to page \(from + 1)", systemImage: "arrow.uturn.backward")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.bottom, 8)
        }
    }

    private var pageOverview: some View {
        let marked = viewModel.pages.indices.filter {
            bookmarks.contains(mangaKey: manga.key, chapterID: viewModel.chapter.id, pageIndex: $0)
        }
        return PageOverview(pages: viewModel.pages, currentPage: shownPage, bookmarked: Set(marked)) { jump(to: $0) }
            .presentationDetents([.medium, .large])
    }

    private func jump(to page: Int) {
        // One page over is easy to undo by hand.
        if abs(page - viewModel.currentPage) > 1 { jumpedFrom = min(viewModel.currentPage, viewModel.pages.count - 1) }
        goToPage(page)
        viewModel.recordPage(page)
    }
}

/// Applies the reader color filter without rebuilding the pages underneath.
struct ColorFilterModifier: ViewModifier {
    let filter: ReaderColorFilter

    func body(content: Content) -> some View {
        content
            .grayscale(filter.grayscale ? 1 : 0)
            .contrast(filter.contrast)
            .overlay {
                if filter.invert {
                    Color.white.blendMode(.difference).allowsHitTesting(false).ignoresSafeArea()
                }
            }
            .overlay {
                Color.black.opacity(filter.dimming).allowsHitTesting(false).ignoresSafeArea()
            }
    }
}

/// Android's reader config sheet: mode, auto-scroll, color filter and display options.
struct ReaderSettingsSheet: View {
    @Binding var mode: ReaderMode
    @Binding var autoScrollOn: Bool
    @Binding var sleepMinutes: Int
    @EnvironmentObject private var settings: ReaderSettingsStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PageSpeaker.speedKey) private var speechSpeed = 1.0

    var body: some View {
        NavigationStack {
            Form {
                Section("Reading mode") {
                    Picker("Mode", selection: $mode) {
                        ForEach(ReaderMode.allCases) { item in
                            Label(item.title, systemImage: item.systemImage).tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section {
                    Toggle("Panel by panel", isOn: $settings.panelView)
                        .onChange(of: settings.panelView) { _, isOn in
                            // It needs separate pages, so switching it on in a strip has to change the mode.
                            if isOn, mode == .webtoon || mode == .vertical { mode = .rightToLeft }
                        }
                } footer: {
                    Text("Zooms in on one panel at a time; tap to go to the next. For the left-to-right and right-to-left modes. Pages without clear gaps between the panels are shown whole.")
                }

                Section {
                    Toggle("Auto-scroll", isOn: $autoScrollOn)
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Speed")
                            Spacer()
                            Text(speedLabel).foregroundStyle(.secondary).monospacedDigit()
                        }
                        HStack {
                            Image(systemName: "tortoise")
                            Slider(value: $settings.autoScrollSpeed, in: 0...1)
                            Image(systemName: "hare")
                        }
                    }
                    Picker("Sleep timer", selection: $sleepMinutes) {
                        Text("Off").tag(0)
                        ForEach([10, 20, 30, 45, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                } header: {
                    Text("Auto-scroll")
                } footer: {
                    Text("Webtoon mode scrolls smoothly; page modes turn the page on a timer. Touching the screen pauses it, and it moves on to the next chapter at the end. The sleep timer stops it and lets the screen lock.")
                }

                Section {
                    LabeledContent("Speed: \(Int((speechSpeed * 100).rounded()))%") {
                        Slider(value: $speechSpeed, in: PageSpeaker.speeds, step: 0.1)
                            .accessibilityLabel("Reading speed")
                    }
                } header: {
                    Text("Read aloud")
                } footer: {
                    Text("Start it from the page tools (⋯) in the reader. The phone reads the speech bubbles and turns the pages. With \"Translate in the bubbles\" on, you hear the translation. It works best with clearly lettered text.")
                }

                if PageTranslator.isAvailable {
                    Section {
                        TranslationLanguagePicker()
                    } header: {
                        Text("Translate in the bubbles")
                    } footer: {
                        Text("Turn it on from the page tools (⋯) in the reader; the app remembers it for each title. Pages are translated on your device, which may first ask to download a language. A new language counts the next time you turn it on.")
                    }
                }

                Section {
                    LabeledContent("Brightness") {
                        Slider(value: Binding(
                            get: { 1 - settings.colorFilter.dimming },
                            set: { settings.colorFilter.dimming = 1 - $0 }
                        ), in: 0.2...1)
                    }
                    LabeledContent("Contrast") {
                        Slider(value: $settings.colorFilter.contrast, in: 0.5...1.5)
                    }
                    LabeledContent("Sharpen") {
                        Slider(value: $settings.sharpness, in: 0...1, step: 0.25)
                    }
                    Toggle("Grayscale", isOn: $settings.colorFilter.grayscale)
                    Toggle("Invert colors", isOn: $settings.colorFilter.invert)
                    if settings.colorFilter.isActive {
                        Button("Reset color filter") { settings.colorFilter = ReaderColorFilter() }
                    }
                } header: {
                    Text("Color filter")
                }

                EveningShadeSettings()

                Section {
                    Toggle("Fit layout to screen shape", isOn: $settings.adaptiveLayout)
                    #if !targetEnvironment(macCatalyst)
                    Picker("Rotation", selection: $settings.rotation) {
                        ForEach(ReaderRotation.allCases) { Text($0.title).tag($0) }
                    }
                    #endif
                } header: {
                    Text("Screen shape")
                } footer: {
                    Text("When the screen is wide (landscape, an unfolded foldable, or a big split-screen window), manga opens like a book with two pages side by side. When it is tall like a normal iPhone, pages scroll down. Webtoons stay a long strip. It switches by itself when you rotate, unfold or resize.")
                }

                Section {
                    Toggle("Skip duplicate chapters", isOn: $settings.skipDuplicates)
                    Toggle("Load ahead only on Wi-Fi", isOn: $settings.loadAheadWifiOnly)
                } header: {
                    Text("Chapters")
                } footer: {
                    Text("When several groups translated the same chapter, you only read it once. The next chapter loads while you finish this one, so it opens faster.")
                }

                Section("Display") {
                    Toggle("Show page numbers", isOn: $settings.showPageNumbers)
                    if settings.showPageNumbers {
                        Toggle("Show time and battery", isOn: $settings.showClock)
                    }
                    NavigationLink("Buttons in the top bar") { ReaderToolsEditor() }
                    Toggle("Page slider at the side when pages go down", isOn: $settings.sidePageBar)
                    Toggle("Keep screen on", isOn: $settings.keepScreenOn)
                    Toggle("Tap to turn pages", isOn: $settings.tapToTurn)
                    if settings.tapToTurn {
                        NavigationLink("Tap zones") { TapZonesEditor() }
                    }
                    Toggle("Tap top or bottom to scroll webtoons", isOn: $settings.tapToScroll)
                    Toggle("Hold top or bottom to keep scrolling", isOn: $settings.holdToScroll)
                    Toggle("Gaps between webtoon pages", isOn: $settings.webtoonGaps)
                    Toggle("Trim blank space between webtoon pages", isOn: $settings.trimWebtoonGaps)
                    LabeledContent("Webtoon width: \(Int((settings.webtoonWidth * 100).rounded()))%") {
                        Slider(value: $settings.webtoonWidth, in: 0.3...1, step: 0.05)
                            .accessibilityLabel("Webtoon width")
                    }
                    Toggle("Crop page borders", isOn: $settings.cropBorders)
                    Toggle("Whiten yellow or grey scans", isOn: $settings.cleansScans)
                }

                Section {
                    Toggle("Volume buttons turn pages", isOn: $settings.volumeButtons)
                    if settings.volumeButtons {
                        Toggle("Volume up goes forward", isOn: $settings.volumeButtonsInverted)
                    }
                } header: {
                    Text("Buttons")
                } footer: {
                    Text("Volume down goes to the next page unless you swap it. The volume stays the same while the reader is open.\n\nWith a keyboard: arrow keys and space move, N and P change chapter, B bookmarks, M shows the menu and Esc closes.\n\nWith a game controller: A and the shoulder buttons turn pages, the triggers change chapter, X bookmarks, Y shows the menu and B closes.\n\nWith an Apple Pencil that has them: a double-tap turns the page and a squeeze goes back.")
                }

                Section {
                    Toggle("Left-handed controls", isOn: $settings.leftHanded)
                } header: {
                    Text("Accessibility")
                } footer: {
                    Text("Moves the reader's buttons to the left and swaps the left and right tap zones.")
                }

                Section {
                    Toggle("Keep zoom on the next page", isOn: $settings.keepsZoom)
                    Toggle("Fill the width when the screen is wide", isOn: $settings.fillsWidth)
                    Toggle("Zoom in on wide pages", isOn: $settings.fillsWidePages)
                    Toggle("Double-tap to zoom", isOn: $settings.doubleTapZoom)
                    Picker("Turning pages", selection: $settings.pageTurn) {
                        ForEach(PageTurnStyle.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Two pages side by side", selection: $settings.doublePages) {
                        ForEach(DoublePageMode.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Space between two pages", selection: $settings.spreadGap) {
                        Text("None").tag(0.0)
                        Text("Small").tag(8.0)
                        Text("Large").tag(24.0)
                    }
                    Picker("Background", selection: $settings.background) {
                        ForEach(ReaderBackground.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Layout")
                } footer: {
                    Text("Curl works in the left-to-right and right-to-left modes. No animation is for taps, keys and volume buttons; swiping still slides the page. Filling the width is for an iPad or a phone held sideways: a tap goes down the page first, then to the next one. Two pages side by side then only show when that is set to Always.")
                }
            }
            .navigationTitle("Reader settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var speedLabel: String {
        mode == .webtoon
            ? "\(Int(settings.autoScrollPointsPerSecond)) pt/s"
            : String(format: "%.1f s per page", settings.autoScrollPageSeconds)
    }
}

/// One webtoon page on its own, to pinch or double-tap into small text.
private struct ZoomedPage: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZoomableImageView(image: image, onTap: { _ in dismiss() })
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())
            .overlay(alignment: .topTrailing) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white)
                }
                .padding()
                .accessibilityLabel("Close")
            }
    }
}

/// Loads one page image with progress, retry and an error message.
struct ReaderPageImage: View {
    let page: Page
    let maxWidth: CGFloat
    let zoomable: Bool
    /// Decides when the picture of a page off the screen is let go.
    var keeper: PageKeeper?
    /// The page with translated speech bubbles, shown instead of the original.
    var translated: UIImage?
    var isBookmarked = false
    var sharpness: Double = 0
    var cleans = false
    var trim: BorderTrim = .none
    /// Set when the page is read panel by panel, in this direction.
    var panelOrder: ReaderMode?
    var focus: CGRect?
    /// Set when zoom carries over from page to page.
    var zoom: PageZoom?
    var fillsFromRight: Bool?
    var fillsWidth = false
    var side = PageSide.middle
    var onScrollView: ((UIScrollView) -> Void)?
    var zoomsOnDoubleTap = true
    var onPanels: (([CGRect]) -> Void)?
    /// Set when the background takes on the page's colour.
    var onEdge: ((PageEdge?) -> Void)?
    /// Where the page was tapped, from 0 to 1. For a page that can't be zoomed: the point on the screen.
    var onTap: (CGPoint) -> Void
    var onBookmark: (() -> Void)? = nil
    /// Told when the page has finished loading (or failed), and again if it starts over.
    var onSettled: ((Bool) -> Void)? = nil
    var onSize: ((CGSize) -> Void)? = nil

    @State private var image: UIImage?
    /// The size of a picture that was let go. Its place stays the same, or everything below would move.
    @State private var releasedSize: CGSize?
    @State private var error: String?
    @State private var attempt = 0
    @State private var isZoomed = false

    var body: some View {
        Group {
            if let image {
                if zoomable {
                    ZoomableImageView(image: image, focus: focus, zoom: zoom, fillsFromRight: fillsFromRight, fillsWidth: fillsWidth, side: side, onScrollView: onScrollView, zoomsOnDoubleTap: zoomsOnDoubleTap, onTap: onTap)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .global) { onTap($0) }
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
                .onTapGesture(coordinateSpace: .global) { onTap(zoomable ? CGPoint(x: 0.5, y: 0.5) : $0) }
            } else if let releasedSize, releasedSize.width > 0, releasedSize.height > 0 {
                if zoomable {
                    Color.clear
                } else {
                    Color.clear
                        .aspectRatio(releasedSize, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                }
            } else {
                ProgressView("Page \(page.index + 1)")
                    .tint(.white)
                    .foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, minHeight: 520)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .global) { onTap(zoomable ? CGPoint(x: 0.5, y: 0.5) : $0) }
            }
        }
        .contextMenu {
            if let image {
                if !zoomable {
                    Button {
                        isZoomed = true
                    } label: {
                        Label("Zoom in", systemImage: "plus.magnifyingglass")
                    }
                }
                ShareLink(item: Image(uiImage: image), preview: SharePreview("Page \(page.index + 1)", image: Image(uiImage: image))) {
                    Label("Share or save page", systemImage: "square.and.arrow.up")
                }
                Button {
                    UIPasteboard.general.image = image
                } label: {
                    Label("Copy page", systemImage: "doc.on.doc")
                }
            }
            if let onBookmark {
                Button(action: onBookmark) {
                    Label(isBookmarked ? "Remove bookmark" : "Bookmark page", systemImage: isBookmarked ? "bookmark.slash" : "bookmark")
                }
            }
        }
        .fullScreenCover(isPresented: $isZoomed) {
            if let image { ZoomedPage(image: image) }
        }
        .onAppear { keeper?.returned(page.index) }
        .onDisappear {
            // Looking at it closely covers the page too.
            guard let keeper, let image, !isZoomed else { return }
            // Without this view, which holds the keeper itself.
            let size = image.size, picture = $image, released = $releasedSize
            keeper.left(page.index, bytes: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)) {
                released.wrappedValue = size
                picture.wrappedValue = nil
            }
        }
        .task(id: "\(page.url.absoluteString)#\(attempt)#\(sharpness)#\(cleans)#\(trim.rawValue)#\(onEdge != nil)#\(translated.map { ObjectIdentifier($0).hashValue } ?? 0)") {
            error = nil
            do {
                let loaded: UIImage
                if let translated { loaded = translated } else { loaded = try await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: maxWidth) }
                image = await Self.processed(loaded, sharpness: sharpness, cleans: cleans, trim: trim)
                if let onEdge { onEdge(await PageEdge.of(cleans ? image ?? loaded : loaded)) }
            } catch is CancellationError {
                return
            } catch {
                // One automatic retry for flaky connections, then show the error.
                if let retried = try? await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: maxWidth) {
                    image = await Self.processed(retried, sharpness: sharpness, cleans: cleans, trim: trim)
                } else {
                    self.error = error.userMessage
                }
            }
        }
        .task(id: panelKey) {
            guard let panelOrder, let picture = image?.cgImage else { return }
            let found = await Task.detached(priority: .userInitiated) {
                PanelFinder.panels(in: picture, rightToLeft: panelOrder == .rightToLeft)
            }.value
            if !Task.isCancelled { onPanels?(found) }
        }
        .onChange(of: image != nil || error != nil || releasedSize != nil, initial: true) { _, settled in
            onSettled?(settled)
            if let image { onSize?(image.size) }
        }
        .accessibilityLabel("Page \(page.index + 1)")
    }
}

extension ReaderPageImage {
    /// Changes when the panels have to be looked for (again).
    private var panelKey: String {
        guard let panelOrder, let image else { return "off" }
        return "\(panelOrder.rawValue)#\(ObjectIdentifier(image).hashValue)"
    }

    /// Cleans, crops margins and sharpens off the main thread, so scrolling stays smooth; returns the image as is when all are off.
    static func processed(_ image: UIImage, sharpness: Double, cleans: Bool, trim: BorderTrim) async -> UIImage {
        guard sharpness > 0.01 || cleans || trim != .none else { return image }
        return await Task.detached(priority: .userInitiated) {
            PageSharpener.sharpen(BorderCropper.crop(cleans ? ScanCleaner.clean(image) : image, trim: trim), amount: sharpness)
        }.value
    }

    static func sharpened(_ image: UIImage, _ amount: Double) async -> UIImage {
        await Task.detached(priority: .userInitiated) { PageSharpener.sharpen(image, amount: amount) }.value
    }
}

/// Reader settings › Tap zones: pick a preset or set each part of the page.
struct TapZonesEditor: View {
    @EnvironmentObject private var settings: ReaderSettingsStore
    @State private var editsVertical = false

    private var zones: Binding<TapZones> {
        Binding(
            get: { editsVertical ? settings.tapZones(for: .vertical) : settings.tapZones },
            set: { if editsVertical { settings.verticalTapZones = $0 } else { settings.tapZones = $0 } }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("Other zones when pages go down", isOn: Binding(
                    get: { settings.verticalTapZones != nil },
                    set: { isOn in
                        settings.verticalTapZones = isOn ? .topBottom : nil
                        editsVertical = isOn
                    }
                ))
                if settings.verticalTapZones != nil {
                    Picker("Set the zones for", selection: $editsVertical) {
                        Text("Sideways").tag(false)
                        Text("Down").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            } footer: {
                Text("For the mode that turns pages from top to bottom. The long webtoon strip doesn't use these zones.")
            }
            Section("Presets") {
                ForEach(TapZones.presets, id: \.0) { preset in
                    Button {
                        zones.wrappedValue = preset.1
                    } label: {
                        HStack {
                            Text(preset.0).foregroundStyle(.primary)
                            Spacer()
                            if zones.wrappedValue == preset.1 { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
            Section {
                GeometryReader { space in
                    let widths = lengths(space.size.width), heights = lengths(space.size.height)
                    VStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { row in
                            HStack(spacing: 4) {
                                ForEach(0..<3, id: \.self) { column in
                                    cell(row * 3 + column)
                                        .frame(width: widths[column], height: heights[row])
                                }
                            }
                        }
                    }
                }
                .frame(height: 300)
                LabeledContent("Size of the edges: \(Int((settings.tapEdge * 100).rounded()))%") {
                    Slider(value: $settings.tapEdge, in: TapZones.edges)
                        .accessibilityLabel("Size of the edges")
                }
                if abs(settings.tapEdge - TapZones.evenEdge) > 0.005 {
                    Button("Make all parts the same size") { settings.tapEdge = TapZones.evenEdge }
                }
            } header: {
                Text("Your page")
            } footer: {
                Text("Tap a part of the page to choose what it does. In right-to-left mode, previous and next swap sides automatically. Smaller edges leave more room in the middle, bigger ones are easier to reach with one thumb.")
            }
        }
        .navigationTitle("Tap zones")
    }

    /// The three parts of the picture's width or height, without the gaps between them.
    private func lengths(_ whole: CGFloat) -> [CGFloat] {
        let room = max(whole - 8, 0)
        let edge = room * CGFloat(settings.tapEdge)
        return [edge, room - edge * 2, edge]
    }

    private func cell(_ index: Int) -> some View {
        let action = zones.wrappedValue.cells[index]
        return Menu {
            ForEach(TapAction.allCases) { option in
                Button(option.title) { zones.wrappedValue.cells[index] = option }
            }
        } label: {
            Text(action.title)
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(color(action).opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.primary)
        }
    }

    private func color(_ action: TapAction) -> Color {
        switch action {
        case .previous: return .orange
        case .next: return .green
        case .menu: return .blue
        case .none: return .gray
        }
    }
}
