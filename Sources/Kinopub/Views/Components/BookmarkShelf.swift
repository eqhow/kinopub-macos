import SwiftUI

/// Полка папки закладок: заголовок и одна строка постеров по ширине окна.
/// Последняя плитка — «+N ещё» со следующей обложкой, открывает полную папку.
struct BookmarkShelf: View {
    let title: String
    let items: [KinopubItem]
    /// Префикс для id анимации перелёта постера (уникален для полки).
    let sourcePrefix: String
    var onOpenAll: () -> Void
    var onRemove: (KinopubItem) -> Void

    /// Высота строки (постер + подпись под ним).
    private let rowHeight: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.bold))

            // GeometryReader берёт предложенную ширину, а не ширину содержимого,
            // поэтому строка корректно сужается вместе с окном.
            GeometryReader { geometry in
                row(width: geometry.size.width)
            }
            .frame(height: rowHeight)
        }
    }

    private func row(width: CGFloat) -> some View {
        let spacing: CGFloat = 16
        let slots = max(1, Int((width + spacing) / (PosterCard.width + spacing)))
        let total = items.count
        let needsCounter = total > slots
        let posterCount = needsCounter ? slots - 1 : min(total, slots)

        return HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<posterCount, id: \.self) { index in
                let item = items[index]
                let sourceID = "\(sourcePrefix)-\(item.id)"
                ItemLink(item: item, sourceID: sourceID) {
                    PosterCard(item: item, frameID: sourceID)
                }
                .contextMenu {
                    Button("Убрать из «\(title)»") {
                        onRemove(item)
                    }
                }
            }

            if needsCounter {
                let next = items[min(posterCount, total - 1)]
                counterTile(item: next, remaining: total - posterCount)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private func counterTile(item: KinopubItem, remaining: Int) -> some View {
        Button(action: onOpenAll) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.gray.opacity(0.12))
                RemoteImage(url: item.bestPoster) {
                    Color.gray.opacity(0.12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.black.opacity(0.55))
            }
            .overlay {
                VStack(spacing: 2) {
                    Text("+\(remaining)")
                        .font(.title2.weight(.bold))
                        .foregroundColor(.white)
                    Text("ещё")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.85))
                }
            }
            .frame(width: PosterCard.width, height: PosterCard.height)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}
