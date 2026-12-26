# Implementation Plan

## Goal
Build a native macOS SwiftUI + `CoreMIDI` controller app (`PianoControl`, macOS 13+) using Swift Package Manager (Command Line Tools only — no `xcodebuild` / `.xcodeproj` required) to control a **Casio Privia PX-860** live keyboard (`Part A01`, Reverb, Chorus, Brilliance) via Casio `IPS` SysEx messages, with presets, optional Software Sustain loopback mode, and a collapsible Raw SysEx debug console.

## Key Constraints (Verified Against MIDI Implementation PDF)
- **Reference PDF:** `docs/PX760_860_1500_160_AP260_460_MIDI_E_EN.pdf`
- **Standard MIDI fails on live keyboard (Sec. 1.2.2–1.2.3):** Group A (`A01`–`A16`) ignores standard Channel Program Change / CC (`CnH`/`BnH`). Use **Casio SysEx `IPS`** (`act = 0x01`, `dev = 0x7F` broadcast).
- **Two-way readback available (Sec. 15.3.5, 16.1):** `IPR` (`act = 0x00`, same header with **no data bytes** before `F7`) asks the PX-860 to reply with an `IPS` containing the current value.
- **Part addressing (Sec. 19.6):** `blk` encodes the part number in bits `5–0` (`A01` = `0x00`, `A02` Layer = `0x01`, `A03` Split = `0x02`).
- **Single message size limit (Sec. 15.3.13):** 48 bytes max per SysEx packet.
- **USB mode gotcha (Sec. 2):** MIDI send/receive is disabled while the piano's USB mode is set to `Storage`.
- **Toolchain:** Built with `swift build` / `swift run PianoControlTests` (Command Line Tools Swift 6.4.2; no Xcode installed). Use `swift-tools-version: 5.9` and `@MainActor` / `DispatchQueue.main.async` for safe UI updates.
- **No `XCTest` / No `#Preview`:** Command Line Tools ships neither `XCTest` nor `PreviewsMacros`. Library target `PianoControl` (`Sources/PianoControl`) is imported directly by thin executable `PianoControlApp` (`Sources/PianoControlApp`) and executable check runner `PianoControlTests` (`Tests/PianoControlTests`, run via `swift run PianoControlTests`). Never use `#Preview` in SwiftUI files.

## Phase 1: Scaffold Swift Package
- [x] **Target:** `Package.swift` — Create an SPM manifest (`swift-tools-version: 5.9`, platform `.macOS(.v13)`) with executable target `PianoControl` (`Sources/PianoControl`) and test target `PianoControlTests` (`Tests/PianoControlTests`). Zero external dependencies; link system `CoreMIDI` and `SwiftUI`/`AppKit`.
- [x] **Target:** `Sources/PianoControl/PianoControlApp.swift` — Add minimal `@main` SwiftUI `App` launching a single `WindowGroup` titled `"PX-860 Controller"` displaying `ContentView()`.
- [x] **Target:** `Sources/PianoControl/ContentView.swift` — Add a minimal placeholder SwiftUI view (`Text("PianoControl")`).
- [x] **Verify:** Run `swift build` and confirm it exits with status `0`.

## Phase 2: Casio PX-860 SysEx Protocol & Check Runner
- [x] **Target:** `Package.swift` — Restructure targets so pure-Swift logic is testable without `XCTest`:
  - _Implemented as:_ library target `PianoControl` (`Sources/PianoControl`, excluding `PianoControlApp.swift`), thin executable `PianoControlApp` (`Sources/PianoControlApp`) producing binary product `PianoControl`, and check executable `PianoControlTests` (`Tests/PianoControlTests`, run via `swift run PianoControlTests`). Old `Tests/PianoControlTests/PianoControlTests.swift` removed.
- [x] **Target:** `Sources/PianoControl/CasioPX860Protocol.swift` — Implement pure-Swift protocol types (`Foundation` only, zero `CoreMIDI`/UI dependencies). APIs are `internal` (same-module access via `@testable import`); `buildIPS` throws `CasioProtocolError` and `length` defaults to the data byte count. Deviation note: `parseSysExHex` lives on `CasioHex`, not the parser.
  - `CasioCategory`: `system = 0x00`, `setup = 0x01`, `patch = 0x02`, `tone = 0x03`.
  - `CasioParamID`:
    - System (`cat = 0x00`): `systemModel = 0x0000` (R: `1`=PX-760, `2`=AP-260, `3`=PX-860, `5`=AP-460, `14`=PX-160).
    - Patch (`cat = 0x02`): `masterVolume = 0x0012` (def `0x7F`), `chorusCancel = 0x0050`, `chorusType = 0x0051` (def `0x02`), `reverbCancel = 0x0080`, `reverbType = 0x0081` (def `0x13`), `brillianceType = 0x00A0` (`0`=Speaker, `1`=Phones), `masterBrilliance = 0x00AE` (def `0x0C`), `partEnable = 0x00E0` (def `1`), `partToneNum = 0x00E1` (14-bit), `partVolume = 0x00E5` (def `0x64` / 100), `partChorusSend = 0x00E8` (def `0x00`), `partReverbSend = 0x00E9` (def `0x28`), `partAcousticResoSend = 0x00EA` (def `0x00`).
  - `pack7Bit(_ value: UInt16) -> (lsb: UInt8, msb: UInt8)` (`lsb = UInt8(value & 0x7F)`, `msb = UInt8((value >> 7) & 0x7F)`).
  - `CasioSysExBuilder.buildIPS(paramID: UInt16, data: [UInt8], category: UInt8 = 0x02, memoryArea: UInt8 = 0x00, paramSet: UInt16 = 0x0000, blockAddress: (UInt8, UInt8, UInt8) = (0x00, 0x00, 0x00), index: UInt8 = 0x00, length: UInt8 = 0x00) -> [UInt8]` emitting:
    `[0xF0, 0x44, 0x17, 0x01, 0x7F, 0x01, category, memoryArea, psetLSB, psetMSB, blkLSB, blkMID, blkMSB, prmLSB, prmMSB, index, length] + data + [0xF7]`. Enforce / guard against `> 48` byte single-message limit (Sec. 15.3.13).
  - `CasioSysExBuilder.buildIPR(paramID: UInt16, category: UInt8 = 0x02, memoryArea: UInt8 = 0x00, paramSet: UInt16 = 0x0000, blockAddress: (UInt8, UInt8, UInt8) = (0x00, 0x00, 0x00), index: UInt8 = 0x00, length: UInt8 = 0x00) -> [UInt8]` emitting the same header with `act = 0x00` and **no data bytes** before `0xF7`.
  - `CasioSysExParser.parseIPS(_ bytes: [UInt8]) -> CasioIPSMessage?` to decode incoming `IPS` responses (`category`, `blockLSB`, `paramID`, `data`).
  - Convenience builders (accept `partNumber: UInt8 = 0` for Part params where `blockAddress = (partNumber & 0x3F, 0, 0)`): `toneSelect(number:partNumber:zeroBased:)`, `reverbType(_:)`, `reverbCancel(_:)`, `reverbSend(_:partNumber:)`, `chorusType(_:)`, `chorusCancel(_:)`, `chorusSend(_:partNumber:)`, `brilliance(_:)` (clamps `-12...12` mapped to `0x00...0x18`, `0` -> `0x0C`), `brillianceType(_:)`, `partVolume(_:partNumber:)`, `acousticResoSend(_:partNumber:)`, and `requestSystemModel()`.
  - Hex helpers: `formatHex(_ bytes: [UInt8]) -> String` and `parseHex(_ input: String) -> [UInt8]?` (ignores whitespace/commas; validates even hex digits and `0xF0 ... 0xF7` framing in `parseSysExHex(_:)`).
  - Typed enums/models (verified against PDF Sec. 22.1, 25.8, 25.9):
    - `ToneCategory`: `grandPianos`, `electricPianosAndKeys`, `organsAndEnsemble`.
    - `CasioTone`: initial 1-based catalog aligned with Sec. 22.1 DSP list (`1` Concert, `2` Modern, `4` Mellow, `5` Bright, `6` Elec. Piano 1, `9` 60's E.Piano, `10` Harpsichord, `11` Vibraphone, `15` Jazz Organ, `16` Elec. Organ 1, `17` Elec. Organ 2), plus optional entries (`Classic`, `FM E.Piano`, `Pipe Organ`, `Strings`) clearly marked as User's Guide entries pending live index confirmation.
    - `CasioReverbType` (all 20 PX-860 values from Sec. 25.8 — note gaps at `0x10..0x11` and `0x14..0x16`):
      `room1 (0x00)`, `room2 (0x01)`, `room3 (0x02)`, `hall1 (0x03)`, `hall2 (0x04)`, `plate1 (0x05)`, `delay (0x06)`, `panningDelay (0x07)`, `plate2 (0x08)`, `plate3 (0x09)`, `largeRoom1 (0x0A)`, `largeRoom2 (0x0B)`, `stadium1 (0x0C)`, `stadium2 (0x0D)`, `longDelay (0x0E)`, `longPanningDelay (0x0F)`, `dutchChurch (0x12)`, `standardHall (0x13, default)`, `berlinHall (0x17)`, `frenchCathedral (0x18)`.
    - `CasioChorusType` (all 16 PX-860 values from Sec. 25.9):
      `chorus1 (0x00)`, `chorus2 (0x01)`, `chorus3 (0x02, default)`, `chorus4 (0x03)`, `feedbackChorus (0x04)`, `flanger1 (0x05)`, `shortDelay (0x06)`, `shortDelayFB (0x07)`, `softChorus (0x08)`, `brightChorus (0x09)`, `deepChorus (0x0A)`, `flanger2 (0x0B)`, `flanger3 (0x0C)`, `flanger4 (0x0D)`, `shortDelayModulation (0x0E)`, `shortDelayModulationFB (0x0F)`.
    - `PX860State` (`Codable`, `Equatable`): current tone ID, reverb type, reverb send (`0...127`, default `0x28`), chorus type, chorus send (`0...127`, default `0x00`), brilliance (`-12...12`, default `0`), `useZeroBasedToneIndex`.
  - Make all public APIs `public` so both `PianoControl` and `PianoControlChecks` can import `PianoControlCore`.
- [x] **Target:** `Tests/PianoControlTests/CasioPX860ProtocolTests.swift` — Zero-dependency executable check runner (no `XCTest`) using a tiny `Check.expect`/`Check.expectEqual` helper that prints failures and exits non-zero on any failure. Covers 7-bit packing, exact byte output & framing of `buildIPS`/`buildIPR`, `parseIPS` round-trip, brilliance `-12 / 0 / +12` encoding + clamping, 0-based vs 1-based tone payload, `partNumber` block addressing (`A01=0`, `A02=1`, `A03=2`), Reverb (20) & Chorus (16) table counts, `parseHex`/`formatHex` round-trip, and `parseSysExHex` framing validation.
- [x] **Verify:** Run `swift run PianoControlTests` and confirm it exits with status `0` and all protocol checks pass. Result: **All 48 checks passed. ✅**

## Phase 3: CoreMIDI Manager & SysEx Transport
- [x] **Target:** `Sources/PianoControl/MIDIManager.swift` — Implement `@MainActor final class MIDIManager: ObservableObject` (same `PianoControl` target, no extra import needed) wrapping `CoreMIDI`:
  - `struct MIDIPortInfo: Identifiable, Hashable` wrapping `MIDIEndpointRef` and display name.
  - `@Published` state: `destinations`, `sources`, `selectedDestination`, `selectedSource`, `isConnected`, `midiLog: [MIDILogEntry]`, `softwareSustainEnabled`, `isSustainPressed`.
  - Initialize `MIDIClientCreateWithBlock` (handling hot-plug `MIDINotification` on main actor to refresh ports and reconnect automatically if a `"CASIO"` device reappears), `MIDIOutputPortCreate`, and `MIDIInputPortCreateWithProtocol` (using `. _1_0` / MIDI 1.0 protocol or `MIDIInputPortCreateWithReadBlock` for macOS 13 compatibility).
  - Auto-select any destination/source whose name contains `"CASIO"` (case-insensitive); expose `refreshPorts()`.
  - Implement `sendSysEx(_ bytes: [UInt8])` using `MIDISendSysex`: allocate a `UnsafeMutablePointer<MIDISysexSendRequest>` and byte buffer that remain alive until the `completionProc` fires, then deallocate safely (prevents premature release during async transfer). Log every outgoing packet as `TX: F0 ... F7`.
  - Implement `sendRawHex(_ hex: String) -> Bool` using `CasioHex.parseSysExHex(_:)`.
  - Implement `sendChannelMessage(status: UInt8, data1: UInt8, data2: UInt8)` via `MIDISend` for loopback mode.
  - Implement Software Sustain loopback router: when `softwareSustainEnabled` is toggled on, send `IPR` for `partVolume` (`A01`) to remember its prior level (fallback `0x64` = PDF default, NOT `0x7F`), send `partVolume(0x00)`, and forward incoming Note On/Off (`0x90`/`0x80` on Ch 1) from selected source to selected destination; when toggled off, restore the remembered `A01` volume (default `0x64`) and send `CC 64 = 0` (`B0 40 00`). Provide `setSustainPedal(down: Bool)` sending `B0 40 7F` / `B0 40 00` (PX-860 supports continuous `00`–`7F` per Sec. 25.2).
  - Log incoming MIDI/SysEx bytes as `RX: ...`, capped at e.g. 500 entries, and parse incoming `IPS` responses with `CasioSysExParser.parseIPS(_:)` so `requestSystemModel()` / state reads can update `detectedModel` and remembered `A01` volume.
- [x] **Verify:** Run `swift build` and confirm zero errors. Result: **Build complete, 0 errors. All 48 test checks still pass. ✅**

## Phase 4: Preset Store & Checks
- [x] **Target:** `Sources/PianoControl/PresetStore.swift` — Implemented `PX860Preset` (id/name/state), `final class PresetStore: ObservableObject` with JSON persistence at `~/Library/Application Support/PianoControl/presets.json` (optional `fileURL:` for tests), seeded defaults ("Concert Hall Solo", "Warm Mellow E.Piano", "Bright Stage Piano"), `savePreset`/`deletePreset`/`load`.
- [x] **Target:** `Tests/PianoControlTests/PresetStoreTests.swift` + `TestRunner.swift` — seeding, save/reload round-trip (temp dir), same-name update-in-place, deletion persisted; hooked into `TestRunner`. Note: tests need `@testable import PianoControl` (types are internal).
- [x] **Verify:** `swift build` → Build complete, 0 errors. `swift run PianoControlTests` → All 59 checks passed. ✅

## Phase 5: SwiftUI Control Surface
- [x] **Target:** `Sources/PianoControl/ContentView.swift` — Built a clean, dark-mode-native single-window dashboard wired to `MIDIManager`, `PresetStore`, and `PX860State` (no `#Preview`). **Result:** connection bar (status dot, PX-860 badge when `detectedModel == 3`, destination picker, Refresh, Sync from Piano, 0/1-based tone toggle that re-sends the tone), presets bar (picker auto-loads, Save Current sheet, Delete), grouped tone grid with active highlight, effects panel (reverb/chorus type pickers + send sliders, brilliance `-12...+12` + reset, volume slider), software-sustain toggle + pedal indicator with a Spacebar `NSEvent` local monitor (`SustainKeyboardMonitor`, skips repeats and text-field responders), and a collapsible raw SysEx console (auto-scrolling TX/RX log, Clear, hex input with inline validation). Note: view-local state lives in a `DashboardState: ObservableObject` (`@ObservedObject`) instead of `@State`/`@StateObject` — the active toolchain is Command Line Tools, which lacks the `SwiftUIMacros` plugin those macros require.
- [x] **Target:** `Sources/PianoControlApp/PianoControlApp.swift` — Injected `MIDIManager`, `PresetStore`, and `DashboardState` as plain `let` properties (macro-free) into `ContentView`, added `.windowResizability(.contentSize)`; the `820x620` minimum comes from `ContentView`'s frame. Sustain cleanup on quit is handled by `MIDIManager.deinit` (dispose ports/client); loopback deactivation is a no-op needed at teardown.
- [x] **Verify:** `swift build` → Build complete (0 errors; only pre-existing `ld` search-path warnings from the CLT environment) and `swift run PianoControlTests` → All 59 checks passed. ✅

## Phase 6: macOS App Bundle Script & Hardware Verification
- [x] **Target:** `scripts/build_app.sh` — Created executable shell script that runs `swift build -c release -Xswiftc -enable-testing`, resolves the binary path via `swift build --show-bin-path` (CLT Swift Build outputs to `.build/out/Products/Release`), assembles `dist/PianoControl.app/Contents/MacOS/PianoControl`, writes a minimal `Info.plist` (`LSMinimumSystemVersion = 13.0`, bundle ID `local.pianocontrol.app`, `NSHighResolutionCapable = true`, `NSPrincipalClass = NSApplication`), and prints the launch path. Note: `-enable-testing` is required because `PianoControlApp` and the test runner use `@testable import PianoControl`, which SPM only enables for debug builds.
- [x] **Verify:** Ran `bash scripts/build_app.sh` → exit 0; `dist/PianoControl.app/Contents/MacOS/PianoControl` exists, is executable (`Mach-O 64-bit arm64`), and `plutil -lint Info.plist` reports OK. ✅
- [ ] **Verify (Manual Hardware):** Connect the Casio PX-860 over USB and verify:
  1. Ensure the PX-860 is **not** in USB Storage mode (Sec. 2), then confirm `CASIO USB-MIDI` auto-selects and shows green `Connected`.
  2. Test `"Sync from Piano"` (`IPR` `systemModel` `0000` returns `3` for PX-860).
  3. Clicking **Grand Piano Mellow** vs **Grand Piano Bright** immediately changes the live keyboard (`A01`).
  4. Confirm 0-based vs 1-based tone indexing; update the default in `CasioPX860Protocol.swift` if needed.
  5. **Reverb Type** (`Standard Hall` vs `French Cathedral`), **Reverb Send**, **Chorus**, and **Brilliance** produce audible changes while playing.
  6. Hot-unplugging and re-plugging USB recovers gracefully without crashing.

## Phase 7: Protocol Bug Fixes (Found During PDF Audit)
- [x] **Target:** `Sources/PianoControl/CasioPX860Protocol.swift` — Fix 3 protocol bugs verified against `docs/PX760_860_1500_160_AP260_460_MIDI_E_EN.pdf` (Sec. 15.2, 15.3.3–15.3.5, 15.3.12–15.3.13, 19.6):
  1. **Swapped Model LSB / Action bytes in `buildIPS` and `buildIPR`:** Rename `headerVersion` to `modelLSB: UInt8 = 0x01` and `0x17` to `modelMSB: UInt8 = 0x17`. Emit `[0xF0, manufacturerID, modelMSB, modelLSB, devBroadcast, act, ...]` so `buildIPR` emits `F0 44 17 01 7F 00` (was emitting `F0 44 17 00 7F 01`).
  2. **`parseIPS` checking wrong bytes:** Verify `bytes[2] == 0x17`, `bytes[3] == 0x01`, `bytes[5] == CasioSysExBuilder.actIPS`, and allow any 7-bit Device ID `(bytes[4] & 0x80) == 0` (the PX-860's default Device ID is `0x10`, not `0x7F`, per Sec. 15.3.4).
  3. **`len` field for single-item 14-bit scalar (`partToneNum` `00E1`):** Per Sec. 15.3.12/15.3.13 & Sec. 19.6 (`Array = 01`), `len` is **array length minus 1** (`0x00`), NOT `data.count - 1`. Default `length` to `0x00` in `buildIPS` (or pass `length: 0x00` explicitly in `toneSelect`), so 2-byte 14-bit `toneSelect` sends `len = 0x00` with 2 data bytes (`LSB, MSB`).
- [x] **Target:** `Tests/PianoControlTests/CasioPX860ProtocolTests.swift` — Update assertions for `buildIPR` header (`F0 44 17 01 7F 00`), `parseIPS` accepting device ID `0x10` (and rejecting `act != 0x01` at byte 5), and `toneSelect` sending `len = 0x00` with 2 data bytes. Result: added 3 new checks (device-ID 0x10 accept, 8-bit device-ID reject, act-byte-5 reject) + tone packet-size check → 79 total.
- [x] **Verify:** Run `swift run PianoControlTests` (all checks pass) and `bash scripts/build_app.sh` to refresh `dist/PianoControl.app`. Result: **All 79 checks passed ✅; app bundle rebuilt (`dist/PianoControl.app`, binary OK, `plutil` OK).** Note: this phase intentionally supersedes the Phase 6 `len = data.count - 1` behavior for the 14-bit `partToneNum` scalar (`len = 0x00`), per the PDF audit in items 1–3.

## Phase 8: Real 18-Tone Catalog, 1-Based Default, Layer Silence & Software Sustain Fix
- [x] **Target:** `Sources/PianoControl/CasioPX860Protocol.swift`:
  1. **Replace placeholder IDs (`100..103`) in `CasioToneCatalog.all` with the real 18 built-in PX-860 tones (1-based):**
     - *Grand Pianos:* `1` Concert Piano, `2` Modern Piano, `3` Classic Piano, `4` Mellow Piano, `5` Bright Piano.
     - *Electric Pianos & Keys:* `6` Elec. Piano 1, `7` Elec. Piano 2, `8` FM E.Piano, `9` 60's E.Piano, `10` Harpsichord, `11` Vibraphone.
     - *Organs & Ensemble:* `12` Strings 1, `13` Strings 2, `14` Pipe Organ, `15` Jazz Organ, `16` Elec. Organ 1, `17` Elec. Organ 2, `18` Bass (Lower).
     - All 18 have `pdfConfirmed: true` (matching official PX-860 tone list & Sec. 22.1 DSP entries).
  2. **Make `"1-based"` the default:** Changed `PX860State.useZeroBasedToneIndex` default (both property and `init`) from `true` to **`false`**, so the UI's `"1-based"` segment is selected by default and sends `id - 1` on the wire (matching PX-860 firmware's 0-indexed wire values). Added clarifying comment.
  3. **Add `partEnable(_ enabled: Bool, partNumber: UInt8)` convenience builder** (`CasioParamID.partEnable` = `0x00E0`, `data: [enabled ? 0x01 : 0x00]`, `blockAddress: partBlock(partNumber)`).
- [x] **Target:** `Sources/PianoControl/MIDIManager.swift`:
  1. **Fix Software Sustain loopback silence:**
     - Rewrote `routeChannelMessage(_ bytes: [UInt8])` to parse all MIDI messages in a packet (multi-message packets, running status, real-time bytes, and skipping leading `B0 58 xx` High-Resolution Velocity Prefix or other CC bytes before Note On/Off). Also sends Note On immediately when `isSustainPressed == true` and holds Note Off until pedal lift.
     - Updated `activateSoftwareSustain()` to enable `B01` (`partNumber = 16`), mirror `currentToneID`/`currentUseZeroBased`, and set `B01` volume (`rememberedPartVolume ?? 0x64`) after muting `A01`.
  2. **Fix stray background Strings hum:** Added `silenceStrayParts()` sending `All Sound Off` (`B0 78 00`), `All Notes Off` (`B0 7B 00`), disabling `A02` (`partNumber = 1`) and `A03` (`partNumber = 2`), re-enabling `A01` (`partNumber = 0`), and restoring `A01` volume.
- [x] **Target:** `Sources/PianoControl/ContentView.swift`:
  - Synced `midi.currentToneID`/`midi.currentUseZeroBased` in `sendTone()` and mirrored tone changes to `B01` (`partNumber: 16`) when Software Sustain is enabled.
  - Added `"Silence Layer / Panic"` button in the connection bar calling `midi.silenceStrayParts()`.
- [x] **Target:** `Tests/PianoControlTests/CasioPX860ProtocolTests.swift` — Updated tone catalog checks for 18 contiguous tones (`1...18`), asserted `PX860State().useZeroBasedToneIndex == false`, and added checks for `partEnable(false, partNumber: 1)` and `partEnable(true, partNumber: 16)`.
- [x] **Verify:** Run `swift run PianoControlTests` and `bash scripts/build_app.sh`. Result: **All 87 checks passed ✅; `dist/PianoControl.app` rebuilt cleanly (release).**

## Phase 9: Sleek Studio-Dark UI Refresh & Responsive Layout
- [x] **Target:** `Sources/PianoControlApp/PianoControlApp.swift` — Removed `.windowResizability(.contentSize)`, added `.defaultSize(width: 980, height: 760)` and `.windowToolbarStyle(.unifiedCompact)`, titled window `"PX-860 Studio"`, kept macro-free `let` ownership (`midi`, `presets`, `ui`).
- [x] **Target:** `Sources/PianoControl/ContentView.swift` — Full Studio-Dark visual refresh with responsive layout (no `#Preview`, no `@State`/`@StateObject`):
  - Deep charcoal-slate background gradient + elevated `StudioCard` panels with hairline borders & soft shadows + `SectionHeader` helper with SF Symbols + monospaced `ValueBadge`.
  - Scrollable outer shell (`ScrollView`) with `.frame(minWidth: 680, minHeight: 520)` and max content width `1180`.
  - Two-row `ViewThatFits` header/connection bar with glowing status pill, `"PX-860"` model badge, `"Silence Layer / Panic"` button, destination picker, Refresh/Sync buttons, and horizontal `.labelsHidden()` **Tone Index** segmented picker (fixes vertical label wrapping).
  - Responsive **Presets** card, hero **Tone Selector** with all 18 numbered tiles (`01`–`18`) and glowing active highlight (removed inner `maxHeight: 180` scroll), adaptive `LazyVGrid` **Effects & Volume** sub-cards (`4-across`/`2×2`/`1-column`), **Software Sustain** card with amber glowing pedal indicator, and collapsible **Raw SysEx Console** with dark terminal well and `TX:`/`RX:` coloring.
- [x] **Verify:** Ran `swift run PianoControlTests` and `bash scripts/build_app.sh`. Result: **All 87 checks passed ✅; `dist/PianoControl.app` rebuilt cleanly (release).** (Manual visual check of narrow/wide window sizes ready.)

## Phase 10 (Future): Hardware Foot Pedal Input Support
- [ ] **Goal:** Support hands-free sustain (and optionally soft/sostenuto) from a foot pedal connected to the Mac instead of Spacebar.
- [ ] **Target:** `Sources/PianoControl/MIDIManager.swift` — Add an optional secondary `pedalSource: MIDIPortInfo?` input port connection; forward `CC 64` (Damper, continuous `0x00–0x7F` per PDF Sec. 25.2), `CC 66` (Sostenuto), and `CC 67` (Soft) from `pedalSource` to `B01` (`CASIO USB-MIDI`, Ch 1), updating `isSustainPressed` / `sustainValue`.
- [ ] **Target:** `Sources/PianoControl/ContentView.swift` — Add a compact `"Pedal MIDI In"` picker + configurable hotkey option in the Software Sustain card (works with both a **USB-MIDI pedal adapter / DIY Pico** and a **USB HID foot switch** mapped to Spacebar or another key).
- [ ] **Verify:** Connect pedal device, confirm `CC 64` (0–127) drives both the `PEDAL DOWN` indicator (with half-pedal level) and audible sustain on `B01`.

## Phase 11: Galaxy Tab S9 Ultra Web MIDI Controller (`web/px860-studio.html`)
- [x] **Goal:** Built a zero-dependency, touch-friendly **Studio-Dark** Web MIDI controller for **Samsung Galaxy Tab S9 Ultra** (Chrome for Android over USB-C → USB-B cable), reusing the exact verified PX-860 SysEx protocol from `CasioPX860Protocol.swift`.
- [x] **Target:** `web/px860-studio.html` — Single self-contained HTML/CSS/JS file (no build step, no external CDN dependencies, PWA/Add-to-Home-screen ready) with:
  - Web MIDI + SysEx auto-connect (`CASIO`), hot-plug `onstatechange`, exact `buildIPS`/`buildIPR`/`parseIPS` (`F0 44 17 01 7F [act] ... len=0x00 ... F7`, `cat = 0x02` Patch, `cat = 0x00` System, accepts any 7-bit `dev` byte on RX).
  - Touch-optimized Studio-Dark UI: header with status pill, `PX-860` badge, MIDI Out picker, Refresh/Sync/Silence Layer & Panic, horizontal `Tone Index` segmented toggle (`1-based` default); `localStorage` presets; all **18 official tones** (`01`–`18`); all **20 Reverb** & **16 Chorus** types; Brilliance (`-12..+12` + Reset); Part `A01` Volume; Software Sustain with `B0 58 xx`-safe loopback to `B01`, big on-screen hold pedal pad + Spacebar/USB foot switch support; collapsible Raw SysEx Console.
- [ ] **Verify (On Galaxy Tab S9 Ultra):**
  1. Host `web/px860-studio.html` on a secure origin (`https://` via GitHub Pages or `http://localhost:8000/web/px860-studio.html` on Mac Chrome — required for Web MIDI `sysex: true`).
  2. Connect Galaxy Tab S9 Ultra to PX-860 via **USB-C to USB-B** cable (or USB-C OTG adapter), tap **Connect MIDI**, allow SysEx permission, and verify tones/effects/Software Sustain.

## Blockers / Error Log
_None yet._

### Resolved during Phase 6
- `swift build -c release` failed with "unable to resolve Swift module dependency to a compatible module: 'PianoControl'" for both dependents → caused by `@testable import PianoControl` without testability enabled in release builds (SPM only auto-enables `-enable-testing` in debug). Fixed in `scripts/build_app.sh` via `swift build -c release -Xswiftc -enable-testing`.
- **Runtime crash (SIGABRT, `malloc: pointer being freed was not allocated`)** in `sysexCompletion(_:)` on first tone-button click → the old callback deallocated the `MIDISysexSendRequest` pointer that CoreMIDI hands to the completion proc (it comes from CoreMIDI's internal task stack, not our heap allocation) and double-freed hazards around the `data` buffer. Fixed in `MIDIManager.swift`: the completion callback now only sets `request.complete = true`; `sendSysEx` keeps the request/buffer alive in a lock-protected in-flight list, waits up to 0.5 s for completion, then frees. Requests whose completion never fires (device gone) go to an abandoned list reclaimed on the next send. Note: `complete` is a `DarwinBoolean` in the macOS 27 SDK, so comparisons need `== true`.
- **Piano ignored every SysEx message (TX logged, no tone/reverb change)** → two protocol bugs found by decrypting and reading the reference PDF (`docs/PX760_860_1500_160_AP260_460_MIDI_E_EN.pdf`, AESV2-encrypted with empty user password; extracted via `pypdf`):
  1. **`len` field off by one (Sec. 15.3.12/15.3.13):** `len` specifies the data array size **minus 1** (single 1–7-bit value → 1 data byte, `len = 0`; 8–14-bit → 2 bytes, `len = 1`). `buildIPS` was sending `len = data.count`, so the piano rejected every packet. Fixed: default `len = data.count - 1`; `parseIPS` now returns the full payload (no `prefix(length)` truncation).
  2. **Wrong category for effects:** Reverb (Sec. 19.4), Chorus (19.3), and Brilliance (19.5) live under **Sec. 19 "Patch Parameters"** → `cat = 0x02`, but `reverbType`/`reverbCancel`/`chorusType`/`chorusCancel`/`brilliance`/`brillianceType` were sending `cat = 0x01` (Setup). Fixed to `CasioCategory.patch`.
  Also confirmed from the PDF: header order `SX MAN MOD(17 01) dev act ...` matches; `dev = 0x7F` broadcast always accepted (default device ID is `0x10`); Sec. 22.1 tone list is 1-based (`10 HARPSICHORD`), so the `zeroBased: true` default (send catalog number as-is) is correct; Part number occupies block bits 5–0 (Sec. 19.6 Part Enable). Added 12 regression checks (`testLenFieldEncoding`, `testEffectCategories`) → All 71 checks pass.

### Resolved in Plan (from Phase 1 heads-up)
- `swift test` / `XCTest` unavailable under Command Line Tools → replaced with `PianoControlCore` library target + `PianoControlChecks` executable runner (`swift run PianoControlChecks`).
- `#Preview` macro unavailable under Command Line Tools → added explicit constraint to avoid `#Preview`.
- Phase 3: `MIDIInputPortCreateWithProtocol` (UMP `MIDIEventList`, 32-bit words) requires word unpacking; used the deprecated-but-stable byte-oriented `MIDIPacketList` read block (`MIDIInputPortCreateWithBlock`) instead. SysEx send uses an explicitly memberwise-initialized `MIDISysexSendRequest` (no zero-arg init exists in Swift); `MIDIObjectGetStringProperty` is imported with a 3rd `Unmanaged<CFString>?` out-parameter; endpoint names fall back to the owning entity's name.

