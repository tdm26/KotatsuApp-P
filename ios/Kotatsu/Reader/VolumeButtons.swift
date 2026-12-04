import AVFoundation
import MediaPlayer
import SwiftUI

/// Turns the volume buttons into page turns while the reader is open (Android's
/// "Volume buttons" reader option). iOS has no button API, so this watches the system
/// volume, hides the volume pop-up with an invisible MPVolumeView, and puts the volume
/// back after each press so the buttons keep working at the top and bottom of the range.
struct VolumeButtonCatcher: UIViewRepresentable {
    var isEnabled: Bool
    /// true for volume up, false for volume down.
    var onPress: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -200, y: -200, width: 10, height: 10))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        context.coordinator.volumeView = view
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        context.coordinator.onPress = onPress
        context.coordinator.setEnabled(isEnabled)
    }

    static func dismantleUIView(_ uiView: MPVolumeView, coordinator: Coordinator) {
        coordinator.setEnabled(false)
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var volumeView: MPVolumeView?
        var onPress: (Bool) -> Void = { _ in }
        private var observation: NSKeyValueObservation?
        private var restoreVolume: Float = 0.5
        private var isResetting = false

        func setEnabled(_ enabled: Bool) {
            if enabled, observation == nil {
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.ambient, options: [.mixWithOthers])
                try? session.setActive(true)
                restoreVolume = Self.middle(session.outputVolume)
                setVolume(restoreVolume)
                observation = session.observe(\.outputVolume, options: [.old, .new]) { [weak self] _, change in
                    guard let new = change.newValue, let old = change.oldValue else { return }
                    Task { @MainActor in self?.handle(old: old, new: new) }
                }
            } else if !enabled, observation != nil {
                observation?.invalidate()
                observation = nil
            }
        }

        private func handle(old: Float, new: Float) {
            if isResetting {
                isResetting = false
                return
            }
            guard abs(new - old) > 0.001 else { return }
            onPress(new > old)
            setVolume(restoreVolume)
        }

        private func setVolume(_ value: Float) {
            guard let slider = volumeView?.subviews.compactMap({ $0 as? UISlider }).first else { return }
            guard abs(slider.value - value) > 0.001 || abs(AVAudioSession.sharedInstance().outputVolume - value) > 0.001 else { return }
            isResetting = true
            // The slider only takes the value after it is on screen; a short delay is enough.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                slider.value = value
                slider.sendActions(for: .valueChanged)
            }
        }

        /// Keeps the restore point away from 0 and 1 so both buttons still change the volume.
        nonisolated static func middle(_ volume: Float) -> Float { min(max(volume, 0.1), 0.9) }
    }
}
