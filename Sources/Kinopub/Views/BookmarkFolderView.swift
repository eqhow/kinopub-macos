import SwiftUI

/// Полное содержимое папки закладок аккаунта kino.pub.
struct BookmarkFolderView: View {
    let folderID: Int
    let title: String
    var onBack: () -> Void

    @EnvironmentObject private var api: APIClient
    @State private var items: [KinopubItem] = []
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if loading {
                Spacer()
                ProgressView()
                    .scaleEffect(0.8)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else if items.isEmpty {
                Spacer()
                ContentUnavailableView(
                    "Пусто",
                    systemImage: "folder",
                    description: Text("В этой папке пока нет фильмов")
                )
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 160, maximum: 160), spacing: 18)],
                        alignment: .leading,
                        spacing: 20
                    ) {
                        ForEach(items) { item in
                            let sourceID = "bm-all-\(folderID)-\(item.id)"
                            ItemLink(item: item, sourceID: sourceID) {
                                PosterCard(item: item, frameID: sourceID)
                            }
                            .contextMenu {
                                Button("Убрать из «\(title)»") {
                                    remove(item)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            CloseCircleButton(action: onBack)

            Text(title)
                .font(.largeTitle.weight(.bold))
                .lineLimit(1)

            Spacer(minLength: 0)

            if !items.isEmpty {
                Text("\(items.count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
    }

    private func load() async {
        loading = true
        items = (try? await api.bookmarkItems(folderID: folderID)) ?? []
        loading = false
    }

    private func remove(_ item: KinopubItem) {
        Task {
            try? await api.removeFromBookmarks(folder: folderID, item: item.id)
            withAnimation(.easeInOut(duration: 0.2)) {
                items.removeAll { $0.id == item.id }
            }
        }
    }
}
