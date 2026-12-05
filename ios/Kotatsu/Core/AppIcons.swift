import SwiftUI
import UIKit

/// Alternative home screen icons (Settings › Appearance › App icon).
enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard = "Default"
    case dark = "Dark"
    case midnight = "Midnight"
    case sakura = "Sakura"
    case matcha = "Matcha"
    case ink = "Ink"

    var id: String { rawValue }

    /// The name iOS knows the icon by; nil is the main icon.
    var iconName: String? {
        self == .standard ? nil : "AppIcon-" + rawValue
    }

    var previewName: String { "IconPreview-" + rawValue }

    static var current: AppIconChoice {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.iconName == name } ?? .standard
    }
}

struct AppIconPicker: View {
    @State private var selected = AppIconChoice.current
    @State private var errorMessage: String?

    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            NavigationLink {
                List {
                    Section {
                        ForEach(AppIconChoice.allCases) { choice in
                            Button {
                                apply(choice)
                            } label: {
                                IconRow(choice: choice, isSelected: choice == selected)
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text(errorMessage ?? "iOS shows a short message when the icon changes.")
                    }
                }
                .navigationTitle("App icon")
            } label: {
                LabeledContent("App icon", value: selected.rawValue)
            }
        }
    }

    private func apply(_ choice: AppIconChoice) {
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(choice.iconName)
                selected = choice
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct IconRow: View {
    let choice: AppIconChoice
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(choice.previewName)
                .resizable()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.quaternary))
            Text(choice.rawValue)
            Spacer()
            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(Color.accentColor)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
