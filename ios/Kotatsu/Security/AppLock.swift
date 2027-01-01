import LocalAuthentication
import SwiftUI
import UIKit

/// Android's "Protect application" setting: asks for Face ID, Touch ID or the iPhone passcode
/// when the app is opened, and hides the screen in the app switcher.
@MainActor
final class AppLock: ObservableObject {
    static let shared = AppLock()

    private let defaults: UserDefaults
    private let key = "kotatsu.app-lock.enabled"
    private let graceKey = "kotatsu.app-lock.grace-seconds"

    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: key) }
    }

    /// How long the app may stay in the background before it locks again.
    @Published var graceSeconds: Int {
        didSet { defaults.set(graceSeconds, forKey: graceKey) }
    }

    @Published private(set) var isLocked: Bool
    @Published private(set) var isAuthenticating = false
    @Published private(set) var lastError: String?

    private var backgroundedAt: Date?
    /// Asks by itself once each time it locks. Asking again after every "Cancel" would never end.
    private var shouldAsk = true

    static let graceOptions = [0, 30, 60, 300]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let enabled = defaults.bool(forKey: key)
        isEnabled = enabled
        graceSeconds = defaults.object(forKey: graceKey) as? Int ?? 0
        isLocked = enabled
    }

    /// The name of the biometric unlock on this phone, for labels.
    static var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }

    static var canUseLock: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// Follows the app as it's left and opened again. iOS goes through "inactive" both ways.
    func sceneChanged(to phase: ScenePhase, now: Date = Date()) {
        if phase == .background {
            didEnterBackground(now: now)
        } else if backgroundedAt != nil {
            willEnterForeground(now: now)
        }
    }

    /// Shows the question without a tap, the first time after it locked.
    func askOnce() async {
        guard isLocked, shouldAsk, !isAuthenticating else { return }
        shouldAsk = false
        await unlock()
    }

    func didEnterBackground(now: Date = Date()) {
        backgroundedAt = now
        shouldAsk = true
        PrivateCategories.shared.close()
    }

    /// Locks again if the app was away longer than the grace time.
    func willEnterForeground(now: Date = Date()) {
        defer { backgroundedAt = nil }
        guard isEnabled else { isLocked = false; return }
        if Self.shouldLock(backgroundedAt: backgroundedAt, now: now, graceSeconds: graceSeconds) {
            isLocked = true
        }
    }

    static func shouldLock(backgroundedAt: Date?, now: Date, graceSeconds: Int) -> Bool {
        guard let backgroundedAt else { return false }
        // A clock that was set back doesn't keep the app open.
        return now < backgroundedAt || now.timeIntervalSince(backgroundedAt) >= TimeInterval(graceSeconds)
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode set on the phone: the lock can't work, so don't trap the user.
            isLocked = false
            return
        }
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Kotatsu") {
                isLocked = false
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Turning the lock on or off asks for authentication first, so someone else can't change it.
    func setEnabled(_ enabled: Bool) async {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            lastError = "Set a passcode on this iPhone to use the app lock."
            return
        }
        let reason = enabled ? "Turn on the app lock" : "Turn off the app lock"
        if (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true {
            isEnabled = enabled
            lastError = nil
        }
    }
}

/// Covers the app while locked, and in the app switcher while the lock is on.
struct AppLockModifier: ViewModifier {
    @ObservedObject var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay {
                if lock.isEnabled && (lock.isLocked || scenePhase != .active) {
                    LockScreen(lock: lock)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: lock.isLocked)
            .onChange(of: scenePhase) { _, phase in
                lock.sceneChanged(to: phase)
                cover(in: phase)
                if phase == .active { Task { await lock.askOnce() } }
            }
            .onChange(of: lock.isLocked) { _, _ in cover(in: scenePhase) }
            .onChange(of: lock.isEnabled) { _, _ in cover(in: scenePhase) }
            .onAppear { cover(in: scenePhase) }
            .task { if scenePhase == .active { await lock.askOnce() } }
    }

    private func cover(in phase: ScenePhase) {
        LockCover.shared.show(lock.isEnabled && (lock.isLocked || phase != .active), lock: lock)
    }
}

/// The lock screen in a window of its own. The reader and sheets lie on top of the app's main view,
/// so a cover inside that view leaves them open to see and use.
@MainActor
final class LockCover {
    static let shared = LockCover()
    private(set) var windows: [UIWindow] = []

    func show(_ isShown: Bool, lock: AppLock) {
        guard isShown else {
            windows.forEach { $0.isHidden = true }
            windows = []
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes where !windows.contains(where: { $0.windowScene === scene }) {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.rootViewController = UIHostingController(rootView: LockScreen(lock: lock).modifier(AppearanceModifier()))
            window.accessibilityViewIsModal = true
            window.isHidden = false
            windows.append(window)
        }
        // The keyboard would stay above it, and keep typing into the app.
        if lock.isLocked {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }
}

private struct LockScreen: View {
    @ObservedObject var lock: AppLock

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 44))
                Text("Kotatsu is locked").font(.title3.weight(.semibold))
                if lock.isLocked {
                    Button {
                        Task { await lock.unlock() }
                    } label: {
                        Label("Unlock with \(AppLock.biometryName)", systemImage: AppLock.biometryName == "Face ID" ? "faceid" : "lock.open")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(lock.isAuthenticating)
                }
                if let error = lock.lastError {
                    Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding()
        }
    }
}

extension View {
    func appLock(_ lock: AppLock) -> some View { modifier(AppLockModifier(lock: lock)) }
}

/// Settings > Privacy.
struct AppLockSection: View {
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        Section {
            Toggle("Lock with \(AppLock.biometryName)", isOn: Binding(
                get: { lock.isEnabled },
                set: { value in Task { await lock.setEnabled(value) } }
            ))
            if lock.isEnabled {
                Picker("Lock after", selection: $lock.graceSeconds) {
                    ForEach(AppLock.graceOptions, id: \.self) { seconds in
                        Text(Self.label(seconds)).tag(seconds)
                    }
                }
            }
        } header: {
            Text("Privacy")
        } footer: {
            if let error = lock.lastError, !lock.isLocked {
                Text(error)
            } else {
                Text("Asks for \(AppLock.biometryName) or your iPhone passcode when Kotatsu opens, and hides the app's screen in the app switcher.")
            }
        }
    }

    static func label(_ seconds: Int) -> String {
        switch seconds {
        case 0: return "Immediately"
        case let s where s < 60: return "After \(s) seconds"
        case 60: return "After 1 minute"
        default: return "After \(seconds / 60) minutes"
        }
    }
}
