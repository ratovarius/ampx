import AppKit
import Foundation
import os
import UniformTypeIdentifiers

private let audioLogger = Logger(subsystem: "com.ampx.macos", category: "AudioEngine")

/// The equalizer's settings, AUTO preamp and presets. The four setters stay in the class, where tests override them.
extension AudioPlayer {
    func restoreEQSettings() {
        let settings = self.eqSettingsStore.loadSettings()
        self.eqBandValues = settings.bandGainsDB.map { $0 / 12 }
        self.manualPreampValue = settings.preampGainDB / 12
        self.eqPreampValue = self.manualPreampValue
        self.eqEnabled = settings.eqEnabled
        self.eqAutoEnabled = settings.autoEnabled
        self.volumeNormalizationEnabled = self.eqSettingsStore.normalizesVolume
        self.audioQueue.async { [weak self] in
            self?.applyEQSettings(settings)
        }
        if self.eqAutoEnabled {
            self.applyAutoPreampCompensation()
        }
    }

    func persistEQSettings() {
        let settings = self.currentEQSettings()
        self.eqSettingsStore.saveSettings(settings)
    }

    func currentEQSettings() -> EQSettings {
        EQSettings(
            bandGainsDB: self.eqBandValues.map { $0 * 12 },
            preampGainDB: self.manualPreampValue * 12,
            eqEnabled: self.eqEnabled,
            autoEnabled: self.eqAutoEnabled
        )
    }

    nonisolated func applyEQSettings(_ settings: EQSettings) {
        guard let eqEffect = self.eqEffect else { return }
        // Bit-perfect passthrough (bypass + unity preamp when flat/disabled) lives in the
        // EQ effect so the policy is testable without an engine; cache the applied gain
        // for the spectrum-debug context string.
        self.spectrumDebugPreampLinear = eqEffect.apply(settings)
    }

    /// AmpX AUTO: reduce preamp when bands are boosted to limit clipping.
    func applyAutoPreampCompensation() {
        guard self.eqAutoEnabled, self.eqEnabled else { return }
        let bandGainsDB = self.eqBandValues.map { $0 * 12 }
        let compensationDB = EQAudioEffect.autoPreampCompensationDB(forBandGainsDB: bandGainsDB)
        self.eqPreampValue = compensationDB / 12
        self.applyPreampGainToEngine(decibels: compensationDB)
    }

    func applyPreampGainToEngine(decibels: Float) {
        let linearGain = EQAudioEffect.linearGain(fromDecibels: decibels)
        self.spectrumDebugPreampLinear = linearGain
        self.audioQueue.async { [weak self] in
            self?.eqEffect?.setPreampGain(decibels: decibels)
        }
    }

    func applyEQPreset(_ preset: EQPreset) {
        self.eqBandValues = preset.bandGainsDB.map { $0 / 12 }
        self.manualPreampValue = preset.preampGainDB / 12
        self.eqPreampValue = self.manualPreampValue
        self.persistEQSettings()
        let settings = self.currentEQSettings()
        self.audioQueue.async { [weak self] in
            self?.applyEQSettings(settings)
        }
        if self.eqAutoEnabled {
            self.applyAutoPreampCompensation()
        }
    }

    func resetEQ() {
        self.applyEQPreset(EQPreset.builtIn[0])
        self.eqEnabled = true
        self.eqAutoEnabled = false
        self.persistEQSettings()
        self.audioQueue.async { [weak self] in
            self?.eqEffect?.setBypass(false)
        }
    }

    func eqPresets() -> [EQPreset] {
        self.eqSettingsStore.loadPresets()
    }

    /// Saves the current curve; a preset with the same name is replaced.
    func saveEQPreset(named name: String) {
        let settings = self.currentEQSettings()
        let preset = EQPreset(
            id: UUID().uuidString, name: name, bandGainsDB: settings.bandGainsDB, preampGainDB: settings.preampGainDB
        )
        var presets = self.eqPresets()
        if let index = presets.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        self.eqSettingsStore.savePresets(presets)
        self.eqPresetsRevision += 1
    }

    /// Present an open panel for `.eqf`/`.q1` files, import their presets, persist
    /// them alongside the existing list, and apply the first imported preset.
    func importEQFPresets() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = ["eqf", "q1"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = true
        panel.message = "Choose an AmpX equalizer preset file (.eqf or .q1)"

        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self.importEQF(from: url)
            }
        }
    }

    /// Import presets from an `.eqf`/`.q1` file URL (no UI). Returns the imported presets.
    @discardableResult
    func importEQF(from url: URL) -> [EQPreset] {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer {
            if needsScope {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard let data = try? Data(contentsOf: url),
              let imported = try? EQFParser.parse(data), !imported.isEmpty
        else {
            audioLogger.error("Failed to import .eqf presets from \(url.lastPathComponent, privacy: .public)")
            return []
        }

        // Merge: keep existing presets, append imported ones (dedupe by name).
        var presets = self.eqSettingsStore.loadPresets()
        let existingNames = Set(presets.map { $0.name.lowercased() })
        let fresh = imported.filter { !existingNames.contains($0.name.lowercased()) }
        presets.append(contentsOf: fresh)
        self.eqSettingsStore.savePresets(presets)
        self.eqPresetsRevision += 1

        if let first = imported.first {
            self.applyEQPreset(first)
        }
        return imported
    }
}
