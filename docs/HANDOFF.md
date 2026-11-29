# Handoff: RAM, VRAM and speed work (2026-11-28)

Branch `optimize-ram-fps` on `Meltan255/victory-rx580-better`, based on
`rx580-main-fps` (2404c54). Nothing here was built or run on hardware: the
session had no Windows toolchain and no GPU (the Rust toolchain could not be
downloaded), so no Rust or C# was compiled or tested.

## Goal

User runs the Old Wolf build on an RX 580 8 GB, Ryzen 5 3600 (6 cores, 12 threads), 16 GB RAM: about 7 fps at best, 20+ GB of
system RAM, slow mesh pipeline loading. Wants all three improved.

## What changed

| Commit | Change |
|--------|--------|
| d0dd715 | `launcher/presets/safe.txt`, `fast.txt`, `launcher/Apply-Preset.ps1` (merges a preset into `rx580\live.txt`, `-Revert` restores `live.txt.orig`), `docs/performance.md`, README link, `package.ps1` ships them |
| 7d65fa6 | `LaunchPlanBuilder.cs`: Prepare for the main build now runs `translate --cache --pipelines` so pipelines are made into the pipeline library before Play |
| 2aa1d46 | `launcher/presets/lowmem.txt` (`tex_cap=512`, `vram_gate=1024`) |
| f40ed09 | `launcher/Show-Memory.ps1` prints the last `video memory:` line of `run.log` |
| newer, see `git log` | `launcher/presets/max.txt` (lowmem + all CPU switches), `max` allowed in `Apply-Preset.ps1`, and a hardware section for 16 GB RAM / Ryzen 5 3600 / RX 580 8 GB in `docs/performance.md` |

No runtime (Rust) code was changed. The presets only add lines to the user's
`live.txt`; they must not replace it, because the author's tested file turns on
`ei_merge`, `ei_flat` and texture-fix switches that are off in code.

## Findings (from reading code, not measured)

- Most speed switches (Tasks F to N in `crates/victory-gpu/src/live.rs`) are off
  by default and their commits say "not yet measured in-game". `fast.txt` turns
  on a subset.
- Live switches only work in the diagnostics build (the release package is one).
- Launcher defaults to the Series S profile (about 7.6 GiB title memory); Series
  X is about 13.5 GiB (`crates/victory-gpu/src/console.rs`).
- RAM is the title's memory, plus a full-size host copy of every title buffer a
  draw touches (`shadow.rs`), plus texture staging: up to 16 x 32 MiB chunks and
  64 MiB of free buffers kept (`texture.rs`, `CHUNKS_KEPT`, `KEPT_BYTES`).
- The sweep that frees idle title-memory copies (`VICTORY_LOOSE_SWEEP=1`,
  `shadow::let_go_idle`) is off because it blacked out the world.
- VRAM eviction starts at 90 % of budget, targets 85 %
  (`resource.rs`, `BUDGET_HIGH`, `BUDGET_LOW`).
- Do not edit `crates/victory-gpu/src/shader_cache.rs` or `victory-shader`
  casually: the shader cache key includes this file's text and the translator
  sources, so any edit forces the user's long shader prep to run again.
- CI is `cargo clippy -D warnings` and `cargo test` on windows-latest; the
  asset policy test rejects files of other types, over 512 KiB, or with long
  hex runs.

## Unverified

- Whether `--pipelines` covers the mesh-fallback variants, and whether the
  launcher progress bar copes with the longer output.
- Whether any preset helps or breaks anything. `Apply-Preset.ps1` was never
  run (no PowerShell here).
- The `ms_vs` and `ei_flat` pipelines are compiled on worker threads while
  playing (2 `ms_vs` workers are hard-coded in `pipeline/host.rs`; the main
  pool is cores/2, 2 to 8, `VICTORY_PIPELINE_WORKERS`).

## Hardware findings (16 GB RAM)

- The README wants 20-24 GB of free RAM, the user has 16, so the page file
  carries the rest. The launcher watchdog (`LaunchPlanBuilder.cs`) kills Play at
  free RAM < 1.5 GB, commit headroom < 2 GB, or private > 28 GB. Advice for a
  fixed 32 GB page file is in `docs/performance.md`.
- `VICTORY_VRAM_SHADOW_MB` does not save RAM (it adds a card copy on top of the
  system copy), so it is deliberately not in any preset.
- `ProcessSessionService.cs` deletes all inherited `VICTORY_*` environment
  variables, so startup-only knobs need a launcher change.
- Open question for the user: scale the free-RAM watchdog floor to 16 GB
  (loosens a safety kill). Only if a run log shows `[WATCHDOG]`.

- Advanced view defaults to FSR off and audio on (heavier than Basic, the tested
  setup); the launcher view decides what Play applies. Documented in
  `docs/performance.md`. Logging was audited: `info` to stderr, no clear stall.
- No further blind code changes were made: the remaining candidates (lower
  `CHUNKS_KEPT`, mesh spare size, VRAM thresholds) trade RAM for CPU and need
  numbers from a real run.

## Next step

Ask the user for a `run.log` from a few minutes in a busy street (ideally with
the `lowmem` preset applied) and the output of
`.\Show-Memory.ps1 -Folder <logs folder>`. The largest figure in that
`video memory:` line is the next target: title memory copies, list upload
memory, Rust heap, placed textures, or system-memory spill. Candidate code
changes, all needing a Windows build to test: lower `CHUNKS_KEPT`, make the
VRAM thresholds configurable, raise the `ms_vs` worker count.
