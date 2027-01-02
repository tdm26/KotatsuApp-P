import SwiftUI

/// Tells the user when a newer build is on the GitHub release page. Sideloaded apps get no updates by
/// themselves, so without this nobody would know. Asks GitHub at most once a day and never installs anything.
@MainActor
final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()

    struct Release: Codable, Equatable {
        let build: Int
        let notes: [String]
    }

    nonisolated static let releasePage = URL(string: "https://github.com/tdm26/KotatsuApp-P/releases/tag/ios-latest")!
    nonisolated static var sourceFile: String {
        "https://github.com/tdm26/KotatsuApp-P/releases/download/ios-latest/" + (isDuoBuild ? "altstore-duo.json" : "altstore.json")
    }
    private static let api = URL(string: "https://api.github.com/repos/tdm26/KotatsuApp-P/releases/tags/ios-latest")!

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: Key.isOn) } }
    @Published private(set) var latest: Release? { didSet { defaults.set(try? JSONEncoder().encode(latest), forKey: Key.latest) } }
    @Published private(set) var isChecking = false
    @Published private(set) var message: String?
    @Published private var hiddenBuild: Int { didSet { defaults.set(hiddenBuild, forKey: Key.hidden) } }

    private enum Key {
        static let isOn = "kotatsu.app-updates.on"
        static let latest = "kotatsu.app-updates.latest"
        static let hidden = "kotatsu.app-updates.hidden"
        static let lastCheck = "kotatsu.app-updates.last-check"
    }

    private let defaults: UserDefaults
    private let session: URLSession
    private let installedBuild: Int
    private let known: Set<String>

    init(defaults: UserDefaults = .standard, session: URLSession = .shared, known: [String]? = nil,
         installedBuild: Int = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0) {
        self.defaults = defaults
        self.session = session
        self.installedBuild = installedBuild
        self.known = Set(known ?? WhatsNew.shared.notes)
        isOn = defaults.object(forKey: Key.isOn) as? Bool ?? true
        hiddenBuild = defaults.integer(forKey: Key.hidden)
        latest = defaults.data(forKey: Key.latest).flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
    }

    /// The newer build, if there is one. Builds made in Xcode have a tiny build number and are left alone.
    var newer: Release? {
        guard installedBuild >= 10, let latest, latest.build > installedBuild else { return nil }
        // The release lists every change there ever was; this app already has most of them.
        return Release(build: latest.build, notes: latest.notes.filter { !known.contains($0) })
    }

    /// The same, for the library: only while the check is on and until it's hidden.
    var announced: Release? {
        guard isOn, let newer, newer.build > hiddenBuild else { return nil }
        return newer
    }

    func hide() { hiddenBuild = latest?.build ?? hiddenBuild }

    func checkIfDue() async {
        guard isOn, installedBuild >= 10 else { return }
        guard Date().timeIntervalSince1970 - defaults.double(forKey: Key.lastCheck) > 20 * 3600 else { return }
        await check()
    }

    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        var request = URLRequest(url: Self.api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(SourceHTTP.appUserAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let release = Self.parse(data, file: Self.file) else {
                message = "The release page couldn't be read. Try again later."
                return
            }
            defaults.set(Date().timeIntervalSince1970, forKey: Key.lastCheck)
            latest = release
            message = newer == nil ? "You have the newest version." : nil
        } catch {
            message = "GitHub couldn't be reached. Check your connection and try again."
        }
    }

    nonisolated static var isMac: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }

    /// Made with the iOS 27 SDK or newer: the build that fills an opened iPhone Duo.
    nonisolated static var isDuoBuild: Bool {
        guard !isMac, let sdk = Bundle.main.infoDictionary?["DTPlatformVersion"] as? String else { return false }
        return (Int(sdk.prefix { $0 != "." }) ?? 0) >= 27
    }

    /// The file on the release page that this copy of the app came from.
    nonisolated static var file: String { isMac ? "Kotatsu-Mac.zip" : isDuoBuild ? "Kotatsu-Duo.ipa" : "Kotatsu.ipa" }

    /// The build number and the "- " lines from the release's text. The Mac and iPhone Duo apps are uploaded
    /// some time after the iPhone app, so there the release only counts once their own file is the newer one.
    nonisolated static func parse(_ data: Data, file: String) -> Release? {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String; let updated_at: String }
            let body: String?
            let assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let body = answer.body,
              let range = body.range(of: #"build \d+"#, options: .regularExpression),
              let build = Int(body[range].dropFirst(6)) else { return nil }
        if file != "Kotatsu.ipa" {
            func date(_ name: String) -> String { answer.assets.first { $0.name == name }?.updated_at ?? "" }
            // ISO dates in the same format sort like text.
            guard date(file) > date("Kotatsu.ipa") else { return nil }
        }
        let notes = body.components(separatedBy: .newlines).filter { $0.hasPrefix("- ") }
            .map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) }
        return Release(build: build, notes: notes)
    }
}

/// In the library, when a newer build is out.
struct AppUpdateBanner: View {
    @ObservedObject var updates: AppUpdates
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let release = updates.announced {
            VStack(alignment: .leading, spacing: 8) {
                Label("A new version is ready (build \(release.build))", systemImage: "arrow.down.app")
                    .font(.subheadline.weight(.semibold))
                ForEach(release.notes.prefix(3), id: \.self) { note in
                    Text("• " + note).font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Get it") { openURL(AppUpdates.releasePage) }
                        .buttonStyle(.borderedProminent)
                    Button("Hide") { updates.hide() }
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
        }
    }
}

/// Settings > App updates.
struct AppUpdatesSection: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        Section {
            Toggle("Tell me about new versions", isOn: $updates.isOn)
            Button {
                Task { await updates.check() }
            } label: {
                HStack {
                    Text("Check now")
                    Spacer()
                    if updates.isChecking { ProgressView() }
                }
            }
            .disabled(updates.isChecking)
            if let release = updates.newer {
                Link(destination: AppUpdates.releasePage) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Get build \(release.build)")
                        ForEach(release.notes, id: \.self) { note in
                            Text("• " + note).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !AppUpdates.isMac {
                Menu("Get updates through AltStore or SideStore") {
                    ForEach(["AltStore", "SideStore"], id: \.self) { store in
                        if let url = URL(string: "\(store.lowercased())://source?url=\(AppUpdates.sourceFile)") {
                            Link("Add to \(store)", destination: url)
                        }
                    }
                }
            }
        } header: {
            Text("App updates")
        } footer: {
            Text(updates.message ?? "Looks at the app's GitHub page once a day. Nothing is installed by itself.")
        }
    }
}
