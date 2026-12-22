import ConnectionKit
import DesignKit
import SwiftUI

/// The streaming choices for one computer in App Mode: how much quality and how many frames per second the Mac may use, 10-bit video,
/// and sound. The content of a sheet. Every change is saved with the computer at once; it applies to the windows opened or resized
/// afterwards (sound and 10-bit video, at the next connection).
struct AppModeSettingsView: View {
    let computer: SavedConnection
    let model: ConnectionsModel
    @State private var settings: AppModeSettings
    @State private var saveError: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(computer: SavedConnection, model: ConnectionsModel) {
        self.computer = computer
        self.model = model
        _settings = State(initialValue: computer.appModeSettings)
    }

    /// The usual rates, and the saved one when it is another. `nil` is the rate of the display.
    private var frameRates: [Option<Int?>] {
        let rates = Set([15, 30, 45, 60, 90, 120] + [settings.maxFramesPerSecond].compactMap { $0 }).sorted()
        return [Option(nil, "Automatic")] + rates.map { Option($0, "\($0) fps") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Panel("Picture") {
                ChoiceRow("Quality", icon: .quality, selection: $settings.qualityCap, options: [
                    Option(.low, "Low"), Option(.balanced, "Balanced"), Option(.high, "High"),
                ])
                .accessibilityIdentifier("quality-picker")
                ChoiceRow("Frame rate", icon: .gauge, selection: $settings.maxFramesPerSecond, options: frameRates)
                    .accessibilityIdentifier("frame-rate-picker")
                SwitchRow("10-bit video", icon: .sharp, isOn: $settings.allowMain10)
            }
            Panel("Sound") {
                SwitchRow("Play sound from the Mac", icon: .play, isOn: $settings.playAudio)
            }
            if let saveError {
                HStack(spacing: 8) {
                    IconView(.alert, size: 18)
                    Text("Couldn't save: \(saveError)").fixedSize(horizontal: false, vertical: true)
                }
                .type(.caption, .danger)
                .transition(.opacity)
            }
        }
        .animation(Motion.when(reduceMotion, Motion.change), value: saveError)
        .onChange(of: settings) { _, chosen in save(chosen) }
    }

    private func save(_ chosen: AppModeSettings) {
        // The computer may have changed since the sheet opened (an address, a new pairing): only the streaming choices are ours.
        var updated = model.saved.first { $0.id == computer.id } ?? computer
        updated.appMode = chosen == .standard ? nil : chosen
        do {
            try model.save(updated, password: nil)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}
