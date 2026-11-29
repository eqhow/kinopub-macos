import AVKit
import Combine
import SwiftUI

/// SwiftUI `VideoPlayer` на macOS падает в AVKit_SwiftUI,
/// поэтому используем нативный AppKit-плеер.
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        // Нативные контролы (слайдер перемотки/громкости) всегда тёмные:
        // иначе в светлой теме они белые с чёрным поверх видео.
        view.appearance = NSAppearance(named: .darkAqua)
        // Полноэкранную кнопку AVKit убираем: он открывает видео отдельным
        // окном, из-за чего пропадают наши оверлеи (название, эпизод, крестик).
        // Фуллскрин делаем через окно приложения — оверлеи остаются видимы.
        view.showsFullScreenToggleButton = false
        context.coordinator.startTinting(view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
        if view.appearance?.name != .darkAqua {
            view.appearance = NSAppearance(named: .darkAqua)
        }
        context.coordinator.startTinting(view)
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.stopTinting()
    }

    /// AVKit красит ползунок громкости системным синим, игнорируя
    /// `controlAccentColor`. Достаём внутренний `NSSlider` и красим его
    /// заливку в основной цвет приложения (#292F37).
    final class Coordinator {
        private var timer: Timer?
        private let graphite = NSColor(
            srgbRed: 0x29 / 255.0, green: 0x2F / 255.0, blue: 0x37 / 255.0, alpha: 1.0
        )

        func startTinting(_ view: AVPlayerView) {
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 0.4, repeats: true) { [weak view, graphite] _ in
                guard let view else { return }
                Self.tintVolume(in: view, color: graphite)
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            // Сразу один проход — контролы могут уже быть построены.
            Self.tintVolume(in: view, color: graphite)
        }

        func stopTinting() {
            timer?.invalidate()
            timer = nil
        }

        private static func tintVolume(in view: AVPlayerView, color: NSColor) {
            for slider in sliders(under: "Volume", in: view) {
                if slider.trackFillColor != color {
                    slider.trackFillColor = color
                }
            }
        }

        private static func sliders(under name: String, in view: NSView) -> [NSSlider] {
            var result: [NSSlider] = []
            for sub in view.subviews {
                if let slider = sub as? NSSlider, hasAncestor(sub, named: name) {
                    result.append(slider)
                }
                result.append(contentsOf: sliders(under: name, in: sub))
            }
            return result
        }

        private static func hasAncestor(_ view: NSView, named name: String) -> Bool {
            var parent = view.superview
            while let current = parent {
                if String(describing: type(of: current)).contains(name) { return true }
                parent = current.superview
            }
            return false
        }
    }
}

struct PlayerWindowView: View {
    let request: PlayRequest
    @EnvironmentObject private var coordinator: PlayerCoordinator
    @EnvironmentObject private var api: APIClient
    @State private var player = AVPlayer()
    @State private var chromeVisible = true
    @State private var hideWork: DispatchWorkItem?
    @State private var markTimer: Timer?
    @State private var sleepBlocker = SleepBlocker()
    @State private var isFullScreen = false
    /// Пока видео реально не пошло — держим постер + центрированный спиннер,
    /// пряча нативный индикатор AVKit (он смещён и выглядит криво).
    @State private var loading = true
    @State private var playbackStarted = false
    /// Постер, захваченный при открытии (координатор потом его обнулит).
    @State private var poster: URL?
    @State private var monitorTask: Task<Void, Never>?
    /// Для автоперехода: подменяем подпись серии при переключении на следующий эпизод.
    @State private var currentSubtitle: String?
    @State private var currentEpisodeTitle: String?
    /// Текущий эпизод в очереди `request.series` (для последовательного перехода).
    @State private var currentIndex = -1
    /// Текущие параметры для markWatch (меняются при переходе на следующую серию).
    @State private var currentSeason: Int?
    @State private var currentVideo: Int?
    @State private var currentItemID: Int?

    /// Полноэкранная заставка с постером — только при первоначальном запуске,
    /// до первого старта картинки. Дальше (перемотка/буферизация) хватает спа…
    /// спиннера поверх кадра.
    private var showLaunchCurtain: Bool { loading && !playbackStarted }
    /// Фиксированный акцент приложения (#292F37) — как на главной в пунктах меню.
    private var accent: Color { .appAccent }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            PlayerSurface(player: player)
                .ignoresSafeArea()
                .opacity(showLaunchCurtain ? 0 : 1)

            if showLaunchCurtain {
                LaunchCurtain(poster: poster)
                    .transition(.opacity)
                    .zIndex(5)
            } else if loading {
                // Буферизация посреди просмотра — только спиннер поверх кадра.
                ProgressView()
                    .controlSize(.large)
                    .tint(accent)
                    .frame(width: 56, height: 56)
                    .background(.black.opacity(0.35), in: Circle())
                    .zIndex(5)
                    .allowsHitTesting(false)
            }

            // Логотип по центру, чуть ниже верхней кромки + подпись серии.
            titleBlock
                .opacity(chromeVisible && !loading ? 1 : 0)
                .allowsHitTesting(chromeVisible && !loading)

            // Верхний ряд: закрыть справа. Появляется по движению мыши.
            controlsRow
                .opacity(chromeVisible && !loading ? 1 : 0)
                .allowsHitTesting(chromeVisible && !loading)
        }
        .background(MouseActivityCatcher { revealChrome() })
        .animation(.easeInOut(duration: 0.45), value: loading)
        .onAppear {
            if poster == nil { poster = coordinator.preparingPoster }
            // Инициализируем очередь серий и текущие параметры для перехода.
            currentIndex = request.series.firstIndex(where: { $0.id == request.id }) ?? -1
            currentSeason = request.season
            currentVideo = request.video
            currentItemID = request.itemID
            beginPlayback()
            revealChrome()
            startMarkTimer()
            sleepBlocker.attach(to: player)
            isFullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false
        }
        .onDisappear {
            hideWork?.cancel()
            monitorTask?.cancel()
            markTimer?.invalidate()
            sleepBlocker.detach()
            sendFinalMark()
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            isFullScreen = false
        }
        .onExitCommand {
            close()
        }
        // Видео дошло до конца — переходим на следующую серию или закрываем.
        // Это надёжнее, чем следить за «застрявшим» временем: AVKit в конце
        // сам переводит статус в .paused, и опрос такое событие пропускал.
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            if let item = note.object as? AVPlayerItem, item === player.currentItem {
                handleEnd()
            }
        }
        // Плеер реально пошёл — убираем заставку. Пока буферизуется —
        // возвращаем, чтобы вместо кривого спиннера AVKit был ровный наш.
        .onReceive(player.publisher(for: \.timeControlStatus)) { status in
            switch status {
            case .playing:
                // После первого успешного старта доверяем статусу напрямую:
                // любая повторная буферизация (перемотка) просто гасит заставку.
                if playbackStarted {
                    loading = false
                } else {
                    startRevealMonitor()
                }
            case .waitingToPlayAtSpecifiedRate:
                loading = true
            case .paused:
                if playbackStarted { loading = false }
            @unknown default:
                break
            }
        }
    }

    /// Показывает видео только когда время реально пошло. `timeControlStatus`
    /// бывает «.playing» ещё до старта картинки (AVKit рисует свой смещённый
    /// спиннер) — поэтому ждём фактического продвижения текущей позиции.
    private func startRevealMonitor() {
        guard monitorTask == nil, loading else { return }
        monitorTask = Task { @MainActor [self] in
            defer { self.monitorTask = nil }
            var baseline = player.currentTime().seconds
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                    loading = true
                    baseline = player.currentTime().seconds
                    ticks = 0
                    continue
                }
                let now = player.currentTime().seconds
                if now - baseline >= 0.25 {
                    ticks += 1
                    baseline = now
                }
                if ticks >= 2 {
                    playbackStarted = true
                    loading = false
                    coordinator.playerReady()
                    return
                }
            }
        }
    }

    /// Показывает элементы управления и прячет их через паузу бездействия —
    /// как в нативном плеере.
    private func revealChrome() {
        if !chromeVisible {
            withAnimation(.easeInOut(duration: 0.2)) { chromeVisible = true }
        }
        hideWork?.cancel()
        let work = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.12)) { chromeVisible = false }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    // MARK: - Top bars

    private var controlsRow: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)

            Button(action: toggleFullScreen) {
                playerChromeIcon(isFullScreen
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.plain)
            .help(isFullScreen ? "Выйти из полноэкранного" : "На весь экран")

            CloseCircleButton(action: close, icon: "xmark")
                .help("Закрыть")
        }
        .padding(.trailing, 22)
        .padding(.top, 12)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.7), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func playerChromeIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(.black.opacity(0.38), in: Circle())
            .overlay {
                Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
    }

    private var titleBlock: some View {
        VStack(spacing: 8) {
            logoOrTitle

            if let meta = metaText {
                Text(meta)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
            }
        }
        .padding(.top, 58)
        .frame(maxWidth: .infinity)
    }

    /// «S1 · E8» + название серии, если есть.
    private var metaText: String? {
        var parts: [String] = []
        if let sub = currentSubtitle ?? request.subtitle, !sub.isEmpty { parts.append(sub) }
        if let ep = currentEpisodeTitle ?? request.episodeTitle, !ep.isEmpty {
            parts.append(ep)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var logoOrTitle: some View {
        if let logo = request.logo {
            RemoteImage(url: logo, contentMode: .fit) {
                titleText
            }
            .frame(maxWidth: 250, maxHeight: 66, alignment: .center)
            .shadow(color: .black.opacity(0.55), radius: 8, y: 3)
        } else {
            titleText
        }
    }

    private var titleText: some View {
        Text(request.title)
            .font(.title2.weight(.bold))
            .foregroundColor(.white)
            .lineLimit(1)
            .shadow(color: .black.opacity(0.55), radius: 8, y: 3)
    }

    // MARK: - Playback

    private func beginPlayback() {
        player.replaceCurrentItem(with: AVPlayerItem(url: request.url))
        if let start = request.startAt, start > 1 {
            let time = CMTime(seconds: start, preferredTimescale: 600)
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                player.play()
            }
        } else {
            player.play()
        }
    }

    private func toggleFullScreen() {
        (NSApp.keyWindow ?? NSApp.mainWindow)?.toggleFullScreen(nil)
    }

    private func close() {
        player.pause()
        markTimer?.invalidate()
        sendFinalMark()
        // Если смотрели на весь экран — вернуть окно в обычный режим,
        // чтобы после закрытия плеера не остаться в полноэкранном приложении.
        if let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        coordinator.close()
    }

    // MARK: - Watch progress sync

    /// Запускает таймер, отправляющий прогресс каждые 15 секунд.
    private func startMarkTimer() {
        markTimer?.invalidate()
        markTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [self] _ in
            self.sendMark()
        }
    }

    /// Отправляет текущую позицию на сервер.
    private func sendMark() {
        let time = Int(player.currentTime().seconds)
        guard time > 0 else { return }
        let id = currentItemID ?? request.itemID ?? request.id
        let video = currentVideo
        let season = currentSeason
        Task {
            try? await api.markWatch(id: id, time: time, video: video, season: season)
        }
    }

    /// Финальная отметка при закрытии (последняя секунда, с плеера уже остановленного).
    private func sendFinalMark() {
        let time = Int(player.currentTime().seconds)
        guard time > 0 else { return }
        let id = currentItemID ?? request.itemID ?? request.id
        let video = currentVideo
        let season = currentSeason
        Task {
            try? await api.markWatch(id: id, time: time, video: video, season: season)
        }
    }

    // MARK: - End-of-playback auto-advance

    /// Видео закончилось: если есть следующая серия — бесшовно переключаемся,
    /// иначе закрываем плеер (возврат туда, откуда открыли).
    private func handleEnd() {
        sendFinalMark()

        let queue = request.series
        if currentIndex >= 0, currentIndex + 1 < queue.count {
            currentIndex += 1
            let next = queue[currentIndex]
            currentSubtitle = "S\(next.season) · E\(next.number)"
            currentEpisodeTitle = next.title
            currentSeason = next.season
            currentVideo = next.number

            loading = false
            player.replaceCurrentItem(with: AVPlayerItem(url: next.url))
            player.play()
        } else {
            close()
        }
    }
}

/// Ловит движение мыши в окне плеера (даже поверх нативного AVPlayerView),
/// чтобы показывать элементы управления и прятать их по бездействию.
struct MouseActivityCatcher: NSViewRepresentable {
    var onActivity: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = CatcherView()
        view.onActivity = onActivity
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? CatcherView)?.onActivity = onActivity
    }

    final class CatcherView: NSView {
        var onActivity: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { install() } else { remove() }
        }

        // Не перехватываем клики — нативные контролы плеера должны работать.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func install() {
            remove()
            window?.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            ) { [weak self] event in
                if event.window === self?.window {
                    self?.onActivity?()
                }
                return event
            }
        }

        private func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}