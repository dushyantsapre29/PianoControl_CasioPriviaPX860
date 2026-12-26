import Foundation
import SwiftUI

/// A named, persisted snapshot of the PX-860 live control state.
struct PX860Preset: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var state: PX860State

    init(id: UUID = UUID(), name: String, state: PX860State) {
        self.id = id
        self.name = name
        self.state = state
    }
}

/// Loads, seeds, saves, and deletes named `PX860State` snapshots, persisted
/// as JSON. Publishes changes via `@Published` so SwiftUI views refresh.
final class PresetStore: ObservableObject {
    /// All presets, in seed order for defaults and append order afterwards.
    @Published private(set) var presets: [PX860Preset] = []

    private let fileURL: URL

    /// `fileURL: nil` uses the standard Application Support location; tests
    /// pass an isolated temp-directory URL instead.
    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? PresetStore.defaultFileURL
        load()
    }

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("PianoControl/presets.json")
    }

    /// Factory presets seeded on first launch (no file on disk yet).
    static let defaultPresets: [PX860Preset] = [
        PX860Preset(
            name: "Concert Hall Solo",
            state: PX860State(
                toneID: 1,
                reverbType: .standardHall,
                reverbSend: 40,
                chorusType: .chorus3,
                chorusSend: 0,
                brilliance: 0
            )
        ),
        PX860Preset(
            name: "Warm Mellow E.Piano",
            state: PX860State(
                toneID: 6,
                reverbType: .room2,
                reverbSend: 0x30,
                chorusType: .softChorus,
                chorusSend: 0x28,
                brilliance: -4
            )
        ),
        PX860Preset(
            name: "Bright Stage Piano",
            state: PX860State(
                toneID: 5,
                reverbType: .hall1,
                reverbSend: 0x20,
                chorusType: .chorus1,
                chorusSend: 0x10,
                brilliance: 4
            )
        )
    ]

    /// (Re)reads presets from disk. On first launch (or a corrupt/missing
    /// file) seeds the factory defaults and persists them immediately.
    func load() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode([PX860Preset].self, from: data) {
            presets = decoded
        } else {
            presets = Self.defaultPresets
            saveToFile()
        }
    }

    /// Saves a preset. A trimmed name that matches an existing preset updates
    /// that preset in place; otherwise a new preset is appended.
    @discardableResult
    func savePreset(name: String, state: PX860State) -> PX860Preset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Untitled" : trimmed
        if let index = presets.firstIndex(where: { $0.name == finalName }) {
            let updated = PX860Preset(id: presets[index].id, name: finalName, state: state)
            presets[index] = updated
            saveToFile()
            return updated
        }
        let preset = PX860Preset(name: finalName, state: state)
        presets.append(preset)
        saveToFile()
        return preset
    }

    /// Deletes the preset with the given id, if present.
    func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        saveToFile()
    }

    private func saveToFile() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try encoder.encode(presets).write(to: fileURL, options: .atomic)
        } catch {
            // Persistence failure is non-fatal; the in-memory list stays live.
        }
    }
}