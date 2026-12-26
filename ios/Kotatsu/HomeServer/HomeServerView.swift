import SwiftUI

/// Connects a Komga server, and lists the ones that are connected.
struct HomeServerView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @State private var address = ""
    @State private var apiKey = ""
    @State private var name = ""
    @State private var isChecking = false
    @State private var problem: String?
    @State private var connected: String?

    var body: some View {
        let servers = registry.repositories.compactMap { ($0 as? KomgaRepository)?.server }
        Form {
            if !servers.isEmpty {
                Section("Connected") {
                    ForEach(servers) { server in
                        NavigationLink(value: SourceRoute(sourceID: server.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name)
                                Text(server.baseURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions { Button("Remove", role: .destructive) { registry.removeServer(server.id) } }
                    }
                }
            }
            Section {
                TextField("Address, like 192.168.1.5:25600", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API key", text: $apiKey)
                TextField("Name (optional)", text: $name)
                Button {
                    Task { await connect() }
                } label: {
                    HStack {
                        Text(isChecking ? "Connecting…" : "Connect")
                        if isChecking { Spacer(); ProgressView() }
                    }
                }
                .disabled(isChecking || address.trimmingCharacters(in: .whitespaces).isEmpty || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                if let connected { Label("\(connected) is connected. Find it in Explore.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            } header: {
                Text("Add a server")
            } footer: {
                Text("Komga is a free program that shares the comics on your own computer. Make an API key in Komga's web page, in your account settings. The key stays in this device's Keychain. Outside your home the address has to start with https. Chapters you finish are marked as read on the server too.")
            }
        }
        .navigationTitle("Komga server")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func connect() async {
        problem = nil
        connected = nil
        guard let url = HomeServer.address(address) else {
            problem = "That doesn't look like an address. Try something like 192.168.1.5:25600."
            return
        }
        guard url.scheme == "https" || HomeServer.isAtHome(url.host ?? "") else {
            problem = "This address needs https, because your key would be sent over the internet unprotected."
            return
        }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let server = HomeServer(name: typed.isEmpty ? "Komga" : typed, baseURL: url)
        isChecking = true
        defer { isChecking = false }
        do {
            _ = try await KomgaRepository(server: server, apiKey: key).listManga(query: "", order: .alphabetical, page: 0)
            registry.addServer(server, apiKey: key)
            connected = server.name
            (address, apiKey, name) = ("", "", "")
        } catch {
            let text = error.localizedDescription
            problem = text.contains("HTTP 401") || text.contains("HTTP 403")
                ? "The server didn't accept this API key."
                : text + " If your phone just asked about devices on your network, allow it and tap Connect again."
        }
    }
}
