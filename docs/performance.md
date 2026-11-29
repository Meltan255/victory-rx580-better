# Performance and RAM tuning

The runtime already has a long list of speed and memory switches (see the
header of `crates/victory-gpu/src/live.rs`), but nearly all of them are off by
default. Two presets turn on the ones that should help most, and a script
merges them into your `rx580\live.txt` without touching the lines you have.

**Status:** these presets are untested on hardware. They were put together from
reading the code and the commit history, not from a run on an RX 580. The
switches in `fast.txt` were written with the note "not yet measured in-game".
Everything is live and reversible, so test one preset at a time.

## Use it

Needs the diagnostics build (the Old Wolf release is one), because live
switches come from `live.txt`.

1. Start with the safe preset. In the release folder, in PowerShell:

   ```powershell
   .\Apply-Preset.ps1            # safe: less overhead, less texture memory
   ```

   The game picks the change up about a second after the file is saved, so you
   can run it while playing.
2. Play the same stretch of road as before and compare. Ctrl+Alt+0 shows the
   switch box with fps, frame time, draws and RAM/VRAM.
3. If it is stable, try the faster preset:

   ```powershell
   .\Apply-Preset.ps1 -Preset fast
   ```

4. If something crashes or looks wrong, go back to the safe preset, or to your
   original file:

   ```powershell
   .\Apply-Preset.ps1 -Preset safe
   .\Apply-Preset.ps1 -Revert
   ```

To find the culprit, edit `rx580\live.txt` by hand and set one switch to `0` at
a time. The first apply saves your file as `live.txt.orig`.

The presets only add lines. Your `ei_merge`, `ei_flat` and texture-fix switches
stay as they are, which matters: `ei_merge` and `ei_flat` cut the city's GPU
time a lot, so replacing your `live.txt` with a fresh one would lose that.

## What each preset does

| Switch | Preset | Effect |
|--------|--------|--------|
| `diag_timers=0` | safe, fast | Stops per-call timers that only feed the diagnostics numbers |
| `evict_throttle=1` | safe, fast | Texture eviction every 16 frames, not every frame, while VRAM is under 82 % |
| `pool_reclaim=1` | safe, fast | Frees empty texture heaps when VRAM passes 85 % |
| `tex_cap=1024`, `tex_cap_pressure=1` | safe, fast | Caps streamed world textures at 1024 px (helper maps at 512 px), lower again at 90 % VRAM. Less texture RAM, VRAM and upload time |
| `work_pool=1` | fast | Worker threads for submit-side work instead of one |
| `sync_pool=1` | fast | Persistent thread pool for heap sync instead of spawning threads per call |
| `fast_guards=1` | fast | Sharded, lock-free page guards, merged `VirtualProtect` calls |
| `copy_fast=1` | fast | Copies only dirty ranges, lazy copy-back, upload budget per frame (new areas may pop in a bit later) |
| `prep_cache_keep=1`, `find_fix=1`, `sync_needed=1` | fast | Cache and lookup fixes that skip repeated work |

If textures look too soft at 1024, use `tex_cap=2048`; for more savings, `512`.
The overlay row `tex_cap: N capped, saved X MB` shows what the cap saves.

## Where the RAM and the time go

From reading the code (not from a profile):

- **RAM.** The title's own memory sits in your RAM: about 7.6 GiB with the
  Series S profile and about 13.5 GiB with Series X. The launcher uses Series S
  by default, and Basic mode always does, so check that Advanced mode has the
  Series S profile on. On top of that, every title buffer that a draw touches
  gets a full-size copy in system memory, kept in step with the title's
  memory, and uploaded textures need staging buffers. That is how the total
  reaches the 20-24 GB the README mentions. The launcher closes the game when
  free RAM runs low.
- **Frame time.** Every submission checks which 64 KiB pages the title wrote
  (page guards), copies them into the host copies, syncs the descriptor heaps and
  copies shader-written pages back. Most of the `fast.txt` switches go after
  that work.

## Switches to try one at a time

These are riskier or change the picture. Add them to `live.txt` by hand, one per
test, and watch the overlay.

- `write_watch=1`, `hot_frames=4`: poll hot pages in batches instead of taking
  a guard fault each time (port of upstream PR 3615).
- `late_wait=1` with `late_fast=1`, `table_ring=1`, `late_prewarm=1`: keeps
  several submissions in flight on the GPU. Biggest possible win on frame time,
  and the biggest risk (stalls, hangs).
- `async_mesh=1`, `ms_vs=1`: GPU side. They may already be on in your
  `live.txt` (Ctrl+Alt+6 and Ctrl+Alt+7 toggle them in game).
- `vram_gate=1`: keeps 1 GiB of VRAM free; it can stop the game growing past
  the 8 GB budget, at some cost in speed.
- `VICTORY_TEXTURE_MIP_DROP_MIN_SIZE=512` (environment variable, not live):
  drops mips on smaller textures too, saving more memory with softer detail on
  512 px textures, UI included.

## Next step if it is still slow

The runtime writes a status line every 5 seconds to `run.log` (the launcher
makes one per Play). With a few minutes of one in a busy street, the CPU, RAM
and VRAM counters show which part is actually costing time, and code changes
can aim at that instead of guessing.

## Mesh pipelines loading slowly

Mesh pipelines are compiled by the GPU driver, which is the slow part of
loading. Prepare now runs `translate --cache --pipelines`, which also makes the
title's shader-pack pipelines into the pipeline library that Play reads, so they
do not have to be compiled while the world loads.

- Prepare takes much longer the first time. It can be stopped and started
  again; a second run only makes what is still missing.
- The library is tied to your GPU and driver. After a driver update, Prepare
  again.
- Not verified: whether this covers the mesh-fallback and `ms_vs` variants
  (those are compiled on worker threads while playing), and how the launcher's
  progress bar reads the longer output. If load times do not drop, the next
  numbers to look at are the `pipeline workers` line and the `ms_vs` compile
  counters in `run.log`.

## When VRAM or RAM runs out: lowmem preset

`.\Apply-Preset.ps1 -Preset lowmem` is the safe preset with `tex_cap=512` and
`vram_gate=1024`. It costs texture sharpness. `vram_gate` keeps 1 GiB of VRAM
free so the card does not overcommit and spill into system RAM (the runtime
itself only starts evicting textures at 90 % of the VRAM budget).

Numbers read from the code, not measured:

- Texture upload staging holds up to 16 chunks of 32 MiB (512 MiB) between
  submissions, plus up to 64 MiB of free staging buffers, all system memory.
  Lowering `CHUNKS_KEPT` in `crates/victory-gpu/src/texture.rs` would give some
  of it back, at the price of making upload buffers again when a new area
  loads. I did not change it, because that is a code change I cannot build or
  time here.
- The eviction thresholds (90 % start, 85 % target) are constants in
  `crates/victory-gpu/src/resource.rs`.
- The bulk of the RAM is the title's own memory plus the full-size host
  copies of its buffers; no switch here shrinks those.

## Seeing where the RAM goes

The runtime logs a `video memory:` line every few seconds. It splits the
process into: VRAM and system-memory use of the card (system memory is VRAM
that spilled into RAM), process commit and working set, Rust heap, placed
textures, list upload memory, title memory copies, and upload/readback/shared
memory made so far. `Show-Memory.ps1` prints the latest one, one figure per
line:

```powershell
.\Show-Memory.ps1 -Folder "$env:LOCALAPPDATA\RpfViewer\logs"
```

(Use the launcher's log folder if yours is elsewhere.) The biggest figure in
that list is the next thing worth changing.

The sweep that lets go of idle title-memory copies exists
(`VICTORY_LOOSE_SWEEP=1`) but is off, because turning it on blacked out the
world (the comment on `let_go_idle` in `crates/victory-gpu/src/shadow.rs`). I
did not enable it.

## 16 GB RAM, Ryzen 5 3600, RX 580 8 GB

Labels: **code** = read from this repo, **my math** = arithmetic on the README's
figures, **general** = common PC knowledge, not from this repo. Nothing here was
measured on your machine.

Start with `.\Apply-Preset.ps1 -Preset max` (the `lowmem` memory switches plus
all the CPU switches). If it crashes or looks wrong, step down to `lowmem`, then
`safe`.

**The page file decides whether Play survives (code, my math).** The README
asks for about 20-24 GB of free RAM for the city, and you have 16 GB, so the
page file carries the rest. The launcher kills Play when commit headroom (RAM
plus page file, minus what is committed) falls under 2 GB, when free physical
RAM falls under 1.5 GB, or when the game's private memory passes 28 GB
(`LaunchPlanBuilder.cs`, `ProcessSessionService.cs`). By my math: 24 GB for the
game, about 4 GB for Windows and background apps and 2 GB of headroom is 30 GB,
minus 16 GB of RAM, so at least about 14 GB of page file. A fixed 32 GB leaves
room for a bigger city:

1. Settings, System, About, Advanced system settings, Performance Settings,
   Advanced, Virtual memory, Change.
2. Untick "Automatically manage paging file size".
3. Pick your fastest SSD or NVMe, choose Custom size, set Initial size and
   Maximum size both to `32768`, press Set, OK, and restart.

**The free-RAM floor is a different limit (code).** A page file raises commit
headroom but does not stop free physical RAM dropping under 1.5 GB. Close the
browser, chat apps and anything else big before playing. If a run ends with a
`[WATCHDOG]` line in its `run.log`, send me that line: it says which of the
three limits fired, and the free-RAM one could be scaled to a 16 GB machine
(a launcher change that loosens a safety kill, so I will not do it without your
word).

**Threads on 6 cores / 12 threads (code).** `work_pool=1` gives 4 threads in
total, the heap sync pool uses 4, pipeline compile workers are 6 and texture
detiling uses 3. These add up on 6 physical cores. If `max` stutters more than
`lowmem`, try `work_pool=2` in `live.txt` first.

**Memory speed (general).** Ryzen 3000 CPUs gain from fast RAM with a matching
Infinity Fabric clock; make sure DOCP/XMP is on in the BIOS. The README says the
CPU side is the main limit.

**What I left out on purpose (code).**

- `VICTORY_VRAM_SHADOW_MB`: it keeps a copy of hot buffers on the card but still
  allocates the system-memory copy (`alloc_backing` in `shadow.rs`), so it adds
  memory and costs VRAM. It saves CPU time, not RAM.
- Startup-only variables such as `VICTORY_MESH_SPARE_MB` cannot be set from
  Windows: the launcher deletes every inherited `VICTORY_*` variable before
  starting the game (`ProcessSessionService.cs`). Changing them needs a
  launcher edit.
- The main profile already sets `VICTORY_TEXTURE_MIP_DROP=2`,
  `VICTORY_MESH_POOL_MB=8` and `VICTORY_SPARE_LISTS=256`, so part of the texture
  and mesh-pool savings is already in. `tex_cap` stacks on the mip drop; the
  overlay row `tex_cap: N capped, saved X MB` shows what it adds.

## Launcher settings that change the load

Labels as above: **code** = read from this repo, **general** = common PC
knowledge, not from this repo. Not measured on your machine.

- **Basic or Advanced view (code).** Play follows the view you are on
  (`MainWindow.xaml.cs`, `basicMode: IsBasicMode`). Basic applies the setup the
  README measured: Series S profile, audio off, FSR on (`performance` or
  `ultra-performance`). Advanced starts with FSR off and audio on
  (`LauncherSettings.cs` defaults, `LaunchPlanBuilder.cs`), which is heavier on
  both the GPU and the CPU. If you use Advanced, set Series S on, Audio off and
  FSR to Ultra Performance, and leave frame generation and "card copies all
  buffers" off.
- **Logging (code).** The game logs at `info` to stderr, and the launcher writes
  every line to `run.log` with a flush per line. That is cheap at the default
  level. If `run.log` grows past a few hundred MB in a short session, send me its
  size and the most repeated line, because something is logging in a hot path.
- **Shader and pipeline cache (general).** Keep the cache and the game on an
  SSD, and add the cache folder (the launcher's `OldWolf` and `XCL` folders under
  `%LOCALAPPDATA%`) to your antivirus exclusions, so loading does not wait on
  scans of many small files.
- **Overlays and capture (general).** Overlay hooks (Xbox Game Bar, Discord,
  Steam, GPU-vendor overlays) attach to Direct3D 12 games and cost CPU. Turn
  them off while testing. On a 6-core CPU every spare core counts.
- **Power plan (general).** Use the Windows "Balanced" or "High performance"
  plan, not a battery saver, so the CPU holds its boost clock.
