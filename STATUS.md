# Project Status
_Last updated: 2026-12-26 · Latest release: unreleased (no git repo yet) · Branch: none_

## Where I Left Off
- **Done:** Built and verified the native macOS **PX-860 Studio** app (`dist/PianoControl.app`, Phases 1–9, **87/87 checks passing**) with all 18 official PX-860 tones, 20 Reverb types, 16 Chorus types, Brilliance, Volume, `local`/JSON presets, `1-based` default indexing, `Silence Layer / Panic`, working Software Sustain loopback, and the refreshed responsive Studio-Dark UI. Also built the standalone **Galaxy Tab S9 Ultra** Web MIDI controller (`web/px860-studio.html`, 42 KB, JS syntax verified).
- **Done (Hardware Diagnosis):** Multimeter confirmed the built-in 5-pin PX-860 pedal bar **works** (pressing Sustain drops resistance to `0 Ω` on one pair among pins `1–4`), meaning the pedal fault is on the piano side (`M920-CNA1` connector/harness).
- **Pending / Untested:** Test `web/px860-studio.html` on the **Galaxy Tab S9 Ultra** over USB-C → USB-B (via HTTPS / GitHub Pages or `localhost`), and map the remaining 5-pin pedal pairs (Sostenuto, Soft, half-pedal).
- **Uncommitted:** Project is not initialized as a Git repository yet (all files are local only).

## Next Time I Open This
1. Host `web/px860-studio.html` (e.g., GitHub Pages for free HTTPS) and test on the **Galaxy Tab S9 Ultra** in Chrome.
2. Map the remaining pins on the 5-pin PX-860 pedal plug (or inspect the internal `M920-CNA1` pedal connector) to decide between reseating the piano harness vs a ₹350 Raspberry Pi Pico foot-pedal bridge (**Phase 10** in `PLAN.md`).

## Recent History
- **2026-12-26** — Built full macOS **PX-860 Studio** app (Phases 1–9), fixed SysEx protocol bugs (`len`, category, header order, `parseIPS` dev ID), replaced placeholder tones with all 18 official tones, fixed Software Sustain loopback, refreshed Studio-Dark UI, verified pedal bar with multimeter, and created `web/px860-studio.html` for Galaxy Tab S9 Ultra.

