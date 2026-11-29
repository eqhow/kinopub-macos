import SwiftUI

/// «Библиотека»: папки закладок аккаунта kino.pub (включая «Смотреть позже»)
/// и история просмотров по дням.
struct HistoryView: View {
    @EnvironmentObject var api: APIClient
    @EnvironmentObject private var player: PlayerCoordinator
    @EnvironmentObject private var navigation: DetailNavigation
    @State private var entries: [HistoryEntry] = []
    @State private var folders: [APIClient.BookmarkFolder] = []
    @State private var folderItems: [Int: [KinopubItem]] = [:]
    @State private var loading = true
    /// Открыта полная папка закладок.
    @State private var openedFolder: APIClient.BookmarkFolder?

    var body: some View {
        Group {
            if let folder = openedFolder {
                BookmarkFolderView(folderID: folder.id, title: folder.title) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        openedFolder = nil
                    }
                    Task { await reloadFolder(folder.id) }
                }
                .transition(.opacity)
            } else {
                libraryContent
            }
        }
        .task { await load() }
        .onChange(of: navigation.isPresenting) { _, presenting in
            // Вернулись из деталки — могли добавть/убрать закладки.
            if !presenting {
                Task { await reloadFolders() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var libraryContent: some View {
        Group {
            if loading {
                ProgressView()
                    .scaleEffect(0.8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleFolders.isEmpty && entries.isEmpty {
                ContentUnavailableView(
                    "Библиотека пуста",
                    systemImage: "books.vertical",
                    description: Text("Смотрите фильмы и добавляйте их в папки")
                )
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Библиотека")
                        .font(.largeTitle.weight(.bold))
                        .padding(.horizontal, 24)
                        .padding(.top, 18)
                        .padding(.bottom, 16)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            if let wl = watchLaterFolder,
                               let items = folderItems[wl.id], !items.isEmpty {
                                BookmarkShelf(
                                    title: wl.title,
                                    items: items,
                                    sourcePrefix: "bm-\(wl.id)",
                                    onOpenAll: { openFolder(wl) },
                                    onRemove: { removeFromFolder(wl, item: $0) }
                                )
                            }

                            if !otherFolders.isEmpty {
                                VStack(alignment: .leading, spacing: 14) {
                                    Text("Мои папки")
                                        .font(.title3.weight(.bold))
                                    folderGrid
                                }
                            }

                            if !entries.isEmpty {
                                historySection
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private var folderGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 320), spacing: 20, alignment: .top)],
            alignment: .leading,
            spacing: 22
        ) {
            ForEach(otherFolders) { folder in
                BookmarkFolderCard(
                    title: folder.title,
                    items: folderItems[folder.id] ?? [],
                    onOpen: { openFolder(folder) }
                )
            }
        }
    }

    /// Папки, в которых реально есть тайтлы.
    private var visibleFolders: [APIClient.BookmarkFolder] {
        folders.filter { !(folderItems[$0.id] ?? []).isEmpty }
    }

    /// Папка «Смотреть позже» (выбранная в настройках или по названию).
    private var watchLaterFolder: APIClient.BookmarkFolder? {
        api.resolveWatchLaterFolder(in: folders)
    }

    /// Остальные папки (без «Смотреть позже») — показываются карточками.
    private var otherFolders: [APIClient.BookmarkFolder] {
        let wlID = watchLaterFolder?.id
        return visibleFolders.filter { $0.id != wlID }
    }

    private func openFolder(_ folder: APIClient.BookmarkFolder) {
        withAnimation(.easeInOut(duration: 0.22)) {
            openedFolder = folder
        }
    }

    private func removeFromFolder(_ folder: APIClient.BookmarkFolder, item: KinopubItem) {
        Task {
            try? await api.removeFromBookmarks(folder: folder.id, item: item.id)
            withAnimation(.easeInOut(duration: 0.2)) {
                folderItems[folder.id]?.removeAll { $0.id == item.id }
            }
        }
    }

    // MARK: - History

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("История")
                .font(.title3.weight(.bold))

            ForEach(days) { day in
                VStack(alignment: .leading, spacing: 12) {
                    Text(Self.title(for: day.date))
                        .font(.headline)
                        .foregroundColor(.secondary)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 320, maximum: 320), spacing: 16)],
                        alignment: .leading,
                        spacing: 16
                    ) {
                        ForEach(day.entries) { entry in
                            Button {
                                ResumePlayback.start(entry, api: api, player: player)
                            } label: {
                                HistoryWideCard(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Loading

    private func load() async {
        async let historyTask = api.history()

        let folderList = (try? await api.bookmarkFolders()) ?? []
        folders = folderList
        folderItems = await loadItems(for: folderList)

        entries = ((try? await historyTask) ?? []).dedupedByItem()
        loading = false
    }

    private func loadItems(for folderList: [APIClient.BookmarkFolder]) async -> [Int: [KinopubItem]] {
        var map: [Int: [KinopubItem]] = [:]
        await withTaskGroup(of: (Int, [KinopubItem]).self) { group in
            for folder in folderList {
                group.addTask {
                    let items = (try? await api.bookmarkItems(folderID: folder.id)) ?? []
                    return (folder.id, items)
                }
            }
            for await (id, items) in group {
                map[id] = items
            }
        }
        return map
    }

    private func reloadFolders() async {
        let folderList = (try? await api.bookmarkFolders()) ?? []
        folders = folderList
        folderItems = await loadItems(for: folderList)
    }

    private func reloadFolder(_ folderID: Int) async {
        let items = (try? await api.bookmarkItems(folderID: folderID)) ?? []
        folderItems[folderID] = items
    }

    // MARK: - Grouping

    private struct Day: Identifiable {
        let date: Date
        let entries: [HistoryEntry]
        var id: Date { date }
    }

    /// Группируем по дню последнего просмотра, свежие сверху.
    private var days: [Day] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: entries) {
            calendar.startOfDay(for: $0.lastSeenDate)
        }
        return grouped.keys.sorted(by: >).map { day in
            Day(
                date: day,
                entries: grouped[day]!.sorted { ($0.lastSeen ?? 0) > ($1.lastSeen ?? 0) }
            )
        }
    }

    // MARK: - Dates

    private static func title(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Сегодня" }
        if calendar.isDateInYesterday(date) { return "Вчера" }

        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        return (sameYear ? dayFormatter : dayYearFormatter).string(from: date)
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM"
        return f
    }()

    private static let dayYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy"
        return f
    }()
}
