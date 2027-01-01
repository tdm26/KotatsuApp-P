import SwiftUI

/// Connects a home server, and lists the ones that are connected.
struct HomeServerView: View {
    @EnvironmentObject private var registry: SourceRegistry
    private enum Kind: String, CaseIterable { case komga = "Komga", catalog = "Kavita and others" }

    @State private var kind = Kind.komga
    @State private var user = ""
    @State private var password = ""
    @State private var address = ""
    @State private var apiKey = ""
    @State private var name = ""
    @State private var headers = ""
    @State private var showsHeaders = false
    @State private var isChecking = false
    @State private var problem: String?
    @State private var connected: String?
    @State private var changing: HomeServer?

    var body: some View {
        let known = Set(registry.repositories.map(\.source.id))
        let servers = HomeServers.shared.all.filter { known.contains($0.id) }
        Form {
            if !servers.isEmpty {
                Section {
                    ForEach(servers) { server in
                        NavigationLink(value: Screen.source(server.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name)
                                Text((server.moved ?? server.baseURL).absoluteString).font(.caption).foregroundStyle(.secondary)
                                if let away = server.away { Text(away.absoluteString).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { registry.removeServer(server.id) }
                            Button("Address") { changing = server }.tint(.blue)
                        }
                        .contextMenu { Button { changing = server } label: { Label("Change address", systemImage: "network") } }
                    }
                } header: {
                    Text("Connected")
                } footer: {
                    Text("Touch and hold a server to change its address, or to add one for when you're out.")
                }
            }
            Section {
                Picker("Kind", selection: $kind) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                TextField(kind == .komga ? "Address, like 192.168.1.5:25600" : "OPDS address", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if kind == .komga {
                    SecureField("API key", text: $apiKey)
                } else {
                    TextField("User name (if it asks for one)", text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password (if it asks for one)", text: $password)
                }
                TextField("Name (optional)", text: $name)
                DisclosureGroup("Behind a login page?", isExpanded: $showsHeaders) {
                    TextField("CF-Access-Client-Id: …", text: $headers, axis: .vertical)
                        .lineLimit(2...6)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("If Cloudflare Access or something like it guards your server, type the headers it asks for, one on each line. They are only sent to this server.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await connect() }
                } label: {
                    HStack {
                        Text(isChecking ? "Connecting…" : "Connect")
                        if isChecking { Spacer(); ProgressView() }
                    }
                }
                .disabled(isChecking || address.trimmingCharacters(in: .whitespaces).isEmpty || (kind == .komga && apiKey.trimmingCharacters(in: .whitespaces).isEmpty))
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                if let connected { Label("\(connected) is connected. Find it in Explore.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            } header: {
                Text("Add a server")
            } footer: {
                Text(kind == .catalog
                     ? "For servers with an OPDS catalog, such as Kavita, Ubooquity and Calibre. Copy the OPDS address from the server's settings; Kavita's already has your key in it. The key and password stay in this device's Keychain. Outside your home the address has to start with https."
                     : "Komga is a free program that shares the comics on your own computer. Make an API key in Komga's web page, in your account settings. The key stays in this device's Keychain. Outside your home the address has to start with https. Chapters you finish are marked as read on the server too, and it remembers your page, so you can go on on another device.")
            }
        }
        .sheet(item: $changing) { server in
            ServerAddressView(server: server, repository: registry.repository(for: server.id))
        }
        .navigationTitle("Home server")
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
        guard let extra = HomeServer.headers(in: headers) else {
            problem = "Each header needs its own line, like CF-Access-Client-Id: 1234."
            return
        }
        isChecking = true
        defer { isChecking = false }
        if kind == .catalog {
            await connectCatalog(url, name: typed.isEmpty ? url.host ?? "Home server" : typed, extra: extra)
            return
        }
        let server = HomeServer(name: typed.isEmpty ? "Komga" : typed, baseURL: url)
        do {
            _ = try await KomgaRepository(server: server, apiKey: key, extraHeaders: extra).listManga(query: "", order: .alphabetical, page: 0)
            registry.addServer(server, apiKey: key, headers: headers)
            connected = server.name
            (address, apiKey, name, headers) = ("", "", "", "")
        } catch {
            let text = error.localizedDescription
            problem = text.contains("HTTP 401") || text.contains("HTTP 403")
                ? "The server didn't accept this API key."
                : text + " If your phone just asked about devices on your network, allow it and tap Connect again."
        }
    }

    private func connectCatalog(_ url: URL, name: String, extra: [String: String]) async {
        var origin = URLComponents()
        (origin.scheme, origin.host, origin.port) = (url.scheme, url.host, url.port)
        guard let base = origin.url else { return }
        // With only the server's address, try the places where these catalogs usually are.
        let paths = url.path.isEmpty ? ["/opds", "/opds-comics", "/opds/v1.2/catalog", "/"] : [url.path]
        for path in paths {
            let (catalog, login) = HomeServerLogin.split(path: path, user: user.trimmingCharacters(in: .whitespaces), password: password)
            let server = HomeServer(name: name, baseURL: base, catalog: catalog)
            do {
                _ = try await CatalogRepository(server: server, login: login, extraHeaders: extra).folder(catalog)
                registry.addServer(server, apiKey: String(decoding: try JSONEncoder().encode(login), as: UTF8.self), headers: headers)
                (connected, problem) = (server.name, nil)
                (address, user, password, self.name, headers) = ("", "", "", "", "")
                return
            } catch {
                let text = error.localizedDescription
                if text.contains("HTTP 401") || text.contains("HTTP 403") {
                    problem = "The server didn't accept this address or login."
                    return
                }
                problem = text + " Check that OPDS is turned on in the server's settings. If your phone just asked about devices on your network, allow it and tap Connect again."
            }
        }
    }
}
