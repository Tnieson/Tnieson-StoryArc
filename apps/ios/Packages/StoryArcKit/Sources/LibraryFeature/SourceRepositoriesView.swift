public import SwiftUI

/// Browse community repositories and install their Aidoku-compatible sources.
public struct SourceRepositoriesView: View {
    @State private var manager = SourceRepositoryManager()
    private let model: LibraryModel
    @State private var repositoryAddress = ""
    @State private var showingAddRepository = false
    @State private var search = ""
    @State private var notice: String?

    public init(model: LibraryModel) { self.model = model }

    public var body: some View {
        List {
            if manager.repositories.isEmpty && !manager.loading {
                ContentUnavailableView {
                    Label { Text("source.repositories.empty.title", bundle: .module) } icon: {
                        Image(systemName: "shippingbox")
                    }
                } description: {
                    Text("source.repositories.empty.description", bundle: .module)
                }
            }

            ForEach(manager.repositories) { repository in
                Section {
                    ForEach(filteredSources(repository.sources)) { item in
                        sourceRow(item)
                    }
                } header: {
                    HStack {
                        Text(repository.name)
                        Spacer()
                        Text("\(repository.sources.count)")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(repository.url.absoluteString)
                        .textSelection(.enabled)
                }
            }

            if let error = manager.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(Text("source.repositories.title", bundle: .module))
        .searchable(text: $search, prompt: Text("source.repositories.search", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Task { await manager.reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(manager.loading)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddRepository = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .overlay {
            if manager.loading && manager.repositories.isEmpty {
                ProgressView { Text("source.repositories.loading", bundle: .module) }
            }
        }
        .task { await manager.reload() }
        .alert(
            // swiftlint:disable:next line_length
            Text(showingAddRepository ? "source.repositories.add.title" : "source.repositories.alert.title", bundle: .module),
            isPresented: Binding(
                get: { showingAddRepository || notice != nil },
                set: {
                    if !$0 {
                        showingAddRepository = false
                        notice = nil
                    }
                }
            )
        ) {
            if showingAddRepository {
                TextField(text: $repositoryAddress) {
                    Text("source.repositories.url", bundle: .module)
                }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(role: .cancel) { repositoryAddress = "" } label: {
                    Text("source.repositories.cancel", bundle: .module)
                }
                Button {
                    let address = repositoryAddress
                    repositoryAddress = ""
                    Task {
                        do {
                            try await manager.addRepository(address)
                        } catch {
                            notice = error.localizedDescription
                        }
                    }
                } label: {
                    Text("source.repositories.add.action", bundle: .module)
                }
            } else {
                Button(role: .cancel) { notice = nil } label: {
                    Text("source.repositories.ok", bundle: .module)
                }
            }
        } message: {
            if showingAddRepository {
                Text("source.repositories.add.message", bundle: .module)
            } else {
                Text(notice ?? "")
            }
        }
    }

    // Keep filtering outside the nested List builder to simplify SwiftUI type checking.
    private func filteredSources(_ sources: [RepositorySource]) -> [RepositorySource] {
        guard !search.isEmpty else { return sources }

        return sources.filter { item in
            let matchesName = item.name.localizedCaseInsensitiveContains(search)
            let matchesID = item.id.localizedCaseInsensitiveContains(search)
            let matchesLanguage = item.resolvedLanguages.contains { language in
                language.localizedCaseInsensitiveContains(search)
            }
            return matchesName || matchesID || matchesLanguage
        }
    }

    @ViewBuilder
    private func sourceRow(_ item: RepositorySource) -> some View {
        HStack(spacing: 12) {
            sourceIcon(item)
            sourceMetadata(item)
            Spacer(minLength: 8)
            sourceControls(item)
        }
        .padding(.vertical, 3)
    }

    private func sourceIcon(_ item: RepositorySource) -> some View {
        AsyncImage(url: item.resolvedIconURL) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Image(systemName: "puzzlepiece.extension")
                .foregroundStyle(.secondary)
        }
        .frame(width: 42, height: 42)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func sourceMetadata(_ item: RepositorySource) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.name)
                .font(.body)
            Group {
                if item.resolvedLanguages.isEmpty {
                    Text(
                        String(
                            localized: "source.repositories.languages.multiple",
                            bundle: .module.inChosenLanguage,
                            locale: .storyArc
                        )
                    )
                } else {
                    Text(item.resolvedLanguages.joined(separator: ", "))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            // swiftlint:disable:next line_length
            Text(String(localized: "source.repositories.version \(item.version) \(item.id)", bundle: .module.inChosenLanguage, locale: .storyArc))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func sourceControls(_ item: RepositorySource) -> some View {
        if manager.installing.contains(item.id) {
            ProgressView()
        } else if let source = manager.installedSources[item.id] {
            NavigationLink {
                AidokuSourceBrowserView(source: source, model: model)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.bordered)
            Button { install(item) } label: {
                Text("source.repositories.update", bundle: .module)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        } else {
            Button { install(item) } label: {
                Text("source.repositories.get", bundle: .module)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private func install(_ item: RepositorySource) {
        Task {
            do {
                try await manager.install(item)
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}
