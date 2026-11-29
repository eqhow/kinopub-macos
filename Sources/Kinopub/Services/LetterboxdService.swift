import Foundation

/// Фильм из публичного watchlist Letterboxd.
struct LetterboxdFilm: Hashable {
    let title: String
    let year: Int?
    let slug: String
}

/// Импорт публичного watchlist Letterboxd в папку «Смотреть позже» kino.pub.
///
/// Официального API у Letterboxd нет, поэтому читаем публичные страницы
/// watchlist (без авторизации) и сопоставляем фильмы по названию и году.
enum LetterboxdService {
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    enum SyncError: LocalizedError {
        case badUsername
        case profileUnavailable

        var errorDescription: String? {
            switch self {
            case .badUsername: return "Укажите имя пользователя Letterboxd"
            case .profileUnavailable: return "Профиль Letterboxd недоступен (закрыт или не существует)"
            }
        }
    }

    /// Все фильмы из watchlist пользователя (постранично).
    static func watchlist(username raw: String) async throws -> [LetterboxdFilm] {
        let username = normalizeUsername(raw)
        guard !username.isEmpty else { throw SyncError.badUsername }

        var films: [LetterboxdFilm] = []
        var seen = Set<String>()

        for page in 1...100 {
            if Task.isCancelled { break }
            let urlString = page == 1
                ? "https://letterboxd.com/\(username)/watchlist/"
                : "https://letterboxd.com/\(username)/watchlist/page/\(page)/"
            guard let url = URL(string: urlString) else { break }

            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 30

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                if page == 1 { throw SyncError.profileUnavailable }
                break
            }

            let pageFilms = parse(String(decoding: data, as: UTF8.self))
            if pageFilms.isEmpty { break }
            for film in pageFilms where seen.insert(film.slug).inserted {
                films.append(film)
            }

            try? await Task.sleep(nanoseconds: 300_000_000)
        }

        return films
    }

    /// Достаём фильмы из HTML: атрибуты `data-item-name` / `data-item-slug`.
    private static func parse(_ html: String) -> [LetterboxdFilm] {
        let pattern = #"data-item-name="([^"]+)"[^>]*data-item-slug="([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        return regex.matches(in: html, range: range).compactMap { match in
            guard match.numberOfRanges == 3,
                  let nameRange = Range(match.range(at: 1), in: html),
                  let slugRange = Range(match.range(at: 2), in: html) else { return nil }

            let name = decodeEntities(String(html[nameRange]))
            let slug = String(html[slugRange])

            var title = name
            var year: Int?
            if let yearRange = name.range(of: #"\((\d{4})\)\s*$"#, options: .regularExpression) {
                year = Int(name[yearRange].trimmingCharacters(in: CharacterSet(charactersIn: "() ")))
                title = String(name[..<yearRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            return LetterboxdFilm(title: title, year: year, slug: slug)
        }
    }

    /// HTML-сущности в названиях (`&#039;`, `&amp;` и т.п.).
    private static func decodeEntities(_ string: String) -> String {
        var value = string
        let entities = [
            "&amp;": "&", "&quot;": "\"", "&#039;": "'", "&#39;": "'",
            "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "
        ]
        for (entity, replacement) in entities {
            value = value.replacingOccurrences(of: entity, with: replacement)
        }
        return value
    }

    /// Принимаем и ник, и ссылку на профиль.
    static func normalizeUsername(_ raw: String) -> String {        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let url = URL(string: value), url.host != nil {
            value = url.path
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "@/ "))
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        return value
    }
}

/// Синхронизация Letterboxd → «Смотреть позже» kino.pub.
@MainActor
final class LetterboxdSyncService: ObservableObject {
    static let shared = LetterboxdSyncService()

    @Published private(set) var running = false
    @Published private(set) var status = ""
    @Published private(set) var unmatched: [String] = []
    @Published private(set) var lastSync: Date?

    private init() {
        lastSync = UserDefaults.standard.object(forKey: "letterboxd.lastSync") as? Date
    }

    /// Загружает watchlist и добавляет найденные фильмы в «Смотреть позже».
    /// Повторный запуск безопасен: уже добавленные пропускаются.
    func sync(api: APIClient, username raw: String) async {
        guard !running else { return }
        running = true
        unmatched = []
        defer { running = false }

        do {
            status = "Загружаем watchlist Letterboxd…"
            let allFilms = try await LetterboxdService.watchlist(username: raw)
            guard !allFilms.isEmpty else {
                status = "Watchlist пуст или профиль закрыт"
                return
            }

            // Letterboxd отдаёт watchlist от самых свежих добавлений к старым.
            // kino.pub показывает в папке последние добавленные сверху, поэтому
            // идём по списку с конца: свежие фильмы добавляются последними и
            // оказываются вверху «Смотреть позже».
            let films = Array(allFilms.reversed())

            status = "Готовим папку «Смотреть позже»…"
            let folder = try await api.watchLaterFolder()
            var existing = Set((try? await api.watchLaterItems())?.map(\.id) ?? [])

            var added = 0
            for (index, film) in films.enumerated() {
                if Task.isCancelled { break }
                status = "Сопоставление \(index + 1) из \(films.count)… добавлено \(added)"

                let results = (try? await api.search(film.title)) ?? []
                if let match = bestMatch(for: film, in: results) {
                    if !existing.contains(match.id) {
                        do {
                            try await api.addToBookmarks(folder: folder.id, item: match.id)
                            existing.insert(match.id)
                            added += 1
                        } catch {
                            // Пропускаем проблемный тайтл, продолжаем синк.
                        }
                    }
                } else {
                    unmatched.append(film.year.map { "\(film.title) (\($0))" } ?? film.title)
                }

                try? await Task.sleep(nanoseconds: 120_000_000)
            }

            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: "letterboxd.lastSync")
            status = "Готово: добавлено \(added) из \(films.count)"
                + (unmatched.isEmpty ? "" : ", не найдено \(unmatched.count)")
        } catch {
            status = "Ошибка: \(error.localizedDescription)"
        }
    }

    /// Ищем лучшее совпадение по названию (русскому или оригинальному) и году.
    private func bestMatch(for film: LetterboxdFilm, in results: [KinopubItem]) -> KinopubItem? {
        let target = Self.normalized(film.title)
        guard !target.isEmpty else { return nil }

        var best: (item: KinopubItem, score: Int)?
        for item in results {
            let parts = item.title
                .split(separator: "/")
                .map { Self.normalized(String($0)) }

            var score = 0
            if parts.contains(target) {
                score += 6
            } else if parts.contains(where: { $0.contains(target) }) {
                score += 3
            } else if parts.contains(where: { target.contains($0) && $0.count > 3 }) {
                score += 2
            } else {
                continue
            }

            if let filmYear = film.year, let itemYear = item.year {
                if filmYear == itemYear { score += 4 }
                else if abs(filmYear - itemYear) <= 1 { score += 1 }
                else { score -= 5 }
            }

            if score > (best?.score ?? 0) {
                best = (item, score)
            }
        }

        guard let best, best.score >= 5 else { return nil }
        return best.item
    }

    private static func normalized(_ string: String) -> String {
        let folded = string.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let cleaned = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }
}
