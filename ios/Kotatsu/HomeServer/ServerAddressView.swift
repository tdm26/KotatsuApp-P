import SwiftUI

/// Changes where a connected server is found. Its titles, covers and places stay, because they keep the first address as their name for it.
struct ServerAddressView: View {
    let server: HomeServer
    let repository: MangaRepository?
    @Environment(\.dismiss) private var dismiss
    @State private var address: String
    @State private var away: String
    @State private var problem: String?
    @State private var isChecking = false

    init(server: HomeServer, repository: MangaRepository?) {
        self.server = server
        self.repository = repository
        _address = State(initialValue: (server.moved ?? server.baseURL).absoluteString)
        _away = State(initialValue: server.away?.absoluteString ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Address", text: $address)
                } header: {
                    Text("Address")
                } footer: {
                    Text("Change this when your server got another address. Your titles and your place in them stay.")
                }
                Section {
                    field("https://comics.example.com", text: $away)
                } header: {
                    Text("Address when you're out (optional)")
                } footer: {
                    Text("The app uses this one on mobile data, and whenever the first address doesn't answer. It has to lead to the same server and start with https.")
                }
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            }
            .navigationTitle(server.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isChecking { ProgressView() } else { Button("Save") { Task { await save() } } }
                }
            }
        }
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private func save() async {
        problem = nil
        guard let main = HomeServer.address(address) else {
            problem = "That doesn't look like an address. Try something like 192.168.1.5:25600."
            return
        }
        var other: URL?
        if !away.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let url = HomeServer.address(away) else {
                problem = "The address for when you're out doesn't look right."
                return
            }
            other = url
        }
        guard [main, other].compactMap({ $0 }).allSatisfy({ $0.scheme == "https" || HomeServer.isAtHome($0.host ?? "") }) else {
            problem = "An address outside your home needs https, because your key would be sent over the internet unprotected."
            return
        }
        let before = (server.moved, server.away)
        HomeServers.shared.setAddresses(server.id, main: main, away: other)
        isChecking = true
        defer { isChecking = false }
        do {
            if let catalog = repository as? CatalogRepository { _ = try await catalog.folder(catalog.rootPlace) }
            else { _ = try await repository?.listManga(query: "", order: .alphabetical, page: 0) }
            dismiss()
        } catch {
            HomeServers.shared.setAddresses(server.id, main: before.0 ?? server.baseURL, away: before.1)
            problem = error.localizedDescription + " The old address was kept."
        }
    }
}
