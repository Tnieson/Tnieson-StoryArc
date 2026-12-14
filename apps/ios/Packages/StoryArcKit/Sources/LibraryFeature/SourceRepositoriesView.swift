import SwiftUI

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
                ContentUnavailableView(
                    "No repositories yet",
                    systemImage: "shippingbox",
                    description: Text("Add an Aidoku source repository to browse its available sources.")
                )
            }

            ForEach(manager.repositories) { repository in
                Section {
                    ForEach(repository.sources.filter { item in
                        search.isEmpty || item.name.localizedCaseInsensitiveContains(search)
                            || item.id.localizedCaseInsensitiveContains(search)
                            || item.resolvedLanguages.contains { $0.localizedCaseInsensitiveContains(search) }
                    }) { item in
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
        .navigationTitle("Source Repositories")
        .searchable(text: $search, prompt: "Search sources")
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
                ProgressView("Loading repositories…")
            }
        }
        .task { await manager.reload() }
        .alert(
            showingAddRepository ? "Add repository" : "Source repository",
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
                TextField("Repository URL", text: $repositoryAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) { repositoryAddress = "" }
                Button("Add") {
                    let address = repositoryAddress
                    repositoryAddress = ""
                    Task {
                        do { try await manager.addRepository(address) }
                        catch { notice = error.localizedDescription }
                    }
                }
            } else {
                Button("OK", role: .cancel) { notice = nil }
            }
        } message: {
            if showingAddRepository {
                Text("Paste the repository URL. StoryArc accepts Aidoku repository index formats.")
            } else {
                Text(notice ?? "")
            }
        }
    }

    @ViewBuilder
    private func sourceRow(_ item: RepositorySource) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.resolvedIconURL) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "puzzlepiece.extension")
                    .foregroundStyle(.secondary)
            }
            .frame(width: 42, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body)
                Text(item.resolvedLanguages.isEmpty ? "Multiple languages" : item.resolvedLanguages.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Version \(item.version) · \(item.id)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            if manager.installing.contains(item.id) {
                ProgressView()
            } else if let source = manager.installedSources[item.id] {
                NavigationLink {
                    AidokuSourceBrowserView(source: source, model: model)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.bordered)
                Button("Update") { install(item) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button("Get") { install(item) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 3)
    }

    private func install(_ item: RepositorySource) {
        Task {
            do { try await manager.install(item) }
            catch { notice = error.localizedDescription }
        }
    }
}
