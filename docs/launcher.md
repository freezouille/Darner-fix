# The launcher window (`Darner-Launcher.cmd`, `scripts\launcher.ps1`)

A window over `darner.exe play` that works out the settings for the PC it runs on, starts the game
with them and learns from each run's log. It changes nothing in the layer or in the title's files:
like [the rig launcher](rig-launcher.md) it picks `play` options, F1 rows and `--set` switches.

```powershell
.\Darner-Launcher.cmd                                # double click: the window
.\Darner-Launcher.cmd -Language fr                   # in French (en, fr; default: Windows' language)
.\scripts\launcher.ps1 -Check                        # the PC, the picks, the packs and the command, as text
.\scripts\launcher.ps1 -Snapshot $env:TEMP\shots     # one PNG of each page, then it closes
```

It needs nothing beyond Windows: Windows PowerShell 5.1 (or PowerShell 7) and WPF, which every
Windows 10 and 11 has. The window is drawn at 1180x720 and scales with the screen.

## The pages

| Page | What it shows |
|---|---|
| JEU / GAME | the PLAY button, the last run's world frame rate and what auto-config picked (console, DLSS, frame generation, packs) |
| AUTO-CONFIG | the PC as detected, what was picked and why, and what only the player can change (page file, BIOS, Windows settings, files to fetch) |
| REGLAGES / SETTINGS | console, resolution, DLSS mode, frame generation (2X to 4X, DLSS or FSR), frame cap, preload, closing heavy apps, the packs, extra switches and the exact command |
| STATISTIQUES / STATISTICS | the run logs in `%LOCALAPPDATA%\darner\logs` and, for the selected one, frame rate compared at equal load (menus, light scenes, the world from 5000 draws a frame), hitches over 100 ms a minute, memory and how the run ended |
| SYSTEME / SYSTEM | the game's exe and darner.exe, what the card uses, DLSS / FSR / Agility SDK files with an Install button, the official driver page, darner processes left behind, the shader cache, the version and updates from GitHub, the language |

## How it picks, on any PC

The picks come from `darner rig --keys` (`apps\darner\src\rig.rs`), the same rules the F1 menu uses:
a tier from the card's video memory budget, capped for 16 GB of RAM, laptops and cards older than
RTX 40. `--apply` writes the F1 base rows for that tier. The launcher reads the result as
`name=value` lines and adds what only it can see:

| Read on the PC | Effect |
|---|---|
| NVIDIA RTX 20 or newer and the DLSS files present | DLSS Quality; Series X when the tier allows it |
| No DLSS (AMD, Intel, GTX, files missing) or tier 0-1 | Series S, whose smaller frames DLSS or the native output brings back up |
| RTX 40 or 50 with hardware GPU scheduling on | DLSS frame generation (2X; up to 4X on RTX 50 in SETTINGS) |
| Screen height | 1440p, or 1080p upscaled to 1440p, for Series X |
| Free commit room (RAM + page file) | 8 shader workers at most, 4 under 32 GB free, 2 under 26 GB; a page file to set when the commit limit is under RAM + 32 GB |
| A new darner.exe or graphics driver | one shader preload (`play --preload`) before the game |
| DXR 1.1 (`darner hardware-rt`, else RTX 20+, RX 6000+, Arc) | the HARDWARE ray tracing pill; auto-config keeps the rig's `off` (RT crashed on nearly every card class), a choice in SETTINGS or a named configuration turns it on |
| The game's drive (HDD, SATA, NVMe), RAM speed against its rating, the power plan, Resizable BAR | advice in AUTO-CONFIG |

A darner.exe without `rig --keys` (an older release) gets the same tier rule worked out in the
script, without the F1 base rows.

The F1 menu's saved rows go over `play`'s options (`play.rs` `settings`), so before each start the
launcher writes the rows it chose into `darner-settings.txt` (the file is first copied to
`darner-settings.txt.before-launcher`). The `--set` switches of the packs go over both.

## Packs

Switches measured together, on or off as a whole:

| Pack | Switches | On by default |
|---|---|---|
| Measured gains | `DARNER_POOL_SMALL`, `SWEEP_OFF_THREAD`, `PAGE_COMPACT`, `TEX_PARK_LIVE_ROOM`, `HOST_FLOAT`, `NULL_ZERO`, `KEEP_SHOWN=3`, `ALIAS_DIRECT=0` (+ `FG_UI_RECOMP` with frame generation) | NVIDIA only, where they were measured |
| Video memory | `DARNER_TEXTURE_ROOM_PERCENT` from `darner rig` or from what a run learned | yes |
| RAM and CPU | `DARNER_PIPELINE_WORKERS` as above | yes |
| Anti-stutter | `DARNER_FAST_PUBLISH`, `DUE_INDEX`, `PLACED_FILLS` | yes |
| Ray tracing guard | `DARNER_HW_RT_REFIT_BUILT=1` (gtahub #446: a BLAS refit only from a source already submitted) | no: not measured on our PCs yet; shown only on a card with ray tracing cores |
| Sharper textures | `DARNER_SAMPLE_GRAD=1` (+ `FG_PANEL_UI` goes with `FG_UI_RECOMP` under frame generation) | no: costs GPU time, ticked by hand |

Each pack's switches are looked for in the bytes of the darner.exe in use. A build without one (an
older release, a branch without that change) does not get it: the pack is shown with "not in this
darner.exe" and the switch is left out of the start rather than passed for nothing. Switches that go
into the shader cache key (`HOST_FLOAT`, `SAMPLE_GRAD`, `HW_RT`, ...) also go into the preload key,
so turning one on brings one preload.

Changing any setting turns auto-config off; "Back to auto-config" turns it on again.

## Named configurations

SETTINGS can keep the current settings (profile, packs, extra switches) under a name, for instance
"RT 30" for 1440p DLSS Quality + frame generation 2X + hardware ray tracing at 30 frames
(60 shown) and "Light" for the rig's picks. A name pill applies it (auto-config off); Delete removes
it. They are kept in `launcher.json` with the rest of the state.

```powershell
.\Darner-Launcher.cmd -Config "RT 30"              # the window, that configuration applied
.\scripts\launcher.ps1 -Config "RT 30" -Check      # what that configuration would start, as text
```

An unknown name is said in JEU and in `-Check`, and the last settings stay.

## On any PC, with any build

| What differs | What the launcher does |
|---|---|
| Darner's folder | `DARNER_HOME`, else the folder chosen in F1 (`%LOCALAPPDATA%\darner\folders.txt`), else `%LOCALAPPDATA%\darner`. An old `%LOCALAPPDATA%\victory` is moved there as `darner.exe` does (`renamed.rs`), only when the window first writes something |
| The saves | a folder picked in SYSTEM, else `DARNER_DATA_DIR` set in Windows, else `<Darner folder>\data` when it holds saves, else `%LOCALAPPDATA%\victory\data` when that is still a real folder with saves (not moved at the rename). SYSTEM shows which and why; "Default" forgets the picked one |
| NVIDIA's and AMD's files | also found in this source's `nvidia-sdk\Streamline\bin\x64` and `amd-sdk\FidelityFX\bin` (`scripts\get-*.ps1` put them there); darner.exe does not look there by itself, so the start passes `DARNER_STREAMLINE_DIR` / `DARNER_FIDELITYFX_DIR` |
| Where the game is | as under Files; without any, the fixed drives are searched two folders deep (and `Content\` as Xbox app installs have it) for `game_scarlett_master.exe`, 6 s at most, once |
| The build | switches per build as above; the RT pill and the preload key follow it |
| The logs | `darner-*`, `victory-*` and `bench-*` logs, colour codes removed (`play-nvidia.ps1` writes them in colour) |

With "Frame CSV" ticked (SETTINGS), each start also writes `logs\bench-launcher-<time>.csv`
(`DARNER_BENCH_CSV`, when the build has it) for A/B comparisons.

## What a run teaches it

When no darner.exe of the start is left, the launcher reads the run's log and adjusts the next
start. AUTO-CONFIG lists what was learned, and "Forget learned changes" clears it.

| In the log | Next start |
|---|---|
| A crash with out-of-memory errors or under 2 GB of commit left | 2 shader workers |
| Textures over 92 % of the card's budget | texture room 76 %, then 4 points less each time (not under 64) |
| More than 6 hitches over 100 ms a minute in the world without a preload | a shader preload |

## NVIDIA's, AMD's and Microsoft's files

Some players have neither DLSS's nor FSR's DLLs (no driver installs them for darner.exe). The
launcher installs them itself, only from each maker's own source and checked as `darner get-dlss`,
`get-fsr` and `get-d3d12` check them (the same scripts in `scripts\`, into the same folders): NVIDIA
Streamline from `github.com/NVIDIA-RTX/Streamline` (NVIDIA's signature), AMD FidelityFX from
`github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK` (SHA-256), Microsoft's D3D12 runtime from
nuget.org's `microsoft.direct3d.d3d12` (SHA-256 and Microsoft's signature). Nothing else is
downloaded: MFG Unlocker (someone else's mod) stays with the F1 menu, and graphics drivers are
only a link, "Official driver", to NVIDIA's, AMD's or Intel's own page.

What is offered follows what darner.exe does with the card (`apps\darner\src\play.rs`):

| Card | DLSS files | FSR files |
|---|---|---|
| RTX 40 / 50, RTX Ada / Blackwell | used (DLSS, DLSS frame generation) | not used |
| RTX 20 / 30, Quadro RTX, RTX A | used (DLSS) | used (FSR 3 frame generation over DLSS) |
| Radeon RX 6000 / 7000 / 9000, Radeon 8xxM / 80xxS | - | used (FSR upscaler and frame generation) |
| Older Radeon, GeForce GTX, Intel, other | - | only once FSR 4 is picked by hand |

Windows 10 needs the D3D12 runtime with any card. SYSTEM lists them with an Install button,
AUTO-CONFIG has one on each missing file, and PLAY asks first when the card would use a missing
one (No: played without, not asked again). One install at a time, hidden, with its progress in
SYSTEM and its output in `logs\install-<id>.log`; it counts as done only once the files are where
darner.exe looks. `scripts\tests\launcher.Tests.ps1` checks the table for 20 card names.

## NVIDIA's shader heap

On an NVIDIA card the driver gives each process a shader heap of 512 MiB. This game fills it after
some 2,000 pipelines, and the device is then lost (0x887A0005, with no page fault and no kernel
event), usually a few minutes in. `darner nv-profile` (apps\darner\src\nvprofile.rs) sets the heap
to 1 or 2 GiB in a driver profile of darner.exe's own; it stopped those losses on every PC that
reported back (an RTX 4080 SUPER went from 1.9 min to 68 min without a loss at 2048 MiB).

The launcher asks `darner nv-profile --status` (no administrator needed) and shows the heap in
AUTO-CONFIG. Below 1 GiB, the list of what only the player can do gets a line with a **Fix
(administrator)** button: Windows asks for consent, and `darner nv-profile --mb 2048` runs
(`--mb 1024` on a card of 8 GB or less, as larp's README advises). Nothing else is changed, and `darner nv-profile --remove` takes the profile away. A darner.exe without the
command, or a card from another maker, shows no line.

## Updates from GitHub

At each start the launcher asks GitHub's API for the newest commit of
`github.com/freezouille/Darner-fix` (branch `main`), hidden, once. When it is newer than this folder, it
updates the folder like an install (progress in SYSTEM, PLAY waits for it): `scripts\update.ps1` downloads
the zip of that exact commit from GitHub over HTTPS and copies the files that changed, then rebuilds
darner.exe when its source changed (`apps\`, `crates\`, `Cargo.*`, `locales\*.json`) and the folder has a
build: the newest of `target\release` and `target\fast`, with `cargo build --release --locked -p darner` or
`cargo build --locked --profile fast -p darner`. A new launcher script or texts: the window starts again from
them. JEU then says which commit it is; SYSTEM shows the version, "Update at each start" (on by default) and
"Update now". Offline, nothing is said and the next start asks again.

A folder without a build of its own (a player without Rust) gets darner.exe the same way: at each push that
changes what darner.exe is built from, GitHub Actions builds it (`.github\workflows\darner-exe.yml`) and
publishes it as the release `latest-main` or `latest-beta` (assets `darner.exe` and `build.json`: the commit
and the exe's SHA-256). The update downloads it when it is not the darner.exe already beside the launcher,
checks the SHA-256, keeps a darner.exe that was there before in `update-backup`, and puts it at
`<folder>\darner.exe`, the one the launcher takes when there is no build. While the game runs, the exe is
replaced at the next update. The "Get it" button of SYSTEM starts that update.

**Beta version** (SYSTEM): the box switches the channel to the branch `beta` (the rebar host and the newest
fixes, less tested; it can crash after 15 to 20 minutes) and updates the folder to it; unticked, back to `main`.
Before the first switch the saves (the folder the start uses) are copied to `%LOCALAPPDATA%\darner\save-backup\`.
On beta the "Beta fixes" pack (`DARNER_HW_RT_INPLACE_BARRIERS=full`, `DARNER_REBAR_POOLS=0`) is ticked by default.

- Only files of the repository are written or removed (removed: those the previous update wrote that the
  new commit no longer has). `target\`, `darner.toml`, your own files are never touched.
- A file changed on this PC since the last update (before the first one: any file that differs from the
  commit) is copied to `%LOCALAPPDATA%\darner\update-backup\<time>\` before it is replaced or removed; JEU
  says how many and where.
- Copied files are dated at the update, not at the commit, so cargo and the stale-build check see them.
- A git clone is left to git (`git pull`). A folder you develop in without git: untick "Update at each
  start", or each start brings it back to GitHub's `main` (your changes go to `update-backup`).
- A failed rebuild leaves the previous darner.exe; the next start tries the build again.

```powershell
.\scripts\update.ps1            # update this folder now
.\scripts\update.ps1 -Check     # exit 0: up to date, 2: something new, 1: could not ask
```

`scripts\tests\update.Tests.ps1` checks the copy (what is kept aside, removed, left alone, re-dated).

## Files

| File | |
|---|---|
| `<Darner folder>\launcher.json` | the window's state: paths, auto or manual, the profile, packs, named configurations, the saves folder, what was learned, the last run |
| `.darner-update.json` (this folder, git-ignored) | what the last update installed: commit, date, message, each file's SHA-256, whether darner.exe was rebuilt |
| `locales\launcher\*.json` | the texts; `en.json` is the fallback for a missing key. Add a language by copying it, with its own `tag`, `name`, `aliases` and `culture` |

The game is looked for in the state, `DARNER_GAME_DIR`, `rig-launcher.json` (the rig launcher's)
and `game_dir` in `darner.toml`.

darner.exe is the build of the source the launcher sits in: the newest of `target\release` and
`target\fast` (`CARGO_TARGET_DIR` when set; `target\diag` only when it is the only one), looked
for again at each start, so a rebuild made while the window is open is what PLAY runs. SYSTEM and
AUTO-CONFIG say which build it is and when it was made, and warn when a `.rs`, `Cargo.toml`,
`Cargo.lock` or `locales\*.json` file is newer than it (rebuild with
`cargo build --release --locked -p darner`). Only without any build of this source does it take a
`darner.exe` in this folder, beside the game or the rig launcher's. One picked by hand in SYSTEM is
kept until "Use this source's build".

`-Snapshot` refuses a folder inside this repository (screenshots of the title's pages must never
be committed, `docs/asset-policy.md`).

## Tested

On one PC: AMD Radeon RX 6600 8 GB, Ryzen 7 5800X3D, 32 GB, 1920x1080 at 200 Hz, Windows 11 build
26200, with `target\fast\darner.exe`. `-Check` and `-Snapshot` in English and French; the window
driven through UI Automation (every page, APPLY, a manual change and back, PLAY with a stand-in exe:
the start, the preload, the end of the run and its log were seen). Installing: the confirmation
(it stays open until answered, with a real mouse click) and a failed download (network cut) seen
through the window, then a real FSR install from the window. Updating: `update.ps1` against
github.com/freezouille/Darner-fix (556 files in about 4 s, a change kept aside, a rebuild with a stand-in
cargo, a git clone refused) and, in a copy of the folder, the window updating itself at the start and
starting again after its script changed. Not tested: a real game run through the window, a real cargo
rebuild after an update, NVIDIA cards, frame generation.

On a second PC: NVIDIA RTX 4080 16 GB (driver 621.40), Core i7-13700, 32 GB, 2560x1440 at 170 Hz,
Windows 11 build 26300, with `target\release\darner.exe` built from this source and the DLSS files
in `nvidia-sdk\`. `-Check` (6 s; tier 3, DXR 1.1, DLSS found in `nvidia-sdk\`, the game found on
`E:` by the search in 0.3 s; a named configuration with hardware ray tracing; the packs' switches
checked against that build), `-Snapshot` in English and French, Pester (`launcher.Tests.ps1` 32,
`update.Tests.ps1` 3), and PLAY through UI Automation with a stand-in exe holding only some switch
names: the arguments it received (`--fps 30 --framegen 2`, the packs' `--set`, the CSV),
`DARNER_DATA_DIR` and `DARNER_STREAMLINE_DIR`, the F1 rows written (`DARNER_MENU_RT=hardware`), the
end of the run read from its log. Not tested there: a real game run through the window.
