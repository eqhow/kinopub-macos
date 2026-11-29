import SwiftUI

/// Карточка папки закладок в стиле «подборок»: превью до трёх фильмов,
/// на последней ячейке — «+N» (сколько фильмов в папке).
struct BookmarkFolderCard: View {
    let title: String
    let items: [KinopubItem]
    var onOpen: () -> Void

    private let spacing: CGFloat = 8
    private let padding: CGFloat = 14
    private let posterAspect: CGFloat = 2.0 / 3.0
    private let previewCells = 3

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 12) {
                grid
                    .padding(padding)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )

                Text(title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var total: Int { items.count }
    private var needsCounter: Bool { total > previewCells }
    private var shownPosters: Int { needsCounter ? previewCells - 1 : min(total, previewCells) }

    private var grid: some View {
        HStack(spacing: spacing) {
            ForEach(0..<previewCells, id: \.self) { index in
                cell(index)
            }
        }
    }

    @ViewBuilder
    private func cell(_ index: Int) -> some View {
        Group {
            if needsCounter && index == previewCells - 1 {
                counterCell(item: items[index])
            } else if index < shownPosters {
                RemoteImage(url: items[index].bestPoster, contentMode: .fill) {
                    Color.gray.opacity(0.1)
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(posterAspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    /// Обложка последнего превью под затемнением + счётчик фильмов в папке.
    private func counterCell(item: KinopubItem) -> some View {
        ZStack {
            Color.gray.opacity(0.1)
            RemoteImage(url: item.bestPoster, contentMode: .fill) {
                Color.gray.opacity(0.1)
            }
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.black.opacity(0.55))
            Text("+\(total)")
                .font(.headline.weight(.bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(4)
        }
    }
}
