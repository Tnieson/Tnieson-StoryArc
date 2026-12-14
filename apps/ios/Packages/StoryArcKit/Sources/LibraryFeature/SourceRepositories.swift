import Foundation
import Observation
import AidokuRunner
import ReadiumZIPFoundation


/// Aidoku-compatible repository metadata. Runtime source execution is provided by AidokuRunner.
public struct RepositorySource: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let version: Int
    public let iconURL: String?
    public let downloadURL: String?
    public let languages: [String]?
    public let contentRating: SourceContentRating?
    public let altNames: [String]?
    public let baseURL: String?
    public let minAppVersion: String?
    public let maxAppVersion: String?
    public let lang: String?
    public let nsfw: Int?
    public let file: String?
    public let icon: String?
    public var repositoryURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, name, version, iconURL, downloadURL, languages, contentRating
        case altNames, baseURL, minAppVersion, maxAppVersion, lang, nsfw, file, icon
    }

    public var resolvedDownloadURL: URL? {
        guard let repositoryURL else { return nil }
        if let downloadURL { return URL(string: downloadURL, relativeTo: repositoryURL)?.absoluteURL }
        if let file { return URL(string: "sources/\(file)", relativeTo: repositoryURL)?.absoluteURL }
        return nil
    }

    public var resolvedIconURL: URL? {
        guard let repositoryURL else { return nil }
        if let iconURL { return URL(string: iconURL, relativeTo: repositoryURL)?.absoluteURL }
        if let icon { return URL(string: "icons/\(icon)", relativeTo: repositoryURL)?.absoluteURL }
        return nil
    }

    public var resolvedLanguages: [String] { languages ?? lang.map { [$0] } ?? [] }
    public var resolvedRating: SourceContentRating {
        if let contentRating { return contentRating }
        if let nsfw, let rating = SourceContentRating(rawValue: nsfw) { return rating }
        return .safe
    }

    public func from(repository: URL) -> Self {
        var copy = self
        copy.repositoryURL = repository
        return copy
    }
}

public struct SourceRepository: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let feedbackURL: URL?
    public let sources: [RepositorySource]
    public var id: URL { url }
}

private struct RepositoryDocument: Decodable {
    let name: String
    let feedbackURL: String?
    let sources: [RepositorySource]
}

/// Owns configured repository URLs and installed Aidoku-compatible WASM sources.
/// The same index formats as Aidoku are accepted: modern repository JSON and legacy source arrays.
@MainActor
@Observable
public final class SourceRepositoryManager {
    public private(set) var repositories: [SourceRepository] = []
    public private(set) var installedSources: [String: AidokuRunner.Source] = [:]
    public private(set) var loading = false
    public private(set) var errorMessage: String?
    public private(set) var installing: Set<String> = []

    private let defaults: UserDefaults
    private let session: URLSession
    private let root: URL
    private let key = "storyarc.aidoku.repositories.v1"

    public init(
        defaults: UserDefaults = .standard,
        session: URLSession = .shared,
        root: URL? = nil
    ) {
        self.defaults = defaults
        self.session = session
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StoryArc/SourceRepositories", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    public var repositoryURLs: [URL] {
        (defaults.stringArray(forKey: key) ?? []).compactMap(URL.init(string:))
    }

    public func reload() async {
        loading = true
        errorMessage = nil
        var loaded: [SourceRepository] = []
        for url in repositoryURLs {
            do {
                loaded.append(try await fetchRepository(url))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        repositories = loaded
        await loadInstalled()
        loading = false
    }

    public func addRepository(_ raw: String) async throws {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host != nil else { throw RepositoryError.invalidURL }
        guard !repositoryURLs.contains(url) else { return }
        let repository = try await fetchRepository(url)
        var urls = repositoryURLs
        urls.append(url)
        defaults.set(urls.map(\.absoluteString), forKey: key)
        repositories.append(repository)
        repositories.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func removeRepository(_ repository: SourceRepository) {
        defaults.set(repositoryURLs.filter { $0 != repository.url }.map(\.absoluteString), forKey: key)
        repositories.removeAll { $0.id == repository.id }
    }

    public func install(_ item: RepositorySource) async throws {
        guard !item.id.isEmpty, item.id != ".", item.id != "..",
              item.id.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil
        else { throw RepositoryError.invalidSourceIdentifier }
        guard let downloadURL = item.resolvedDownloadURL,
              ["https", "http"].contains(downloadURL.scheme?.lowercased() ?? "")
        else { throw RepositoryError.missingDownload }
        installing.insert(item.id)
        defer { installing.remove(item.id) }
        let (archiveURL, response) = try await session.download(from: downloadURL)
        guard (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 else {
            throw RepositoryError.downloadFailed
        }

        let destination = root.appendingPathComponent(item.id, isDirectory: true)
        let staging = root.appendingPathComponent(".\(item.id)-staging", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        guard let archive = Archive(url: archiveURL, accessMode: .read) else {
            throw RepositoryError.invalidArchive
        }
        for entry in archive {
            let relative = entry.path
            guard !relative.hasPrefix("/"),
                  !relative.split(separator: "/").contains(".."),
                  entry.type == .file || entry.type == .directory
            else { throw RepositoryError.invalidArchive }
            let output = staging.appendingPathComponent(relative)
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            _ = try archive.extract(entry, to: output)
        }

        let sourceDirectory = try Self.findSourceDirectory(in: staging)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: sourceDirectory, to: destination)
        let source = try await AidokuRunner.Source(url: destination)
        installedSources[item.id] = source
    }

    public func removeInstalledSource(id: String) {
        installedSources.removeValue(forKey: id)
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
    }

    private func loadInstalled() async {
        var loaded: [String: AidokuRunner.Source] = [:]
        for repository in repositories {
            for item in repository.sources {
                let directory = root.appendingPathComponent(item.id, isDirectory: true)
                if let source = try? await AidokuRunner.Source(url: directory) {
                    loaded[item.id] = source
                }
            }
        }
        installedSources = loaded
    }

    private func fetchRepository(_ url: URL) async throws -> SourceRepository {
        let candidates = url.lastPathComponent == "index.min.json"
            ? [url] : [url.appendingPathComponent("index.min.json"), url]
        var lastError: Error = RepositoryError.invalidRepository
        for candidate in candidates {
            do {
                let (data, response) = try await session.data(from: candidate)
                guard (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 else {
                    throw RepositoryError.invalidRepository
                }
                let decoder = JSONDecoder()
                if let document = try? decoder.decode(RepositoryDocument.self, from: data) {
                    return SourceRepository(
                        url: candidate.deletingLastPathComponent().appendingPathComponent(""),
                        name: document.name,
                        feedbackURL: document.feedbackURL.flatMap(URL.init(string:)),
                        sources: document.sources.map {
                            $0.from(repository: candidate.deletingLastPathComponent().appendingPathComponent(""))
                        }
                    )
                }
                let legacy = try decoder.decode([RepositorySource].self, from: data)
                return SourceRepository(
                    url: candidate.deletingLastPathComponent().appendingPathComponent(""),
                    name: candidate.deletingLastPathComponent().lastPathComponent,
                    feedbackURL: nil,
                    sources: legacy.map {
                        $0.from(repository: candidate.deletingLastPathComponent().appendingPathComponent(""))
                    }
                )
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func findSourceDirectory(in staging: URL) throws -> URL {
        if FileManager.default.fileExists(atPath: staging.appendingPathComponent("source.json").path) {
            return staging
        }
        let children = try FileManager.default.contentsOfDirectory(
            at: staging, includingPropertiesForKeys: [.isDirectoryKey]
        )
        for child in children {
            var isDirectory: ObjCBool = false
            // swiftlint:disable:next line_length
            if FileManager.default.fileExists(atPath: child.appendingPathComponent("source.json").path, isDirectory: &isDirectory),
               isDirectory.boolValue { return child }
        }
        throw RepositoryError.missingSourceManifest
    }
}

public enum RepositoryError: LocalizedError {
    // swiftlint:disable:next line_length
    case invalidURL, invalidRepository, invalidSourceIdentifier, missingDownload, downloadFailed, invalidArchive, missingSourceManifest

    public var errorDescription: String? {
        switch self {
        // swiftlint:disable:next line_length
        case .invalidURL: String(localized: "source.repositories.error.invalidURL", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .invalidRepository: String(localized: "source.repositories.error.invalidRepository", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .invalidSourceIdentifier: String(localized: "source.repositories.error.invalidSourceIdentifier", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .missingDownload: String(localized: "source.repositories.error.missingDownload", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .downloadFailed: String(localized: "source.repositories.error.downloadFailed", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .invalidArchive: String(localized: "source.repositories.error.archiveInvalid", bundle: .module.inChosenLanguage, locale: .storyArc)
        // swiftlint:disable:next line_length
        case .missingSourceManifest: String(localized: "source.repositories.error.missingManifest", bundle: .module.inChosenLanguage, locale: .storyArc)
        }
    }
}
