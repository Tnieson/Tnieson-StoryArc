import Foundation
import SwiftUI
import AidokuRunner
import ReadiumZIPFoundation

/// Search and browse one installed Aidoku source.
struct AidokuSourceBrowserView: View {
    let source: AidokuRunner.Source
    let model: LibraryModel

    @State private var query = ""
    @State private var results: [AidokuRunner.Manga] = []
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var page = 1
    @State private var hasMore = false

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            ForEach(results, id: \.key) { manga in
                NavigationLink {
                    AidokuMangaDetailView(source: source, manga: manga, model: model)
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: manga.cover.flatMap(URL.init(string:))) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "book.closed")
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 58, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(manga.title).font(.headline)
                            if let authors = manga.authors, !authors.isEmpty {
                                Text(authors.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let description = manga.description, !description.isEmpty {
                                Text(description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
            if hasMore {
                Button { Task { await search(nextPage: true) } } label: {
                    Text("source.repositories.loadMore", bundle: .module.inChosenLanguage, locale: .storyArc)
                }
                    .frame(maxWidth: .infinity)
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle(source.name)
        // swiftlint:disable:next line_length
        .searchable(text: $query, prompt: Text("source.repositories.search", bundle: .module.inChosenLanguage, locale: .storyArc))
        .onSubmit(of: .search) { Task { await search() } }
        .task { await search() }
    }

    private func search(nextPage: Bool = false) async {
        guard !loading else { return }
        loading = true
        errorMessage = nil
        let requestedPage = nextPage ? page + 1 : 1
        do {
            let response = try await source.getSearchMangaList(
                query: query.isEmpty ? nil : query,
                page: requestedPage,
                filters: []
            )
            if nextPage {
                results.append(contentsOf: response.entries)
            } else {
                results = response.entries
            }
            page = requestedPage
            hasMore = response.hasNextPage
        } catch {
            errorMessage = error.localizedDescription
        }
        loading = false
    }
}

/// Presents a source's chapters and imports a downloaded chapter as a CBZ, so the existing
/// StoryArc publication index and reader remain the only reading path.
private struct AidokuMangaDetailView: View {
    let source: AidokuRunner.Source
    let manga: AidokuRunner.Manga
    let model: LibraryModel

    @State private var details: AidokuRunner.Manga?
    @State private var loading = false
    @State private var downloading: Set<String> = []
    @State private var errorMessage: String?
    @State private var imported = false

    private var chapters: [AidokuRunner.Chapter] { details?.chapters ?? manga.chapters ?? [] }

    var body: some View {
        List {
            if let description = details?.description ?? manga.description, !description.isEmpty {
                Text(description).font(.callout).foregroundStyle(.secondary)
            }
            // swiftlint:disable:next line_length
            if loading { ProgressView { Text("source.repositories.chapters.loading", bundle: .module.inChosenLanguage, locale: .storyArc) } }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            if imported {
                Label {
                    Text("source.repositories.chapter.added", bundle: .module.inChosenLanguage, locale: .storyArc)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
                    .foregroundStyle(.green)
            }
            Section {
                ForEach(chapters) { chapter in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            if let title = chapter.title, !title.isEmpty {
                                Text(title)
                            } else {
                                HStack(spacing: 4) {
                                    // swiftlint:disable:next line_length
                                    Text("source.repositories.chapter", bundle: .module.inChosenLanguage, locale: .storyArc)
                                    Text(chapter.chapterNumber.map { String($0) } ?? chapter.key)
                                }
                            }
                            if let date = chapter.dateUploaded {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if downloading.contains(chapter.key) {
                            ProgressView()
                        } else {
                            Button { Task { await download(chapter) } } label: {
                                // swiftlint:disable:next line_length
                                Text("source.repositories.download", bundle: .module.inChosenLanguage, locale: .storyArc)
                            }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("source.repositories.chapters", bundle: .module.inChosenLanguage, locale: .storyArc)
            }
        }
        .navigationTitle(manga.title)
        .task {
            guard details == nil else { return }
            loading = true
            do {
                details = try await source.getMangaUpdate(manga: manga, needsDetails: true, needsChapters: true)
            } catch {
                errorMessage = error.localizedDescription
            }
            loading = false
        }
    }

    // The page pipeline coordinates multiple Aidoku page representations and the existing importer.
    // This orchestration intentionally handles each Aidoku page representation in one pass.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func download(_ chapter: AidokuRunner.Chapter) async {
        guard !downloading.contains(chapter.key) else { return }
        downloading.insert(chapter.key)
        errorMessage = nil
        defer { downloading.remove(chapter.key) }
        do {
            let pages = try await source.getPageList(manga: details ?? manga, chapter: chapter)
            guard !pages.isEmpty else { throw SourceImportError.noPages }

            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("StoryArc-Aidoku-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }

            for (index, page) in pages.enumerated() {
                let fallbackName = String(format: "%04d", index + 1)
                let destination: URL
                switch page.content {
                case let .url(url, context):
                    let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
                    destination = work.appendingPathComponent(fallbackName + "." + ext)
                    let request: URLRequest
                    if source.features.providesImageRequests {
                        request = try await source.getImageRequest(url: url.absoluteString, context: context)
                    } else {
                        request = URLRequest(url: url)
                    }
                    let (data, response) = try await URLSession.shared.data(for: request)
                    guard let httpResponse = response as? HTTPURLResponse,
                          httpResponse.statusCode < 400,
                          !data.isEmpty else {
                        throw SourceImportError.pageDownloadFailed(index + 1)
                    }
                    if source.features.processesPages {
                        let imageReference = try await source.runner.store(value: data)
                        defer {
                            Task { try? await source.runner.remove(value: imageReference) }
                        }
                        // swiftlint:disable:next line_length
                        let responseHeaders = httpResponse.allHeaderFields.reduce(into: [String: String]()) { headers, field in
                            guard let key = field.key as? String else { return }
                            headers[key] = String(describing: field.value)
                        }
                        let aidokuResponse = AidokuRunner.Response(
                            code: httpResponse.statusCode,
                            headers: responseHeaders,
                            request: AidokuRunner.Request(
                                url: request.url,
                                headers: request.allHTTPHeaderFields ?? [:]
                            ),
                            image: imageReference
                        )
                        guard let processed = try await source.processPageImage(
                            response: aidokuResponse,
                            context: context
                        ), let processedData = processed.pngData() else {
                            throw SourceImportError.pageProcessingFailed
                        }
                        try processedData.write(to: destination, options: .atomic)
                    } else {
                        try data.write(to: destination, options: .atomic)
                    }
                case let .zipFile(url, filePath):
                    let ext = URL(fileURLWithPath: filePath).pathExtension.isEmpty
                        ? "jpg" : URL(fileURLWithPath: filePath).pathExtension
                    destination = work.appendingPathComponent(fallbackName + "." + ext)
                    let (archiveURL, _) = try await URLSession.shared.download(from: url)
                    guard let archive = Archive(url: archiveURL, accessMode: .read),
                          let entry = archive[filePath] else { throw SourceImportError.invalidPageArchive }
                    try archive.extract(entry, to: destination)
                case let .image(image):
                    destination = work.appendingPathComponent(fallbackName + ".png")
                    guard let data = image.pngData() else {
                        throw SourceImportError.unsupportedPage
                    }
                    try data.write(to: destination, options: .atomic)
                case .text:
                    throw SourceImportError.unsupportedPage
                }
            }

            let cbz = FileManager.default.temporaryDirectory
                // swiftlint:disable:next line_length
                .appendingPathComponent("\(safeFilename(manga.title)) - \(safeFilename(chapter.title ?? "Chapter")).cbz")
            try? FileManager.default.removeItem(at: cbz)
            try FileManager.default.zipItem(
                at: work,
                to: cbz,
                shouldKeepParent: false,
                compressionMethod: .deflate
            )
            let countBeforeImport = model.publications.count
            model.importFailure = nil
            await model.importFile(cbz)
            try? FileManager.default.removeItem(at: cbz)
            if model.importFailure != nil {
                throw SourceImportError.storyArcImportFailed
            }
            guard model.publications.count > countBeforeImport
                || model.publications.contains(where: { $0.displayTitle == manga.title })
            else { throw SourceImportError.storyArcImportFailed }
            imported = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func safeFilename(_ value: String) -> String {
        let safe = value.replacingOccurrences(of: "[^A-Za-z0-9 ._-]", with: "_", options: .regularExpression)
        return String(safe.prefix(80))
    }
}

private enum SourceImportError: LocalizedError {
    // swiftlint:disable:next line_length
    case noPages, unsupportedPage, invalidPageArchive, pageDownloadFailed(Int), pageProcessingFailed, storyArcImportFailed

    var errorDescription: String? {
        switch self {
        // swiftlint:disable:next line_length
        case .noPages: String(localized: "source.repositories.error.noPages", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .unsupportedPage: String(localized: "source.repositories.error.unsupportedPage", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .invalidPageArchive: String(localized: "source.repositories.error.invalidArchive", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .pageDownloadFailed: String(localized: "source.repositories.error.pageDownload", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .pageProcessingFailed: String(localized: "source.repositories.error.pageProcessing", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .storyArcImportFailed: String(localized: "source.repositories.error.importFailed", bundle: .module.inChosenLanguage, locale: .storyArc)
        }
    }
}
