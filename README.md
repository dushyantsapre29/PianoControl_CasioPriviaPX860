# PX-860 Studio (`PianoControl`)

Control a **Casio Privia PX-860** digital piano over USB using **Casio System Exclusive (`IPS`/`IPR`)** messages — ideal when front-panel buttons (`FUNCTION`, tone select, reverb, chorus, brilliance) are inaccessible or unresponsive.

Includes two Studio-Dark controllers sharing the exact same verified SysEx protocol:
1. **Native macOS App** — SwiftUI + `CoreMIDI`, built with **Swift Package Manager** (no Xcode required).
2. **Web MIDI Controller** (`web/px860-studio.html`) — single self-contained HTML file for **Android tablets** (tested with Chrome on Galaxy Tab S9 Ultra over USB-C → USB-B) and desktop Chrome.

---

## Why Standard MIDI Doesn't Work on the Live Keyboard
Per Section 1.2.2–1.2.3 of the PX-860 MIDI Implementation (`docs/PX760_860_1500_160_AP260_460_MIDI_E_EN.pdf`):
- **Group A (`A01`–`A16`)** drives the physical keyboard (`A01` = Upper 1 / Main). It ignores standard MIDI Program Change (`CnH`) and Control Change (`BnH`).
- **Group B (`B01`–`B16`)** is the external MIDI / Song playback engine (`B01` receives on Channel 1).

All live keyboard changes **must** be sent as Casio `IPS` (Individual Parameter Send) SysEx messages.

---

## Features
- **All 18 official PX-860 tones** (`Part A01`), grouped into *Grand Pianos*, *Electric Pianos & Keys*, and *Organs & Ensemble* (`1-based` default, with `0-based`/`1-based` toggle)
- **Full effect catalogs:** all **20 Reverb types**, all **16 Chorus types**, per-part Send sliders (`0–127`), **Master Brilliance** (`-12` to `+12` + Reset), and **Part `A01` Volume**
- **Two-way readback (`IPR`):** `"Sync"` queries the connected instrument's model ID (`3` = PX-860)
- **Presets:** Save/load/delete custom combinations (JSON in `~/Library/Application Support/PianoControl/presets.json` on macOS; `localStorage` in Web MIDI)
- **Silence Layer / Panic:** Sends `All Sound Off` (`B0 78 00`), `All Notes Off` (`B0 7B 00`), disables stray `A02` (Layer) / `A03` (Split), and restores `A01`
- **Software Sustain Mode (Experimental):** Mutes `A01`, mirrors tone & volume to `B01`, forwards Note On/Off safely past the PX-860's High-Resolution Velocity Prefix (`B0 58 xx`), and lets you use **Spacebar** / a USB foot switch (or the on-screen **PEDAL** pad on Android) as your damper pedal
- **Raw SysEx Console:** Collapsible `TX:` / `RX:` hex log with arbitrary `F0 ... F7` sender
- **Hot-plug safe:** Auto-detects `CASIO USB-MIDI` and recovers gracefully when reconnecting

---

## macOS App (Quick Start)

### Requirements
- macOS 13+ (Ventura or newer)
- Swift Command Line Tools (`swift --version`; full Xcode is **not** required)

### Run Tests & Build `.app`
```bash
# Run all 87 protocol & preset checks
swift run PianoControlTests

# Build release bundle -> dist/PianoControl.app
bash scripts/build_app.sh

# Launch
open dist/PianoControl.app
```

> **Note:** Ensure the PX-860's USB device mode is **not** set to `Storage`, or MIDI send/receive will be disabled (PDF Sec. 2).

---

## Android Tablet / Web MIDI Controller

`web/px860-studio.html` is a zero-dependency, offline-friendly single-file web app tailored for touchscreens like the **Samsung Galaxy Tab S9 Ultra**.

### Running Locally (Mac Chrome)
```bash
python3 -m http.server 8000 --directory web
```
Open `http://localhost:8000/px860-studio.html` in Chrome and click **Connect MIDI**.

### Running on Android Chrome (Galaxy Tab S9 Ultra)
1. Chrome requires **`https://`** (or `localhost`) for Web MIDI with SysEx (`sysex: true`) — opening via `file://` will not work.
   - Easiest free option: enable **GitHub Pages** on your fork/repo and open `https://<username>.github.io/<repo>/web/px860-studio.html`.
2. Connect your tablet to the PX-860 using a **USB-C to USB-B** cable (or USB-C OTG adapter).
3. Tap **Connect MIDI**, grant SysEx permission, and optionally use **⋮ → Add to Home screen** for fullscreen music-stand use.

---

## Verified Casio PX-860 SysEx Reference

Packet structure (max **48 bytes**, Sec. 15.2–15.3):
```text
F0 44 17 01 7F [act] [cat] [mem] [psetL] [psetM] [blkL] [blkM] [blkH] [prmL] [prmM] [idx] [len] [data...] F7
```
- `act`: `0x01` = `IPS` (write), `0x00` = `IPR` (read request, no data bytes)
- `dev`: `0x7F` broadcast (PX-860 replies with its own 7-bit ID, default `0x10`)
- `cat`: `0x00` = System, `0x02` = Patch (covers Reverb, Chorus, Brilliance, and Parts)
- `blkL`: part number in bits `5–0` (`A01` = `0`, `A02` = `1`, `A03` = `2`, `B01` = `16`)
- `len`: `0x00` for all single scalar parameters (including 14-bit `partToneNum`)

| Feature | Category | Param ID | Data |
| :--- | :--- | :--- | :--- |
| System Model (R) | `0x00` | `0x0000` | 1 byte (`3` = PX-860) |
| Part `A01` Tone Select | `0x02` | `0x00E1` | 2 bytes, 14-bit LSB-first |
| Part Enable (`A01`/`A02`/`A03`/`B01`) | `0x02` | `0x00E0` | 1 byte (`00` Off, `01` On) |
| Part Volume | `0x02` | `0x00E5` | 1 byte (`00–7F`, default `64` / 100) |
| System Reverb Type | `0x02` | `0x0081` | 1 byte (20 values, default `13` Standard Hall) |
| Part Reverb Send | `0x02` | `0x00E9` | 1 byte (`00–7F`, default `28` / 40) |
| System Chorus Type | `0x02` | `0x0051` | 1 byte (16 values, default `02` Chorus 3) |
| Part Chorus Send | `0x02` | `0x00E8` | 1 byte (`00–7F`, default `00`) |
| Master Brilliance | `0x02` | `0x00AE` | 1 byte (`00` = `-12` .. `0C` = `0` .. `18` = `+12`) |

---

## Project Structure
```text
├── Package.swift                 # SPM manifest (macOS 13+, zero deps)
├── Sources/
│   ├── PianoControl/
│   │   ├── CasioPX860Protocol.swift  # IPS/IPR builder, parser, tone/effect catalogs
│   │   ├── MIDIManager.swift         # CoreMIDI transport, hot-plug, sustain loopback
│   │   ├── PresetStore.swift         # JSON preset persistence
│   │   └── ContentView.swift         # Studio-Dark SwiftUI dashboard
│   └── PianoControlApp/
│       └── PianoControlApp.swift     # Thin @main app entry point
├── Tests/PianoControlTests/      # Zero-dependency check runner (87 checks)
├── scripts/build_app.sh          # Release .app bundler
├── web/px860-studio.html         # Standalone Android / Web MIDI controller
└── docs/PX760_860_1500_160_AP260_460_MIDI_E_EN.pdf
```

## Roadmap
- Hardware foot-pedal input support (`CC 64/66/67` from a USB-MIDI pedal adapter or Raspberry Pi Pico bridge for the PX-860's 5-pin pedal bar) — see `PLAN.md` Phase 10.
- Live test and PWA polish for Galaxy Tab S9 Ultra — see `PLAN.md` Phase 11.

