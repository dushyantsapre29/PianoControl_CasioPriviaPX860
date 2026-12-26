# Casio Privia PX-860 macOS Controller — Build Plan (`plan.md`)

## 1. Project Overview & Goal
Build a native macOS desktop application (Swift + SwiftUI + `CoreMIDI`, macOS 13+) that connects over USB-C/USB-B to a **Casio Privia PX-860** digital piano to directly control internal functions whose physical panel buttons (`FUNCTION`, tone variations, reverb, chorus, brilliance) are currently non-functional after a PCB replacement (`M920-CNA1`).

**Reference Document:** Attach `PX760_860_1500_160_AP260_460_MIDI_E_EN.pdf` (Casio MIDI Implementation) alongside this plan for exact parameter tables and verification.

---

## 2. Critical Domain Knowledge (Why Standard MIDI Fails)
Do **not** use standard MIDI Channel Program Change (`CnH`) or Control Change (`BnH`) messages to control the live physical keyboard.

Per **Section 1.2.2 (Parts)** of the PX-860 MIDI Implementation:
- **Group A (`A01`–`A16`):** The internal live keyboard engine (`A01` = Part `00`, Upper 1 / Main). It has `MIDI Receive Ch: -` and **ignores** standard MIDI channel Bank Select, Program Change, CC 64 (Damper), CC 91 (Reverb Send), and CC 93 (Chorus Send).
- **Group B (`B01`–`B16`):** External MIDI / Song playback engine only.

**Required Approach:** All live keyboard changes (`A01`, System Reverb, System Chorus, Brilliance, Layer/Split) **must** be sent as **Casio Instrument-Specific System Exclusive (SysEx)** messages using `IPS` (Individual Parameter Send).

---

## 3. Casio PX-860 SysEx Protocol Specification
From **Sections 15.2 & 15.3** of the MIDI Implementation PDF:

### Packet Structure (IPS — Individual Parameter Send)
```text
F0 44 17 01 7F 01 [cat] [mem] [pset_LSB] [pset_MSB] [blk_LSB] [blk_MID] [blk_MSB] [prm_LSB] [prm_MSB] [idx] [len] [data...] F7
```

| Byte(s) | Value | Meaning |
| :--- | :--- | :--- |
| `0` | `F0` | SysEx Start |
| `1` | `44` | Manufacturer ID (Casio) |
| `2–3` | `17 01` | Model ID (PX-860 family) |
| `4` | `7F` | Device ID (`7F` = Broadcast / always accepted) |
| `5` | `01` | Action (`01` = IPS / Individual Parameter Send; `00` = IPR / Read Request) |
| `6` | `02` | Category (`02` = Patch: covers Mixer, Chorus, Reverb, Brilliance, Part `A01`) |
| `7` | `00` | Memory Area (`00` = User area, Read/Write) |
| `8–9` | `00 00` | Parameter Set (`0000`) |
| `10–12` | `00 00 00` | Block Address (7-bit packed LSB, MID, MSB) |
| `13–14` | `prm_LSB prm_MSB` | Parameter ID (7-bit packed: `lsb = id & 0x7F`, `msb = (id >> 7) & 0x7F`) |
| `15` | `00` | Index |
| `16` | `00` | Data Length encoding (single param value) |
| `17..n` | `[data...]` | Payload bytes (1 byte for 7-bit params; 2 bytes LSB-first for 14-bit Tone Num) |
| `end` | `F7` | SysEx End |

### Verified Parameter IDs & Encodings (Part `A01` & System Effects)
| Feature | Hex ID | Packed `prm_LSB prm_MSB` | Payload Format & Range |
| :--- | :--- | :--- | :--- |
| **Part `A01` Tone Select** | `00E1` | `61 01` | 2 bytes (14-bit LSB, MSB). Note: Include a 0-index / 1-index offset toggle in Settings (`Tone 1 = 0x01 0x00` vs `0x00 0x00`) in case firmware uses 0-based indexing. |
| **System Reverb Type** | `0081` | `01 01` | 1 byte (`00`=Room1, `01`=Room2, `03`=Hall1, `04`=Hall2, `05`=Plate1, `12`=Dutch Church, `13`=Standard Hall [default], `17`=Berlin Hall, `18`=French Cathedral) |
| **Part `A01` Reverb Send** | `00E9` | `69 01` | 1 byte (`00`–`7F`, default `28`) |
| **System Chorus Type** | `0051` | `51 00` | 1 byte (`00`=Chorus1, `02`=Chorus3 [default], `08`=Soft Chorus, `0A`=Deep Chorus, `0B`=Flanger2) |
| **Part `A01` Chorus Send** | `00E8` | `68 01` | 1 byte (`00`–`7F`) |
| **Master Brilliance** | `00AE` | `2E 01` | 1 byte (`00`=`-12` .. `0C`=`0` [default] .. `18`=`+12`) |
| **Part `A01` Volume** | `00E5` | `65 01` | 1 byte (`00`–`7F`, used to mute `A01` if Software Sustain Loopback mode is enabled) |

*(Agent task: Cross-check Sections 19.3–19.6, 22.1, and 25.8–25.11 in the attached PDF to populate the complete Tone List, all Reverb/Chorus types, and any additional useful parameters such as Layer `A02` / Split `A03`.)*

---

## 4. Technical Architecture
- **Platform:** Native macOS App (macOS 13+ Ventura or newer).
- **UI Framework:** SwiftUI (clean, single-window dashboard with sidebar or grouped cards, dark-mode native).
- **MIDI Engine:** Apple's built-in `CoreMIDI` framework (zero external dependencies).
  - Auto-discover and connect to any MIDI destination/source whose name contains `"CASIO"` (case-insensitive).
  - Provide a manual port picker dropdown and live connection status indicator (green/red dot) with hot-plug detection (`MIDINotification`).
  - Implement a dedicated `CasioSysExBuilder` struct to encode 7-bit packed parameter IDs and 14-bit values cleanly.
  - Use `MIDISendSysex` (with proper buffer lifetime management so async SysEx transfers never release memory prematurely).

### Core Modules
1. **`MIDIManager.swift`** — `ObservableObject` wrapping `CoreMIDI` client, input/output ports, hot-plug notifications, SysEx sender, and optional MIDI loopback router.
2. **`CasioPX860Protocol.swift`** — Typed enums and structs for Tones, Reverb Types, Chorus Types, Brilliance, and `buildIPS(paramID:data:) -> [UInt8]`.
3. **`PresetStore.swift`** — Save/load user favorite combinations (e.g., "Concert Hall Solo", "Warm Mellow E.Piano") using `UserDefaults` or JSON in `Application Support`.
4. **`ContentView.swift`** — Main SwiftUI control surface.

---

## 5. UI Layout & Features
1. **Header / Connection Bar**
   - Connection status badge (`Connected: CASIO USB-MIDI` / `Disconnected`).
   - Output port picker + Refresh button.
   - Tone Index toggle (`1-based` / `0-based` offset for verification).
2. **Tone Selector (`Part A01`)**
   - Clean grid of clickable pill/card buttons grouped by category:
     - *Grand Pianos:* Concert, Modern, Classic, Mellow, Bright
     - *Electric Pianos & Keys:* Elec. Piano 1, FM E.Piano, 60's E.Piano, Harpsichord, Vibraphone
     - *Organs & Ensemble:* Jazz Organ, Pipe Organ, Strings, etc. (expand from Section 22.1 of the PDF)
   - Visually highlight the currently active tone.
3. **Effects Panel (Reverb, Chorus, Brilliance)**
   - **Reverb:** Dropdown/segmented picker for Reverb Type + Slider (`0–127`) for `A01` Send Depth.
   - **Chorus:** Dropdown/segmented picker for Chorus Type + Slider (`0–127`) for `A01` Send Depth.
   - **Brilliance:** Slider (`-12` to `+12`) with a quick "Reset to 0" button.
4. **Optional: Software Sustain Pedal Workaround (Loopback Mode)**
   - Because the physical pedal harness on the PX-860 is currently unresponsive and there is no SysEx command to trigger damper directly on `A01`, include an **experimental "Software Sustain Mode"** toggle:
     - When enabled: mute `A01` volume (`00E5 = 00`), listen to incoming Note On/Off from `CASIO USB-MIDI` (`Ch 1`), forward them back to `CASIO USB-MIDI` output (`Ch 1` = `B01`), and bind the Mac **Spacebar** (or configurable key/USB foot switch) to send `CC 64 = 127` (down) / `CC 64 = 0` (up) on Channel 1.
     - When disabled: restore `A01` volume (`00E5 = 7F`) and stop forwarding notes.
     - Clearly label this as a temporary workaround until the physical pedal cable is repaired.
5. **Debug / Raw SysEx Console (Collapsible Drawer)**
   - Logs every outgoing hex packet (e.g., `TX: F0 44 17 01 7F ... F7`) and incoming MIDI/SysEx message.
   - Includes a text input to send arbitrary hex SysEx strings for testing.

---

## 6. Build & Verification Checklist
1. Build and run in Xcode with **Hardened Runtime** enabled and no unnecessary entitlements (CoreMIDI works out of the box on macOS).
2. Verify `CASIO USB-MIDI` appears in the port picker.
3. Click **Grand Piano Mellow** vs **Grand Piano Bright** and listen to the live physical keyboard (`A01`) change immediately.
4. Confirm whether tone numbers are 0-based or 1-based; update default toggle accordingly.
5. Adjust **Reverb Type** (`Standard Hall` vs `French Cathedral`), **Reverb Send**, **Chorus**, and **Brilliance** sliders and verify audible changes while playing.
6. Test hot-unplugging and re-plugging the USB cable to confirm the app recovers gracefully without crashing.