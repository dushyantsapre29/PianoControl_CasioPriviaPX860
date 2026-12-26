import Foundation
@testable import PianoControl

/// Checks for `PresetStore` (Phase 4): default seeding, round-trip, delete.
func runPresetStoreTests() {
    let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("PianoControlTests-\(UUID().uuidString)", isDirectory: true)
    let fileURL = tempDir.appendingPathComponent("presets.json")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // First launch seeds the three default presets and persists them.
    let store = PresetStore(fileURL: fileURL)
    Check.expectEqual(store.presets.count, 3, "default presets seeded on first launch")
    Check.expect(store.presets.contains { $0.name == "Concert Hall Solo" }, "seed includes Concert Hall Solo")
    Check.expect(FileManager.default.fileExists(atPath: fileURL.path), "seeded defaults written to disk")

    // Save a new preset and verify a full state round-trip through JSON.
    let state = PX860State(
        toneID: 103,
        reverbType: .frenchCathedral,
        reverbSend: 100,
        chorusType: .deepChorus,
        chorusSend: 64,
        brilliance: 7,
        useZeroBasedToneIndex: false
    )
    let saved = store.savePreset(name: "Test Cathedral", state: state)
    Check.expectEqual(store.presets.count, 4, "preset count after save")

    let reloaded = PresetStore(fileURL: fileURL)
    Check.expectEqual(reloaded.presets.count, 4, "presets survive reload")
    let reloadedPreset = reloaded.presets.first { $0.id == saved.id }
    Check.expect(reloadedPreset != nil, "saved preset found after reload")
    Check.expect(reloadedPreset?.state == state, "saved state round-trips exactly through JSON")

    // Re-saving with the same name updates in place instead of duplicating.
    var updatedState = state
    updatedState.brilliance = -3
    store.savePreset(name: "Test Cathedral", state: updatedState)
    Check.expectEqual(store.presets.count, 4, "same-name save updates in place")
    let afterUpdate = PresetStore(fileURL: fileURL).presets.first { $0.id == saved.id }
    Check.expect(afterUpdate?.state.brilliance == -3, "updated state persisted to disk")

    // Delete removes the preset and persists the removal.
    store.deletePreset(id: saved.id)
    Check.expectEqual(store.presets.count, 3, "preset count after delete")
    Check.expect(!PresetStore(fileURL: fileURL).presets.contains { $0.id == saved.id }, "deletion persisted to disk")
}