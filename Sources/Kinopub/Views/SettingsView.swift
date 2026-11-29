import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var api: APIClient
    @AppStorage("kinopub.apiBase") private var customAPIBase = ""
    @AppStorage("letterboxd.username") private var letterboxdUser = ""
    @AppStorage("letterboxd.autoSync") private var letterboxdAutoSync = true
    @AppStorage("kinopub.watchLaterFolderID") private var watchLaterFolderID = 0
    @ObservedObject private var letterboxdSync = LetterboxdSyncService.shared
    @State private var newAPIBase = ""
    @State private var saved = false
    @State private var bookmarkFolders: [APIClient.BookmarkFolder] = []
    @State private var foldersLoading = false

    var body: some View {
        TabView {
            Form {
                Section("API сервера kino.pub") {
                    TextField("Адрес API", text: $newAPIBase)
                        .textFieldStyle(.roundedBorder)
                        .onAppear {
                            newAPIBase = customAPIBase
                        }

                    HStack(spacing: 10) {
                        Button("Сохранить") {
                            customAPIBase = newAPIBase.trimmingCharacters(in: .whitespacesAndNewlines)
                            withAnimation { saved = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                withAnimation { saved = false }
                            }
                        }
                        .disabled(newAPIBase.trimmingCharacters(in: .whitespacesAndNewlines) == customAPIBase)

                        if !customAPIBase.isEmpty {
                            Button("Сбросить на умолчание") {
                                customAPIBase = ""
                                newAPIBase = ""
                                withAnimation { saved = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                    withAnimation { saved = false }
                                }
                            }
                        }
                    }

                    if saved {
                        Label("Сохранено. Перезапустите приложение, чтобы изменения вступили в силу.",
                              systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundColor(.green)
                    }

                    Text("По умолчанию: https://api.service-kp.com")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("Можно также задать через переменную окружения KINOPUB_API_BASE")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Section("TMDB API (для логотипов)") {
                    Text("Ключ TMDB (v3) можно задать через переменную окружения KINOPUB_TMDB_KEY или\n`defaults write com.kinopub.mac kinopub.tmdbKey \"...\"`")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Сеть", systemImage: "network")
            }

            Form {
                Section("Папка «Смотреть позже»") {
                    Picker("Какая папка используется", selection: $watchLaterFolderID) {
                        Text("Создавать автоматически").tag(0)
                        ForEach(bookmarkFolders) { folder in
                            Text(folder.title).tag(folder.id)
                        }
                    }

                    HStack(spacing: 10) {
                        Button("Обновить список") {
                            Task { await loadFolders() }
                        }
                        .disabled(foldersLoading)

                        if foldersLoading {
                            ProgressView().controlSize(.small)
                        }
                    }

                    Text("Выберите уже существующую папку закладок, если не хотите, чтобы приложение создавало новую. Если папка не выбрана, «Смотреть позже» ищется по названию, а при отсутствии — создаётся автоматически.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Закладки", systemImage: "folder")
            }

            Form {
                Section("Letterboxd") {
                    TextField("Имя пользователя или ссылка на профиль", text: $letterboxdUser)
                        .textFieldStyle(.roundedBorder)

                    Toggle("Синхронизировать при запуске", isOn: $letterboxdAutoSync)

                    HStack(spacing: 10) {
                        Button("Синхронизировать сейчас") {
                            Task {
                                await letterboxdSync.sync(api: api, username: letterboxdUser)
                            }
                        }
                        .disabled(letterboxdSync.running
                                  || letterboxdUser.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if letterboxdSync.running {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }

                    if !letterboxdSync.status.isEmpty {
                        Text(letterboxdSync.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let last = letterboxdSync.lastSync {
                        Text("Последняя синхронизация: \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    if !letterboxdSync.unmatched.isEmpty {
                        DisclosureGroup("Не найдено в kino.pub: \(letterboxdSync.unmatched.count)") {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(letterboxdSync.unmatched, id: \.self) { title in
                                        Text(title)
                                            .font(.caption2)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .frame(maxHeight: 120)
                        }
                        .font(.caption)
                    }

                    Text("Публичный watchlist импортируется в папку «Смотреть позже» kino.pub. Сопоставление по названию и году — часть фильмов может не найтись.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Letterboxd", systemImage: "film.stack")
            }
        }
        .task { await loadFolders() }
        .frame(width: 520, height: 460)
    }

    private func loadFolders() async {
        foldersLoading = true
        defer { foldersLoading = false }
        let list = (try? await api.bookmarkFolders()) ?? []
        bookmarkFolders = list
        // Если сохранённая папка исчезла — возвращаемся к авто-режиму.
        if watchLaterFolderID != 0, !list.contains(where: { $0.id == watchLaterFolderID }) {
            watchLaterFolderID = 0
        }
    }
}