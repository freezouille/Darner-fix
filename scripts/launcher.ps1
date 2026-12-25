# Darner launcher: a window over `darner.exe play` that works out the settings for the PC it runs on.
#
#   .\Darner-Launcher.cmd                         double click: the window
#   .\scripts\launcher.ps1 -Check                 the PC, the settings, the packs and the command, as text
#   .\scripts\launcher.ps1 -Language fr           the window in French (auto: Windows' language)
#   .\scripts\launcher.ps1 -Snapshot D:\shots     one PNG of each page, then it closes (outside this repository)
#   .\Darner-Launcher.cmd -Config "RT 30 fps"     starts on a configuration saved in REGLAGES (with -Check: its command)
#
# Tabs: JEU (play), AUTO-CONFIG (the PC as detected, what was picked and why, what only the player can do),
# REGLAGES (console, DLSS, frame generation, packs of switches, the command), STATISTIQUES (the runs' logs,
# compared at equal load), SYSTEME (paths, NVIDIA/AMD/Microsoft files, processes left behind, language).
#
# What it picks comes from `darner rig --keys` (crates\darner-gpu\src\rig.rs: tier by the card's video memory
# budget, caps for RAM, laptops and older cards), so the window and the F1 menu agree. A darner.exe without
# `--keys` (an older release) gets the same rules worked out here, without writing the F1 base rows.
# The F1 menu's saved rows go over darner.exe's options (play.rs `settings`), so the launcher writes the rows it
# chose into darner-settings.txt before each start; --set switches go over both.
# docs\launcher.md has the why of each part. Windows PowerShell 5.1 or PowerShell 7. ASCII only (5.1 reads
# files without a BOM as ANSI); the texts are in locales\launcher\*.json.
[CmdletBinding()]
param(
    [string]$Language,
    [switch]$Check,
    [string]$Snapshot,
    [string]$Config,
    [switch]$Test
)
$ErrorActionPreference = 'Continue'
$repo = Split-Path $PSScriptRoot -Parent

# A KEY=value file as a table (the last of a key wins).
function Read-KeyFile([string]$path) {
    $h = @{}
    if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
        try { foreach ($l in [IO.File]::ReadAllLines($path)) { if ($l -match '^\s*([A-Za-z0-9_]+)\s*=(.*)$') { $h[$Matches[1]] = $Matches[2].Trim() } } } catch { }
    }
    $h
}

# The Darner folder as darner.exe will use it: DARNER_HOME set in Windows, else the one picked in F1 (TOOLS, DARNER
# FOLDER: %LOCALAPPDATA%\darner\folders.txt, darner-core folders.rs), else %LOCALAPPDATA%\darner. The same for the
# shader cache (DARNER_CACHE_DIR, else <Darner folder>\cache).
$defaultHome = Join-Path $env:LOCALAPPDATA 'darner'
$pickedFolders = Read-KeyFile (Join-Path $defaultHome 'folders.txt')
$vhome = if ($env:DARNER_HOME) { $env:DARNER_HOME } elseif ($pickedFolders['DARNER_HOME']) { $pickedFolders['DARNER_HOME'] } else { $defaultHome }
$cacheDir = if ($env:DARNER_CACHE_DIR) { $env:DARNER_CACHE_DIR } elseif ($pickedFolders['DARNER_CACHE_DIR']) { $pickedFolders['DARNER_CACHE_DIR'] } else { Join-Path $vhome 'cache' }
# darner.exe (apps/darner/src/mods.rs load_mods) loads .dll/.asi mods from %LOCALAPPDATA%\darner\mods
# (and beside darner.exe), ignoring DARNER_HOME / folders.txt. Keep all mod installs and toggles aligned.
function Get-DarnerModsDir([string]$defaultHomeDir, [string]$vhomeDir) {
    if ($defaultHomeDir) { return (Join-Path $defaultHomeDir 'mods') }
    if ($vhomeDir) { return (Join-Path $vhomeDir 'mods') }
    ''
}
$modsHome = Get-DarnerModsDir $defaultHome $vhome
# DARNER_DATA_DIR as Windows gave it to this window, before a start sets it (Get-DataDir).
$script:EnvDataDir = $env:DARNER_DATA_DIR
$script:EnvControlsIni = $env:DARNER_CONTROLS_INI
$stateFile = Join-Path $vhome 'launcher.json'
$settingsFile = Join-Path $vhome 'darner-settings.txt'
$logsDir = Join-Path $vhome 'logs'
$updateFile = Join-Path $repo '.darner-update.json'
$launchedAt = Get-Date
$inv =[Globalization.CultureInfo]::InvariantCulture
# Commit room the title and the layer want (play-rig.ps1: one E_OUTOFMEMORY run on a 32 GB PC, 2026-11-28).
$CommitComfortGB = 32
$CommitTightGB = 26
# Draws a frame from which a frame is the world, not a menu or a loading screen (the statistics compare these).
$WorldDraws = 5000

# WPF needs a single-threaded apartment; Windows PowerShell 5.1 started without -STA is not one.
if (-not $Check -and -not $Test -and [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $again = @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Language) { $again += @('-Language', $Language) }
    if ($Snapshot) { $again += @('-Snapshot', "`"$Snapshot`"") }
    if ($Config) { $again += @('-Config', "`"$Config`"") }
    Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $again
    return
}

# ---------------------------------------------------------------------------------------------------------------
# Texts
# ---------------------------------------------------------------------------------------------------------------
function Read-Catalog([string]$path) {
    try { Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { $null }
}

function Import-Messages([string]$asked) {
    $dir = Join-Path $repo 'locales\launcher'
    $cats = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { Read-Catalog $_.FullName } | Where-Object { $_ })
    $english = $cats | Where-Object { $_.tag -eq 'en' } | Select-Object -First 1
    $tag = $asked
    if (-not $tag -or $tag -eq 'auto') { $tag = $env:DARNER_MENU_LANGUAGE }
    if (-not $tag -or $tag -in 'auto', 'system') { $tag = [Globalization.CultureInfo]::CurrentUICulture.Name }
    $tag = ($tag.Trim() -split '[.@]', 2)[0].Replace('_', '-')
    $selected = $null
    while ($tag) {
        $selected = $cats | Where-Object { $_.tag -eq $tag -or $tag -in @($_.aliases) } | Select-Object -First 1
        if ($selected -or -not $tag.Contains('-')) { break }
        $tag = $tag.Substring(0, $tag.LastIndexOf('-'))
    }
    if (-not $selected) { $selected = $english }
    $m = @{}
    foreach ($c in @($english, $selected)) {
        if ($c) { foreach ($p in $c.messages.PSObject.Properties) { $m[$p.Name] = [string]$p.Value } }
    }
    $script:Msg = $m
    $script:Catalogs = $cats
    $script:LangTag = if ($selected) { [string]$selected.tag } else { 'en' }
    $name = if ($selected -and $selected.culture) { [string]$selected.culture } else { 'en-US' }
    $script:Culture = try { [Globalization.CultureInfo]::GetCultureInfo($name) } catch { $inv }
}

# A text by key, with {0} {1} filled in this language's number format.
function T([string]$key) {
    $s = if ($script:Msg -and $script:Msg.ContainsKey($key)) { $script:Msg[$key] } else { $key }
    if ($args.Count) { try { $s = [string]::Format($script:Culture, $s, [object[]]$args) } catch { } }
    $s
}

# ---------------------------------------------------------------------------------------------------------------
# State (%LOCALAPPDATA%\darner\launcher.json)
# ---------------------------------------------------------------------------------------------------------------
function ConvertTo-Hash($o) {
    if ($null -eq $o) { return $null }
    if ($o -is [Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = ConvertTo-Hash $p.Value }
        return $h
    }
    if ($o -is [array]) { return , @($o | ForEach-Object { ConvertTo-Hash $_ }) }
    $o
}

function Read-JsonFile([string]$path) {
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try { return ConvertTo-Hash (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { }
    }
    $null
}

function Import-State {
    $s = Read-JsonFile $stateFile
    # A folder picked in F1 that darner.exe has not moved into yet (folders.rs MOVE_HOME_FROM, until its next start):
    # the state is still in the old one. Saved here, the new folder gets it; the move never writes over a file.
    $from = [string]$pickedFolders['MOVE_HOME_FROM']
    if (-not ($s -is [hashtable]) -and -not $env:DARNER_HOME -and $from) { $s = Read-JsonFile (Join-Path $from 'launcher.json') }
    if (-not ($s -is [hashtable])) { $s = @{} }
    $defaults = @{ auto = $true; autoOnLaunch = $true; preloadAuto = $true; closeApps = $false; extra = ''; language = 'auto'; autoUpdate = $true; csv = $false; channel = 'main'; themeScene = 0; audioMuted = $false; audioVolume = 30; musicTrack = ''; newsSeenAt = ''; discordRpc = $true; galleryDir = ''; tourDone = $false; fullscreen = $false; savedModPreset = @(); activeEngine = 'darner-liquid'; streamerMode = $false }
    foreach ($k in $defaults.Keys) { if (-not $s.ContainsKey($k)) { $s[$k] = $defaults[$k] } }
    foreach ($k in 'packs', 'adjust', 'installSkip', 'configs') { if (-not ($s[$k] -is [hashtable])) { $s[$k] = @{} } }
    $script:State = $s
}

# The update channel: main (stable), or beta (SYSTEME, "Beta version": the newest fixes, less tested; github.com
# branch beta). Anything else in launcher.json counts as main.
function Get-Channel { if ([string]$script:State.channel -eq 'beta') { 'beta' } else { 'main' } }

# The Darner folder is made on the first write, not before: while %LOCALAPPDATA%\darner does not exist, darner.exe
# moves a %LOCALAPPDATA%\victory from before the rename there (darner-core renamed.rs move_home: renamed, the old
# name left as a junction; when it cannot be moved, the new name is the junction). Made empty here first, it would
# keep the old folder, its saves and settings, out of every later start; so the same move is done here.
function Initialize-Home {
    if (Test-Path -LiteralPath $vhome) { return }
    $old = Join-Path $env:LOCALAPPDATA 'victory'
    if ($vhome -eq $defaultHome -and (Test-Path -LiteralPath $old -PathType Container)) {
        try {
            [IO.Directory]::Move($old, $vhome)
            & cmd.exe /c mklink /J "$old" "$vhome" 2>&1 | Out-Null
        } catch {
            & cmd.exe /c mklink /J "$vhome" "$old" 2>&1 | Out-Null
        }
        if (Test-Path -LiteralPath $vhome) { return }
    }
    New-Item -ItemType Directory -Force $vhome | Out-Null
}

function Save-State {
    try { Initialize-Home; $script:State | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $stateFile -Encoding UTF8 } catch { }
}

# Named configurations (REGLAGES, -Config): the profile, the packs and the extra switches, saved together so a player
# can keep several (a stable one, one with hardware ray tracing, one capped at 30 fps for frame generation...) and go
# from one to another. Applying one is a change made by hand: auto-config steps aside.
function Get-BuiltinPresets {
    # Named profiles for low/mid GPUs (6 GB laptop #1, 8 GB / 16 GB RAM #369, 10-12 GB RDNA2/RTX).
    # Lives inside this function because launcher.Tests.ps1 AST-loads functions without top-level vars.
    [ordered]@{
        'low-6gb' = @{
            profile = @{ console = 'series-s'; res = '1080to1440'; dlss = 'performance'; fg = 0; fgType = 'auto'; fps = 30; rt = 'off' }
            packs = @{ measured = $true; vram = $true; ramcpu = $true; stutter = $true; fidelity = $false }
            extra = 'DARNER_TEXTURE_QUALITY=medium DARNER_TEX_PARK=1 DARNER_TEX_PARK_CARD_MB=2600 DARNER_TEX_PARK_LESS_MB=0 DARNER_TEX_PARK_PHYS_FLOOR_MB=1536 DARNER_TEX_PARK_COMMIT_FLOOR_MB=2560 DARNER_TEXTURE_ROOM_PERCENT=70 DARNER_TEX_COMPACT=1 DARNER_WINDOW_KB=1024 DARNER_WINDOW_TAILS=1 DARNER_KEEP_SHOWN=2 DARNER_PIPELINE_WORKERS=2'
        }
        'eco-8gb' = @{
            profile = @{ console = 'series-s'; res = '1080to1440'; dlss = 'performance'; fg = 2; fgType = 'auto'; fps = 60; rt = 'off' }
            packs = @{ measured = $true; vram = $true; ramcpu = $true; stutter = $true; fidelity = $false }
            extra = 'DARNER_TEXTURE_QUALITY=half DARNER_TEX_PARK=1 DARNER_TEX_PARK_CARD_MB=3400 DARNER_TEX_PARK_LESS_MB=0 DARNER_TEX_PARK_PHYS_FLOOR_MB=1536 DARNER_TEX_PARK_COMMIT_FLOOR_MB=2560 DARNER_TEXTURE_ROOM_PERCENT=70 DARNER_TEX_COMPACT=1 DARNER_WINDOW_KB=1024 DARNER_WINDOW_TAILS=1 DARNER_KEEP_SHOWN=2 DARNER_PIPELINE_WORKERS=2'
        }
        'mid-10gb' = @{
            profile = @{ console = 'series-s'; res = '1080to1440'; dlss = 'quality'; fg = 2; fgType = 'auto'; fps = 1000; rt = 'off' }
            packs = @{ measured = $true; vram = $true; ramcpu = $true; stutter = $true; fidelity = $false }
            extra = 'DARNER_TEXTURE_QUALITY=full DARNER_TEX_PARK=1 DARNER_TEX_COMPACT=1 DARNER_TEXTURE_ROOM_PERCENT=80 DARNER_KEEP_SHOWN=3 DARNER_PIPELINE_WORKERS=6'
        }
        'ddr4-1080p-sx' = @{
            profile = @{ console = 'series-x'; res = '1080'; dlss = 'balanced'; fg = 2; fgType = 'auto'; fps = 30; rt = 'off' }
            packs = @{ measured = $true; vram = $true; ramcpu = $true; stutter = $true; clean_sky = $true; fg_streamline = $true; rebar_upload = $true; nv_telemetry = $true; qol_start = $false; rr = $false; sharpener = $false; fidelity = $false }
            extra = 'DARNER_PIPELINE_WAIT_MS=8 DARNER_PRELOAD_THREADS=4 DARNER_DS_HAPTICS=0'
        }
        'rtx4080-1440-rt' = @{
            profile = @{ console = 'series-x'; res = '1440'; dlss = 'quality'; fg = 2; fgType = 'dlss'; fps = 60; rt = 'hardware' }
            packs = @{ measured = $true; vram = $true; ramcpu = $true; stutter = $true; clean_sky = $true; fg_streamline = $true; rebar_upload = $true; nv_telemetry = $true; qol_start = $false; rr = $false; sharpener = $false; fidelity = $false }
            extra = ''
        }
    }
}

function Save-NamedConfig([string]$name, $profile, $packs, [string]$extra) {
    $name = ([string]$name).Trim()
    if (-not $name) { return $false }
    $p = @{}; foreach ($k in $profile.Keys) { $p[$k] = $profile[$k] }
    $k2 = @{}; foreach ($pk in $packs) { $k2[$pk.Id] = [bool]$pk.On }
    $script:State.configs[$name] = @{ profile = $p; packs = $k2; extra = $extra; saved = (Get-Date).ToString('o', $inv) }
    $script:State.config = $name
    $true
}

function Use-NamedConfig([string]$name) {
    $c = $script:State.configs[$name]
    if (-not ($c -is [hashtable])) { $c = (Get-BuiltinPresets)[$name] }
    if (-not ($c -is [hashtable])) { return $false }
    $script:State.auto = $false
    $script:State.profile = @{}
    if ($c.profile -is [hashtable]) { foreach ($k in $c.profile.Keys) { $script:State.profile[$k] = $c.profile[$k] } }
    $script:State.packs = @{}
    if ($c.packs -is [hashtable]) { foreach ($k in $c.packs.Keys) { $script:State.packs[$k] = [bool]$c.packs[$k] } }
    $script:State.extra = [string]$c.extra
    $script:State.config = $name
    $true
}

function Remove-NamedConfig([string]$name) {
    if (-not $script:State.configs.ContainsKey($name)) { return $false }
    $script:State.configs.Remove($name)
    if ($script:State.config -eq $name) { $script:State.config = $null }
    $true
}

# ---------------------------------------------------------------------------------------------------------------
# The title and darner.exe
# ---------------------------------------------------------------------------------------------------------------
function Resolve-GameExe([string]$c) {
    if (-not $c) { return $null }
    $c = $c.Trim('"', ' ')
    if (Test-Path -LiteralPath $c -PathType Container) { $c = Join-Path $c 'game_scarlett_master.exe' }
    if (Test-Path -LiteralPath $c -PathType Leaf) { return (Resolve-Path -LiteralPath $c).Path }
    $null
}

function Find-Game {
    $old = Read-JsonFile (Join-Path $vhome 'rig-launcher.json')
    $c = @($script:State.exe)
    if ($env:DARNER_GAME_DIR) { $c += $env:DARNER_GAME_DIR }
    if ($old) { $c += $old.exe }
    $toml = Join-Path $repo 'darner.toml'
    if ((Test-Path -LiteralPath $toml) -and ((Get-Content -LiteralPath $toml -Raw) -match "(?m)^\s*game_dir\s*=\s*['""]([^'""]+)['""]")) { $c += $Matches[1] }
    foreach ($x in $c) { $g = Resolve-GameExe $x; if ($g) { return $g } }
    if (-not $script:GameSearched) {
        $script:GameSearched = $true
        $g = Search-Game
        if ($g) { $script:State.exe = $g; return $g }
    }
    $null
}

# Nothing said where the game is: a look on each fixed drive, two folders deep (E:\GTA6, D:\Games\GTA6) and in the
# Xbox app's XboxGames\<name>\Content, at most a few seconds. What it finds is kept in the state.
function Search-Game {
    $exe = 'game_scarlett_master.exe'
    $until = (Get-Date).AddSeconds(6)
    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object { $_.RootDirectory.FullName })
    foreach ($root in $drives) {
        $dirs = New-Object Collections.Generic.List[string]
        $dirs.Add($root)
        try { foreach ($d in [IO.Directory]::EnumerateDirectories($root)) { $dirs.Add($d) } } catch { }
        foreach ($d in @($dirs)) {
            if ($d -eq $root -or $d -match '\\(Windows|ProgramData|\$Recycle\.Bin|System Volume Information|Recovery|PerfLogs)$') { continue }
            try { foreach ($e in [IO.Directory]::EnumerateDirectories($d)) { $dirs.Add($e) } } catch { }
            if ((Get-Date) -gt $until) { break }
        }
        foreach ($d in $dirs) {
            foreach ($f in @((Join-Path $d $exe), (Join-Path $d "Content\$exe"))) {
                if ([IO.File]::Exists($f)) { return $f }
            }
        }
        if ((Get-Date) -gt $until) { break }
    }
    $null
}

# darner.exe as cargo built it from this source (the folder this launcher is in): the newest of the release and
# fast profiles, so a rebuild is what the next start runs. diag only when it is the only one: its logging costs
# frame time.
function Get-SourceBuilds {
    $target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { 'target' }
    if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $repo $target }
    $found = @(foreach ($prof in 'release', 'fast') {
        $f = Join-Path $target "$prof\darner.exe"
        if (Test-Path -LiteralPath $f -PathType Leaf) { Get-Item -LiteralPath $f }
    })
    if (-not $found.Count) {
        $f = Join-Path $target 'diag\darner.exe'
        if (Test-Path -LiteralPath $f -PathType Leaf) { $found = @(Get-Item -LiteralPath $f) }
    }
    @($found | Sort-Object LastWriteTime -Descending)
}

# This source's build, unless the player picked another darner.exe in SYSTEME. Only without any build of this
# source: a darner.exe in this folder (a release unpacked here), beside the game, or the rig launcher's.
function Find-Darner([string]$game) {
    $repoExe = Join-Path $repo 'darner.exe'
    $picked = [string]$script:State.darner
    if ($script:State.darnerManual -and $picked -and (Test-Path -LiteralPath $picked -PathType Leaf)) {
        $pickedPath = (Resolve-Path -LiteralPath $picked).Path
        # Auto-heal stale manual path (e.g. old play-mode Darner-fix-main exe) when the launcher folder holds a modern run-mode release exe (48 MB or 315 MB).
        if ((Test-Path -LiteralPath $repoExe -PathType Leaf) -and $pickedPath -ne (Resolve-Path -LiteralPath $repoExe).Path) {
            if ((Get-DarnerCliMode $pickedPath) -eq 'play' -and (Get-DarnerCliMode $repoExe) -eq 'run') {
                $script:State.darnerManual = $false
                $script:State.darner = $null
                return (Resolve-Path -LiteralPath $repoExe).Path
            }
        }
        return $pickedPath
    }
    $builds = @(Get-SourceBuilds)
    if ($builds.Count) { return $builds[0].FullName }
    $old = Read-JsonFile (Join-Path $vhome 'rig-launcher.json')
    $c = @($repoExe)
    if ($game) { $c += (Join-Path (Split-Path $game -Parent) 'darner.exe') }
    if ($old) { $c += $old.darner }
    foreach ($x in $c) { if ($x -and (Test-Path -LiteralPath $x -PathType Leaf)) { return (Resolve-Path -LiteralPath $x).Path } }
    $null
}

# The newest change to what darner.exe is built from (its Rust, the manifests, the menu texts build.rs embeds).
function Get-SourceTime {
    if ($script:SourceScan -and $script:SourceScan.At -gt (Get-Date).AddSeconds(-15)) { return $script:SourceScan.Time }
    $newest = [datetime]::MinValue
    $files = New-Object Collections.Generic.List[string]
    foreach ($d in 'apps', 'crates') {
        $dir = Join-Path $repo $d
        if (Test-Path -LiteralPath $dir) {
            try { foreach ($f in [IO.Directory]::EnumerateFiles($dir, '*', 'AllDirectories')) { if ($f -match '\.(rs|toml)$' -and $f -notmatch '\\(tests|benches)\\') { $files.Add($f) } } } catch { }
        }
    }
    foreach ($f in 'Cargo.toml', 'Cargo.lock') { $files.Add((Join-Path $repo $f)) }
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $repo 'locales') -Filter '*.json' -File -ErrorAction SilentlyContinue)) { $files.Add($f.FullName) }
    foreach ($f in $files) { try { $t = [IO.File]::GetLastWriteTime($f); if ($t -gt $newest) { $newest = $t } } catch { } }
    $script:SourceScan = @{ At = Get-Date; Time = $newest }
    $newest
}

# Where the darner.exe in use comes from: Kind source (Profile: release, fast, diag), manual or other; Stale when
# this source changed after it was built.
function Get-DarnerOrigin([string]$darner) {
    if (-not $darner -or -not (Test-Path -LiteralPath $darner -PathType Leaf)) { return $null }
    $item = Get-Item -LiteralPath $darner
    $src = @(Get-SourceBuilds | Where-Object { $_.FullName -eq $item.FullName })
    $kind = if ($src.Count) { 'source' } elseif ($script:State.darnerManual) { 'manual' } else { 'other' }
    $prof = if ($src.Count) { Split-Path (Split-Path $item.FullName -Parent) -Leaf } else { '' }
    [pscustomobject]@{ Kind = $kind; Profile = $prof; Built = $item.LastWriteTime; Stale = ($kind -eq 'source' -and (Get-SourceTime) -gt $item.LastWriteTime.AddSeconds(5)) }
}

# A darner.exe the player downloaded but left where the browser put it: the release's file is called
# darner.exe (20 MB), so it lands in Downloads. Never taken by itself (a file from a lure repo would be taken
# too): SYSTEME shows the path and the player presses the button.
function Get-DarnerNearby {
    $dirs = New-Object Collections.Generic.List[string]
    foreach ($n in 'UserProfile', 'Desktop', 'MyDocuments') { $d = [Environment]::GetFolderPath($n); if ($d) { $dirs.Add($d) } }
    $dl = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
    foreach ($d in @($dl, (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'))) { if ($d) { $dirs.Add([Environment]::ExpandEnvironmentVariables($d)) } }
    $seen = @{}
    foreach ($d in $dirs) {
        $f = Join-Path $d 'darner.exe'
        if ($seen[$f.ToLowerInvariant()]) { continue }
        $seen[$f.ToLowerInvariant()] = $true
        if (Test-Path -LiteralPath $f -PathType Leaf) { return (Get-Item -LiteralPath $f).FullName }
    }
    $null
}

# What to tell a player with no darner.exe: where to get it, or where the one already on this PC is.
function Get-NoDarnerText {
    $n = Get-DarnerNearby
    if ($n) { T 'home.status_nodarner_nearby' $n } else { T 'home.status_nodarner' }
}

function Format-DarnerOrigin($o) {
    if (-not $o) { return T 'sys.no_darner' }
    $s = switch ($o.Kind) { 'source' { T 'build.source' $o.Profile $o.Built } 'manual' { T 'build.manual' $o.Built } default { T 'build.other' $o.Built } }
    if ($o.Stale) { $s += ' ' + (T 'build.stale') }
    $s
}

# ---------------------------------------------------------------------------------------------------------------
# The PC
# ---------------------------------------------------------------------------------------------------------------
# `darner rig --keys`: the layer's own detection and picks, name=value a line. $mode: '' (look only), 'write'
# (the picks as base settings, once) or 'apply' (auto-detect again over every row).
function Get-RigKeys([string]$darner, [string]$mode) {
    if (-not $darner) { return $null }
    if ((Get-DarnerCliMode $darner) -eq 'run') { return $null }
    $a = @('rig', '--keys')
    if ($mode) { $a += "--$mode" }
    try { $out = & $darner @a 2>$null } catch { return $null }
    if ($LASTEXITCODE -ne 0) { return $null }
    $r = @{ Keys = @{}; Why = New-Object Collections.Generic.List[string]; Notes = New-Object Collections.Generic.List[string]
        Set = [ordered]@{}; Origin = @{}; Start = [ordered]@{}; StartWhy = @{}; Changed = [ordered]@{}; Kept = New-Object Collections.Generic.List[string] }
    foreach ($line in $out) {
        if ($line -notmatch '^([^=]+)=(.*)$') { continue }
        $n = $Matches[1]; $v = $Matches[2]
        if ($n -eq 'why') { $r.Why.Add($v) }
        elseif ($n -eq 'note') { $r.Notes.Add($v) }
        elseif ($n -eq 'kept') { $r.Kept.Add($v) }
        elseif ($n -like 'set.*') { $r.Set[$n.Substring(4)] = $v }
        elseif ($n -like 'origin.*') { $r.Origin[$n.Substring(7)] = $v }
        elseif ($n -like 'start.why.*') { $r.StartWhy[$n.Substring(10)] = $v }
        elseif ($n -like 'start.*') { $r.Start[$n.Substring(6)] = $v }
        elseif ($n -like 'changed.*') { $r.Changed[$n.Substring(8)] = $v }
        else { $r.Keys[$n] = $v }
    }
    if (-not $r.Keys.ContainsKey('tier')) { return $null }
    $r
}

function Get-IntOr($v, [int]$or) { $n = 0; if ([int]::TryParse("$v", [ref]$n)) { $n } else { $or } }

function Get-VendorFromPciId([string]$pnpId) {
    if ($pnpId -match '(?i)VEN_10DE') { return 'NVIDIA' }
    if ($pnpId -match '(?i)VEN_1002') { return 'AMD' }
    if ($pnpId -match '(?i)VEN_8086') { return 'Intel' }
    ''
}

function Get-RtxGeneration([string]$name, [string]$pnpId = '') {
    $n = ' ' + ($name -creplace '[^A-Za-z0-9]+', ' ').ToUpperInvariant() + ' '
    if ($n -cmatch ' RTX') {
        if ($n -cmatch ' BLACKWELL | RTX\S* PRO ') { return 50 }
        if ($n -cmatch ' ADA ') { return 40 }
        if ($n -cmatch ' RTX\S* A[0-9]') { return 30 }
        if ($n -cmatch 'RTX ?(?:TM )?(?:R )?([0-9]{2})[0-9]{2}(?![0-9])') {
            if ($n.Contains(' QUADRO ')) { return 20 }
            return [int]$Matches[1]
        }
    }
    if (-not $pnpId -or $pnpId -notmatch '(?i)VEN_10DE&DEV_([0-9A-F]{4})' -or $n -cmatch ' GTX | GT ') { return 0 }
    $dev = [Convert]::ToInt32($Matches[1], 16)
    if (($dev -ge 0x2B80 -and $dev -le 0x2DFF) -or ($dev -ge 0x2F00 -and $dev -le 0x2F7F)) { return 50 }
    if ($dev -ge 0x2680 -and $dev -le 0x28FF) { return 40 }
    if (($dev -ge 0x2200 -and $dev -le 0x227F) -or ($dev -ge 0x2400 -and $dev -le 0x25FF)) { return 30 }
    if ($dev -ge 0x1E00 -and $dev -le 0x1F7F) { return 20 }
    0
}

# Every darner.exe and whether it was left behind (play-rig.ps1 Get-DarnerProcesses: a game without a window,
# or a preload or warm process whose parent is gone).
function Get-DarnerProcesses {
    if (-not (Get-Process -Name 'darner' -ErrorAction SilentlyContinue)) { return @() }
    $all = @(Get-CimInstance Win32_Process -Filter "Name='darner.exe'" -ErrorAction SilentlyContinue)
    $alive = @{}; foreach ($p in Get-Process -ErrorAction SilentlyContinue) { $alive[[int]$p.Id] = $p }
    foreach ($w in $all) {
        $cmd = [string]$w.CommandLine
        $kind = if ($cmd -match '\spreload(\s|$)') { 'preload' } elseif ($cmd -match '\swarm(\s|$)') { 'warm' } elseif ($cmd -match '\s(play|run)(\s|$)') { 'game' } else { 'other' }
        $proc = $alive[[int]$w.ProcessId]
        $window = $proc -and $proc.MainWindowHandle -ne [IntPtr]::Zero
        $parent = $alive[[int]$w.ParentProcessId]
        $parentAlive = $false
        if ($parent -and $proc) { try { $parentAlive = $parent.StartTime -le $proc.StartTime } catch { $parentAlive = $true } }
        $left = switch ($kind) { 'game' { -not $window } { $_ -in 'preload', 'warm' } { -not $parentAlive } default { $false } }
        [pscustomobject]@{ Id = [int]$w.ProcessId; Kind = $kind; CommitGB = if ($proc) { $proc.PrivateMemorySize64 / 1GB } else { 0 }; LeftBehind = [bool]$left }
    }
}

# Programs that hold a lot of memory and are safe to close before playing (opt-in, REGLAGES).
$HeavyApps = @('Discord', 'msedge', 'chrome', 'firefox', 'opera', 'brave', 'Spotify', 'Teams', 'ms-teams', 'slack', 'MuMuPlayer', 'MuMuVMMHeadless', 'MuMuVMMSVC', 'EpicGamesLauncher')

function Get-HeavyApps {
    Get-Process -Name $HeavyApps -ErrorAction SilentlyContinue | Group-Object Name | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; GB = ($_.Group | Measure-Object PrivateMemorySize64 -Sum).Sum / 1GB; Ids = @($_.Group.Id) }
    } | Sort-Object GB -Descending
}

# NVIDIA's and AMD's files where darner.exe looks for them (play.rs streamline_dir, fidelityfx_dir): the folder a
# variable names, the one `darner get-dlss` / `get-fsr` fill (NVIDIA's counted only once every file came: a fetch
# stopped part way leaves the interposer alone), then beside darner.exe.
$StreamlineFiles = 'sl.interposer.dll', 'sl.common.dll', 'sl.dlss.dll', 'sl.dlss_g.dll', 'sl.reflex.dll', 'sl.pcl.dll', 'nvngx_dlss.dll', 'nvngx_dlssg.dll'

function Test-File([string]$dir, [string]$name) { [bool]($dir -and (Test-Path -LiteralPath (Join-Path $dir $name) -PathType Leaf)) }

# Then the folder Get-NVIDIA-DLSS.cmd fills, nvidia-sdk in this source (scripts\get-nvidia-sdks.ps1), which
# darner.exe does not look in by itself: play-nvidia.ps1 names it in DARNER_STREAMLINE_DIR, and so does a start from
# here (Pass: Set-StartEnvironment).
$script:EnvStreamline = $env:DARNER_STREAMLINE_DIR
$script:EnvDlssPath = $env:DARNER_DLSS_PATH
$script:EnvSdlPath = $env:DARNER_SDL_PATH
$script:EnvLarpDataDir = $env:LARP_DATA_DIR
$script:EnvFidelityFx = $env:DARNER_FIDELITYFX_DIR
$script:EnvFsrPath = $env:DARNER_FSR_PATH

function Find-Streamline([string]$darnerDir) {
    $ours = Join-Path $vhome 'nvidia-sdk\Streamline\bin\x64'
    $complete = -not @($StreamlineFiles | Where-Object { -not (Test-File $ours $_) }).Count
    $c = @()
    if ($script:EnvStreamline) { $c += $script:EnvStreamline }
    if ($complete) { $c += $ours }
    if ($darnerDir) { $c += (Join-Path $darnerDir 'nvidia-sdk\Streamline\bin\x64'), $darnerDir }
    $repoDir = Join-Path $repo 'nvidia-sdk\Streamline\bin\x64'
    $c += $repoDir
    $dir = $c | Where-Object { Test-File $_ 'sl.interposer.dll' } | Select-Object -First 1
    @{ Dlss = (Test-File $dir 'nvngx_dlss.dll'); Fg = (Test-File $dir 'nvngx_dlssg.dll'); Rr = (Test-File $dir 'nvngx_dlssd.dll'); Partial = (-not $complete -and -not $dir -and (Test-File $ours 'sl.interposer.dll'))
        Dir = $dir; Pass = [bool]($dir -and $dir -eq $repoDir) }
}

# AMD's the same way: then amd-sdk\FidelityFX\bin in this source, where Get-AMD-FSR.cmd puts them.
function Find-FidelityFx([string]$darnerDir) {
    $c = @()
    if ($script:EnvFidelityFx) { $c += $script:EnvFidelityFx }
    $c += (Join-Path $vhome 'amd-fidelityfx')
    if ($darnerDir) { $c += (Join-Path $darnerDir 'fidelityfx'), (Join-Path $darnerDir 'amd-sdk\FidelityFX\bin'), $darnerDir }
    $repoDir = Join-Path $repo 'amd-sdk\FidelityFX\bin'
    $c += $repoDir
    $fgDir = $c | Where-Object { (Test-File $_ 'amd_fidelityfx_loader_dx12.dll') -and (Test-File $_ 'amd_fidelityfx_framegeneration_dx12.dll') } | Select-Object -First 1
    $upDir = $c | Where-Object { Test-File $_ 'amd_fidelityfx_upscaler_dx12.dll' } | Select-Object -First 1
    $dir = if ($fgDir) { $fgDir } else { $upDir }
    @{ Fg = [bool]$fgDir; Upscaler = [bool]$upDir; Partial = ([bool]$fgDir -xor [bool]$upDir); Dir = $dir; Pass = [bool]($dir -and $dir -eq $repoDir) }
}

# DLSS 5 (nvngx_dlssnr.dll): moved out of darner.exe starting in v2026.12.17.01 (48 MB exe). Darner checks
# next to darner.exe, inside dlss5-compat\, and in the game folder.
function Find-Dlss5([string]$darnerDir, [string]$gameDir) {
    $c = @()
    if ($darnerDir) { $c += $darnerDir, (Join-Path $darnerDir 'dlss5-compat') }
    if ($repo) { $c += $repo, (Join-Path $repo 'dlss5-compat') }
    if ($gameDir) { $c += $gameDir, (Join-Path $gameDir 'dlss5-compat') }
    $dir = $c | Where-Object { Test-File $_ 'nvngx_dlssnr.dll' } | Select-Object -First 1
    @{ Present = [bool]$dir; Dir = $dir }
}

# SDL3 (SDL3.dll, zlib licence): enables native DualSense / DualShock 4 & Switch Pro controller support in Darner,
# including DualSense adaptive triggers (DARNER_DS_TRIGGERS) and haptics (DARNER_DS_HAPTICS).
function Find-Sdl3([string]$darnerDir, [string]$gameDir) {
    $c = @()
    if ($darnerDir) { $c += $darnerDir }
    if ($script:EnvSdlPath) { $c += $script:EnvSdlPath }
    if ($repo) { $c += $repo }
    if ($vhome) { $c += (Join-Path $vhome 'sdl3') }
    if ($gameDir) { $c += $gameDir }
    $dir = $c | Where-Object { Test-File $_ 'SDL3.dll' } | Select-Object -First 1
    @{ Present = [bool]$dir; Dir = $dir }
}

# Launcher-managed mods catalog: add 1 entry (+ scripts\get-<id>.ps1 + locale keys) to ship a new mod
# with its save-safe ON/OFF switch (.disabled), 1-click installer, System status, and running-game guard.
function Get-FeaturedMods([string]$modsDir) {
    $hasVh = [bool]($modsDir -and (Test-Path -LiteralPath (Join-Path $modsDir 'ViceHook.dll') -PathType Leaf))
    $defs = @(
        @{ Id = 'homestead'; FileName = 'homestead.dll'; Name = 'Homestead - Solo Real Estate (seven/homestead)'; Script = 'get-homestead.ps1'; MB = 75; DefaultIni = $null; DefaultIniContent = $null; ConflictsWith = @() }
        @{ Id = 'samesky'; FileName = 'SameSky.asi'; Name = 'SameSky - Real-World Weather (CHampppppppp/SameSky)'; Script = 'get-samesky.ps1'; MB = $(if ($hasVh) { 1 } else { 13 }); DefaultIni = 'SameSky.ini'; DefaultIniContent = "[SameSky]`r`nCity=auto`r`nEnabled=1`r`nMode=1`r`n"; ConflictsWith = @('DynamicWeatherSeasons.asi') }
        @{ Id = 'dws'; FileName = 'DynamicWeatherSeasons.asi'; Name = 'Dynamic Weather & Seasons - Snow & Seasons (kGierek)'; Script = 'get-dws.ps1'; MB = $(if ($hasVh) { 1 } else { 13 }); DefaultIni = $null; DefaultIniContent = $null; ConflictsWith = @('SameSky.asi') }
        @{ Id = 'jfcontrols'; FileName = 'native_input.dll'; Name = 'JF PC Native Controls - Keyboard & Mouse (jfmmm)'; Script = 'get-jfcontrols.ps1'; MB = 2; DefaultIni = $null; DefaultIniContent = $null; ConflictsWith = @() }
    )
    $out = @()
    foreach ($d in $defs) {
        $active = if ($modsDir) { Join-Path $modsDir $d.FileName } else { $null }
        $off = if ($modsDir) { Join-Path $modsDir "$($d.FileName).disabled" } else { $null }
        $on = [bool]($active -and (Test-Path -LiteralPath $active -PathType Leaf))
        $dis = [bool]($off -and (Test-Path -LiteralPath $off -PathType Leaf))
        $out += [pscustomobject]@{
            Id = $d.Id; FileName = $d.FileName; Name = $d.Name; Script = $d.Script; MB = $d.MB
            DefaultIni = $d.DefaultIni; DefaultIniContent = $d.DefaultIniContent; ConflictsWith = $d.ConflictsWith
            Installed = ($on -or $dis); Enabled = $on; Dir = $(if ($modsDir) { $modsDir } else { $null }); ActivePath = $active; DisabledPath = $off
        }
    }
    $out
}

function Find-Homestead([string]$modsDir) { Get-FeaturedMods $modsDir | Where-Object Id -eq 'homestead' }
function Find-SameSky([string]$modsDir) { Get-FeaturedMods $modsDir | Where-Object Id -eq 'samesky' }

function Get-InstalledMods([string]$modsDir) {
    if (-not $modsDir -or -not (Test-Path -LiteralPath $modsDir -PathType Container)) { return @() }
    $byKey = [ordered]@{}
    $files = @(Get-ChildItem -LiteralPath $modsDir -File -ErrorAction SilentlyContinue | Sort-Object Name)
    foreach ($f in $files) {
        $n = $f.Name
        if ($n -match '^(?i)ViceHook\.dll(\.disabled)?$') { continue }
        if ($n -match '^(?i)(.+\.(dll|asi))$') {
            $base = $Matches[1]; $k = $base.ToLowerInvariant()
            $byKey[$k] = [pscustomobject]@{
                Id = [IO.Path]::GetFileNameWithoutExtension($base).ToLowerInvariant()
                FileName = $base
                BaseName = [IO.Path]::GetFileNameWithoutExtension($base)
                Enabled = $true
                ActivePath = Join-Path $modsDir $base
                DisabledPath = Join-Path $modsDir "$base.disabled"
            }
        } elseif ($n -match '^(?i)(.+\.(dll|asi))\.disabled$') {
            $base = $Matches[1]; $k = $base.ToLowerInvariant()
            if (-not $byKey.Contains($k)) {
                $byKey[$k] = [pscustomobject]@{
                    Id = [IO.Path]::GetFileNameWithoutExtension($base).ToLowerInvariant()
                    FileName = $base
                    BaseName = [IO.Path]::GetFileNameWithoutExtension($base)
                    Enabled = $false
                    ActivePath = Join-Path $modsDir $base
                    DisabledPath = Join-Path $modsDir "$base.disabled"
                }
            }
        }
    }
    @($byKey.Values | Sort-Object BaseName)
}

function Set-ModEnabled([string]$modsDir, [string]$fileName, [bool]$enable) {
    if (-not $modsDir -or -not $fileName) { return $false }
    if ($fileName -match '[\\/]|^\.\.?$' -or $fileName -notmatch '(?i)\.(dll|asi)$') { return $false }
    if ($fileName -ieq 'ViceHook.dll') { return $false }
    $active = Join-Path $modsDir $fileName
    $off = Join-Path $modsDir "$fileName.disabled"
    $hasOn = Test-Path -LiteralPath $active -PathType Leaf
    $hasOff = Test-Path -LiteralPath $off -PathType Leaf
    if ($enable) {
        if ($hasOn) {
            if ($hasOff) { Remove-Item -LiteralPath $off -Force -ErrorAction SilentlyContinue }
            return $true
        }
        if ($hasOff) { Move-Item -LiteralPath $off -Destination $active -Force; return $true }
        return $false
    } else {
        if ($hasOn) { Move-Item -LiteralPath $active -Destination $off -Force; return $true }
        return $hasOff
    }
}

# Preflight check on the game folder beside game_scarlett_master.exe: missing MicrosoftGame.Config or Xbox title DLLs
# causes title ID 00000000, 72 missing imports and an immediate 0x80000003 crash on boot.
function Test-GameFolder([string]$gameExe) {
    $req = @('MicrosoftGame.Config', 'XboxBvhBuilder.dll', 'amd_fidelityfx_loader_xbox.dll', 'libHttpClient.GDK.dll', 'Bink2Scarlett.dll')
    if (-not $gameExe) { return @{ Ok = $false; Missing = $req } }
    $dir = [IO.Path]::GetDirectoryName($gameExe)
    $miss = @($req | Where-Object { -not (Test-File $dir $_) })
    @{ Ok = ($miss.Count -eq 0); Missing = $miss }
}

# Full 12-RPF + Xbox DLL verification for the multi-engine launcher header (never alters Test-GameFolder contract).
function Test-GameRpfPack([string]$gameExe) {
    $rpfs = @('anim.rpf', 'appdata0.rpf', 'audio.rpf', 'common.rpf', 'data.rpf', 'levels.rpf', 'movies.rpf', 'navmeshes.rpf', 'packs.rpf', 'script.rpf', 'shaders.rpf', 'textures.rpf')
    $core = Test-GameFolder $gameExe
    if (-not $gameExe) {
        return @{ Ok = $false; FoundRpf = 0; TotalRpf = $rpfs.Count; MissingRpf = $rpfs; MissingCore = $core.Missing }
    }
    $dir = [IO.Path]::GetDirectoryName($gameExe)
    $missRpf = @($rpfs | Where-Object { -not (Test-File $dir $_) })
    $found = $rpfs.Count - $missRpf.Count
    @{
        Ok          = ($core.Ok -and $missRpf.Count -eq 0)
        FoundRpf    = $found
        TotalRpf    = $rpfs.Count
        MissingRpf  = $missRpf
        MissingCore = $core.Missing
    }
}

# Hardware-based multi-engine recommendation for the Engines Workshop.
function Get-RecommendedEngineId($pc) {
    if (-not $pc) { return 'darner-liquid' }
    $kind = Get-CardKind $pc
    $vram = if ($pc.Gpu -and $pc.Gpu.VramMB) { [int]$pc.Gpu.VramMB } else { 0 }
    if ($kind -in @('amd_fsr4', 'amd')) {
        if ($pc.HwRt -or $vram -ge 8000) { return 'vodka-rdna' }
        return 'vodka-legacy'
    }
    if ($kind -eq 'nvidia') { return 'vodka-legacy' }
    if ($kind -in @('rtx_fg', 'rtx')) {
        if ($vram -gt 0 -and $vram -lt 11000) { return 'tequila' }
        return 'darner-liquid'
    }
    if ($kind -eq 'intel') { return 'darner-official' }
    return 'vodka'
}

function Get-WorkshopCatalog([string]$kind, [string]$baseDir, [string]$repoDir) {
    $file = if ($kind -eq 'engine') { 'engines.json' } else { 'workshop.json' }
    $candidates = @()
    if ($baseDir) {
        $p1 = Join-Path (Join-Path $baseDir 'catalogs') $file
        if (Test-Path -LiteralPath $p1 -PathType Leaf) { $candidates += (Get-Item -LiteralPath $p1) }
    }
    if ($repoDir) {
        $p2 = Join-Path (Join-Path $repoDir 'catalogs') $file
        if (Test-Path -LiteralPath $p2 -PathType Leaf) { $candidates += (Get-Item -LiteralPath $p2) }
    }
    foreach ($fi in ($candidates | Sort-Object LastWriteTimeUtc -Descending)) {
        try {
            $obj = (Get-Content -LiteralPath $fi.FullName -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
            if ($kind -eq 'engine' -and $obj.engines) { return @($obj.engines) }
            if ($kind -eq 'mod' -and $obj.mods) { return @($obj.mods) }
        } catch { }
    }
    @()
}

function Get-WorkshopInstalledMap([string]$baseDir) {
    $map = @{ engines = @{}; mods = @{} }
    if (-not $baseDir) { return $map }
    $p = Join-Path $baseDir 'workshop-installed.json'
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $map }
    try {
        $raw = (Get-Content -LiteralPath $p -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
        foreach ($k in @('engines', 'mods')) {
            if ($raw.$k) {
                foreach ($prop in $raw.$k.PSObject.Properties) { $map[$k][$prop.Name] = $prop.Value }
            }
        }
    } catch { }
    $map
}

function Find-WorkshopToolFile([string]$pkgDir, [string]$fileName) {
    if (-not $pkgDir -or -not $fileName -or -not (Test-Path -LiteralPath $pkgDir -PathType Container)) { return '' }
    $direct = Join-Path $pkgDir $fileName
    if (Test-Path -LiteralPath $direct -PathType Leaf) { return $direct }
    foreach ($sub in @(Get-ChildItem -LiteralPath $pkgDir -Directory -ErrorAction SilentlyContinue)) {
        $nested = Join-Path $sub.FullName $fileName
        if (Test-Path -LiteralPath $nested -PathType Leaf) { return $nested }
    }
    ''
}

function Resolve-WorkshopModPaths($mod, [string]$modsDir, [string]$runnerDir, [string]$baseDir) {
    $rel = ([string]$mod.primaryFile) -replace '/', '\'
    if ($mod.installType -in @('vise-core', 'phone-kit', 'app-dock', 'vise-luau', 'vise-luau-single', 'vise-pack', 'vise-plugin', 'discord-rpc')) {
        $active = Join-Path $runnerDir $rel
        return @{ Active = $active; Disabled = "$active.disabled"; Dir = (Split-Path $active -Parent); Installer = '' }
    }
    if ($mod.installType -eq 'external-tool') {
        $pkgDir = Join-Path (Join-Path $baseDir 'workshop-packages') $mod.id
        $active = if ($rel -match '^(plugins|scripts)\\') {
            Join-Path $runnerDir $rel
        } elseif ($rel -match '\.exe$') {
            $foundExe = Find-WorkshopToolFile $pkgDir $rel
            if ($foundExe) { $foundExe } else { Join-Path $pkgDir $rel }
        } else {
            Join-Path $modsDir $rel
        }
        $installer = if ($mod.installerFile) { Find-WorkshopToolFile $pkgDir ([string]$mod.installerFile) } else { '' }
        return @{ Active = $active; Disabled = "$active.disabled"; Dir = $pkgDir; Installer = $installer }
    }
    $active = Join-Path $modsDir $rel
    @{ Active = $active; Disabled = "$active.disabled"; Dir = $modsDir; Installer = '' }
}

function Get-WorkshopModState($mod, [string]$modsDir, [string]$runnerDir, [string]$baseDir, $installedMap) {
    $paths = Resolve-WorkshopModPaths $mod $modsDir $runnerDir $baseDir
    $hasOn = Test-Path -LiteralPath $paths.Active -PathType Leaf
    $hasOff = Test-Path -LiteralPath $paths.Disabled -PathType Leaf
    $pkgExists = ($mod.installType -eq 'external-tool') -and (Test-Path -LiteralPath $paths.Dir -PathType Container)
    $canToggle = ($hasOn -or $hasOff)
    $needsSetup = ($pkgExists -and -not $canToggle)
    $rec = if ($installedMap -and $installedMap.mods -and $installedMap.mods.ContainsKey($mod.id)) { $installedMap.mods[$mod.id] } else { $null }
    $ver = if ($rec -and $rec.version) { [string]$rec.version } else { '' }
    @{
        Installed  = ($hasOn -or $hasOff -or $pkgExists)
        Enabled    = $hasOn
        CanToggle  = $canToggle
        NeedsSetup = $needsSetup
        Installer  = [string]$paths.Installer
        Version    = $ver
        Active     = $paths.Active
        Disabled   = $paths.Disabled
        Dir        = $paths.Dir
    }
}

function Set-WorkshopModEnabled($mod, [string]$modsDir, [string]$runnerDir, [string]$baseDir, [bool]$enable) {
    if (-not $mod -or -not $mod.toggleable) { return $false }
    $rel = ([string]$mod.primaryFile) -replace '/', '\'
    if ($rel.Contains('..') -or $rel.Contains(':')) { return $false }
    if ($mod.installType -in @('dll-mods', 'asi-mods', 'asi-single', 'dll-single', 'vice-living')) {
        $ok = Set-ModEnabled $modsDir $rel $enable
        if ($ok -and $mod.companionFiles) {
            foreach ($cp in @($mod.companionFiles)) { [void](Set-ModEnabled $modsDir ([string]$cp) $enable) }
        }
        if ($enable -and $mod.conflictsWith) {
            foreach ($cf in @($mod.conflictsWith)) { [void](Set-ModEnabled $modsDir ([string]$cf) $false) }
        }
        return $ok
    }
    $paths = Resolve-WorkshopModPaths $mod $modsDir $runnerDir $baseDir
    $hasOn = Test-Path -LiteralPath $paths.Active -PathType Leaf
    $hasOff = Test-Path -LiteralPath $paths.Disabled -PathType Leaf
    $ok = $false
    if ($enable) {
        if ($hasOn) { $ok = $true }
        elseif ($hasOff) { Move-Item -LiteralPath $paths.Disabled -Destination $paths.Active -Force; $ok = $true }
    } else {
        if ($hasOn) { Move-Item -LiteralPath $paths.Active -Destination $paths.Disabled -Force; $ok = $true }
        elseif ($hasOff) { $ok = $true }
    }
    if ($ok -and $mod.companionFiles) {
        foreach ($cp in @($mod.companionFiles)) {
            $crel = ([string]$cp) -replace '/', '\'
            if ($crel.Contains('..') -or $crel.Contains(':')) { continue }
            $cOn = Join-Path $runnerDir $crel
            $cOff = "$cOn.disabled"
            if ($enable -and (Test-Path -LiteralPath $cOff -PathType Leaf) -and -not (Test-Path -LiteralPath $cOn -PathType Leaf)) {
                Move-Item -LiteralPath $cOff -Destination $cOn -Force
            } elseif ((-not $enable) -and (Test-Path -LiteralPath $cOn -PathType Leaf)) {
                Move-Item -LiteralPath $cOn -Destination $cOff -Force
            }
        }
    }
    return $ok
}

function Get-FullscreenCanvasWidth([double]$workW, [double]$workH) {
    if ($workW -le 0 -or $workH -le 0) { return 1180 }
    [math]::Max(1180, [math]::Min(1920, [int][math]::Round(720.0 * ($workW / $workH))))
}

function Get-DstorageCacheDir([string]$cacheRoot) {
    if ([string]::IsNullOrWhiteSpace($cacheRoot)) { return '' }
    Join-Path $cacheRoot 'dstorage'
}

function Get-CrashDiagnosis($analysis, [string]$modsDir) {
    if (-not $analysis -or $analysis.Ended -ne 'crashed') {
        return @{ Crashed = $false; Key = '' }
    }
    if ($modsDir) {
        $vhCrash = Join-Path $modsDir 'ViceHook-crash.txt'
        if (Test-Path -LiteralPath $vhCrash -PathType Leaf) {
            try {
                $fi = Get-Item -LiteralPath $vhCrash
                if ($fi.Length -gt 0 -and ((Get-Date) - $fi.LastWriteTime).TotalHours -le 24) {
                    return @{ Crashed = $true; Key = 'home.crash_vh' }
                }
            } catch { }
        }
    }
    if ($analysis.PSObject.Properties['FgAccessDenied'] -and $analysis.FgAccessDenied) {
        return @{ Crashed = $true; Key = 'home.crash_fg' }
    }
    if ($analysis.BudgetMB -gt 0 -and $analysis.FilledMB -gt 0 -and ($analysis.FilledMB / [double]$analysis.BudgetMB) -ge 0.94) {
        return @{ Crashed = $true; Key = 'home.crash_vram' }
    }
    @{ Crashed = $true; Key = 'home.crash_generic' }
}

function Invoke-WorkshopModPreset([string]$mode, $mods, [string]$modsDir, [string]$runnerDir, [string]$baseDir, [string[]]$savedIds) {
    $changed = 0
    $captured = New-Object Collections.Generic.List[string]
    $list = @($mods | Where-Object { $_ -and $_.toggleable })
    if ($mode -eq 'solo') {
        foreach ($m in $list) {
            $st = Get-WorkshopModState $m $modsDir $runnerDir $baseDir $null
            if ($st.CanToggle -and $st.Enabled) {
                $captured.Add([string]$m.id)
                if (Set-WorkshopModEnabled $m $modsDir $runnerDir $baseDir $false) { $changed++ }
            }
        }
        return @{ Changed = $changed; Captured = @($captured) }
    }
    $targetSet = $null
    if ($mode -eq 'restore') {
        $targetSet = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
        foreach ($sid in @($savedIds)) { if ($sid) { [void]$targetSet.Add([string]$sid) } }
    }
    $enabledFiles = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($m in $list) {
        $st = Get-WorkshopModState $m $modsDir $runnerDir $baseDir $null
        if (-not $st.CanToggle) { continue }
        $want = if ($mode -eq 'restore') { $targetSet.Contains([string]$m.id) } else { $true }
        if ($want -and $m.conflictsWith) {
            $hasConflict = $false
            foreach ($cf in @($m.conflictsWith)) { if ($enabledFiles.Contains([string]$cf)) { $hasConflict = $true; break } }
            if ($hasConflict) { $want = $false }
        }
        if ($want -ne [bool]$st.Enabled) {
            if (Set-WorkshopModEnabled $m $modsDir $runnerDir $baseDir $want) { $changed++ }
        }
        if ($want -and $m.primaryFile) { [void]$enabledFiles.Add((Split-Path ([string]$m.primaryFile) -Leaf)) }
    }
    @{ Changed = $changed; Captured = @() }
}

function Get-ModPresetShortMap {
    @{
        'vicehook'              = 'vh'
        'vise'                  = 'vs'
        'phone-kit'             = 'pk'
        'app-dock'              = 'ad'
        'fastermp'              = 'fp'
        'vi-mp'                 = 'vm'
        'vicetwice'             = 'vt'
        'native-first-person'   = 'nf'
        'vi-emotes'             = 've'
        'spiderman-webshooters' = 'sm'
        'brians-boatworks'      = 'bb'
        'native-quit'           = 'nq'
        'native-transmission'   = 'nt'
        'vehicle-care'          = 'vc'
        'bank-heist-mod'        = 'bh'
        'sorry-officer'         = 'so'
        'help-me'               = 'he'
        'leonida-map-tracker'   = 'lm'
        'fight-club-vi'         = 'fc'
        'tamed-pets'            = 'tp'
        'vice-hud-meters'       = 'hm'
        'homestead'             = 'hs'
        'vice-living'           = 'vl'
        'leonida-account'       = 'la'
        'dws'                   = 'dw'
        'samesky'               = 'ss'
        'kerosene'              = 'ke'
        'ofhorse'               = 'oh'
        'jfcontrols'            = 'jf'
        'dualsense-ps5'         = 'ds'
        'loronso-vise-mods'     = 'lv'
        'discord-rpc'           = 'dr'
        'modmee-editor'         = 'me'
        'real-car-logos'        = 'rc'
        'leonida-undead'        = 'lu'
        'vicehustling'          = 'hu'
        'extended-shops'        = 'es'
        'vicenet'               = 'vn'
        'wheelbridge'           = 'wb'
        'spotify-radio'         = 'sr'
    }
}

function Get-PresetCrc4([string]$payload) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::ASCII.GetBytes($payload)
        $hash = $sha.ComputeHash($bytes)
        ('{0:X2}{1:X2}' -f $hash[0], $hash[1])
    } finally { $sha.Dispose() }
}

function Export-ModPresetCode([string[]]$modIds) {
    $map = Get-ModPresetShortMap
    $toks = New-Object Collections.Generic.List[string]
    $seen = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($id in @($modIds)) {
        $k = ([string]$id).Trim().ToLowerInvariant()
        if (-not $k -or -not $seen.Add($k)) { continue }
        $t = if ($map.ContainsKey($k)) { $map[$k] } else { $k }
        if ($t -match '^[a-z0-9_-]{1,40}$') { $toks.Add($t) }
    }
    if (-not $toks.Count) { return '' }
    $sorted = @($toks | Sort-Object)
    $payload = $sorted -join '.'
    $crc = Get-PresetCrc4 $payload
    "VH1-$payload-$crc"
}

function Import-ModPresetCode([string]$code, $catalogMods) {
    $clean = ([string]$code).Trim()
    if ($clean -notmatch '(?i)^VH1-([a-z0-9._-]+)-([0-9a-f]{4})$') {
        return @{ Ok = $false; Reason = 'format'; Mods = @(); Unknown = @(); Code = '' }
    }
    $payload = $Matches[1].ToLowerInvariant()
    $wantCrc = $Matches[2].ToUpperInvariant()
    if ((Get-PresetCrc4 $payload) -ne $wantCrc) {
        return @{ Ok = $false; Reason = 'crc'; Mods = @(); Unknown = @(); Code = '' }
    }
    $rev = @{}
    foreach ($kv in (Get-ModPresetShortMap).GetEnumerator()) { $rev[$kv.Value] = $kv.Key }
    $byId = @{}
    foreach ($m in @($catalogMods)) { if ($m -and $m.id) { $byId[([string]$m.id).ToLowerInvariant()] = $m } }
    $found = New-Object Collections.Generic.List[object]
    $unknown = New-Object Collections.Generic.List[string]
    $seen = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($tok in ($payload -split '\.')) {
        if (-not $tok) { continue }
        $id = if ($rev.ContainsKey($tok)) { $rev[$tok] } else { $tok }
        if (-not $seen.Add($id)) { continue }
        if ($byId.ContainsKey($id)) { $found.Add($byId[$id]) } else { $unknown.Add($id) }
    }
    @{ Ok = ($found.Count -gt 0); Reason = $(if ($found.Count -gt 0) { 'ok' } else { 'empty' }); Mods = @($found.ToArray()); Unknown = @($unknown.ToArray()); Code = "VH1-$payload-$wantCrc" }
}

function Get-PowerPlanName {
    try {
        $psKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
        $guid = (Get-ItemProperty -LiteralPath $psKey -Name ActivePowerScheme -ErrorAction Stop).ActivePowerScheme
        if ($guid) {
            $fn = [string](Get-ItemProperty -LiteralPath (Join-Path $psKey $guid) -Name FriendlyName -ErrorAction SilentlyContinue).FriendlyName
            if ($fn -match ',\s*([^,]+)$') { return $Matches[1].Trim() }
            if ($fn -and -not $fn.StartsWith('@')) { return $fn.Trim() }
        }
    } catch { }
    try {
        $planLine = powercfg /getactivescheme 2>$null
        if ($planLine -match '\(([^)]+)\)\s*$') { return $Matches[1] }
    } catch { }
    ''
}

$script:HwCache = $null

function Get-EngineInstallState($eng, [string]$baseDir, [string]$runnerDir, $installedMap) {
    $rec = if ($installedMap -and $installedMap.engines -and $installedMap.engines.ContainsKey($eng.id)) { $installedMap.engines[$eng.id] } else { $null }
    $ver = if ($rec -and $rec.version) { [string]$rec.version } else { '' }
    if ($eng.installType -eq 'darner-root') {
        $exe = Join-Path $runnerDir $eng.launchExe
        return @{ Installed = (Test-Path -LiteralPath $exe -PathType Leaf); Exe = $exe; Dir = $runnerDir; Version = $ver }
    }
    $dir = Join-Path (Join-Path $baseDir 'engines') $eng.id
    $exe = Join-Path $dir $eng.launchExe
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf) -and $eng.fallbackExe) {
        $fb = Join-Path $dir $eng.fallbackExe
        if (Test-Path -LiteralPath $fb -PathType Leaf) { $exe = $fb }
    }
    @{ Installed = (Test-Path -LiteralPath $exe -PathType Leaf); Exe = $exe; Dir = $dir; Version = $ver }
}

# Streamer / Live privacy helper: hides Windows username and local drive paths while recording or streaming.
function Test-StreamerMode {
    [bool]($script:State -and $script:State.streamerMode)
}

function Format-StreamerText([string]$text, [string]$maskedLabel = '') {
    if (-not $text -or -not (Test-StreamerMode)) { return $text }
    if ($maskedLabel) { return $maskedLabel }
    $out = $text
    $uName = [Environment]::UserName
    if ($env:USERPROFILE) {
        $out = [regex]::Replace($out, [regex]::Escape($env:USERPROFILE), '~', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    if ($uName -and $uName.Length -ge 2) {
        $out = [regex]::Replace($out, '(?i)\\Users\\' + [regex]::Escape($uName) + '\b', '\Users\VICEHUB')
        $out = [regex]::Replace($out, '(?i)\b' + [regex]::Escape($uName) + '\b', 'VICEHUB')
    }
    $out = [regex]::Replace($out, '(?i)\b[A-Z]:\\(?:[^\r\n"''|<>]+)', '[Mode Streamer]')
    $out
}

# Anonymous daily usage counter (zero IP stored in DB, zero username, zero paths, non-blocking).
$script:StatsEndpoint = 'https://vicehub-stats.pages.dev/v1/ping'
function Send-ViceHubStatsPing([string]$eventName, [string]$engineId = '') {
    if ($Snapshot -or $Check -or $Test) { return }
    if (-not $eventName) { return }
    try {
        $eng = if ($engineId) { $engineId } elseif ($script:State -and $script:State.activeEngine) { [string]$script:State.activeEngine } else { 'darner-liquid' }
        $ver = if ($script:Version -and $script:Version.exe -and $script:Version.exe.tag) { [string]$script:Version.exe.tag } else { '2.6' }
        $payload = '{"event":"' + ($eventName -replace '[^a-z]', '') + '","engine":"' + ($eng -replace '[^a-z0-9-]', '') + '","v":"' + ($ver -replace '[^0-9a-zA-Z._-]', '') + '"}'
        $ep = $script:StatsEndpoint
        [void][Threading.ThreadPool]::QueueUserWorkItem([Threading.WaitCallback]{
            param($st)
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $req = [Net.HttpWebRequest]::Create($st[0])
                $req.Method = 'POST'
                $req.ContentType = 'application/json'
                $req.Timeout = 2500
                $req.ReadWriteTimeout = 2500
                $req.UserAgent = 'VICEHUB/2.6'
                $bytes = [Text.Encoding]::UTF8.GetBytes($st[1])
                $req.ContentLength = $bytes.Length
                $s = $req.GetRequestStream()
                $s.Write($bytes, 0, $bytes.Length)
                $s.Close()
                $resp = $req.GetResponse()
                $resp.Close()
            } catch { }
        }, @($ep, $payload))
    } catch { }
}

# A runtime set up by its own installer elsewhere (shortcut or running process) keeps its own VISE/mods, which clash with VICE HUB's copy.
function Find-ExternalEngineInstalls($eng, [string]$engineDir) {
    if (-not $eng -or @('engine-zip', 'engine-exe') -notcontains [string]$eng.installType) { return @() }
    $names = @(@([string]$eng.launchExe, [string]$eng.fallbackExe) | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() })
    if ($names.Count -eq 0) { return @() }
    # engines\<id> lives under one engines root: every runtime VICE HUB installed is ours, not external
    $own = if ($engineDir) { (Split-Path ([IO.Path]::GetFullPath($engineDir)) -Parent).TrimEnd('\') } else { '' }
    $found = New-Object Collections.Generic.List[string]
    $add = {
        param([string]$exePath)
        if (-not $exePath) { return }
        if ($names -notcontains ([IO.Path]::GetFileName($exePath).ToLowerInvariant())) { return }
        $d = ([IO.Path]::GetDirectoryName($exePath)).TrimEnd('\')
        if ($own -and $d.StartsWith($own, [StringComparison]::OrdinalIgnoreCase)) { return }
        if (-not $found.Contains($d)) { $found.Add($d) }
    }
    foreach ($p in @(Get-Process -Name @($names | ForEach-Object { $_ -replace '\.exe$', '' }) -ErrorAction SilentlyContinue)) { try { & $add ([string]$p.Path) } catch { } }
    # Only shortcuts named like the runtime (VODKA.lnk, Tequila Launcher.lnk...): resolving every .lnk through COM costs seconds
    $tag = ([string]$eng.id -split '-')[0]
    try {
        $sh = New-Object -ComObject WScript.Shell
        foreach ($ld in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory'), [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('CommonPrograms'))) {
            if (-not $ld -or -not (Test-Path -LiteralPath $ld -PathType Container)) { continue }
            foreach ($lnk in @(Get-ChildItem -LiteralPath $ld -Filter "*$tag*.lnk" -Recurse -Depth 2 -ErrorAction SilentlyContinue)) {
                try { & $add ([string]$sh.CreateShortcut($lnk.FullName).TargetPath) } catch { }
            }
        }
    } catch { }
    @($found)
}

function Get-EngineRuntimeDir($eng, [string]$engineDir) {
    if (-not $eng -or -not $engineDir) { return $engineDir }
    if ([string]$eng.id -eq 'larp-more-better') {
        $binDir = Join-Path $engineDir 'bin'
        if (Test-Path -LiteralPath $binDir -PathType Container) { return $binDir }
    }
    $engineDir
}

function Resolve-EngineDirectExe($eng, [string]$engineDir) {
    if (-not $eng -or -not $engineDir) { return '' }
    $rtDir = Get-EngineRuntimeDir $eng $engineDir
    $cands = @()
    if ([string]$eng.id -eq 'larp-more-better') {
        $cands += @((Join-Path $rtDir 'larp.exe'), (Join-Path $rtDir 'larp-znver5.exe'))
    } elseif ($eng.fallbackExe) {
        $cands += (Join-Path $rtDir ([string]$eng.fallbackExe))
    } elseif ($eng.launchMode -eq 'darner-cli' -and $eng.launchExe) {
        $cands += (Join-Path $rtDir ([string]$eng.launchExe))
    }
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    ''
}

function Test-EngineReadyForDirectLaunch($eng, [string]$engineDir) {
    if (-not $eng -or -not $engineDir) { return $false }
    $direct = Resolve-EngineDirectExe $eng $engineDir
    if (-not $direct) { return $false }
    if ([string]$eng.launchMode -eq 'darner-cli') { return $true }
    $rtDir = Get-EngineRuntimeDir $eng $engineDir
    foreach ($marker in @('settings.ini', 'lmb.toml', 'launcher.json', 'D3D12', 'dlss', 'streamline', 'fsr')) {
        if ((Test-Path -LiteralPath (Join-Path $engineDir $marker)) -or (Test-Path -LiteralPath (Join-Path $rtDir $marker))) {
            return $true
        }
    }
    $false
}

function Sync-WorkshopModsToEngine($eng, [string]$engineDir, [string]$modsSourceDir, [string]$viseSourceDir) {
    $res = @{ ModsSynced = 0; ViseSynced = 0; Removed = 0; TargetDir = '' }
    if (-not $eng -or [string]$eng.id -eq 'darner-liquid' -or [string]$eng.category -eq 'tool' -or [string]$eng.installType -eq 'linux-only') { return $res }
    if (-not $engineDir -or -not (Test-Path -LiteralPath $engineDir -PathType Container)) { return $res }
    $rtDir = Get-EngineRuntimeDir $eng $engineDir
    $res.TargetDir = $rtDir
    $manifestPath = Join-Path $rtDir '.vicehub-modsync.json'
    $prevFiles = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        try {
            $oldObj = (Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
            foreach ($p in @($oldObj.files)) { if ($p) { [void]$prevFiles.Add([string]$p) } }
        } catch { }
    }
    $curFiles = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    $preserveRe = '(?i)(\.(ini|toml|tsv|sav|db|sqlite|sqlite3|env)$|^(garage\.txt|config\.json)$)'
    $skipRe = '(?i)(\.disabled$|\.bak($|\.)|\.log$|\.before-|desktop\.ini$)'
    $launcherScriptRe = '(?i)\.(ps1|psm1|psd1|cs|cmd|bat)$'
    $robo = Join-Path $env:SystemRoot 'System32\robocopy.exe'
    $hasRobo = Test-Path -LiteralPath $robo -PathType Leaf

    $copyTracked = {
        param([string]$srcFile, [string]$relDst, [string]$bucket)
        $dstFile = Join-Path $rtDir $relDst
        $fileName = [IO.Path]::GetFileName($relDst)
        if (($fileName -match $preserveRe) -and (Test-Path -LiteralPath $dstFile -PathType Leaf)) { return }
        [void]$curFiles.Add($relDst)
        $needCopy = $true
        if (Test-Path -LiteralPath $dstFile -PathType Leaf) {
            $si = Get-Item -LiteralPath $srcFile -ErrorAction SilentlyContinue
            $di = Get-Item -LiteralPath $dstFile -ErrorAction SilentlyContinue
            if ($si -and $di -and $si.Length -eq $di.Length -and $si.LastWriteTimeUtc -eq $di.LastWriteTimeUtc) { $needCopy = $false }
        }
        if ($needCopy) {
            $dp = Split-Path $dstFile -Parent
            if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
            [IO.File]::Copy($srcFile, $dstFile, $true)
        }
        if ($bucket -eq 'mods') { $res.ModsSynced++ } else { $res.ViseSynced++ }
    }

    $mirrorSubDir = {
        param([string]$srcSub, [string]$dstSub, [string[]]$extraExcludeDirs, [string[]]$extraExcludeFiles)
        if (-not (Test-Path -LiteralPath $srcSub -PathType Container)) { return }
        if ($hasRobo) {
            $rArgs = @($srcSub, $dstSub, '/E', '/XO', '/R:1', '/W:0', '/MT:8', '/NFL', '/NDL', '/NJH', '/NJS', '/NC', '/NS', '/NP',
                '/XD', 'disabled', 'removed')
            if ($extraExcludeDirs) { $rArgs += $extraExcludeDirs }
            $rArgs += @('/XF', '*.disabled', '*.bak', '*.bak.*', '*.log', '*.before-*', 'desktop.ini')
            if ($extraExcludeFiles) { $rArgs += $extraExcludeFiles }
            # Preserve existing user config/save files in destination when syncing updates
            if (Test-Path -LiteralPath $dstSub -PathType Container) {
                $rArgs += @('*.ini', '*.toml', '*.tsv', '*.sav', '*.db', '*.sqlite', '*.sqlite3', '*.env', 'garage.txt', 'config.json')
            }
            & $robo @rArgs 2>&1 | Out-Null
            return
        }
        $base = $srcSub.TrimEnd('\')
        foreach ($f in @(Get-ChildItem -LiteralPath $base -Recurse -File -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($base.Length).TrimStart('\')
            if ($rel -match '(?i)(^|\\)(disabled|removed|tests)(\\|$)' -or $f.Name -match $skipRe) { continue }
            $dstFile = Join-Path $dstSub $rel
            if (($f.Name -match $preserveRe) -and (Test-Path -LiteralPath $dstFile -PathType Leaf)) { continue }
            $dp = Split-Path $dstFile -Parent
            if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
            [IO.File]::Copy($f.FullName, $dstFile, $true)
        }
    }

    # 1. Mirror active ViceHook / DLL mods into target engine mods\ (Darner Officiel already shares %LOCALAPPDATA%\darner\mods\)
    if ([string]$eng.id -ne 'darner-official' -and $modsSourceDir -and (Test-Path -LiteralPath $modsSourceDir -PathType Container)) {
        $dstModsRoot = Join-Path $rtDir 'mods'
        $sameMods = ([IO.Path]::GetFullPath($modsSourceDir).TrimEnd('\') -ieq [IO.Path]::GetFullPath($dstModsRoot).TrimEnd('\'))
        if (-not $sameMods) {
            foreach ($f in @(Get-ChildItem -LiteralPath $modsSourceDir -File -ErrorAction SilentlyContinue)) {
                if ($f.Name -match $skipRe) { continue }
                & $copyTracked $f.FullName ("mods\$($f.Name)") 'mods'
            }
            foreach ($sd in @(Get-ChildItem -LiteralPath $modsSourceDir -Directory -ErrorAction SilentlyContinue)) {
                if ($sd.Name -match '(?i)^(disabled|removed)$') { continue }
                & $mirrorSubDir $sd.FullName (Join-Path $dstModsRoot $sd.Name) $null $null
                $res.ModsSynced++
            }
        }
    }

    # 2. Mirror VISE runtime & active plugins/scripts (strictly excluding VICE HUB's own .ps1/.cs/tests files!)
    if ($viseSourceDir -and (Test-Path -LiteralPath (Join-Path $viseSourceDir 'vise_core.dll') -PathType Leaf)) {
        $sameVise = ([IO.Path]::GetFullPath($viseSourceDir).TrimEnd('\') -ieq [IO.Path]::GetFullPath($rtDir).TrimEnd('\'))
        if (-not $sameVise) {
            foreach ($rf in @('vise_core.dll', 'xinput1_4.dll', 'vise-bundle.json', 'vise.ini')) {
                $sp = Join-Path $viseSourceDir $rf
                if (Test-Path -LiteralPath $sp -PathType Leaf) { & $copyTracked $sp $rf 'vise' }
            }
            $profSrc = Join-Path $viseSourceDir 'profiles'
            if (Test-Path -LiteralPath $profSrc -PathType Container) {
                & $mirrorSubDir $profSrc (Join-Path $rtDir 'profiles') $null $null
            }
            foreach ($sub in @('plugins', 'scripts')) {
                $subSrc = Join-Path $viseSourceDir $sub
                if (-not (Test-Path -LiteralPath $subSrc -PathType Container)) { continue }
                $isScripts = ($sub -eq 'scripts')
                foreach ($f in @(Get-ChildItem -LiteralPath $subSrc -File -ErrorAction SilentlyContinue)) {
                    if ($f.Name -match $skipRe) { continue }
                    if ($isScripts -and $f.Name -match $launcherScriptRe) { continue }
                    & $copyTracked $f.FullName ("$sub\$($f.Name)") 'vise'
                }
                foreach ($sd in @(Get-ChildItem -LiteralPath $subSrc -Directory -ErrorAction SilentlyContinue)) {
                    if ($sd.Name -match '(?i)^(disabled|removed)$') { continue }
                    if ($isScripts -and $sd.Name -ieq 'tests') { continue }
                    $exF = if ($isScripts) { @('*.ps1', '*.psm1', '*.psd1', '*.cs', '*.cmd', '*.bat') } else { $null }
                    & $mirrorSubDir $sd.FullName (Join-Path (Join-Path $rtDir $sub) $sd.Name) $null $exF
                    $res.ViseSynced++
                }
            }
        }
    }

    # 3. Cleanly remove tracked mod entry files previously synced by VICE HUB that were toggled OFF or removed
    foreach ($oldRel in $prevFiles) {
        if (-not $curFiles.Contains($oldRel)) {
            $oldFull = Join-Path $rtDir $oldRel
            if (Test-Path -LiteralPath $oldFull -PathType Leaf) {
                try { Remove-Item -LiteralPath $oldFull -Force; $res.Removed++ } catch { }
            }
        }
    }
    try {
        $mJson = (@{ updatedAt = (Get-Date).ToUniversalTime().ToString('o'); files = @($curFiles | Sort-Object) } | ConvertTo-Json -Depth 3)
        [IO.File]::WriteAllText($manifestPath, $mJson, [Text.UTF8Encoding]::new($false))
    } catch { }
    $res
}

function Normalize-VersionTag([string]$v) {
    if ([string]::IsNullOrWhiteSpace($v)) { return '' }
    return ($v.Trim() -replace '^[vV]', '').ToLowerInvariant()
}

function Get-LatestFeedEntry([string]$sourceId, $newsCache) {
    if (-not $sourceId -or -not $newsCache -or -not $newsCache.items) { return $null }
    foreach ($it in $newsCache.items) {
        if ([string]$it.sourceId -eq $sourceId) { return $it }
    }
    $null
}

function Get-LatestFeedVersion([string]$sourceId, $newsCache) {
    $e = Get-LatestFeedEntry $sourceId $newsCache
    if ($e -and $e.version) { return [string]$e.version }
    ''
}

function Test-WorkshopItemHasUpdate([bool]$installed, [string]$installedVer, [string]$filePath, $feedEntry) {
    if (-not $installed -or -not $feedEntry -or -not $feedEntry.version) { return $false }
    $latestNorm = Normalize-VersionTag ([string]$feedEntry.version)
    if (-not $latestNorm) { return $false }
    $curVer = $installedVer
    if (-not $curVer -and $filePath -and (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        try {
            $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($filePath)
            $pv = if ($vi.ProductVersion) { [string]$vi.ProductVersion } elseif ($vi.FileVersion) { [string]$vi.FileVersion } else { '' }
            $pv = ($pv -replace '\+.*$', '').Trim()
            if ($pv -and $pv -ne '0.0.0.0') { $curVer = $pv }
        } catch { }
    }
    if ($curVer) {
        return ((Normalize-VersionTag $curVer) -ne $latestNorm)
    }
    $false
}

function Get-Pc([string]$game, [string]$darner, [switch]$ForceHardware) {
    $hwKey = "$game|$darner"
    $useCache = (-not $ForceHardware) -and $script:HwCache -and ($script:HwCache.Key -eq $hwKey)
    if ($useCache) {
        $hw = $script:HwCache
        $rig = $hw.Rig; $os = $hw.Os; $cpu = $hw.Cpu; $cs = $hw.Cs; $build = $hw.Build
        $gpu = $hw.Gpu; $shown = $hw.Shown; $rtx = $hw.Rtx; $hags = $hw.Hags
        $sticks = $hw.Sticks; $ramSpeed = $hw.RamSpeed; $rated = $hw.Rated
        $plan = $hw.Plan; $disk = $hw.Disk; $hwRt = $hw.HwRt; $shaderHeap = $hw.ShaderHeap
    } else {
        $rig = Get-RigKeys $darner ''
        $os = Get-CimInstance Win32_OperatingSystem
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        $cs = Get-CimInstance Win32_ComputerSystem
        $build = [Environment]::OSVersion.Version.Build

        $gpu = @{ Name = ''; Driver = ''; VramMB = 0; BudgetMB = 0; Vendor = ''; Laptop = $false }
        $controllers = @(Get-CimInstance Win32_VideoController)
        $shown = $controllers | Where-Object { $_.CurrentVerticalResolution } | Sort-Object CurrentVerticalResolution -Descending | Select-Object -First 1
        if ($rig) {
            $gpu.Name = $rig.Keys['gpu.name']; $gpu.VramMB = Get-IntOr $rig.Keys['gpu.dedicated_mb'] 0
            $gpu.BudgetMB = Get-IntOr $rig.Keys['gpu.budget_mb'] 0; $gpu.Vendor = $rig.Keys['gpu.vendor']; $gpu.Laptop = $rig.Keys['gpu.laptop'] -eq '1'
        }
        $card = $controllers | Where-Object { $gpu.Name -and $_.Name -eq $gpu.Name } | Select-Object -First 1
        if (-not $card) { $card = $controllers | Where-Object { $_.Name -match 'NVIDIA|AMD|Radeon|Arc' } | Select-Object -First 1 }
        if (-not $card) { $card = $controllers | Select-Object -First 1 }
        if ($card) {
            $gpu.Driver = [string]$card.DriverVersion
            if (-not $gpu.Name) { $gpu.Name = [string]$card.Name }
        }
        $smi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
        if ($smi -and $gpu.Name -match 'NVIDIA') {
            $row = & $smi.Source --query-gpu=driver_version,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1
            if ($row -match '^\s*([\d.]+),\s*(\d+)') { $gpu.Driver = $Matches[1]; if (-not $gpu.VramMB) { $gpu.VramMB = [int]$Matches[2] } }
        }
        if (-not $gpu.VramMB -and $card) {
            $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
            Get-ChildItem $key -ErrorAction SilentlyContinue | ForEach-Object {
                $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
                if ($p.DriverDesc -eq $card.Name -and $p.'HardwareInformation.qwMemorySize') { $gpu.VramMB = [int]([int64]$p.'HardwareInformation.qwMemorySize' / 1MB) }
            }
        }
        $pnpId = if ($card) { [string]$card.PNPDeviceID } else { '' }
        if (-not $gpu.Vendor) {
            $gpu.Vendor = if ($gpu.Name -match 'NVIDIA') { 'NVIDIA' } elseif ($gpu.Name -match 'AMD|Radeon') { 'AMD' } elseif ($gpu.Name -match 'Intel|Arc') { 'Intel' } else { Get-VendorFromPciId $pnpId }
        }
        # What Windows gives as the budget of a card of this size (rig.rs on an 8147 MB RX 6600: 7379 MB).
        if (-not $gpu.BudgetMB -and $gpu.VramMB) { $gpu.BudgetMB = [int]($gpu.VramMB * 0.906) }
        $rtx = if ($rig -and $rig.Keys['gpu.rtx']) { Get-IntOr $rig.Keys['gpu.rtx'] 0 } else { Get-RtxGeneration $gpu.Name $pnpId }

        $hagsMode = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -ErrorAction SilentlyContinue).HwSchMode
        $hags = if ($rig -and $rig.Keys.ContainsKey('hags')) { $rig.Keys['hags'] -eq 'on' } else { ($hagsMode -eq 2) -or ($null -eq $hagsMode -and $build -ge 22000) }

        $sticks = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
        $ramSpeed = ($sticks | ForEach-Object { if ($_.ConfiguredClockSpeed) { $_.ConfiguredClockSpeed } else { $_.Speed } } | Measure-Object -Minimum).Minimum
        # The speed the sticks are sold at, where the part number says it (CMK32GX5M2B5600C36: 5600).
        $rated = 0
        foreach ($s in $sticks) {
            foreach ($m in [regex]::Matches([string]$s.PartNumber, '\d{4}')) { $v = [int]$m.Value; if ($v -ge 2133 -and $v -le 9600 -and $v -gt $rated) { $rated = $v } }
        }
        $plan = Get-PowerPlanName

        $disk = $null
        if ($game) {
            try {
                $letter = (Split-Path -Qualifier $game).TrimEnd(':')
                $vol = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
                $disk = @{ Letter = $letter; Bus = ''; Media = ''; FreeGB = if ($vol) { $vol.SizeRemaining / 1GB } else { 0 } }
                $part = Get-Partition -DriveLetter $letter -ErrorAction Stop
                $d = Get-Disk -Number $part.DiskNumber -ErrorAction Stop
                $pd = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq [string]$d.Number } | Select-Object -First 1
                $disk.Bus = [string]$d.BusType
                $disk.Media = if ($pd) { [string]$pd.MediaType } else { '' }
            } catch { }
        }
        $hwRt = Get-HwRt $darner $gpu $rtx
        $shaderHeap = Get-ShaderHeap $darner $gpu
        $script:HwCache = @{
            Key = $hwKey; Rig = $rig; Os = $os; Cpu = $cpu; Cs = $cs; Build = $build
            Gpu = $gpu; Shown = $shown; Rtx = $rtx; Hags = $hags
            Sticks = $sticks; RamSpeed = $ramSpeed; Rated = $rated
            Plan = $plan; Disk = $disk; HwRt = $hwRt; ShaderHeap = $shaderHeap
        }
    }

    $darnerDir = if ($darner) { Split-Path $darner -Parent } else { $null }
    $agility = $null
    if ($darnerDir) {
        $core = Join-Path $darnerDir 'D3D12\D3D12Core.dll'
        if (Test-Path -LiteralPath $core) { $agility = (Get-Item -LiteralPath $core).VersionInfo.FileVersion }
    }
    $nvFiles = Find-Streamline $darnerDir
    $amdFiles = Find-FidelityFx $darnerDir
    $gameDir = if ($game) { Split-Path $game -Parent } else { $null }
    $dlss5 = Find-Dlss5 $darnerDir $gameDir
    $sdl3 = Find-Sdl3 $darnerDir $gameDir
    $featuredMods = @(Get-FeaturedMods $(if ($modsHome) { $modsHome } else { Join-Path $vhome 'mods' }))

    $ramMB = if ($rig) { Get-IntOr $rig.Keys['ram_mb'] 0 } else { [int]($os.TotalVisibleMemorySize / 1KB) }
    $pc = [ordered]@{
        Rig = $rig
        CpuName = ([string]$cpu.Name -replace '\s+', ' ').Trim()
        Cores = [int]$cpu.NumberOfCores
        Threads = [int]$cpu.NumberOfLogicalProcessors
        Gpu = $gpu
        Rtx = $rtx
        HwRt = $hwRt
        Hags = $hags
        Rebar = if ($rig) { $rig.Keys['rebar'] } else { '' }
        RamGB = $ramMB / 1024
        RamSticks = $sticks.Count
        RamSpeed = $ramSpeed
        RamRated = $rated
        CommitLimitGB = $os.TotalVirtualMemorySize / 1MB
        CommitFreeGB = $os.FreeVirtualMemory / 1MB
        PhysFreeGB = $os.FreePhysicalMemory / 1MB
        PageAuto = [bool]$cs.AutomaticManagedPagefile
        Build = $build
        Windows10 = $build -lt 22000
        Width = if ($rig) { Get-IntOr $rig.Keys['monitor.width'] 0 } elseif ($shown) { [int]$shown.CurrentHorizontalResolution } else { 0 }
        Height = if ($rig) { Get-IntOr $rig.Keys['monitor.height'] 0 } elseif ($shown) { [int]$shown.CurrentVerticalResolution } else { 0 }
        Refresh = if ($rig) { Get-IntOr $rig.Keys['monitor.refresh_hz'] 0 } elseif ($shown) { [int]$shown.CurrentRefreshRate } else { 0 }
        Plan = $plan
        Disk = $disk
        Agility = $agility
        DlssFiles = $nvFiles.Dlss
        DlssFg = $nvFiles.Fg
        DlssRr = $nvFiles.Rr
        Dlss5 = $dlss5.Present
        Dlss5Dir = $dlss5.Dir
        Sdl3 = $sdl3.Present
        Sdl3Dir = $sdl3.Dir
        Sdl3Pass = [bool]($sdl3.Dir -and $darnerDir -and $sdl3.Dir -ne $darnerDir)
        FeaturedMods = $featuredMods
        DlssPartial = $nvFiles.Partial
        StreamlineDir = $nvFiles.Dir
        StreamlinePass = $nvFiles.Pass
        FsrFiles = $amdFiles.Fg
        FsrUpscaler = $amdFiles.Upscaler
        FsrPartial = $amdFiles.Partial
        FidelityFxDir = $amdFiles.Dir
        FidelityFxPass = $amdFiles.Pass
        Leftover = @(Get-DarnerProcesses)
        Heavy = @(Get-HeavyApps)
    }
    $pc.Tier = if ($rig) { Get-IntOr $rig.Keys['tier'] 1 } else { Get-FallbackTier $pc }
    $pc.TierRange = if ($rig) { $rig.Keys['tier.range'] } else { '' }
    $pc.TierMeasured = [bool]($rig -and $rig.Keys['tier.measured'] -eq '1')
    $pc.ShaderHeap = $shaderHeap
    [pscustomobject]$pc
}

# NVIDIA's shader heap for darner.exe, as the driver applies it now (`darner nv-profile --status`, nvprofile.rs; no
# administrator needed). At the driver's 512 MiB it fills after some 2,000 pipelines and the device is lost
# (0x887A0005, no page fault, no kernel event); 1 or 2 GiB in a driver profile of darner.exe's own stops that.
# Null: not an NVIDIA card, a darner.exe without the command, or no answer.
function ConvertFrom-NvProfileStatus([string[]]$lines, [string]$exe = 'darner.exe') {
    foreach ($line in $lines) {
        if ($line -notlike "${exe}:*") { continue }
        if ($line -match 'shader heap (\d+) MiB') { return [pscustomobject]@{ MB = [int]$Matches[1]; Set = $true } }
        if ($line -match 'shader heap not set') { return [pscustomobject]@{ MB = 512; Set = $false } }
    }
    $null
}

function Get-ShaderHeap([string]$darner, $gpu) {
    if (-not $darner -or $gpu.Vendor -ne 'NVIDIA') { return $null }
    $k = Get-KnownSwitches $darner @('nv-profile', '--status')
    if (-not $k['nv-profile']) { return $null }
    $out = $null
    if ((Get-DarnerCliMode $darner) -eq 'run' -or -not $k['--status']) {
        try { $out = & $darner nv-profile 2>$null } catch { return $null }
    } else {
        try { $out = & $darner nv-profile --status 2>$null } catch { return $null }
        if ($LASTEXITCODE -ne 0) {
            try { $out = & $darner nv-profile 2>$null } catch { return $null }
        }
    }
    if ($LASTEXITCODE -ne 0) { return $null }
    ConvertFrom-NvProfileStatus @($out) (Split-Path -Leaf $darner)
}

# Whether the card runs DXR 1.1, as hardware ray tracing needs: darner.exe asks the card itself (`darner hardware-rt`,
# main.rs); an older darner.exe that cannot say: by the name (RTX, Radeon RX 6000 and later, Arc).
# The size darner nv-profile is asked for (it takes 1024 or 2048): 1 GiB on a card of 8 GB or less, as larp's README
# advises for those cards; 2 GiB above, where an RTX 4080 SUPER ran 68 min without a loss (#164).
function Get-NvHeapMB($gpu) {
    if ($gpu -and $gpu.VramMB -gt 0 -and $gpu.VramMB -le 8704) { return 1024 }
    2048
}

function Get-HwRt([string]$darner, $gpu, [int]$rtx) {
    $key = "$darner|$($gpu.Name)|$($gpu.Driver)"
    if ($script:HwRtCache -and $script:HwRtCache.Key -eq $key) { return $script:HwRtCache.Value }
    $v = $null
    if ($darner -and (Test-Path -LiteralPath $darner -PathType Leaf) -and (Get-DarnerCliMode $darner) -ne 'run') {
        $out = @()
        try { $out = @(& $darner 'hardware-rt' 2>$null) } catch { }
        if ($out -contains 'dxr 1.1') { $v = $true } elseif ($out -contains 'no dxr 1.1') { $v = $false }
    }
    if ($null -eq $v) {
        $n = ' ' + ([string]$gpu.Name -creplace '[^A-Za-z0-9]+', ' ').ToUpperInvariant() + ' '
        $v = [bool]($rtx -ge 20 -or $n -cmatch ' RX [6789][0-9]{3} | ARC ')
    }
    $script:HwRtCache = @{ Key = $key; Value = $v }
    $v
}

# Where the title keeps its saves (darner-core config.rs: DARNER_DATA_DIR, else <Darner folder>\data). A folder
# picked in SYSTEME wins, then DARNER_DATA_DIR set in Windows. Without either, saves left in
# %LOCALAPPDATA%\victory\data (a Victory folder that could not be moved at the rename, beside a Darner folder made
# since) are used rather than an empty new folder: the start would otherwise find no saves at all.
function Test-HasSaves([string]$dir) {
    [bool]($dir -and (Test-Path -LiteralPath $dir -PathType Container) -and @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Select-Object -First 1).Count)
}

function Get-DataDir {
    $picked = [string]$script:State.dataDir
    if ($picked -and (Test-Path -LiteralPath $picked -PathType Container)) { return [pscustomobject]@{ Path = $picked; Why = 'picked' } }
    if ($script:EnvDataDir) { return [pscustomobject]@{ Path = $script:EnvDataDir; Why = 'env' } }
    $own = Join-Path $vhome 'data'
    $oldHome = Get-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'victory') -Force -ErrorAction SilentlyContinue
    $old = Join-Path $env:LOCALAPPDATA 'victory\data'
    $oldValid = [bool]($oldHome -and -not ($oldHome.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-HasSaves $old))
    if (Test-HasSaves $own) {
        # An unpopulated darner\data stub (e.g. created by preload or settings.ini alone, with 0 SARC save slots)
        # must never shadow real SARC saves still living in %LOCALAPPDATA%\victory\data.
        if ($oldValid) {
            $oldSlots = @(Get-ChildItem -LiteralPath $old -Recurse -Filter 'SARC*' -ErrorAction SilentlyContinue | Select-Object -First 1).Count
            if ($oldSlots -gt 0 -and @(Get-ChildItem -LiteralPath $own -Recurse -Filter 'SARC*' -ErrorAction SilentlyContinue | Select-Object -First 1).Count -eq 0) {
                return [pscustomobject]@{ Path = $old; Why = 'victory' }
            }
        }
        return [pscustomobject]@{ Path = $own; Why = 'default' }
    }
    if ($oldValid) { return [pscustomobject]@{ Path = $old; Why = 'victory' } }
    [pscustomobject]@{ Path = $own; Why = 'default' }
}

# Reads GTA VI ASAV save headers (SARC*\v*\0): magic "ASAV" at 0x000, Unix timestamp uint64 at 0x020,
# UTF-16LE mission name at 0x028, completion percentage float32 at 0x158, slot uint32 at 0x15C.
function Read-SaveProgress([string]$dataDir) {
    $empty = [pscustomobject]@{ Found = $false; Percent = 0.0; Name = ''; Slot = -1; UpdatedAt = $null; SlotsCount = 0; Path = '' }
    if (-not $dataDir -or -not (Test-Path -LiteralPath $dataDir -PathType Container)) { return $empty }
    $sarcFiles = @(Get-ChildItem -LiteralPath $dataDir -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq '0' -and $_.Directory -and $_.Directory.Parent -and $_.Directory.Parent.Name -like 'SARC*' })
    if (-not $sarcFiles.Count) { return $empty }
    $best = $null
    $validCount = 0
    foreach ($f in $sarcFiles) {
        try {
            if ($f.Length -lt 0x160) { continue }
            $fs = [IO.File]::Open($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            $buf = New-Object byte[] 0x160
            try { $read = $fs.Read($buf, 0, $buf.Length) } finally { $fs.Dispose() }
            if ($read -lt 0x160) { continue }
            if ($buf[0] -ne 0x41 -or $buf[1] -ne 0x53 -or $buf[2] -ne 0x41 -or $buf[3] -ne 0x56) { continue }
            $pct = [double][BitConverter]::ToSingle($buf, 0x158)
            if ([double]::IsNaN($pct) -or [double]::IsInfinity($pct) -or $pct -lt 0.0 -or $pct -gt 100.5) { continue }
            $pct = [math]::Min(100.0, [math]::Max(0.0, $pct))
            $slot = [int][BitConverter]::ToUInt32($buf, 0x15C)
            $unix = [int64][BitConverter]::ToUInt64($buf, 0x20)
            $when = $f.LastWriteTime
            if ($unix -gt 1577836800 -and $unix -lt 2524608000) {
                try { $when = [DateTimeOffset]::FromUnixTimeSeconds($unix).LocalDateTime } catch { }
            }
            $rawName = [Text.Encoding]::Unicode.GetString($buf, 0x28, 256)
            $nul = $rawName.IndexOf([char]0)
            if ($nul -ge 0) { $rawName = $rawName.Substring(0, $nul) }
            $rawName = ($rawName -replace '[\x00-\x1F]+', ' ').Trim()
            $validCount++
            $cand = [pscustomobject]@{ Found = $true; Percent = $pct; Name = $rawName; Slot = $slot; UpdatedAt = $when; SortKey = $when.Ticks; SlotsCount = 0; Path = $f.FullName }
            if (-not $best -or $cand.SortKey -gt $best.SortKey) { $best = $cand }
        } catch { }
    }
    if (-not $best) { return $empty }
    $best.SlotsCount = $validCount
    $best
}

function Get-TotalPlaytimeSeconds($logs) {
    $total = 0.0
    foreach ($f in @($logs)) {
        if (-not $f) { continue }
        try {
            $dur = ($f.LastWriteTime - $f.CreationTime).TotalSeconds
            if ($dur -lt 15 -or $dur -gt 43200) {
                # Fallback to UTC timestamp encoded in darner-play-YYYYMMDD-HHMMSS-*.log
                if ($f.Name -match '(\d{8})-(\d{6})') {
                    $stUtc = [datetime]::ParseExact("$($Matches[1])$($Matches[2])", 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal)
                    $dur = ($f.LastWriteTimeUtc - $stUtc.ToUniversalTime()).TotalSeconds
                }
            }
            if ($dur -ge 15 -and $dur -le 43200) { $total += $dur }
        } catch { }
    }
    $total
}

function Extract-GamePhotoJpeg([string]$asavPath, [string]$cacheDir) {
    if (-not $asavPath -or -not (Test-Path -LiteralPath $asavPath -PathType Leaf)) { return '' }
    if (-not $cacheDir) { return '' }
    try {
        $fi = Get-Item -LiteralPath $asavPath
        New-Item -ItemType Directory -Force $cacheDir | Out-Null
        $outJpg = Join-Path $cacheDir ($fi.Name + '.jpg')
        if ((Test-Path -LiteralPath $outJpg -PathType Leaf) -and (Get-Item -LiteralPath $outJpg).LastWriteTimeUtc -ge $fi.LastWriteTimeUtc) {
            return $outJpg
        }
        $bytes = [IO.File]::ReadAllBytes($asavPath)
        if ($bytes.Length -lt 512) { return '' }
        $off = -1
        if ($bytes.Length -gt 400 -and $bytes[396] -eq 0xFF -and $bytes[397] -eq 0xD8 -and $bytes[398] -eq 0xFF) {
            $off = 396
        } else {
            $lim = [math]::Min(4096, $bytes.Length - 3)
            for ($i = 0; $i -lt $lim; $i++) {
                if ($bytes[$i] -eq 0xFF -and $bytes[$i + 1] -eq 0xD8 -and $bytes[$i + 2] -eq 0xFF) { $off = $i; break }
            }
        }
        if ($off -lt 0) { return '' }
        $len = $bytes.Length - $off
        $fs = [IO.File]::Create($outJpg)
        try { $fs.Write($bytes, $off, $len) } finally { $fs.Dispose() }
        [IO.File]::SetLastWriteTimeUtc($outJpg, $fi.LastWriteTimeUtc)
        return $outJpg
    } catch { return '' }
}

function Get-GalleryItems([string]$dataDir, [string]$customDir, [string]$cacheDir) {
    $items = New-Object Collections.Generic.List[object]
    $seenPaths = @{}

    # 1. In-game GTA VI phone photos (ASAV GA4* 16:9 widescreen preferred over GA8* square thumbnails)
    $storageDirs = New-Object Collections.Generic.List[string]
    if ($dataDir -and (Test-Path -LiteralPath $dataDir -PathType Container)) {
        Get-ChildItem -LiteralPath $dataDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $st = Join-Path $_.FullName 'storage'
            if (Test-Path -LiteralPath $st -PathType Container) { $storageDirs.Add($st) }
        }
    }
    $seenPhotoIds = @{}
    foreach ($stDir in $storageDirs) {
        $gaFiles = @(Get-ChildItem -LiteralPath $stDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^GA[48]\d+_\d+$' } |
            Sort-Object @{ Expression = { if ($_.Name -like 'GA4*') { 0 } else { 1 } } }, @{ Expression = { $_.LastWriteTimeUtc }; Descending = $true })
        foreach ($gf in $gaFiles) {
            $pidKey = if ($gf.Name -match '_(\d+)$') { $Matches[1] } else { $gf.Name }
            if ($seenPhotoIds.ContainsKey($pidKey)) { continue }
            $jpg = Extract-GamePhotoJpeg $gf.FullName $cacheDir
            if ($jpg) {
                $seenPhotoIds[$pidKey] = $true
                $items.Add([pscustomobject]@{
                    Path = $jpg; SourcePath = $gf.FullName; Name = $gf.Name; Kind = 'phone'
                    When = $gf.LastWriteTime; SizeKB = [int]([math]::Round((Get-Item -LiteralPath $jpg).Length / 1KB))
                })
            }
        }
    }

    # 2. PC screenshots (custom picked folder + Windows/OneDrive/NVIDIA/OBS capture folders)
    $scanDirs = New-Object Collections.Generic.List[object]
    if ($customDir -and (Test-Path -LiteralPath $customDir -PathType Container)) {
        $scanDirs.Add([pscustomobject]@{ Dir = $customDir; MatchAll = $true })
    }
    $stdDirs = @(
        (Join-Path $env:USERPROFILE 'Videos\Grand Theft Auto VI'),
        (Join-Path $env:USERPROFILE 'Pictures\Screenshots'),
        (Join-Path $env:USERPROFILE 'OneDrive\Images\Captures d''écran'),
        (Join-Path $env:USERPROFILE 'OneDrive\Pictures\Screenshots'),
        (Join-Path $env:USERPROFILE 'Videos\Captures'),
        (Join-Path $env:USERPROFILE 'OneDrive\Vidéos\Captures')
    )
    foreach ($sd in $stdDirs) {
        if ($sd -and (Test-Path -LiteralPath $sd -PathType Container)) {
            $isDedicated = ($sd -like '*Grand Theft Auto*')
            $scanDirs.Add([pscustomobject]@{ Dir = $sd; MatchAll = $isDedicated })
        }
    }
    $pcFiles = New-Object Collections.Generic.List[object]
    foreach ($entry in $scanDirs) {
        $imgs = @(Get-ChildItem -LiteralPath $entry.Dir -File -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Extension -match '^\.(png|jpg|jpeg|webp)$' -and
                ($entry.MatchAll -or $_.Name -match '(?i)(gta|darner|victory|vodka|vice|scarlett|screenshot|capture)')
            } | Sort-Object LastWriteTime -Descending | Select-Object -First 40)
        foreach ($im in $imgs) {
            $k = $im.FullName.ToLowerInvariant()
            if ($seenPaths.ContainsKey($k)) { continue }
            $seenPaths[$k] = $true
            $pcFiles.Add([pscustomobject]@{
                Path = $im.FullName; SourcePath = $im.FullName; Name = $im.Name; Kind = 'pc'
                When = $im.LastWriteTime; SizeKB = [int]([math]::Round($im.Length / 1KB))
            })
        }
    }
    foreach ($pf in ($pcFiles | Sort-Object When -Descending | Select-Object -First 40)) { $items.Add($pf) }
    @($items | Sort-Object When -Descending | Select-Object -First 64)
}

function Get-SaveBackupSlots([string]$backupRoot) {
    if (-not $backupRoot -or -not (Test-Path -LiteralPath $backupRoot -PathType Container)) { return @() }
    $slots = @()
    foreach ($dir in @(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 20)) {
        $metaFile = Join-Path $dir.FullName 'meta.json'
        $label = $dir.Name
        $pct = $null
        $mission = ''
        $when = $dir.LastWriteTime
        if (Test-Path -LiteralPath $metaFile -PathType Leaf) {
            try {
                $m = Get-Content -LiteralPath $metaFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($m.label) { $label = [string]$m.label }
                if ($null -ne $m.percent) { $pct = [double]$m.percent }
                if ($m.mission) { $mission = [string]$m.mission }
                if ($m.createdAt) { try { $when = [datetime]::Parse([string]$m.createdAt) } catch { } }
            } catch { }
        }
        if ($null -eq $pct -or -not $mission) {
            $sp = Read-SaveProgress $dir.FullName
            if ($sp.Found) {
                if ($null -eq $pct) { $pct = $sp.Percent }
                if (-not $mission) { $mission = $sp.Name }
            }
        }
        $bytes = (Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        $slots += [pscustomobject]@{
            Path = $dir.FullName; FolderName = $dir.Name; Label = $label
            Percent = $pct; Mission = $mission; When = $when; SizeMB = [double]$bytes / 1MB
        }
    }
    @($slots)
}

function Invoke-IntegrityScan([string]$gameExe, [string]$darnerExe, [string]$vhomeDir, [string]$runnerDir, $pc, [string]$modsDir = '') {
    $results = New-Object Collections.Generic.List[object]

    # 1. GTA VI 12 .rpf + 5 Xbox DLLs
    if (-not $gameExe -or -not (Test-Path -LiteralPath $gameExe -PathType Leaf)) {
        $results.Add([pscustomobject]@{ Id = 'rpf'; Status = 'fix'; Detail = (T 'verify.rpf_nogame'); Fixable = $false })
    } else {
        $rpf = Test-GameRpfPack $gameExe
        if ($rpf.Ok) { $results.Add([pscustomobject]@{ Id = 'rpf'; Status = 'ok'; Detail = (T 'verify.rpf_ok'); Fixable = $false }) }
        else { $results.Add([pscustomobject]@{ Id = 'rpf'; Status = 'fix'; Detail = (T 'verify.rpf_missing' (($rpf.Missing | Select-Object -First 4) -join ', ')); Fixable = $false }) }
    }

    # 2. darner.exe PE validity
    $exeOk = $false; $exeMB = 0.0
    if ($darnerExe -and (Test-Path -LiteralPath $darnerExe -PathType Leaf)) {
        try {
            $fi = Get-Item -LiteralPath $darnerExe
            $exeMB = $fi.Length / 1MB
            $fs = [IO.File]::OpenRead($darnerExe)
            $mz = New-Object byte[] 2
            try { [void]$fs.Read($mz, 0, 2) } finally { $fs.Dispose() }
            $exeOk = ($mz[0] -eq 0x4D -and $mz[1] -eq 0x5A -and $fi.Length -ge 15MB)
        } catch { }
    }
    if ($exeOk) { $results.Add([pscustomobject]@{ Id = 'exe'; Status = 'ok'; Detail = (T 'verify.exe_ok' $exeMB); Fixable = $false }) }
    else { $results.Add([pscustomobject]@{ Id = 'exe'; Status = 'fix'; Detail = (T 'verify.exe_bad'); Fixable = $false }) }

    # 3. GPU & controller components
    $missingComp = if ($pc) { @(Get-MissingComponents $pc) } else { @() }
    if ($missingComp.Count -eq 0) {
        $results.Add([pscustomobject]@{ Id = 'gpu'; Status = 'ok'; Detail = (T 'verify.gpu_ok'); Fixable = $false })
    } else {
        $names = ($missingComp | ForEach-Object { $_.Name }) -join ', '
        $results.Add([pscustomobject]@{ Id = 'gpu'; Status = 'warn'; Detail = (T 'verify.gpu_missing' $names); Fixable = $true; MissingIds = @($missingComp | ForEach-Object { $_.Id }) })
    }

    # 4. Mod integrity & conflicts (duplicate ViceHook.dll, corrupt/0-byte DLL/ASI, known crasher vi-emotes-pose 1.0.59)
    if (-not $modsDir) { $modsDir = Join-Path $vhomeDir 'mods' }
    $gameModsDir = if ($gameExe) { Join-Path (Split-Path $gameExe -Parent) 'mods' } else { '' }
    $dupVh = ($gameModsDir -and (Test-Path -LiteralPath (Join-Path $modsDir 'ViceHook.dll')) -and (Test-Path -LiteralPath (Join-Path $gameModsDir 'ViceHook.dll')))
    $badFiles = New-Object Collections.Generic.List[string]
    if (Test-Path -LiteralPath $modsDir -PathType Container) {
        foreach ($mf in @(Get-ChildItem -LiteralPath $modsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.dll', '.asi' })) {
            try {
                if ($mf.Length -lt 1024) { $badFiles.Add($mf.FullName); continue }
                $fs = [IO.File]::OpenRead($mf.FullName)
                $mz = New-Object byte[] 2
                try { [void]$fs.Read($mz, 0, 2) } finally { $fs.Dispose() }
                if ($mz[0] -ne 0x4D -or $mz[1] -ne 0x5A) { $badFiles.Add($mf.FullName) }
            } catch { }
        }
    }
    $visePlugDir = Join-Path $runnerDir 'plugins'
    $poseCrasher = ''
    $poseAsi = Join-Path $visePlugDir 'vi-emotes-pose.asi'
    if (Test-Path -LiteralPath $poseAsi -PathType Leaf) {
        try {
            $pv = [string](Get-Item -LiteralPath $poseAsi).VersionInfo.FileVersion
            if ($pv -match '^1\.0\.59\b') { $poseCrasher = $poseAsi }
        } catch { }
    }
    if ($dupVh) {
        $results.Add([pscustomobject]@{ Id = 'mods'; Status = 'fix'; Detail = (T 'verify.mods_dup'); Fixable = $true; DupVhPath = (Join-Path $gameModsDir 'ViceHook.dll'); BadFiles = @($badFiles) })
    } elseif ($badFiles.Count -gt 0 -or $poseCrasher) {
        $badNames = @($badFiles | ForEach-Object { Split-Path $_ -Leaf })
        if ($poseCrasher) { $badNames += 'vi-emotes-pose.asi (v1.0.59 crash)' }
        $results.Add([pscustomobject]@{ Id = 'mods'; Status = 'fix'; Detail = (T 'verify.mods_bad' ($badNames -join ', ')); Fixable = $true; BadFiles = @($badFiles); PoseCrasher = $poseCrasher })
    } else {
        $results.Add([pscustomobject]@{ Id = 'mods'; Status = 'ok'; Detail = (T 'verify.mods_ok'); Fixable = $false })
    }

    # 5. VISE overlay config check (required for VI-Emotes / WebShooters HUDs under DLSS FG)
    $scriptsDir = Join-Path $runnerDir 'scripts'
    $needsViseHud = (Test-Path -LiteralPath (Join-Path $scriptsDir 'vi_emotes.luau')) -or (Test-Path -LiteralPath (Join-Path $scriptsDir 'web_swing.luau'))
    $viseIni = Join-Path $runnerDir 'vise.ini'
    $viseFixNeeded = $false
    if ($needsViseHud -and (Test-Path -LiteralPath $viseIni -PathType Leaf)) {
        try {
            $iniTxt = Get-Content -LiteralPath $viseIni -Raw -Encoding UTF8
            $ovOk = ($iniTxt -match '(?mi)^\s*enable_overlay\s*=\s*true\b')
            $fgOk = ($iniTxt -match '(?mi)^\s*frame_gen_compat\s*=\s*off\b')
            if (-not $ovOk -or -not $fgOk) { $viseFixNeeded = $true }
        } catch { }
    }
    if ($viseFixNeeded) {
        $results.Add([pscustomobject]@{ Id = 'vise'; Status = 'warn'; Detail = (T 'verify.vise_fix'); Fixable = $true; ViseIni = $viseIni })
    } else {
        $results.Add([pscustomobject]@{ Id = 'vise'; Status = 'ok'; Detail = (T 'verify.vise_ok'); Fixable = $false })
    }

    # 6. Saves readability
    $sp = Read-SaveProgress (Get-DataDir).Path
    if ($sp.Found) {
        $results.Add([pscustomobject]@{ Id = 'saves'; Status = 'ok'; Detail = (T 'verify.saves_ok' $sp.Percent $sp.Name $sp.SlotsCount); Fixable = $false })
    } else {
        $results.Add([pscustomobject]@{ Id = 'saves'; Status = 'ok'; Detail = (T 'verify.saves_new'); Fixable = $false })
    }

    @($results)
}

function Invoke-IntegrityRepair($scanItems, [string]$runnerDir) {
    $fixed = 0
    $queueComp = @()
    foreach ($it in @($scanItems)) {
        if (-not $it.Fixable) { continue }
        if ($it.Id -eq 'mods') {
            if ($it.DupVhPath -and (Test-Path -LiteralPath $it.DupVhPath -PathType Leaf)) {
                Move-Item -LiteralPath $it.DupVhPath -Destination ($it.DupVhPath + '.dup.bak') -Force -ErrorAction SilentlyContinue
                $fixed++
            }
            foreach ($bf in @($it.BadFiles)) {
                if ($bf -and (Test-Path -LiteralPath $bf -PathType Leaf)) {
                    Move-Item -LiteralPath $bf -Destination ($bf + '.corrupt.bak') -Force -ErrorAction SilentlyContinue
                    $fixed++
                }
            }
            if ($it.PoseCrasher -and (Test-Path -LiteralPath $it.PoseCrasher -PathType Leaf)) {
                Move-Item -LiteralPath $it.PoseCrasher -Destination ($it.PoseCrasher + '.crash1059.bak') -Force -ErrorAction SilentlyContinue
                $fixed++
            }
        } elseif ($it.Id -eq 'vise' -and $it.ViseIni -and (Test-Path -LiteralPath $it.ViseIni -PathType Leaf)) {
            $bak = $it.ViseIni + '.bak-repair'
            if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $it.ViseIni -Destination $bak -Force }
            $txt = Get-Content -LiteralPath $it.ViseIni -Raw -Encoding UTF8
            if ($txt -match '(?mi)^\s*enable_overlay\s*=') { $txt = [regex]::Replace($txt, '(?mi)^\s*enable_overlay\s*=\s*\S+', 'enable_overlay = true') }
            else { $txt = $txt.TrimEnd() + "`r`nenable_overlay = true`r`n" }
            if ($txt -match '(?mi)^\s*frame_gen_compat\s*=') { $txt = [regex]::Replace($txt, '(?mi)^\s*frame_gen_compat\s*=\s*\S+', 'frame_gen_compat = off') }
            else { $txt = $txt.TrimEnd() + "`r`nframe_gen_compat = off`r`n" }
            [IO.File]::WriteAllText($it.ViseIni, $txt, [Text.UTF8Encoding]::new($false))
            $fixed++
        } elseif ($it.Id -eq 'gpu' -and $it.MissingIds) {
            $queueComp += @($it.MissingIds)
        }
    }
    [pscustomobject]@{ Fixed = $fixed; QueueComponents = @($queueComp | Select-Object -Unique) }
}

# The environment a start hands darner.exe: DARNER_DATA_DIR as Get-DataDir says, DARNER_STREAMLINE_DIR and
# DARNER_FIDELITYFX_DIR when NVIDIA's or AMD's files are only in this source's folders (Find-Streamline). Each goes
# back to Windows' own value, or none, when it is not needed any more.
function Set-EnvValue([string]$name, [string]$value) {
    if ($value) { Set-Item -Path "Env:$name" -Value $value } else { Remove-Item -Path "Env:$name" -ErrorAction SilentlyContinue }
}

function Set-StartEnvironment($data, $pc) {
    Set-EnvValue 'DARNER_DATA_DIR' $(if ($data.Why -in 'picked', 'victory') { $data.Path } else { $script:EnvDataDir })
    # Mirror the active save folder to LARP_DATA_DIR for native mods (e.g. Homestead) that resolve saves via LARP_DATA_DIR; darner.exe ignores it.
    Set-EnvValue 'LARP_DATA_DIR' $(if ($data -and $data.Path) { $data.Path } else { $script:EnvLarpDataDir })
    # Pass is only set when the files were found nowhere else, Windows' own folder included (it can name one without
    # them): then this source's folder goes first. DARNER_DLSS_PATH / DARNER_FSR_PATH cover the run --execute engine.
    Set-EnvValue 'DARNER_STREAMLINE_DIR' $(if ($pc -and $pc.StreamlinePass) { $pc.StreamlineDir } else { $script:EnvStreamline })
    Set-EnvValue 'DARNER_DLSS_PATH' $(if ($pc -and $pc.StreamlinePass) { $pc.StreamlineDir } else { $script:EnvDlssPath })
    Set-EnvValue 'DARNER_FIDELITYFX_DIR' $(if ($pc -and $pc.FidelityFxPass) { $pc.FidelityFxDir } else { $script:EnvFidelityFx })
    Set-EnvValue 'DARNER_FSR_PATH' $(if ($pc -and $pc.FidelityFxPass) { $pc.FidelityFxDir } else { $script:EnvFsrPath })
    Set-EnvValue 'DARNER_SDL_PATH' $(if ($pc -and $pc.Sdl3Pass) { $pc.Sdl3Dir } else { $script:EnvSdlPath })
    $jfOn = [bool]($pc -and $pc.PSObject.Properties['FeaturedMods'] -and @($pc.FeaturedMods | Where-Object { $_.Id -eq 'jfcontrols' -and $_.Enabled }).Count -gt 0)
    if ($jfOn) {
        $noCtrlDir = Join-Path $(if ($modsHome) { $modsHome } else { Join-Path $vhome 'mods' }) 'native-input'
        $noCtrl = Join-Path $noCtrlDir 'darner-no-controls.ini'
        try {
            New-Item -ItemType Directory -Force $noCtrlDir | Out-Null
            if (-not (Test-Path -LiteralPath $noCtrl -PathType Leaf)) {
                [System.IO.File]::WriteAllText($noCtrl, "enabled = 0`r`nkeyboard_driving = 0`r`n", [Text.UTF8Encoding]::new($false))
            }
            Set-EnvValue 'DARNER_CONTROLS_INI' $noCtrl
        } catch { Set-EnvValue 'DARNER_CONTROLS_INI' $script:EnvControlsIni }
    } else {
        Set-EnvValue 'DARNER_CONTROLS_INI' $script:EnvControlsIni
    }
}

# The DARNER_ switches this darner.exe knows: their names are in its bytes. A pack's switch that a build does not
# have (an older release, a branch without that change) is left out of the start and shown as such, rather than
# passed for nothing. Only a name found nowhere in the exe counts as unknown; a darner.exe that cannot be read
# knows them all.
# A name not followed by more of a name (DARNER_HW_RT inside DARNER_HW_RT_LIFT does not count). Rust keeps its
# strings back to back, without a 0 between them: another switch name right after still ends it.
function Test-WholeName([string]$text, [string]$name, [bool]$eof = $true) {
    $i = $text.IndexOf($name, [StringComparison]::Ordinal)
    while ($i -ge 0) {
        $end = $i + $name.Length
        # Mid-stream chunk: defer matches too close to the tail so the next chunk's overlap sees the trailing bytes.
        if (-not $eof -and $end + 7 -gt $text.Length) { return $false }
        if ($end -ge $text.Length -or $text[$end] -cnotmatch '[A-Z0-9_]' -or
            [string]::CompareOrdinal($text, $end, 'DARNER_', 0, 7) -eq 0) { return $true }
        $i = $text.IndexOf($name, $i + 1, [StringComparison]::Ordinal)
    }
    $false
}

function Get-KnownSwitches([string]$darner, [string[]]$names) {
    $r = @{}
    $item = if ($darner) { Get-Item -LiteralPath $darner -ErrorAction SilentlyContinue } else { $null }
    if (-not $item) { foreach ($n in $names) { $r[$n] = $true }; return $r }
    $key = "$($item.FullName)|$($item.Length)|$($item.LastWriteTimeUtc.Ticks)"
    $c = $script:KnownCache
    if (-not $c -or $c.Key -ne $key) { $c = @{ Key = $key; Names = @{} }; $script:KnownCache = $c }
    $todo = @($names | Where-Object { $_ -and -not $c.Names.ContainsKey($_) } | Select-Object -Unique)
    if ($todo.Count) {
        # Stream in 4 MB chunks with 256-byte overlap: a 300+ MB darner.exe with embedded DLSS models stays under 15 MB RAM.
        $pending = New-Object Collections.Generic.List[string]
        foreach ($n in $todo) { $pending.Add($n); $c.Names[$n] = $false }
        $readOk = $false
        $fs = $null
        try {
            $enc = [Text.Encoding]::GetEncoding(28591)
            $fs = [IO.File]::OpenRead($item.FullName)
            $chunk = 4MB
            $overlap = 256
            $buf = New-Object byte[] ($chunk + $overlap)
            $tailLen = 0
            $len = $fs.Length
            while ($pending.Count -gt 0) {
                $n = $fs.Read($buf, $tailLen, $chunk)
                if ($n -le 0) { break }
                $total = $tailLen + $n
                $eof = ($fs.Position -ge $len)
                $text = $enc.GetString($buf, 0, $total)
                for ($j = $pending.Count - 1; $j -ge 0; $j--) {
                    if (Test-WholeName $text $pending[$j] $eof) {
                        $c.Names[$pending[$j]] = $true
                        $pending.RemoveAt($j)
                    }
                }
                if ($eof) { break }
                $tailLen = [math]::Min($overlap, $total)
                [Array]::Copy($buf, $total - $tailLen, $buf, 0, $tailLen)
            }
            $readOk = $true
        } catch { } finally { if ($fs) { $fs.Dispose() } }
        if (-not $readOk) { foreach ($n in $todo) { $c.Names[$n] = $true } }
    }
    foreach ($n in $names) { if ($n) { $r[$n] = [bool]$c.Names[$n] } }
    $r
}

# Which CLI this darner.exe speaks: 'run' (v2026.12.14+ engine: `run <game> --execute --console ...` + env vars)
# or 'play' (legacy engine: `play <game> --res ... --set KEY=VAL`). Missing exe defaults to 'play'.
function Get-DarnerCliMode([string]$darner) {
    if (-not $darner -or -not (Test-Path -LiteralPath $darner -PathType Leaf)) { return 'play' }
    $k = Get-KnownSwitches $darner @('DARNER_UPSCALER', 'DARNER_FRAME_GENERATION')
    if ($k['DARNER_UPSCALER'] -and $k['DARNER_FRAME_GENERATION']) { 'run' } else { 'play' }
}

# ---------------------------------------------------------------------------------------------------------------
# The F1 menu's own rows (`darner menu-items`) and its restarts (DARNER_MENU_RESTART_FILE)
# ---------------------------------------------------------------------------------------------------------------
# darner.exe prints every F1 row as JSON: the variable, its page and the page's name, its name, the values it
# takes with their names, whether a change applies at once, and the lines that say what it does
# (crates\darner-gpu\src\host\menu.rs items_json). This window writes DARNER_MENU_* rows into
# darner-settings.txt before each start (Write-SettingsRows); read from the exe, those rows are checked against
# what this build's menu really takes, instead of against a list held here that drifts at every build. An older
# darner.exe has no such command: everything below then gives $null and the rows are written as before.

# The JSON as a table, variable -> the row. The values keep their order; '' (not set, the build's own default)
# is one of them.
function ConvertFrom-MenuItems([string]$json) {
    if (-not $json) { return $null }
    $o = $null
    try { $o = $json | ConvertFrom-Json } catch { $o = $null }
    if (-not $o -or -not $o.items) { return $null }
    $r = @{}
    foreach ($it in @($o.items)) {
        if (-not $it.var) { continue }
        $r[[string]$it.var] = @{
            Var = [string]$it.var; Page = [string]$it.page; PageLabel = [string]$it.page_label
            Label = [string]$it.label; Live = [bool]$it.live
            Values = @(@($it.values) | ForEach-Object { [string]$_.value })
            ValueLabels = @(@($it.values) | ForEach-Object { [string]$_.label })
            Help = @(@($it.help) | ForEach-Object { [string]$_ })
        }
    }
    if (-not $r.Count) { return $null }
    $r
}

# `darner menu-items`, asked once per darner.exe (its path, size and time, as Get-KnownSwitches does).
function Get-MenuItems([string]$darner) {
    if (-not $darner) { return $null }
    if ((Get-DarnerCliMode $darner) -eq 'run') { return $null }
    $item = Get-Item -LiteralPath $darner -ErrorAction SilentlyContinue
    if (-not $item) { return $null }
    $key = "$($item.FullName)|$($item.Length)|$($item.LastWriteTimeUtc.Ticks)"
    $c = $script:MenuItemsCache
    if ($c -and $c.Key -eq $key) { return $c.Items }
    $out = $null; $code = 1
    try { $out = & $darner menu-items 2>$null; $code = $LASTEXITCODE } catch { $out = $null; $code = 1 }
    $items = if ($code -eq 0) { ConvertFrom-MenuItems (($out | Out-String)) } else { $null }
    $script:MenuItemsCache = @{ Key = $key; Items = $items }
    $items
}

# What the rows about to be written look like to this build's menu: a row it does not have, or a value it does
# not take, is a drift between this window and darner.exe. One note per problem, nothing when every row is
# known. ($items $null: an older darner.exe, nothing to check against.)
function Test-MenuRows($rows, $items) {
    $notes = New-Object Collections.Generic.List[object]
    if (-not $items -or -not $rows) { return $notes }
    foreach ($k in $rows.Keys) {
        $name = [string]$k
        $it = $items[$name]
        if (-not $it) { $notes.Add([pscustomobject]@{ Var = $name; Kind = 'unknown'; Value = [string]$rows[$k]; Takes = @() }); continue }
        $v = [string]$rows[$k]
        if (@($it.Values).Count -and @($it.Values) -notcontains $v) {
            $notes.Add([pscustomobject]@{ Var = $name; Kind = 'value'; Value = $v; Takes = @($it.Values) })
        }
    }
    $notes
}

# With DARNER_MENU_RESTART_FILE set, SAVE AND RESTART, PRELOAD SHADERS, CLEAR SHADER CACHE and the warm-up
# restart write `play`, `preload` or `clear` to that file and end the game, instead of opening a console that
# starts a second one (host\menu.rs restart_as). This window waits on the game anyway (Watch-Game), so it does
# what was asked and starts the game again. A darner.exe without the variable in its bytes never writes the
# file, and the variable is not set for it: those rows would otherwise end the game without starting it again.
function Get-RestartFile { Join-Path $vhome 'launcher-restart.txt' }

# The word the game left, or $null for no file, an empty one, or anything else. The file goes with the reading,
# so a word is acted on once even if the start that follows fails.
function Read-RestartWord([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $word = ''
    try { $word = ([IO.File]::ReadAllText($path)).Trim().ToLowerInvariant() } catch { $word = '' }
    Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    # The three words host\menu.rs writes (Then::word); kept here, not in a variable of the script, so
    # the tests of this function test this list (scripts\tests\launcher.Tests.ps1 loads the functions alone).
    if (@('play', 'preload', 'clear') -contains $word) { $word } else { $null }
}

# What CLEAR SHADER CACHE takes out of the cache folder: only what darner.exe puts there for shaders (play.rs:
# shaders, pipelines; the translator stamp). The folder can be one picked in F1 that held other files before
# (folders.rs keeps a full folder as it is), so the rest is left alone.
function Get-ShaderCacheParts([string]$cache) {
    if (-not $cache) { return @() }
    @('shaders', 'pipelines', 'translator.txt' | ForEach-Object { Join-Path $cache $_ } | Where-Object { Test-Path -LiteralPath $_ })
}

# ---------------------------------------------------------------------------------------------------------------
# -Test: the checks that need no PC, no window and no darner.exe
# ---------------------------------------------------------------------------------------------------------------
# `.\scripts\launcher.ps1 -Test` reads this file and the Pester file with PowerShell's own parser, then runs the
# functions above against fixtures written here. It is the one command to run after touching this script;
# scripts\tests\launcher.Tests.ps1 has the rest (Invoke-Pester).
if ($Test) {
    $fails = New-Object Collections.Generic.List[string]
    function Confirm-That([string]$name, [bool]$ok, [string]$saw = '') {
        if ($ok) { Write-Host ('  [ ok ] ' + $name) -ForegroundColor Green }
        else { Write-Host ('  [FAIL] ' + $name + $(if ($saw) { '  -> ' + $saw } else { '' })) -ForegroundColor Red; $fails.Add($name) }
    }
    Write-Host 'launcher.ps1 -Test' -ForegroundColor Cyan

    foreach ($f in @($PSCommandPath, (Join-Path $PSScriptRoot 'tests\launcher.Tests.ps1'))) {
        if (-not (Test-Path -LiteralPath $f)) { Confirm-That ("parses: $(Split-Path $f -Leaf)") $false 'not found'; continue }
        $errs = $null; $toks = $null
        [void][Management.Automation.Language.Parser]::ParseFile($f, [ref]$toks, [ref]$errs)
        Confirm-That ("parses: $(Split-Path $f -Leaf)") (@($errs).Count -eq 0) (@($errs) | Select-Object -First 1 | ForEach-Object { $_.Message })
    }
    # Non-ASCII in this file would be read as ANSI by Windows PowerShell 5.1 (no BOM, see the head of the file).
    $bytes = [IO.File]::ReadAllBytes($PSCommandPath)
    Confirm-That 'this file is ASCII only' (-not (@($bytes | Where-Object { $_ -gt 127 }).Count))

    $json = '{"items":[' +
        '{"var":"DARNER_MENU_RT","page":"video","page_label":"VIDEO","label":"RAY TRACING","live":false,' +
          '"values":[{"value":"off","label":"OFF"},{"value":"software","label":"IN SHADERS"},{"value":"hardware","label":"ON THE CARD"}],' +
          '"help":["What the rays are traced by.",""]},' +
        '{"var":"DARNER_MENU_FPS","page":"video","page_label":"VIDEO","label":"FRAMES A SECOND","live":true,' +
          '"values":[{"value":"","label":"BUILD DEFAULT"},{"value":"30","label":"30"},{"value":"60","label":"60"}],"help":[]}]}'
    $items = ConvertFrom-MenuItems $json
    Confirm-That 'menu-items: two rows read' ($items -and $items.Count -eq 2) ("count=$($items.Count)")
    Confirm-That 'menu-items: values in order' ($items -and (($items['DARNER_MENU_RT'].Values -join ',') -eq 'off,software,hardware')) ($items['DARNER_MENU_RT'].Values -join ',')
    Confirm-That 'menu-items: live and labels' ($items -and $items['DARNER_MENU_FPS'].Live -and $items['DARNER_MENU_RT'].Label -eq 'RAY TRACING')
    Confirm-That 'menu-items: the empty value is a value' ($items -and ($items['DARNER_MENU_FPS'].Values -contains ''))
    Confirm-That 'menu-items: help lines without the empty one' ($items -and $items['DARNER_MENU_RT'].Help.Count -eq 2)
    Confirm-That 'menu-items: rubbish gives nothing' ($null -eq (ConvertFrom-MenuItems 'not json'))
    Confirm-That 'menu-items: no items gives nothing' ($null -eq (ConvertFrom-MenuItems '{"items":[]}'))

    $good = [ordered]@{ DARNER_MENU_RT = 'hardware'; DARNER_MENU_FPS = '30' }
    Confirm-That 'rows: all known, no note' (@(Test-MenuRows $good $items).Count -eq 0)
    $bad = [ordered]@{ DARNER_MENU_RT = 'dxr2'; DARNER_MENU_NOPE = 'x' }
    $n = @(Test-MenuRows $bad $items)
    Confirm-That 'rows: a bad value and an unknown row' ($n.Count -eq 2) ("count=$($n.Count)")
    Confirm-That 'rows: the bad value says what the menu takes' ((($n | Where-Object Kind -eq 'value').Takes -join ',') -eq 'off,software,hardware')
    Confirm-That 'rows: the unknown row is named' ((($n | Where-Object Kind -eq 'unknown').Var) -eq 'DARNER_MENU_NOPE')
    Confirm-That 'rows: an older darner.exe is not checked' (@(Test-MenuRows $good $null).Count -eq 0)

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('launcher-test-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    try {
        $f = Join-Path $tmp 'restart.txt'
        Confirm-That 'restart: no file, no word' ($null -eq (Read-RestartWord $f))
        foreach ($w in 'play', 'preload', 'clear') {
            [IO.File]::WriteAllText($f, "  $($w.ToUpperInvariant())`r`n")
            Confirm-That "restart: $w read whatever the case and the spaces" ((Read-RestartWord $f) -eq $w)
            Confirm-That "restart: the file goes with the reading ($w)" (-not (Test-Path -LiteralPath $f))
        }
        [IO.File]::WriteAllText($f, 'format-c')
        Confirm-That 'restart: another word is no word' ($null -eq (Read-RestartWord $f))
        Confirm-That 'restart: and its file goes too' (-not (Test-Path -LiteralPath $f))
        [IO.File]::WriteAllText($f, '')
        Confirm-That 'restart: an empty file is no word' ($null -eq (Read-RestartWord $f))

        Confirm-That 'cache: nothing in an empty folder' (@(Get-ShaderCacheParts $tmp).Count -eq 0)
        New-Item -ItemType Directory -Force (Join-Path $tmp 'shaders') | Out-Null
        [IO.File]::WriteAllText((Join-Path $tmp 'translator.txt'), 'x')
        [IO.File]::WriteAllText((Join-Path $tmp 'saves.db'), 'x')
        $parts = @(Get-ShaderCacheParts $tmp)
        Confirm-That 'cache: the shader parts that are there, and only those' ($parts.Count -eq 2) (($parts | Split-Path -Leaf) -join ',')
        Confirm-That 'cache: another file of the folder is left alone' (-not (@($parts | Split-Path -Leaf) -contains 'saves.db'))
        Confirm-That 'cache: no folder, nothing' (@(Get-ShaderCacheParts '').Count -eq 0)

        $builtins = Get-BuiltinPresets
        Confirm-That 'presets: five built-in presets exist' ($builtins.Count -eq 5) ("count=$($builtins.Count)")
        $script:State = @{ auto = $true; configs = @{}; packs = @{}; extra = '' }
        Confirm-That 'presets: Use-NamedConfig loads eco-8gb' ((Use-NamedConfig 'eco-8gb') -and (-not $script:State.auto) -and $script:State.config -eq 'eco-8gb')
        Confirm-That 'presets: Use-NamedConfig loads ddr4-1080p-sx' ((Use-NamedConfig 'ddr4-1080p-sx') -and $script:State.profile.console -eq 'series-x' -and $script:State.profile.res -eq '1080' -and $script:State.profile.rt -eq 'off' -and $script:State.profile.fps -eq 30)
        Confirm-That 'presets: Use-NamedConfig loads rtx4080-1440-rt' ((Use-NamedConfig 'rtx4080-1440-rt') -and $script:State.profile.rt -eq 'hardware' -and $script:State.profile.fps -eq 60)
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

    Write-Host ''
    if ($fails.Count) { Write-Host ("$($fails.Count) failed: " + ($fails -join '; ')) -ForegroundColor Red; exit 1 }
    Write-Host 'all green' -ForegroundColor Green
    exit 0
}

# The tier rule of crates\darner-gpu\src\rig.rs, for a darner.exe without `rig --keys`.
function Get-FallbackTier($pc) {
    $gb = $pc.Gpu.BudgetMB / 1024
    $t = if ($gb -lt 5.5) { 0 } elseif ($gb -lt 9) { 1 } elseif ($gb -lt 14) { 2 } elseif ($gb -lt 20) { 3 } else { 4 }
    if ($pc.RamGB -le 16.5) { $t = [math]::Min($t, 1) }
    if ($pc.Gpu.Laptop) { $t = [math]::Min($t, 1) }
    if ($pc.Rtx -lt 40) { $t = [math]::Min($t, 2) }
    $t
}

# The PC as rows of (label, value), for AUTO-CONFIG and -Check.
function Get-PcRows($pc) {
    $g = $pc.Gpu
    $dlss = if ($pc.DlssFiles) { T 'pc.present' } else { T 'pc.absent' }
    $fsr = if ($pc.FsrFiles) { T 'pc.present' } else { T 'pc.absent' }
    $disk = if ($pc.Disk) { T 'pc.disk_value' $pc.Disk.Letter $(if ($pc.Disk.Media -and $pc.Disk.Media -ne 'Unspecified') { $pc.Disk.Media } else { '' }) $pc.Disk.Bus $pc.Disk.FreeGB } else { T 'pc.no_game' }
    $ram = if ($pc.RamSpeed) { T 'pc.ram_value' $pc.RamGB $pc.RamSticks $pc.RamSpeed } else { T 'pc.ram_value_nospeed' $pc.RamGB }
    $tier = if ($pc.TierRange) { T 'pc.tier_value' $pc.Tier $pc.TierRange } else { [string]$pc.Tier }
    @(
        , @((T 'pc.card'), (T 'pc.card_value' $g.Name ($g.VramMB / 1024) ($g.BudgetMB / 1024)))
        , @((T 'pc.driver'), $(if ($g.Driver) { $g.Driver } else { '-' }))
        , @((T 'pc.screen'), (T 'pc.screen_value' $pc.Width $pc.Height $pc.Refresh))
        , @((T 'pc.hags'), $(if ($pc.Hags) { T 'common.on' } else { T 'common.off' }))
        , @((T 'pc.rebar'), $(if ($pc.Rebar -eq 'on') { T 'common.on' } elseif ($pc.Rebar -eq 'off') { T 'common.off' } else { '-' }))
        , @((T 'pc.cpu'), (T 'pc.cpu_value' $pc.CpuName $pc.Cores $pc.Threads))
        , @((T 'pc.ram'), $ram)
        , @((T 'pc.free'), (T 'pc.free_value' $pc.PhysFreeGB $pc.CommitFreeGB $pc.CommitLimitGB))
        , @((T 'pc.disk'), $disk)
        , @((T 'pc.power'), $(if ($pc.Plan) { $pc.Plan } else { '-' }))
        , @((T 'pc.windows'), (T 'pc.windows_value' $(if ($pc.Windows10) { 10 } else { 11 }) $pc.Build))
        , @((T 'pc.dlss_fsr'), $(if ($pc.Rtx -ge 20 -and $pc.Dlss5) { T 'pc.dlss_fsr_value_dlss5' $dlss $fsr } else { T 'pc.dlss_fsr_value' $dlss $fsr }))
        , @((T 'pc.nv_heap'), $(if (-not $pc.ShaderHeap) { '-' } elseif ($pc.ShaderHeap.Set) { T 'pc.nv_heap_set' $pc.ShaderHeap.MB } else { T 'pc.nv_heap_default' }))
        , @((T 'pc.tier'), $tier)
        , @((T 'pc.build'), (Format-DarnerOrigin (Get-DarnerOrigin $script:DarnerExe)))
    )
}

# ---------------------------------------------------------------------------------------------------------------
# What auto-config picks
# ---------------------------------------------------------------------------------------------------------------
# The Series S scene height of each DLSS mode (play.rs S_SIZES; see Get-ProfileRows).
function Test-DlssPossible($pc) { [bool]($pc.Rtx -ge 20 -and $pc.DlssFiles) }

# The ray tracing the settings file holds now (play.rs: the RAY TRACING row, else the lines F1 writes for it:
# DARNER_HW_RT=1 hardware, DARNER_BVH_BUILDER=1 software).
function Get-SavedRt {
    $rows = Read-KeyFile $settingsFile
    $rt = [string]$rows['DARNER_MENU_RT']
    if ($rt -in 'off', 'software', 'hardware') { return $rt }
    if ($rows['DARNER_HW_RT'] -eq '1') { return 'hardware' }
    if ($rows['DARNER_BVH_BUILDER'] -eq '1') { return 'software' }
    'off'
}

function Get-AutoProfile($pc) {
    $p = @{ console = 'series-x'; res = '1440'; dlss = 'quality'; fg = 0; fgType = 'auto'; fps = 1000; rt = 'off' }
    $rig = $pc.Rig
    # Ray tracing is not auto-config's to turn on (rig.rs: it crashed on nearly every card class that tried it): the
    # rig's "off" when it says one, else what the player chose in F1 stays.
    $p.rt = if ($rig -and $rig.Set['DARNER_MENU_RT']) { $rig.Set['DARNER_MENU_RT'] } else { Get-SavedRt }
    if ($p.rt -eq 'hardware' -and -not $pc.HwRt) { $p.rt = 'off' }
    if ($rig -and $rig.Set.Count) {
        if ($rig.Set['DARNER_MENU_CONSOLE']) { $p.console = $rig.Set['DARNER_MENU_CONSOLE'] }
        if ($rig.Set['DARNER_MENU_RES']) { $p.res = $rig.Set['DARNER_MENU_RES'] }
        if ($rig.Set['DARNER_MENU_DLSS']) { $p.dlss = $rig.Set['DARNER_MENU_DLSS'] }
        $p.fg = Get-IntOr $rig.Set['DARNER_MENU_FRAMEGEN'] 0
        $p.fps = Get-IntOr $rig.Set['DARNER_MENU_FPS'] 1000
    } else {
        $dlss = Test-DlssPossible $pc
        $p.console = if (-not $dlss -or $pc.Tier -le 1) { 'series-s' } else { 'series-x' }
        $p.res = if ($pc.Height -ge 1440 -or $pc.Height -eq 0) { '1440' } else { '1080' }
        $p.dlss = if ($dlss) { 'quality' } else { 'off' }
        $p.fg = if ($dlss -and $pc.Rtx -ge 40 -and $pc.Hags) { 2 } else { 0 }
    }
    if ($p.dlss -ne 'off' -and -not (Test-DlssPossible $pc) -and -not ($p.fgType -eq 'fsr4' -and $pc.FsrUpscaler)) { $p.dlss = 'off' }
    if ($p.fg -lt 2) { $p.fg = 0 }
    $p
}

function Get-Profile($pc) {
    $auto = Get-AutoProfile $pc
    if ($script:State.auto -or -not ($script:State.profile -is [hashtable])) { return $auto }
    $p = @{}
    foreach ($k in $auto.Keys) { $p[$k] = if ($script:State.profile.ContainsKey($k) -and "$($script:State.profile[$k])" -ne '') { $script:State.profile[$k] } else { $auto[$k] } }
    $p.fg = Get-IntOr $p.fg 0
    $p.fps = Get-IntOr $p.fps 1000
    if ($p.rt -notin 'off', 'software', 'hardware') { $p.rt = 'off' }
    # A configuration saved on another PC: what this card cannot run is turned off rather than started.
    if ($p.rt -eq 'hardware' -and -not $pc.HwRt) { $p.rt = 'off' }
    if ($p.dlss -ne 'off' -and -not (Test-DlssPossible $pc) -and -not ($p.fgType -eq 'fsr4' -and $pc.FsrUpscaler)) { $p.dlss = 'off' }
    if ($p.fg -ge 3 -and $pc.Rtx -lt 50) { $p.fg = 2 }
    # Naming DARNER_FRAME_GENERATOR=dlss on an RTX 20/30 or AMD card kills FG for the whole run instead of falling back to FSR (Mandy #3833).
    if ($p.fgType -eq 'dlss' -and $pc.Rtx -lt 40) { $p.fgType = 'auto' }
    if ($p.fg -ge 2 -and $p.dlss -eq 'off' -and -not $pc.FsrFiles) { $p.fg = 0 }
    $p
}

function Get-Workers($pc) {
    if ($script:State.adjust.workers) { return [string]$script:State.adjust.workers }
    if ($pc.Rig -and $pc.Rig.Start['DARNER_PIPELINE_WORKERS']) { return $pc.Rig.Start['DARNER_PIPELINE_WORKERS'] }
    if ($pc.CommitFreeGB -lt $CommitTightGB) { return '2' }
    if ($pc.CommitFreeGB -lt $CommitComfortGB) { return '4' }
    # The layer's own choice on a 32 GB PC is 8; a third of the threads leaves the rest to the title.
    [string][math]::Max(2, [math]::Min(8, [math]::Floor($pc.Threads / 3)))
}

# The packs: switches measured together, each on or off as a whole (REGLAGES). Recommended: on by default for
# this PC; the player's own tick wins once auto-config is off.
function Get-Packs($pc, $profile) {
    $packs = New-Object Collections.Generic.List[object]
    $cliMode = Get-DarnerCliMode $script:DarnerExe
    $nv = $pc.Gpu.Vendor -eq 'NVIDIA'

    if ($cliMode -eq 'play') {
        $measured = [ordered]@{ DARNER_POOL_SMALL = '1'; DARNER_SWEEP_OFF_THREAD = '1'; DARNER_PAGE_COMPACT = '1'; DARNER_TEX_PARK_LIVE_ROOM = '1'
            DARNER_HOST_FLOAT = '1'; DARNER_NULL_ZERO = '1'; DARNER_KEEP_SHOWN = '3'; DARNER_ALIAS_DIRECT = '0' }
        # With frame generation: the interface recomposed over the generated frames, and the F3 panel drawn in that plane
        # so it stays readable at 2X (builds with it: feat/fg-panel-ui).
        if ($profile.fg -ge 2) { $measured.DARNER_FG_UI_RECOMP = '1'; $measured.DARNER_FG_PANEL_UI = '1' }
        $packs.Add([pscustomobject]@{ Id = 'measured'; Title = T 'pack.measured.title'; Sub = T 'pack.measured.sub'
            Why = if ($nv) { T 'pack.measured.why_nvidia' } else { T 'pack.measured.why_other' $pc.Gpu.Vendor }; Recommended = $nv; Set = $measured })

        $vram = [ordered]@{}
        if ($pc.Rig -and $pc.Rig.Start['DARNER_TEXTURE_ROOM_PERCENT']) {
            $vram.DARNER_TEXTURE_ROOM_PERCENT = $pc.Rig.Start['DARNER_TEXTURE_ROOM_PERCENT']
            if ($profile.fg -ge 2) { $vram.DARNER_FRAMEGEN_ROOM_RESERVE = '1' }
        }
        if ($script:State.adjust.room) {
            $vram.DARNER_TEXTURE_ROOM_PERCENT = [string]$script:State.adjust.room
            $vram.Remove('DARNER_FRAMEGEN_ROOM_RESERVE')
        }
        $gb = $pc.Gpu.BudgetMB / 1024
        $vsub = if ($vram.Count) { T 'pack.vram.sub_set' $vram.DARNER_TEXTURE_ROOM_PERCENT } elseif ($gb -ge 14) { T 'pack.vram.sub_big' } else { T 'pack.vram.sub_small' $gb }
        $packs.Add([pscustomobject]@{ Id = 'vram'; Title = T 'pack.vram.title'; Sub = $vsub; Why = T 'pack.vram.why' $gb $pc.Tier; Recommended = $true; Set = $vram })
    }

    $w = Get-Workers $pc
    $ramSet = [ordered]@{ DARNER_PIPELINE_WORKERS = $w }
    if ($cliMode -eq 'play' -and $pc.RamGB -is [ValueType] -and $pc.RamGB -gt 0 -and $pc.RamGB -le 16.5) {
        $ramSet.DARNER_WINDOW_KB = '1024'
        $ramSet.DARNER_WINDOW_TAILS = '1'
    } elseif ($cliMode -eq 'run' -and $pc.RamGB -is [ValueType] -and $pc.RamGB -ge 24) {
        # Locks APU/XMA audio heap pages in working set (up to 1 GiB) to prevent audio dropouts during long sessions.
        $ramSet.DARNER_AUDIO_LOCK = '1'
    }
    $packs.Add([pscustomobject]@{ Id = 'ramcpu'; Title = T 'pack.ramcpu.title'; Sub = T 'pack.ramcpu.sub' $w $pc.Threads
        Why = T 'pack.ramcpu.why' $pc.CommitFreeGB $CommitComfortGB; Recommended = $true; Set = $ramSet })

    if ($cliMode -eq 'run') {
        # v2026.12.14.08 strips Dark screen edges and Screen overlay by default, causing square blocks around treetops
        # and birds against the sky (release known issue). Explicitly setting both to 0 restores clean sky edges.
        $packs.Add([pscustomobject]@{ Id = 'clean_sky'; Title = T 'pack.clean_sky.title'; Sub = T 'pack.clean_sky.sub'
            Why = T 'pack.clean_sky.why'; Recommended = $true
            Set = [ordered]@{ DARNER_NO_SCREEN_GRADIENT = '0'; DARNER_NO_SCREEN_OVERLAY = '0' } })

        # RTX 40+ DLSS Frame Generation: Streamline backend uses NVIDIA's swapchain proxy + hardware Flip Metering + Reflex
        # for smooth 2x pacing (default on Windows in v2026.12.15+, explicit override for v2026.12.14.x).
        if ($pc.Rtx -ge 40 -and $profile.fg -ge 2 -and $profile.fgType -in 'auto', 'dlss') {
            $packs.Add([pscustomobject]@{ Id = 'fg_streamline'; Title = T 'pack.fg_streamline.title'; Sub = T 'pack.fg_streamline.sub'
                Why = T 'pack.fg_streamline.why'; Recommended = [bool]($pc.DlssFiles -and $pc.DlssFg)
                Set = [ordered]@{ DARNER_FG_BACKEND = 'streamline' } })
            # Opt-in in Darner main (eb2c5177) after #1147 Optimus/1660 Ti 0x887A002B reports; greyed on builds without it.
            $packs.Add([pscustomobject]@{ Id = 'fg_present_queue'; Title = T 'pack.fg_present_queue.title'; Sub = T 'pack.fg_present_queue.sub'
                Why = T 'pack.fg_present_queue.why'; Recommended = $false
                Set = [ordered]@{ DARNER_FG_PRESENT_QUEUE = '1' } })
        }

        # v2026.12.14.08 leaves ReBAR GPU_UPLOAD off by default (DARNER_GPU_UPLOAD=0); turn it on for 12+ GB cards.
        $packs.Add([pscustomobject]@{ Id = 'rebar_upload'; Title = T 'pack.rebar_upload.title'; Sub = T 'pack.rebar_upload.sub'
            Why = T 'pack.rebar_upload.why'; Recommended = [bool](($pc.Gpu.BudgetMB / 1024) -ge 11)
            Set = [ordered]@{ DARNER_GPU_UPLOAD = '1' } })

        if ($nv) {
            $packs.Add([pscustomobject]@{ Id = 'nv_telemetry'; Title = T 'pack.nv_telemetry.title'; Sub = T 'pack.nv_telemetry.sub'
                Why = T 'pack.nv_telemetry.why'; Recommended = $true
                Set = [ordered]@{ DARNER_PANEL_GPU_TEMP = '1' } })
        }

        # Quality-of-life: auto-skip start screen until world loads (never while F1 is open) + gentle 20 FPS idle power saver
        # after 60 s on pause/map/F1 (keeps Map at full 60 FPS while active; instant wake on any input).
        $packs.Add([pscustomobject]@{ Id = 'qol_start'; Title = T 'pack.qol_start.title'; Sub = T 'pack.qol_start.sub'
            Why = T 'pack.qol_start.why'; Recommended = $false
            Set = [ordered]@{ DARNER_SKIP_START = '1'; DARNER_PAUSE_IDLE_SECS = '60'; DARNER_PAUSE_IDLE_FPS = '20' } })

        # Native PlayStation DualSense / DualShock 4 support via SDL3 (adaptive triggers, haptics, lightbar, touchpad).
        # Hooks stay idle in standby when no PlayStation controller is connected (zero overhead on Xbox / keyboard).
        $dsSub = if ($pc.Sdl3) { T 'pack.dualsense.sub_ready' } else { T 'pack.dualsense.sub_missing' }
        $packs.Add([pscustomobject]@{ Id = 'dualsense'; Title = T 'pack.dualsense.title'; Sub = $dsSub
            Why = T 'pack.dualsense.why'; Recommended = [bool]$pc.Sdl3
            Set = [ordered]@{ DARNER_DS_TRIGGERS = '1'; DARNER_DS_HAPTICS = '1'; DARNER_DS_LIGHTBAR = '1'; DARNER_DS_TOUCHPAD = '1' } })

        # Darner v2026.12.17.01 switches: long-frame log (read by STATISTICS), F1 as a left column, screenshots in Pictures.
        $packs.Add([pscustomobject]@{ Id = 'long_frames'; Title = T 'pack.long_frames.title'; Sub = T 'pack.long_frames.sub'
            Why = T 'pack.long_frames.why'; Recommended = $true
            Set = [ordered]@{ DARNER_LONG_FRAMES = '1' } })
        $packs.Add([pscustomobject]@{ Id = 'menu_column'; Title = T 'pack.menu_column.title'; Sub = T 'pack.menu_column.sub'
            Why = T 'pack.menu_column.why'; Recommended = $false
            Set = [ordered]@{ DARNER_MENU_LAYOUT = 'left' } })
        $packs.Add([pscustomobject]@{ Id = 'shots_pictures'; Title = T 'pack.shots_pictures.title'; Sub = T 'pack.shots_pictures.sub'
            Why = T 'pack.shots_pictures.why'; Recommended = $false
            Set = [ordered]@{ DARNER_SCREENSHOT_DIR = 'pictures' } })
        if ($pc.Height -gt 0 -and ($pc.Width / [double]$pc.Height) -ge 2.0) {
            $packs.Add([pscustomobject]@{ Id = 'pause_bars_off'; Title = T 'pack.pause_bars_off.title'; Sub = T 'pack.pause_bars_off.sub'
                Why = T 'pack.pause_bars_off.why'; Recommended = $false
                Set = [ordered]@{ DARNER_PAUSE_BARS = '0' } })
        }

        # DLSS Ray Reconstruction (Sobol + adaptive sparse reflections, NGX Auto preset F). Opt-in; needs nvngx_dlssd.dll.
        if ($pc.Rtx -ge 20 -and $profile.rt -ne 'off' -and $profile.dlss -ne 'off') {
            $rrSub = if ($pc.DlssRr) { T 'pack.rr.sub_ready' } else { T 'pack.rr.sub_missing' }
            $packs.Add([pscustomobject]@{ Id = 'rr'; Title = T 'pack.rr.title'; Sub = $rrSub
                Why = T 'pack.rr.why'; Recommended = $false
                Set = [ordered]@{ DARNER_RR = '1' } })
        }

        $packs.Add([pscustomobject]@{ Id = 'sharpener'; Title = T 'pack.sharpener.title'; Sub = T 'pack.sharpener.sub'
            Why = T 'pack.sharpener.why'; Recommended = $false
            Set = [ordered]@{ DARNER_SHARPENER = 'cas' } })

        # Forced 16x anisotropic filtering on dynamic console samplers (PR #945): opt-in, crisp roads/ground.
        $packs.Add([pscustomobject]@{ Id = 'aniso_16x'; Title = T 'pack.aniso_16x.title'; Sub = T 'pack.aniso_16x.sub'
            Why = T 'pack.aniso_16x.why'; Recommended = $false
            Set = [ordered]@{ DARNER_ANISO = '16' } })

        # Non-blocking pipeline wait cap (8 ms) + smart PSO preload tier (auto: drawn + shadows, avoids 89k stall).
        $packs.Add([pscustomobject]@{ Id = 'pipeline_cap'; Title = T 'pack.pipeline_cap.title'; Sub = T 'pack.pipeline_cap.sub'
            Why = T 'pack.pipeline_cap.why'; Recommended = $true
            Set = [ordered]@{ DARNER_PIPELINE_WAIT_MS = '8'; DARNER_PRELOAD_NO_DEPTH = 'auto' } })

        # NVIDIA Reflex 2 Frame Warp (PR #1164 adds Streamline DLSS FG compatibility; requires nvngx_latewarp.dll).
        if ($pc.Rtx -ge 40 -and $profile.dlss -ne 'off') {
            $packs.Add([pscustomobject]@{ Id = 'frame_warp'; Title = T 'pack.frame_warp.title'; Sub = T 'pack.frame_warp.sub'
                Why = T 'pack.frame_warp.why'; Recommended = $false
                Set = [ordered]@{ DARNER_FRAME_WARP = '1' } })
        }

        # Native Darner LARP dynamic weather fix (PR #1126): opt-in, no ASI mod needed; leave off if using SameSky/DWS.
        $packs.Add([pscustomobject]@{ Id = 'weather_dynamic'; Title = T 'pack.weather_dynamic.title'; Sub = T 'pack.weather_dynamic.sub'
            Why = T 'pack.weather_dynamic.why'; Recommended = $false
            Set = [ordered]@{ DARNER_WEATHER = 'dynamic' } })
    } else {
        $packs.Add([pscustomobject]@{ Id = 'stutter'; Title = T 'pack.stutter.title'; Sub = T 'pack.stutter.sub'; Why = T 'pack.stutter.why'; Recommended = $true
            Set = [ordered]@{ DARNER_FAST_PUBLISH = '1'; DARNER_DUE_INDEX = '1'; DARNER_PLACED_FILLS = '1' } })

        # Ray tracing on the card: a BLAS refit reads only a source whose build list was submitted (gtahub #446, on by
        # default upstream; without it Aftermath showed an MMU fault in "AS Build or Refit" on about 8 % of a 4070 Ti's
        # starts). Not measured on our PCs yet, so ticked by hand; a build without it shows the pack greyed. Shown with ray
        # tracing on only: software ray tracing runs on the card's cores too where it has them (Get-Plan).
        if ($pc.HwRt -and $profile.rt -ne 'off') {
            $packs.Add([pscustomobject]@{ Id = 'rtsafe'; Title = T 'pack.rtsafe.title'; Sub = T 'pack.rtsafe.sub'; Why = T 'pack.rtsafe.why'; Recommended = $false
                Set = [ordered]@{ DARNER_HW_RT_REFIT_BUILT = '1' } })
        }

        # Beta channel only (branch beta, the rebar host): the fixes played on a 4080 on 2026-12-09. Full barriers around
        # the in-place ray tracing updates (87 min without a loss, cost within noise; not a cure: 1 loss in about 100 min)
        # and rebar's buffer pools off (water that went missing came back). Ticked by default on beta, greyed on a
        # darner.exe that does not have them.
        if ((Get-Channel) -eq 'beta') {
            $packs.Add([pscustomobject]@{ Id = 'beta'; Title = T 'pack.beta.title'; Sub = T 'pack.beta.sub'; Why = T 'pack.beta.why'; Recommended = $true
                Set = [ordered]@{ DARNER_HW_RT_INPLACE_BARRIERS = 'full'; DARNER_REBAR_POOLS = '0' } })
        }

        # The console's own mip levels for the compute programs (sky, reflections, occlusion; foxhound #591): closer to the
        # console's picture, 4 to 8 ms more on the card, a new shader key (one preload). Never on by itself.
        $packs.Add([pscustomobject]@{ Id = 'fidelity'; Title = T 'pack.fidelity.title'; Sub = T 'pack.fidelity.sub'; Why = T 'pack.fidelity.why'; Recommended = $false
            Set = [ordered]@{ DARNER_SAMPLE_GRAD = '1' } })
    }

    # What this darner.exe does not know is left out; a pack with nothing left cannot be ticked.
    $names = @(foreach ($p in $packs) { $p.Set.Keys })
    $known = Get-KnownSwitches $script:DarnerExe $names
    foreach ($p in $packs) {
        $missing = @($p.Set.Keys | Where-Object { -not $known[$_] })
        foreach ($k in $missing) { $p.Set.Remove($k) }
        $usable = $p.Set.Count -gt 0 -or $missing.Count -eq 0
        $on = if ($script:State.packs.ContainsKey($p.Id) -and -not $script:State.auto) { [bool]$script:State.packs[$p.Id] } else { $p.Recommended }
        $p | Add-Member -NotePropertyName On -NotePropertyValue ([bool]($on -and $usable))
        $p | Add-Member -NotePropertyName Usable -NotePropertyValue $usable
        $p | Add-Member -NotePropertyName Missing -NotePropertyValue $missing
    }
    $packs
}

function Get-ExtraSwitches {
    $o = [ordered]@{}
    foreach ($item in ([string]$script:State.extra -split '[\s,;]+(?=DARNER_)')) {
        if ($item -match '^\s*(DARNER_[A-Z0-9_]+)\s*=(.*)$') { $o[$Matches[1]] = $Matches[2].Trim() }
    }
    $o
}

# Switches in the shader cache's key (crates\darner-gpu\src\shader_cache.rs: KEYED, and what its key adds): a change
# of one translates again. Whole names first, then families; a name only some builds have does no harm here. The
# ray tracing switches other than HW_RT and HW_RT_LIFT change no shader (hwrt.rs): they ask for no preload.
$ShaderKeySwitches = '^DARNER_((HOST_FLOAT|FAST_FP|OPT_MORE|SMEM_VEC|SHADER_NONUNIFORM_HELPER|SAMPLE_GRAD|SAMPLED_MARKS|HW_RT|HW_RT_LIFT|HW_RT_OWN_LANE|POINT_ROUND|USER_ZERO|RR|RR_PRESET|NO_SCREEN_GRADIENT|NO_SCREEN_OVERLAY|NO_VIGNETTE|NO_DOF|POSTFX_GRID|EXACT64|RDNA_FLOAT|NAN_SCRUB|PORT_CBV|FILTER_3D|EARLY_DEPTH|VIEW_START_REMAINDER|WATER_VOLUME_PORTALS|HELPER_OWN|FIRST_HALF|STRICT_JOINS|UNIFORM_LOADS|SHADOW_RAYS_LIT|MEMORY_NEAR|THREAD_TICKET|RAW_HIGH|LOOPS_WAVE|HDR_CLAMP|DEFRAG|SAFE_SINGLE_WAVE|CODE_TABLE_AFTER|VMEM_ALIGN4|PAIR_FIRST|MOVREL_WATERFALL|LICM_CBUF|CB_ROWS|CBV_SLOT_GUARD|PARTICLE_KNEE|MASK_RECIPES|FOLD_MOVREL)$|(HWRT_|BVH_|SHADER_|WAVE_|LDS_|LEGACY_|MED3_|MINMAX_|F16_|MESH_|FIRSTLANE_|GUARD_|QUAD_))'

# A preload for each darner.exe (its bytes), graphics driver and processor: each changes what the pipelines are.
function Get-PreloadKey($pc, [string]$darner) {
    if (-not $darner) { return '' }
    $hash = try { (Get-FileHash -LiteralPath $darner -Algorithm SHA256).Hash.Substring(0, 16) } catch { '' }
    "$hash|$($pc.Gpu.Driver)|$($pc.CpuName)"
}

# Environment variables for the v2026.12.14+ `run --execute` engine (docs/environment-variables.md).
# Extra switches in $set overlay profile defaults so manual overrides always win.
function Get-RunEnvironment($pc, $profile, $set) {
    $envMap = [ordered]@{}
    # Borderless avoids windowed titlebar downscaling (2560x1369 on 1440p, #2445) which degrades Frame Generation pacing.
    $envMap['DARNER_DISPLAY_MODE'] = 'borderless'
    if ($profile.console -eq 'series-x') {
        switch ($profile.res) {
            '1080' { $envMap['DARNER_RESOLUTION'] = '1920x1080' }
            '4k' { $envMap['DARNER_RESOLUTION'] = '3840x2160' }
            '1080to1440' { $envMap['DARNER_RESOLUTION'] = '2560x1440'; $envMap['DARNER_RENDER_1080P'] = '1' }
            default { $envMap['DARNER_RESOLUTION'] = '2560x1440' }
        }
    }
    if ($profile.dlss -eq 'off') {
        $envMap['DARNER_UPSCALER'] = 'off'
    } else {
        $useFsr = ($profile.fgType -eq 'fsr4') -or (-not (Test-DlssPossible $pc) -and $pc.FsrUpscaler)
        $envMap['DARNER_UPSCALER'] = if ($useFsr) { 'fsr' } else { 'dlss' }
        $scaleMap = @{ dlaa = 'native'; quality = 'quality'; balanced = 'balanced'; performance = 'performance'; ultraperformance = 'ultra performance' }
        $envMap['DARNER_UPSCALER_SCALE'] = if ($scaleMap.ContainsKey($profile.dlss)) { $scaleMap[$profile.dlss] } else { [string]$profile.dlss }
    }
    if ($profile.fg -ge 2) {
        $envMap['DARNER_FRAME_GENERATION'] = "$($profile.fg)x"
        if ($profile.fgType -eq 'dlss') { $envMap['DARNER_FRAME_GENERATOR'] = 'dlss' }
        elseif ($profile.fgType -in 'fsr', 'fsr4') { $envMap['DARNER_FRAME_GENERATOR'] = 'fsr' }
    } else {
        $envMap['DARNER_FRAME_GENERATION'] = 'off'
    }
    $envMap['DARNER_FRAME_RATE'] = if ($profile.fps -ge 1000) { 'unlimited' } else { [string]$profile.fps }
    $envMap['DARNER_MENU_RT'] = if ($profile.rt) { [string]$profile.rt } else { 'off' }
    if ($pc -and $pc.PSObject.Properties['FeaturedMods'] -and @($pc.FeaturedMods | Where-Object { $_.Id -eq 'jfcontrols' -and $_.Enabled }).Count -gt 0) {
        # Silence Darner's built-in KB+M when JF PC Native Controls is active so WASD/Raw Input never double-fire.
        $envMap['DARNER_MNK'] = '0'
        $envMap['DARNER_CONTROLS'] = 'gamepad'
        $envMap['DARNER_NATIVE_MOUSE'] = '0'
        $envMap['DARNER_MENU_MOUSE'] = '0'
        $envMap['DARNER_MAP_MOUSE'] = '0'
        $envMap['DARNER_KEYBOARD_DRIVING'] = '0'
        $envMap['DARNER_MOUSE_CAMERA'] = '0'
        $envMap['DARNER_PROMPTS'] = 'xbox'
    }
    if ($set) {
        foreach ($k in $set.Keys) { $envMap[$k] = [string]$set[$k] }
    }
    $envMap
}

function Get-Plan($pc, [string]$game, [string]$darner) {
    $profile = Get-Profile $pc
    $packs = Get-Packs $pc $profile
    $cliMode = Get-DarnerCliMode $darner
    $set = [ordered]@{}
    foreach ($p in $packs) { if ($p.On) { foreach ($k in $p.Set.Keys) { $set[$k] = $p.Set[$k] } } }
    $extra = Get-ExtraSwitches
    foreach ($k in $extra.Keys) { $set[$k] = $extra[$k] }
    if ($extra.Contains('DARNER_TEXTURE_ROOM_PERCENT') -and -not $extra.Contains('DARNER_FRAMEGEN_ROOM_RESERVE')) {
        $set.Remove('DARNER_FRAMEGEN_ROOM_RESERVE')
    }
    # Extra switches of a configuration made on another PC: the card's ray tracing cores only where it has them.
    if (-not $pc.HwRt -and $set.Contains('DARNER_HW_RT')) { $set.Remove('DARNER_HW_RT') }
    # F1's software ray tracing runs on the card's cores where it has them (play.rs prefer_hardware_rt) unless
    # DARNER_RT_HARDWARE=0: the pill says software, so the start keeps it in shaders.
    if ($cliMode -eq 'play' -and $profile.rt -eq 'software' -and $pc.HwRt -and -not $set.Contains('DARNER_HW_RT') -and -not $set.Contains('DARNER_RT_HARDWARE') -and
        (Get-KnownSwitches $darner @('DARNER_RT_HARDWARE'))['DARNER_RT_HARDWARE']) { $set['DARNER_RT_HARDWARE'] = '0' }
    if (-not $script:PreloadKey) { $script:PreloadKey = Get-PreloadKey $pc $darner }
    # The switches that are part of the shader cache's key (shader_cache.rs) make other pipelines: a preload again.
    $shaderPart = @($set.Keys | Where-Object { $_ -match $ShaderKeySwitches } | Sort-Object | ForEach-Object { "$_=$($set[$_])" }) -join ','
    $key = if ($script:PreloadKey) { "$($script:PreloadKey)|rt=$($profile.rt)|$shaderPart" } else { '' }
    $a = New-Object Collections.Generic.List[string]
    $gameArg = if ($game) { $game } else { '<game_scarlett_master.exe>' }
    $runEnv = [ordered]@{}
    if ($cliMode -eq 'run') {
        # The v2026.12.14+ `run --execute` engine manages its own shader cache and preload gate; `run` rejects `--preload`.
        $preload = $false
        $a.Add('run'); $a.Add($gameArg); $a.Add('--execute'); $a.Add('--console'); $a.Add($profile.console)
        $runEnv = Get-RunEnvironment $pc $profile $set
    } else {
        # ForcePreload: PRELOAD SHADERS in the F1 menu, which comes back here through the restart file
        # (Read-RestartWord); Start-Game clears it once the start that follows has it.
        $preload = [bool]($script:ForcePreload -or ($script:State.preloadAuto -and $key -and (($script:State.preloaded -ne $key) -or $script:State.adjust.preload)))
        $a.Add('play'); $a.Add($gameArg)
        if ($profile.console -eq 'series-s') { $a.Add('--series-s') }
        $playRes = if ($profile.res -eq '1080') { '1080to1440' } else { $profile.res }
        foreach ($x in @('--res', $playRes, '--dlss', $profile.dlss, '--fg-type', $profile.fgType, '--fps', [string]$profile.fps)) { $a.Add($x) }
        if ($profile.fg -ge 2) { $a.Add('--framegen'); $a.Add([string]$profile.fg) }
        if ($preload) { $a.Add('--preload') }
        foreach ($k in $set.Keys) { $a.Add('--set'); $a.Add("$k=$($set[$k])") }
    }
    [pscustomobject]@{ Profile = $profile; Packs = $packs; Set = $set; Preload = $preload; PreloadKey = $key; CliMode = $cliMode; Env = $runEnv; Args = $a.ToArray() }
}

function Format-Command([string]$darner, [string[]]$a, $envVars = $null) {
    $exe = if ($darner) { $darner } else { 'darner.exe' }
    $cmd = "& '$exe' " + (($a | ForEach-Object { if ($_ -match '[\s'']') { "'" + ($_ -replace "'", "''") + "'" } else { $_ } }) -join ' ')
    if ($envVars -and $envVars.Count) {
        $prefix = ($envVars.Keys | ForEach-Object { "`$env:$_='$([string]$envVars[$_] -replace "'", "''")'" }) -join '; '
        return "$prefix; $cmd"
    }
    $cmd
}

# The F1 rows of a profile: the saved rows go over darner.exe's options at a start (play.rs `settings`).
function Get-ProfileRows($profile) {
    $rows = [ordered]@{
        DARNER_MENU_CONSOLE = $profile.console
        DARNER_MENU_RES = $profile.res
        DARNER_MENU_DLSS = $profile.dlss
        DARNER_MENU_FRAMEGEN = [string]$profile.fg
        DARNER_MENU_FG_TYPE = $profile.fgType
        DARNER_MENU_FPS = [string]$profile.fps
        DARNER_MENU_RT = $(if ($profile.rt) { [string]$profile.rt } else { 'off' })
    }
    # The Series S scene size picks its DLSS mode (S_SIZES); left as it was, it would undo the DLSS row.
    # Kept inside this function because launcher.Tests.ps1 AST-loads functions without top-level vars.
    $seriesSSizes = @{ off = '720'; dlaa = '720'; quality = '720'; balanced = '626'; performance = '540'; ultraperformance = '360' }
    if ($profile.console -eq 'series-s') { $rows.DARNER_MENU_S_RES = $seriesSSizes[$profile.dlss] }
    if (-not $script:State.auto) { $rows.DARNER_MENU_PRESET = 'custom' }
    $rows
}

# The rows into darner-settings.txt: old lines of the same names go, the rest of the file stays as it is.
function Write-SettingsRows($rows) {
    Initialize-Home
    $lines = New-Object Collections.Generic.List[string]
    if (Test-Path -LiteralPath $settingsFile) {
        $backup = "$settingsFile.before-launcher"
        if (-not (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $settingsFile -Destination $backup -ErrorAction SilentlyContinue }
        foreach ($l in [IO.File]::ReadAllLines($settingsFile)) {
            if ($l -match '^\s*(DARNER_[A-Z0-9_]+)\s*=' -and $rows.Contains($Matches[1])) { continue }
            $lines.Add($l)
        }
    }
    foreach ($k in $rows.Keys) { $lines.Add("$k=$($rows[$k])") }
    [IO.File]::WriteAllText($settingsFile, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
}

# Why each pick, in the player's language.
function Get-Reasons($pc, $plan) {
    $r = New-Object Collections.Generic.List[string]
    $p = $plan.Profile
    $vram = $pc.Gpu.VramMB / 1024
    if ($p.console -eq 'series-x') {
        $res = switch ($p.res) { '1080' { T 'why.res_1080' } '1440' { T 'why.res_1440' } '4k' { T 'why.res_4k' } default { T 'why.res_1080to1440' } }
        $r.Add((T 'why.series_x' $res $pc.Width $pc.Height $vram))
    } else {
        $r.Add($(if (Test-DlssPossible $pc) { T 'why.series_s_small' $vram } else { T 'why.series_s_nodlss' $pc.Gpu.Vendor }))
    }
    if ($p.dlss -ne 'off') { $r.Add((T 'why.dlss' (T "dlss.$($p.dlss)") $pc.Rtx)) }
    elseif ($pc.Rtx -ge 20 -and -not $pc.DlssFiles) { $r.Add((T 'why.dlss_nofiles')) }
    else { $r.Add((T 'why.dlss_off')) }
    if ($p.fg -ge 2) { $r.Add((T 'why.fg_on' $p.fg)) }
    elseif ($pc.Rtx -ge 40 -and -not $pc.Hags) { $r.Add((T 'why.fg_hags')) }
    else { $r.Add((T 'why.fg_off')) }
    $r.Add($(switch ($p.rt) { 'hardware' { T 'why.rt_hardware' } 'software' { T 'why.rt_software' } default { if ($pc.HwRt) { T 'why.rt_off' } else { T 'why.rt_nodxr' } } }))
    $r.Add((T 'why.tier' ($pc.Gpu.BudgetMB / 1024) $pc.Tier $(if ($pc.TierMeasured) { T 'why.tier_measured' } else { T 'why.tier_guess' })))
    if ($pc.CommitFreeGB -ge $CommitComfortGB) { $r.Add((T 'why.ram_ok' $pc.RamGB $pc.CommitFreeGB)) }
    else { $r.Add((T 'why.ram_short' $pc.RamGB $pc.CommitFreeGB $CommitComfortGB)) }
    $r.Add((T 'why.workers' (Get-Workers $pc) $pc.Threads))
    if ($pc.Refresh -ge 100 -and $p.fps -ge 1000) { $r.Add((T 'why.fps_nocap' $pc.Refresh)) }
    elseif ($p.fps -lt 1000) { $r.Add((T 'why.fps_cap' $p.fps)) }
    $on = @($plan.Packs | Where-Object On)
    $r.Add((T 'why.packs' $on.Count $plan.Packs.Count (($on | ForEach-Object { $_.Title }) -join ', ')))
    $r.Add($(if ($plan.CliMode -eq 'run') { T 'why.preload_engine' } elseif ($plan.Preload) { T 'why.preload_now' } else { T 'why.preload_done' }))
    foreach ($k in 'workers', 'room', 'preload') {
        if ($script:State.adjust[$k]) { $r.Add((T "adjust.$k" $script:State.adjust[$k])) }
    }
    $r
}

# What darner.exe does with this card (play.rs): rtx_fg, DLSS and its frame generation (dlss_framegen_card, RTX 40
# and later); rtx, DLSS with AMD's FSR 3 frame generation over it; amd_fsr4, AMD's PC FSR
# upscaler and frame generation (amd_fsr4_card: RDNA 2 to 4, Radeon 8xxM / 80xxS); amd, nvidia (GTX), intel,
# other: neither DLSS nor an FSR route by default (FSR 4 picked by hand still runs AMD's upscaler).
function Get-CardKind($pc) {
    $n = ' ' + ($pc.Gpu.Name -creplace '[^A-Za-z0-9]+', ' ').ToUpperInvariant() + ' '
    if ($pc.Rtx -ge 40) { 'rtx_fg' }
    elseif ($pc.Rtx -ge 20) { 'rtx' }
    elseif ($pc.Gpu.Vendor -eq 'AMD') { if ($n -cmatch ' RX [679][0-9]{3} | 80[0-9]{2}S | 8[0-9]{2}M ') { 'amd_fsr4' } else { 'amd' } }
    elseif ($pc.Gpu.Vendor -eq 'NVIDIA') { 'nvidia' }
    elseif ($pc.Gpu.Vendor -eq 'Intel') { 'intel' }
    else { 'other' }
}

# What can be installed from the window: NVIDIA's, AMD's and Microsoft's own files, by the fetchers in
# scripts\ that `darner get-*` embeds (the same files, checked the same way, into the folders darner.exe reads),
# so they can be had before there is a build. Useful: what this card and the picks use; Required: the game closes
# without. Show: worth a row on this card.
function Get-Components($pc) {
    $dDir = if ($script:DarnerExe) { Split-Path $script:DarnerExe -Parent } else { $null }
    $kind = Get-CardKind $pc
    $fsrPicked = (Get-Profile $pc).fgType -in 'fsr', 'fsr4'
    $modsDir = if ($modsHome) { $modsHome } else { Join-Path $vhome 'mods' }
    $fms = if ($pc.PSObject.Properties['FeaturedMods'] -and $pc.FeaturedMods) { @($pc.FeaturedMods) } else { @(Get-FeaturedMods $modsDir) }
    $comps = @(
        [pscustomobject]@{ Id = 'dlss'; Name = 'DLSS + Ray Reconstruction + Frame Generation (NVIDIA)'; Present = [bool]($pc.DlssFiles -and $pc.DlssFg); Partial = [bool]$pc.DlssPartial
            Useful = ($pc.Rtx -ge 20); Required = $false; Show = ($pc.Rtx -ge 20 -or $pc.DlssFiles); Script = 'get-nvidia-sdks.ps1'; Verb = 'get-dlss'; MB = 120
            To = (Join-Path $vhome 'nvidia-sdk'); Declined = (Join-Path $vhome 'nvidia-sdk\declined'); About = 'comp.dlss.about' }
        [pscustomobject]@{ Id = 'fsr'; Name = 'FSR 3 Frame Generation + FSR 4 (AMD)'; Present = [bool]($pc.FsrFiles -and $pc.FsrUpscaler); Partial = [bool]$pc.FsrPartial
            Useful = ($kind -in 'rtx', 'amd_fsr4' -or $fsrPicked); Required = $false; Show = $true; Script = 'get-amd-fsr.ps1'; Verb = 'get-fsr'; MB = 85
            To = (Join-Path $vhome 'amd-fidelityfx'); Declined = (Join-Path $vhome 'amd-fidelityfx\declined'); About = 'comp.fsr.about' }
        [pscustomobject]@{ Id = 'd3d12'; Name = 'D3D12 Agility SDK (Microsoft)'; Present = [bool]$pc.Agility; Partial = $false
            Useful = [bool]$pc.Windows10; Required = [bool]$pc.Windows10; Show = [bool]($pc.Windows10 -or $pc.Agility); Script = 'get-d3d12.ps1'; Verb = 'get-d3d12'; MB = 22
            To = $(if ($dDir) { Join-Path $dDir 'D3D12' } else { $null }); Declined = $null; About = 'comp.d3d12.about' }
        [pscustomobject]@{ Id = 'sdl3'; Name = 'SDL3 - DualSense / DualShock 4 (libsdl.org)'; Present = [bool]$pc.Sdl3; Partial = $false
            Useful = $false; Required = $false; Show = $true; Script = 'get-sdl3.ps1'; Verb = ''; MB = 3
            To = $(if ($dDir) { $dDir } else { Join-Path $vhome 'sdl3' }); Declined = $null; About = 'comp.sdl3.about' }
    )
    foreach ($fm in $fms) {
        $comps += [pscustomobject]@{ Id = $fm.Id; Name = $fm.Name; Present = [bool]$fm.Installed; Partial = $false
            Useful = $false; Required = $false; Show = $true; Script = $fm.Script; Verb = ''; MB = $fm.MB
            To = $modsDir; Declined = $null; About = "comp.$($fm.Id).about" }
    }
    $comps
}

# Each maker's own driver page, opened in the browser (the launcher fetches no driver, and nothing but the makers'
# own files: MFG Unlocker, someone else's mod, is left to darner.exe's F1 menu).
$DriverPages = @{ NVIDIA = 'https://www.nvidia.com/drivers/'; AMD = 'https://www.amd.com/en/support/download/drivers.html'; Intel = 'https://www.intel.com/content/www/us/en/support/detect.html' }

# The components this PC's picks would use and that are not there yet (the ones the player was not asked about
# before a start, unless $all).
function Get-MissingComponents($pc, [switch]$all) {
    @(Get-Components $pc | Where-Object { $_.Show -and ($_.Useful -or $_.Required) -and -not $_.Present -and $_.To -and ($all -or -not $script:State.installSkip[$_.Id]) })
}

function Format-ComponentState($c) {
    if ($c.Present) { T 'pc.present' }
    elseif ($script:InstallFailed -and $script:InstallFailed[$c.Id]) { T 'sys.install_failed' $script:InstallFailed[$c.Id] }
    elseif ($c.Partial) { T 'sys.partial' }
    elseif ($c.Useful) { T 'sys.missing_useful' }
    else { T 'sys.missing_optional' }
}

# The components as the confirmation lists them: name, then what it is, where from, its licence and size.
function Format-ComponentList($comps) {
    ($comps | ForEach-Object { "- $($_.Name)`n  " + (T $_.About $_.MB) }) -join "`n`n"
}

# What only the player can change: Windows, the BIOS, files to fetch.
function Get-Todo($pc) {
    $t = New-Object Collections.Generic.List[object]
    $add = { param($level, $text) $t.Add([pscustomobject]@{ Level = $level; Text = $text }) }
    $want = $pc.RamGB + 32
    if ($pc.CommitLimitGB -lt $want) { & $add 'fix' (T 'todo.pagefile' $pc.CommitLimitGB $want) }
    if ($pc.CommitFreeGB -lt $CommitTightGB) { & $add 'fix' (T 'todo.close_apps' $pc.CommitFreeGB) }
    $stale = @($pc.Leftover | Where-Object LeftBehind)
    if ($stale.Count) { & $add 'fix' (T 'todo.leftover' $stale.Count) }
    if ($pc.Disk -and $pc.Disk.Bus) {
        if ($pc.Disk.Media -eq 'HDD') { & $add 'fix' (T 'todo.hdd' $pc.Disk.Letter) }
        elseif ($pc.Disk.Bus -ne 'NVMe') { & $add 'warn' (T 'todo.sata' $pc.Disk.Letter $pc.Disk.Bus) }
    }
    if ($pc.RamRated -gt $pc.RamSpeed + 200) { & $add 'warn' (T 'todo.xmp' $pc.RamSpeed $pc.RamRated) }
    if ($pc.Plan -and $pc.Plan -match 'saver|economi|Energiebesparing|Energiespar') { & $add 'warn' (T 'todo.power' $pc.Plan) }
    if ($pc.Rtx -ge 40 -and -not $pc.Hags) { & $add 'fix' (T 'todo.hags') }
    if ($pc.ShaderHeap -and $pc.ShaderHeap.MB -lt 1024) { $t.Add([pscustomobject]@{ Level = 'fix'; Text = (T 'todo.nv_heap' $pc.ShaderHeap.MB (Get-NvHeapMB $pc.Gpu)); Action = 'nvprofile' }) }
    foreach ($c in @(Get-Components $pc | Where-Object { $_.Show -and -not $_.Present -and ($_.Useful -or $_.Required -or $_.Partial) })) {
        $level = if ($c.Required) { 'fix' } elseif ($c.Id -eq 'dlss') { 'warn' } else { 'info' }
        $text = if ($c.Partial) { T 'todo.component_partial' $c.Name } else { T "todo.$($c.Id)_files" }
        $t.Add([pscustomobject]@{ Level = $level; Text = $text; Action = $c.Id })
    }
    if ($pc.Rebar -eq 'off') { & $add 'info' (T 'todo.rebar') }
    $extra = Get-ExtraSwitches
    if ($extra.Count) {
        $known = Get-KnownSwitches $script:DarnerExe @($extra.Keys)
        $unknown = @($extra.Keys | Where-Object { -not $known[$_] })
        if ($unknown.Count) { & $add 'warn' (T 'todo.unknown_switches' ($unknown -join ', ')) }
    }
    if ($script:Plan) {
        foreach ($pk in @($script:Plan.Packs | Where-Object { $_.Missing.Count })) { & $add 'info' (T 'todo.pack_missing' $pk.Title ((@($pk.Missing) | ForEach-Object { $_ -replace '^DARNER_', '' }) -join ', ')) }
    }
    $data = Get-DataDir
    if ($data.Why -eq 'victory') { & $add 'info' (T 'todo.data_victory' $data.Path) }
    if ($script:State.dataDir -and $data.Why -ne 'picked') { & $add 'warn' (T 'todo.saves_missing' $script:State.dataDir $data.Path) }
    $origin = Get-DarnerOrigin $script:DarnerExe
    if ($origin -and $origin.Stale) { & $add 'warn' (T 'todo.stale_build' $origin.Profile $origin.Built) }
    # Only where this source was built: a player running a release darner.exe has nothing to rebuild.
    elseif ($origin -and $origin.Kind -ne 'source' -and @(Get-SourceBuilds).Count) { & $add 'warn' (T 'todo.not_source') }
    if (-not $pc.Rig) {
        if ((Get-DarnerCliMode $script:DarnerExe) -eq 'run') { & $add 'info' (T 'todo.new_darner') }
        else { & $add 'info' (T 'todo.old_darner') }
    }
    $t
}

# ---------------------------------------------------------------------------------------------------------------
# A run's log
# ---------------------------------------------------------------------------------------------------------------
function ConvertTo-Double([string]$s) { [double]::Parse($s, $inv) }

function Get-Median($values) {
    $a = @($values | Sort-Object)
    if (-not $a.Count) { return $null }
    if ($a.Count % 2) { return $a[($a.Count - 1) / 2] }
    ($a[$a.Count / 2 - 1] + $a[$a.Count / 2]) / 2
}

$script:RunCache = @{}

# A run's log at equal load: the frame lines (every 5 s) by draws a frame, so that a menu at 60 fps and the
# world at 12 do not make one number. Each "frame times" line (every second) counts under the last frame line.
function Get-RunAnalysis([string]$path) {
    $item = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if (-not $item) { return $null }
    $ck = "$path|$($item.Length)"
    if ($script:RunCache.ContainsKey($ck)) { return $script:RunCache[$ck] }
    $switches = @{}
    $buckets = @{}
    foreach ($b in 'menu', 'mid', 'world') {
        $buckets[$b] = @{
            Fps = New-Object Collections.Generic.List[double]; Prep = New-Object Collections.Generic.List[double]
            P95 = New-Object Collections.Generic.List[double]; DeltaP95 = New-Object Collections.Generic.List[double]
            GpuBusy = New-Object Collections.Generic.List[double]; Longest = 0.0
            Over100 = 0; Seconds = 0
        }
    }
    $first = $null; $last = $null; $current = 'menu'; $pendingPresent = $null; $budget = $null; $filled = $null; $physMin = $null; $commitMin = $null
    $made = 0; $beingMade = 0; $pressure = 0; $oom = 0; $errors = 0; $ended = $false
    $lfCount = 0; $lfOver100 = 0; $lfOver1000 = 0; $lfMax = 0.0; $lfPrep = 0; $lfWait = 0; $lfCopy = 0
    $breakpad = $false; $dxgiRemoved = $false; $fgAccessDenied = $false; $rrWarns = 0
    $lineNo = 0
    $esc = [string][char]27
    foreach ($line in [IO.File]::ReadLines($path)) {
        $lineNo++
        # A log captured from the console (play-nvidia.ps1's darner-nvidia-*.log) keeps its colour codes.
        if ($line.Contains($esc)) { $line = $line -replace '\x1b\[[0-9;]*m', '' }
        if ($lineNo -eq 1 -and $line.StartsWith('#')) {
            foreach ($m in [regex]::Matches($line, '(DARNER_[A-Z0-9_]+)=(\S*)')) { $switches[$m.Groups[1].Value] = $m.Groups[2].Value }
            if ($line -match 'console=(\S+)') { $switches['console'] = $Matches[1] }
            continue
        }
        if ($lineNo -le 25 -and ($line.StartsWith('launch ') -or $line.StartsWith('settings ') -or $line.StartsWith('console '))) {
            foreach ($m in [regex]::Matches($line, '(DARNER_[A-Z0-9_]+)=(\S*)')) { $switches[$m.Groups[1].Value] = $m.Groups[2].Value }
            if ($line -match '--console\s+(series-[xs])') { $switches['console'] = $Matches[1] }
            elseif ($line -match '^console\s+(series-[xs])') { $switches['console'] = $Matches[1] }
            continue
        }
        if ($line.Length -gt 19 -and $line[4] -eq '-' -and $line[10] -eq 'T') {
            $t = $line.Substring(0, 19)
            if (-not $first) { $first = $t }
            $last = $t
        }
        if ($line.Contains('times between presents over ')) {
            if ($line -match '95th percentile ([\d.]+), 99th [\d.]+, longest ([\d.]+); change from one to the next: median [\d.]+ ms, 95th percentile ([\d.]+)') {
                $pendingPresent = @{ P95 = (ConvertTo-Double $Matches[1]); Longest = (ConvertTo-Double $Matches[2]); DeltaP95 = (ConvertTo-Double $Matches[3]) }
            }
        } elseif ($line.Contains(' draws/frame')) {
            if ($line -match ' ([\d.]+) fps, [\d.]+ ms/frame \(([\d.]+)(?: ms)? preparing.*?, (\d+) draws/frame.*?\((\d+) being made\)') {
                $draws = [int]$Matches[3]
                $bm = [int]$Matches[4]
                $current = if ($draws -ge $WorldDraws) { 'world' } elseif ($draws -ge 1000) { 'mid' } else { 'menu' }
                $buckets[$current].Fps.Add((ConvertTo-Double $Matches[1]))
                $buckets[$current].Prep.Add((ConvertTo-Double $Matches[2]))
                if ($current -eq 'world' -and $bm -gt $beingMade) { $beingMade = $bm }
                if ($pendingPresent) {
                    $buckets[$current].P95.Add($pendingPresent.P95)
                    $buckets[$current].DeltaP95.Add($pendingPresent.DeltaP95)
                    if ($pendingPresent.Longest -gt $buckets[$current].Longest) { $buckets[$current].Longest = $pendingPresent.Longest }
                    $pendingPresent = $null
                }
                if ($line -match 'the card about (\d+)% busy') { $buckets[$current].GpuBusy.Add([double]$Matches[1]) }
            }
        } elseif ($line.Contains('frame times:')) {
            if ($line -match ', (\d+) over 100 ms') { $buckets[$current].Over100 += [int]$Matches[1]; $buckets[$current].Seconds++ }
        } elseif ($line.Contains('_mib=')) {
            if ($line -match 'physical_free_mib=(\d+)') { $v = [int]$Matches[1]; if ($null -eq $physMin -or $v -lt $physMin) { $physMin = $v } }
            if ($line -match 'available_commit_mib=(\d+)') { $v = [int]$Matches[1]; if ($null -eq $commitMin -or $v -lt $commitMin) { $commitMin = $v } }
            if ($line -match 'game_filled_gpu_texture_mib=(\d+)') { $v = [int]$Matches[1]; if ($null -eq $filled -or $v -gt $filled) { $filled = $v } }
            if ($line.Contains('host memory pressure')) { $pressure++ }
        } elseif ($line.Contains('of a budget of ')) {
            if ($line -match 'in use (\d+) MB of a budget of (\d+) MB') {
                $u = [int]$Matches[1]; $b = [int]$Matches[2]
                if ($null -eq $filled -or $u -gt $filled) { $filled = $u }
                $budget = $b
            }
        } elseif ($line.Contains('vram_budget_mb=')) {
            if ($line -match 'vram_budget_mb=(\d+)') { $budget = [int]$Matches[1] }
        } elseif ($line.Contains('pipelines all made')) {
            if ($line -match ' made=(\d+)') { $made = [math]::Max($made, [int]$Matches[1]) }
        } elseif ($line.Contains('long frame ms=')) {
            if ($line -match 'long frame ms=([\d.]+) preparing_ms=([\d.]+) gpu_wait_ms=([\d.]+) copy_ms=([\d.]+)') {
                $ms = ConvertTo-Double $Matches[1]
                $lfCount++
                if ($ms -ge 100.0) { $lfOver100++ }
                if ($ms -ge 1000.0) { $lfOver1000++ }
                if ($ms -gt $lfMax) { $lfMax = $ms }
                if ((ConvertTo-Double $Matches[2]) -ge 20.0) { $lfPrep++ }
                if ((ConvertTo-Double $Matches[3]) -ge 20.0) { $lfWait++ }
                if ((ConvertTo-Double $Matches[4]) -ge 20.0) { $lfCopy++ }
            }
        }
        if ($line.Contains('0x8007000E')) { $oom++ }
        if ($line.Contains('0x887A002B')) { $dxgiRemoved = $true; $fgAccessDenied = $true }
        elseif ($line.Contains('0x887A0005') -or $line.Contains('0x887A0006') -or $line.Contains('DEVICE_REMOVED')) { $dxgiRemoved = $true }
        if ($line.Contains('BacktraceBreakpad:') -and ($line.Contains('crashcontext.log') -or $line.Contains('upload_file_minidump'))) { $breakpad = $true }
        if ($line.Contains(' WARN ') -and $line.Contains('Ray Reconstruction:')) { $rrWarns++ }
        if ($line.Contains(' ERROR ')) { $errors++ }
        if ($line.Contains('title suspended; ending the title') -or $line.Contains('window closed: suspending the title') -or $line.Contains('title: ending (suspended)')) { $ended = $true }
    }
    $seconds = 0
    if ($first -and $last) {
        try { $seconds = ([datetime]::ParseExact($last, "yyyy-MM-dd'T'HH:mm:ss", $inv) - [datetime]::ParseExact($first, "yyyy-MM-dd'T'HH:mm:ss", $inv)).TotalSeconds } catch { }
    }
    $fgx = 0
    if ($switches['DARNER_FRAMEGEN'] -eq '1' -or $switches['DARNER_FSR_FRAMEGEN']) { $fgx = Get-IntOr $switches['DARNER_FRAMEGEN_X'] 0; if ($fgx -lt 2 -and $switches['DARNER_FSR_FRAMEGEN']) { $fgx = 2 } }
    elseif ($switches['DARNER_FRAME_GENERATION'] -match '^(\d+)x?$') { $v = [int]$Matches[1]; if ($v -eq 1) { $fgx = 2 } elseif ($v -ge 2) { $fgx = $v } }
    $rows = foreach ($b in 'menu', 'mid', 'world') {
        $x = $buckets[$b]
        $fps = Get-Median $x.Fps
        [pscustomobject]@{ Bucket = $b; Samples = $x.Fps.Count; Fps = $fps; FpsFg = if ($fgx -ge 2 -and $null -ne $fps) { $fps * $fgx } else { $null }
            Prep = Get-Median $x.Prep; Over100PerMin = if ($x.Seconds) { 60.0 * $x.Over100 / $x.Seconds } else { $null }
            P95 = Get-Median $x.P95; DeltaP95 = Get-Median $x.DeltaP95
            Longest = if ($x.Longest -gt 0) { $x.Longest } else { $null }; GpuBusy = Get-Median $x.GpuBusy }
    }
    $crash = $null
    if ($path -match '-(\d+)\.log$') {
        $procId = $Matches[1]
        foreach ($file in Get-ChildItem (Join-Path (Get-DataDir).Path '*\crashes.log') -ErrorAction SilentlyContinue) {
            $text = Get-Content -LiteralPath $file.FullName
            for ($i = 0; $i -lt $text.Count; $i++) { if ($text[$i] -match "^unix time \d+, process $procId\s*$" -and $i + 1 -lt $text.Count) { $crash = $text[$i + 1] } }
        }
    }
    if (-not $crash -and -not $ended) {
        if ($fgAccessDenied) { $crash = 'DXGI 0x887A002B (device removed during present)' }
        elseif ($dxgiRemoved) { $crash = 'DXGI device removed / hung' }
        elseif ($breakpad) { $crash = 'Title crashed (Breakpad minidump)' }
    }
    $a = [pscustomobject]@{
        Path = $path; Name = $item.Name; When = $item.LastWriteTime; SizeMB = $item.Length / 1MB; Seconds = $seconds; Switches = $switches; FgX = $fgx
        Rows = @($rows); World = @($rows)[2]; BudgetMB = $budget; FilledMB = $filled; PhysMinMB = $physMin; CommitMinMB = $commitMin
        Made = $made; BeingMade = $beingMade; Pressure = $pressure; Oom = $oom; Errors = $errors; RrWarns = $rrWarns
        FgAccessDenied = $fgAccessDenied
        LongFrames = [pscustomobject]@{ Count = $lfCount; Over100 = $lfOver100; Over1000 = $lfOver1000; MaxMs = $lfMax; Prep = $lfPrep; GpuWait = $lfWait; Copy = $lfCopy }
        Ended = if ($crash -or (($oom -gt 0 -or $breakpad -or $dxgiRemoved) -and -not $ended)) { 'crashed' } elseif ($ended) { 'closed' } else { 'unknown' }; Crash = $crash
    }
    $script:RunCache[$ck] = $a
    $a
}

function Format-Num($v, [string]$fmt = 'N1') { if ($null -eq $v) { '-' } else { ([double]$v).ToString($fmt, $script:Culture) } }

function Format-Analysis($a) {
    if (-not $a) { return T 'stats.none' }
    $sb = New-Object Text.StringBuilder
    $s = $a.Switches
    [void]$sb.AppendLine((T 'stats.length' ($a.Seconds / 60)))
    $console = if ($s['console']) { $s['console'] } elseif ($s['DARNER_MENU_CONSOLE']) { $s['DARNER_MENU_CONSOLE'] } else { '?' }
    $console = switch ($console) { 'series-s' { 'Series S' } 'series-x' { 'Series X' } default { $console } }
    $dlss = if ($s['DARNER_DLSS'] -eq '1' -or $s['DARNER_PC_FSR'] -eq '1') { $s['DARNER_DLSS_MODE'] }
        elseif ($s['DARNER_UPSCALER'] -and $s['DARNER_UPSCALER'] -notin 'off', '0') {
            $sc = [string]$s['DARNER_UPSCALER_SCALE']
            if ($sc -eq 'native') { 'dlaa' } elseif ($sc -like 'ultra*') { 'ultraperformance' } elseif ($sc) { $sc } else { $s['DARNER_UPSCALER'] }
        } else { 'off' }
    if ($script:Msg.ContainsKey("dlss.$dlss")) { $dlss = T "dlss.$dlss" }
    [void]$sb.AppendLine((T 'stats.settings' $console $dlss $(if ($a.FgX -ge 2) { "$($a.FgX)X" } else { T 'common.off' })))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('{0,-15}{1,7}{2,8}{3,7}{4,11}' -f (T 'stats.col_load'), (T 'stats.col_fps'), (T 'stats.col_fpsfg'), (T 'stats.col_prep'), (T 'stats.col_over')))
    foreach ($r in $a.Rows) {
        if (-not $r.Samples) { continue }
        [void]$sb.AppendLine(('{0,-15}{1,7}{2,8}{3,7}{4,11}' -f (T "stats.bucket_$($r.Bucket)"), (Format-Num $r.Fps), (Format-Num $r.FpsFg), (Format-Num $r.Prep), (Format-Num $r.Over100PerMin 'N2')))
    }
    [void]$sb.AppendLine('')
    if (-not $a.World.Samples) { [void]$sb.AppendLine((T 'stats.too_short' $WorldDraws)) }
    if ($null -ne $a.World.P95) {
        [void]$sb.AppendLine((T 'stats.pacing' (Format-Num $a.World.P95) (Format-Num $a.World.DeltaP95) (Format-Num $a.World.Longest) (Format-Num $a.World.GpuBusy 'N0')))
    }
    if ($a.LongFrames -and $a.LongFrames.Count -gt 0) {
        $lf = $a.LongFrames
        [void]$sb.AppendLine((T 'stats.long_frames' $lf.Count $lf.Over100 $lf.Over1000 (Format-Num $lf.MaxMs) $lf.Prep $lf.GpuWait $lf.Copy))
    }
    if ($null -ne $a.PhysMinMB -or $null -ne $a.CommitMinMB) {
        [void]$sb.AppendLine((T 'stats.memory' (Format-Num $a.FilledMB 'N0') (Format-Num $a.BudgetMB 'N0') (Format-Num $a.PhysMinMB 'N0') (Format-Num $a.CommitMinMB 'N0')))
    } else {
        [void]$sb.AppendLine((T 'stats.memory_vram' (Format-Num $a.FilledMB 'N0') (Format-Num $a.BudgetMB 'N0')))
    }
    [void]$sb.AppendLine((T 'stats.pipelines' $a.Made $a.BeingMade))
    [void]$sb.AppendLine((T 'stats.pressure' $a.Pressure $a.Oom $a.Errors))
    if ($a.RrWarns -gt 0) { [void]$sb.AppendLine((T 'stats.rr_warns' $a.RrWarns)) }
    [void]$sb.AppendLine((T "stats.end_$($a.Ended)"))
    if ($a.Crash) { [void]$sb.AppendLine("  $($a.Crash)") }
    $sb.ToString()
}

# The runs' logs: darner play's own (darner-play-*), those the launch scripts capture (darner-nvidia-* from
# play-nvidia.ps1, darner-<name>-* from others), the names from before the rename, and benches'.
function Get-RunLogs {
    @(Get-ChildItem -LiteralPath $logsDir -Filter '*.log' -File -ErrorAction SilentlyContinue |
        Where-Object {
            ($_.Name -like 'darner-*' -or $_.Name -like 'victory-*' -or $_.Name -like 'bench-*') -and
            $_.Name -notlike '*.err.log' -and
            $_.Name -notmatch '^darner-(preload|diag|homestead|sdl3|test)-'
        } | Sort-Object LastWriteTime -Descending | Select-Object -First 300)
}

# After a run: what to change for the next one, from what its log says. Notes for the player, in order.
function Update-FromRun($a, [bool]$preloaded, [string]$key) {
    $notes = New-Object Collections.Generic.List[string]
    if (-not $a) { return $notes }
    $adj = $script:State.adjust
    if ($a.Ended -eq 'crashed' -and ($a.Oom -gt 0 -or ($null -ne $a.CommitMinMB -and $a.CommitMinMB -lt 2048))) {
        if ("$($adj.workers)" -ne '2') { $adj.workers = 2; $notes.Add((T 'adjust.done_workers')) }
    }
    # The textures filled the card's budget: less room for them next time (76: what an 8 GB card ran with).
    if ($a.BudgetMB -and $a.FilledMB -and $a.FilledMB -gt 0.92 * $a.BudgetMB) {
        $room = if ($adj.room) { [int]$adj.room - 4 } else { 76 }
        $room = [math]::Max(64, $room)
        if ("$($adj.room)" -ne "$room") { $adj.room = $room; $notes.Add((T 'adjust.done_room' $room)) }
    }
    if ($a.World.Samples -and $a.World.Over100PerMin -gt 6 -and -not $preloaded) {
        $adj.preload = $true; $notes.Add((T 'adjust.done_preload' $a.World.Over100PerMin))
    }
    if ($a.FgAccessDenied -and $a.FgX -ge 2) { $notes.Add((T 'adjust.fg_access_denied')) }
    if ($preloaded -and $a.Made -gt 0 -and $key) { $script:State.preloaded = $key; $adj.Remove('preload') }
    $script:State.lastRun = @{ name = $a.Name; fps = $a.World.Fps; fpsFg = $a.World.FpsFg; seconds = $a.Seconds; ended = $a.Ended; at = (Get-Date).ToString('o') }
    Save-State
    $notes
}

# ---------------------------------------------------------------------------------------------------------------
# -Check: the same as text
# ---------------------------------------------------------------------------------------------------------------
Import-State
Import-Messages $(if ($Language) { $Language } else { $script:State.language })
$script:GameExe = Find-Game
$script:DarnerExe = Find-Darner $script:GameExe
if ($Config) {
    if (-not (Use-NamedConfig $Config)) {
        # (Not $msg: names ignore case, and $script:Msg holds the texts.)
        $saved = @($script:State.configs.Keys | Sort-Object) + @((Get-BuiltinPresets).Keys) | Select-Object -Unique
        $unknownText = T 'config.unknown' $Config $(if ($saved.Count) { $saved -join ', ' } else { '-' })
        if ($Check) { Write-Host $unknownText -ForegroundColor Yellow } else { $script:ConfigNote = $unknownText }
    } elseif (-not $Check) { Save-State }
}

if ($Check) {
    $pc = Get-Pc $script:GameExe $script:DarnerExe
    $plan = Get-Plan $pc $script:GameExe $script:DarnerExe
    $script:Pc = $pc; $script:Plan = $plan
    $data = Get-DataDir
    Write-Host (T 'auto.pc_title') -ForegroundColor Cyan
    Write-Host ('  {0,-22} {1}' -f (T 'sys.game'), $(if ($script:GameExe) { $script:GameExe } else { T 'pc.no_game' }))
    Write-Host ('  {0,-22} {1}' -f (T 'sys.darner'), $(if ($script:DarnerExe) { $script:DarnerExe } else { T 'sys.no_darner' }))
    Write-Host ('  {0,-22} {1}' -f (T 'sys.home_short'), $vhome)
    Write-Host ('  {0,-22} {1}' -f (T 'sys.saves'), (T "sys.saves_$($data.Why)" $data.Path))
    Write-Host ('  {0,-22} {1}' -f (T 'sys.cache'), $cacheDir)
    if ($script:State.config) { Write-Host ('  {0,-22} {1}' -f (T 'set.configs'), $script:State.config) }
    foreach ($row in (Get-PcRows $pc)) { Write-Host ('  {0,-22} {1}' -f $row[0], $row[1]) }
    Write-Host ''
    Write-Host (T 'auto.why_title') -ForegroundColor Cyan
    foreach ($w in (Get-Reasons $pc $plan)) { Write-Host "  - $w" }
    Write-Host ''
    Write-Host (T 'set.packs_title') -ForegroundColor Cyan
    foreach ($p in $plan.Packs) {
        $line = '  [{0}] {1}: {2}' -f $(if ($p.On) { 'x' } elseif (-not $p.Usable) { '-' } else { ' ' }), $p.Title, $(if ($p.Set.Count) { ($p.Set.Keys | ForEach-Object { "$($_ -replace '^DARNER_', '')=$($p.Set[$_])" }) -join ', ' } else { $p.Sub })
        if ($p.Missing.Count) { $line += '  (' + (T 'set.pack_missing' ((@($p.Missing) | ForEach-Object { $_ -replace '^DARNER_', '' }) -join ', ')) + ')' }
        Write-Host $line
    }
    Write-Host ''
    Write-Host (T 'auto.todo_title') -ForegroundColor Cyan
    $todo = @(Get-Todo $pc)
    if (-not $todo.Count) { Write-Host "  $(T 'todo.nothing')" }
    foreach ($t in $todo) { Write-Host ('  [{0,-4}] {1}' -f $t.Level.ToUpperInvariant(), $t.Text) }
    Write-Host ''
    Write-Host (T 'sys.components') -ForegroundColor Cyan
    Write-Host ('  ' + (T "comp.card.$(Get-CardKind $pc)" $pc.Gpu.Name))
    if ($DriverPages[[string]$pc.Gpu.Vendor]) { Write-Host ('  {0,-40} {1}' -f (T 'sys.driver'), $DriverPages[[string]$pc.Gpu.Vendor]) }
    foreach ($c in @(Get-Components $pc | Where-Object Show)) { Write-Host ('  {0,-40} {1}' -f $c.Name, (Format-ComponentState $c)) }
    Write-Host ''
    Write-Host (T 'set.command') -ForegroundColor Cyan
    Write-Host ('  ' + (Format-Command $script:DarnerExe $plan.Args $plan.Env))
    Write-Host ''
    if ($plan.CliMode -eq 'run') {
        Write-Host (T 'check.run_env') -ForegroundColor Cyan
        foreach ($k in $plan.Env.Keys) { Write-Host "  $k=$($plan.Env[$k])" }
    } else {
        Write-Host (T 'check.rows') -ForegroundColor Cyan
        $rows = Get-ProfileRows $plan.Profile
        $items = Get-MenuItems $script:DarnerExe
        $notes = @(Test-MenuRows $rows $items)
        foreach ($k in $rows.Keys) {
            $bad = $notes | Where-Object { $_.Var -eq $k } | Select-Object -First 1
            $line = "  $k=$($rows[$k])"
            if (-not $bad) { Write-Host $line }
            elseif ($bad.Kind -eq 'unknown') { Write-Host ($line + '  <- ' + (T 'check.row_unknown')) -ForegroundColor Yellow }
            else { Write-Host ($line + '  <- ' + (T 'check.row_value' (($bad.Takes | ForEach-Object { if ($_) { $_ } else { '(none)' } }) -join ' '))) -ForegroundColor Yellow }
        }
        if (-not $items) { Write-Host ('  ' + (T 'check.rows_unchecked')) -ForegroundColor DarkGray }
        else { Write-Host ('  ' + (T 'check.rows_checked' $items.Count)) -ForegroundColor DarkGray }
    }
    $runs = Get-RunLogs
    if ($runs.Count) {
        Write-Host ''
        Write-Host ((T 'stats.analysis') + ": $($runs[0].Name)") -ForegroundColor Cyan
        Write-Host (Format-Analysis (Get-RunAnalysis $runs[0].FullName))
    }
    return
}

# ---------------------------------------------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------------------------------------------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:shell="clr-namespace:System.Windows.Shell;assembly=PresentationFramework"
        Title="VICE HUB | GTA VI" WindowStyle="None" Background="#080A11"
        ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen" Width="1180" Height="720"
        FontFamily="Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <shell:WindowChrome.WindowChrome>
    <shell:WindowChrome CaptionHeight="0" ResizeBorderThickness="0" GlassFrameThickness="0" CornerRadius="0"/>
  </shell:WindowChrome.WindowChrome>
  <Window.Resources>
    <LinearGradientBrush x:Key="Accent" StartPoint="0,0" EndPoint="1,0.35">
      <GradientStop Color="#F43F7A" Offset="0"/><GradientStop Color="#FF7A59" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="AccentHover" StartPoint="0,0" EndPoint="1,0.35">
      <GradientStop Color="#FF548D" Offset="0"/><GradientStop Color="#FF8F6B" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="GlassRim" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#66FFFFFF" Offset="0"/>
      <GradientStop Color="#22FFFFFF" Offset="0.38"/>
      <GradientStop Color="#12FFFFFF" Offset="0.72"/>
      <GradientStop Color="#30FFFFFF" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="GlassRimStrong" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#9EFFFFFF" Offset="0"/>
      <GradientStop Color="#3AFFFFFF" Offset="0.45"/>
      <GradientStop Color="#56FFFFFF" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="GlassTopSheen" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#22FFFFFF" Offset="0"/>
      <GradientStop Color="#08FFFFFF" Offset="0.28"/>
      <GradientStop Color="#00FFFFFF" Offset="0.65"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="PlayGloss" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#5CFFFFFF" Offset="0"/>
      <GradientStop Color="#14FFFFFF" Offset="0.48"/>
      <GradientStop Color="#00FFFFFF" Offset="0.52"/>
    </LinearGradientBrush>
    <SolidColorBrush x:Key="Fg" Color="#F4F7FC"/>
    <SolidColorBrush x:Key="Muted" Color="#9AA6BE"/>
    <SolidColorBrush x:Key="CardBg" Color="#8C101522"/>
    <SolidColorBrush x:Key="CardLine" Color="#2CFFFFFF"/>
    <Style TargetType="TextBlock"><Setter Property="Foreground" Value="{StaticResource Fg}"/></Style>
    <Style x:Key="Caption" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8E9AB4"/><Setter Property="FontSize" Value="10"/>
      <Setter Property="FontWeight" Value="Bold"/><Setter Property="Margin" Value="0,0,0,12"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{StaticResource CardBg}"/>
      <Setter Property="BorderBrush" Value="{StaticResource GlassRim}"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="16"/>
      <Setter Property="Padding" Value="20,16"/>
    </Style>
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#CBD4E6"/><Setter Property="FontSize" Value="12"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="10,0.5"/><Setter Property="GroupName" Value="nav"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="10" Height="29">
          <Grid>
            <Rectangle x:Name="bar" Width="3" HorizontalAlignment="Left" Margin="2,6,0,6" RadiusX="1.5" RadiusY="1.5" Fill="{StaticResource Accent}" Visibility="Collapsed"/>
            <StackPanel Orientation="Horizontal" Margin="13,0,0,0" VerticalAlignment="Center">
              <TextBlock Text="{TemplateBinding Tag}" FontFamily="Segoe MDL2 Assets" FontSize="13" Width="24" Foreground="{TemplateBinding Foreground}" VerticalAlignment="Center"/>
              <ContentPresenter VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="b" Property="Background" Value="#1CFFFFFF"/>
            <Setter Property="Foreground" Value="White"/>
          </Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="b" Property="Background" Value="#2AFFFFFF"/>
            <Setter TargetName="b" Property="BorderBrush" Value="#52FFFFFF"/>
            <Setter TargetName="bar" Property="Visibility" Value="Visible"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="NavGroup" TargetType="TextBlock">
      <Setter Property="FontSize" Value="8.8"/><Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Foreground" Value="#A4B2CC"/><Setter Property="Margin" Value="16,7,12,2"/>
    </Style>
    <Style x:Key="Tab" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#C4CEE0"/><Setter Property="FontSize" Value="10.8"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="1,0"/><Setter Property="GroupName" Value="tabs"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="pill" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="14" Padding="11,6">
          <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="pill" Property="Background" Value="#18FFFFFF"/>
            <Setter Property="Foreground" Value="White"/>
          </Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="pill" Property="Background" Value="Transparent"/>
            <Setter TargetName="pill" Property="BorderBrush" Value="Transparent"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="Bold"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Pill" TargetType="ToggleButton">
      <Setter Property="Foreground" Value="#DCE3F0"/><Setter Property="FontSize" Value="12"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,7,7"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="b" Background="#281E273B" BorderBrush="#2EFFFFFF" BorderThickness="1" CornerRadius="10" Padding="13,6.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="b" Property="Background" Value="#3C2D3B56"/>
            <Setter TargetName="b" Property="BorderBrush" Value="#66FFFFFF"/>
            <Setter Property="Foreground" Value="White"/>
          </Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="b" Property="Background" Value="{StaticResource Accent}"/>
            <Setter TargetName="b" Property="BorderBrush" Value="#88FFFFFF"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.32"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{StaticResource Fg}"/><Setter Property="FontSize" Value="12"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,4"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Grid Background="Transparent">
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border x:Name="box" Width="18" Height="18" CornerRadius="6" Background="#261D263A" BorderBrush="#48FFFFFF" BorderThickness="1" VerticalAlignment="Top" Margin="0,1,11,0">
            <TextBlock x:Name="mark" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="10.5" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Hidden"/>
          </Border>
          <ContentPresenter Grid.Column="1" VerticalAlignment="Top"/>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#88FFFFFF"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="box" Property="Background" Value="{StaticResource Accent}"/>
            <Setter TargetName="box" Property="BorderBrush" Value="#99FFFFFF"/>
            <Setter TargetName="mark" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.38"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Border x:Name="track" Width="54" Height="24" CornerRadius="12" Background="#301E293B" BorderBrush="#48FFFFFF" BorderThickness="1">
          <Grid>
            <TextBlock x:Name="lbl" Text="OFF" FontSize="9" FontWeight="Bold" Foreground="#94A3B8" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,7,0"/>
            <Ellipse x:Name="knob" Width="18" Height="18" Fill="#E2E8F0" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="2,0,0,0"/>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="track" Property="BorderBrush" Value="#99FFFFFF"/>
          </Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="track" Property="Background" Value="#CC10B981"/>
            <Setter TargetName="track" Property="BorderBrush" Value="#AA6EE7B7"/>
            <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
            <Setter TargetName="knob" Property="Margin" Value="0,0,2,0"/>
            <Setter TargetName="knob" Property="Fill" Value="White"/>
            <Setter TargetName="lbl" Property="Text" Value="ON"/>
            <Setter TargetName="lbl" Property="Foreground" Value="White"/>
            <Setter TargetName="lbl" Property="HorizontalAlignment" Value="Left"/>
            <Setter TargetName="lbl" Property="Margin" Value="8,0,0,0"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="WsCard" TargetType="Border">
      <Setter Property="CornerRadius" Value="13"/>
      <Setter Property="Padding" Value="14,11"/>
      <Setter Property="Margin" Value="0,0,0,9"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Background" Value="#2C12192B"/>
      <Setter Property="BorderBrush" Value="#26FFFFFF"/>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="#461E2942"/>
          <Setter Property="BorderBrush" Value="#70FF6B95"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Foreground" Value="White"/><Setter Property="FontWeight" Value="Bold"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{StaticResource Accent}" BorderBrush="#88FFFFFF" BorderThickness="1" CornerRadius="27" Padding="22,8" RenderTransformOrigin="0.5,0.5">
          <Border.RenderTransform><ScaleTransform x:Name="sc" ScaleX="1" ScaleY="1"/></Border.RenderTransform>
          <Border.Effect>
            <DropShadowEffect x:Name="sh" Color="#F43F7A" BlurRadius="26" ShadowDepth="0" Opacity="0.48"/>
          </Border.Effect>
          <Grid>
            <Border CornerRadius="26" Margin="-21,-7,-21,0" Height="26" VerticalAlignment="Top" Background="{StaticResource PlayGloss}" IsHitTestVisible="False"/>
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="b" Property="Background" Value="{StaticResource AccentHover}"/>
            <Setter TargetName="b" Property="BorderBrush" Value="#E0FFFFFF"/>
            <Trigger.EnterActions>
              <BeginStoryboard>
                <Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="1.038" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="1.038" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard>
              </BeginStoryboard>
            </Trigger.EnterActions>
            <Trigger.ExitActions>
              <BeginStoryboard>
                <Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="1.0" Duration="0:0:0.20"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="1.0" Duration="0:0:0.20"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard>
              </BeginStoryboard>
            </Trigger.ExitActions>
          </Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Trigger.EnterActions>
              <BeginStoryboard>
                <Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="0.97" Duration="0:0:0.08"/>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="0.97" Duration="0:0:0.08"/>
                </Storyboard>
              </BeginStoryboard>
            </Trigger.EnterActions>
            <Trigger.ExitActions>
              <BeginStoryboard>
                <Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="1.03" Duration="0:0:0.14"/>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="1.03" Duration="0:0:0.14"/>
                </Storyboard>
              </BeginStoryboard>
            </Trigger.ExitActions>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Ghost" TargetType="Button">
      <Setter Property="Foreground" Value="{StaticResource Fg}"/><Setter Property="FontSize" Value="12"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="#3A1A2236" BorderBrush="#38FFFFFF" BorderThickness="1" CornerRadius="10" Padding="13,7">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="b" Property="Background" Value="#5428344E"/>
            <Setter TargetName="b" Property="BorderBrush" Value="#7AFFFFFF"/>
          </Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.82"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.38"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="GlassCircle" TargetType="Button">
      <Setter Property="Foreground" Value="#F4F7FC"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="#78121726" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" CornerRadius="27" RenderTransformOrigin="0.5,0.5">
          <Border.RenderTransform><ScaleTransform x:Name="sc" ScaleX="1" ScaleY="1"/></Border.RenderTransform>
          <Grid>
            <Border CornerRadius="26" Height="24" VerticalAlignment="Top" Background="{StaticResource PlayGloss}" Opacity="0.45" IsHitTestVisible="False"/>
            <ContentPresenter x:Name="cp" HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
              <ContentPresenter.RenderTransform><RotateTransform x:Name="rot" Angle="0"/></ContentPresenter.RenderTransform>
            </ContentPresenter>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="b" Property="Background" Value="#9C202840"/>
            <Setter TargetName="b" Property="BorderBrush" Value="{StaticResource GlassRimStrong}"/>
            <Trigger.EnterActions>
              <BeginStoryboard>
                <Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="1.07" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="1.07" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="rot" Storyboard.TargetProperty="Angle" To="45" Duration="0:0:0.26"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard>
              </BeginStoryboard>
            </Trigger.EnterActions>
            <Trigger.ExitActions>
              <BeginStoryboard>
                <Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="1.0" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="1.0" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="rot" Storyboard.TargetProperty="Angle" To="0" Duration="0:0:0.24"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard>
              </BeginStoryboard>
            </Trigger.ExitActions>
          </Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.82"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Icon" TargetType="Button">
      <Setter Property="Foreground" Value="#D4DCEE"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Width" Value="32"/><Setter Property="Height" Value="30"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="Transparent" CornerRadius="14"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#2AFFFFFF"/><Setter Property="Foreground" Value="White"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="IconClose" TargetType="Button" BasedOn="{StaticResource Icon}">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="Transparent" CornerRadius="14"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#C8E11D48"/><Setter Property="Foreground" Value="White"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#A00B0F1A"/><Setter Property="Foreground" Value="{StaticResource Fg}"/><Setter Property="BorderBrush" Value="#34FFFFFF"/>
      <Setter Property="CaretBrush" Value="White"/><Setter Property="SelectionBrush" Value="#F43F7A"/><Setter Property="Padding" Value="10,7"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="tb" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="10">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsFocused" Value="True"><Setter TargetName="tb" Property="BorderBrush" Value="#88FF6B95"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="7"/><Setter Property="MinWidth" Value="7"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
        <Track x:Name="PART_Track" IsDirectionReversed="True">
          <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="#4CFFFFFF" CornerRadius="3.5" Margin="1"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
        </Track>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Foreground" Value="{StaticResource Fg}"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="#DCE3F0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="b" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="8" Padding="10,6" Margin="0,1"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#1EFFFFFF"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#34F43F7A"/><Setter TargetName="b" Property="BorderBrush" Value="#70FF7A59"/><Setter Property="Foreground" Value="White"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="GlassSlider" TargetType="Slider">
      <Setter Property="IsMoveToPointEnabled" Value="True"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
        <Grid VerticalAlignment="Center" Height="22" Background="Transparent">
          <Border Height="4" CornerRadius="2" Background="#34FFFFFF" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track" VerticalAlignment="Center">
            <Track.DecreaseRepeatButton>
              <RepeatButton Command="Slider.DecreaseLarge" Focusable="False">
                <RepeatButton.Template><ControlTemplate TargetType="RepeatButton">
                  <Border Height="4" CornerRadius="2,0,0,2" Background="{StaticResource Accent}" VerticalAlignment="Center"/>
                </ControlTemplate></RepeatButton.Template>
              </RepeatButton>
            </Track.DecreaseRepeatButton>
            <Track.IncreaseRepeatButton>
              <RepeatButton Command="Slider.IncreaseLarge" Focusable="False">
                <RepeatButton.Template><ControlTemplate TargetType="RepeatButton">
                  <Border Height="4" Background="Transparent" VerticalAlignment="Center"/>
                </ControlTemplate></RepeatButton.Template>
              </RepeatButton>
            </Track.IncreaseRepeatButton>
            <Track.Thumb>
              <Thumb>
                <Thumb.Template><ControlTemplate TargetType="Thumb">
                  <Border x:Name="th" Width="12" Height="12" CornerRadius="6" Background="White" BorderBrush="#99FFFFFF" BorderThickness="1">
                    <Border.Effect><DropShadowEffect Color="#000000" BlurRadius="6" ShadowDepth="1" Opacity="0.45"/></Border.Effect>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="th" Property="Width" Value="14"/><Setter TargetName="th" Property="Height" Value="14"/><Setter TargetName="th" Property="CornerRadius" Value="7"/></Trigger>
                    <Trigger Property="IsDragging" Value="True"><Setter TargetName="th" Property="Width" Value="15"/><Setter TargetName="th" Property="Height" Value="15"/><Setter TargetName="th" Property="CornerRadius" Value="7.5"/><Setter TargetName="th" Property="Background" Value="#FFFFB8C8"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate></Thumb.Template>
              </Thumb>
            </Track.Thumb>
          </Track>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>

  <Viewbox x:Name="Scale" Stretch="Uniform">
  <Border x:Name="Root" Width="1180" Height="720" CornerRadius="0" Background="#080A11" BorderThickness="0" RenderTransformOrigin="0.5,0.5">
    <Border.RenderTransform><ScaleTransform x:Name="RootScale" ScaleX="1" ScaleY="1"/></Border.RenderTransform>
    <Grid>
      <Grid.Clip><RectangleGeometry x:Name="RootClip" Rect="0,0,1180,720"/></Grid.Clip>

      <!-- Layer 0: Full-bleed living media backdrop (unified GPU parallax stage for 60 FPS video + artwork) -->
      <Grid x:Name="BackdropHost" IsHitTestVisible="False">
        <Canvas x:Name="Hero" Width="1180" Height="720"/>
        <Grid x:Name="HeroStage" RenderTransformOrigin="0.5,0.5">
          <Grid.RenderTransform>
            <TransformGroup>
              <ScaleTransform x:Name="HeroScale" ScaleX="1.03" ScaleY="1.03"/>
              <TranslateTransform x:Name="HeroPan" X="0" Y="0"/>
            </TransformGroup>
          </Grid.RenderTransform>
          <Image x:Name="HeroImageA" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
          <MediaElement x:Name="HeroVideo" LoadedBehavior="Manual" UnloadedBehavior="Manual" IsMuted="True" Stretch="UniformToFill" Visibility="Collapsed"/>
          <Image x:Name="HeroImageB" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality" Opacity="0"/>
        </Grid>

        <!-- Cinematic dark readability scrim (leaves Lucia & headlights luminous on the right) -->
        <Grid x:Name="HeroScrim">
          <Rectangle>
            <Rectangle.Fill>
              <LinearGradientBrush StartPoint="0,0" EndPoint="1,0.15">
                <GradientStop Color="#9806080F" Offset="0"/>
                <GradientStop Color="#5606080F" Offset="0.34"/>
                <GradientStop Color="#1806080F" Offset="0.68"/>
                <GradientStop Color="#3806080F" Offset="1"/>
              </LinearGradientBrush>
            </Rectangle.Fill>
          </Rectangle>
          <Rectangle>
            <Rectangle.Fill>
              <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                <GradientStop Color="#5206080F" Offset="0"/>
                <GradientStop Color="#0606080F" Offset="0.28"/>
                <GradientStop Color="#1406080F" Offset="0.58"/>
                <GradientStop Color="#D606080F" Offset="1"/>
              </LinearGradientBrush>
            </Rectangle.Fill>
          </Rectangle>
        </Grid>
      </Grid>

      <!-- Layer 1: Smooth real frosted Liquid Glass veil for non-home pages (GPU cached + crossfade layer) -->
      <Grid x:Name="PageGlassVeil" Opacity="0" IsHitTestVisible="False">
        <Image x:Name="PageBlur" Margin="-24" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="LowQuality">
          <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
          <Image.Effect><BlurEffect Radius="38" RenderingBias="Performance"/></Image.Effect>
        </Image>
        <Image x:Name="PageBlurB" Margin="-24" Stretch="UniformToFill" Opacity="0" RenderOptions.BitmapScalingMode="LowQuality">
          <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
          <Image.Effect><BlurEffect Radius="38" RenderingBias="Performance"/></Image.Effect>
        </Image>
        <Rectangle Fill="#BA070A12"/>
        <Rectangle>
          <Rectangle.Fill>
            <RadialGradientBrush Center="0.82,0.18" RadiusX="0.6" RadiusY="0.6">
              <GradientStop Color="#1EFF7A59" Offset="0"/>
              <GradientStop Color="#00000000" Offset="1"/>
            </RadialGradientBrush>
          </Rectangle.Fill>
        </Rectangle>
      </Grid>

      <!-- Layer 2: Floating Liquid Glass layout -->
      <Grid x:Name="UiLayer" RenderTransformOrigin="0.5,0.5">
        <Grid.RenderTransform><ScaleTransform x:Name="UiLayerScale" ScaleX="1" ScaleY="1"/></Grid.RenderTransform>
        <Grid.ColumnDefinitions><ColumnDefinition Width="244"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

        <!-- Floating Liquid Glass Sidebar (GPU-cached pixel-aligned blur + cursor specular sheen + ambient aura) -->
        <Grid x:Name="SidebarGlass" Margin="14,14,0,14" Width="230" Height="692">
          <Grid.RenderTransform><TranslateTransform x:Name="SidebarSlide" X="0"/></Grid.RenderTransform>
          <Grid.Clip><RectangleGeometry Rect="0,0,230,692" RadiusX="18" RadiusY="18"/></Grid.Clip>
          <Canvas IsHitTestVisible="False">
            <Image x:Name="SidebarBlur" Width="1180" Height="720" Canvas.Left="-14" Canvas.Top="-14" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="LowQuality">
              <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
              <Image.Effect><BlurEffect Radius="32" RenderingBias="Performance"/></Image.Effect>
            </Image>
            <Image x:Name="SidebarBlurB" Width="1180" Height="720" Canvas.Left="-14" Canvas.Top="-14" Stretch="UniformToFill" Opacity="0" RenderOptions.BitmapScalingMode="LowQuality">
              <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
              <Image.Effect><BlurEffect Radius="32" RenderingBias="Performance"/></Image.Effect>
            </Image>
          </Canvas>
          <Rectangle Fill="#840B0F1A" IsHitTestVisible="False"/>
          <Ellipse Width="240" Height="190" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="-55,-65,0,0" Opacity="0.24" IsHitTestVisible="False">
            <Ellipse.Fill>
              <RadialGradientBrush>
                <GradientStop x:Name="SidebarAuraStop" Color="#FF5E88" Offset="0"/>
                <GradientStop Color="#00000000" Offset="1"/>
              </RadialGradientBrush>
            </Ellipse.Fill>
          </Ellipse>
          <Rectangle Fill="{StaticResource GlassTopSheen}" IsHitTestVisible="False"/>
          <Rectangle x:Name="SidebarSheen" Opacity="0" IsHitTestVisible="False">
            <Rectangle.Fill>
              <RadialGradientBrush x:Name="SidebarSheenBrush" Center="0.5,0.5" GradientOrigin="0.5,0.5" RadiusX="0.72" RadiusY="0.28">
                <GradientStop Color="#22FFFFFF" Offset="0"/>
                <GradientStop Color="#00FFFFFF" Offset="1"/>
              </RadialGradientBrush>
            </Rectangle.Fill>
          </Rectangle>
          <Border CornerRadius="18" BorderBrush="{StaticResource GlassRim}" BorderThickness="1">
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

              <!-- VICE HUB Brand Header -->
              <Grid x:Name="DragSide" Background="Transparent" Margin="16,13,16,6">
                <Image x:Name="Logo" Height="1" Visibility="Collapsed"/>
                <TextBlock x:Name="LogoText" Visibility="Collapsed"/>
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <Border x:Name="BrandLogoBadge" Width="40" Height="40" CornerRadius="12" Background="{StaticResource Accent}" BorderThickness="1.5" RenderTransformOrigin="0.5,0.5">
                    <Border.RenderTransform>
                      <TransformGroup>
                        <ScaleTransform x:Name="BrandLogoScale" ScaleX="1" ScaleY="1"/>
                        <RotateTransform x:Name="BrandLogoRot" Angle="0"/>
                        <TranslateTransform x:Name="BrandLogoFloat" Y="0"/>
                      </TransformGroup>
                    </Border.RenderTransform>
                    <Border.BorderBrush>
                      <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                        <LinearGradientBrush.RelativeTransform>
                          <RotateTransform x:Name="BrandRimRot" CenterX="0.5" CenterY="0.5" Angle="0"/>
                        </LinearGradientBrush.RelativeTransform>
                        <GradientStop Color="#FFB870" Offset="0"/>
                        <GradientStop Color="#FF4D8D" Offset="0.48"/>
                        <GradientStop Color="#C084FC" Offset="0.82"/>
                        <GradientStop Color="#FFE08A" Offset="1"/>
                      </LinearGradientBrush>
                    </Border.BorderBrush>
                    <Border.Effect><DropShadowEffect x:Name="BrandLogoGlow" Color="#F43F7A" BlurRadius="16" ShadowDepth="0" Opacity="0.58"/></Border.Effect>
                    <Grid ClipToBounds="True">
                      <Border CornerRadius="10.5" Height="19" VerticalAlignment="Top" Background="{StaticResource PlayGloss}" Opacity="0.72" IsHitTestVisible="False"/>
                      <Rectangle x:Name="BrandLogoSheen" Width="18" Height="56" Opacity="0" IsHitTestVisible="False" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="-24,0,0,0" RenderTransformOrigin="0.5,0.5">
                        <Rectangle.Fill>
                          <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                            <GradientStop Color="#00FFFFFF" Offset="0"/>
                            <GradientStop Color="#96FFFFFF" Offset="0.5"/>
                            <GradientStop Color="#00FFFFFF" Offset="1"/>
                          </LinearGradientBrush>
                        </Rectangle.Fill>
                        <Rectangle.RenderTransform>
                          <TransformGroup>
                            <RotateTransform Angle="24"/>
                            <TranslateTransform x:Name="BrandLogoSheenX" X="0"/>
                          </TransformGroup>
                        </Rectangle.RenderTransform>
                      </Rectangle>
                      <Canvas Width="26" Height="20" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False">
                        <Path Data="M 3.5,3.2 L 9.5,16.8 L 15.5,3.2" Stroke="White" StrokeThickness="2.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                        <Path Data="M 21,3.2 L 21,16.8" Stroke="White" StrokeThickness="2.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                        <Ellipse Canvas.Left="19" Canvas.Top="1.2" Width="4" Height="4" Fill="#FFE08A"/>
                      </Canvas>
                    </Grid>
                  </Border>
                  <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
                    <TextBlock x:Name="BrandTitle" Text="VICE HUB" FontSize="23" FontWeight="Bold" LineHeight="22" Margin="0,-1,0,0">
                      <TextBlock.RenderTransform>
                        <TranslateTransform x:Name="BrandTitleFloat" Y="0"/>
                      </TextBlock.RenderTransform>
                      <TextBlock.Foreground>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0.3">
                          <GradientStop Color="#FFFFFF" Offset="0"/>
                          <GradientStop Color="#FFD4E5" Offset="0.52"/>
                          <GradientStop Color="#FFC48C" Offset="1"/>
                        </LinearGradientBrush>
                      </TextBlock.Foreground>
                      <TextBlock.Effect>
                        <DropShadowEffect x:Name="BrandTitleGlow" Color="#FF3D8A" BlurRadius="10" ShadowDepth="0" Opacity="0.82"/>
                      </TextBlock.Effect>
                    </TextBlock>
                    <Border x:Name="BrandAccentBar" Height="2.2" Width="64" HorizontalAlignment="Left" CornerRadius="1.1" Margin="0,1,0,2" ClipToBounds="True">
                      <Border.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                          <GradientStop Color="#FF4D8D" Offset="0"/>
                          <GradientStop Color="#FFA25B" Offset="0.55"/>
                          <GradientStop Color="#C084FC" Offset="1"/>
                        </LinearGradientBrush>
                      </Border.Background>
                      <Rectangle x:Name="BrandBarGlint" Width="22" Height="3" HorizontalAlignment="Left" Opacity="0.9" IsHitTestVisible="False">
                        <Rectangle.Fill>
                          <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                            <GradientStop Color="#00FFFFFF" Offset="0"/>
                            <GradientStop Color="#E8FFF5D6" Offset="0.5"/>
                            <GradientStop Color="#00FFFFFF" Offset="1"/>
                          </LinearGradientBrush>
                        </Rectangle.Fill>
                        <Rectangle.RenderTransform>
                          <TranslateTransform x:Name="BrandBarGlintX" X="-24"/>
                        </Rectangle.RenderTransform>
                      </Rectangle>
                    </Border>
                    <TextBlock Text="GTA VI  &#xB7;  v2.6" FontSize="8.8" FontWeight="SemiBold" Foreground="#B4C2DA" Margin="0,0,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Grid>

              <StackPanel Grid.Row="1" Margin="0,2,0,0">
                <TextBlock Uid="nav.grp.play" Style="{StaticResource NavGroup}" Margin="16,2,12,2"/>
                <RadioButton x:Name="NavHome" Style="{StaticResource Nav}" Tag="&#xE80F;" Uid="nav.home"/>
                <RadioButton x:Name="NavSettings" Style="{StaticResource Nav}" Tag="&#xE7F4;" Uid="nav.settings"/>
                <RadioButton x:Name="NavAuto" Style="{StaticResource Nav}" Tag="&#xE945;" Uid="nav.auto"/>
                <TextBlock Uid="nav.grp.mods" Style="{StaticResource NavGroup}"/>
                <RadioButton x:Name="NavWorkshop" Style="{StaticResource Nav}" Tag="&#xE7B8;" Uid="nav.workshop"/>
                <RadioButton x:Name="NavEngines" Style="{StaticResource Nav}" Tag="&#xE950;" Uid="nav.engines"/>
                <RadioButton x:Name="NavGallery" Style="{StaticResource Nav}" Tag="&#xEB9F;" Uid="nav.gallery"/>
                <RadioButton x:Name="NavNews" Style="{StaticResource Nav}" Tag="&#xE789;" Uid="nav.news"/>
                <TextBlock Uid="nav.grp.sys" Style="{StaticResource NavGroup}"/>
                <RadioButton x:Name="NavStats" Style="{StaticResource Nav}" Tag="&#xE9D2;" Uid="nav.stats"/>
                <RadioButton x:Name="NavSystem" Style="{StaticResource Nav}" Tag="&#xE713;" Uid="nav.system"/>
              </StackPanel>

              <StackPanel Grid.Row="2" Margin="14,6,14,0">
                <Rectangle Height="1" Fill="#22FFFFFF" Margin="2,0,2,10"/>
                <TextBlock Uid="side.library" FontSize="9.5" FontWeight="Bold" Foreground="#8E9AB4" Margin="4,0,0,7"/>
                <Border x:Name="GameTile" Background="#24FFFFFF" BorderBrush="#36FFFFFF" BorderThickness="1" CornerRadius="13" Padding="8" Cursor="Hand" RenderTransformOrigin="0.5,0.5">
                  <Border.RenderTransform><TransformGroup><ScaleTransform ScaleX="1" ScaleY="1"/><TranslateTransform X="0" Y="0"/></TransformGroup></Border.RenderTransform>
                  <StackPanel Orientation="Horizontal">
                    <Grid Width="42" Height="42">
                      <Border CornerRadius="10" Background="{StaticResource Accent}">
                        <TextBlock Text="VI" FontWeight="Bold" FontSize="15" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </Border>
                      <Image x:Name="GameCardArt" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality">
                        <Image.Clip><RectangleGeometry Rect="0,0,42,42" RadiusX="10" RadiusY="10"/></Image.Clip>
                      </Image>
                      <Border CornerRadius="10" BorderBrush="#55FFFFFF" BorderThickness="1" IsHitTestVisible="False"/>
                    </Grid>
                    <StackPanel Margin="10,0,0,0" VerticalAlignment="Center" Width="128">
                      <TextBlock Uid="side.game" FontSize="12" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/>
                      <StackPanel Orientation="Horizontal" Margin="0,2,0,0">
                        <Ellipse x:Name="GameDot" Width="6" Height="6" Fill="#34D399" Margin="0,1,5,0"/>
                        <TextBlock x:Name="GameState" FontSize="10.5" Foreground="#34D399" TextTrimming="CharacterEllipsis"/>
                      </StackPanel>
                    </StackPanel>
                  </StackPanel>
                </Border>
                <Border Margin="0,8,0,0" Padding="10,6" CornerRadius="10" Background="#1AFFFFFF" BorderBrush="#24FFFFFF" BorderThickness="1">
                  <TextBlock x:Name="SideMetaText" FontSize="10" FontWeight="SemiBold" Foreground="#C4D0E6" HorizontalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                </Border>
              </StackPanel>

              <Border Grid.Row="4" Margin="12,0,12,12" Padding="10,8" CornerRadius="13" Background="#1CFFFFFF" BorderBrush="#2AFFFFFF" BorderThickness="1">
                <StackPanel Orientation="Horizontal">
                  <Border Width="34" Height="34" CornerRadius="17" Background="#32FFFFFF" BorderBrush="#52FFFFFF" BorderThickness="1">
                    <TextBlock x:Name="UserInitials" FontSize="12" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  </Border>
                  <StackPanel Margin="10,0,0,0" VerticalAlignment="Center">
                    <TextBlock x:Name="UserName" FontSize="12" FontWeight="SemiBold" Foreground="White"/>
                    <StackPanel Orientation="Horizontal" Margin="0,1,0,0">
                      <Ellipse Width="6" Height="6" Fill="#34D399" Margin="0,1,5,0"/>
                      <TextBlock x:Name="UserTier" FontSize="10.5" Foreground="#B4C0D6" MaxWidth="136" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                  </StackPanel>
                </StackPanel>
              </Border>
            </Grid>
          </Border>
        </Grid>

        <!-- Main Right Column -->
        <Grid Grid.Column="1">
          <Grid.RowDefinitions><RowDefinition Height="62"/><RowDefinition Height="*"/></Grid.RowDefinitions>

          <!-- Floating Liquid Glass Top Bar -->
          <Grid x:Name="DragTop" Background="Transparent" Margin="20,14,16,0">
            <Grid.RenderTransform><TranslateTransform x:Name="TopBarSlide" Y="0"/></Grid.RenderTransform>
            <!-- Segmented Liquid Glass Nav Capsule with smooth sliding indicator -->
            <Border HorizontalAlignment="Left" VerticalAlignment="Center" Height="38" CornerRadius="19" Padding="4" Background="#960B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1">
              <Grid x:Name="TopTabsGrid">
                <Border x:Name="TabActivePill" HorizontalAlignment="Left" VerticalAlignment="Stretch" Width="0" CornerRadius="14" Background="#34FFFFFF" BorderBrush="#66FFFFFF" BorderThickness="1" IsHitTestVisible="False" Opacity="0">
                  <Border.RenderTransform><TranslateTransform x:Name="TabPillX" X="0"/></Border.RenderTransform>
                </Border>
                <StackPanel x:Name="TopTabsPanel" Orientation="Horizontal" VerticalAlignment="Center">
                  <RadioButton x:Name="TabHome" Style="{StaticResource Tab}" Uid="tab.home"/>
                  <RadioButton x:Name="TabWorkshop" Style="{StaticResource Tab}" Uid="tab.workshop"/>
                  <RadioButton x:Name="TabEngines" Style="{StaticResource Tab}" Uid="tab.engines"/>
                  <RadioButton x:Name="TabSettings" Style="{StaticResource Tab}" Uid="tab.settings"/>
                  <RadioButton x:Name="TabGallery" Style="{StaticResource Tab}" Uid="tab.gallery"/>
                  <RadioButton x:Name="TabNews" Style="{StaticResource Tab}" Uid="tab.news"/>
                </StackPanel>
              </Grid>
            </Border>

            <!-- Action Capsule (Cinema, Preview Launch, Scene, Audio + Volume Slider, Theme Folder, Data Folder, Bell, Min, Fullscreen, Close) -->
            <Border HorizontalAlignment="Right" VerticalAlignment="Center" Height="38" CornerRadius="19" Padding="6,0" Background="#960B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1">
              <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="TopCinema" Style="{StaticResource Icon}" Content="&#xE740;"/>
                <Button x:Name="TopPreview" Style="{StaticResource Icon}" Content="&#xE714;"/>
                <Button x:Name="TopScene" Style="{StaticResource Icon}" Content="&#xE8B9;"/>
                <Button x:Name="TopAudio" Style="{StaticResource Icon}" Content="&#xE767;"/>
                <Slider x:Name="AudioSlider" Style="{StaticResource GlassSlider}" Width="62" Minimum="0" Maximum="100" Value="30" Margin="0,0,4,0"/>
                <Button x:Name="TopTheme" Style="{StaticResource Icon}" Content="&#xEB9F;"/>
                <Rectangle Width="1" Height="16" Fill="#2EFFFFFF" Margin="3,0"/>
                <Button x:Name="TopFolder" Style="{StaticResource Icon}" Content="&#xED25;"/>
                <Grid>
                  <Button x:Name="TopStreamer" Style="{StaticResource Icon}" Content="&#xE72E;"/>
                  <Border x:Name="StreamerDot" Width="7" Height="7" CornerRadius="4" Background="#22D3EE" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,5,7,0" IsHitTestVisible="False" Visibility="Collapsed"/>
                </Grid>
                <Grid>
                  <Button x:Name="TopBell" Style="{StaticResource Icon}" Content="&#xEA8F;"/>
                  <Border x:Name="BellDot" Width="7" Height="7" CornerRadius="4" Background="#FF5E7E" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,5,7,0" IsHitTestVisible="False" Visibility="Collapsed"/>
                </Grid>
                <Rectangle Width="1" Height="16" Fill="#2EFFFFFF" Margin="3,0"/>
                <Button x:Name="TopMin" Style="{StaticResource Icon}" Content="&#xE921;" FontSize="10"/>
                <Button x:Name="TopFullscreen" Style="{StaticResource Icon}" Content="&#xE922;" FontSize="10"/>
                <Button x:Name="TopClose" Style="{StaticResource IconClose}" Content="&#xE8BB;" FontSize="10"/>
              </StackPanel>
            </Border>
          </Grid>

          <!-- Content Pages -->
          <Grid Grid.Row="1">
            <!-- PAGE: HOME -->
            <Grid x:Name="PageHome">
              <Grid.RenderTransform><TranslateTransform Y="0"/></Grid.RenderTransform>
              <!-- Editorial Hero Title Top-Left (tucked cleanly left of artwork center) -->
              <StackPanel x:Name="HeroTitleBlock" VerticalAlignment="Top" HorizontalAlignment="Left" Margin="24,18,0,0">
                <StackPanel.RenderTransform><TranslateTransform x:Name="HeroTitleSlide" Y="0"/></StackPanel.RenderTransform>
                <Border HorizontalAlignment="Left" CornerRadius="11" Padding="10,4.5" Background="#860B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" Margin="0,0,0,10">
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Ellipse Width="6" Height="6" Fill="#34D399" Margin="0,0,7,0"/>
                    <TextBlock Text="VICE HUB  |  XBOX SERIES ON PC" FontSize="9.5" FontWeight="Bold" Foreground="#E4EBF8"/>
                  </StackPanel>
                </Border>
                <TextBlock Text="G R A N D   T H E F T   A U T O" FontSize="10" FontWeight="Bold" Foreground="#E4ECF8" Margin="2,0,0,-4"/>
                <TextBlock x:Name="HeroMainTitle" Text="GTA VI" FontSize="66" LineHeight="62" FontWeight="Bold" Margin="0,2,0,0">
                  <TextBlock.Foreground>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                      <GradientStop Color="#FFFFFF" Offset="0.1"/>
                      <GradientStop Color="#FFE3EE" Offset="0.72"/>
                      <GradientStop Color="#FFBDD4" Offset="1"/>
                    </LinearGradientBrush>
                  </TextBlock.Foreground>
                  <TextBlock.Effect>
                    <DropShadowEffect Color="#000000" BlurRadius="24" ShadowDepth="4" Opacity="0.78"/>
                  </TextBlock.Effect>
                </TextBlock>
              </StackPanel>

              <!-- Top-Right Liquid Glass Scene Carousel, Live Name & Audio Visualizer Capsule -->
              <Border x:Name="ScenePill" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,18,26,0" CornerRadius="17" Padding="12,6,12,5" Background="#8A0B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1">
                <StackPanel>
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <StackPanel x:Name="SceneDots" Orientation="Horizontal" VerticalAlignment="Center"/>
                    <TextBlock x:Name="SceneNameText" Text="Vice Sunset" MinWidth="84" FontSize="10" FontWeight="SemiBold" Foreground="#C4CFE4" VerticalAlignment="Center" Margin="8,0,0,0"/>
                    <Rectangle Width="1" Height="13" Fill="#32FFFFFF" Margin="10,0"/>
                    <StackPanel x:Name="EqPill" Orientation="Horizontal" VerticalAlignment="Center" Cursor="Hand">
                      <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Height="12" Margin="0,0,7,0">
                        <Border x:Name="EqBar1" Width="2.5" Height="12" CornerRadius="1.2" Background="#FF6B95" VerticalAlignment="Bottom" Margin="0,0,2,0" RenderTransformOrigin="0.5,1">
                          <Border.RenderTransform><ScaleTransform x:Name="EqScale1" ScaleY="0.45"/></Border.RenderTransform>
                        </Border>
                        <Border x:Name="EqBar2" Width="2.5" Height="12" CornerRadius="1.2" Background="#FF8A54" VerticalAlignment="Bottom" Margin="0,0,2,0" RenderTransformOrigin="0.5,1">
                          <Border.RenderTransform><ScaleTransform x:Name="EqScale2" ScaleY="0.90"/></Border.RenderTransform>
                        </Border>
                        <Border x:Name="EqBar3" Width="2.5" Height="12" CornerRadius="1.2" Background="#FFFFFF" VerticalAlignment="Bottom" RenderTransformOrigin="0.5,1">
                          <Border.RenderTransform><ScaleTransform x:Name="EqScale3" ScaleY="0.60"/></Border.RenderTransform>
                        </Border>
                      </StackPanel>
                      <TextBlock x:Name="NowPlayingText" Text="GTA VI - Drop" MaxWidth="134" TextTrimming="CharacterEllipsis" FontSize="10.5" FontWeight="SemiBold" Foreground="#E4ECF8" VerticalAlignment="Center"/>
                    </StackPanel>
                    <Button x:Name="BtnNextTrack" Style="{StaticResource Icon}" Width="22" Height="22" Margin="4,0,2,0" Content="&#xE893;" FontSize="9.5" Visibility="Collapsed"/>
                    <Button x:Name="BtnSaveTrack" Height="22" Margin="2,0,-2,0" Padding="7,0" Cursor="Hand" Visibility="Collapsed" FocusVisualStyle="{x:Null}">
                      <Button.Template>
                        <ControlTemplate TargetType="Button">
                          <Border x:Name="bd" CornerRadius="11" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                          </Border>
                          <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                              <Setter TargetName="bd" Property="Opacity" Value="0.90"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                              <Setter TargetName="bd" Property="Opacity" Value="0.72"/>
                            </Trigger>
                          </ControlTemplate.Triggers>
                        </ControlTemplate>
                      </Button.Template>
                      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock x:Name="SaveTrackIcon" Text="&#xE8A4;" FontFamily="Segoe MDL2 Assets" FontSize="9.5" VerticalAlignment="Center" Margin="0,0,4,0"/>
                        <TextBlock x:Name="SaveTrackText" Text="Enregistrer" FontSize="9.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                      </StackPanel>
                    </Button>
                  </StackPanel>
                  <Border x:Name="ReelProgressTrack" Height="2" CornerRadius="1" Background="#22FFFFFF" Margin="0,4,0,0">
                    <Border x:Name="ReelProgressFill" Height="2" CornerRadius="1" HorizontalAlignment="Stretch" RenderTransformOrigin="0,0.5" Background="{StaticResource Accent}">
                      <Border.RenderTransform><ScaleTransform x:Name="ReelProgressScale" ScaleX="0"/></Border.RenderTransform>
                    </Border>
                  </Border>
                </StackPanel>
              </Border>

              <!-- Bottom-Left Liquid Glass Play Dock -->
              <StackPanel x:Name="HeroPlayDock" VerticalAlignment="Bottom" HorizontalAlignment="Left" Margin="28,0,0,28">
                <StackPanel.RenderTransform><TranslateTransform x:Name="HeroDockSlide" Y="0"/></StackPanel.RenderTransform>
                <!-- First-launch 3-step guided setup bar (hidden once game folder & engine are ready) -->
                <Border x:Name="OnboardingBar" Visibility="Collapsed" HorizontalAlignment="Left" CornerRadius="13" Padding="12,9" Background="#AA0D1324" BorderBrush="#66FF6B95" BorderThickness="1" Margin="0,0,0,10">
                  <StackPanel>
                    <TextBlock Uid="home.onboard_title" FontSize="9.5" FontWeight="Bold" Foreground="#FF8FA3" Margin="0,0,0,6"/>
                    <StackPanel Orientation="Horizontal">
                      <Button x:Name="OnboardStep1" Style="{StaticResource Ghost}" Padding="10,5" FontSize="11" Margin="0,0,6,0"/>
                      <Button x:Name="OnboardStep2" Style="{StaticResource Ghost}" Padding="10,5" FontSize="11" Margin="0,0,6,0"/>
                      <Border CornerRadius="10" Padding="10,5" Background="#20FFFFFF" VerticalAlignment="Center">
                        <TextBlock Uid="home.step3" FontSize="11" Foreground="#CBD5E8" FontWeight="SemiBold"/>
                      </Border>
                    </StackPanel>
                  </StackPanel>
                </Border>
                <WrapPanel HorizontalAlignment="Left" Margin="0,0,0,11">
                  <Border x:Name="HeroProfilePill" HorizontalAlignment="Left" CornerRadius="11" Padding="11,5" Background="#880B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" Margin="0,0,7,0" Cursor="Hand">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                      <Ellipse Width="6" Height="6" Margin="0,0,8,0">
                        <Ellipse.Fill><SolidColorBrush x:Name="HeroProfileDotBrush" Color="#FF6B95"/></Ellipse.Fill>
                      </Ellipse>
                      <TextBlock x:Name="HeroSummary" Text="Series X  |  1440p  |  DLSS  |  FG 2X" FontSize="11" FontWeight="SemiBold" Foreground="#EFF4FC"/>
                      <TextBlock Text="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="9" Foreground="#A8B5CC" VerticalAlignment="Center" Margin="8,1,0,0"/>
                    </StackPanel>
                  </Border>
                  <Border x:Name="HeroEnginePill" HorizontalAlignment="Left" CornerRadius="11" Padding="10,5" Background="#880B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" Cursor="Hand">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                      <TextBlock Text="&#xE950;" FontFamily="Segoe MDL2 Assets" FontSize="10.5" Foreground="#38BDF8" VerticalAlignment="Center" Margin="0,0,6,0"/>
                      <TextBlock x:Name="HeroEngineText" Text="Darner Liquid" FontSize="11" FontWeight="SemiBold" Foreground="#E4ECF8"/>
                      <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="8" Foreground="#A8B5CC" VerticalAlignment="Center" Margin="6,1,0,0"/>
                    </StackPanel>
                  </Border>
                </WrapPanel>
                <StackPanel Orientation="Horizontal">
                  <Grid Width="264" Height="54">
                    <Border x:Name="PlayAura" Margin="-4" CornerRadius="30" Background="{StaticResource Accent}" Opacity="0.22" IsHitTestVisible="False">
                      <Border.Effect><BlurEffect Radius="18" RenderingBias="Performance"/></Border.Effect>
                    </Border>
                    <Button x:Name="PlayButton" Style="{StaticResource Primary}" Width="264" Height="54">
                      <StackPanel Orientation="Horizontal">
                        <TextBlock x:Name="PlayGlyph" Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="16" VerticalAlignment="Center" Margin="0,0,12,0" Foreground="White"/>
                        <TextBlock x:Name="PlayText" FontSize="16" FontWeight="Bold" VerticalAlignment="Center" Foreground="White"/>
                      </StackPanel>
                    </Button>
                    <Grid IsHitTestVisible="False">
                      <Grid.Clip><RectangleGeometry Rect="0,0,264,54" RadiusX="27" RadiusY="27"/></Grid.Clip>
                      <Rectangle x:Name="PlayShimmer" Width="76" Height="84" Opacity="0" Margin="-110,-15,0,0" HorizontalAlignment="Left">
                        <Rectangle.RenderTransform>
                          <TransformGroup>
                            <SkewTransform AngleX="-24"/>
                            <TranslateTransform x:Name="PlayShimmerX" X="0"/>
                          </TransformGroup>
                        </Rectangle.RenderTransform>
                        <Rectangle.Fill>
                          <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                            <GradientStop Color="#00FFFFFF" Offset="0"/>
                            <GradientStop Color="#44FFFFFF" Offset="0.5"/>
                            <GradientStop Color="#00FFFFFF" Offset="1"/>
                          </LinearGradientBrush>
                        </Rectangle.Fill>
                      </Rectangle>
                    </Grid>
                  </Grid>
                  <Button x:Name="PlayGear" Style="{StaticResource GlassCircle}" Width="54" Height="54" Margin="12,0,0,0" FontFamily="Segoe MDL2 Assets" FontSize="18" Content="&#xE713;"/>
                </StackPanel>
                <!-- Steam-style Playtime, Save Completion % & Last Session Strip -->
                <Border x:Name="HeroStatsStrip" CornerRadius="12" Padding="12,8" Margin="0,10,0,0" Background="#940B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" MaxWidth="448" HorizontalAlignment="Left">
                  <StackPanel>
                    <WrapPanel VerticalAlignment="Center">
                      <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,12,0">
                        <TextBlock Text="&#xE823;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="#38BDF8" VerticalAlignment="Center" Margin="0,0,5,0"/>
                        <TextBlock x:Name="HeroPlaytime" FontSize="11" FontWeight="SemiBold" Foreground="#EEF3FC" VerticalAlignment="Center"/>
                      </StackPanel>
                      <StackPanel x:Name="HeroSaveLink" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,12,0" Cursor="Hand">
                        <TextBlock Text="&#xE734;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="#FF6B95" VerticalAlignment="Center" Margin="0,0,5,0"/>
                        <TextBlock x:Name="HeroSavePct" FontSize="11" FontWeight="SemiBold" Foreground="#FFD1DC" VerticalAlignment="Center"/>
                      </StackPanel>
                      <StackPanel x:Name="HeroLastLink" Orientation="Horizontal" VerticalAlignment="Center" Cursor="Hand">
                        <Ellipse x:Name="HeroLastDot" Width="6" Height="6" Fill="#34D399" Margin="0,0,5,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="HeroLastBrief" FontSize="10.5" Foreground="#C4CFE4" VerticalAlignment="Center"/>
                      </StackPanel>
                    </WrapPanel>
                    <Grid x:Name="HeroSaveBarRow" Margin="0,6,0,0" Visibility="Collapsed">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="136"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                      <Border Height="4" CornerRadius="2" Background="#28FFFFFF" VerticalAlignment="Center" Margin="0,0,10,0">
                        <Border x:Name="HeroSaveBarFill" Height="4" Width="0" CornerRadius="2" HorizontalAlignment="Left" Background="{StaticResource Accent}"/>
                      </Border>
                      <TextBlock x:Name="HeroSaveMission" Grid.Column="1" FontSize="10" Foreground="#9FB0CC" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                    </Grid>
                  </StackPanel>
                </Border>
                <Border x:Name="CrashBanner" Visibility="Collapsed" CornerRadius="12" Padding="11,7" Margin="0,8,0,0" Background="#CC28101C" BorderBrush="#88FB7185" BorderThickness="1" MaxWidth="448" HorizontalAlignment="Left">
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE7BA;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#FB7185" VerticalAlignment="Center" Margin="0,0,8,0"/>
                    <TextBlock x:Name="CrashBannerText" Grid.Column="1" FontSize="10.8" FontWeight="SemiBold" Foreground="#FFE4E8" TextWrapping="Wrap" VerticalAlignment="Center"/>
                    <Button x:Name="CrashVerifyBtn" Grid.Column="2" Style="{StaticResource Ghost}" Uid="home.crash_btn_verify" Padding="9,3.5" FontSize="10.5" Margin="8,0,5,0"/>
                    <Button x:Name="CrashSupportBtn" Grid.Column="3" Style="{StaticResource Ghost}" Uid="home.crash_btn_support" Padding="9,3.5" FontSize="10.5" Margin="0"/>
                  </Grid>
                </Border>
                <Border CornerRadius="12" Padding="12,7" Margin="0,8,0,0" Background="#860B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" MaxWidth="448" HorizontalAlignment="Left">
                  <StackPanel>
                    <TextBlock x:Name="HomeInfo" FontSize="10.5" Foreground="#CBD5E8"/>
                    <TextBlock x:Name="HomeStatus" FontSize="11" FontWeight="SemiBold" Foreground="#FF9EB6" Margin="0,2,0,0" TextWrapping="Wrap"/>
                  </StackPanel>
                </Border>
              </StackPanel>

              <!-- Bottom-Right Two Real Frosted Liquid Glass Telemetry Cards (GPU cached + cursor spotlight + lift) -->
              <StackPanel x:Name="HeroCardsRow" Orientation="Horizontal" VerticalAlignment="Bottom" HorizontalAlignment="Right" Margin="0,0,26,28">
                <StackPanel.RenderTransform><TranslateTransform x:Name="HeroCardsSlide" Y="0"/></StackPanel.RenderTransform>
                <Grid x:Name="CardRun" Width="202" Height="130" Margin="0,0,14,0" Cursor="Hand" RenderTransformOrigin="0.5,0.5">
                  <Grid.RenderTransform><TransformGroup><ScaleTransform ScaleX="1" ScaleY="1"/><TranslateTransform X="0" Y="0"/></TransformGroup></Grid.RenderTransform>
                  <Grid.Clip><RectangleGeometry Rect="0,0,202,130" RadiusX="18" RadiusY="18"/></Grid.Clip>
                  <Canvas IsHitTestVisible="False">
                    <Image x:Name="CardRunBlur" Width="1180" Height="720" Canvas.Left="-736" Canvas.Top="-562" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="LowQuality">
                      <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
                      <Image.Effect><BlurEffect Radius="28" RenderingBias="Performance"/></Image.Effect>
                    </Image>
                    <Image x:Name="CardRunBlurB" Width="1180" Height="720" Canvas.Left="-736" Canvas.Top="-562" Stretch="UniformToFill" Opacity="0" RenderOptions.BitmapScalingMode="LowQuality">
                      <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
                      <Image.Effect><BlurEffect Radius="28" RenderingBias="Performance"/></Image.Effect>
                    </Image>
                  </Canvas>
                  <Rectangle Fill="#8E0D111C" IsHitTestVisible="False"/>
                  <Rectangle Fill="{StaticResource GlassTopSheen}" IsHitTestVisible="False"/>
                  <Rectangle x:Name="CardRunSheen" Opacity="0" IsHitTestVisible="False">
                    <Rectangle.Fill>
                      <RadialGradientBrush x:Name="CardRunSheenBrush" Center="0.5,0.5" GradientOrigin="0.5,0.5" RadiusX="0.7" RadiusY="0.7">
                        <GradientStop Color="#2EFFFFFF" Offset="0"/>
                        <GradientStop Color="#00FFFFFF" Offset="1"/>
                      </RadialGradientBrush>
                    </Rectangle.Fill>
                  </Rectangle>
                  <Ellipse Width="120" Height="90" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-35,-25,0" IsHitTestVisible="False" Opacity="0.34">
                    <Ellipse.Fill>
                      <RadialGradientBrush><GradientStop x:Name="CardRunGlowStop" Color="#FF4D7D" Offset="0"/><GradientStop Color="#00000000" Offset="1"/></RadialGradientBrush>
                    </Ellipse.Fill>
                  </Ellipse>
                  <Border x:Name="CardRunBorder" CornerRadius="18" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" Padding="16,14">
                    <Grid>
                      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <Border Width="22" Height="3" CornerRadius="1.5" Background="#FF5E88" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <TextBlock Uid="home.last_run" FontSize="10.5" FontWeight="Bold" Foreground="#C4CEE2"/>
                      </StackPanel>
                      <TextBlock x:Name="RunBig" Grid.Row="1" FontSize="29" FontWeight="Bold" Foreground="White" VerticalAlignment="Center" Margin="0,2,0,0"/>
                      <TextBlock x:Name="RunSub" Grid.Row="2" FontSize="10.5" Foreground="#B4C0D6" TextWrapping="Wrap"/>
                    </Grid>
                  </Border>
                </Grid>

                <Grid x:Name="CardFg" Width="202" Height="130" Cursor="Hand" RenderTransformOrigin="0.5,0.5">
                  <Grid.RenderTransform><TransformGroup><ScaleTransform ScaleX="1" ScaleY="1"/><TranslateTransform X="0" Y="0"/></TransformGroup></Grid.RenderTransform>
                  <Grid.Clip><RectangleGeometry Rect="0,0,202,130" RadiusX="18" RadiusY="18"/></Grid.Clip>
                  <Canvas IsHitTestVisible="False">
                    <Image x:Name="CardFgBlur" Width="1180" Height="720" Canvas.Left="-952" Canvas.Top="-562" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="LowQuality">
                      <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
                      <Image.Effect><BlurEffect Radius="28" RenderingBias="Performance"/></Image.Effect>
                    </Image>
                    <Image x:Name="CardFgBlurB" Width="1180" Height="720" Canvas.Left="-952" Canvas.Top="-562" Stretch="UniformToFill" Opacity="0" RenderOptions.BitmapScalingMode="LowQuality">
                      <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
                      <Image.Effect><BlurEffect Radius="28" RenderingBias="Performance"/></Image.Effect>
                    </Image>
                  </Canvas>
                  <Rectangle Fill="#8E0D111C" IsHitTestVisible="False"/>
                  <Rectangle Fill="{StaticResource GlassTopSheen}" IsHitTestVisible="False"/>
                  <Rectangle x:Name="CardFgSheen" Opacity="0" IsHitTestVisible="False">
                    <Rectangle.Fill>
                      <RadialGradientBrush x:Name="CardFgSheenBrush" Center="0.5,0.5" GradientOrigin="0.5,0.5" RadiusX="0.7" RadiusY="0.7">
                        <GradientStop Color="#2EFFFFFF" Offset="0"/>
                        <GradientStop Color="#00FFFFFF" Offset="1"/>
                      </RadialGradientBrush>
                    </Rectangle.Fill>
                  </Rectangle>
                  <Ellipse Width="120" Height="90" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-35,-25,0" IsHitTestVisible="False" Opacity="0.36">
                    <Ellipse.Fill>
                      <RadialGradientBrush><GradientStop x:Name="CardFgGlowStop" Color="#FF8A54" Offset="0"/><GradientStop Color="#00000000" Offset="1"/></RadialGradientBrush>
                    </Ellipse.Fill>
                  </Ellipse>
                  <Border x:Name="CardFgBorder" CornerRadius="18" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" Padding="16,14">
                    <Grid>
                      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <Border Width="22" Height="3" CornerRadius="1.5" Background="#FF8A54" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <TextBlock Uid="home.auto_card" FontSize="10.5" FontWeight="Bold" Foreground="#FFB48C"/>
                      </StackPanel>
                      <TextBlock x:Name="FgBig" Grid.Row="1" FontSize="29" FontWeight="Bold" Foreground="White" VerticalAlignment="Center" Margin="0,2,0,0"/>
                      <TextBlock x:Name="FgSub" Grid.Row="2" FontSize="10.5" Foreground="#C8D2E6" TextWrapping="Wrap"/>
                    </Grid>
                  </Border>
                </Grid>
              </StackPanel>
            </Grid>

            <!-- PAGE: AUTO-CONFIG -->
            <ScrollViewer x:Name="PageAuto" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
              <ScrollViewer.RenderTransform><TranslateTransform Y="0"/></ScrollViewer.RenderTransform>
              <StackPanel Margin="20,10,16,20">
                <Border CornerRadius="16" Padding="22,18" BorderBrush="{StaticResource GlassRimStrong}" BorderThickness="1">
                  <Border.Background>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0.4">
                      <GradientStop Color="#AA221226" Offset="0"/>
                      <GradientStop Color="#AA4D1838" Offset="0.55"/>
                      <GradientStop Color="#AA9A2E4B" Offset="1"/>
                    </LinearGradientBrush>
                  </Border.Background>
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <StackPanel>
                      <StackPanel Orientation="Horizontal">
                        <TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" FontSize="18" Foreground="#FF8DA8" VerticalAlignment="Center" Margin="0,0,10,0"/>
                        <TextBlock Uid="auto.title" FontSize="20" FontWeight="Bold" Foreground="White"/>
                      </StackPanel>
                      <TextBlock Uid="auto.desc" FontSize="12" Foreground="#E4EBF8" TextWrapping="Wrap" Margin="0,6,0,10" MaxWidth="500" HorizontalAlignment="Left"/>
                      <CheckBox x:Name="AutoOnLaunch" Style="{StaticResource Check}" Uid="auto.on_launch"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                      <Button x:Name="AutoApply" Style="{StaticResource Ghost}" Height="44" MinWidth="200" Margin="0">
                        <StackPanel Orientation="Horizontal">
                          <TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/>
                          <TextBlock Uid="auto.apply" FontWeight="Bold" FontSize="12.5"/>
                        </StackPanel>
                      </Button>
                      <TextBlock x:Name="AutoApplied" FontSize="10.5" Foreground="#DCE4F4" HorizontalAlignment="Center" Margin="0,6,0,0"/>
                    </StackPanel>
                  </Grid>
                </Border>
                <Grid Margin="0,14,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <StackPanel>
                    <Border Style="{StaticResource Card}">
                      <StackPanel>
                        <TextBlock Uid="auto.pc_title" Style="{StaticResource Caption}"/>
                        <Grid x:Name="PcTable"/>
                      </StackPanel>
                    </Border>
                    <Border Style="{StaticResource Card}" Margin="0,14,0,0">
                      <StackPanel>
                        <TextBlock Uid="auto.todo_title" Style="{StaticResource Caption}"/>
                        <StackPanel x:Name="TodoList"/>
                      </StackPanel>
                    </Border>
                  </StackPanel>
                  <StackPanel Grid.Column="2">
                    <Border Style="{StaticResource Card}">
                      <StackPanel>
                        <TextBlock Uid="auto.why_title" Style="{StaticResource Caption}"/>
                        <StackPanel x:Name="ReasonList"/>
                        <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
                          <Button x:Name="AutoReset" Style="{StaticResource Ghost}" Uid="auto.reset_adjust"/>
                          <Button x:Name="AutoDetails" Style="{StaticResource Ghost}" Uid="auto.details"/>
                        </StackPanel>
                        <TextBox x:Name="RigDetails" Margin="0,10,0,0" IsReadOnly="True" TextWrapping="Wrap" FontFamily="Consolas" FontSize="11" Visibility="Collapsed" MaxHeight="240" VerticalScrollBarVisibility="Auto"/>
                      </StackPanel>
                    </Border>
                  </StackPanel>
                </Grid>
              </StackPanel>
            </ScrollViewer>

            <!-- PAGE: SETTINGS -->
            <ScrollViewer x:Name="PageSettings" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
              <ScrollViewer.RenderTransform><TranslateTransform Y="0"/></ScrollViewer.RenderTransform>
              <StackPanel Margin="20,10,16,20">
                <Border x:Name="AutoBanner" CornerRadius="14" Padding="16,11" BorderBrush="#64FF6B95" BorderThickness="1" Background="#86241224">
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" Foreground="#FF7A9A" VerticalAlignment="Center" Margin="0,0,10,0"/>
                    <TextBlock x:Name="AutoBannerText" Grid.Column="1" FontSize="12" TextWrapping="Wrap" VerticalAlignment="Center"/>
                    <Button x:Name="AutoBannerButton" Grid.Column="2" Style="{StaticResource Ghost}" Uid="set.auto_again" Margin="10,0,0,0" Visibility="Collapsed"/>
                  </Grid>
                </Border>
                <Grid Margin="0,14,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <Border Style="{StaticResource Card}" VerticalAlignment="Top">
                    <StackPanel>
                      <TextBlock Uid="set.profile" Style="{StaticResource Caption}"/>
                      <TextBlock Uid="set.console" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,0,0,6"/>
                      <WrapPanel x:Name="ConsoleRow"/>
                      <StackPanel x:Name="ResBlock">
                        <TextBlock Uid="set.res" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,10,0,6"/>
                        <WrapPanel x:Name="ResRow"/>
                      </StackPanel>
                      <TextBlock Uid="set.dlss" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,10,0,6"/>
                      <WrapPanel x:Name="DlssRow"/>
                      <Grid x:Name="DlssHintRow" Margin="0,0,0,4">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <TextBlock x:Name="DlssHint" FontSize="10.5" Foreground="{StaticResource Muted}" TextWrapping="Wrap" VerticalAlignment="Center"/>
                        <ContentControl x:Name="DlssInstallSlot" Grid.Column="1" Margin="8,0,0,0"/>
                      </Grid>
                      <TextBlock x:Name="FgLabel" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,10,0,6"/>
                      <WrapPanel x:Name="FgRow"/>
                      <WrapPanel x:Name="FgTypeRow"/>
                      <TextBlock Uid="set.fps" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,10,0,6"/>
                      <WrapPanel x:Name="FpsRow"/>
                      <TextBlock Uid="set.rt" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,10,0,6"/>
                      <WrapPanel x:Name="RtRow"/>
                      <TextBlock x:Name="RtHint" FontSize="10.5" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,0,0,4"/>
                      <Rectangle Height="1" Fill="#22FFFFFF" Margin="0,12,0,10"/>
                      <CheckBox x:Name="PreloadCheck" Style="{StaticResource Check}" Uid="set.preload"/>
                      <CheckBox x:Name="CloseAppsCheck" Style="{StaticResource Check}"/>
                      <CheckBox x:Name="CsvCheck" Style="{StaticResource Check}" Uid="set.csv"/>
                    </StackPanel>
                  </Border>
                  <Border Grid.Column="2" Style="{StaticResource Card}" VerticalAlignment="Top">
                    <StackPanel>
                      <TextBlock Uid="set.configs" Style="{StaticResource Caption}"/>
                      <WrapPanel x:Name="ConfigRow"/>
                      <TextBlock x:Name="ConfigHint" FontSize="10.5" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,0,0,8"/>
                      <Grid Margin="0,0,0,16">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <TextBox x:Name="ConfigName"/>
                        <Button x:Name="ConfigSave" Grid.Column="1" Style="{StaticResource Ghost}" Uid="set.config_save" Margin="8,0,0,0"/>
                        <Button x:Name="ConfigDelete" Grid.Column="2" Style="{StaticResource Ghost}" Uid="set.config_delete" Margin="8,0,0,0"/>
                      </Grid>
                      <TextBlock Uid="set.mods_title" Style="{StaticResource Caption}"/>
                      <StackPanel x:Name="ModList" Margin="0,0,0,12"/>
                      <TextBlock Uid="set.packs_title" Style="{StaticResource Caption}"/>
                      <StackPanel x:Name="PackList"/>
                      <TextBlock Uid="set.extra" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,12,0,6"/>
                      <TextBox x:Name="ExtraBox" FontFamily="Consolas"/>
                      <TextBlock Uid="set.command" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,12,0,6"/>
                      <TextBox x:Name="CommandBox" IsReadOnly="True" TextWrapping="Wrap" FontFamily="Consolas" FontSize="10.5" Foreground="#B8C4DA" MaxHeight="120" VerticalScrollBarVisibility="Auto"/>
                      <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
                        <Button x:Name="CopyCommand" Style="{StaticResource Ghost}" Uid="set.copy"/>
                      </StackPanel>
                    </StackPanel>
                  </Border>
                </Grid>
              </StackPanel>
            </ScrollViewer>

            <!-- PAGE: STATS -->
            <Grid x:Name="PageStats" Margin="20,10,16,20" Visibility="Collapsed">
              <Grid.RenderTransform><TranslateTransform Y="0"/></Grid.RenderTransform>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border Style="{StaticResource Card}">
                <Grid>
                  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                  <TextBlock Uid="stats.runs" Style="{StaticResource Caption}"/>
                  <ListBox x:Name="RunList" Grid.Row="1" FontFamily="Consolas" FontSize="11.5"/>
                  <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,12,0,0">
                    <Button x:Name="OpenLogs" Style="{StaticResource Ghost}" Uid="stats.open_logs"/>
                    <Button x:Name="OpenGame" Style="{StaticResource Ghost}" Uid="stats.open_game"/>
                    <Button x:Name="RefreshRuns" Style="{StaticResource Ghost}" FontFamily="Segoe MDL2 Assets" Content="&#xE72C;"/>
                  </StackPanel>
                </Grid>
              </Border>
              <Border Grid.Column="2" Style="{StaticResource Card}" VerticalAlignment="Top">
                <StackPanel>
                  <TextBlock Uid="stats.analysis_title" Style="{StaticResource Caption}"/>
                  <Border Background="#96090D16" BorderBrush="#26FFFFFF" BorderThickness="1" CornerRadius="12" Padding="14,12">
                    <TextBlock x:Name="Analysis" FontFamily="Consolas" FontSize="11.5" TextWrapping="Wrap" Foreground="#E4EBF8"/>
                  </Border>
                </StackPanel>
              </Border>
            </Grid>

            <!-- PAGE: SYSTEM -->
            <ScrollViewer x:Name="PageSystem" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
              <ScrollViewer.RenderTransform><TranslateTransform Y="0"/></ScrollViewer.RenderTransform>
              <StackPanel Margin="20,10,16,20">
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Uid="sys.paths" Style="{StaticResource Caption}"/>
                    <TextBlock Uid="sys.game" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0"/>
                    <Grid Margin="0,5,0,12">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBox x:Name="GamePath" IsReadOnly="True"/>
                      <Button x:Name="BrowseGame" Grid.Column="1" Style="{StaticResource Ghost}" Uid="sys.browse" Margin="8,0,0,0"/>
                    </Grid>
                    <TextBlock Uid="sys.darner" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0"/>
                    <Grid Margin="0,5,0,10">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBox x:Name="DarnerPath" IsReadOnly="True"/>
                      <Button x:Name="BrowseDarner" Grid.Column="1" Style="{StaticResource Ghost}" Uid="sys.browse" Margin="8,0,0,0"/>
                      <Button x:Name="GetDarner" Grid.Column="2" Style="{StaticResource Ghost}" Uid="sys.get_darner" Margin="8,0,0,0" Visibility="Collapsed"/>
                    </Grid>
                    <Grid Margin="0,-2,0,12">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBlock x:Name="DarnerOrigin" FontSize="11" TextWrapping="Wrap" VerticalAlignment="Center"/>
                      <Button x:Name="UseSourceBuild" Grid.Column="1" Style="{StaticResource Ghost}" Uid="sys.use_source" Margin="8,0,0,0" Visibility="Collapsed"/>
                    </Grid>
                    <Grid x:Name="NearbyRow" Margin="0,-2,0,12" Visibility="Collapsed">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBlock x:Name="NearbyText" FontSize="11" TextWrapping="Wrap" VerticalAlignment="Center" Foreground="#34D399"/>
                      <Button x:Name="UseNearby" Grid.Column="1" Style="{StaticResource Ghost}" Uid="sys.use_nearby" Margin="8,0,0,0"/>
                    </Grid>
                    <TextBlock Uid="sys.saves" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0"/>
                    <Grid Margin="0,5,0,5">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBox x:Name="SavesPath" IsReadOnly="True"/>
                      <Button x:Name="BrowseSaves" Grid.Column="1" Style="{StaticResource Ghost}" Uid="sys.browse" Margin="8,0,0,0"/>
                      <Button x:Name="DefaultSaves" Grid.Column="2" Style="{StaticResource Ghost}" Uid="sys.saves_reset" Margin="8,0,0,0" Visibility="Collapsed"/>
                    </Grid>
                    <TextBlock x:Name="SavesWhy" FontSize="11" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,0,0,10"/>
                    <TextBlock x:Name="HomePath" FontSize="11" Foreground="{StaticResource Muted}" TextWrapping="Wrap"/>
                  </StackPanel>
                </Border>
                <!-- Official-style Verify & Repair + Save Slots Manager -->
                <Grid Margin="0,14,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <Border Style="{StaticResource Card}" VerticalAlignment="Top">
                    <StackPanel>
                      <Grid>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <TextBlock Uid="verify.title" Style="{StaticResource Caption}" VerticalAlignment="Center"/>
                        <Border x:Name="VerifyBadge" Grid.Column="1" CornerRadius="8" Padding="8,3" Background="#24FFFFFF" BorderBrush="#36FFFFFF" BorderThickness="1" VerticalAlignment="Center" Margin="8,0,0,8">
                          <TextBlock x:Name="VerifyBadgeText" FontSize="10.5" FontWeight="SemiBold" Foreground="#DCE3F0"/>
                        </Border>
                      </Grid>
                      <TextBlock Uid="verify.sub" FontSize="11" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,0,0,10"/>
                      <WrapPanel Margin="0,0,0,8">
                        <Button x:Name="VerifyScanBtn" Style="{StaticResource Primary}" Uid="verify.btn_scan" Padding="14,6" FontSize="11.5" Margin="0,0,8,6"/>
                        <Button x:Name="VerifyRepairBtn" Style="{StaticResource Ghost}" Uid="verify.btn_repair" Padding="12,6" FontSize="11.5" Margin="0,0,8,6" IsEnabled="False"/>
                      </WrapPanel>
                      <ProgressBar x:Name="VerifyBar" Height="5" Minimum="0" Maximum="100" Value="0" Foreground="#34D399" Background="#22FFFFFF" BorderThickness="0" Margin="0,0,0,8" Visibility="Collapsed"/>
                      <StackPanel x:Name="VerifyList"/>
                    </StackPanel>
                  </Border>
                  <Border Grid.Column="2" Style="{StaticResource Card}" VerticalAlignment="Top">
                    <StackPanel>
                      <Grid>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <TextBlock Uid="saves.title" Style="{StaticResource Caption}" VerticalAlignment="Center"/>
                        <Button x:Name="SaveOpenBackupsBtn" Grid.Column="1" Style="{StaticResource Ghost}" Uid="saves.btn_open" Padding="9,4" FontSize="10.5" Margin="8,0,0,8"/>
                      </Grid>
                      <Border CornerRadius="9" Padding="10,7" Background="#2210B981" BorderBrush="#4034D399" BorderThickness="1" Margin="0,0,0,10">
                        <TextBlock x:Name="SaveActiveText" FontSize="11.5" FontWeight="SemiBold" Foreground="#A7F3D0" TextWrapping="Wrap"/>
                      </Border>
                      <Grid Margin="0,0,0,10">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <Grid>
                          <TextBox x:Name="SaveSlotLabel"/>
                          <TextBlock x:Name="SaveSlotHint" Uid="saves.label_hint" FontSize="11" Foreground="#6F7E99" Margin="11,0,10,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
                        </Grid>
                        <Button x:Name="SaveCreateBtn" Grid.Column="1" Style="{StaticResource Primary}" Uid="saves.btn_create" Padding="12,6" FontSize="11.5" Margin="8,0,0,0"/>
                      </Grid>
                      <StackPanel x:Name="SaveSlotsList"/>
                    </StackPanel>
                  </Border>
                </Grid>
                <Grid Margin="0,14,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <Border Style="{StaticResource Card}" VerticalAlignment="Top">
                    <StackPanel>
                      <Grid>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <TextBlock Uid="sys.components" Style="{StaticResource Caption}" VerticalAlignment="Center"/>
                        <Button x:Name="DriverLink" Grid.Column="1" Style="{StaticResource Ghost}" Uid="sys.driver" Margin="8,0,0,8" Visibility="Collapsed"/>
                        <Button x:Name="InstallMissing" Grid.Column="2" Style="{StaticResource Ghost}" Uid="sys.install_missing" Margin="8,0,0,8" Visibility="Collapsed"/>
                      </Grid>
                      <Border x:Name="InstallPanel" CornerRadius="12" Padding="12,10" Margin="0,0,0,10" Background="#6C2A142C" BorderBrush="#64FF6B95" BorderThickness="1" Visibility="Collapsed">
                        <StackPanel>
                          <TextBlock x:Name="InstallText" FontSize="12" FontWeight="SemiBold" TextWrapping="Wrap"/>
                          <ProgressBar x:Name="InstallBar" Height="6" Margin="0,6,0,4" Minimum="0" Maximum="100" Foreground="#FF5E88" Background="#28FFFFFF" BorderThickness="0"/>
                          <TextBlock x:Name="InstallLine" FontSize="10.5" Foreground="{StaticResource Muted}" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                      </Border>
                      <StackPanel x:Name="ComponentList"/>
                    </StackPanel>
                  </Border>
                  <StackPanel Grid.Column="2">
                    <Border Style="{StaticResource Card}">
                      <StackPanel>
                        <TextBlock Uid="sys.processes" Style="{StaticResource Caption}"/>
                        <TextBlock x:Name="ProcessText" FontSize="12" TextWrapping="Wrap" Foreground="#DCE3F0"/>
                        <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
                          <Button x:Name="EndLeftover" Style="{StaticResource Ghost}" Uid="sys.end_leftover"/>
                          <Button x:Name="RefreshPc" Style="{StaticResource Ghost}" Uid="sys.refresh"/>
                        </StackPanel>
                      </StackPanel>
                    </Border>
                    <Border Style="{StaticResource Card}" Margin="0,14,0,0">
                      <StackPanel>
                        <TextBlock Uid="sys.maintenance" Style="{StaticResource Caption}"/>
                        <WrapPanel>
                          <Button x:Name="OpenHome" Style="{StaticResource Ghost}" Uid="sys.open_home" Margin="0,0,8,8"/>
                          <Button x:Name="OpenSettingsFile" Style="{StaticResource Ghost}" Uid="sys.open_settings" Margin="0,0,8,8"/>
                          <Button x:Name="ClearShaders" Style="{StaticResource Ghost}" Uid="sys.clear_shaders" Margin="0,0,8,8"/>
                          <Button x:Name="ClearDstorageBtn" Style="{StaticResource Ghost}" Uid="sys.clear_dstorage" Margin="0,0,8,8"/>
                          <Button x:Name="ExportSupportBtn" Style="{StaticResource Ghost}" Uid="sys.export_support" Margin="0,0,8,8"/>
                          <Button x:Name="BackupSavesBtn" Style="{StaticResource Ghost}" Uid="sys.backup_saves" Margin="0,0,8,8"/>
                          <Button x:Name="DefenderExclBtn" Style="{StaticResource Ghost}" Uid="sys.defender_excl" Margin="0,0,8,8"/>
                          <Button x:Name="ReplayTourBtn" Style="{StaticResource Ghost}" Uid="sys.replay_tour" Margin="0,0,8,8"/>
                        </WrapPanel>
                        <TextBlock Uid="sys.updates" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,8,0,4"/>
                        <TextBlock x:Name="VersionText" FontSize="11" TextWrapping="Wrap" Foreground="{StaticResource Muted}"/>
                        <CheckBox x:Name="AutoUpdate" Style="{StaticResource Check}" Uid="sys.auto_update" Margin="0,6,0,0"/>
                        <WrapPanel Margin="0,8,0,0">
                          <Button x:Name="UpdateNow" Style="{StaticResource Ghost}" Uid="sys.update_now" Margin="0,0,8,6"/>
                          <Button x:Name="UpdateEngineNow" Style="{StaticResource Ghost}" Uid="sys.update_engine" Margin="0,0,8,6"/>
                        </WrapPanel>
                        <CheckBox x:Name="BetaChannel" Style="{StaticResource Check}" Uid="sys.beta" Margin="0,8,0,0"/>
                        <TextBlock Uid="sys.beta_note" FontSize="11" TextWrapping="Wrap" Foreground="{StaticResource Muted}" Margin="0,2,0,0"/>
                        <TextBlock Uid="sys.language" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,10,0,6"/>
                        <WrapPanel x:Name="LanguageRow"/>
                        <TextBlock Uid="discord.title" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,12,0,4"/>
                        <CheckBox x:Name="DiscordRpcCheck" Style="{StaticResource Check}" Uid="discord.toggle" Margin="0,2,0,0"/>
                        <StackPanel Orientation="Horizontal" Margin="26,3,0,0">
                          <Ellipse x:Name="DiscordRpcDot" Width="7" Height="7" Fill="#94A3B8" Margin="0,0,6,0" VerticalAlignment="Center"/>
                          <TextBlock x:Name="DiscordRpcStatus" FontSize="10.5" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
                        </StackPanel>
                        <TextBlock Uid="streamer.title" FontSize="12" FontWeight="SemiBold" Foreground="#DCE3F0" Margin="0,12,0,4"/>
                        <CheckBox x:Name="StreamerModeCheck" Style="{StaticResource Check}" Uid="streamer.toggle" Margin="0,2,0,0"/>
                        <StackPanel Orientation="Horizontal" Margin="26,3,0,0">
                          <Ellipse x:Name="StreamerModeDot" Width="7" Height="7" Fill="#94A3B8" Margin="0,0,6,0" VerticalAlignment="Center"/>
                          <TextBlock x:Name="StreamerModeStatus" FontSize="10.5" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
                        </StackPanel>
                      </StackPanel>
                    </Border>
                  </StackPanel>
                </Grid>
              </StackPanel>
            </ScrollViewer>

            <!-- PAGE WORKSHOP MODS -->
            <ScrollViewer x:Name="PageWorkshop" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" Padding="24,10,24,22" RenderTransformOrigin="0.5,0.5">
              <ScrollViewer.RenderTransform><TranslateTransform Y="0"/></ScrollViewer.RenderTransform>
              <StackPanel>
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Uid="ws.title" Style="{StaticResource Caption}"/>
                    <TextBlock Uid="ws.sub" FontSize="12" Foreground="#DCE3F0" TextWrapping="Wrap" Margin="0,0,0,6"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBlock x:Name="WsStatsText" FontSize="11" FontWeight="SemiBold" Foreground="#86EFAC" VerticalAlignment="Center"/>
                      <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock Uid="ws.preset.label" FontSize="10.5" Foreground="#94A3B8" VerticalAlignment="Center" Margin="0,0,6,0"/>
                        <Button x:Name="WsPresetSolo" Style="{StaticResource Ghost}" Uid="ws.preset.solo" Padding="9,3.5" FontSize="10.5" Margin="0,0,5,0"/>
                        <Button x:Name="WsPresetRestore" Style="{StaticResource Primary}" Padding="9,3.5" FontSize="10.5" Margin="0,0,5,0" Visibility="Collapsed"/>
                        <Button x:Name="WsPresetAll" Style="{StaticResource Ghost}" Uid="ws.preset.all" Padding="9,3.5" FontSize="10.5" Margin="0,0,8,0"/>
                        <Rectangle Width="1" Height="15" Fill="#30FFFFFF" Margin="0,0,8,0"/>
                        <Button x:Name="WsPresetShare" Style="{StaticResource Ghost}" Uid="ws.share.btn" Padding="9,3.5" FontSize="10.5" Margin="0,0,5,0"/>
                        <Button x:Name="WsPresetImport" Style="{StaticResource Ghost}" Uid="ws.import.btn" Padding="9,3.5" FontSize="10.5" Margin="0"/>
                      </StackPanel>
                    </Grid>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <Grid>
                        <TextBox x:Name="WsSearch" Padding="32,7,34,7" FontSize="12"/>
                        <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#8898B6" IsHitTestVisible="False" VerticalAlignment="Center" HorizontalAlignment="Left" Margin="11,0,0,0"/>
                        <TextBlock x:Name="WsSearchHint" Uid="ws.search_hint" FontSize="11.5" Foreground="#7A87A0" IsHitTestVisible="False" VerticalAlignment="Center" Margin="34,0,34,0"/>
                        <Button x:Name="WsSearchClear" Style="{StaticResource Icon}" Content="&#xE8BB;" FontSize="9.5" Width="26" Height="26" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,4,0" Visibility="Collapsed"/>
                      </Grid>
                      <Button x:Name="WsUpdateAll" Grid.Column="1" Style="{StaticResource Primary}" Margin="8,0,0,0" Visibility="Collapsed"/>
                      <Button x:Name="WsOpenModsDir" Grid.Column="2" Style="{StaticResource Ghost}" Uid="ws.btn.open_dir" Margin="8,0,0,0"/>
                    </Grid>
                    <WrapPanel x:Name="WsFilterRow" Margin="0,2,0,0"/>
                    <Border x:Name="WsProgressPanel" Visibility="Collapsed" Background="#28162138" BorderBrush="#44FF6B95" BorderThickness="1" CornerRadius="10" Padding="12,8" Margin="0,8,0,0">
                      <StackPanel>
                        <TextBlock x:Name="WsProgressText" FontSize="12" FontWeight="SemiBold" Foreground="White"/>
                        <ProgressBar x:Name="WsProgressBar" Height="6" Margin="0,6,0,3" Background="#26FFFFFF" Foreground="{StaticResource Accent}" BorderThickness="0"/>
                        <TextBlock x:Name="WsProgressLine" FontSize="10.5" Foreground="{StaticResource Muted}" TextTrimming="CharacterEllipsis"/>
                      </StackPanel>
                    </Border>
                  </StackPanel>
                </Border>
                <StackPanel x:Name="WsFeaturedSection" Margin="0,4,0,6" Visibility="Collapsed">
                  <TextBlock Uid="ws.featured.title" Style="{StaticResource Caption}" Margin="4,0,0,8"/>
                  <UniformGrid x:Name="WsFeaturedGrid" Columns="4"/>
                </StackPanel>
                <StackPanel x:Name="WsList"/>
              </StackPanel>
            </ScrollViewer>

            <!-- PAGE ENGINES & LAUNCHERS WORKSHOP -->
            <ScrollViewer x:Name="PageEngines" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" Padding="24,10,24,22" RenderTransformOrigin="0.5,0.5">
              <ScrollViewer.RenderTransform><TranslateTransform Y="0"/></ScrollViewer.RenderTransform>
              <StackPanel>
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Uid="eng.title" Style="{StaticResource Caption}"/>
                    <TextBlock Uid="eng.sub" FontSize="12" Foreground="#DCE3F0" TextWrapping="Wrap" Margin="0,0,0,12"/>
                    <Border Background="#381A243C" BorderBrush="#55FF6B95" BorderThickness="1" CornerRadius="12" Padding="14,11" Margin="0,0,0,10">
                      <Grid>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <StackPanel VerticalAlignment="Center">
                          <TextBlock Uid="eng.rec_title" FontSize="10.5" FontWeight="Bold" Foreground="#FF8FA3"/>
                          <TextBlock x:Name="EngRecText" FontSize="12.5" FontWeight="SemiBold" Foreground="White" TextWrapping="Wrap" Margin="0,3,0,0"/>
                        </StackPanel>
                        <Button x:Name="EngRecBtn" Grid.Column="1" Style="{StaticResource Primary}" Uid="eng.rec_cta" Margin="12,0,0,0" VerticalAlignment="Center"/>
                      </Grid>
                    </Border>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBlock x:Name="EngGameStatus" FontSize="11.5" Foreground="#86EFAC" TextWrapping="Wrap" VerticalAlignment="Center"/>
                      <Button x:Name="EngPickGame" Grid.Column="1" Style="{StaticResource Ghost}" Uid="eng.pick_game" Margin="10,0,0,0"/>
                    </Grid>
                    <Border x:Name="EngProgressPanel" Visibility="Collapsed" Background="#28162138" BorderBrush="#44FF6B95" BorderThickness="1" CornerRadius="10" Padding="12,8" Margin="0,10,0,0">
                      <StackPanel>
                        <TextBlock x:Name="EngProgressText" FontSize="12" FontWeight="SemiBold" Foreground="White"/>
                        <ProgressBar x:Name="EngProgressBar" Height="6" Margin="0,6,0,3" Background="#26FFFFFF" Foreground="{StaticResource Accent}" BorderThickness="0"/>
                        <TextBlock x:Name="EngProgressLine" FontSize="10.5" Foreground="{StaticResource Muted}" TextTrimming="CharacterEllipsis"/>
                      </StackPanel>
                    </Border>
                  </StackPanel>
                </Border>
                <StackPanel x:Name="EngList"/>
              </StackPanel>
            </ScrollViewer>

            <!-- PAGE NEWS (DAILY AUTO-UPDATED) -->
            <ScrollViewer x:Name="PageNews" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" Padding="24,10,24,22" RenderTransformOrigin="0.5,0.5">
              <ScrollViewer.RenderTransform><TranslateTransform Y="0"/></ScrollViewer.RenderTransform>
              <StackPanel>
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel>
                        <TextBlock Uid="news.title" Style="{StaticResource Caption}"/>
                        <TextBlock Uid="news.sub" FontSize="12" Foreground="#DCE3F0" TextWrapping="Wrap"/>
                      </StackPanel>
                      <Button x:Name="NewsRefreshBtn" Grid.Column="1" Style="{StaticResource Primary}" Uid="news.refresh" VerticalAlignment="Top" Margin="12,0,0,0"/>
                    </Grid>
                    <TextBlock x:Name="NewsMeta" FontSize="11" Foreground="{StaticResource Muted}" Margin="0,8,0,8"/>
                    <WrapPanel x:Name="NewsFilterRow"/>
                  </StackPanel>
                </Border>
                <StackPanel x:Name="NewsList"/>
              </StackPanel>
            </ScrollViewer>

            <!-- PAGE GALLERY (In-Game GTA VI Phone Photos + PC Screenshots) -->
            <ScrollViewer x:Name="PageGallery" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" Padding="24,10,24,22" RenderTransformOrigin="0.5,0.5">
              <ScrollViewer.RenderTransform><TranslateTransform Y="0"/></ScrollViewer.RenderTransform>
              <StackPanel>
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel>
                        <TextBlock Uid="gal.title" Style="{StaticResource Caption}"/>
                        <TextBlock Uid="gal.sub" FontSize="12" Foreground="#DCE3F0" TextWrapping="Wrap"/>
                      </StackPanel>
                      <Button x:Name="GalleryRefreshBtn" Grid.Column="1" Style="{StaticResource Ghost}" Uid="gal.refresh" Margin="10,0,0,0" VerticalAlignment="Top"/>
                      <Button x:Name="GalleryPickDirBtn" Grid.Column="2" Style="{StaticResource Ghost}" Uid="gal.pick_dir" Margin="8,0,0,0" VerticalAlignment="Top"/>
                      <Button x:Name="GalleryOpenDirBtn" Grid.Column="3" Style="{StaticResource Ghost}" Uid="gal.open_dir" Margin="8,0,0,0" VerticalAlignment="Top"/>
                    </Grid>
                    <Grid Margin="0,10,0,0">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <WrapPanel x:Name="GalleryFilterRow"/>
                      <TextBlock x:Name="GalleryMeta" Grid.Column="1" FontSize="11" Foreground="#9FB0CC" VerticalAlignment="Center"/>
                    </Grid>
                  </StackPanel>
                </Border>
                <WrapPanel x:Name="GalleryGrid" Margin="0,10,0,0"/>
              </StackPanel>
            </ScrollViewer>

            <!-- Subtle Action / Notification Toast (bottom-right, clickable when linked to a page) -->
            <Border x:Name="ActionToast" Visibility="Collapsed" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,24,18" CornerRadius="12" Padding="14,9" Background="#EE10182B" BorderBrush="#6634D399" BorderThickness="1" IsHitTestVisible="False">
              <StackPanel Orientation="Horizontal">
                <Ellipse x:Name="ActionToastDot" Width="8" Height="8" Fill="#34D399" Margin="0,0,9,0" VerticalAlignment="Center"/>
                <TextBlock x:Name="ActionToastText" FontSize="11.5" FontWeight="SemiBold" Foreground="White" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>

            <!-- Frosted Busy Overlay -->
            <Border x:Name="Busy" Background="#A0070910" Visibility="Collapsed">
              <Border HorizontalAlignment="Center" VerticalAlignment="Center" CornerRadius="18" Padding="32,24" Background="#CC0F1422" BorderBrush="{StaticResource GlassRimStrong}" BorderThickness="1">
                <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
                  <TextBlock Text="&#xE895;" FontFamily="Segoe MDL2 Assets" FontSize="26" HorizontalAlignment="Center" Foreground="#FF6B95"/>
                  <TextBlock x:Name="BusyText" FontSize="13" FontWeight="SemiBold" Margin="0,10,0,0" HorizontalAlignment="Center"/>
                </StackPanel>
              </Border>
            </Border>
          </Grid>
        </Grid>
      </Grid>

      <!-- Layer 2.5: Cinema Mode Exit Hint Pill (click anywhere or press Esc/F to return) -->
      <Grid x:Name="CinemaExitLayer" Visibility="Collapsed" Opacity="0" Background="#01000000" Cursor="Hand">
        <Border HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,26" CornerRadius="16" Padding="16,8" Background="#900B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Ellipse Width="7" Height="7" Fill="#FF6B95" Margin="0,0,9,0"/>
            <TextBlock x:Name="CinemaExitText" Uid="home.cinema_hint" FontSize="11.5" FontWeight="SemiBold" Foreground="#EEF3FC"/>
          </StackPanel>
        </Border>
      </Grid>

      <!-- Layer 2.7: Floating Liquid Glass Update Notification Toast (visible on every page) -->
      <Border x:Name="UpdateToast" Visibility="Collapsed" Opacity="0" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,66,22,0" Width="356" CornerRadius="16" Padding="15,13" Background="#EC101626" BorderBrush="{StaticResource GlassRimStrong}" BorderThickness="1">
        <Border.RenderTransform><TranslateTransform x:Name="UpdateToastY" Y="-10"/></Border.RenderTransform>
        <Border.Effect><DropShadowEffect Color="#000000" BlurRadius="28" ShadowDepth="6" Opacity="0.58"/></Border.Effect>
        <StackPanel>
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <Ellipse x:Name="UpdateToastDot" Width="8" Height="8" Fill="#FF6B95" VerticalAlignment="Center" Margin="0,0,9,0"/>
            <TextBlock x:Name="UpdateToastTitle" Grid.Column="1" FontSize="12.5" FontWeight="Bold" Foreground="#F6F8FC" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            <Button x:Name="UpdateToastClose" Grid.Column="2" Style="{StaticResource Icon}" Content="&#xE8BB;" FontSize="9.5" Width="24" Height="24" Margin="6,-3,-4,-3"/>
          </Grid>
          <TextBlock x:Name="UpdateToastSub" FontSize="11.5" Foreground="#B7C2D9" TextWrapping="Wrap" Margin="17,5,0,0"/>
          <Grid x:Name="UpdateToastProgRow" Visibility="Collapsed" Margin="17,10,0,2">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <ProgressBar x:Name="UpdateToastBar" Height="6" Minimum="0" Maximum="100" VerticalAlignment="Center" Foreground="#FF6B95" Background="#28FFFFFF" BorderThickness="0"/>
            <TextBlock x:Name="UpdateToastPct" Grid.Column="1" FontSize="11" FontWeight="SemiBold" Foreground="#EFF3FA" Margin="10,0,0,0" VerticalAlignment="Center"/>
          </Grid>
          <StackPanel x:Name="UpdateToastActions" Visibility="Collapsed" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,11,0,0">
            <Button x:Name="UpdateToastLater" Style="{StaticResource Ghost}" Uid="update.toast_later" Padding="11,5" FontSize="11.5" Margin="0,0,6,0"/>
            <Button x:Name="UpdateToastEngine" Style="{StaticResource Ghost}" Uid="update.toast_with_eng" Padding="11,5" FontSize="11.5" Margin="0,0,6,0" Visibility="Collapsed"/>
            <Button x:Name="UpdateToastInstall" Style="{StaticResource Primary}" Uid="update.toast_install" Padding="14,5" FontSize="11.5"/>
          </StackPanel>
        </StackPanel>
      </Border>

      <!-- Layer 3.2: Frosted Liquid Glass Gallery Lightbox Overlay -->
      <Grid x:Name="GalleryLightbox" Visibility="Collapsed" Background="#D805070E">
        <Border HorizontalAlignment="Center" VerticalAlignment="Center" Width="960" MaxHeight="650" CornerRadius="20" Padding="18" Background="#F40E1424" BorderBrush="{StaticResource GlassRimStrong}" BorderThickness="1">
          <Border.Effect><DropShadowEffect Color="#000000" BlurRadius="40" ShadowDepth="8" Opacity="0.72"/></Border.Effect>
          <Grid>
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
            <Grid Margin="0,0,0,12">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel VerticalAlignment="Center">
                <TextBlock x:Name="LightboxTitle" FontSize="14" FontWeight="Bold" Foreground="White" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="LightboxMeta" FontSize="11" Foreground="#9FB0CC" Margin="0,2,0,0"/>
              </StackPanel>
              <Button x:Name="LightboxCloseBtn" Grid.Column="1" Style="{StaticResource IconClose}" Content="&#xE8BB;" FontSize="11" Width="32" Height="32"/>
            </Grid>
            <Border Grid.Row="1" CornerRadius="14" Background="#80060912" BorderBrush="#28FFFFFF" BorderThickness="1" MaxHeight="490" ClipToBounds="True">
              <Grid>
                <Image x:Name="LightboxImage" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality" MaxHeight="484"/>
                <Button x:Name="LightboxPrev" Style="{StaticResource GlassCircle}" Width="40" Height="40" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="12,0,0,0" FontFamily="Segoe MDL2 Assets" FontSize="14" Content="&#xE76B;"/>
                <Button x:Name="LightboxNext" Style="{StaticResource GlassCircle}" Width="40" Height="40" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0" FontFamily="Segoe MDL2 Assets" FontSize="14" Content="&#xE76C;"/>
              </Grid>
            </Border>
            <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
              <Button x:Name="LightboxCopyBtn" Style="{StaticResource Primary}" Uid="gal.copy_discord" Padding="14,7" FontSize="11.5" Margin="0,0,8,0"/>
              <Button x:Name="LightboxSaveBtn" Style="{StaticResource Ghost}" Uid="gal.save_jpg" Padding="12,7" FontSize="11.5" Margin="0,0,8,0"/>
              <Button x:Name="LightboxOpenBtn" Style="{StaticResource Ghost}" Uid="gal.open_file" Padding="12,7" FontSize="11.5"/>
            </StackPanel>
          </Grid>
        </Border>
      </Grid>

      <!-- Layer 3.3: Mod Pack Preset Import Modal -->
      <Grid x:Name="PresetModal" Visibility="Collapsed" Background="#C805070E">
        <Border HorizontalAlignment="Center" VerticalAlignment="Center" Width="540" CornerRadius="20" Padding="22,18" Background="#F60E1424" BorderBrush="{StaticResource GlassRimStrong}" BorderThickness="1">
          <Border.Effect><DropShadowEffect Color="#000000" BlurRadius="38" ShadowDepth="8" Opacity="0.72"/></Border.Effect>
          <StackPanel>
            <Grid Margin="0,0,0,8">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <TextBlock Uid="ws.import.title" FontSize="16" FontWeight="Bold" Foreground="White" VerticalAlignment="Center"/>
              <Button x:Name="PresetModalClose" Grid.Column="1" Style="{StaticResource IconClose}" Content="&#xE8BB;" FontSize="10.5" Width="28" Height="28"/>
            </Grid>
            <TextBlock Uid="ws.import.sub" FontSize="11.5" Foreground="#B8C4DA" TextWrapping="Wrap" Margin="0,0,0,12"/>
            <Grid Margin="0,0,0,10">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <Grid>
                <TextBox x:Name="PresetCodeBox" FontFamily="Consolas" FontSize="12.5" Padding="11,8"/>
                <TextBlock x:Name="PresetCodeHint" Uid="ws.import.placeholder" FontSize="11.5" Foreground="#7A87A0" IsHitTestVisible="False" VerticalAlignment="Center" Margin="12,0,0,0"/>
              </Grid>
              <Button x:Name="PresetPasteBtn" Grid.Column="1" Style="{StaticResource Ghost}" Uid="ws.import.paste" Padding="12,7" FontSize="11.5" Margin="8,0,0,0"/>
            </Grid>
            <TextBlock x:Name="PresetPreviewStatus" FontSize="11.5" FontWeight="SemiBold" Foreground="#9FB0CC" TextWrapping="Wrap" Margin="2,0,0,8"/>
            <Border x:Name="PresetPreviewBox" Visibility="Collapsed" CornerRadius="12" Padding="10,8" Background="#7A0A0E1A" BorderBrush="#2AFFFFFF" BorderThickness="1" MaxHeight="200" Margin="0,0,0,14">
              <ScrollViewer VerticalScrollBarVisibility="Auto">
                <StackPanel x:Name="PresetPreviewList"/>
              </ScrollViewer>
            </Border>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,4,0,0">
              <Button x:Name="PresetCancelBtn" Style="{StaticResource Ghost}" Uid="ws.import.cancel" Padding="13,7" FontSize="11.5" Margin="0,0,8,0"/>
              <Button x:Name="PresetApplyBtn" Style="{StaticResource Primary}" Uid="ws.import.apply" Padding="16,7" FontSize="12" IsEnabled="False"/>
            </StackPanel>
          </StackPanel>
        </Border>
      </Grid>

      <!-- Layer 3: Full-Window Cinematic Liquid Glass Launch Sequence Overlay -->
      <Grid x:Name="LaunchOverlay" Visibility="Collapsed" Opacity="0">
        <Image x:Name="LaunchBlur" Margin="-28" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="LowQuality">
          <Image.CacheMode><BitmapCache RenderAtScale="1" EnableClearType="False"/></Image.CacheMode>
          <Image.Effect><BlurEffect Radius="44" RenderingBias="Performance"/></Image.Effect>
        </Image>
        <Rectangle Fill="#CA070A12"/>
        <Ellipse Width="640" Height="640" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.36" IsHitTestVisible="False">
          <Ellipse.Fill>
            <RadialGradientBrush>
              <GradientStop Color="#FF4D7D" Offset="0"/>
              <GradientStop Color="#44FF8A54" Offset="0.45"/>
              <GradientStop Color="#00000000" Offset="1"/>
            </RadialGradientBrush>
          </Ellipse.Fill>
        </Ellipse>
        <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
          <Grid HorizontalAlignment="Center" VerticalAlignment="Center">
            <Ellipse x:Name="LaunchRing1" Width="168" Height="168" Stroke="#CCFF6B95" StrokeThickness="2.5" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0" RenderTransformOrigin="0.5,0.5" IsHitTestVisible="False">
              <Ellipse.RenderTransform><ScaleTransform x:Name="LaunchRing1Scale" ScaleX="0.6" ScaleY="0.6"/></Ellipse.RenderTransform>
            </Ellipse>
            <Ellipse x:Name="LaunchRing2" Width="168" Height="168" Stroke="#AAFFB066" StrokeThickness="1.8" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0" RenderTransformOrigin="0.5,0.5" IsHitTestVisible="False">
              <Ellipse.RenderTransform><ScaleTransform x:Name="LaunchRing2Scale" ScaleX="0.6" ScaleY="0.6"/></Ellipse.RenderTransform>
            </Ellipse>
            <Ellipse x:Name="LaunchRing3" Width="168" Height="168" Stroke="#88FFFFFF" StrokeThickness="1.2" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0" RenderTransformOrigin="0.5,0.5" IsHitTestVisible="False">
              <Ellipse.RenderTransform><ScaleTransform x:Name="LaunchRing3Scale" ScaleX="0.6" ScaleY="0.6"/></Ellipse.RenderTransform>
            </Ellipse>
            <Border x:Name="LaunchCrest" Width="116" Height="116" CornerRadius="30" Background="{StaticResource Accent}" BorderBrush="#CCFFFFFF" BorderThickness="1.5" HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
              <Border.RenderTransform><ScaleTransform x:Name="LaunchCrestScale" ScaleX="0.7" ScaleY="0.7"/></Border.RenderTransform>
              <Border.Effect><DropShadowEffect Color="#F43F7A" BlurRadius="40" ShadowDepth="0" Opacity="0.76"/></Border.Effect>
              <Grid>
                <Grid.Clip><RectangleGeometry Rect="0,0,113,113" RadiusX="29" RadiusY="29"/></Grid.Clip>
                <Border CornerRadius="28" Height="52" VerticalAlignment="Top" Background="{StaticResource PlayGloss}" Opacity="0.75" IsHitTestVisible="False"/>
                <TextBlock Text="VI" FontSize="52" FontWeight="ExtraBold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                <Rectangle x:Name="LaunchCrestShimmer" Width="54" Height="140" Opacity="0" Margin="-90,-12,0,0" HorizontalAlignment="Left" IsHitTestVisible="False">
                  <Rectangle.RenderTransform>
                    <TransformGroup>
                      <SkewTransform AngleX="-24"/>
                      <TranslateTransform x:Name="LaunchCrestShimmerX" X="0"/>
                    </TransformGroup>
                  </Rectangle.RenderTransform>
                  <Rectangle.Fill>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                      <GradientStop Color="#00FFFFFF" Offset="0"/>
                      <GradientStop Color="#77FFFFFF" Offset="0.5"/>
                      <GradientStop Color="#00FFFFFF" Offset="1"/>
                    </LinearGradientBrush>
                  </Rectangle.Fill>
                </Rectangle>
              </Grid>
            </Border>
          </Grid>
          <StackPanel x:Name="LaunchTextBlock" HorizontalAlignment="Center" Margin="0,24,0,0">
            <StackPanel.RenderTransform><TranslateTransform x:Name="LaunchTextY" Y="14"/></StackPanel.RenderTransform>
            <TextBlock x:Name="LaunchTitle" Uid="launch.title" FontSize="30" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center"/>
            <Border CornerRadius="11" Padding="14,5" Margin="0,10,0,0" Background="#5A0B0F1A" BorderBrush="{StaticResource GlassRim}" BorderThickness="1" HorizontalAlignment="Center">
              <TextBlock x:Name="LaunchProfile" FontSize="11.5" FontWeight="SemiBold" Foreground="#E4ECF8" HorizontalAlignment="Center"/>
            </Border>
            <Border Width="310" Height="6" CornerRadius="3" Margin="0,22,0,0" Background="#28FFFFFF" BorderBrush="#36FFFFFF" BorderThickness="1" HorizontalAlignment="Center">
              <Border x:Name="LaunchBarFill" Width="0" Height="4" CornerRadius="2" HorizontalAlignment="Left" Background="{StaticResource Accent}">
                <Border.Effect><DropShadowEffect Color="#FF6B95" BlurRadius="14" ShadowDepth="0" Opacity="0.85"/></Border.Effect>
              </Border>
            </Border>
            <TextBlock x:Name="LaunchStatus" FontSize="11.5" Foreground="#B4C0D6" HorizontalAlignment="Center" Margin="0,10,0,0"/>
          </StackPanel>
        </StackPanel>
      </Grid>

      <!-- Layer 3.5: First-Launch Interactive Guided Tour (navigates live pages behind frosted card) -->
      <Grid x:Name="TourOverlay" Visibility="Collapsed" Opacity="0" Background="#8C060914">
        <Border x:Name="TourCard" Width="548" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="244,0,0,28" CornerRadius="20" Padding="22,18" Background="#FA0E1426" BorderBrush="{StaticResource GlassRimStrong}" BorderThickness="1">
          <Border.RenderTransform><TranslateTransform x:Name="TourCardY" Y="0"/></Border.RenderTransform>
          <Border.Effect><DropShadowEffect Color="#000000" BlurRadius="34" ShadowDepth="8" Opacity="0.65"/></Border.Effect>
          <StackPanel>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <Border Width="40" Height="40" CornerRadius="12" Background="{StaticResource Accent}" BorderBrush="#88FFFFFF" BorderThickness="1" VerticalAlignment="Center">
                <TextBlock x:Name="TourIcon" FontFamily="Segoe MDL2 Assets" FontSize="17" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <StackPanel Grid.Column="1" Margin="13,0,10,0" VerticalAlignment="Center">
                <TextBlock x:Name="TourStepBadge" FontSize="9.5" FontWeight="Bold" Foreground="#FF6B95"/>
                <TextBlock x:Name="TourTitle" FontSize="15.5" FontWeight="Bold" Foreground="White" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
              <Button x:Name="TourSkip" Grid.Column="2" Style="{StaticResource Ghost}" FocusVisualStyle="{x:Null}" Uid="tour.skip" Padding="11,5" FontSize="11" Margin="0" VerticalAlignment="Top"/>
            </Grid>

            <StackPanel x:Name="TourBodyWrap" Margin="0,14,0,0">
              <StackPanel.RenderTransform><TranslateTransform x:Name="TourBodySlide" X="0"/></StackPanel.RenderTransform>
              <TextBlock x:Name="TourDesc" FontSize="12.2" Foreground="#E2E9F7" TextWrapping="Wrap" LineHeight="19"/>
              <Border Margin="0,11,0,0" CornerRadius="10" Padding="11,7" Background="#2410B981" BorderBrush="#4834D399" BorderThickness="1">
                <StackPanel Orientation="Horizontal">
                  <Ellipse Width="6" Height="6" Fill="#34D399" Margin="0,0,8,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="TourTip" FontSize="11" Foreground="#A7F3D0" TextWrapping="Wrap" MaxWidth="460"/>
                </StackPanel>
              </Border>
            </StackPanel>

            <Grid Margin="0,16,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel x:Name="TourDots" Orientation="Horizontal" VerticalAlignment="Center"/>
              <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="TourPrev" Style="{StaticResource Ghost}" FocusVisualStyle="{x:Null}" Uid="tour.prev" Padding="13,6" FontSize="11.5" Margin="0,0,8,0"/>
                <Button x:Name="TourNext" Style="{StaticResource Primary}" FocusVisualStyle="{x:Null}" Uid="tour.next" Padding="18,6" FontSize="12"/>
              </StackPanel>
            </Grid>
          </StackPanel>
        </Border>
      </Grid>

      <!-- Layer 4: Ultra-Crisp 1.1s Opening Splash (click to skip, hidden in -Snapshot) -->
      <Grid x:Name="IntroOverlay" Visibility="Collapsed" Opacity="0" Background="#F0060810" Cursor="Hand">
        <Ellipse Width="520" Height="520" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.32" IsHitTestVisible="False">
          <Ellipse.Fill>
            <RadialGradientBrush><GradientStop Color="#F43F7A" Offset="0"/><GradientStop Color="#00000000" Offset="1"/></RadialGradientBrush>
          </Ellipse.Fill>
        </Ellipse>
        <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
          <StackPanel.RenderTransform><ScaleTransform x:Name="IntroScale" ScaleX="0.82" ScaleY="0.82"/></StackPanel.RenderTransform>
          <Border Width="92" Height="92" CornerRadius="24" Background="{StaticResource Accent}" BorderThickness="1.8" HorizontalAlignment="Center">
            <Border.BorderBrush>
              <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                <GradientStop Color="#FFAE6B" Offset="0"/>
                <GradientStop Color="#FF5C93" Offset="0.5"/>
                <GradientStop Color="#C084FC" Offset="1"/>
              </LinearGradientBrush>
            </Border.BorderBrush>
            <Border.Effect><DropShadowEffect Color="#F43F7A" BlurRadius="34" ShadowDepth="0" Opacity="0.72"/></Border.Effect>
            <Grid>
              <Border CornerRadius="22" Height="42" VerticalAlignment="Top" Background="{StaticResource PlayGloss}" Opacity="0.72" IsHitTestVisible="False"/>
              <Canvas Width="60" Height="46" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False">
                <Path Data="M 8,7 L 22,39 L 36,7" Stroke="White" StrokeThickness="6.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                <Path Data="M 49,7 L 49,39" Stroke="White" StrokeThickness="6.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                <Ellipse Canvas.Left="44.5" Canvas.Top="2.5" Width="9" Height="9" Fill="#FFE08A"/>
              </Canvas>
            </Grid>
          </Border>
          <TextBlock x:Name="IntroBrandTitle" Text="VICE HUB" FontSize="36" FontWeight="Bold" HorizontalAlignment="Center" Margin="0,14,0,0">
            <TextBlock.Foreground>
              <LinearGradientBrush StartPoint="0,0" EndPoint="1,0.3">
                <GradientStop Color="#FFFFFF" Offset="0"/>
                <GradientStop Color="#FFD4E5" Offset="0.52"/>
                <GradientStop Color="#FFC48C" Offset="1"/>
              </LinearGradientBrush>
            </TextBlock.Foreground>
            <TextBlock.Effect>
              <DropShadowEffect Color="#FF3D8A" BlurRadius="14" ShadowDepth="0" Opacity="0.82"/>
            </TextBlock.Effect>
          </TextBlock>
          <Border Height="2.5" Width="88" HorizontalAlignment="Center" CornerRadius="1.2" Margin="0,2,0,4">
            <Border.Background>
              <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                <GradientStop Color="#FF4D8D" Offset="0"/>
                <GradientStop Color="#FFA25B" Offset="0.55"/>
                <GradientStop Color="#C084FC" Offset="1"/>
              </LinearGradientBrush>
            </Border.Background>
          </Border>
          <TextBlock Text="GTA VI  &#xB7;  v2.6" FontSize="10" FontWeight="SemiBold" Foreground="#B4C2DA" HorizontalAlignment="Center" Margin="0,1,0,0"/>
        </StackPanel>
      </Grid>
    </Grid>
  </Border>
  </Viewbox>
</Window>
'@


$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$win.Add_SourceInitialized({
    try {
        if (-not ('LauncherNative.Dwm' -as [type])) {
            Add-Type -Namespace LauncherNative -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);'
        }
        $hwnd = (New-Object Windows.Interop.WindowInteropHelper $win).Handle
        if ($hwnd -ne [IntPtr]::Zero) {
            $round = 2 # DWMWCP_ROUND: Windows 11 native GPU-accelerated rounded corners + shadow
            [void][LauncherNative.Dwm]::DwmSetWindowAttribute($hwnd, 33, [ref]$round, 4)
            $dark = 1  # DWMWA_USE_IMMERSIVE_DARK_MODE
            [void][LauncherNative.Dwm]::DwmSetWindowAttribute($hwnd, 20, [ref]$dark, 4)
        }
    } catch { }
})
$ui = @{}
foreach ($n in $xaml.SelectNodes('//*[@*[local-name()="Name"]]')) {
    $name = $n.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    if ($name) { $ui[$name] = $win.FindName($name) }
}
$bc = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$c) { $bc.ConvertFromString($c) }

$script:FontDisplay = $null
$script:FontUi = $null
function Invoke-ApplyPendingThemeFiles {
    $dirs = @()
    if ($vhome) { $dirs += (Join-Path $vhome 'theme') }
    if ($repo)  { $dirs += (Join-Path $repo 'theme') }
    foreach ($td in ($dirs | Select-Object -Unique)) {
        if (-not $td -or -not (Test-Path -LiteralPath $td -PathType Container)) { continue }
        foreach ($pf in @(Get-ChildItem -LiteralPath $td -Recurse -Filter '*.pending' -File -ErrorAction SilentlyContinue)) {
            $dst = $pf.FullName -replace '\.pending$', ''
            if ($dst -ne $pf.FullName) {
                try { Move-Item -LiteralPath $pf.FullName -Destination $dst -Force } catch { }
            }
        }
    }
}
Invoke-ApplyPendingThemeFiles
function Init-CustomFonts {
    $candidates = @()
    if ($vhome) { $candidates += (Join-Path $vhome 'theme\fonts') }
    if ($repo)  { $candidates += (Join-Path $repo 'theme\fonts') }
    $fDir = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -First 1
    if (-not $fDir) { return }
    try {
        $uriStr = ([Uri]($fDir.TrimEnd('\') + '\')).AbsoluteUri
        $baseUri = New-Object Uri $uriStr
        if (Test-Path -LiteralPath (Join-Path $fDir 'Poppins-Regular.ttf') -PathType Leaf) {
            $script:FontUi = New-Object Windows.Media.FontFamily ($baseUri, './#Poppins')
            $win.FontFamily = $script:FontUi
        }
        if (Test-Path -LiteralPath (Join-Path $fDir 'BebasNeue-Regular.ttf') -PathType Leaf) {
            $script:FontDisplay = New-Object Windows.Media.FontFamily ($baseUri, './#Bebas Neue')
            foreach ($elName in @('BrandTitle', 'HeroMainTitle', 'IntroBrandTitle', 'LaunchTitle')) {
                if ($ui[$elName]) { $ui[$elName].FontFamily = $script:FontDisplay }
            }
        }
    } catch { }
}
Init-CustomFonts

# ---------------------------------------------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------------------------------------------
function Show-Message([string]$text, [string]$icon = 'Information') { [void][Windows.MessageBox]::Show($win, $text, 'VICE HUB', 'OK', $icon) }

function Invoke-Safe([scriptblock]$Block) {
    try { & $Block } catch { Set-Busy ''; Show-Message (T 'common.error' $_.Exception.Message) 'Warning' }
}

# Lets WPF draw (the busy layer) before a slow step on this thread.
function Update-Screen {
    $frame = New-Object Windows.Threading.DispatcherFrame
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action] { $frame.Continue = $false })
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Set-Busy([string]$text) {
    if ($text) { $ui.BusyText.Text = $text; $ui.Busy.Visibility = 'Visible'; $win.Cursor = [Windows.Input.Cursors]::Wait; Update-Screen }
    else { $ui.Busy.Visibility = 'Collapsed'; $win.Cursor = $null }
}

function New-Text([string]$text, [double]$size = 12, [string]$color = '', [switch]$Bold, [switch]$Wrap) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $text; $t.FontSize = $size
    if ($color) { $t.Foreground = Get-Brush $color }
    if ($Bold) { $t.FontWeight = 'Bold' }
    if ($Wrap) { $t.TextWrapping = 'Wrap' }
    $t
}

function New-Pill([string]$text, [string]$group, $value, [bool]$checked, [bool]$enabled = $true) {
    $p = New-Object Windows.Controls.RadioButton
    $p.Style = $win.FindResource('Pill'); $p.GroupName = $group; $p.Content = $text; $p.Tag = $value
    $p.IsChecked = $checked; $p.IsEnabled = $enabled
    $p
}

function New-Line([string]$glyph, [string]$color, [string]$text, [string]$install = '') {
    $g = New-Object Windows.Controls.Grid
    $g.Margin = '0,3,0,3'
    $c = New-Object Windows.Controls.ColumnDefinition; $c.Width = '22'
    $g.ColumnDefinitions.Add($c); $g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
    $i = New-Text $glyph 11 $color; $i.FontFamily = 'Segoe MDL2 Assets'; $i.Margin = '0,2,0,0'
    $t = New-Text $text 12 '#E6ECF8' -Wrap
    [Windows.Controls.Grid]::SetColumn($t, 1)
    [void]$g.Children.Add($i); [void]$g.Children.Add($t)
    if ($install) {
        $c3 = New-Object Windows.Controls.ColumnDefinition; $c3.Width = 'Auto'; $g.ColumnDefinitions.Add($c3)
        $b = if ($install -eq 'nvprofile') { New-NvProfileButton } else { New-InstallButton $install }
        $b.Margin = '10,0,0,0'
        [Windows.Controls.Grid]::SetColumn($b, 2)
        [void]$g.Children.Add($b)
    }
    $g
}

# ---------------------------------------------------------------------------------------------------------------
# Installing NVIDIA's, AMD's and Microsoft's files from the window
# ---------------------------------------------------------------------------------------------------------------
# One fetcher at a time, hidden, its output in logs\install-<id>.log; curl's progress bar (on stderr) gives the
# percentage. Whether it worked is read from the files afterwards, as darner.exe would find them, not from the
# exit code alone.
$script:InstallQueue = New-Object Collections.Generic.List[string]
$script:Install = $null
$script:InstallFailed = @{}
$script:InstallDone = @()
$script:InstallErrors = @()
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

# `darner nv-profile` from the window: NVIDIA's shader heap at 2 GiB for darner.exe (Windows asks for the
# administrator's consent; the driver profile is the only thing it changes, `darner nv-profile --remove` undoes it).
function New-NvProfileButton {
    $b = New-Object Windows.Controls.Button
    $b.Style = $win.FindResource('Ghost'); $b.VerticalAlignment = 'Center'
    $b.Content = T 'nvheap.button'
    $b.IsEnabled = [bool]$script:DarnerExe
    $b.Add_Click({ Invoke-Safe { Invoke-NvProfile } })
    $b
}

function Invoke-NvProfile {
    if (-not $script:DarnerExe) { return }
    $mb = Get-NvHeapMB $script:Pc.Gpu
    if ([Windows.MessageBox]::Show($win, (T 'nvheap.confirm' $mb), 'Launcher GTA VI', 'YesNo', 'Question') -ne 'Yes') { return }
    try {
        $p = Start-Process -FilePath $script:DarnerExe -ArgumentList 'nv-profile', '--mb', ([string]$mb) -Verb RunAs -WindowStyle Hidden -PassThru -Wait
        $code = $p.ExitCode
    } catch {
        # Windows' consent refused: nothing changed.
        Show-Message (T 'nvheap.cancelled') 'Warning'
        return
    }
    Update-Pc
    Update-All
    $h = $script:Pc.ShaderHeap
    if ($h -and $h.MB -ge 1024) { Show-Message (T 'nvheap.done' $h.MB) }
    else { Show-Message (T 'nvheap.failed' $code) 'Warning' }
}

function New-InstallButton([string]$id) {
    $b = New-Object Windows.Controls.Button
    $b.Style = $win.FindResource('Ghost'); $b.Tag = $id; $b.VerticalAlignment = 'Center'
    $c = Get-Components $script:Pc | Where-Object Id -eq $id | Select-Object -First 1
    $busy = [bool]($script:Install -and $script:Install.Id -eq $id)
    $waiting = $script:InstallQueue.Contains($id)
    $b.Content = if ($busy) { T 'sys.installing' } elseif ($waiting) { T 'sys.queued' } elseif ($c -and $c.Present) { T 'sys.reinstall' } else { T 'sys.install' }
    $b.IsEnabled = [bool]($c -and $c.To -and -not $busy -and -not $waiting)
    $b.Add_Click({ param($s, $e) Invoke-Safe { [void](Start-Install @([string]$s.Tag) -Confirm) } })
    $b
}

function Start-Install([string[]]$ids, [switch]$Confirm) {
    $comps = @(Get-Components $script:Pc | Where-Object { $_.Id -in $ids -and $_.To })
    if (-not $comps.Count) { return $false }
    if ($Confirm -and [Windows.MessageBox]::Show($win, ((T 'install.confirm') + "`n`n" + (Format-ComponentList $comps)), 'Launcher GTA VI', 'YesNo', 'Question') -ne 'Yes') { return $false }
    foreach ($c in $comps) {
        if (-not $script:InstallQueue.Contains($c.Id) -and -not ($script:Install -and $script:Install.Id -eq $c.Id)) { $script:InstallQueue.Add($c.Id) }
        $script:State.installSkip.Remove($c.Id)
    }
    Save-State
    if (-not $script:Install) { Start-NextInstall }
    Update-All
    Update-InstallUi
    $true
}

$script:WorkshopJobs = @{}
$script:WsCategory = 'all'
$script:NewsFilter = 'all'
$script:NewsJob = $null
$script:NewsLastRefresh = [DateTime]::MinValue

function Start-WorkshopInstall([string]$kind, $item) {
    if (-not $item) { return $false }
    if ($script:Running) {
        [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'Launcher GTA VI', 'OK', 'Warning') | Out-Null
        return $false
    }
    $qid = "ws:$kind`:$($item.id)"
    if ($script:InstallQueue.Contains($qid) -or ($script:Install -and $script:Install.Id -eq $qid)) { return $false }
    $script:WorkshopJobs[$qid] = @{ Kind = $kind; Id = [string]$item.id; Name = [string]$item.name }
    $script:InstallQueue.Add($qid)
    if (-not $script:Install) { Start-NextInstall }
    Update-InstallUi
    if ($script:Page -eq 'workshop') { Update-Workshop }
    if ($script:Page -eq 'engines') { Update-Engines }
    $true
}

function Start-NextInstall {
    $script:Install = $null
    while ($script:InstallQueue.Count) {
        $id = $script:InstallQueue[0]; $script:InstallQueue.RemoveAt(0)
        if ($id -like 'ws:*') {
            $wj = $script:WorkshopJobs[$id]
            if (-not $wj) { continue }
            Initialize-Home
            New-Item -ItemType Directory -Force $logsDir | Out-Null
            $safeLog = ($id -replace '[^a-zA-Z0-9_-]', '-')
            $log = Join-Path $logsDir "install-$safeLog.log"
            foreach ($f in $log, "$log.err") { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
            $fetcher = Join-Path $PSScriptRoot 'get-workshop.ps1'
            if (-not (Test-Path -LiteralPath $fetcher -PathType Leaf)) { $script:InstallFailed[$id] = 'get-workshop.ps1 missing'; continue }
            $catDir = Join-Path $repo 'catalogs'
            $wArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$fetcher`"", '-Kind', $wj.Kind, '-Id', $wj.Id, '-To', "`"$vhome`"", '-ModsDir', "`"$modsHome`"", '-RunnerDir', "`"$repo`"", '-CatalogDir', "`"$catDir`"")
            $proc = Start-Process -FilePath $psExe -ArgumentList $wArgs -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
            $null = $proc.Handle
            $script:InstallFailed.Remove($id)
            $script:Install = @{ Id = $id; Name = $wj.Name; Proc = $proc; Log = $log; Percent = $null; Line = '' }
            $installTimer.Start()
            return
        }
        $c = if ($id -eq 'update') { Get-UpdateJob } else { Get-Components $script:Pc | Where-Object Id -eq $id | Select-Object -First 1 }
        if (-not $c -or -not $c.To) { continue }
        Initialize-Home
        New-Item -ItemType Directory -Force $logsDir | Out-Null
        $log = Join-Path $logsDir "install-$id.log"
        foreach ($f in $log, "$log.err") { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
        # darner.exe asks again at a start while it is not there (play.rs offer_dlss / offer_fsr).
        if ($c.Declined) { Remove-Item -LiteralPath $c.Declined -Force -ErrorAction SilentlyContinue }
        $fetcher = Join-Path $PSScriptRoot $c.Script
        $how = if (Test-Path -LiteralPath $fetcher -PathType Leaf) {
            @{ File = $psExe; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$fetcher`"", '-To', "`"$($c.To)`"") + @($c.Extra | Where-Object { $_ }) }
        } elseif ($script:DarnerExe -and $c.Verb) { @{ File = $script:DarnerExe; Args = @($c.Verb) } } else { $null }
        if (-not $how) { $script:InstallFailed[$id] = T 'sys.no_darner'; continue }
        $proc = Start-Process -FilePath $how.File -ArgumentList $how.Args -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
        $null = $proc.Handle   # keeps the exit code readable once it is gone
        $script:InstallFailed.Remove($id)
        $script:Install = @{ Id = $id; Name = $c.Name; Proc = $proc; Log = $log; Percent = $null; Line = '' }
        $installTimer.Start()
        return
    }
}

function Read-Tail([string]$path, [int]$bytes = 4096) {
    try {
        $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -gt $bytes) { [void]$fs.Seek(-$bytes, 'End') }
            (New-Object IO.StreamReader($fs)).ReadToEnd()
        } finally { $fs.Dispose() }
    } catch { '' }
}

# What a fetcher's error said: its first line that is not curl's progress bar or PowerShell's position lines.
function Get-InstallError([string]$text) {
    $lines = @($text -split "[`r`n]+" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^[#\s.,0-9%O=-]+$' -and $_ -notmatch '^(\+|Au caract|At line|At C:|Ligne|CategoryInfo|FullyQualifiedErrorId)' })
    if ($lines.Count) { $lines[0] } else { '' }
}

function Format-InstallStatus {
    $i = $script:Install
    if (-not $i) { return '' }
    $s = if ($null -ne $i.Percent) { T 'install.progress_pct' $i.Name $i.Percent } else { T 'install.progress' $i.Name }
    if ($script:InstallQueue.Count) { $s += ' ' + (T 'install.more' $script:InstallQueue.Count) }
    $s
}

function Update-InstallUi {
    $i = $script:Install
    $ui.InstallPanel.Visibility = if ($i) { 'Visible' } else { 'Collapsed' }
    $isWsMod = ($i -and $i.Id -like 'ws:mod:*')
    $isWsEng = ($i -and $i.Id -like 'ws:engine:*')
    if ($ui.WsProgressPanel) { $ui.WsProgressPanel.Visibility = if ($isWsMod) { 'Visible' } else { 'Collapsed' } }
    if ($ui.EngProgressPanel) { $ui.EngProgressPanel.Visibility = if ($isWsEng) { 'Visible' } else { 'Collapsed' } }
    if (-not $i) { return }
    $txt = Format-InstallStatus
    $ui.InstallText.Text = $txt
    $ui.InstallLine.Text = $i.Line
    $ui.InstallBar.IsIndeterminate = $null -eq $i.Percent
    if ($null -ne $i.Percent) { $ui.InstallBar.Value = $i.Percent }
    if ($isWsMod -and $ui.WsProgressText) {
        $ui.WsProgressText.Text = $txt; $ui.WsProgressLine.Text = $i.Line
        $ui.WsProgressBar.IsIndeterminate = $null -eq $i.Percent
        if ($null -ne $i.Percent) { $ui.WsProgressBar.Value = $i.Percent }
    }
    if ($isWsEng -and $ui.EngProgressText) {
        $ui.EngProgressText.Text = $txt; $ui.EngProgressLine.Text = $i.Line
        $ui.EngProgressBar.IsIndeterminate = $null -eq $i.Percent
        if ($null -ne $i.Percent) { $ui.EngProgressBar.Value = $i.Percent }
    }
    if (-not $script:Running) { $ui.HomeStatus.Text = $ui.InstallText.Text; $script:StatusHeld = $true }
    if ($i.Id -eq 'update') {
        $sub = if ($i.Line) { $i.Line } else { $ui.InstallText.Text }
        Show-UpdateToast 'downloading' $sub $i.Percent
    }
}

function Watch-Install {
    $i = $script:Install
    if (-not $i) { $installTimer.Stop(); return }
    $m = [regex]::Matches((Read-Tail "$($i.Log).err"), '(\d{1,3}(?:[.,]\d)?)\s*%')
    if ($m.Count) { $i.Percent = [math]::Min(100, [double]::Parse(($m[$m.Count - 1].Groups[1].Value -replace ',', '.'), $inv)) }
    $out = @((Read-Tail $i.Log) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($out.Count) { $i.Line = $out[-1] }
    if (-not $i.Proc.HasExited) { Update-InstallUi; return }

    if ($i.Id -eq 'update') {
        $ok = $i.Proc.ExitCode -eq 0
        if ($ok) {
            $script:Version = Read-Version
            $script:Updated = $true
            $repoExe = Join-Path $repo 'darner.exe'
            if (Test-Path -LiteralPath $repoExe -PathType Leaf) {
                $script:State.darnerManual = $false
                $script:State.darner = $null
                Save-State
            }
            $script:DarnerExe = Find-Darner $script:GameExe
            $script:KnownCache = $null
            $script:CliModeCache = @{}
            $script:PreloadKey = $null
        }
    }
    $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
    if ($i.Id -like 'ws:*') {
        $ok = ($i.Proc.ExitCode -eq 0)
        if ($ok) {
            $script:InstallDone += @($i.Name)
            if ($i.Id -eq 'ws:engine:darner-liquid') {
                $script:DarnerExe = Find-Darner $script:GameExe
                $script:Version = Read-Version
            }
        }
    } elseif ($i.Id -ne 'update') {
        $c = Get-Components $script:Pc | Where-Object Id -eq $i.Id | Select-Object -First 1
        $ok = [bool]($c -and $c.Present)
        if ($ok) { $script:InstallDone += @($i.Name) }
    }
    if (-not $ok) {
        $why = Get-InstallError (Read-Tail "$($i.Log).err" 16384)
        if (-not $why) { $why = T 'install.exit' $i.Proc.ExitCode }
        $script:InstallFailed[$i.Id] = $why
        $script:InstallErrors += @(T 'install.failed' $i.Name $why)
    }
    Start-NextInstall
    if ($script:Install) { Update-All; Update-InstallUi; return }

    $installTimer.Stop()
    $failed = $script:InstallErrors.Count -gt 0
    $after = $script:StartAfterInstall
    $hadUpdate = $script:Updated -or $script:InstallFailed.ContainsKey('update')
    # An update that changed this window's script or texts: it starts again from them (and says what it was).
    if ($script:Updated -and -not $failed -and -not $after -and (Test-LauncherChanged)) { Restart-Launcher; return }
    $notes = @()
    if ($script:Updated) { $notes += Get-UpdateNote -Always; $script:Updated = $false }
    if ($script:InstallDone.Count) { $notes += T 'install.done' ($script:InstallDone -join ', ') }
    $notes += $script:InstallErrors
    $script:InstallDone = @(); $script:InstallErrors = @()
    Update-All
    Update-InstallUi
    $ui.HomeStatus.Text = $notes -join ' '
    $script:StatusHeld = $true
    $script:StartAfterInstall = $false
    if ($hadUpdate) {
        if ($script:InstallFailed.ContainsKey('update')) { Show-UpdateToast 'error' ([string]$script:InstallFailed['update']) }
        elseif (-not $failed) { Show-UpdateToast 'done' ($notes -join ' ') }
    }
    if ($failed -and $after) {
        if ([Windows.MessageBox]::Show($win, (($notes -join "`n`n") + "`n`n" + (T 'install.start_anyway')), 'VICE HUB', 'YesNo', 'Warning') -eq 'Yes') { Start-Game -NoAsk }
    } elseif ($failed -and -not $script:InstallFailed.ContainsKey('update')) { Show-Message ($notes -join "`n`n") 'Warning' }
    elseif ($after) { Start-Game -NoAsk }
}

# ---------------------------------------------------------------------------------------------------------------
# Updates from GitHub (scripts\update.ps1: github.com/freezouille/Darner-fix, branch main, or beta when chosen)
# ---------------------------------------------------------------------------------------------------------------
# At each start, unless turned off in SYSTEME: a hidden `update.ps1 -Check` (one question to GitHub's API). When
# there is something new, the update runs like an install (one at a time, its progress in SYSTEME, PLAY waits for
# it, rebuild included). Offline or GitHub down: nothing is said, the next start asks again.
$script:Version = $null
$script:UpdateCheck = $null
$script:UpdateCheckLog = ''
$script:UpdateAvailable = ''
$script:UpdateInfo = $null
$script:UpdateMode = 'launcher'
$script:UpdateToastTimer = $null
$script:Updated = $false
$launcherPath = $PSCommandPath

function Parse-UpdateCheckLine([string]$raw) {
    $res = @{ HasLauncher = $false; Launcher = ''; HasMedia = $false; Media = ''; HasEngine = $false; Engine = '' }
    $s = ([string]$raw).Trim()
    if (-not $s) { return $res }
    if ($s -match '^New:\s*(.+?),\s*darner\.exe\s+(.+)$') {
        $res.HasLauncher = $true; $res.Launcher = $Matches[1].Trim()
        $res.HasEngine = $true; $res.Engine = $Matches[2].Trim()
        return $res
    }
    $segs = @($s -split '\s*\|\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($seg in $segs) {
        if ($seg -match '^New:\s*(.+)$') {
            $res.HasLauncher = $true; $res.Launcher = $Matches[1].Trim()
        } elseif ($seg -match '^Media:\s*(.+)$') {
            $res.HasMedia = $true; $res.Media = $Matches[1].Trim()
        } elseif ($seg -match '^Engine:\s*(.+)$') {
            $res.HasEngine = $true; $res.Engine = $Matches[1].Trim()
        } elseif (-not $res.HasLauncher -and -not $res.HasMedia -and -not $res.HasEngine) {
            $res.HasLauncher = $true; $res.Launcher = $seg
        }
    }
    $res
}

function Read-Version { $v = Read-JsonFile $updateFile; if ($v -and $v.sha) { $v } else { $null } }

function Get-UpdateJob {
    $extra = @('-Branch', (Get-Channel))
    if ($script:UpdateMode -eq 'launcher') { $extra += '-LauncherOnly' }
    elseif ($script:UpdateMode -eq 'engine') { $extra += '-EngineOnly' }
    elseif ($script:UpdateMode -eq 'media') { $extra += '-MediaOnly' }
    [pscustomobject]@{ Id = 'update'; Name = (T 'update.name'); Script = 'update.ps1'; Verb = $null; To = $repo; Declined = $null; Extra = $extra }
}

# Before the first move to beta, a copy of the saves (the folder Get-DataDir names) in save-backup\<time>\, so a
# beta build that goes wrong cannot cost them. Nothing when there are none or they are over 2 GB (said in the log).
function Backup-Saves([string]$label = '') {
    $d = (Get-DataDir).Path
    if (-not (Test-HasSaves $d)) { return '' }
    $size = (Get-ChildItem -LiteralPath $d -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($size -gt 2GB) { Write-Host "saves not copied: $([int]($size / 1MB)) MB in $d"; return '' }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $safe = (($label.Trim()) -replace '[^a-zA-Z0-9_\-]', '-').Trim('-')
    if ($safe.Length -gt 28) { $safe = $safe.Substring(0, 28) }
    $dirName = if ($safe) { "${stamp}_${safe}" } else { $stamp }
    $to = Join-Path $vhome ('save-backup\' + $dirName)
    New-Item -ItemType Directory -Force $to | Out-Null
    Copy-Item -LiteralPath $d -Destination $to -Recurse -Force
    $sp = Read-SaveProgress $d
    $meta = [ordered]@{
        label     = if ($label.Trim()) { $label.Trim() } else { $stamp }
        createdAt = (Get-Date).ToString('o')
        percent   = if ($sp.Found) { [math]::Round($sp.Percent, 2) } else { $null }
        mission   = if ($sp.Found) { $sp.Name } else { '' }
        sourceDir = $d
    }
    try { [IO.File]::WriteAllText((Join-Path $to 'meta.json'), ($meta | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($false)) } catch { }
    $to
}

function Restore-SaveBackupSlot([string]$backupPath) {
    $backupRoot = [IO.Path]::GetFullPath((Join-Path $vhome 'save-backup'))
    $full = [IO.Path]::GetFullPath($backupPath)
    if (-not $full.StartsWith($backupRoot + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "Invalid backup path" }
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw "Backup not found" }
    $target = (Get-DataDir).Path
    if (-not $target) { throw "No active save folder" }
    # Always safeguard current save before restoring.
    [void](Backup-Saves 'avant-restauration')
    # Backup-Saves copies the source folder as a single child directory beside meta.json.
    $subDirs = @(Get-ChildItem -LiteralPath $full -Directory -ErrorAction SilentlyContinue)
    $srcRoot = if ($subDirs.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $full 'meta.json') -PathType Leaf -ErrorAction SilentlyContinue -or $subDirs[0].Name -like 'data*')) {
        $subDirs[0].FullName
    } else { $full }
    New-Item -ItemType Directory -Force $target | Out-Null
    foreach ($item in @(Get-ChildItem -LiteralPath $srcRoot -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'meta.json' })) {
        Copy-Item -LiteralPath $item.FullName -Destination $target -Recurse -Force
    }
    $true
}

# Native Discord Rich Presence client over Windows named pipes (zero third-party .exe or DLL).
$script:DiscordRpc = $null
$script:DiscordRpcConnected = $false
$script:DiscordRpcStartUnix = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$script:DiscordRpcAppId = '1581823566062686361'

function Initialize-DiscordRpcType {
    if ([System.Management.Automation.PSTypeName]'LauncherDiscordRpc'.Type) { return $true }
    $cs = @'
using System;
using System.IO.Pipes;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public sealed class LauncherDiscordRpc : IDisposable {
    private NamedPipeClientStream _pipe;
    private bool _ready;
    public bool IsConnected { get { return _pipe != null && _pipe.IsConnected && _ready; } }

    public bool Connect(string clientId) {
        Dispose();
        for (int i = 0; i < 10; i++) {
            NamedPipeClientStream p = null;
            try {
                p = new NamedPipeClientStream(".", "discord-ipc-" + i, PipeDirection.InOut, PipeOptions.Asynchronous);
                p.Connect(150);
                _pipe = p;
                WriteFrame(0, "{\"v\":1,\"client_id\":\"" + Esc(clientId) + "\"}");
                string ack = ReadFrame(400);
                if (!string.IsNullOrEmpty(ack) && ack.IndexOf("READY", StringComparison.OrdinalIgnoreCase) >= 0) {
                    _ready = true;
                    return true;
                }
                Dispose();
            } catch {
                if (p != null) { try { p.Dispose(); } catch { } }
                _pipe = null;
            }
        }
        return false;
    }

    public bool SetActivity(string details, string state, string largeImage, string largeText, long startUnix) {
        if (!IsConnected) return false;
        try {
            int pid = System.Diagnostics.Process.GetCurrentProcess().Id;
            string nonce = Guid.NewGuid().ToString("N");
            string ts = startUnix > 0 ? ",\"timestamps\":{\"start\":" + startUnix + "}" : "";
            string assets = !string.IsNullOrEmpty(largeImage)
                ? ",\"assets\":{\"large_image\":\"" + Esc(largeImage) + "\",\"large_text\":\"" + Esc(largeText) + "\"}"
                : "";
            string payload = "{\"cmd\":\"SET_ACTIVITY\",\"args\":{\"pid\":" + pid + ",\"activity\":{\"details\":\"" + Esc(details) + "\",\"state\":\"" + Esc(state) + "\"" + ts + assets + "}},\"nonce\":\"" + nonce + "\"}";
            WriteFrame(1, payload);
            string ack = ReadFrame(400);
            return !string.IsNullOrEmpty(ack) && ack.IndexOf("\"evt\":\"ERROR\"", StringComparison.OrdinalIgnoreCase) < 0;
        } catch {
            Dispose();
            return false;
        }
    }

    private void WriteFrame(int op, string json) {
        byte[] data = Encoding.UTF8.GetBytes(json);
        byte[] hdr = new byte[8];
        Buffer.BlockCopy(BitConverter.GetBytes(op), 0, hdr, 0, 4);
        Buffer.BlockCopy(BitConverter.GetBytes(data.Length), 0, hdr, 4, 4);
        _pipe.Write(hdr, 0, 8);
        _pipe.Write(data, 0, data.Length);
        _pipe.Flush();
    }

    private string ReadFrame(int timeoutMs) {
        byte[] hdr = new byte[8];
        if (ReadExactAsync(hdr, 8, timeoutMs) < 8) return "";
        int len = BitConverter.ToInt32(hdr, 4);
        if (len <= 0 || len > 524288) return "";
        byte[] buf = new byte[len];
        return ReadExactAsync(buf, len, timeoutMs) == len ? Encoding.UTF8.GetString(buf) : "";
    }

    private int ReadExactAsync(byte[] buf, int count, int timeoutMs) {
        int total = 0;
        DateTime deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs);
        while (total < count) {
            int rem = (int)(deadline - DateTime.UtcNow).TotalMilliseconds;
            if (rem <= 0) break;
            Task<int> t = _pipe.ReadAsync(buf, total, count - total);
            if (!t.Wait(rem)) break;
            int n = t.Result;
            if (n <= 0) break;
            total += n;
        }
        return total;
    }

    private static string Esc(string s) {
        if (string.IsNullOrEmpty(s)) return "";
        return s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " ");
    }

    public void Dispose() {
        _ready = false;
        if (_pipe != null) {
            try { _pipe.Dispose(); } catch { }
            _pipe = null;
        }
    }
}
'@
    try { Add-Type -TypeDefinition $cs -Language CSharp -ErrorAction Stop; return $true } catch { return $false }
}

function Stop-DiscordPresence {
    if ($script:DiscordRpc) {
        try { $script:DiscordRpc.Dispose() } catch { }
        $script:DiscordRpc = $null
    }
    $script:DiscordRpcConnected = $false
}

function Sync-DiscordPresence {
    if ($Snapshot) { return }
    if (-not $script:State.discordRpc) {
        Stop-DiscordPresence
        return
    }
    if (-not (Initialize-DiscordRpcType)) { return }
    if (-not $script:DiscordRpc) { $script:DiscordRpc = New-Object LauncherDiscordRpc }
    if (-not $script:DiscordRpc.IsConnected) {
        if (-not $script:DiscordRpc.Connect($script:DiscordRpcAppId)) {
            $script:DiscordRpcConnected = $false
            return
        }
    }
    $sp = Read-SaveProgress (Get-DataDir).Path
    $pctPart = if ($sp.Found) { ('{0:N1}%' -f $sp.Percent) } else { '' }
    $p = if ($script:Plan) { $script:Plan.Profile } else { $null }
    if ($script:Running) {
        $details = T 'discord.state_playing'
        $parts = @('Darner Liquid')
        if ($p -and $p.res) { $parts += (T "res.$($p.res)") }
        if ($pctPart) { $parts += $pctPart }
        $stateTxt = $parts -join ' · '
        $startUnix = [DateTimeOffset]::new($script:Running.Started.ToUniversalTime()).ToUnixTimeSeconds()
    } else {
        $details = T 'discord.state_launcher'
        $parts = @('Darner Liquid')
        if ($pctPart) { $parts += $pctPart }
        $stateTxt = $parts -join ' · '
        $startUnix = $script:DiscordRpcStartUnix
    }
    $script:DiscordRpcConnected = [bool]$script:DiscordRpc.SetActivity($details, $stateTxt, 'gtavi_1', 'Grand Theft Auto VI', $startUnix)
}

# Packages privacy-safe diagnostics + recent game/mod crash logs into a compact ZIP for Discord #bug-report.
function Export-SupportZip([string]$outZip, [string]$logsDir, [string]$modsDir, [string]$runnerDir, [string]$diagText) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $parent = Split-Path $outZip -Parent
    if ($parent) { New-Item -ItemType Directory -Force $parent | Out-Null }
    if (Test-Path -LiteralPath $outZip) { Remove-Item -LiteralPath $outZip -Force }
    $added = 0
    $z = [IO.Compression.ZipFile]::Open($outZip, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $eSum = $z.CreateEntry('system-summary.txt', [IO.Compression.CompressionLevel]::Optimal)
        $sw = New-Object IO.StreamWriter($eSum.Open(), (New-Object Text.UTF8Encoding($false)))
        $sw.Write($diagText)
        $sw.Dispose()
        $added = 1

        $queue = New-Object Collections.Generic.List[object]
        if ($logsDir -and (Test-Path -LiteralPath $logsDir -PathType Container)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $logsDir -Filter 'darner-play-*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2)) {
                $queue.Add(@($f.FullName, "logs/$($f.Name)"))
            }
            foreach ($f in @(Get-ChildItem -LiteralPath $logsDir -Filter 'install-*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2)) {
                $queue.Add(@($f.FullName, "logs/$($f.Name)"))
            }
        }
        foreach ($pair in @(@($modsDir, 'mods'), @($runnerDir, 'runner'))) {
            $d = $pair[0]; $pfx = $pair[1]
            if (-not $d -or -not (Test-Path -LiteralPath $d -PathType Container)) { continue }
            foreach ($pat in @('ViceHook*.log', 'ViceHook-crash.txt', 'homestead.log', 'vise.log', 'yt_music_radio.log', 'Kerosene*.log', 'SameSky*.log')) {
                foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter $pat -File -ErrorAction SilentlyContinue | Select-Object -First 2)) {
                    $queue.Add(@($f.FullName, "$pfx/$($f.Name)"))
                }
            }
        }
        $seenEntries = @{ 'system-summary.txt' = $true }
        foreach ($it in $queue) {
            $p = [string]$it[0]; $en = [string]$it[1]
            if ($seenEntries.ContainsKey($en)) { continue }
            $fi = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
            if (-not $fi -or $fi.Length -eq 0 -or $fi.Length -gt 8MB) { continue }
            try {
                [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, $p, $en, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
                $seenEntries[$en] = $true
                $added++
            } catch { }
        }
    } finally {
        $z.Dispose()
    }
    $added
}

# The Beta box: the channel changes, then the folder is brought to that branch (not while the game runs: at the
# next start then).
function Set-Channel([bool]$beta) {
    $new = if ($beta) { 'beta' } else { 'main' }
    if ($new -eq (Get-Channel)) { return }
    if ($beta -and -not $script:State.savesBackedUp) { if (Backup-Saves) { $script:State.savesBackedUp = $true } }
    $script:State.channel = $new
    Save-State
    if (-not $script:Running) { Start-Update 'all' } else { Update-All }
}

function Hide-UpdateToast {
    if ($script:UpdateToastTimer) { try { $script:UpdateToastTimer.Stop() } catch { }; $script:UpdateToastTimer = $null }
    if (-not $ui.UpdateToast) { return }
    try { $ui.UpdateToast.BeginAnimation([Windows.UIElement]::OpacityProperty, $null) } catch { }
    $ui.UpdateToast.Visibility = 'Collapsed'
    $ui.UpdateToast.Opacity = 0.0
}

function Show-UpdateToast([string]$kind, [string]$sub = '', $pct = $null) {
    if (-not $ui.UpdateToast -or $Snapshot) { return }
    if ($script:UpdateToastTimer) { try { $script:UpdateToastTimer.Stop() } catch { }; $script:UpdateToastTimer = $null }
    $wasHidden = $ui.UpdateToast.Visibility -ne 'Visible'
    $ui.UpdateToastSub.Text = $sub
    switch ($kind) {
        'available' {
            $info = $script:UpdateInfo
            $ui.UpdateToastDot.Fill = Get-Brush '#FF6B95'
            if ($info -and (-not $info.HasLauncher) -and $info.HasMedia) {
                $ui.UpdateToastTitle.Text = T 'update.toast_media_title'
                $ui.UpdateToastSub.Text = T 'update.toast_media_sub' $info.Media
                $ui.UpdateToastInstall.Content = T 'update.toast_install_media'
                if ($ui.UpdateToastEngine) { $ui.UpdateToastEngine.Visibility = 'Collapsed' }
            } elseif ($info -and (-not $info.HasLauncher) -and $info.HasEngine) {
                $ui.UpdateToastTitle.Text = T 'update.toast_eng_title' $info.Engine
                $ui.UpdateToastSub.Text = T 'update.toast_eng_sub'
                $ui.UpdateToastInstall.Content = T 'update.toast_install_eng'
                if ($ui.UpdateToastEngine) { $ui.UpdateToastEngine.Visibility = 'Collapsed' }
            } else {
                $ui.UpdateToastTitle.Text = T 'update.toast_avail'
                $ui.UpdateToastInstall.Content = T 'update.toast_install'
                $bodySub = if ($info -and $info.HasMedia -and $info.Media) { "$sub`n" + (T 'update.toast_media_sub' $info.Media) } else { $sub }
                if ($info -and $info.HasEngine -and $info.Engine) {
                    $ui.UpdateToastSub.Text = "$bodySub`n" + (T 'update.toast_eng_also' $info.Engine)
                    if ($ui.UpdateToastEngine) { $ui.UpdateToastEngine.Visibility = 'Visible' }
                } else {
                    $ui.UpdateToastSub.Text = $bodySub
                    if ($ui.UpdateToastEngine) { $ui.UpdateToastEngine.Visibility = 'Collapsed' }
                }
            }
            $ui.UpdateToastProgRow.Visibility = 'Collapsed'
            $ui.UpdateToastActions.Visibility = 'Visible'
            $ui.UpdateToastClose.Visibility = 'Visible'
        }
        'downloading' {
            $ui.UpdateToastDot.Fill = Get-Brush '#38BDF8'
            $ui.UpdateToastTitle.Text = T 'update.toast_dl'
            $ui.UpdateToastProgRow.Visibility = 'Visible'
            $ui.UpdateToastBar.IsIndeterminate = $null -eq $pct
            if ($null -ne $pct) {
                $ui.UpdateToastBar.Value = [double]$pct
                $ui.UpdateToastPct.Text = ('{0:N0} %' -f [double]$pct)
            } else {
                $ui.UpdateToastPct.Text = '...'
            }
            $ui.UpdateToastActions.Visibility = 'Collapsed'
            $ui.UpdateToastClose.Visibility = 'Collapsed'
        }
        'done' {
            $ui.UpdateToastDot.Fill = Get-Brush '#34D399'
            $ui.UpdateToastTitle.Text = T 'update.toast_done'
            $ui.UpdateToastProgRow.Visibility = 'Collapsed'
            $ui.UpdateToastActions.Visibility = 'Collapsed'
            $ui.UpdateToastClose.Visibility = 'Visible'
            $dt = New-Object Windows.Threading.DispatcherTimer
            $dt.Interval = [TimeSpan]::FromSeconds(9)
            $dt.Add_Tick({ Hide-UpdateToast })
            $script:UpdateToastTimer = $dt
            $dt.Start()
        }
        'error' {
            $ui.UpdateToastDot.Fill = Get-Brush '#F87171'
            $ui.UpdateToastTitle.Text = T 'update.toast_err'
            $ui.UpdateToastInstall.Content = T 'update.toast_retry'
            if ($ui.UpdateToastEngine) { $ui.UpdateToastEngine.Visibility = 'Collapsed' }
            $ui.UpdateToastProgRow.Visibility = 'Collapsed'
            $ui.UpdateToastActions.Visibility = 'Visible'
            $ui.UpdateToastClose.Visibility = 'Visible'
        }
    }
    if ($wasHidden) {
        $ui.UpdateToast.Visibility = 'Visible'
        try {
            $ui.UpdateToast.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 240 (New-CubicEase 'EaseOut') 0.0))
            $ui.UpdateToastY.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 280 (New-QuintEase 'EaseOut') -12.0))
        } catch {
            $ui.UpdateToast.Opacity = 1.0
            $ui.UpdateToastY.Y = 0.0
        }
    } else {
        $ui.UpdateToast.Opacity = 1.0
    }
}

function Start-UpdateCheck {
    $f = Join-Path $PSScriptRoot 'update.ps1'
    if (-not $script:State.autoUpdate -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { return }
    New-Item -ItemType Directory -Force $logsDir | Out-Null
    $script:UpdateCheckLog = Join-Path $logsDir 'update-check.log'
    Remove-Item -LiteralPath $script:UpdateCheckLog -Force -ErrorAction SilentlyContinue
    $script:UpdateCheck = Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$f`"", '-Check', '-Branch', (Get-Channel)) -WindowStyle Hidden -RedirectStandardOutput $script:UpdateCheckLog -PassThru
    $null = $script:UpdateCheck.Handle
}

function Watch-UpdateCheck {
    $p = $script:UpdateCheck
    if (-not $p -or -not $p.HasExited) { return }
    $script:UpdateCheck = $null
    # 2: something new. Prioritize launcher software fixes first; engine darner.exe stays optional.
    if ($p.ExitCode -eq 2 -and -not $script:Running) {
        $rawLine = ''
        if ($script:UpdateCheckLog -and (Test-Path -LiteralPath $script:UpdateCheckLog -PathType Leaf)) {
            $rawLine = ([string](Get-Content -LiteralPath $script:UpdateCheckLog -Raw -ErrorAction SilentlyContinue)).Trim()
        }
        $info = Parse-UpdateCheckLine $rawLine
        $script:UpdateInfo = $info
        $summary = if ($info.HasLauncher) { $info.Launcher } elseif ($info.HasMedia) { $info.Media } elseif ($info.HasEngine) { "darner.exe $($info.Engine)" } else { T 'update.toast_avail_sub' }
        $script:UpdateAvailable = $summary
        Update-Side
        Sync-EcosystemNotifications
        Show-UpdateToast 'available' $summary
    }
}

function Start-Update([string]$mode = 'launcher') {
    if (($script:Install -and $script:Install.Id -eq 'update') -or $script:InstallQueue.Contains('update')) { return }
    $script:UpdateMode = $mode
    $script:UpdateAvailable = ''
    $script:UpdateInfo = $null
    $script:InstallQueue.Insert(0, 'update')
    if (-not $script:Install) { Start-NextInstall }
    Show-UpdateToast 'downloading' (T 'update.toast_starting') $null
    Update-All
}

# What the last update brought, once per commit or darner.exe release (-Always: "already up to date" when nothing).
function Get-UpdateNote([switch]$Always) {
    $v = $script:Version
    $exeTag = if ($v -and $v.exe -and $v.exe.tag) { [string]$v.exe.tag } else { '' }
    $sameSha = [bool]($v -and $v.sha -eq $script:State.seenUpdate)
    $sameExe = [bool]((-not $exeTag) -or ($exeTag -eq [string]$script:State.seenExeTag))
    if (-not $v -or ($sameSha -and $sameExe)) {
        if ($Always) {
            if ($exeTag) { return (T 'update.none_ver' $exeTag) }
            return T 'update.none'
        }
        return ''
    }
    $script:State.seenUpdate = $v.sha
    if ($exeTag) { $script:State.seenExeTag = $exeTag }
    Save-State
    $s = if (-not $sameSha) { T 'update.done' $v.sha.Substring(0, 7) $v.message } else { T 'update.done_exe' $exeTag }
    if ($exeTag -and -not $sameSha) { $s += " (darner.exe $exeTag)" }
    if ($v.kept) { $s += ' ' + (T 'update.kept' $v.kept $v.backup) }
    $s
}

function Test-LauncherChanged {
    $themeDirs = @((Get-ThemeDir), (Join-Path $repo 'theme')) | Select-Object -Unique
    $themeFiles = @(foreach ($td in $themeDirs) { Get-ChildItem -LiteralPath $td -Recurse -File -ErrorAction SilentlyContinue })
    @(@(Get-Item -LiteralPath $launcherPath) + @(Get-ChildItem -LiteralPath (Join-Path $repo 'locales\launcher') -File -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath (Join-Path $repo 'catalogs') -File -ErrorAction SilentlyContinue) + $themeFiles |
        Where-Object { $_.LastWriteTime -gt $launchedAt }).Count -gt 0
}

function Restart-Launcher {
    $exe = Join-Path $repo 'Launcher-GTA-VI.exe'
    if (-not $Language -and (Test-Path -LiteralPath $exe -PathType Leaf)) {
        Start-Process -FilePath $exe -WorkingDirectory $repo
        $win.Close()
        return
    }
    $a = @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$launcherPath`"")
    if ($Language) { $a += @('-Language', $Language) }
    Start-Process -FilePath $psExe -ArgumentList $a
    $win.Close()
}

# Texts of the XAML: every element with a Uid takes the text of that key.
function Set-StaticTexts([Windows.DependencyObject]$node) {
    if ($node -is [Windows.UIElement] -and $node.Uid) {
        if ($node -is [Windows.Controls.TextBlock]) { $node.Text = T $node.Uid }
        elseif ($node -is [Windows.Controls.ContentControl]) { $node.Content = T $node.Uid }
    }
    foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($node)) { if ($child -is [Windows.DependencyObject]) { Set-StaticTexts $child } }
}

function Open-Path([string]$p) { if ($p -and (Test-Path -LiteralPath $p)) { Start-Process explorer.exe -ArgumentList "`"$p`"" } }

# ---------------------------------------------------------------------------------------------------------------
# The picture on JEU: a synthwave town, drawn here (nothing from the game).
# ---------------------------------------------------------------------------------------------------------------
function New-Gradient([string[]]$colors, [double[]]$at) {
    $g = New-Object Windows.Media.LinearGradientBrush
    $g.StartPoint = '0,0'; $g.EndPoint = '0,1'
    for ($i = 0; $i -lt $colors.Count; $i++) { $g.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString($colors[$i])), $at[$i])) }
    $g
}

function Add-Shape($canvas, $shape, [double]$x, [double]$y) {
    [Windows.Controls.Canvas]::SetLeft($shape, $x); [Windows.Controls.Canvas]::SetTop($shape, $y); [void]$canvas.Children.Add($shape)
}

function Add-Geometry($canvas, [string]$data, $brush) {
    $p = New-Object Windows.Shapes.Path
    $p.Data = [Windows.Media.Geometry]::Parse($data)
    $p.Fill = $brush
    [void]$canvas.Children.Add($p)
}

# Geometry text in the invariant culture ("12.5", not "12,5").
function Format-Geo([string]$fmt, [double[]]$v) { [string]::Format($inv, $fmt, [object[]]$v) }

function Add-Palm($canvas, [double]$x, [double]$base, [double]$height, [double]$lean, [double]$scale) {
    $tx = $x + $lean; $ty = $base - $height
    $fill = Get-Brush '#07040C'
    Add-Geometry $canvas (Format-Geo 'M {0} {1} Q {2} {3} {4} {5} L {6} {5} Q {7} {8} {9} {1} Z' @(($x - 9 * $scale), $base, ($x + $lean * 0.15), ($base - $height * 0.55), ($tx - 3 * $scale), $ty, ($tx + 3 * $scale), ($x + $lean * 0.15 + 12 * $scale), ($base - $height * 0.5), ($x + 9 * $scale))) $fill
    foreach ($a in -178, -152, -125, -100, -70, -40, -12, 15, 198) {
        $len = (95 + (($a + 400) % 37)) * $scale
        $r = $a * [math]::PI / 180
        $ex = $tx + [math]::Cos($r) * $len; $ey = $ty + [math]::Sin($r) * $len * 0.5 + $len * 0.42
        $mx = $tx + [math]::Cos($r) * $len * 0.55; $my = $ty + [math]::Sin($r) * $len * 0.45 - 16 * $scale
        Add-Geometry $canvas (Format-Geo 'M {0} {1} Q {2} {3} {4} {5} Q {6} {7} {0} {1} Z' @($tx, $ty, $mx, ($my - 9 * $scale), $ex, $ey, ($mx + 5 * $scale), ($my + 12 * $scale))) $fill
    }
}

function Draw-Hero($c) {
    $c.Children.Clear()
    $w = 1180; $h = 720; $horizon = 468
    $rnd = New-Object Random 17
    # Full-bleed Vice City Sunset Liquid Glass backdrop (clean fallback when theme\ has no media).
    $sky = New-Object Windows.Shapes.Rectangle
    $sky.Width = $w; $sky.Height = $h
    $sky.Fill = New-Gradient @('#0B0A1A', '#26103C', '#681D5A', '#D2416E', '#F9945E') @(0, 0.28, 0.50, 0.62, 0.67)
    Add-Shape $c $sky 0 0
    for ($i = 0; $i -lt 95; $i++) {
        $s = New-Object Windows.Shapes.Ellipse
        $d = 1 + $rnd.NextDouble() * 1.8
        $s.Width = $d; $s.Height = $d; $s.Fill = Get-Brush '#FFFFFF'; $s.Opacity = 0.22 + $rnd.NextDouble() * 0.52
        Add-Shape $c $s ($rnd.NextDouble() * $w) ($rnd.NextDouble() * ($horizon - 170))
    }
    $glow = New-Object Windows.Shapes.Ellipse
    $glow.Width = 680; $glow.Height = 680; $glow.Opacity = 0.48
    $rg = New-Object Windows.Media.RadialGradientBrush
    $rg.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#FFFF8464')), 0))
    $rg.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#55F43F7A')), 0.45))
    $rg.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#00000000')), 1))
    $glow.Fill = $rg
    Add-Shape $c $glow 500 120
    # Warm Vice sunset orb.
    $sun = New-Object Windows.Shapes.Ellipse
    $sun.Width = 300; $sun.Height = 300
    $sun.Fill = New-Gradient @('#FFF0A6', '#FF9F54', '#FF4D7D') @(0, 0.52, 1)
    $sun.Clip = New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, 0, 300, ($horizon - 270))
    Add-Shape $c $sun 690 270
    for ($i = 0; $i -lt 6; $i++) {
        $band = New-Object Windows.Shapes.Rectangle
        $band.Width = 320; $band.Height = 2 + $i * 1.6; $band.Fill = Get-Brush '#B83468'; $band.Opacity = 0.72
        Add-Shape $c $band 680 (350 + $i * 18)
    }
    # Distant Vice skyline silhouette.
    $x = 240
    while ($x -lt $w) {
        $bw = 26 + $rnd.Next(48); $bh = 48 + $rnd.Next(155)
        if ($x -gt 660 -and $x -lt 1010) { $bh = 34 + $rnd.Next(98) }
        $b = New-Object Windows.Shapes.Rectangle
        $b.Width = $bw; $b.Height = $bh
        $b.Fill = New-Gradient @('#26123E', '#11091F') @(0, 1)
        Add-Shape $c $b $x ($horizon - $bh)
        for ($wy = $horizon - $bh + 8; $wy -lt $horizon - 8; $wy += 11) {
            for ($wx = $x + 5; $wx -lt $x + $bw - 6; $wx += 9) {
                if ($rnd.NextDouble() -lt 0.20) {
                    $lw = New-Object Windows.Shapes.Rectangle
                    $lw.Width = 3; $lw.Height = 4
                    $lw.Fill = Get-Brush (@('#FF6B95', '#FFD466', '#6AD8FF', '#C77DFF')[$rnd.Next(4)]); $lw.Opacity = 0.75
                    Add-Shape $c $lw $wx $wy
                }
            }
        }
        $x += $bw + 3 + $rnd.Next(6)
    }
    # Calm bay ocean reflection.
    $water = New-Object Windows.Shapes.Rectangle
    $water.Width = $w; $water.Height = $h - $horizon
    $water.Fill = New-Gradient @('#3B143B', '#180B26', '#090A14') @(0, 0.35, 1)
    Add-Shape $c $water 0 $horizon
    for ($i = 0; $i -lt 14; $i++) {
        $ref = New-Object Windows.Shapes.Rectangle
        $rw = 270 - $i * 14
        $ref.Width = [math]::Max(40, $rw); $ref.Height = 2.5
        $ref.Fill = Get-Brush $(if ($i -lt 5) { '#FFB870' } else { '#FF5E88' })
        $ref.Opacity = 0.55 - $i * 0.032
        Add-Shape $c $ref (840 - $ref.Width / 2) ($horizon + 10 + $i * 14)
    }
    $line = New-Object Windows.Shapes.Rectangle
    $line.Width = $w; $line.Height = 2; $line.Fill = Get-Brush '#FF86A8'; $line.Opacity = 0.65
    Add-Shape $c $line 0 ($horizon - 1)
    Add-Palm $c 1120 620 355 -48 1.28
    Add-Palm $c 1055 570 250 -28 0.92
    Add-Palm $c 265 560 275 32 0.96
    Add-Palm $c 95 620 330 24 1.15
    $shade = New-Object Windows.Shapes.Rectangle
    $shade.Width = $w; $shade.Height = 280
    $shade.Fill = New-Gradient @('#00080A12', '#DC080A12') @(0, 1)
    Add-Shape $c $shade 0 ($h - 280)
}

function Render-FallbackGlassBitmap {
    try {
        $c = $ui.Hero
        $c.Measure((New-Object Windows.Size 1180, 720))
        $c.Arrange((New-Object Windows.Rect 0, 0, 1180, 720))
        $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap 1180, 720, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($c)
        $bmp.Freeze()
        return $bmp
    } catch { return $null }
}

# ---------------------------------------------------------------------------------------------------------------
# Liquid Glass living scenes (MP4 / GIF / artwork) and ambient music (theme\)
# ---------------------------------------------------------------------------------------------------------------
$script:ThemeScenes = @()
$script:SceneIndex = 0
$script:HeroPaused = $false
$script:GifTimer = $null
$script:GifFrames = $null
$script:GifIndex = 0
$script:MusicPlayer = $null
$script:MusicTrack = $null
$script:LaunchPlayer = $null
$script:Launching = $false
$script:LaunchTimer = $null
$script:ParallaxTimer = $null
$script:ParallaxActive = $false
$script:ParallaxWatch = New-Object Diagnostics.Stopwatch
$script:ParallaxLastSec = 0.0
$script:ParallaxTargetX = 0.0
$script:ParallaxTargetY = 0.0
$script:RenderHandler = $null
$script:ReelSyncTimer = $null
$script:ReelSubIndex = 1
$script:ReelStepSec = 3.8233
$script:ReelXfadeSec = 0.55
$script:MusicBeatSynced = $false
$script:LaunchCancelling = $false
$script:SceneDotControls = @()
$script:ScenePosters = @{}
$script:UpdatingAudioUi = $false
$script:ShimmerTimer = $null
$script:CinemaMode = $false
$script:IntroTimer = $null
$script:IntroDone = $false
$script:LaunchPhaseTimer = $null
$script:LaunchPhaseStep = 0
$script:LastMoodKey = ''

function New-CubicEase([string]$mode = 'EaseOut') {
    $e = New-Object Windows.Media.Animation.CubicEase
    $e.EasingMode = [Windows.Media.Animation.EasingMode]::$mode
    $e
}

function New-QuintEase([string]$mode = 'EaseOut') {
    $e = New-Object Windows.Media.Animation.QuinticEase
    $e.EasingMode = [Windows.Media.Animation.EasingMode]::$mode
    $e
}

function New-Anim([double]$to, [int]$ms, $ease = $null, [Nullable[double]]$from = $null, [int]$delayMs = 0) {
    $a = New-Object Windows.Media.Animation.DoubleAnimation
    if ($null -ne $from) { $a.From = $from }
    $a.To = $to
    $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    if ($delayMs -gt 0) { $a.BeginTime = [TimeSpan]::FromMilliseconds($delayMs) }
    if ($ease) { $a.EasingFunction = $ease }
    [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($a, 60)
    $a
}

function Get-ThemeDir {
    $userTheme = Join-Path $vhome 'theme'
    if (Test-Path -LiteralPath $userTheme -PathType Container) {
        $has = @(Get-ChildItem -LiteralPath $userTheme -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension.ToLowerInvariant() -in '.mp4', '.wmv', '.gif', '.jpg', '.jpeg', '.png', '.mp3', '.wav', '.m4a' })
        if ($has.Count) { return $userTheme }
    }
    Join-Path $repo 'theme'
}

function Load-Bitmap([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try {
        $bi = New-Object Windows.Media.Imaging.BitmapImage
        $bi.BeginInit()
        $bi.UriSource = New-Object Uri $path
        $bi.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bi.EndInit()
        $bi.Freeze()
        return $bi
    } catch { return $null }
}

function Format-SceneLabel([string]$name) {
    $s = ($name -replace '^(bg|scene)[-_]?\d*[-_]*', '' -replace '[-_]+', ' ').Trim()
    if (-not $s) { $s = $name }
    $s
}

function Get-ThemeScenes {
    $dir = Get-ThemeDir
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    $files = @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Sort-Object Name)
    $posters = @{}
    $fallbackPoster = $null
    foreach ($f in $files) {
        $ext = $f.Extension.ToLowerInvariant()
        if ($ext -in '.jpg', '.jpeg', '.png' -and $f.Name -notlike 'card-*') {
            $posters[$f.BaseName.ToLowerInvariant()] = $f.FullName
            if (-not $fallbackPoster) { $fallbackPoster = $f.FullName }
        }
    }
    $usedPosters = @{}
    $list = @()
    foreach ($f in $files) {
        $ext = $f.Extension.ToLowerInvariant()
        if ($f.Name -like 'card-*') { continue }
        $stem = $f.BaseName.ToLowerInvariant()
        if ($ext -in '.mp4', '.wmv') {
            $poster = if ($posters.ContainsKey($stem)) { $usedPosters[$stem] = $true; $posters[$stem] } else { $fallbackPoster }
            $list += [pscustomobject]@{ Name = $f.BaseName; Kind = 'video'; Media = $f.FullName; Poster = $poster }
        } elseif ($ext -eq '.gif') {
            $list += [pscustomobject]@{ Name = $f.BaseName; Kind = 'gif'; Media = $f.FullName; Poster = $f.FullName }
        }
    }
    foreach ($f in $files) {
        $ext = $f.Extension.ToLowerInvariant()
        if ($f.Name -like 'card-*') { continue }
        $stem = $f.BaseName.ToLowerInvariant()
        if ($ext -in '.jpg', '.jpeg', '.png' -and -not $usedPosters.ContainsKey($stem)) {
            $list += [pscustomobject]@{ Name = $f.BaseName; Kind = 'image'; Media = $f.FullName; Poster = $f.FullName }
        }
    }
    $list
}

function Stop-HeroKenBurns {
    try {
        $ui.HeroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null)
        $ui.HeroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        $ui.HeroScale.ScaleX = 1.03
        $ui.HeroScale.ScaleY = 1.03
    } catch { }
}

function Start-HeroKenBurns {
    if ($Snapshot -or $script:HeroPaused) { return }
    try {
        $ease = New-Object Windows.Media.Animation.SineEase
        $ease.EasingMode = [Windows.Media.Animation.EasingMode]::EaseInOut
        $anim = New-Object Windows.Media.Animation.DoubleAnimation
        $anim.From = 1.03
        $anim.To = 1.09
        $anim.Duration = New-Object Windows.Duration ([TimeSpan]::FromSeconds(22))
        $anim.AutoReverse = $true
        $anim.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $anim.EasingFunction = $ease
        [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($anim, 60)
        $ui.HeroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $anim)
        $ui.HeroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $anim)
    } catch { }
}

function Stop-GifLoop {
    if ($script:GifTimer) { try { $script:GifTimer.Stop() } catch { }; $script:GifTimer = $null }
    $script:GifFrames = $null
    $script:GifIndex = 0
}

function Set-FrostedRefraction($bmp, [bool]$instant = $false) {
    $pairs = @(
        @($ui.SidebarBlur, $ui.SidebarBlurB),
        @($ui.PageBlur, $ui.PageBlurB),
        @($ui.CardRunBlur, $ui.CardRunBlurB),
        @($ui.CardFgBlur, $ui.CardFgBlurB)
    )
    if (-not $bmp) {
        foreach ($p in $pairs) {
            if ($p[0]) { $p[0].Source = $null }
            if ($p[1]) {
                try { $p[1].BeginAnimation([Windows.UIElement]::OpacityProperty, $null) } catch { }
                $p[1].Opacity = 0.0
                $p[1].Source = $null
            }
        }
        if ($ui.LaunchBlur) { $ui.LaunchBlur.Source = $null }
        return
    }
    $prev = $ui.SidebarBlur.Source
    if ($prev -eq $bmp) { return }
    $doFade = (-not $Snapshot -and -not $instant -and $null -ne $prev)
    foreach ($p in $pairs) {
        if ($doFade -and $p[1]) {
            try {
                $p[1].Source = $prev
                $p[1].BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
                $p[1].Opacity = 1.0
            } catch { $p[1].Opacity = 0.0 }
        } elseif ($p[1]) {
            try { $p[1].BeginAnimation([Windows.UIElement]::OpacityProperty, $null) } catch { }
            $p[1].Opacity = 0.0
        }
        if ($p[0]) { $p[0].Source = $bmp }
    }
    if ($ui.LaunchBlur) { $ui.LaunchBlur.Source = $bmp }
    if ($doFade) {
        $ms = [int][math]::Round($script:ReelXfadeSec * 1000.0)
        $ease = New-CubicEase 'EaseInOut'
        foreach ($p in $pairs) {
            if ($p[1]) {
                try { $p[1].BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 $ms $ease 1.0)) } catch { $p[1].Opacity = 0.0 }
            }
        }
    }
}

function Set-GlassSources($bmp, [bool]$instant = $false) {
    $ui.HeroImageA.Source = $bmp
    Set-FrostedRefraction $bmp $instant
}

function Get-SceneMood([string]$name) {
    $key = if ($name) { $name.ToLowerInvariant() } else { '' }
    switch ($key) {
        'bg-01-vice-sunset'  { return @{ Label = 'Vice Sunset';   Primary = '#FF4D88'; Secondary = '#FF8A54'; Dot = '#FF6B95' } }
        'bg-02-vice-bridge'  { return @{ Label = 'Vice Bridge';   Primary = '#E879F9'; Secondary = '#38BDF8'; Dot = '#F472B6' } }
        'bg-03-ocean-drive'  { return @{ Label = 'Ocean Drive';   Primary = '#F43F9E'; Secondary = '#22D3EE'; Dot = '#FF5EBA' } }
        'bg-04-vice-skyline' { return @{ Label = 'Vice Skyline';  Primary = '#A855F7'; Secondary = '#38BDF8'; Dot = '#C084FC' } }
        'bg-05-vice-beach'   { return @{ Label = 'Vice Beach';    Primary = '#2DD4BF'; Secondary = '#38BDF8'; Dot = '#34D399' } }
        'bg-06-jason-lucia'  { return @{ Label = 'Jason & Lucia'; Primary = '#FB7185'; Secondary = '#F59E0B'; Dot = '#FB7185' } }
        'bg-07-leonida-keys' { return @{ Label = 'Leonida Keys';  Primary = '#06B6D4'; Secondary = '#38BDF8'; Dot = '#22D3EE' } }
        'bg-08-golden-palm'  { return @{ Label = 'Golden Palm';   Primary = '#F59E0B'; Secondary = '#FF6B95'; Dot = '#FBBF24' } }
        'bg-09-vice-highway' { return @{ Label = 'Vice Highway';  Primary = '#38BDF8'; Secondary = '#FBBF24'; Dot = '#60A5FA' } }
        'bg-10-everglades'   { return @{ Label = 'Everglades';    Primary = '#10B981'; Secondary = '#FB7185'; Dot = '#34D399' } }
        'bg-11-vice-sign'    { return @{ Label = 'Vice Sign';     Primary = '#F97316'; Secondary = '#F43F7A'; Dot = '#FB923C' } }
        'bg-12-pink-smoke'   { return @{ Label = 'Pink Smoke';    Primary = '#EC4899'; Secondary = '#2DD4BF'; Dot = '#F472B6' } }
        'bg-13-rooftop-jump' { return @{ Label = 'Rooftop Jump';  Primary = '#F59E0B'; Secondary = '#A855F7'; Dot = '#FCD34D' } }
        default {
            $lbl = if ($name) { Format-SceneLabel $name } else { 'Vice Sunset' }
            return @{ Label = $lbl; Primary = '#FF5E88'; Secondary = '#FF8A54'; Dot = '#FF6B95' }
        }
    }
}

function New-ColorAnim([string]$hex, [int]$ms = 650) {
    $ca = New-Object Windows.Media.Animation.ColorAnimation
    $ca.To = [Windows.Media.ColorConverter]::ConvertFromString($hex)
    $ca.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    $ca.EasingFunction = New-CubicEase 'EaseInOut'
    [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($ca, 60)
    $ca
}

function Apply-SceneMood([string]$sceneName, [bool]$instant = $false) {
    $mood = Get-SceneMood $sceneName
    $key = if ($sceneName) { $sceneName.ToLowerInvariant() } else { '' }
    if ($ui.SceneNameText) {
        if ($Snapshot -or $instant -or $ui.SceneNameText.Text -eq $mood.Label) {
            $ui.SceneNameText.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
            $ui.SceneNameText.Opacity = 1.0
            $ui.SceneNameText.Text = $mood.Label
        } else {
            $ui.SceneNameText.Text = $mood.Label
            try { $ui.SceneNameText.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 280 (New-CubicEase 'EaseOut') 0.28)) } catch { $ui.SceneNameText.Opacity = 1.0 }
        }
    }
    if ($key -and $key -eq $script:LastMoodKey -and -not $instant) { return }
    $script:LastMoodKey = $key
    try {
        if ($Snapshot -or $instant) {
            $c1 = [Windows.Media.ColorConverter]::ConvertFromString($mood.Primary)
            $c2 = [Windows.Media.ColorConverter]::ConvertFromString($mood.Secondary)
            $c3 = [Windows.Media.ColorConverter]::ConvertFromString($mood.Dot)
            if ($ui.SidebarAuraStop) { $ui.SidebarAuraStop.BeginAnimation([Windows.Media.GradientStop]::ColorProperty, $null); $ui.SidebarAuraStop.Color = $c1 }
            if ($ui.CardRunGlowStop) { $ui.CardRunGlowStop.BeginAnimation([Windows.Media.GradientStop]::ColorProperty, $null); $ui.CardRunGlowStop.Color = $c1 }
            if ($ui.CardFgGlowStop) { $ui.CardFgGlowStop.BeginAnimation([Windows.Media.GradientStop]::ColorProperty, $null); $ui.CardFgGlowStop.Color = $c2 }
            if ($ui.HeroProfileDotBrush) { $ui.HeroProfileDotBrush.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, $null); $ui.HeroProfileDotBrush.Color = $c3 }
        } else {
            if ($ui.SidebarAuraStop) { $ui.SidebarAuraStop.BeginAnimation([Windows.Media.GradientStop]::ColorProperty, (New-ColorAnim $mood.Primary 650)) }
            if ($ui.CardRunGlowStop) { $ui.CardRunGlowStop.BeginAnimation([Windows.Media.GradientStop]::ColorProperty, (New-ColorAnim $mood.Primary 650)) }
            if ($ui.CardFgGlowStop) { $ui.CardFgGlowStop.BeginAnimation([Windows.Media.GradientStop]::ColorProperty, (New-ColorAnim $mood.Secondary 650)) }
            if ($ui.HeroProfileDotBrush) { $ui.HeroProfileDotBrush.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, (New-ColorAnim $mood.Dot 520)) }
        }
    } catch { }
}

function Start-ReelProgressAnim([double]$startFrac, [double]$stepSec) {
    if (-not $ui.ReelProgressScale -or -not $ui.ReelProgressTrack) { return }
    if ($Snapshot) {
        $ui.ReelProgressTrack.Visibility = 'Visible'
        $ui.ReelProgressScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null)
        $ui.ReelProgressScale.ScaleX = 0.62
        return
    }
    $ui.ReelProgressTrack.Visibility = 'Visible'
    $frac = [math]::Max(0.0, [math]::Min(0.98, $startFrac))
    $remMs = [math]::Max(120, [int][math]::Round((1.0 - $frac) * $stepSec * 1000.0))
    try {
        $a = New-Anim 1.0 $remMs $null $frac
        $ui.ReelProgressScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $a)
    } catch { $ui.ReelProgressScale.ScaleX = $frac }
}

function Stop-ReelProgressAnim([bool]$hide = $true) {
    if ($ui.ReelProgressScale) {
        try { $ui.ReelProgressScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null) } catch { }
        $ui.ReelProgressScale.ScaleX = 0.0
    }
    if ($ui.ReelProgressTrack -and $hide) { $ui.ReelProgressTrack.Visibility = 'Collapsed' }
}

function Stop-ReelSyncTimer {
    if ($script:ReelSyncTimer) { try { $script:ReelSyncTimer.Stop() } catch { } }
    Stop-ReelProgressAnim ($script:SceneIndex -ne 0)
}

function Update-ReelDotHighlight([int]$activeSub) {
    if (-not $script:SceneDotControls.Count) { return }
    $accent = $win.FindResource('Accent')
    $dim = Get-Brush '#55FFFFFF'
    $subLit = Get-Brush '#EAFFFFFF'
    for ($i = 0; $i -lt $script:SceneDotControls.Count; $i++) {
        $el = $script:SceneDotControls[$i]
        if ($i -eq 0 -and $script:ThemeScenes.Count -gt 0 -and $script:ThemeScenes[0].Name -eq 'bg-00-auto-reel') {
            $el.Background = if ($script:SceneIndex -eq 0) { $accent } else { Get-Brush '#28FFFFFF' }
        } else {
            $isPinned = ($i -eq $script:SceneIndex)
            $isAutoActive = ($script:SceneIndex -eq 0 -and $i -eq $activeSub)
            $compactDots = ($script:SceneDotControls.Count -gt 10)
            $targetW = if ($isPinned) { $(if ($compactDots) { 14.0 } else { 18.0 }) } elseif ($isAutoActive) { $(if ($compactDots) { 11.0 } else { 14.0 }) } else { $(if ($compactDots) { 5.0 } else { 6.0 }) }
            if ($Snapshot) {
                $el.BeginAnimation([Windows.FrameworkElement]::WidthProperty, $null)
                $el.Width = $targetW
            } else {
                try { $el.BeginAnimation([Windows.FrameworkElement]::WidthProperty, (New-Anim $targetW 220 (New-CubicEase 'EaseOut'))) } catch { $el.Width = $targetW }
            }
            $el.Background = if ($isPinned) { $accent } elseif ($isAutoActive) { $subLit } else { $dim }
        }
    }
}

function Get-MusicReelPhaseSec {
    if (-not $script:MusicPlayer -or $script:HeroPaused -or $script:Launching -or [bool]$script:State.audioMuted -or (Get-AudioVolumePct) -le 0) {
        return -1.0
    }
    try {
        $mpos = $script:MusicPlayer.Position.TotalSeconds
        if ($mpos -le 0.08) { return -1.0 }
        $maxSub = [math]::Max(1, ($script:ThemeScenes.Count - 1))
        $cycleDur = $maxSub * $script:ReelStepSec
        if ($cycleDur -le 0.5) { return -1.0 }
        return ($mpos % $cycleDur)
    } catch { return -1.0 }
}

function Start-ReelSyncTimer {
    if ($Snapshot) {
        $script:ReelSubIndex = 1
        Update-ReelDotHighlight 1
        if ($script:ThemeScenes.Count -gt 1) { Apply-SceneMood $script:ThemeScenes[1].Name $true }
        Start-ReelProgressAnim 0.62 $script:ReelStepSec
        return
    }
    if ($script:HeroPaused) {
        $script:ReelSubIndex = 1
        Update-ReelDotHighlight 1
        if ($script:ThemeScenes.Count -gt 1) {
            Apply-SceneMood $script:ThemeScenes[1].Name $true
            if ($script:ScenePosters.ContainsKey(1)) { Set-FrostedRefraction $script:ScenePosters[1] $true }
        }
        Stop-ReelSyncTimer
        return
    }
    if (-not $script:ReelSyncTimer) {
        $rt = New-Object Windows.Threading.DispatcherTimer
        $rt.Interval = [TimeSpan]::FromMilliseconds(80)
        $rt.Add_Tick({
            if ($script:HeroPaused -or $script:SceneIndex -ne 0 -or $ui.HeroVideo.Visibility -ne 'Visible') { return }
            $maxSub = [math]::Max(1, ($script:ThemeScenes.Count - 1))
            try {
                # WMP-backed MediaElement truncates NaturalDuration to whole seconds (e.g. 30.0 vs 30.59 s),
                # so keep the exact 3.8233 s musical 2-bar stride unless NaturalDuration differs by >= 1.5 s.
                $step = $script:ReelStepSec
                $reelClips = $maxSub
                if ($ui.HeroVideo.NaturalDuration.HasTimeSpan) {
                    $ndSec = $ui.HeroVideo.NaturalDuration.TimeSpan.TotalSeconds
                    if ($ndSec -ge 1.0 -and [math]::Abs($ndSec - ($maxSub * $step)) -ge 1.5) {
                        $reelClips = [math]::Max(1, [math]::Min($maxSub, [int][math]::Round($ndSec / $step)))
                    }
                }
                $cycleDur = $reelClips * $step
                $pos = $ui.HeroVideo.Position.TotalSeconds
                $lead = $script:ReelXfadeSec * 0.90
                $shifted = ($pos + $lead) % $cycleDur
                $slot = [int][math]::Floor($shifted / $step)
                if ($slot -lt 0) { $slot = 0 }
                if ($slot -ge $reelClips) { $slot = $reelClips - 1 }
                $sub = $slot + 1
                $frac = ($shifted - ($slot * $step)) / $step
                if ($sub -ne $script:ReelSubIndex) {
                    $script:ReelSubIndex = $sub
                    Update-ReelDotHighlight $sub
                    if ($sub -lt $script:ThemeScenes.Count) {
                        Apply-SceneMood $script:ThemeScenes[$sub].Name
                        if (-not $script:ScenePosters.ContainsKey($sub)) {
                            $lb = Load-Bitmap $script:ThemeScenes[$sub].Poster
                            if ($lb) { $script:ScenePosters[$sub] = $lb }
                        }
                        if ($script:ScenePosters.ContainsKey($sub)) { Set-FrostedRefraction $script:ScenePosters[$sub] }
                    }
                    Start-ReelProgressAnim $frac $step
                }
            } catch { }
        })
        $script:ReelSyncTimer = $rt
    }
    $maxSubInit = [math]::Max(1, ($script:ThemeScenes.Count - 1))
    $initSub = 1
    $initFrac = 0.0
    try {
        $cycleInit = $maxSubInit * $script:ReelStepSec
        $posInit = $ui.HeroVideo.Position.TotalSeconds
        if ($posInit -gt 0.05 -and $cycleInit -gt 0.5) {
            $shInit = ($posInit + ($script:ReelXfadeSec * 0.90)) % $cycleInit
            $slotInit = [math]::Max(0, [math]::Min($maxSubInit - 1, [int][math]::Floor($shInit / $script:ReelStepSec)))
            $initSub = $slotInit + 1
            $initFrac = ($shInit - ($slotInit * $script:ReelStepSec)) / $script:ReelStepSec
        }
    } catch { }
    $script:ReelSubIndex = $initSub
    Update-ReelDotHighlight $initSub
    if ($script:ThemeScenes.Count -gt $initSub) {
        Apply-SceneMood $script:ThemeScenes[$initSub].Name $true
        if ($script:ScenePosters.ContainsKey($initSub)) { Set-FrostedRefraction $script:ScenePosters[$initSub] }
    }
    Start-ReelProgressAnim $initFrac $script:ReelStepSec
    $script:ReelSyncTimer.Start()
}

function Update-SceneDots {
    if (-not $ui.SceneDots) { return }
    $ui.SceneDots.Children.Clear()
    $script:SceneDotControls = @()
    $n = $script:ThemeScenes.Count
    if ($n -le 0) { return }
    for ($i = 0; $i -lt $n; $i++) {
        $isAutoChip = ($i -eq 0 -and $script:ThemeScenes[0].Name -eq 'bg-00-auto-reel')
        if ($isAutoChip) {
            $chip = New-Object Windows.Controls.Border
            $chip.CornerRadius = '8'
            $chip.Padding = '7,1.5'
            $chip.Margin = '0,0,7,0'
            $chip.Cursor = [Windows.Input.Cursors]::Hand
            $chip.Tag = 0
            $chip.ToolTip = T 'home.auto_reel_tip'
            $tb = New-Text (T 'home.auto_reel') 9.5 '#FFFFFF' -Bold
            $tb.VerticalAlignment = 'Center'
            $chip.Child = $tb
            $chip.Add_MouseLeftButtonUp({
                param($s, $e)
                Invoke-Safe { if ($script:SceneIndex -ne 0) { Set-HeroScene 0 -Save } }
            })
            [void]$ui.SceneDots.Children.Add($chip)
            $script:SceneDotControls += $chip
        } else {
            $dot = New-Object Windows.Controls.Border
            $dotSz = if ($n -gt 10) { 5 } else { 6 }
            $dot.Width = $dotSz
            $dot.Height = $dotSz
            $dot.CornerRadius = if ($n -gt 10) { '2.5' } else { '3' }
            $dot.Margin = if ($i -lt ($n - 1)) { $(if ($n -gt 10) { '0,0,3.5,0' } else { '0,0,5,0' }) } else { '0' }
            $dot.Cursor = [Windows.Input.Cursors]::Hand
            $dot.Tag = $i
            $dot.ToolTip = (Get-SceneMood $script:ThemeScenes[$i].Name).Label
            $dot.Add_MouseLeftButtonUp({
                param($s, $e)
                Invoke-Safe {
                    $targetIdx = [int]$s.Tag
                    if ($targetIdx -ne $script:SceneIndex) { Set-HeroScene $targetIdx -Save }
                }
            })
            [void]$ui.SceneDots.Children.Add($dot)
            $script:SceneDotControls += $dot
        }
    }
    Update-ReelDotHighlight $script:ReelSubIndex
}

function Update-SceneTooltip {
    if ($script:ThemeScenes.Count) {
        $sc = $script:ThemeScenes[$script:SceneIndex]
        if ($script:SceneIndex -eq 0 -and $sc.Name -eq 'bg-00-auto-reel') {
            $ui.TopScene.ToolTip = T 'home.auto_reel_tip'
        } else {
            $ui.TopScene.ToolTip = T 'home.scene_tip' ($script:SceneIndex + 1) $script:ThemeScenes.Count (Get-SceneMood $sc.Name).Label
        }
    } else {
        $ui.TopScene.ToolTip = T 'home.scene_none'
    }
    Update-SceneDots
}

function Set-HeroScene([int]$index, [switch]$Save) {
    Stop-GifLoop
    Stop-HeroKenBurns
    $prevBmp = $ui.HeroImageA.Source
    if ($script:SceneIndex -eq 0 -and $script:ThemeScenes.Count -gt 0 -and $script:ThemeScenes[0].Name -eq 'bg-00-auto-reel' -and $script:ScenePosters.ContainsKey($script:ReelSubIndex)) {
        $prevBmp = $script:ScenePosters[$script:ReelSubIndex]
    }
    try { $ui.HeroVideo.Stop(); $ui.HeroVideo.Visibility = 'Collapsed'; $ui.HeroVideo.Source = $null } catch { }
    if (-not $script:ThemeScenes.Count) {
        $fb = Render-FallbackGlassBitmap
        if ($fb) {
            $ui.Hero.Visibility = 'Collapsed'
            Set-GlassSources $fb
            if (-not $Snapshot -and -not $script:HeroPaused) { Start-HeroKenBurns }
        } else {
            $ui.Hero.Visibility = 'Visible'
            Set-GlassSources $null
        }
        Stop-ReelSyncTimer
        Apply-SceneMood '' $true
        Update-SceneTooltip
        return
    }
    $n = $script:ThemeScenes.Count
    $idx = (($index % $n) + $n) % $n
    $script:SceneIndex = $idx
    $sc = $script:ThemeScenes[$idx]
    $posterBmp = if ($script:ScenePosters.ContainsKey($idx)) { $script:ScenePosters[$idx] } else { Load-Bitmap $sc.Poster }
    if ($posterBmp) {
        $script:ScenePosters[$idx] = $posterBmp
        $ui.Hero.Visibility = 'Collapsed'
        if (-not $Snapshot -and $prevBmp -and $prevBmp -ne $posterBmp) {
            try {
                $ui.HeroImageB.Source = $prevBmp
                $ui.HeroImageB.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
                $ui.HeroImageB.Opacity = 1.0
                $ui.HeroImageB.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 420 (New-CubicEase 'EaseInOut') 1.0))
            } catch { $ui.HeroImageB.Opacity = 0.0 }
        } else {
            try { $ui.HeroImageB.BeginAnimation([Windows.UIElement]::OpacityProperty, $null) } catch { }
            $ui.HeroImageB.Opacity = 0.0
        }
        Set-GlassSources $posterBmp
    } else {
        $ui.Hero.Visibility = 'Visible'
    }
    if (-not $Snapshot -and -not $script:HeroPaused) {
        if ($sc.Kind -eq 'video') {
            try {
                $ui.HeroVideo.Source = New-Object Uri $sc.Media
                $ui.HeroVideo.Opacity = 0.0
                $ui.HeroVideo.Visibility = 'Visible'
                $ui.HeroVideo.IsMuted = $true
                $startPos = [TimeSpan]::Zero
                if ($idx -eq 0 -and $sc.Name -eq 'bg-00-auto-reel') {
                    $phaseSec = Get-MusicReelPhaseSec
                    if ($phaseSec -gt 0.25) { $startPos = [TimeSpan]::FromSeconds($phaseSec) }
                }
                $ui.HeroVideo.Position = $startPos
                $ui.HeroVideo.Play()
                $ui.HeroVideo.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 380 (New-CubicEase 'EaseOut') 0.0))
            } catch {
                $ui.HeroVideo.Visibility = 'Collapsed'
                Start-HeroKenBurns
            }
        } elseif ($sc.Kind -eq 'gif') {
            try {
                $dec = New-Object Windows.Media.Imaging.GifBitmapDecoder ((New-Object Uri $sc.Media), [Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
                if ($dec.Frames.Count -gt 1) {
                    $script:GifFrames = $dec.Frames
                    $script:GifIndex = 0
                    $ui.HeroImageA.Source = $script:GifFrames[0]
                    $gt = New-Object Windows.Threading.DispatcherTimer
                    $gt.Interval = [TimeSpan]::FromMilliseconds(40)
                    $gt.Add_Tick({
                        if ($script:GifFrames -and -not $script:HeroPaused) {
                            $script:GifIndex = ($script:GifIndex + 1) % $script:GifFrames.Count
                            $ui.HeroImageA.Source = $script:GifFrames[$script:GifIndex]
                        }
                    })
                    $script:GifTimer = $gt
                    $gt.Start()
                } else { Start-HeroKenBurns }
            } catch { Start-HeroKenBurns }
        } else {
            Start-HeroKenBurns
        }
    }
    if ($Save) { $script:State.themeScene = $idx; Save-State }
    Update-SceneTooltip
    if ($idx -eq 0 -and $sc.Name -eq 'bg-00-auto-reel') {
        Start-ReelSyncTimer
    } else {
        Stop-ReelSyncTimer
        Apply-SceneMood $sc.Name
    }
}

function Format-TrackLabel([string]$fileName) {
    $low = if ($fileName) { $fileName.ToLowerInvariant() } else { '' }
    switch ($low) {
        'music-gta6-drop.mp3'                { return (T 'home.now_playing') }
        'music-02-love-is-a-long-road.mp3'   { return 'Love Is A Long Road' }
        'music-03-hot-together.mp3'          { return 'Hot Together' }
        'music-04-flower-in-a-hurricane.mp3' { return 'Flower in a Hurricane' }
        'music-05-rhyno.mp3'                 { return 'RHYNO' }
        'music-06-burn-this-shit-down.mp3'   { return 'Burn This Shit Down' }
        default {
            $base = [IO.Path]::GetFileNameWithoutExtension($fileName)
            $clean = ($base -replace '^music-\d*-?', '' -replace '^music-', '')
            return (Format-SceneLabel $clean)
        }
    }
}

function Get-ThemeTracks {
    $dir = Get-ThemeDir
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    $raw = @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension.ToLowerInvariant() -in '.mp3', '.wav', '.m4a' -and $_.Name -notlike 'sfx-*' } | Sort-Object Name)
    if (-not $raw.Count) { return @() }
    $ordered = @()
    $shippedOrder = @('music-gta6-drop.mp3', 'music-02-love-is-a-long-road.mp3', 'music-03-hot-together.mp3', 'music-04-flower-in-a-hurricane.mp3', 'music-05-rhyno.mp3', 'music-06-burn-this-shit-down.mp3')
    foreach ($sn in $shippedOrder) {
        $hit = $raw | Where-Object { $_.Name -ieq $sn } | Select-Object -First 1
        if ($hit) { $ordered += $hit }
    }
    foreach ($f in $raw) {
        if ($shippedOrder -notcontains $f.Name.ToLowerInvariant()) { $ordered += $f }
    }
    return $ordered
}

function Get-ThemeAudio {
    $tracks = @(Get-ThemeTracks)
    if (-not $tracks.Count) { return $null }
    $picked = if ($script:State -and $script:State.musicTrack) { [string]$script:State.musicTrack } else { '' }
    if ($picked) {
        $hit = $tracks | Where-Object { $_.Name -ieq $picked } | Select-Object -First 1
        if ($hit) { return $hit }
    }
    $tracks[0]
}

function Switch-HeroTrack([int]$delta = 1) {
    $tracks = @(Get-ThemeTracks)
    if ($tracks.Count -lt 2) { return }
    $curIdx = 0
    if ($script:MusicTrack) {
        for ($i = 0; $i -lt $tracks.Count; $i++) {
            if ($tracks[$i].Name -ieq $script:MusicTrack.Name) { $curIdx = $i; break }
        }
    }
    $nextIdx = (($curIdx + $delta) % $tracks.Count + $tracks.Count) % $tracks.Count
    $next = $tracks[$nextIdx]
    $script:MusicTrack = $next
    if ([bool]$script:State.audioMuted -or (Get-AudioVolumePct) -le 0) {
        $script:State.audioMuted = $false
        if ((Get-AudioVolumePct) -le 0) { $script:State.audioVolume = 30 }
        Save-State
    }
    Start-HeroAudio -KeepCurrent
    $lbl = Format-TrackLabel $next.Name
    Show-ActionToast (T 'home.track_switched' $lbl ($nextIdx + 1) $tracks.Count) '' 3.4 '#FF6B95'
}

function Save-HeroTrack {
    if (-not $script:MusicTrack) { return }
    $script:State.musicTrack = $script:MusicTrack.Name
    Save-State
    Update-AudioButton
    $lbl = Format-TrackLabel $script:MusicTrack.Name
    Show-ActionToast (T 'home.track_saved_toast' $lbl) '' 3.4 '#34D399'
}

function Set-EqRunning([bool]$on) {
    if (-not $ui.EqScale1) { return }
    if ($Snapshot) {
        $ui.EqScale1.ScaleY = 0.48; $ui.EqScale2.ScaleY = 0.92; $ui.EqScale3.ScaleY = 0.64
        return
    }
    try {
        if ($on) {
            $ease = New-Object Windows.Media.Animation.SineEase
            $ease.EasingMode = [Windows.Media.Animation.EasingMode]::EaseInOut
            $specs = @(
                @{ T = $ui.EqScale1; From = 0.24; To = 0.96; Ms = 370 },
                @{ T = $ui.EqScale2; From = 0.34; To = 1.00; Ms = 285 },
                @{ T = $ui.EqScale3; From = 0.22; To = 0.88; Ms = 430 }
            )
            foreach ($sp in $specs) {
                $a = New-Object Windows.Media.Animation.DoubleAnimation $sp.From, $sp.To, (New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($sp.Ms)))
                $a.AutoReverse = $true
                $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
                $a.EasingFunction = $ease
                [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($a, 60)
                $sp.T.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $a)
            }
        } else {
            foreach ($tr in $ui.EqScale1, $ui.EqScale2, $ui.EqScale3) {
                $tr.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 0.22 180 (New-CubicEase 'EaseOut')))
            }
        }
    } catch { }
}

function Get-AudioVolumePct {
    $v = if ($null -ne $script:State.audioVolume) { [int]$script:State.audioVolume } else { 30 }
    [math]::Max(0, [math]::Min(100, $v))
}

function Update-AudioButton {
    $volPct = Get-AudioVolumePct
    $muted = [bool]$script:State.audioMuted -or ($volPct -le 0)
    $script:UpdatingAudioUi = $true
    try {
        if ($ui.AudioSlider) {
            $ui.AudioSlider.Value = if ([bool]$script:State.audioMuted) { 0 } else { $volPct }
            $ui.AudioSlider.ToolTip = T 'home.vol_tip' $(if ($muted) { 0 } else { $volPct })
        }
    } finally { $script:UpdatingAudioUi = $false }
    if (-not $script:MusicTrack) {
        $ui.TopAudio.Content = [string][char]0xE74F
        $ui.TopAudio.Opacity = 0.55
        $ui.TopAudio.ToolTip = T 'home.audio_empty'
        if ($ui.NowPlayingText) { $ui.NowPlayingText.Text = T 'home.now_muted'; $ui.NowPlayingText.Opacity = 0.65 }
        Set-EqRunning $false
        return
    }
    $label = Format-TrackLabel $script:MusicTrack.Name
    $tracks = @(Get-ThemeTracks)
    if ($ui.BtnNextTrack) {
        if ($tracks.Count -gt 1) {
            $ti = 1
            for ($k = 0; $k -lt $tracks.Count; $k++) { if ($tracks[$k].Name -ieq $script:MusicTrack.Name) { $ti = $k + 1; break } }
            $ui.BtnNextTrack.Visibility = 'Visible'
            $ui.BtnNextTrack.ToolTip = T 'home.next_track_tip' $ti $tracks.Count $label
        } else {
            $ui.BtnNextTrack.Visibility = 'Collapsed'
        }
    }
    if ($ui.BtnSaveTrack) {
        if ($tracks.Count -gt 1) {
            $savedName = if ($script:State -and $script:State.musicTrack) { [string]$script:State.musicTrack } else { $tracks[0].Name }
            $isSaved = ($script:MusicTrack.Name -ieq $savedName)
            $ui.BtnSaveTrack.Visibility = 'Visible'
            if ($isSaved) {
                $ui.SaveTrackIcon.Text = [string][char]0xE73E
                $ui.SaveTrackText.Text = T 'home.track_saved_btn'
                $ui.BtnSaveTrack.Background = $bc.ConvertFrom('#30FF6B95')
                $ui.BtnSaveTrack.BorderBrush = $bc.ConvertFrom('#77FF6B95')
                $ui.SaveTrackIcon.Foreground = $bc.ConvertFrom('#FF8FA3')
                $ui.SaveTrackText.Foreground = $bc.ConvertFrom('#FFD6E2')
                $ui.BtnSaveTrack.ToolTip = T 'home.save_track_saved_tip' $label
            } else {
                $ui.SaveTrackIcon.Text = [string][char]0xE8A4
                $ui.SaveTrackText.Text = T 'home.save_track_btn'
                $ui.BtnSaveTrack.Background = $bc.ConvertFrom('#24FFFFFF')
                $ui.BtnSaveTrack.BorderBrush = $bc.ConvertFrom('#52FFFFFF')
                $ui.SaveTrackIcon.Foreground = $bc.ConvertFrom('#FFFFFF')
                $ui.SaveTrackText.Foreground = $bc.ConvertFrom('#F4F7FC')
                $ui.BtnSaveTrack.ToolTip = T 'home.save_track_tip' $label
            }
        } else {
            $ui.BtnSaveTrack.Visibility = 'Collapsed'
        }
    }
    if ($muted) {
        $ui.TopAudio.Content = [string][char]0xE74F
        $ui.TopAudio.Opacity = 0.62
        $ui.TopAudio.ToolTip = T 'home.audio_muted' $label
        if ($ui.NowPlayingText) { $ui.NowPlayingText.Text = T 'home.now_muted'; $ui.NowPlayingText.Opacity = 0.65 }
        Set-EqRunning $false
    } else {
        $ui.TopAudio.Content = [string][char]0xE767
        $ui.TopAudio.Opacity = 1.0
        $ui.TopAudio.ToolTip = T 'home.audio_tip' $label
        if ($ui.NowPlayingText) { $ui.NowPlayingText.Text = "$label  $volPct%"; $ui.NowPlayingText.Opacity = 1.0 }
        Set-EqRunning (-not $script:HeroPaused -and -not $script:Launching)
    }
}

function Start-HeroAudio([switch]$KeepCurrent) {
    if (-not $KeepCurrent) {
        $tDir = Get-ThemeDir
        if (Test-Path -LiteralPath $tDir -PathType Container) {
            foreach ($pf in @(Get-ChildItem -LiteralPath $tDir -Filter '*.pending' -File -ErrorAction SilentlyContinue)) {
                $targetName = $pf.Name -replace '\.pending$', ''
                if ($targetName -match '\.(mp3|wav|m4a)$') {
                    try { Move-Item -LiteralPath $pf.FullName -Destination (Join-Path $tDir $targetName) -Force } catch { }
                }
            }
        }
        $script:MusicTrack = Get-ThemeAudio
    } elseif (-not $script:MusicTrack -or -not (Test-Path -LiteralPath $script:MusicTrack.FullName -PathType Leaf)) {
        $script:MusicTrack = Get-ThemeAudio
    }
    Update-AudioButton
    if ($Snapshot -or -not $script:MusicTrack) { return }
    try {
        if (-not $script:MusicPlayer) {
            $script:MusicPlayer = New-Object Windows.Media.MediaPlayer
            $script:MusicPlayer.Add_MediaOpened({
                if (-not $script:MusicBeatSynced -and $script:SceneIndex -eq 0 -and $script:ThemeScenes.Count -gt 0 -and $script:ThemeScenes[0].Name -eq 'bg-00-auto-reel' -and -not $script:HeroPaused -and $ui.HeroVideo.Visibility -eq 'Visible') {
                    $script:MusicBeatSynced = $true
                    try {
                        if ($ui.HeroVideo.Position.TotalSeconds -gt 0.12) {
                            $ui.HeroVideo.Position = [TimeSpan]::Zero
                        }
                    } catch { }
                }
            })
            $script:MusicPlayer.Add_MediaEnded({
                if ($script:MusicPlayer -and -not $script:HeroPaused -and -not $script:Launching -and -not [bool]$script:State.audioMuted -and (Get-AudioVolumePct) -gt 0) {
                    $script:MusicPlayer.Position = [TimeSpan]::Zero
                    $script:MusicPlayer.Play()
                }
            })
        }
        $volPct = Get-AudioVolumePct
        $script:MusicPlayer.Open((New-Object Uri $script:MusicTrack.FullName))
        $script:MusicPlayer.Volume = $volPct / 100.0
        if (-not [bool]$script:State.audioMuted -and $volPct -gt 0 -and -not $script:HeroPaused) { $script:MusicPlayer.Play() }
    } catch { }
}

function Set-AudioVolume([int]$pct) {
    $pct = [math]::Max(0, [math]::Min(100, $pct))
    $script:State.audioVolume = $pct
    $script:State.audioMuted = ($pct -le 0)
    try {
        if ($script:MusicPlayer) {
            $script:MusicPlayer.Volume = $pct / 100.0
            if ($pct -le 0) { $script:MusicPlayer.Pause() }
            elseif (-not $script:HeroPaused -and -not $script:Launching) { $script:MusicPlayer.Play() }
        } elseif ($pct -gt 0) {
            Start-HeroAudio
        }
        if ($script:LaunchPlayer) { $script:LaunchPlayer.Volume = [math]::Min(1.0, ($pct / 100.0) * 1.35) }
    } catch { }
    Update-AudioButton
}

function Toggle-HeroAudio {
    $fresh = if ($script:MusicTrack -and (Test-Path -LiteralPath $script:MusicTrack.FullName -PathType Leaf)) { $script:MusicTrack } else { Get-ThemeAudio }
    if (-not $fresh) {
        $dir = Join-Path $repo 'theme'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
        Open-Path $dir
        $ui.HomeStatus.Text = T 'home.audio_empty'
        $script:StatusHeld = $true
        Update-AudioButton
        return
    }
    $reopen = (-not $script:MusicTrack) -or ($script:MusicTrack.FullName -ne $fresh.FullName)
    $script:MusicTrack = $fresh
    $volPct = Get-AudioVolumePct
    $currentlyMuted = [bool]$script:State.audioMuted -or ($volPct -le 0)
    if ($currentlyMuted) {
        $script:State.audioMuted = $false
        if ($volPct -le 0) { $script:State.audioVolume = 30 }
    } else {
        $script:State.audioMuted = $true
    }
    Save-State
    if ($reopen -or -not $script:MusicPlayer) {
        Start-HeroAudio -KeepCurrent
    } else {
        try {
            $script:MusicPlayer.Volume = (Get-AudioVolumePct) / 100.0
            if ([bool]$script:State.audioMuted) { $script:MusicPlayer.Pause() }
            elseif (-not $script:HeroPaused -and -not $script:Launching) { $script:MusicPlayer.Play() }
        } catch { }
    }
    Update-AudioButton
}

function New-PulseOpacityAnim([double]$peak, [int]$startMs, [int]$fadeInMs, [int]$holdMs, [int]$endMs) {
    $kf = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    [void]$kf.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame 0.0, ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($startMs)))))
    [void]$kf.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame $peak, ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($fadeInMs)))))
    [void]$kf.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame $peak, ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($holdMs)))))
    [void]$kf.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame 0.0, ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($endMs)))))
    [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($kf, 60)
    $kf
}

function Invoke-BrandSheenSweep {
    if ($Snapshot -or $script:HeroPaused -or $script:VisualsIdle) { return }
    try {
        if ($ui.BrandLogoSheen -and $ui.BrandLogoSheenX) {
            $ui.BrandLogoSheenX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (New-Anim 74.0 760 (New-CubicEase 'EaseInOut') 0.0))
            $ui.BrandLogoSheen.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-PulseOpacityAnim 0.92 0 90 420 760))
        }
    } catch { }
}

function Set-BrandMotionRunning([bool]$on) {
    if ($Snapshot -or -not $on) {
        try {
            if ($ui.BrandLogoFloat)  { $ui.BrandLogoFloat.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $null); $ui.BrandLogoFloat.Y = 0 }
            if ($ui.BrandLogoRot)    { $ui.BrandLogoRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null); $ui.BrandLogoRot.Angle = 0 }
            if ($ui.BrandRimRot)     { $ui.BrandRimRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null); $ui.BrandRimRot.Angle = 0 }
            if ($ui.BrandLogoGlow)   {
                $ui.BrandLogoGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::OpacityProperty, $null)
                $ui.BrandLogoGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::BlurRadiusProperty, $null)
                $ui.BrandLogoGlow.Opacity = 0.58; $ui.BrandLogoGlow.BlurRadius = 16
            }
            if ($ui.BrandTitleFloat) { $ui.BrandTitleFloat.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $null); $ui.BrandTitleFloat.Y = 0 }
            if ($ui.BrandTitleGlow)  {
                $ui.BrandTitleGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::OpacityProperty, $null)
                $ui.BrandTitleGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::BlurRadiusProperty, $null)
                $ui.BrandTitleGlow.Opacity = 0.82; $ui.BrandTitleGlow.BlurRadius = 10
            }
            if ($ui.BrandBarGlintX)  { $ui.BrandBarGlintX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $null); $ui.BrandBarGlintX.X = -24 }
        } catch { }
        return
    }
    try {
        $sine = New-Object Windows.Media.Animation.SineEase
        $sine.EasingMode = [Windows.Media.Animation.EasingMode]::EaseInOut

        if ($ui.BrandLogoFloat) {
            $aFloat = New-Object Windows.Media.Animation.DoubleAnimation
            $aFloat.From = 0.0; $aFloat.To = -2.0
            $aFloat.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2600))
            $aFloat.AutoReverse = $true; $aFloat.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aFloat.EasingFunction = $sine
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aFloat, 60)
            $ui.BrandLogoFloat.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $aFloat)
        }
        if ($ui.BrandLogoRot) {
            $aRot = New-Object Windows.Media.Animation.DoubleAnimation
            $aRot.From = -1.6; $aRot.To = 1.6
            $aRot.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(3800))
            $aRot.AutoReverse = $true; $aRot.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aRot.EasingFunction = $sine
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aRot, 60)
            $ui.BrandLogoRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $aRot)
        }
        if ($ui.BrandRimRot) {
            $aRim = New-Object Windows.Media.Animation.DoubleAnimation
            $aRim.From = 0.0; $aRim.To = 360.0
            $aRim.Duration = New-Object Windows.Duration ([TimeSpan]::FromSeconds(6.5))
            $aRim.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aRim, 30)
            $ui.BrandRimRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $aRim)
        }
        if ($ui.BrandLogoGlow) {
            $aGo = New-Object Windows.Media.Animation.DoubleAnimation
            $aGo.From = 0.44; $aGo.To = 0.88
            $aGo.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2600))
            $aGo.AutoReverse = $true; $aGo.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aGo.EasingFunction = $sine
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aGo, 30)
            $ui.BrandLogoGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::OpacityProperty, $aGo)

            $aGb = New-Object Windows.Media.Animation.DoubleAnimation
            $aGb.From = 12.0; $aGb.To = 22.0
            $aGb.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2600))
            $aGb.AutoReverse = $true; $aGb.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aGb.EasingFunction = $sine
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aGb, 30)
            $ui.BrandLogoGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::BlurRadiusProperty, $aGb)
        }
        if ($ui.BrandTitleFloat) {
            $aTf = New-Object Windows.Media.Animation.DoubleAnimation
            $aTf.From = 0.0; $aTf.To = -1.2
            $aTf.BeginTime = [TimeSpan]::FromMilliseconds(450)
            $aTf.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2600))
            $aTf.AutoReverse = $true; $aTf.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aTf.EasingFunction = $sine
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aTf, 60)
            $ui.BrandTitleFloat.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $aTf)
        }
        if ($ui.BrandTitleGlow) {
            $aTo = New-Object Windows.Media.Animation.DoubleAnimation
            $aTo.From = 0.56; $aTo.To = 0.98
            $aTo.BeginTime = [TimeSpan]::FromMilliseconds(450)
            $aTo.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2600))
            $aTo.AutoReverse = $true; $aTo.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aTo.EasingFunction = $sine
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aTo, 30)
            $ui.BrandTitleGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::OpacityProperty, $aTo)

            $aTb = New-Object Windows.Media.Animation.DoubleAnimation
            $aTb.From = 8.0; $aTb.To = 16.0
            $aTb.BeginTime = [TimeSpan]::FromMilliseconds(450)
            $aTb.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2600))
            $aTb.AutoReverse = $true; $aTb.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aTb.EasingFunction = $sine
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aTb, 30)
            $ui.BrandTitleGlow.BeginAnimation([Windows.Media.Effects.DropShadowEffect]::BlurRadiusProperty, $aTb)
        }
        if ($ui.BrandBarGlintX) {
            $aBar = New-Object Windows.Media.Animation.DoubleAnimation
            $aBar.From = -24.0; $aBar.To = 70.0
            $aBar.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2800))
            $aBar.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $aBar.EasingFunction = (New-CubicEase 'EaseInOut')
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($aBar, 60)
            $ui.BrandBarGlintX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $aBar)
        }
    } catch { }
}

function Start-PlayShimmerLoop {
    if ($Snapshot -or -not $ui.PlayShimmer) { return }
    if (-not $script:ShimmerTimer) {
        $st = New-Object Windows.Threading.DispatcherTimer
        $st.Interval = [TimeSpan]::FromSeconds(4.6)
        $st.Add_Tick({
            if ($script:HeroPaused -or $script:Launching) { return }
            Invoke-BrandSheenSweep
            if ($script:Page -ne 'home') { return }
            try {
                $ui.PlayShimmerX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (New-Anim 430.0 900 (New-CubicEase 'EaseInOut') 0.0))
                $ui.PlayShimmer.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-PulseOpacityAnim 0.95 0 90 480 900))
            } catch { }
        })
        $script:ShimmerTimer = $st
    }
    $script:ShimmerTimer.Start()
}

function Register-GlassSpotlight($elem, $sheenRect, $sheenBrush) {
    if (-not $elem -or -not $sheenRect -or -not $sheenBrush) { return }
    $elem.Add_MouseEnter({
        if ($Snapshot) { return }
        try { $sheenRect.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 180 (New-CubicEase 'EaseOut'))) } catch { }
    }.GetNewClosure())
    $elem.Add_MouseLeave({
        if ($Snapshot) { return }
        try { $sheenRect.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 260 (New-CubicEase 'EaseOut'))) } catch { }
    }.GetNewClosure())
    $elem.Add_MouseMove({
        param($s, $e)
        if ($Snapshot) { return }
        try {
            $w = [math]::Max(1.0, $elem.ActualWidth)
            $h = [math]::Max(1.0, $elem.ActualHeight)
            $pt = $e.GetPosition($elem)
            $p = New-Object Windows.Point ($pt.X / $w), ($pt.Y / $h)
            $sheenBrush.Center = $p
            $sheenBrush.GradientOrigin = $p
        } catch { }
    }.GetNewClosure())
}

function Register-CardLift($card, $border, [double]$scaleTo = 1.028, [double]$liftY = -3.5) {
    if (-not $card) { return }
    $tg = $card.RenderTransform
    if (-not ($tg -is [Windows.Media.TransformGroup]) -or $tg.Children.Count -lt 2) { return }
    $sc = $tg.Children[0]
    $tr = $tg.Children[1]
    $rimNormal = $win.FindResource('GlassRim')
    $rimHover = $win.FindResource('GlassRimStrong')
    $card.Add_MouseEnter({
        if ($Snapshot) { return }
        try {
            $sc.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim $scaleTo 190 (New-CubicEase 'EaseOut')))
            $sc.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim $scaleTo 190 (New-CubicEase 'EaseOut')))
            $tr.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim $liftY 190 (New-CubicEase 'EaseOut')))
            if ($border) { $border.BorderBrush = $rimHover }
        } catch { }
    }.GetNewClosure())
    $card.Add_MouseLeave({
        if ($Snapshot) { return }
        try {
            $sc.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.0 220 (New-CubicEase 'EaseOut')))
            $sc.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.0 220 (New-CubicEase 'EaseOut')))
            $tr.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 220 (New-CubicEase 'EaseOut')))
            if ($border) { $border.BorderBrush = $rimNormal }
        } catch { }
    }.GetNewClosure())
}

function Init-LiquidPhysics {
    if ($Snapshot) { return }
    Register-GlassSpotlight $ui.SidebarGlass $ui.SidebarSheen $ui.SidebarSheenBrush
    Register-GlassSpotlight $ui.CardRun $ui.CardRunSheen $ui.CardRunSheenBrush
    Register-GlassSpotlight $ui.CardFg $ui.CardFgSheen $ui.CardFgSheenBrush
    Register-CardLift $ui.CardRun $ui.CardRunBorder 1.028 -3.5
    Register-CardLift $ui.CardFg $ui.CardFgBorder 1.028 -3.5
    Register-CardLift $ui.GameTile $ui.GameTile 1.022 -1.5

    # True VSync-locked 3D depth parallax via CompositionTarget.Rendering (detaches at 0% CPU when mouse rests).
    $script:RenderHandler = [EventHandler]{
        param($s, $e)
        if ($script:HeroPaused -or $script:Page -ne 'home') {
            if ($script:ParallaxActive) {
                $script:ParallaxActive = $false
                [Windows.Media.CompositionTarget]::remove_Rendering($script:RenderHandler)
            }
            return
        }
        $nowSec = $script:ParallaxWatch.Elapsed.TotalSeconds
        $dt = [math]::Max(0.001, [math]::Min(0.05, ($nowSec - $script:ParallaxLastSec)))
        $script:ParallaxLastSec = $nowSec
        $dx = $script:ParallaxTargetX - $ui.HeroPan.X
        $dy = $script:ParallaxTargetY - $ui.HeroPan.Y
        if ([math]::Abs($dx) -lt 0.03 -and [math]::Abs($dy) -lt 0.03) {
            $ui.HeroPan.X = $script:ParallaxTargetX
            $ui.HeroPan.Y = $script:ParallaxTargetY
            if ($script:ParallaxActive) {
                $script:ParallaxActive = $false
                [Windows.Media.CompositionTarget]::remove_Rendering($script:RenderHandler)
            }
            return
        }
        $alpha = 1.0 - [math]::Exp(-11.0 * $dt)
        $ui.HeroPan.X += $dx * $alpha
        $ui.HeroPan.Y += $dy * $alpha
    }
    $win.Add_MouseMove({
        param($s, $e)
        if ($Snapshot -or $script:HeroPaused -or $script:Page -ne 'home') { return }
        try {
            $pos = $e.GetPosition($ui.Root)
            $nx = (($pos.X / 1180.0) - 0.5) * 2.0
            $ny = (($pos.Y / 720.0) - 0.5) * 2.0
            $script:ParallaxTargetX = [math]::Max(-10.0, [math]::Min(10.0, -$nx * 8.5))
            $script:ParallaxTargetY = [math]::Max(-6.5, [math]::Min(6.5, -$ny * 5.5))
            if (-not $script:ParallaxActive -and $script:RenderHandler) {
                if (-not $script:ParallaxWatch.IsRunning) { $script:ParallaxWatch.Start() }
                $script:ParallaxLastSec = $script:ParallaxWatch.Elapsed.TotalSeconds
                $script:ParallaxActive = $true
                [Windows.Media.CompositionTarget]::add_Rendering($script:RenderHandler)
            }
        } catch { }
    })
    $win.Add_MouseLeave({
        $script:ParallaxTargetX = 0.0; $script:ParallaxTargetY = 0.0
        if (-not $script:ParallaxActive -and $script:RenderHandler -and -not $script:HeroPaused -and $script:Page -eq 'home') {
            if (-not $script:ParallaxWatch.IsRunning) { $script:ParallaxWatch.Start() }
            $script:ParallaxLastSec = $script:ParallaxWatch.Elapsed.TotalSeconds
            $script:ParallaxActive = $true
            [Windows.Media.CompositionTarget]::add_Rendering($script:RenderHandler)
        }
    })
    Start-PlayShimmerLoop
    Set-BrandMotionRunning $true
    if ($ui.DragSide -and $ui.BrandLogoScale) {
        $ui.DragSide.Add_MouseEnter({
            if ($Snapshot) { return }
            try {
                $ui.BrandLogoScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.07 200 (New-CubicEase 'EaseOut')))
                $ui.BrandLogoScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.07 200 (New-CubicEase 'EaseOut')))
                Invoke-BrandSheenSweep
            } catch { }
        })
        $ui.DragSide.Add_MouseLeave({
            if ($Snapshot) { return }
            try {
                $ui.BrandLogoScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.0 240 (New-CubicEase 'EaseOut')))
                $ui.BrandLogoScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.0 240 (New-CubicEase 'EaseOut')))
            } catch { }
        })
    }
}

function Set-CinemaMode([bool]$on) {
    if ($Snapshot -or $script:Launching) { return }
    if ($on -eq $script:CinemaMode) { return }
    if ($on -and $script:Page -ne 'home') { Show-Page 'home' }
    $script:CinemaMode = $on
    try {
        if ($on) {
            if ($ui.UiLayer) {
                $ui.UiLayer.IsHitTestVisible = $false
                $ui.UiLayer.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 300 (New-CubicEase 'EaseOut')))
            }
            if ($ui.UiLayerScale) {
                $ui.UiLayerScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 0.965 320 (New-CubicEase 'EaseOut')))
                $ui.UiLayerScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 0.965 320 (New-CubicEase 'EaseOut')))
            }
            if ($ui.HeroScrim) { $ui.HeroScrim.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.22 360 (New-CubicEase 'EaseOut'))) }
            if ($ui.CinemaExitLayer) {
                $ui.CinemaExitLayer.Visibility = 'Visible'
                $ui.CinemaExitLayer.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.88 300 (New-CubicEase 'EaseOut') 0.0 120))
            }
        } else {
            if ($ui.CinemaExitLayer) {
                $fade = New-Anim 0.0 220 (New-CubicEase 'EaseOut')
                $fade.Add_Completed({ if (-not $script:CinemaMode -and $ui.CinemaExitLayer) { $ui.CinemaExitLayer.Visibility = 'Collapsed' } })
                $ui.CinemaExitLayer.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
            }
            if ($ui.HeroScrim) { $ui.HeroScrim.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 280 (New-CubicEase 'EaseOut'))) }
            if ($ui.UiLayer) {
                $ui.UiLayer.IsHitTestVisible = $true
                $ui.UiLayer.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 280 (New-CubicEase 'EaseOut')))
            }
            if ($ui.UiLayerScale) {
                $ui.UiLayerScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.0 320 (New-QuintEase 'EaseOut')))
                $ui.UiLayerScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.0 320 (New-QuintEase 'EaseOut')))
            }
        }
    } catch {
        if ($ui.UiLayer) { $ui.UiLayer.Opacity = if ($on) { 0.0 } else { 1.0 }; $ui.UiLayer.IsHitTestVisible = -not $on }
        if ($ui.CinemaExitLayer) { $ui.CinemaExitLayer.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }; $ui.CinemaExitLayer.Opacity = if ($on) { 0.88 } else { 0.0 } }
    }
}

function Get-GuidedTourSteps {
    @(
        [pscustomobject]@{ Page = 'home';     Icon = [string][char]0xE80F; TitleKey = 'tour.s1.title'; DescKey = 'tour.s1.desc'; TipKey = 'tour.s1.tip' },
        [pscustomobject]@{ Page = 'engines';  Icon = [string][char]0xE950; TitleKey = 'tour.s2.title'; DescKey = 'tour.s2.desc'; TipKey = 'tour.s2.tip' },
        [pscustomobject]@{ Page = 'workshop'; Icon = [string][char]0xE7B8; TitleKey = 'tour.s3.title'; DescKey = 'tour.s3.desc'; TipKey = 'tour.s3.tip' },
        [pscustomobject]@{ Page = 'settings'; Icon = [string][char]0xE713; TitleKey = 'tour.s4.title'; DescKey = 'tour.s4.desc'; TipKey = 'tour.s4.tip' },
        [pscustomobject]@{ Page = 'news';     Icon = [string][char]0xE789; TitleKey = 'tour.s5.title'; DescKey = 'tour.s5.desc'; TipKey = 'tour.s5.tip' },
        [pscustomobject]@{ Page = 'gallery';  Icon = [string][char]0xEB9F; TitleKey = 'tour.s6.title'; DescKey = 'tour.s6.desc'; TipKey = 'tour.s6.tip' },
        [pscustomobject]@{ Page = 'system';   Icon = [string][char]0xE7F8; TitleKey = 'tour.s7.title'; DescKey = 'tour.s7.desc'; TipKey = 'tour.s7.tip' }
    )
}

$script:TourActive = $false
$script:TourIndex = 0
$script:TourAutoTimer = $null

function Show-TourStep([int]$idx, [int]$dir = 1) {
    $steps = @(Get-GuidedTourSteps)
    if ($idx -lt 0) { $idx = 0 }
    if ($idx -ge $steps.Count) { Close-GuidedTour; return }
    $script:TourIndex = $idx
    $st = $steps[$idx]
    Show-Page $st.Page
    if ($ui.TourIcon) { $ui.TourIcon.Text = $st.Icon }
    if ($ui.TourStepBadge) { $ui.TourStepBadge.Text = T 'tour.badge' ($idx + 1) $steps.Count }
    if ($ui.TourTitle) { $ui.TourTitle.Text = T $st.TitleKey }
    if ($ui.TourDesc) { $ui.TourDesc.Text = T $st.DescKey }
    if ($ui.TourTip) { $ui.TourTip.Text = T $st.TipKey }
    if ($ui.TourPrev) { $ui.TourPrev.Visibility = if ($idx -gt 0) { 'Visible' } else { 'Collapsed' } }
    if ($ui.TourNext) { $ui.TourNext.Content = if ($idx -eq ($steps.Count - 1)) { T 'tour.done' } else { T 'tour.next' } }
    if ($ui.TourDots) {
        $ui.TourDots.Children.Clear()
        for ($i = 0; $i -lt $steps.Count; $i++) {
            $dot = New-Object Windows.Controls.Border
            $dot.Height = 6; $dot.CornerRadius = '3'; $dot.Margin = '0,0,6,0'; $dot.Cursor = [Windows.Input.Cursors]::Hand
            $dot.Width = if ($i -eq $idx) { 22 } else { 7 }
            $dot.Background = if ($i -eq $idx) { $win.FindResource('Accent') } elseif ($i -lt $idx) { Get-Brush '#AA34D399' } else { Get-Brush '#38FFFFFF' }
            $dot.Tag = $i
            $dot.Add_MouseLeftButtonUp({ param($s, $e) Invoke-Safe {
                $targetIdx = [int]$s.Tag
                $d = if ($targetIdx -ge $script:TourIndex) { 1 } else { -1 }
                Show-TourStep $targetIdx $d
            } })
            [void]$ui.TourDots.Children.Add($dot)
        }
    }
    if (-not $Snapshot -and $ui.TourBodyWrap -and $ui.TourBodySlide) {
        $ui.TourBodyWrap.Opacity = 1.0
        $ui.TourBodySlide.X = 0.0
        try {
            $fromX = if ($dir -ge 0) { 26.0 } else { -26.0 }
            $ui.TourBodyWrap.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 220 (New-CubicEase 'EaseOut') 0.0))
            $ui.TourBodySlide.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (New-Anim 0.0 260 (New-QuintEase 'EaseOut') $fromX))
        } catch {
            $ui.TourBodyWrap.Opacity = 1.0
            $ui.TourBodySlide.X = 0.0
        }
    }
}

function Start-GuidedTour([int]$startIndex = 0) {
    if (-not $ui.TourOverlay) { return }
    if ($script:CinemaMode) { Set-CinemaMode $false }
    # Guarantee IntroOverlay (higher XAML layer) can never cover TourOverlay even if fade callbacks were skipped.
    if ($ui.IntroOverlay) {
        try { $ui.IntroOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, $null) } catch { }
        $ui.IntroOverlay.Visibility = 'Collapsed'
        $ui.IntroOverlay.Opacity = 0.0
    }
    $script:IntroDone = $true
    $script:TourActive = $true
    $ui.TourOverlay.Visibility = 'Visible'
    $ui.TourOverlay.Opacity = 1.0
    if ($ui.TourCardY) { $ui.TourCardY.Y = 0.0 }
    Show-TourStep $startIndex 1
    if ($Snapshot) {
        $ui.TourOverlay.Opacity = 1.0
        if ($ui.TourCardY) { $ui.TourCardY.Y = 0.0 }
    } else {
        try {
            $ui.TourOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 240 (New-CubicEase 'EaseOut') 0.0))
            if ($ui.TourCardY) { $ui.TourCardY.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 300 (New-QuintEase 'EaseOut') 24.0)) }
        } catch {
            $ui.TourOverlay.Opacity = 1.0
            if ($ui.TourCardY) { $ui.TourCardY.Y = 0.0 }
        }
    }
}

function Close-GuidedTour([switch]$ReturnHome) {
    if (-not $script:TourActive) { return }
    $script:TourActive = $false
    if (-not $Snapshot) {
        $script:State.tourDone = $true
        Save-State
    }
    if ($ui.TourOverlay) {
        if ($Snapshot) {
            $ui.TourOverlay.Visibility = 'Collapsed'; $ui.TourOverlay.Opacity = 0.0
        } else {
            try {
                $fade = New-Anim 0.0 200 (New-CubicEase 'EaseOut') 1.0
                $fade.Add_Completed({ if (-not $script:TourActive -and $ui.TourOverlay) { $ui.TourOverlay.Visibility = 'Collapsed' } })
                $ui.TourOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
            } catch {
                $ui.TourOverlay.Visibility = 'Collapsed'; $ui.TourOverlay.Opacity = 0.0
            }
        }
    }
    if ($ReturnHome) { Show-Page 'home' }
}

function Dismiss-IntroOverlay {
    if ($script:IntroDone) { return }
    $script:IntroDone = $true
    if ($script:IntroTimer) { try { $script:IntroTimer.Stop() } catch { }; $script:IntroTimer = $null }
    try {
        if ($ui.IntroOverlay -and $ui.IntroOverlay.Visibility -eq 'Visible') {
            $fade = New-Anim 0.0 340 (New-CubicEase 'EaseOut') 1.0
            $fade.Add_Completed({ if ($ui.IntroOverlay) { $ui.IntroOverlay.Visibility = 'Collapsed' } })
            $ui.IntroOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
            if ($ui.IntroScale) {
                $ui.IntroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.07 340 (New-CubicEase 'EaseOut')))
                $ui.IntroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.07 340 (New-CubicEase 'EaseOut')))
            }
        }
        # Staggered 60 FPS Liquid Glass entrance cascade
        if ($ui.SidebarSlide) { $ui.SidebarSlide.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (New-Anim 0.0 420 (New-QuintEase 'EaseOut') -28.0 20)) }
        if ($ui.TopBarSlide) { $ui.TopBarSlide.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 380 (New-QuintEase 'EaseOut') -18.0 60)) }
        if ($ui.HeroTitleSlide) { $ui.HeroTitleSlide.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 420 (New-QuintEase 'EaseOut') 16.0 90)) }
        if ($ui.HeroTitleBlock) { $ui.HeroTitleBlock.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 360 (New-CubicEase 'EaseOut') 0.0 90)) }
        if ($ui.ScenePill) { $ui.ScenePill.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 360 (New-CubicEase 'EaseOut') 0.0 110)) }
        if ($ui.HeroDockSlide) { $ui.HeroDockSlide.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 440 (New-QuintEase 'EaseOut') 20.0 130)) }
        if ($ui.HeroPlayDock) { $ui.HeroPlayDock.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 380 (New-CubicEase 'EaseOut') 0.0 130)) }
        if ($ui.HeroCardsSlide) { $ui.HeroCardsSlide.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 460 (New-QuintEase 'EaseOut') 20.0 170)) }
        if ($ui.HeroCardsRow) { $ui.HeroCardsRow.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 380 (New-CubicEase 'EaseOut') 0.0 170)) }
    } catch {
        if ($ui.IntroOverlay) { $ui.IntroOverlay.Visibility = 'Collapsed'; $ui.IntroOverlay.Opacity = 0.0 }
        if ($ui.SidebarSlide) { $ui.SidebarSlide.X = 0.0 }
        if ($ui.TopBarSlide) { $ui.TopBarSlide.Y = 0.0 }
        if ($ui.HeroTitleBlock) { $ui.HeroTitleBlock.Opacity = 1.0 }
        if ($ui.ScenePill) { $ui.ScenePill.Opacity = 1.0 }
        if ($ui.HeroPlayDock) { $ui.HeroPlayDock.Opacity = 1.0 }
        if ($ui.HeroCardsRow) { $ui.HeroCardsRow.Opacity = 1.0 }
    }
    if (-not $Snapshot -and -not $script:State.tourDone -and -not $script:Running -and $ui.TourOverlay) {
        $tt = New-Object Windows.Threading.DispatcherTimer
        $tt.Interval = [TimeSpan]::FromMilliseconds(420)
        $tt.Add_Tick({
            Invoke-Safe {
                if ($script:TourAutoTimer) { try { $script:TourAutoTimer.Stop() } catch { }; $script:TourAutoTimer = $null }
                if (-not $script:State.tourDone -and -not $script:Running -and -not $script:Launching -and -not $script:TourActive) {
                    Start-GuidedTour 0
                }
            }
        })
        $script:TourAutoTimer = $tt
        $tt.Start()
    }
}

function Play-EntranceAnim {
    if ($Snapshot) {
        $script:IntroDone = $true
        if ($ui.IntroOverlay) { $ui.IntroOverlay.Visibility = 'Collapsed'; $ui.IntroOverlay.Opacity = 0.0 }
        return
    }
    try {
        $ui.Root.Opacity = 0.0
        $ui.RootScale.ScaleX = 0.975
        $ui.RootScale.ScaleY = 0.975
        $ui.Root.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 240 (New-CubicEase 'EaseOut') 0.0))
        $ui.RootScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.0 300 (New-QuintEase 'EaseOut') 0.975))
        $ui.RootScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.0 300 (New-QuintEase 'EaseOut') 0.975))

        if ($ui.IntroOverlay -and -not $script:IntroDone) {
            if ($ui.SidebarSlide) { $ui.SidebarSlide.X = -28.0 }
            if ($ui.TopBarSlide) { $ui.TopBarSlide.Y = -18.0 }
            if ($ui.HeroTitleBlock) { $ui.HeroTitleBlock.Opacity = 0.0 }
            if ($ui.ScenePill) { $ui.ScenePill.Opacity = 0.0 }
            if ($ui.HeroPlayDock) { $ui.HeroPlayDock.Opacity = 0.0 }
            if ($ui.HeroCardsRow) { $ui.HeroCardsRow.Opacity = 0.0 }
            $ui.IntroOverlay.Visibility = 'Visible'
            $ui.IntroOverlay.Opacity = 1.0
            if ($ui.IntroScale) {
                $back = New-Object Windows.Media.Animation.BackEase
                $back.EasingMode = [Windows.Media.Animation.EasingMode]::EaseOut
                $back.Amplitude = 0.24
                $ui.IntroScale.ScaleX = 0.82
                $ui.IntroScale.ScaleY = 0.82
                $ui.IntroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.0 480 $back 0.82))
                $ui.IntroScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.0 480 $back 0.82))
            }
            $it = New-Object Windows.Threading.DispatcherTimer
            $it.Interval = [TimeSpan]::FromMilliseconds(740)
            $it.Add_Tick({ Dismiss-IntroOverlay })
            $script:IntroTimer = $it
            $it.Start()
        } else {
            Dismiss-IntroOverlay
        }
    } catch {
        $ui.Root.Opacity = 1.0; $ui.RootScale.ScaleX = 1.0; $ui.RootScale.ScaleY = 1.0
        Dismiss-IntroOverlay
    }
}

function Stop-LaunchTimers {
    if ($script:LaunchTimer) { try { $script:LaunchTimer.Stop() } catch { }; $script:LaunchTimer = $null }
    if ($script:LaunchPhaseTimer) { try { $script:LaunchPhaseTimer.Stop() } catch { }; $script:LaunchPhaseTimer = $null }
}

function Cancel-LaunchPreview {
    if (-not $script:Launching -or $script:LaunchCancelling) { return }
    $script:LaunchCancelling = $true
    Stop-LaunchTimers
    try {
        $fade = New-Anim 0.0 240 (New-CubicEase 'EaseOut')
        $fade.Add_Completed({
            $ui.LaunchOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
            $ui.LaunchOverlay.Opacity = 0.0
            $ui.LaunchOverlay.Visibility = 'Collapsed'
            $script:Launching = $false
            $script:LaunchCancelling = $false
            if ($script:LaunchPlayer) { try { $script:LaunchPlayer.Stop() } catch { } }
            if ($script:MusicPlayer -and -not $script:HeroPaused -and -not [bool]$script:State.audioMuted -and (Get-AudioVolumePct) -gt 0) { try { $script:MusicPlayer.Play() } catch { } }
            Update-AudioButton
        })
        $ui.LaunchOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
    } catch {
        $ui.LaunchOverlay.Visibility = 'Collapsed'
        $script:Launching = $false
        $script:LaunchCancelling = $false
        Update-AudioButton
    }
}

function Start-LaunchSequence([switch]$Preview) {
    if ($script:Launching) { return }
    if (-not $Preview) {
        if ($script:Running) { return }
        $actEng = Get-ActiveEngineInfo
        $needLocalDarner = (-not $actEng -or $actEng.Id -eq 'darner-liquid')
        if (-not $script:GameExe -or ($needLocalDarner -and -not $script:DarnerExe) -or $script:Install) { Start-Game; return }
        if (@(Get-DarnerProcesses | Where-Object { $_.Kind -eq 'game' -and -not $_.LeftBehind }).Count) { Start-Game; return }
    }
    if ($Snapshot) {
        if (-not $Preview) { Start-Game }
        return
    }
    if ($script:CinemaMode) { Set-CinemaMode $false }
    if (-not $script:IntroDone) { Dismiss-IntroOverlay }
    $script:Launching = $true
    $script:LaunchCancelling = $false
    $script:LaunchIsPreview = [bool]$Preview
    Set-EqRunning $false
    try {
        if ($script:MusicPlayer) { $script:MusicPlayer.Pause() }
        $sfx = Join-Path (Get-ThemeDir) 'sfx-launch-drop.mp3'
        $volPct = Get-AudioVolumePct
        if ((Test-Path -LiteralPath $sfx -PathType Leaf) -and -not [bool]$script:State.audioMuted -and $volPct -gt 0) {
            if (-not $script:LaunchPlayer) { $script:LaunchPlayer = New-Object Windows.Media.MediaPlayer }
            $script:LaunchPlayer.Open((New-Object Uri $sfx))
            $script:LaunchPlayer.Volume = [math]::Min(1.0, ($volPct / 100.0) * 1.35)
            $script:LaunchPlayer.Position = [TimeSpan]::Zero
            $script:LaunchPlayer.Play()
        }
    } catch { }

    $ui.LaunchProfile.Text = if ($ui.HeroSummary) { $ui.HeroSummary.Text } else { '' }
    $ui.LaunchStatus.Text = T 'launch.step_init'
    # Detach any previous WPF HoldEnd animation clocks before resetting local start values.
    try {
        $ui.LaunchOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
        $ui.LaunchBarFill.BeginAnimation([Windows.FrameworkElement]::WidthProperty, $null)
        $ui.LaunchCrestScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null)
        $ui.LaunchCrestScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        $ui.LaunchTextY.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $null)
        $ui.LaunchTextBlock.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
        $ui.LaunchRing1Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null)
        $ui.LaunchRing1Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        $ui.LaunchRing1.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
        $ui.LaunchRing2Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null)
        $ui.LaunchRing2Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        $ui.LaunchRing2.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
        if ($ui.LaunchRing3) {
            $ui.LaunchRing3Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null)
            $ui.LaunchRing3Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $null)
            $ui.LaunchRing3.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
        }
        if ($ui.LaunchCrestShimmer) {
            $ui.LaunchCrestShimmer.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
            $ui.LaunchCrestShimmerX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $null)
        }
    } catch { }
    $ui.LaunchOverlay.Visibility = 'Visible'
    $ui.LaunchOverlay.Opacity = 0.0
    $ui.LaunchBarFill.Width = 0
    $ui.LaunchCrestScale.ScaleX = 0.62; $ui.LaunchCrestScale.ScaleY = 0.62
    $ui.LaunchTextY.Y = 16; $ui.LaunchTextBlock.Opacity = 0.0
    $ui.LaunchRing1Scale.ScaleX = 0.55; $ui.LaunchRing1Scale.ScaleY = 0.55; $ui.LaunchRing1.Opacity = 0.0
    $ui.LaunchRing2Scale.ScaleX = 0.55; $ui.LaunchRing2Scale.ScaleY = 0.55; $ui.LaunchRing2.Opacity = 0.0
    if ($ui.LaunchRing3) { $ui.LaunchRing3Scale.ScaleX = 0.55; $ui.LaunchRing3Scale.ScaleY = 0.55; $ui.LaunchRing3.Opacity = 0.0 }
    if ($ui.LaunchCrestShimmer) { $ui.LaunchCrestShimmer.Opacity = 0.0; $ui.LaunchCrestShimmerX.X = 0.0 }

    try {
        $back = New-Object Windows.Media.Animation.BackEase
        $back.EasingMode = [Windows.Media.Animation.EasingMode]::EaseOut
        $back.Amplitude = 0.35
        $ui.LaunchOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 240 (New-CubicEase 'EaseOut') 0.0))
        $ui.LaunchCrestScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 1.0 520 $back 0.62 40))
        $ui.LaunchCrestScale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 1.0 520 $back 0.62 40))
        $ui.LaunchRing1Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 2.75 950 (New-QuintEase 'EaseOut') 0.55))
        $ui.LaunchRing1Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 2.75 950 (New-QuintEase 'EaseOut') 0.55))
        $ui.LaunchRing1.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 950 (New-CubicEase 'EaseOut') 0.85))
        $ui.LaunchRing2Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 2.40 1050 (New-QuintEase 'EaseOut') 0.55 170))
        $ui.LaunchRing2Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 2.40 1050 (New-QuintEase 'EaseOut') 0.55 170))
        $ui.LaunchRing2.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 1050 (New-CubicEase 'EaseOut') 0.72 170))
        if ($ui.LaunchRing3) {
            $ui.LaunchRing3Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Anim 2.10 1120 (New-QuintEase 'EaseOut') 0.55 340))
            $ui.LaunchRing3Scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (New-Anim 2.10 1120 (New-QuintEase 'EaseOut') 0.55 340))
            $ui.LaunchRing3.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 1120 (New-CubicEase 'EaseOut') 0.65 340))
        }
        if ($ui.LaunchCrestShimmer) {
            $ui.LaunchCrestShimmerX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (New-Anim 240.0 740 (New-CubicEase 'EaseInOut') 0.0 280))
            $ui.LaunchCrestShimmer.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-PulseOpacityAnim 0.92 280 350 680 1020))
        }
        $ui.LaunchTextY.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 420 (New-QuintEase 'EaseOut') 16.0 160))
        $ui.LaunchTextBlock.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 360 (New-CubicEase 'EaseOut') 0.0 160))
        $ui.LaunchBarFill.BeginAnimation([Windows.FrameworkElement]::WidthProperty, (New-Anim 308.0 1980 (New-CubicEase 'EaseInOut') 0.0 160))
    } catch { }

    $script:LaunchPhaseStep = 0
    $pt = New-Object Windows.Threading.DispatcherTimer
    $pt.Interval = [TimeSpan]::FromMilliseconds(700)
    $pt.Add_Tick({
        $script:LaunchPhaseStep++
        if ($script:LaunchPhaseStep -eq 1) {
            $ui.LaunchStatus.Text = T 'launch.step_profile'
        } elseif ($script:LaunchPhaseStep -eq 2) {
            $ui.LaunchStatus.Text = if ($script:LaunchIsPreview) { T 'launch.preview' } else { T 'launch.step_go' }
            if ($script:LaunchPhaseTimer) { $script:LaunchPhaseTimer.Stop() }
        }
    })
    $script:LaunchPhaseTimer = $pt
    $pt.Start()

    $lt = New-Object Windows.Threading.DispatcherTimer
    $lt.Interval = [TimeSpan]::FromMilliseconds($(if ($script:LaunchIsPreview) { 2450 } else { 2150 }))
    $lt.Add_Tick({
        Stop-LaunchTimers
        if ($script:LaunchIsPreview) {
            Cancel-LaunchPreview
        } else {
            if ($script:LaunchPlayer) { try { $script:LaunchPlayer.Stop() } catch { } }
            try { $ui.LaunchOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, $null) } catch { }
            $ui.LaunchOverlay.Visibility = 'Collapsed'
            $ui.LaunchOverlay.Opacity = 0.0
            $script:Launching = $false
            Invoke-Safe { Start-Game }
            if (-not $script:Running -and -not $script:HeroPaused) {
                if ($script:MusicPlayer -and -not [bool]$script:State.audioMuted -and (Get-AudioVolumePct) -gt 0) { try { $script:MusicPlayer.Play() } catch { } }
                Update-AudioButton
            }
        }
    })
    $script:LaunchTimer = $lt
    $lt.Start()
}

function Start-HeroMedia {
    $ui.HeroVideo.Add_MediaEnded({
        if (-not $script:HeroPaused -and $ui.HeroVideo.Visibility -eq 'Visible') {
            $nextPos = [TimeSpan]::Zero
            if ($script:SceneIndex -eq 0 -and $script:ThemeScenes.Count -gt 1 -and $script:ThemeScenes[0].Name -eq 'bg-00-auto-reel') {
                $phaseSec = Get-MusicReelPhaseSec
                $cycleDur = ($script:ThemeScenes.Count - 1) * $script:ReelStepSec
                if ($phaseSec -ge 0.40 -and $phaseSec -le ($cycleDur - 0.40)) {
                    $nextPos = [TimeSpan]::FromSeconds($phaseSec)
                }
            }
            $ui.HeroVideo.Position = $nextPos
            $ui.HeroVideo.Play()
        }
    })
    $ui.HeroVideo.Add_MediaFailed({
        try { $ui.HeroVideo.Visibility = 'Collapsed' } catch { }
        Start-HeroKenBurns
    })
    $dir = Get-ThemeDir
    $pendingReel = Join-Path $dir 'bg-00-auto-reel.mp4.pending'
    if (Test-Path -LiteralPath $pendingReel -PathType Leaf) {
        try { Move-Item -LiteralPath $pendingReel -Destination (Join-Path $dir 'bg-00-auto-reel.mp4') -Force } catch { }
    }
    $cardArt = Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'card-*' -and $_.Extension.ToLowerInvariant() -in '.jpg', '.jpeg', '.png' } | Select-Object -First 1
    if ($cardArt) { $ui.GameCardArt.Source = Load-Bitmap $cardArt.FullName }
    $script:ThemeScenes = @(Get-ThemeScenes)
    $script:ScenePosters = @{}
    $savedIdx = if ($null -ne $script:State.themeScene) { [int]$script:State.themeScene } else { 0 }
    if ($script:ThemeScenes.Count) {
        $nSc = $script:ThemeScenes.Count
        $curIdx = (($savedIdx % $nSc) + $nSc) % $nSc
        # Lazy poster load: decode only active scene (and reel start frame) before showing window.
        foreach ($pi in @($curIdx, $(if ($curIdx -eq 0 -and $nSc -gt 1) { 1 } else { -1 }))) {
            if ($pi -ge 0 -and $pi -lt $nSc -and -not $script:ScenePosters.ContainsKey($pi)) {
                $bmp = Load-Bitmap $script:ThemeScenes[$pi].Poster
                if ($bmp) { $script:ScenePosters[$pi] = $bmp }
            }
        }
    }
    if ($script:ThemeScenes.Count -and -not $ui.GameCardArt.Source) {
        $artIdx = if ($script:ScenePosters.ContainsKey(0)) { 0 } elseif ($script:ScenePosters.ContainsKey(1)) { 1 } else { 0 }
        $ui.GameCardArt.Source = if ($script:ScenePosters.ContainsKey($artIdx)) { $script:ScenePosters[$artIdx] } else { Load-Bitmap $script:ThemeScenes[0].Poster }
    }
    Set-HeroScene $savedIdx
    Start-HeroAudio
    Init-LiquidPhysics
}

function Set-PlayAuraRunning([bool]$on) {
    if (-not $ui.PlayAura) { return }
    if ($Snapshot -or -not $on) {
        try { $ui.PlayAura.BeginAnimation([Windows.UIElement]::OpacityProperty, $null) } catch { }
        $ui.PlayAura.Opacity = if ($on) { 0.34 } else { 0.14 }
        return
    }
    try {
        $a = New-Object Windows.Media.Animation.DoubleAnimation
        $a.From = 0.18; $a.To = 0.56
        $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(2400))
        $a.AutoReverse = $true
        $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $ease = New-Object Windows.Media.Animation.SineEase
        $ease.EasingMode = [Windows.Media.Animation.EasingMode]::EaseInOut
        $a.EasingFunction = $ease
        [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($a, 30)
        $ui.PlayAura.BeginAnimation([Windows.UIElement]::OpacityProperty, $a)
    } catch { $ui.PlayAura.Opacity = 0.30 }
}

$script:VisualsIdle = $false
function Set-VisualsIdle([bool]$idle) {
    if ($Snapshot -or $script:VisualsIdle -eq $idle) { return }
    $script:VisualsIdle = $idle
    if ($idle) {
        try { if ($ui.HeroVideo.Visibility -eq 'Visible') { $ui.HeroVideo.Pause() } } catch { }
        if ($script:GifTimer) { try { $script:GifTimer.Stop() } catch { } }
        Stop-ReelSyncTimer
        if ($script:ParallaxActive -and $script:RenderHandler) {
            $script:ParallaxActive = $false
            try { [Windows.Media.CompositionTarget]::remove_Rendering($script:RenderHandler) } catch { }
        }
        if ($script:ShimmerTimer) { try { $script:ShimmerTimer.Stop() } catch { } }
        Stop-HeroKenBurns
        Set-PlayAuraRunning $false
        Set-BrandMotionRunning $false
    } elseif (-not $script:HeroPaused -and -not $script:Running) {
        if ($script:ThemeScenes.Count) {
            $sc = $script:ThemeScenes[$script:SceneIndex]
            if ($sc.Kind -eq 'video' -and $ui.HeroVideo.Visibility -eq 'Visible') { try { $ui.HeroVideo.Play() } catch { } }
            elseif ($sc.Kind -eq 'gif' -and $script:GifTimer) { try { $script:GifTimer.Start() } catch { } }
            elseif ($sc.Kind -eq 'image' -or $ui.HeroVideo.Visibility -ne 'Visible') { Start-HeroKenBurns }
            if ($script:SceneIndex -eq 0 -and $sc.Name -eq 'bg-00-auto-reel') { Start-ReelSyncTimer }
        }
        if ($script:ShimmerTimer) { try { $script:ShimmerTimer.Start() } catch { } }
        Set-PlayAuraRunning ([bool]($script:GameExe -and $script:DarnerExe))
        Set-BrandMotionRunning $true
    }
}

function Set-HeroPaused([bool]$paused) {
    $script:HeroPaused = $paused
    if ($paused) {
        try { if ($ui.HeroVideo.Visibility -eq 'Visible') { $ui.HeroVideo.Pause() } } catch { }
        if ($script:GifTimer) { try { $script:GifTimer.Stop() } catch { } }
        Stop-ReelSyncTimer
        if ($script:ParallaxActive -and $script:RenderHandler) {
            $script:ParallaxActive = $false
            try { [Windows.Media.CompositionTarget]::remove_Rendering($script:RenderHandler) } catch { }
        }
        if ($script:ShimmerTimer) { try { $script:ShimmerTimer.Stop() } catch { } }
        Stop-HeroKenBurns
        Set-PlayAuraRunning $false
        Set-BrandMotionRunning $false
        if ($script:MusicPlayer) { try { $script:MusicPlayer.Pause() } catch { } }
        Set-EqRunning $false
    } else {
        $script:VisualsIdle = $false
        if ($script:ThemeScenes.Count) {
            $sc = $script:ThemeScenes[$script:SceneIndex]
            if ($sc.Kind -eq 'video' -and $ui.HeroVideo.Visibility -eq 'Visible') { try { $ui.HeroVideo.Play() } catch { } }
            elseif ($sc.Kind -eq 'gif' -and $script:GifTimer) { try { $script:GifTimer.Start() } catch { } }
            elseif ($sc.Kind -eq 'image' -or $ui.HeroVideo.Visibility -ne 'Visible') { Start-HeroKenBurns }
            if ($script:SceneIndex -eq 0 -and $sc.Name -eq 'bg-00-auto-reel') { Start-ReelSyncTimer }
        }
        if ($script:ShimmerTimer) { try { $script:ShimmerTimer.Start() } catch { } }
        Set-PlayAuraRunning ([bool]($script:GameExe -and $script:DarnerExe -and -not $script:Running))
        Set-BrandMotionRunning $true
        if ($script:MusicPlayer -and -not [bool]$script:State.audioMuted -and (Get-AudioVolumePct) -gt 0) { try { $script:MusicPlayer.Play() } catch { } }
        Update-AudioButton
    }
}

function Stop-HeroMedia {
    $script:HeroPaused = $true
    $script:LaunchCancelling = $false
    Stop-GifLoop
    Stop-HeroKenBurns
    Stop-ReelSyncTimer
    Stop-LaunchTimers
    Set-BrandMotionRunning $false
    if ($script:IntroTimer) { try { $script:IntroTimer.Stop() } catch { }; $script:IntroTimer = $null }
    if ($script:ParallaxActive -and $script:RenderHandler) {
        $script:ParallaxActive = $false
        try { [Windows.Media.CompositionTarget]::remove_Rendering($script:RenderHandler) } catch { }
    }
    if ($script:ShimmerTimer) { try { $script:ShimmerTimer.Stop() } catch { } }
    try { $ui.HeroVideo.Stop(); $ui.HeroVideo.Close() } catch { }
    if ($script:MusicPlayer) { try { $script:MusicPlayer.Stop(); $script:MusicPlayer.Close() } catch { }; $script:MusicPlayer = $null }
    if ($script:LaunchPlayer) { try { $script:LaunchPlayer.Stop(); $script:LaunchPlayer.Close() } catch { }; $script:LaunchPlayer = $null }
}

# ---------------------------------------------------------------------------------------------------------------
# Pages
# ---------------------------------------------------------------------------------------------------------------
$script:Pages = [ordered]@{ home = 'PageHome'; auto = 'PageAuto'; settings = 'PageSettings'; workshop = 'PageWorkshop'; engines = 'PageEngines'; news = 'PageNews'; gallery = 'PageGallery'; stats = 'PageStats'; system = 'PageSystem' }
$script:NavFor = @{ home = 'NavHome'; auto = 'NavAuto'; settings = 'NavSettings'; workshop = 'NavWorkshop'; engines = 'NavEngines'; news = 'NavNews'; gallery = 'NavGallery'; stats = 'NavStats'; system = 'NavSystem' }
$script:TabFor = @{ home = 'TabHome'; workshop = 'TabWorkshop'; engines = 'TabEngines'; settings = 'TabSettings'; gallery = 'TabGallery'; news = 'TabNews' }
$script:Switching = $false
$script:Building = $false
$script:Page = 'home'
$script:Running = $null
$script:IsFullscreen = $false
$script:SkipCardStagger = $false
$script:PlaytimeCache = $null
$script:SaveProgressCache = $null

function Invoke-CardStagger($panel, [int]$maxCards = 8) {
    if ($Snapshot -or $script:SkipCardStagger -or -not $panel) { return }
    $count = [math]::Min($maxCards, $panel.Children.Count)
    if ($count -le 0) { return }
    $ease = New-CubicEase 'EaseOut'
    for ($ci = 0; $ci -lt $count; $ci++) {
        $el = $panel.Children[$ci]
        if (-not ($el -is [Windows.UIElement])) { continue }
        try {
            $tt = New-Object Windows.Media.TranslateTransform 0, 10
            $el.RenderTransform = $tt
            $el.Opacity = 0.0
            $delay = [TimeSpan]::FromMilliseconds($ci * 24)
            $ao = New-Anim 1.0 190 $ease 0.0
            $ao.BeginTime = $delay
            $ay = New-Anim 0.0 210 $ease 10.0
            $ay.BeginTime = $delay
            $el.BeginAnimation([Windows.UIElement]::OpacityProperty, $ao)
            $tt.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $ay)
        } catch { $el.Opacity = 1.0 }
    }
}

function Move-TabIndicator([string]$page, [switch]$Instant) {
    if (-not $ui.TabActivePill -or -not $ui.TopTabsGrid -or -not $ui.TabPillX) { return }
    $tabEl = if ($page -and $script:TabFor.ContainsKey($page)) { $ui[$script:TabFor[$page]] } else { $null }
    if (-not $tabEl) {
        if ($Instant -or $Snapshot) {
            $ui.TabActivePill.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
            $ui.TabActivePill.Opacity = 0.0
        } else {
            try { $ui.TabActivePill.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 0.0 150 (New-CubicEase 'EaseOut'))) } catch { $ui.TabActivePill.Opacity = 0.0 }
        }
        return
    }
    if ($tabEl.ActualWidth -le 0) {
        $pCopy = $page
        try { [void]$win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, [Action]{ Move-TabIndicator $pCopy -Instant }.GetNewClosure()) } catch { }
        return
    }
    try {
        $pt = $tabEl.TransformToAncestor($ui.TopTabsGrid).Transform((New-Object Windows.Point(0, 0)))
        $tx = [double]$pt.X
        $tw = [double]$tabEl.ActualWidth
        if ($Instant -or $Snapshot -or $ui.TabActivePill.Opacity -lt 0.1 -or $ui.TabActivePill.Width -le 1) {
            $ui.TabPillX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $null)
            $ui.TabActivePill.BeginAnimation([Windows.FrameworkElement]::WidthProperty, $null)
            $ui.TabActivePill.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
            $ui.TabPillX.X = $tx
            $ui.TabActivePill.Width = $tw
            $ui.TabActivePill.Opacity = 1.0
        } else {
            $ease = New-CubicEase 'EaseOut'
            $ui.TabPillX.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (New-Anim $tx 200 $ease))
            $ui.TabActivePill.BeginAnimation([Windows.FrameworkElement]::WidthProperty, (New-Anim $tw 200 $ease))
            $ui.TabActivePill.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 150 $ease))
        }
    } catch { }
}

function Set-WindowFullscreen([bool]$full, [switch]$Save) {
    if ($Snapshot) { return }
    $script:IsFullscreen = $full
    $wa = [Windows.SystemParameters]::WorkArea
    $w = if ($full) { Get-FullscreenCanvasWidth $wa.Width $wa.Height } else { 1180 }
    if ($ui.Root) { $ui.Root.Width = $w; $ui.Root.Height = 720 }
    if ($ui.RootClip) { $ui.RootClip.Rect = New-Object Windows.Rect(0, 0, $w, 720) }
    if ($ui.Hero) { $ui.Hero.Width = $w; $ui.Hero.Height = 720 }
    foreach ($b in @($ui.SidebarBlur, $ui.SidebarBlurB)) { if ($b) { $b.Width = $w } }
    foreach ($b in @($ui.CardRunBlur, $ui.CardRunBlurB)) { if ($b) { $b.Width = $w; [Windows.Controls.Canvas]::SetLeft($b, -($w - 444)) } }
    foreach ($b in @($ui.CardFgBlur, $ui.CardFgBlurB)) { if ($b) { $b.Width = $w; [Windows.Controls.Canvas]::SetLeft($b, -($w - 228)) } }
    if ($full) {
        $win.Left = $wa.Left; $win.Top = $wa.Top
        $win.Width = $wa.Width; $win.Height = $wa.Height
    } else {
        $fit = [math]::Min(1.0, [math]::Min(($wa.Width - 40) / 1180, ($wa.Height - 40) / 720))
        $win.Width = 1180 * $fit; $win.Height = 720 * $fit
        $win.Left = $wa.Left + (($wa.Width - $win.Width) / 2.0)
        $win.Top = $wa.Top + (($wa.Height - $win.Height) / 2.0)
    }
    if ($ui.TopFullscreen) {
        $ui.TopFullscreen.Content = if ($full) { [string][char]0xE923 } else { [string][char]0xE922 }
        $ui.TopFullscreen.ToolTip = if ($full) { T 'top.windowed' } else { T 'top.fullscreen' }
    }
    if ($Save) { $script:State.fullscreen = $full; Save-State }
    $curPage = $script:Page
    try { [void]$win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, [Action]{ Move-TabIndicator $curPage -Instant }.GetNewClosure()) } catch { }
}

function Show-Page([string]$page) {
    if ($script:Switching -or -not $page) { return }
    $script:Switching = $true
    try {
        foreach ($k in $script:Pages.Keys) { $ui[$script:Pages[$k]].Visibility = if ($k -eq $page) { 'Visible' } else { 'Collapsed' } }
        $ui[$script:NavFor[$page]].IsChecked = $true
        foreach ($k in $script:TabFor.Keys) { $ui[$script:TabFor[$k]].IsChecked = ($k -eq $page) }
        Move-TabIndicator $page
        $targetVeil = if ($page -eq 'home') { 0.0 } else { 1.0 }
        $pgEl = $ui[$script:Pages[$page]]
        $pgTr = if ($pgEl.RenderTransform -is [Windows.Media.TranslateTransform]) { $pgEl.RenderTransform } else { $null }
        if ($Snapshot) {
            $ui.PageGlassVeil.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
            $ui.PageGlassVeil.Opacity = $targetVeil
            $pgEl.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
            $pgEl.Opacity = 1.0
            if ($pgTr) { $pgTr.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $null); $pgTr.Y = 0.0 }
        } else {
            try {
                $ui.PageGlassVeil.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim $targetVeil 280 (New-CubicEase 'EaseOut')))
                $pgEl.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Anim 1.0 220 (New-CubicEase 'EaseOut') 0.0))
                if ($pgTr) { $pgTr.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Anim 0.0 260 (New-QuintEase 'EaseOut') 14.0)) }
            } catch {
                $ui.PageGlassVeil.Opacity = $targetVeil
                $pgEl.Opacity = 1.0
                if ($pgTr) { $pgTr.Y = 0.0 }
            }
        }
        $script:Page = $page
        if ($page -eq 'stats') { Update-Stats }
        elseif ($page -eq 'workshop') { Update-Workshop }
        elseif ($page -eq 'engines') { Update-Engines }
        elseif ($page -eq 'news') {
            $script:State.newsSeenAt = [DateTimeOffset]::UtcNow.ToString('o')
            Save-State
            Update-News
            Sync-EcosystemNotifications
        } elseif ($page -eq 'gallery') {
            Update-Gallery
        } elseif ($page -eq 'system') {
            Update-SaveSlots
            Update-DiscordUi
        }
    } finally { $script:Switching = $false }
}

function Update-Side {
    $ready = [bool]$script:GameExe
    $ui.GameState.Text = if ($ready) { T 'side.game_ready' } else { T 'side.game_missing' }
    $c = Get-Brush $(if ($ready) { '#34D399' } else { '#FBBF24' })
    $ui.GameState.Foreground = $c
    if ($ui.GameDot) { $ui.GameDot.Fill = $c }
    if ($ui.SideMetaText) {
        $runCount = @(Get-RunLogs).Count
        $modeTag = if ($script:State.auto) { T 'home.mode_auto' } else { T 'home.mode_manual' }
        $ui.SideMetaText.Text = (T 'home.sessions_count' $runCount) + '  |  ' + $modeTag
    }
    if (Test-StreamerMode) {
        $ui.UserName.Text = 'VICE HUB'
        $ui.UserInitials.Text = 'VH'
    } else {
        $name = [Environment]::UserName
        $ui.UserName.Text = $name
        $ui.UserInitials.Text = ($name.Substring(0, [math]::Min(2, $name.Length))).ToUpperInvariant()
    }
    $ui.UserTier.Text = T 'side.tier' $script:Pc.Tier $script:Pc.Gpu.Name
    Update-StreamerUi
    $todo = @(Get-Todo $script:Pc)
    $ui.BellDot.Visibility = if ($script:UpdateAvailable -or @($todo | Where-Object { $_.Level -eq 'fix' }).Count) { 'Visible' } else { 'Collapsed' }
}

function Update-Home {
    $plan = $script:Plan
    $p = $plan.Profile
    $ui.PlayText.Text = if ($script:Running) { T 'play.running' } else { T 'play.play' }
    $ui.PlayGlyph.Text = if ($script:Running) { [string][char]0xE916 } else { [string][char]0xE768 }
    $ui.PlayButton.IsEnabled = -not $script:Running
    $console = if ($p.console -eq 'series-s') { 'Series S' } else { 'Series X' }
    if ($ui.HeroSummary) {
        $tags = @($console)
        if ($p.console -eq 'series-x') { $tags += (T "res.$($p.res)") }
        if ($p.dlss -ne 'off') { $tags += ('DLSS ' + (T "dlss.$($p.dlss)")) }
        if ($p.fg -ge 2) { $tags += "FG $($p.fg)X" }
        if ($p.rt -ne 'off') { $tags += ('RT ' + (T "rt.$($p.rt)")) }
        $ui.HeroSummary.Text = $tags -join '  |  '
    }
    if ($ui.HeroEngineText) {
        $actInfo = Get-ActiveEngineInfo
        $ui.HeroEngineText.Text = if ($actInfo) { $actInfo.ShortName } else { 'Darner Liquid' }
        if ($ui.HeroEnginePill) {
            $ui.HeroEnginePill.ToolTip = if ($actInfo -and $actInfo.Id -ne 'darner-liquid') { T 'home.engine_tip_ext' $actInfo.ShortName } else { T 'home.engine_tip' }
        }
    }
    $parts = @()
    if ($script:GameSizeGB) { $parts += T 'home.info_size' $script:GameSizeGB }
    if ($script:Pc.Disk) { $parts += T 'home.info_free' $script:Pc.Disk.FreeGB }
    if ($script:GameExe) {
        $uiGameDir = if (Test-StreamerMode) { T 'streamer.game_dir' } else { Split-Path $script:GameExe -Parent }
        $parts += $uiGameDir
    } else { $parts += T 'home.info_nogame' }
    $ui.HomeInfo.Text = [string]::Join('   |   ', $parts)
    # Steam-style Playtime, Save Completion % & Last Session Strip (cached for instant UI refreshes)
    if ($ui.HeroPlaytime) {
        $runLogs = @(Get-RunLogs)
        $ptKey = "$($runLogs.Count)|" + $(if ($runLogs.Count) { "$($runLogs[0].Name)|$($runLogs[0].Length)" } else { '' })
        if (-not $script:PlaytimeCache -or $script:PlaytimeCache.Key -ne $ptKey) {
            $script:PlaytimeCache = @{ Key = $ptKey; Sec = (Get-TotalPlaytimeSeconds $runLogs) }
        }
        $totSec = [double]$script:PlaytimeCache.Sec
        $ui.HeroPlaytime.Text = if ($totSec -lt 60) { T 'home.playtime_zero' } elseif ($totSec -lt 3600) { T 'home.playtime_m' ([int][math]::Round($totSec / 60)) } else { T 'home.playtime_h' ($totSec / 3600.0) }
    }
    if ($ui.HeroSavePct) {
        $dPath = (Get-DataDir).Path
        $nowUtc = [DateTime]::UtcNow
        if (-not $script:SaveProgressCache -or $script:SaveProgressCache.Path -ne $dPath -or ($nowUtc - $script:SaveProgressCache.At).TotalSeconds -gt 20) {
            $script:SaveProgressCache = @{ Path = $dPath; At = $nowUtc; Data = (Read-SaveProgress $dPath) }
        }
        $sp = $script:SaveProgressCache.Data
        if ($sp.Found) {
            $ui.HeroSavePct.Text = T 'home.save_pct' $sp.Percent
            if ($ui.HeroSaveLink) { $ui.HeroSaveLink.ToolTip = T 'home.save_mission_tip' $sp.Name }
            if ($ui.HeroSaveBarRow) { $ui.HeroSaveBarRow.Visibility = 'Visible' }
            if ($ui.HeroSaveBarFill) { $ui.HeroSaveBarFill.Width = [math]::Max(4.0, [math]::Min(126.0, 126.0 * ($sp.Percent / 100.0))) }
            if ($ui.HeroSaveMission) { $ui.HeroSaveMission.Text = $sp.Name }
        } else {
            $ui.HeroSavePct.Text = T 'home.save_none'
            if ($ui.HeroSaveLink) { $ui.HeroSaveLink.ToolTip = $null }
            if ($ui.HeroSaveBarRow) { $ui.HeroSaveBarRow.Visibility = 'Collapsed' }
        }
    }
    if ($ui.HeroLastBrief) {
        $lRun = $script:State.lastRun
        $lA = $script:LastAnalysis
        $lEnded = if ($lA) { $lA.Ended } elseif ($lRun -is [hashtable] -and $lRun.ended) { [string]$lRun.ended } else { '' }
        $lSec = if ($lA) { [double]$lA.Seconds } elseif ($lRun -is [hashtable] -and $null -ne $lRun.seconds) { [double]$lRun.seconds } else { 0.0 }
        $lFps = if ($lA -and $lA.World.Samples) { $lA.World.Fps } elseif ($lRun -is [hashtable] -and $null -ne $lRun.fps) { [double]$lRun.fps } else { $null }
        if ($lEnded -eq 'crashed') {
            $ui.HeroLastBrief.Text = T 'home.last_compact_crash' ([math]::Max(1, [math]::Round($lSec / 60.0)))
            if ($ui.HeroLastDot) { $ui.HeroLastDot.Fill = Get-Brush '#FB7185' }
        } elseif ($null -ne $lFps) {
            $ui.HeroLastBrief.Text = T 'home.last_compact' $lFps ([math]::Max(1, [math]::Round($lSec / 60.0)))
            if ($ui.HeroLastDot) { $ui.HeroLastDot.Fill = Get-Brush '#34D399' }
        } else {
            $ui.HeroLastBrief.Text = T 'home.last_compact_none'
            if ($ui.HeroLastDot) { $ui.HeroLastDot.Fill = Get-Brush '#94A3B8' }
        }
    }
    if ($ui.OnboardingBar) {
        $gOk = ($script:GameExe -and (Test-GameRpfPack $script:GameExe).Ok)
        $eOk = [bool]$script:DarnerExe
        if ($gOk -and $eOk) {
            $ui.OnboardingBar.Visibility = 'Collapsed'
        } else {
            $ui.OnboardingBar.Visibility = 'Visible'
            $ui.OnboardStep1.Content = if ($gOk) { T 'home.step1_ok' } else { T 'home.step1_todo' }
            $ui.OnboardStep1.Foreground = Get-Brush $(if ($gOk) { '#6EE7B7' } else { '#FFFFFF' })
            $ui.OnboardStep2.Content = if ($eOk) { T 'home.step2_ok' } else { T 'home.step2_todo' }
            $ui.OnboardStep2.Foreground = Get-Brush $(if ($eOk) { '#6EE7B7' } else { '#FFFFFF' })
        }
    }
    if ($ui.CrashBanner) {
        $diag = Get-CrashDiagnosis $script:LastAnalysis $modsHome
        if ($diag.Crashed -and -not $script:Running) {
            $ui.CrashBannerText.Text = T $diag.Key
            $ui.CrashBanner.Visibility = 'Visible'
        } else {
            $ui.CrashBanner.Visibility = 'Collapsed'
        }
    }
    Set-PlayAuraRunning ([bool]($script:GameExe -and $script:DarnerExe -and -not $script:Running -and -not $script:HeroPaused -and -not $script:VisualsIdle))
    if (-not $script:Running -and -not $script:StatusHeld) {
        $lastCrashed = [bool]($script:LastAnalysis -and $script:LastAnalysis.Ended -eq 'crashed')
        $ui.HomeStatus.Text = if (-not $script:GameExe) { T 'home.status_nogame' } elseif (-not $script:DarnerExe) { Get-NoDarnerText } elseif ($lastCrashed) { T 'home.status_crashed' } elseif ($script:State.auto) { T 'home.status_auto' } else { T 'home.status_manual' }
    }
    $ui.FgBig.Text = if ($p.fg -ge 2) { T 'home.fg_on' $p.fg } else { T 'home.fg_off' }
    $on = @($plan.Packs | Where-Object On).Count
    $ui.FgSub.Text = T 'home.fg_sub' $console (T "dlss.$($p.dlss)") $on $plan.Packs.Count
    $last = $script:State.lastRun
    $a = $script:LastAnalysis
    if ($last -is [hashtable] -and $null -ne $last.fps) {
        $ui.RunBig.Text = T 'home.run_fps' ([double]$last.fps)
        $ui.RunSub.Text = if ($null -ne $last.fpsFg -and [double]$last.fpsFg -gt [double]$last.fps) { T 'home.run_sub_fg' ([double]$last.seconds / 60) ([double]$last.fpsFg) } else { T 'home.run_sub' ([double]$last.seconds / 60) $WorldDraws }
    } elseif ($a -and $a.World.Samples) {
        $ui.RunBig.Text = T 'home.run_fps' $a.World.Fps
        $ui.RunSub.Text = if ($null -ne $a.World.FpsFg -and $a.World.FpsFg -gt $a.World.Fps) { T 'home.run_sub_fg' ($a.Seconds / 60) $a.World.FpsFg } else { T 'home.run_sub' ($a.Seconds / 60) $WorldDraws }
    } else {
        $ui.RunBig.Text = '-- fps'
        $ui.RunSub.Text = if ($a) { T 'home.run_short' } else { T 'home.run_none' }
    }
}

function Update-Auto {
    $pc = $script:Pc
    $ui.AutoOnLaunch.IsChecked = [bool]$script:State.autoOnLaunch
    $ui.AutoApplied.Text = if ($script:State.appliedAt) { T 'auto.applied_at' ([datetime]::Parse($script:State.appliedAt, $inv)) } else { T 'auto.never' }
    $t = $ui.PcTable
    $t.Children.Clear(); $t.RowDefinitions.Clear(); $t.ColumnDefinitions.Clear()
    $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = '118'
    $t.ColumnDefinitions.Add($c1); $t.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
    $i = 0
    foreach ($row in (Get-PcRows $pc)) {
        $t.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $a = New-Text $row[0] 12 '#98A4BC'; $a.Margin = '0,3'
        $b = New-Text (Format-StreamerText ([string]$row[1])) 12 '#EFF3FA' -Wrap; $b.Margin = '0,3'
        [Windows.Controls.Grid]::SetRow($a, $i); [Windows.Controls.Grid]::SetRow($b, $i); [Windows.Controls.Grid]::SetColumn($b, 1)
        [void]$t.Children.Add($a); [void]$t.Children.Add($b)
        $i++
    }
    $ui.ReasonList.Children.Clear()
    foreach ($r in (Get-Reasons $pc $script:Plan)) { [void]$ui.ReasonList.Children.Add((New-Line ([string][char]0xE73E) '#FF6B95' $r)) }
    $ui.TodoList.Children.Clear()
    $todo = @(Get-Todo $pc)
    if (-not $todo.Count) { [void]$ui.TodoList.Children.Add((New-Line ([string][char]0xE73E) '#34D399' (T 'todo.nothing'))) }
    foreach ($x in $todo) {
        $glyph, $color = switch ($x.Level) { 'fix' { [string][char]0xE783, '#FB7185' } 'warn' { [string][char]0xE7BA, '#FBBF24' } default { [string][char]0xE946, '#38BDF8' } }
        [void]$ui.TodoList.Children.Add((New-Line $glyph $color $x.Text ([string]$x.Action)))
    }
    $ui.AutoReset.IsEnabled = $script:State.adjust.Count -gt 0
    $d = New-Object Text.StringBuilder
    if ($pc.Rig) {
        foreach ($w in $pc.Rig.Why) { [void]$d.AppendLine("- $w") }
        foreach ($n in $pc.Rig.Notes) { [void]$d.AppendLine("* $n") }
        foreach ($k in $pc.Rig.Set.Keys) { [void]$d.AppendLine("$k=$($pc.Rig.Set[$k])   ($($pc.Rig.Origin[$k]))") }
        foreach ($k in $pc.Rig.Start.Keys) { [void]$d.AppendLine("$k=$($pc.Rig.Start[$k])   ($($pc.Rig.StartWhy[$k]))") }
    } elseif ((Get-DarnerCliMode $script:DarnerExe) -eq 'run') { [void]$d.AppendLine((T 'todo.new_darner')) }
    else { [void]$d.AppendLine((T 'todo.old_darner')) }
    $ui.RigDetails.Text = Format-StreamerText ($d.ToString())
}

function Update-Settings {
    $script:Building = $true
    try {
        $pc = $script:Pc; $p = $script:Plan.Profile
        $ui.AutoBannerText.Text = if ($script:State.auto) { T 'set.banner_auto' } else { T 'set.banner_manual' }
        $ui.AutoBannerButton.Visibility = if ($script:State.auto) { 'Collapsed' } else { 'Visible' }
        $dlssOk = Test-DlssPossible $pc

        $ui.ConsoleRow.Children.Clear()
        [void]$ui.ConsoleRow.Children.Add((New-Pill (T 'set.series_s') 'console' 'series-s' ($p.console -eq 'series-s')))
        [void]$ui.ConsoleRow.Children.Add((New-Pill (T 'set.series_x') 'console' 'series-x' ($p.console -eq 'series-x')))
        $ui.ResBlock.Visibility = if ($p.console -eq 'series-x') { 'Visible' } else { 'Collapsed' }
        $ui.ResRow.Children.Clear()
        foreach ($r in '1080', '1440', '1080to1440', '4k') { [void]$ui.ResRow.Children.Add((New-Pill (T "res.$r") 'res' $r ($p.res -eq $r))) }

        $ui.DlssRow.Children.Clear()
        foreach ($d in 'off', 'dlaa', 'quality', 'balanced', 'performance', 'ultraperformance') {
            if ($d -eq 'dlaa' -and $p.console -eq 'series-s') { continue }
            [void]$ui.DlssRow.Children.Add((New-Pill (T "dlss.$d") 'dlss' $d ($p.dlss -eq $d) ($d -eq 'off' -or $dlssOk)))
        }
        $ui.DlssHint.Text = if ($dlssOk) { '' } elseif ($pc.Rtx -ge 20) { T 'set.dlss_hint_files' } else { T "comp.card.$(Get-CardKind $pc)" $pc.Gpu.Name }
        $ui.DlssHintRow.Visibility = if ($ui.DlssHint.Text) { 'Visible' } else { 'Collapsed' }
        # Beside the card's line: what would light the greyed rows up (NVIDIA's files, or AMD's on a card without RTX).
        $fsrMissing = $pc.Rtx -lt 20 -and @(Get-MissingComponents $pc -all | Where-Object Id -eq 'fsr').Count
        $ui.DlssInstallSlot.Content = if (-not $dlssOk -and $pc.Rtx -ge 20) { New-InstallButton 'dlss' } elseif ($fsrMissing) { New-InstallButton 'fsr' } else { $null }

        $ui.FgLabel.Text = T 'set.fg' $(if ($pc.Rtx -ge 50) { 'DLSS, RTX 50' } elseif ($pc.Rtx -ge 40) { 'DLSS, RTX 40' } elseif ((Get-CardKind $pc) -eq 'amd_fsr4') { 'FSR 4' } else { 'FSR 3' })
        $ui.FgRow.Children.Clear()
        $fgOk = $p.dlss -ne 'off' -or $pc.FsrFiles
        foreach ($n in 0, 2, 3, 4) {
            $label = if ($n -eq 0) { T 'common.off' } else { "${n}X" }
            $enabled = $n -eq 0 -or ($fgOk -and ($n -eq 2 -or $pc.Rtx -ge 50))
            [void]$ui.FgRow.Children.Add((New-Pill $label 'fg' $n ($p.fg -eq $n) $enabled))
        }
        $ui.FgTypeRow.Children.Clear()
        $ui.FgTypeRow.Visibility = if ($p.fg -ge 2) { 'Visible' } else { 'Collapsed' }
        foreach ($f in 'auto', 'dlss', 'fsr', 'fsr4') { [void]$ui.FgTypeRow.Children.Add((New-Pill (T "fgtype.$f") 'fgtype' $f ($p.fgType -eq $f) ($f -ne 'dlss' -or $pc.Rtx -ge 40))) }

        $ui.FpsRow.Children.Clear()
        foreach ($f in 1000, 30, 60, 120) {
            # The cap is on the frames the game computes (play.rs: DARNER_FRAME_INTERVAL_US); frame generation shows more.
            $label = if ($f -eq 1000) { T 'set.fps_none' } elseif ($p.fg -ge 2) { T 'set.fps_fg' $f ($f * $p.fg) } else { "$f" }
            [void]$ui.FpsRow.Children.Add((New-Pill $label 'fps' $f ($p.fps -eq $f)))
        }

        $ui.RtRow.Children.Clear()
        foreach ($r in 'off', 'hardware', 'software') { [void]$ui.RtRow.Children.Add((New-Pill (T "rt.$r") 'rt' $r ($p.rt -eq $r) ($r -ne 'hardware' -or $pc.HwRt))) }
        $ui.RtHint.Text = if (-not $pc.HwRt) { T 'set.rt_hint_nodxr' } elseif ($p.rt -eq 'hardware') { T 'set.rt_hint_hardware' } else { T 'set.rt_hint' }

        $ui.PreloadCheck.IsChecked = [bool]$script:State.preloadAuto
        $ui.CsvCheck.IsChecked = [bool]$script:State.csv

        $ui.ConfigRow.Children.Clear()
        $builtins = Get-BuiltinPresets
        foreach ($name in @($builtins.Keys)) {
            if ($script:State.configs.ContainsKey($name)) { continue }
            $label = T "preset.$name"
            if ($label -eq "preset.$name") { $label = $name }
            $pill = New-Pill $label 'config' $name ((-not $script:State.auto) -and $script:State.config -eq $name)
            $pill.Add_Checked({ param($s, $e) if (-not $script:Building) { Invoke-Safe { if (Use-NamedConfig ([string]$s.Tag)) { $ui.ConfigName.Text = [string]$s.Tag; Save-State; Update-Plan } } } })
            [void]$ui.ConfigRow.Children.Add($pill)
        }
        foreach ($name in @($script:State.configs.Keys | Sort-Object)) {
            $pill = New-Pill $name 'config' $name ((-not $script:State.auto) -and $script:State.config -eq $name)
            $pill.Add_Checked({ param($s, $e) if (-not $script:Building) { Invoke-Safe { if (Use-NamedConfig ([string]$s.Tag)) { $ui.ConfigName.Text = [string]$s.Tag; Save-State; Update-Plan } } } })
            [void]$ui.ConfigRow.Children.Add($pill)
        }
        $ui.ConfigHint.Text = if ($script:State.configs.Count) { T 'set.configs_hint' } else { T 'set.configs_none' }
        if (-not $ui.ConfigName.IsKeyboardFocused -and -not $ui.ConfigName.Text -and $script:State.config) { $ui.ConfigName.Text = [string]$script:State.config }
        $ui.ConfigDelete.IsEnabled = $script:State.configs.ContainsKey(([string]$ui.ConfigName.Text).Trim())
        $heavy = @($pc.Heavy)
        $gb = [double]($heavy | Measure-Object GB -Sum).Sum
        $names = if ($heavy.Count) { ($heavy | Select-Object -First 4 | ForEach-Object { $_.Name }) -join ', ' } else { T 'set.close_none' }
        $closeText = New-Object Windows.Controls.TextBlock
        $closeText.Text = T 'set.close_apps' $names $gb
        $closeText.TextWrapping = 'Wrap'
        $ui.CloseAppsCheck.Content = $closeText
        $ui.CloseAppsCheck.IsChecked = [bool]$script:State.closeApps

        $ui.ModList.Children.Clear()
        $modsDir = $modsHome
        $featured = @(Get-FeaturedMods $modsDir)
        $featuredFiles = @($featured | ForEach-Object { $_.FileName.ToLowerInvariant() })
        $wsInstMap = Get-WorkshopInstalledMap $vhome
        foreach ($fm in $featured) {
            $fCard = New-Object Windows.Controls.Border
            $fCard.CornerRadius = '12'; $fCard.Padding = '12,9'; $fCard.Margin = '0,0,0,8'; $fCard.BorderThickness = '1'
            $fCard.Background = Get-Brush $(if ($fm.Enabled) { '#441C253B' } else { '#2A121726' })
            $fCard.BorderBrush = Get-Brush $(if ($fm.Enabled) { '#44FF6B95' } else { '#24FFFFFF' })
            $fGrid = New-Object Windows.Controls.Grid
            $fGrid.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
            $fCol = New-Object Windows.Controls.ColumnDefinition; $fCol.Width = 'Auto'; $fGrid.ColumnDefinitions.Add($fCol)
            $fCb = New-Object Windows.Controls.CheckBox
            $fCb.Style = $win.FindResource('Check'); $fCb.Tag = $fm; $fCb.IsChecked = [bool]$fm.Enabled; $fCb.Margin = '0'
            $fSp = New-Object Windows.Controls.StackPanel
            $fTitle = T "mod.$($fm.Id).title"
            if ($fm.Installed -and $wsInstMap -and $wsInstMap.mods -and $wsInstMap.mods.ContainsKey($fm.Id) -and $wsInstMap.mods[$fm.Id].version) {
                $fVer = [string]$wsInstMap.mods[$fm.Id].version
                if ($fTitle -match '^([^\u2014\u2013-]+?)\s*([\u2014\u2013-].*)$') { $fTitle = "$($Matches[1].Trim()) ($fVer) $($Matches[2].Trim())" } else { $fTitle = "$fTitle ($fVer)" }
            }
            [void]$fSp.Children.Add((New-Text $fTitle 12.5 '#FFFFFF' -Bold -Wrap))
            $fSub = if ($fm.Enabled) { T "mod.$($fm.Id).sub_on" } elseif ($fm.Installed) { T "mod.$($fm.Id).sub_off" } else { T "mod.$($fm.Id).sub_missing" }
            $fSubTb = New-Text $fSub 10.8 $(if ($fm.Enabled) { '#86EFAC' } else { '#BAC6DC' }) -Wrap
            $fSubTb.Margin = '0,2,0,0'
            [void]$fSp.Children.Add($fSubTb)
            $fCb.Content = $fSp
            $fCb.Add_Click({ param($s, $e) Invoke-Safe {
                $mod = $s.Tag
                $want = [bool]$s.IsChecked
                if ($script:Running) {
                    $s.IsChecked = -not $want
                    [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'Launcher GTA VI', 'OK', 'Warning') | Out-Null
                    return
                }
                $mDir = $modsHome
                $cur = Get-FeaturedMods $mDir | Where-Object Id -eq $mod.Id
                if (-not $cur -or -not $cur.Installed) {
                    $s.IsChecked = $false
                    [void](Start-Install @($mod.Id) -Confirm)
                    return
                }
                [void](Set-ModEnabled $mDir $mod.FileName $want)
                if ($want -and $mod.ConflictsWith) {
                    foreach ($cf in @($mod.ConflictsWith)) { [void](Set-ModEnabled $mDir $cf $false) }
                }
                if ($want -and $mod.DefaultIni -and $mod.DefaultIniContent) {
                    $iniPath = Join-Path $mDir $mod.DefaultIni
                    if (-not (Test-Path -LiteralPath $iniPath -PathType Leaf)) {
                        [System.IO.File]::WriteAllText($iniPath, $mod.DefaultIniContent, [Text.UTF8Encoding]::new($false))
                    }
                }
                $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
                Update-All
            } })
            [void]$fGrid.Children.Add($fCb)
            $fBtn = New-InstallButton $fm.Id
            $fBtn.Margin = '8,0,0,0'; $fBtn.VerticalAlignment = 'Center'
            [Windows.Controls.Grid]::SetColumn($fBtn, 1)
            [void]$fGrid.Children.Add($fBtn)
            $fCard.Child = $fGrid
            [void]$ui.ModList.Children.Add($fCard)
        }

        foreach ($m in @(Get-InstalledMods $modsDir | Where-Object { $_.FileName.ToLowerInvariant() -notin $featuredFiles })) {
            $mCard = New-Object Windows.Controls.Border
            $mCard.CornerRadius = '12'; $mCard.Padding = '12,8'; $mCard.Margin = '0,0,0,8'; $mCard.BorderThickness = '1'
            $mCard.Background = Get-Brush $(if ($m.Enabled) { '#441C253B' } else { '#2A121726' })
            $mCard.BorderBrush = Get-Brush $(if ($m.Enabled) { '#44FF6B95' } else { '#24FFFFFF' })
            $mCb = New-Object Windows.Controls.CheckBox
            $mCb.Style = $win.FindResource('Check'); $mCb.Tag = $m.FileName; $mCb.IsChecked = [bool]$m.Enabled; $mCb.Margin = '0'
            $mSp = New-Object Windows.Controls.StackPanel
            [void]$mSp.Children.Add((New-Text $m.BaseName 12 '#FFFFFF' -Bold))
            $mSubTb = New-Text (T $(if ($m.Enabled) { 'mod.other.sub_on' } else { 'mod.other.sub_off' }) $m.FileName) 10.5 $(if ($m.Enabled) { '#BAC6DC' } else { '#94A3B8' }) -Wrap
            $mSubTb.Margin = '0,2,0,0'
            [void]$mSp.Children.Add($mSubTb)
            $mCb.Content = $mSp
            $mCb.Add_Click({ param($s, $e) Invoke-Safe {
                $want = [bool]$s.IsChecked
                if ($script:Running) {
                    $s.IsChecked = -not $want
                    [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'Launcher GTA VI', 'OK', 'Warning') | Out-Null
                    return
                }
                [void](Set-ModEnabled $modsHome ([string]$s.Tag) $want)
                $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
                Update-All
            } })
            $mCard.Child = $mCb
            [void]$ui.ModList.Children.Add($mCard)
        }

        $ui.PackList.Children.Clear()
        foreach ($pk in $script:Plan.Packs) {
            $card = New-Object Windows.Controls.Border
            $card.CornerRadius = '12'
            $card.Padding = '12,9'
            $card.Margin = '0,0,0,8'
            $card.BorderThickness = '1'
            $card.Background = Get-Brush $(if ($pk.On) { '#441C253B' } else { '#2A121726' })
            $card.BorderBrush = Get-Brush $(if ($pk.On) { '#44FF6B95' } else { '#24FFFFFF' })
            $cb = New-Object Windows.Controls.CheckBox
            $cb.Style = $win.FindResource('Check'); $cb.Tag = $pk.Id; $cb.IsChecked = $pk.On; $cb.Margin = '0'; $cb.IsEnabled = $pk.Usable
            $sp = New-Object Windows.Controls.StackPanel
            [void]$sp.Children.Add((New-Text $pk.Title 12.5 '#FFFFFF' -Bold))
            if ($pk.Sub) {
                $subTb = New-Text $pk.Sub 10.8 '#BAC6DC' -Wrap
                $subTb.Margin = '0,2,0,0'
                [void]$sp.Children.Add($subTb)
            }
            $sw = if ($pk.Set.Count) { ($pk.Set.Keys | ForEach-Object { $v = $pk.Set[$_]; $n = $_ -replace '^DARNER_', ''; if ($v -eq '1') { $n } else { "$n=$v" } }) -join ', ' } else { '' }
            if ($pk.Missing.Count) { $sw = ($sw + "`n" + (T 'set.pack_missing' ((@($pk.Missing) | ForEach-Object { $_ -replace '^DARNER_', '' }) -join ', '))).Trim() }
            if ($sw) {
                $swTb = New-Text $sw 10 '#7DD3FC' -Wrap
                $swTb.FontFamily = 'Consolas'
                $swTb.Margin = '0,3,0,0'
                [void]$sp.Children.Add($swTb)
            }
            $cb.Content = $sp
            $cb.ToolTip = $pk.Why
            $cb.Add_Click({ param($s, $e) Invoke-Safe { Set-Manual; $script:State.packs[$s.Tag] = [bool]$s.IsChecked; Save-State; Update-Plan } })
            $card.Child = $cb
            [void]$ui.PackList.Children.Add($card)
        }
        if ($ui.ExtraBox.Text -ne [string]$script:State.extra) { $ui.ExtraBox.Text = [string]$script:State.extra }
        $ui.CommandBox.Text = Format-Command $script:DarnerExe $script:Plan.Args $script:Plan.Env
        foreach ($row in 'ConsoleRow', 'ResRow', 'DlssRow', 'FgRow', 'FgTypeRow', 'FpsRow', 'RtRow') {
            foreach ($pill in $ui[$row].Children) { $pill.Add_Checked({ param($s, $e) if (-not $script:Building) { Invoke-Safe { Set-ProfileValue $s.GroupName $s.Tag } } }) }
        }
    } finally { $script:Building = $false }
}

# A change made by hand: auto-config steps aside (as the banner says); the rest of the profile stays as it was.
function Set-Manual {
    # No longer the named configuration it was (its name stays in the box, to save it again).
    $script:State.config = $null
    if (-not $script:State.auto) { return }
    $script:State.auto = $false
    $script:State.profile = @{}
    foreach ($k in $script:Plan.Profile.Keys) { $script:State.profile[$k] = $script:Plan.Profile[$k] }
    $script:State.packs = @{}
    foreach ($pk in $script:Plan.Packs) { $script:State.packs[$pk.Id] = [bool]$pk.On }
}

function Set-ProfileValue([string]$group, $value) {
    Set-Manual
    $key = switch ($group) { 'console' { 'console' } 'res' { 'res' } 'dlss' { 'dlss' } 'fg' { 'fg' } 'fgtype' { 'fgType' } 'fps' { 'fps' } 'rt' { 'rt' } }
    if (-not $key) { return }
    $prof = $script:State.profile
    $prof[$key] = $value
    if ($key -eq 'console' -and $value -eq 'series-s' -and $prof.dlss -eq 'dlaa') { $prof.dlss = 'quality' }
    if ($key -eq 'dlss' -and $value -eq 'off' -and -not $script:Pc.FsrFiles) { $prof.fg = 0 }
    # Frame generation without DLSS upscaling: only AMD's (play.rs: FSR 3 rides on DLSS's upscaling, fsr4 does not).
    if ($key -eq 'fg' -and [int]$value -ge 2 -and $prof.dlss -eq 'off' -and $prof.fgType -in 'auto', 'dlss', 'fsr') { $prof.fgType = 'fsr4' }
    Save-State
    Update-Plan
}

function Update-Plan {
    $script:Plan = Get-Plan $script:Pc $script:GameExe $script:DarnerExe
    Update-Home; Update-Settings
    if ($script:Page -eq 'auto') { Update-Auto }
}

function Update-Stats {
    $sel = if ($ui.RunList.SelectedItem) { $ui.RunList.SelectedItem.Tag } else { $null }
    $ui.RunList.Items.Clear()
    foreach ($f in Get-RunLogs) {
        $it = New-Object Windows.Controls.ListBoxItem
        $it.Content = '{0}  {1,8}  {2}' -f $f.LastWriteTime.ToString('dd/MM HH:mm'), (T 'unit.mb' ($f.Length / 1MB)), ($f.Name -replace '^darner-play-', 'play-' -replace '\.log$', '')
        $it.Tag = $f.FullName
        [void]$ui.RunList.Items.Add($it)
        if ($sel -eq $f.FullName) { $ui.RunList.SelectedItem = $it }
    }
    if (-not $ui.RunList.Items.Count) { $ui.Analysis.Text = T 'stats.none' }
    elseif (-not $ui.RunList.SelectedItem) { $ui.RunList.SelectedIndex = 0 }
}

function Update-System {
    $pc = $script:Pc
    $ui.GamePath.Text = if ($script:GameExe) { Format-StreamerText $script:GameExe (T 'streamer.game_dir') } else { T 'pc.no_game' }
    $ui.DarnerPath.Text = if ($script:DarnerExe) { Format-StreamerText $script:DarnerExe (T 'streamer.hidden_path') } else { T 'sys.no_darner' }
    $origin = Get-DarnerOrigin $script:DarnerExe
    $ui.DarnerOrigin.Text = Format-DarnerOrigin $origin
    $ui.DarnerOrigin.Foreground = if ($origin -and -not $origin.Stale) { '#34D399' } else { '#FBBF24' }
    $ui.UseSourceBuild.Visibility = if ($origin -and $origin.Kind -ne 'source' -and @(Get-SourceBuilds).Count) { 'Visible' } else { 'Collapsed' }
    # No darner.exe at all: the releases page, for a player who did not build this source, and the one the
    # browser left in Downloads or on the Desktop, which the player takes with the button.
    $ui.GetDarner.Visibility = if ($script:DarnerExe) { 'Collapsed' } else { 'Visible' }
    $nearby = if ($script:DarnerExe) { $null } else { Get-DarnerNearby }
    $ui.NearbyRow.Tag = $nearby
    $ui.NearbyRow.Visibility = if ($nearby) { 'Visible' } else { 'Collapsed' }
    if ($nearby) { $ui.NearbyText.Text = T 'sys.nearby' $nearby }
    $data = Get-DataDir
    $ui.SavesPath.Text = Format-StreamerText $data.Path (T 'streamer.hidden_path')
    $ui.SavesWhy.Text = Format-StreamerText (T "sys.saves_$($data.Why)" $data.Path)
    $ui.DefaultSaves.Visibility = if ($data.Why -eq 'picked') { 'Visible' } else { 'Collapsed' }
    $ui.HomePath.Text = (T 'sys.home' (Format-StreamerText $vhome (T 'streamer.hidden_path'))) + "`n" + (T 'sys.cache_line' (Format-StreamerText $cacheDir (T 'streamer.hidden_path')))
    $modsDir = $modsHome
    if (Test-Path -LiteralPath $modsDir -PathType Container) {
        $modList = @(Get-ChildItem -LiteralPath $modsDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in '.asi', '.dll' } | Sort-Object Name | ForEach-Object {
                $ver = try { [string]$_.VersionInfo.FileVersion } catch { '' }
                if ($ver) { "$($_.BaseName) $ver" } else { $_.BaseName }
            })
        if ($modList.Count) { $ui.HomePath.Text += "`n" + (T 'sys.mods' ($modList -join ', ')) }
    }
    if ($pc.Rtx -ge 20) {
        $ui.HomePath.Text += "`n" + $(if ($pc.Dlss5) { T 'sys.dlss5_present' (Split-Path $pc.Dlss5Dir -Leaf) } else { T 'sys.dlss5_missing' })
    }
    $ui.HomePath.Text += "`n" + $(if ($pc.Sdl3) { T 'sys.sdl3_present' } else { T 'sys.sdl3_missing' })
    foreach ($fm in @($pc.FeaturedMods)) {
        $ui.HomePath.Text += "`n" + $(if ($fm.Enabled) { T "sys.$($fm.Id)_on" } elseif ($fm.Installed) { T "sys.$($fm.Id)_off" } else { T "sys.$($fm.Id)_missing" })
    }
    $ui.ComponentList.Children.Clear()
    [void]$ui.ComponentList.Children.Add((New-Line ([string][char]0xE7F4) '#38BDF8' (T "comp.card.$(Get-CardKind $pc)" $pc.Gpu.Name)))
    foreach ($c in @(Get-Components $pc | Where-Object Show)) {
        $g = New-Object Windows.Controls.Grid
        $g.Margin = '0,4'
        $g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $col = New-Object Windows.Controls.ColumnDefinition; $col.Width = 'Auto'; $g.ColumnDefinitions.Add($col)
        $sp = New-Object Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-Text $c.Name 12.5 '#FFFFFF' -Bold -Wrap))
        $color = if ($c.Present) { '#34D399' } elseif ($script:InstallFailed[$c.Id]) { '#FB7185' } elseif ($c.Useful) { '#FBBF24' } else { '#98A4BC' }
        [void]$sp.Children.Add((New-Text (Format-ComponentState $c) 10.5 $color -Wrap))
        [void]$g.Children.Add($sp)
        $b = New-InstallButton $c.Id
        $b.Margin = '8,0,0,0'
        [Windows.Controls.Grid]::SetColumn($b, 1)
        [void]$g.Children.Add($b)
        [void]$ui.ComponentList.Children.Add($g)
    }
    $ui.InstallMissing.Visibility = if (@(Get-MissingComponents $pc -all).Count -gt 1) { 'Visible' } else { 'Collapsed' }
    $ui.DriverLink.Tag = $DriverPages[[string]$pc.Gpu.Vendor]
    $ui.DriverLink.Visibility = if ($ui.DriverLink.Tag) { 'Visible' } else { 'Collapsed' }
    $left = @($pc.Leftover)
    $ui.ProcessText.Text = if ($left.Count) { ($left | ForEach-Object { T 'sys.process_line' $_.Id $_.Kind $_.CommitGB $(if ($_.LeftBehind) { T 'sys.left_behind' } else { T 'sys.in_use' }) }) -join "`n" } else { T 'sys.no_process' }
    $ui.EndLeftover.IsEnabled = @($left | Where-Object LeftBehind).Count -gt 0
    $v = $script:Version
    $ui.VersionText.Text = if ($v) { T 'sys.version' $v.sha.Substring(0, 7) $(try { ([datetime]$v.date).ToString('d', $script:Culture) } catch { $v.date }) $v.message } else { T 'sys.version_unknown' }
    if ($v -and $v.branch -eq 'beta') { $ui.VersionText.Text += ' ' + (T 'sys.channel_beta') }
    if ($v -and $v.exe -and $v.exe.tag) { $ui.VersionText.Text += " | darner.exe $($v.exe.tag)" }
    $ui.AutoUpdate.IsChecked = [bool]$script:State.autoUpdate
    $ui.BetaChannel.IsChecked = (Get-Channel) -eq 'beta'
    $ui.UpdateNow.IsEnabled = -not (($script:Install -and $script:Install.Id -eq 'update') -or $script:InstallQueue.Contains('update'))
    $ui.LanguageRow.Children.Clear()
    $langs = @(, @('auto', (T 'sys.lang_auto'))) + @($script:Catalogs | ForEach-Object { , @([string]$_.tag, [string]$_.name) })
    foreach ($l in $langs) {
        $pill = New-Pill $l[1] 'lang' $l[0] ([string]$script:State.language -eq $l[0])
        $pill.Add_Checked({ param($s, $e) if (-not $script:Building) { Invoke-Safe { Set-Language $s.Tag } } })
        [void]$ui.LanguageRow.Children.Add($pill)
    }
    Update-SaveSlots
    Update-DiscordUi
    if ($ui.VerifyBadgeText -and -not $script:LastVerifyScan) {
        $ui.VerifyBadgeText.Text = T 'verify.badge_idle'
    }
}

$script:LastVerifyScan = $null
function Update-VerifyUi($scanItems) {
    if (-not $ui.VerifyList) { return }
    $script:LastVerifyScan = @($scanItems)
    $ui.VerifyList.Children.Clear()
    $issues = 0; $fixable = 0
    foreach ($it in $script:LastVerifyScan) {
        if ($it.Status -ne 'ok') { $issues++ }
        if ($it.Fixable) { $fixable++ }
        $row = New-Object Windows.Controls.Grid
        $row.Margin = '0,3'
        $c0 = New-Object Windows.Controls.ColumnDefinition; $c0.Width = 'Auto'; $row.ColumnDefinitions.Add($c0)
        $row.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $dot = New-Object Windows.Shapes.Ellipse
        $dot.Width = 7; $dot.Height = 7; $dot.Margin = '0,4,8,0'; $dot.VerticalAlignment = 'Top'
        $dot.Fill = Get-Brush $(switch ($it.Status) { 'ok' { '#34D399' } 'warn' { '#FBBF24' } default { '#FB7185' } })
        [void]$row.Children.Add($dot)
        $sp = New-Object Windows.Controls.StackPanel
        [Windows.Controls.Grid]::SetColumn($sp, 1)
        [void]$sp.Children.Add((New-Text (T "verify.item_$($it.Id)") 11.5 '#FFFFFF' -Bold))
        [void]$sp.Children.Add((New-Text ([string]$it.Detail) 10.5 '#B4C0D6' -Wrap))
        [void]$row.Children.Add($sp)
        [void]$ui.VerifyList.Children.Add($row)
    }
    if ($ui.VerifyBar) {
        $ui.VerifyBar.Visibility = 'Visible'
        $ui.VerifyBar.Value = 100
        $ui.VerifyBar.Foreground = Get-Brush $(if ($issues -eq 0) { '#34D399' } else { '#FBBF24' })
    }
    if ($ui.VerifyBadgeText) {
        $ui.VerifyBadgeText.Text = if ($issues -eq 0) { T 'verify.badge_ok' $script:LastVerifyScan.Count } else { T 'verify.badge_issues' $issues }
        $ui.VerifyBadgeText.Foreground = Get-Brush $(if ($issues -eq 0) { '#A7F3D0' } else { '#FDE68A' })
    }
    if ($ui.VerifyBadge) {
        $ui.VerifyBadge.Background = Get-Brush $(if ($issues -eq 0) { '#2A10B981' } else { '#30F59E0B' })
        $ui.VerifyBadge.BorderBrush = Get-Brush $(if ($issues -eq 0) { '#4834D399' } else { '#55FBBF24' })
    }
    if ($ui.VerifyRepairBtn) { $ui.VerifyRepairBtn.IsEnabled = ($fixable -gt 0) }
}

function Update-SaveSlots {
    if (-not $ui.SaveSlotsList) { return }
    $sp = Read-SaveProgress (Get-DataDir).Path
    if ($ui.SaveActiveText) {
        $ui.SaveActiveText.Text = if ($sp.Found) { T 'saves.active' $sp.Percent $sp.Name } else { T 'saves.active_none' }
    }
    $ui.SaveSlotsList.Children.Clear()
    $slots = @(Get-SaveBackupSlots (Join-Path $vhome 'save-backup'))
    if (-not $slots.Count) {
        [void]$ui.SaveSlotsList.Children.Add((New-Text (T 'saves.empty') 11 '#94A3B8' -Wrap))
        return
    }
    foreach ($sl in ($slots | Select-Object -First 8)) {
        $card = New-Object Windows.Controls.Border
        $card.CornerRadius = '10'; $card.Padding = '10,7'; $card.Margin = '0,0,0,6'
        $card.Background = Get-Brush '#1AFFFFFF'; $card.BorderBrush = Get-Brush '#28FFFFFF'; $card.BorderThickness = '1'
        $g = New-Object Windows.Controls.Grid
        $g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $cR = New-Object Windows.Controls.ColumnDefinition; $cR.Width = 'Auto'; $g.ColumnDefinitions.Add($cR)

        $left = New-Object Windows.Controls.StackPanel
        $hdr = New-Object Windows.Controls.WrapPanel
        [void]$hdr.Children.Add((New-Text ([string]$sl.Label) 11.5 '#FFFFFF' -Bold))
        if ($null -ne $sl.Percent) {
            [void]$hdr.Children.Add((New-Badge ('{0:N1} %' -f $sl.Percent) '#2A10B981' '#A7F3D0' '#4434D399'))
        }
        [void]$left.Children.Add($hdr)
        $subParts = @($sl.When.ToString('dd/MM/yyyy HH:mm'), ('{0:N1} Mo' -f $sl.SizeMB))
        if ($sl.Mission) { $subParts = @($sl.Mission) + $subParts }
        [void]$left.Children.Add((New-Text ($subParts -join '  ·  ') 10 '#9FB0CC' -Wrap))
        [void]$g.Children.Add($left)

        $acts = New-Object Windows.Controls.StackPanel
        $acts.Orientation = 'Horizontal'; $acts.VerticalAlignment = 'Center'
        [Windows.Controls.Grid]::SetColumn($acts, 1)
        $bRest = New-Object Windows.Controls.Button
        $bRest.Style = $win.FindResource('Ghost'); $bRest.Content = T 'saves.btn_restore'; $bRest.Padding = '9,4'; $bRest.FontSize = 10.5; $bRest.Margin = '6,0,4,0'
        $bRest.Tag = $sl
        $bRest.Add_Click({ param($s, $e) Invoke-Safe {
            if ($script:Running) { Show-Message (T 'saves.running_err') 'Warning'; return }
            $slot = $s.Tag
            $pctStr = if ($null -ne $slot.Percent) { '{0:N1} %' -f $slot.Percent } else { $slot.When.ToString('dd/MM HH:mm') }
            if ([Windows.MessageBox]::Show($win, (T 'saves.restore_confirm' $slot.Label $pctStr), 'Launcher GTA VI', 'YesNo', 'Question') -ne 'Yes') { return }
            Set-Busy (T 'saves.btn_restore')
            try { [void](Restore-SaveBackupSlot $slot.Path) } finally { Set-Busy '' }
            Update-Home; Update-SaveSlots; Sync-DiscordPresence
            Show-ActionToast (T 'saves.restore_ok' $slot.Label) '' 5.0 '#34D399'
        } })
        $bDel = New-Object Windows.Controls.Button
        $bDel.Style = $win.FindResource('Ghost'); $bDel.Content = T 'saves.btn_delete'; $bDel.Padding = '8,4'; $bDel.FontSize = 10.5; $bDel.Margin = '0'
        $bDel.Tag = $sl
        $bDel.Add_Click({ param($s, $e) Invoke-Safe {
            $slot = $s.Tag
            if ([Windows.MessageBox]::Show($win, (T 'saves.delete_confirm' $slot.Label), 'Launcher GTA VI', 'YesNo', 'Question') -ne 'Yes') { return }
            Remove-Item -LiteralPath $slot.Path -Recurse -Force -ErrorAction SilentlyContinue
            Update-SaveSlots
            Show-ActionToast (T 'saves.deleted_ok' $slot.Label) '' 3.5 '#FBBF24'
        } })
        [void]$acts.Children.Add($bRest)
        [void]$acts.Children.Add($bDel)
        [void]$g.Children.Add($acts)
        $card.Child = $g
        [void]$ui.SaveSlotsList.Children.Add($card)
    }
}

function Update-DiscordUi {
    if ($ui.DiscordRpcCheck) { $ui.DiscordRpcCheck.IsChecked = [bool]$script:State.discordRpc }
    if ($ui.DiscordRpcStatus) {
        if (-not $script:State.discordRpc) {
            $ui.DiscordRpcStatus.Text = T 'discord.off'
            if ($ui.DiscordRpcDot) { $ui.DiscordRpcDot.Fill = Get-Brush '#64748B' }
        } elseif ($script:DiscordRpcConnected) {
            $ui.DiscordRpcStatus.Text = T 'discord.connected'
            if ($ui.DiscordRpcDot) { $ui.DiscordRpcDot.Fill = Get-Brush '#34D399' }
        } else {
            $ui.DiscordRpcStatus.Text = T 'discord.idle'
            if ($ui.DiscordRpcDot) { $ui.DiscordRpcDot.Fill = Get-Brush '#FBBF24' }
        }
    }
}

$script:GalleryFilter = 'all'
$script:GalleryItems = @()
$script:LightboxIndex = -1

function Load-BitmapSafe([string]$path, [int]$decodeWidth = 0) {
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try {
        $bmp = New-Object Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        if ($decodeWidth -gt 0) { $bmp.DecodePixelWidth = $decodeWidth }
        $bmp.UriSource = New-Object Uri $path
        $bmp.EndInit()
        $bmp.Freeze()
        return $bmp
    } catch { return $null }
}

function Open-GalleryLightbox([int]$index) {
    if (-not $ui.GalleryLightbox -or -not $script:GalleryItems.Count) { return }
    $idx = (($index % $script:GalleryItems.Count) + $script:GalleryItems.Count) % $script:GalleryItems.Count
    $script:LightboxIndex = $idx
    $it = $script:GalleryItems[$idx]
    $bmp = Load-BitmapSafe $it.Path 0
    $ui.LightboxImage.Source = $bmp
    $ui.LightboxTitle.Text = [string]$it.Name
    $dim = if ($bmp) { "$($bmp.PixelWidth)x$($bmp.PixelHeight)" } else { '' }
    $srcLabel = if ($it.Kind -eq 'phone') { T 'gal.badge_phone' } else { T 'gal.badge_pc' }
    $ui.LightboxMeta.Text = (@($srcLabel, $it.When.ToString('dd/MM/yyyy HH:mm'), $dim, "$($it.SizeKB) Ko") | Where-Object { $_ }) -join '  ·  '
    $ui.GalleryLightbox.Visibility = 'Visible'
}

function Close-GalleryLightbox {
    if (-not $ui.GalleryLightbox) { return }
    $ui.GalleryLightbox.Visibility = 'Collapsed'
    if ($ui.LightboxImage) { $ui.LightboxImage.Source = $null }
    $script:LightboxIndex = -1
}

function Update-Gallery {
    if (-not $ui.GalleryGrid) { return }
    $ui.GalleryFilterRow.Children.Clear()
    foreach ($f in @('all', 'phone', 'pc')) {
        $p = New-Pill (T "gal.cat.$f") 'galFilter' $f ($script:GalleryFilter -eq $f)
        $p.Add_Click({ param($s, $e) Invoke-Safe { $script:GalleryFilter = [string]$s.Tag; Update-Gallery } })
        [void]$ui.GalleryFilterRow.Children.Add($p)
    }

    $cacheDir = Join-Path $vhome 'gallery-cache'
    $all = @(Get-GalleryItems (Get-DataDir).Path ([string]$script:State.galleryDir) $cacheDir)
    $phoneCount = @($all | Where-Object { $_.Kind -eq 'phone' }).Count
    $pcCount = @($all | Where-Object { $_.Kind -eq 'pc' }).Count
    if ($ui.GalleryMeta) { $ui.GalleryMeta.Text = T 'gal.count' $all.Count $phoneCount $pcCount }

    $shownList = @($all | Where-Object { $script:GalleryFilter -eq 'all' -or $_.Kind -eq $script:GalleryFilter })
    $script:GalleryItems = $shownList
    $ui.GalleryGrid.Children.Clear()

    if (-not $shownList.Count) {
        $empty = New-Text (T 'gal.empty') 12 '#94A3B8' -Wrap
        $empty.Margin = '4,14,0,0'
        [void]$ui.GalleryGrid.Children.Add($empty)
        return
    }

    for ($gi = 0; $gi -lt $shownList.Count; $gi++) {
        $it = $shownList[$gi]
        $card = New-Object Windows.Controls.Border
        $card.Width = 206; $card.Height = 148; $card.Margin = '0,0,10,12'; $card.CornerRadius = '13'
        $card.Background = Get-Brush '#920D1220'; $card.BorderBrush = Get-Brush '#32FFFFFF'; $card.BorderThickness = '1'
        $card.Cursor = [Windows.Input.Cursors]::Hand; $card.ClipToBounds = $true
        $card.Tag = $gi

        $g = New-Object Windows.Controls.Grid
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $rBot = New-Object Windows.Controls.RowDefinition; $rBot.Height = '32'; $g.RowDefinitions.Add($rBot)

        $imgWrap = New-Object Windows.Controls.Grid
        $imgWrap.ClipToBounds = $true
        $img = New-Object Windows.Controls.Image
        $img.Stretch = [Windows.Media.Stretch]::UniformToFill
        $img.Source = Load-BitmapSafe $it.Path 320
        [void]$imgWrap.Children.Add($img)

        $badgeBg = if ($it.Kind -eq 'phone') { '#CCEC4899' } else { '#CC0EA5E9' }
        $badgeTxt = if ($it.Kind -eq 'phone') { T 'gal.badge_phone' } else { T 'gal.badge_pc' }
        $b = New-Object Windows.Controls.Border
        $b.CornerRadius = '6'; $b.Padding = '6,2'; $b.Margin = '7,7,0,0'; $b.Background = Get-Brush $badgeBg
        $b.HorizontalAlignment = 'Left'; $b.VerticalAlignment = 'Top'
        $b.Child = New-Text $badgeTxt 9 '#FFFFFF' -Bold
        [void]$imgWrap.Children.Add($b)
        [void]$g.Children.Add($imgWrap)

        $foot = New-Object Windows.Controls.Grid
        $foot.Margin = '9,0,9,0'
        [Windows.Controls.Grid]::SetRow($foot, 1)
        $foot.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $fcR = New-Object Windows.Controls.ColumnDefinition; $fcR.Width = 'Auto'; $foot.ColumnDefinitions.Add($fcR)
        $ftName = New-Text ([string]$it.Name) 10.5 '#E2E9F7'
        $ftName.VerticalAlignment = 'Center'; $ftName.TextTrimming = 'CharacterEllipsis'
        $ftDate = New-Text ($it.When.ToString('dd/MM')) 10 '#94A3B8'
        $ftDate.VerticalAlignment = 'Center'; $ftDate.Margin = '6,0,0,0'
        [Windows.Controls.Grid]::SetColumn($ftDate, 1)
        [void]$foot.Children.Add($ftName)
        [void]$foot.Children.Add($ftDate)
        [void]$g.Children.Add($foot)

        $card.Child = $g
        $card.Add_MouseLeftButtonUp({ param($s, $e) Invoke-Safe { Open-GalleryLightbox ([int]$s.Tag) } })
        $card.Add_MouseEnter({ param($s, $e) $s.BorderBrush = Get-Brush '#AAFF6B95' })
        $card.Add_MouseLeave({ param($s, $e) $s.BorderBrush = Get-Brush '#32FFFFFF' })
        [void]$ui.GalleryGrid.Children.Add($card)
    }
    Invoke-CardStagger $ui.GalleryGrid 8
}

function New-Badge([string]$text, [string]$bgHex, [string]$fgHex, [string]$borderHex = '#28FFFFFF') {
    $b = New-Object Windows.Controls.Border
    $b.CornerRadius = '6'; $b.Padding = '7,2'; $b.Margin = '6,0,0,0'; $b.BorderThickness = '1'
    $b.Background = Get-Brush $bgHex; $b.BorderBrush = Get-Brush $borderHex; $b.VerticalAlignment = 'Center'
    $b.Child = New-Text $text 10 $fgHex -Bold
    $b
}

$script:ActionToastTimer = $null
$script:ActionToastTarget = ''
function Show-ActionToast([string]$msg, [string]$targetPage = '', [double]$seconds = 3.2, [string]$dotHex = '#34D399') {
    if (-not $ui.ActionToast -or -not $msg -or $Snapshot) { return }
    $script:ActionToastTarget = $targetPage
    $ui.ActionToastText.Text = $msg
    if ($ui.ActionToastDot) { $ui.ActionToastDot.Fill = Get-Brush $dotHex }
    $ui.ActionToast.BorderBrush = Get-Brush $(if ($dotHex -eq '#FF6B95') { '#88FF6B95' } elseif ($dotHex -eq '#38BDF8') { '#7738BDF8' } else { '#6634D399' })
    $ui.ActionToast.IsHitTestVisible = [bool]$targetPage
    $ui.ActionToast.Cursor = if ($targetPage) { [Windows.Input.Cursors]::Hand } else { [Windows.Input.Cursors]::Arrow }
    $ui.ActionToast.Visibility = 'Visible'
    if (-not $script:ActionToastTimer) {
        $script:ActionToastTimer = New-Object Windows.Threading.DispatcherTimer
        $script:ActionToastTimer.Add_Tick({
            $script:ActionToastTimer.Stop()
            $script:ActionToastTarget = ''
            if ($ui.ActionToast) { $ui.ActionToast.Visibility = 'Collapsed'; $ui.ActionToast.IsHitTestVisible = $false }
        })
    }
    $script:ActionToastTimer.Stop()
    $script:ActionToastTimer.Interval = [TimeSpan]::FromSeconds($seconds)
    $script:ActionToastTimer.Start()
}

$script:ModThumbCache = @{}
function Get-ModThumbnailBitmap([string]$modId) {
    if (-not $modId) { return $null }
    if ($script:ModThumbCache.ContainsKey($modId)) { return $script:ModThumbCache[$modId] }
    $bmp = $null
    foreach ($base in @((Get-ThemeDir), (Join-Path $repo 'theme'))) {
        foreach ($ext in @('jpg', 'png')) {
            $p = Join-Path $base "mods\$modId.$ext"
            if (Test-Path -LiteralPath $p -PathType Leaf) {
                try {
                    $bi = New-Object Windows.Media.Imaging.BitmapImage
                    $bi.BeginInit()
                    $bi.UriSource = New-Object Uri $p
                    $bi.DecodePixelWidth = 360
                    $bi.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                    $bi.EndInit()
                    $bi.Freeze()
                    $bmp = $bi
                    break
                } catch { }
            }
        }
        if ($bmp) { break }
    }
    $script:ModThumbCache[$modId] = $bmp
    $bmp
}

function New-ModVisualTile([string]$modId, [string]$category) {
    $bmp = Get-ModThumbnailBitmap $modId
    if ($bmp) {
        $wrap = New-Object Windows.Controls.Border
        $wrap.Width = 84; $wrap.Height = 50; $wrap.CornerRadius = '9'
        $wrap.Margin = '0,0,12,0'; $wrap.VerticalAlignment = 'Center'
        $wrap.BorderBrush = Get-Brush '#40FFFFFF'; $wrap.BorderThickness = '1'
        $wrap.ClipToBounds = $true
        $img = New-Object Windows.Controls.Image
        $img.Source = $bmp; $img.Stretch = 'UniformToFill'
        [Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [Windows.Media.BitmapScalingMode]::HighQuality)
        $rect = New-Object Windows.Media.RectangleGeometry
        $rect.Rect = New-Object Windows.Rect (0, 0, 82, 48)
        $rect.RadiusX = 8; $rect.RadiusY = 8
        $img.Clip = $rect
        $wrap.Child = $img
        return $wrap
    }
    $catSpec = switch ($category) {
        'core'     { @{ Bg = '#3A6366F1'; Rim = '#66818CF8'; Fg = '#C7D2FE'; Glyph = [char]0xE950 } }
        'world'    { @{ Bg = '#3410B981'; Rim = '#5534D399'; Fg = '#A7F3D0'; Glyph = [char]0xE80F } }
        'phone'    { @{ Bg = '#3406B6D4'; Rim = '#5522D3EE'; Fg = '#A5F3FC'; Glyph = [char]0xE8EA } }
        'visual'   { @{ Bg = '#38F43F7A'; Rim = '#66FF6B95'; Fg = '#FBCFE8'; Glyph = [char]0xE790 } }
        'gameplay' { @{ Bg = '#38F59E0B'; Rim = '#66FBBF24'; Fg = '#FDE68A'; Glyph = [char]0xE7FC } }
        default    { @{ Bg = '#343B82F6'; Rim = '#5560A5FA'; Fg = '#BFDBFE'; Glyph = [char]0xE90F } }
    }
    $tile = New-Object Windows.Controls.Border
    $tile.Width = 46; $tile.Height = 46; $tile.CornerRadius = '11'
    $tile.Margin = '0,0,12,0'; $tile.VerticalAlignment = 'Center'
    $tile.Background = Get-Brush $catSpec.Bg
    $tile.BorderBrush = Get-Brush $catSpec.Rim; $tile.BorderThickness = '1'
    $ic = New-Object Windows.Controls.TextBlock
    $ic.Text = [string]$catSpec.Glyph; $ic.FontFamily = New-Object Windows.Media.FontFamily 'Segoe MDL2 Assets'
    $ic.FontSize = 18; $ic.Foreground = Get-Brush $catSpec.Fg
    $ic.HorizontalAlignment = 'Center'; $ic.VerticalAlignment = 'Center'
    $tile.Child = $ic
    $tile
}

function Update-Workshop {
    if (-not $ui.WsList) { return }
    $isFr = ([string]$script:LangTag -like 'fr*')
    if ($ui.WsSearchHint) { $ui.WsSearchHint.Visibility = if ($ui.WsSearch.Text) { 'Collapsed' } else { 'Visible' } }
    if ($ui.WsSearchClear) { $ui.WsSearchClear.Visibility = if ($ui.WsSearch.Text) { 'Visible' } else { 'Collapsed' } }
    if ($ui.WsPresetShare) { $ui.WsPresetShare.ToolTip = T 'ws.share.tip' }
    if ($ui.WsPresetImport) { $ui.WsPresetImport.ToolTip = T 'ws.import.tip' }

    # Category filter pills (including Installed quick filter)
    $ui.WsFilterRow.Children.Clear()
    foreach ($cat in @('all', 'installed', 'core', 'world', 'phone', 'visual', 'gameplay', 'tools')) {
        $p = New-Pill (T "ws.cat.$cat") 'wsCat' $cat ($script:WsCategory -eq $cat)
        $p.Add_Click({ param($s, $e) Invoke-Safe {
            $pickedCat = [string]$s.Tag
            $script:WsCategory = $pickedCat
            if ($pickedCat -eq 'all' -and $ui.WsSearch -and $ui.WsSearch.Text) { $ui.WsSearch.Text = '' }
            else { Update-Workshop }
        } })
        [void]$ui.WsFilterRow.Children.Add($p)
    }

    $ui.WsList.Children.Clear()
    $mods = @(Get-WorkshopCatalog 'mod' $vhome $repo)
    $instMap = Get-WorkshopInstalledMap $vhome
    $newsCache = Read-NewsCache
    $modsDir = $modsHome
    $q = ([string]$ui.WsSearch.Text).Trim().ToLowerInvariant()

    $totalOn = 0; $totalInst = 0
    $states = @{}
    $outdatedMods = @()
    foreach ($m in $mods) {
        $s0 = Get-WorkshopModState $m $modsDir $repo $vhome $instMap
        $states[$m.id] = $s0
        if ($s0.Installed) {
            $totalInst++
            $pTag0 = if ($m.releaseTag -and [string]$m.releaseTag -ne 'latest') { [string]$m.releaseTag } else { '' }
            $fe0 = if ($pTag0) { [pscustomobject]@{ sourceId = [string]$m.id; version = $pTag0; published = '' } } else { Get-LatestFeedEntry ([string]$m.id) $newsCache }
            $df0 = if ($s0.Enabled) { $s0.Active } else { $s0.Disabled }
            if (Test-WorkshopItemHasUpdate $true ([string]$s0.Version) ([string]$df0) $fe0) {
                $outdatedMods += $m
            }
        }
        if ($s0.Enabled) { $totalOn++ }
    }
    if ($ui.WsStatsText) { $ui.WsStatsText.Text = T 'ws.stats' $totalOn $totalInst $mods.Count }
    if ($ui.WsPresetRestore) {
        $savedPreset = @($script:State.savedModPreset | Where-Object { $_ })
        if ($savedPreset.Count -gt 0) {
            $ui.WsPresetRestore.Content = T 'ws.preset.restore' $savedPreset.Count
            $ui.WsPresetRestore.Visibility = 'Visible'
        } else {
            $ui.WsPresetRestore.Visibility = 'Collapsed'
        }
    }
    if ($ui.WsUpdateAll) {
        if ($outdatedMods.Count -gt 0) {
            $ui.WsUpdateAll.Content = T 'ws.btn.update_all' $outdatedMods.Count
            $ui.WsUpdateAll.Tag = $outdatedMods
            $ui.WsUpdateAll.Visibility = 'Visible'
        } else {
            $ui.WsUpdateAll.Tag = $null
            $ui.WsUpdateAll.Visibility = 'Collapsed'
        }
    }

    # Visual Featured Storefront Strip (shown on default 'all' view with no search filter)
    if ($ui.WsFeaturedSection -and $ui.WsFeaturedGrid) {
        $ui.WsFeaturedGrid.Children.Clear()
        $showFeat = ($script:WsCategory -eq 'all' -and -not $q)
        if ($showFeat) {
            $featSpecs = @(
                @{ Id = 'vicetwice';             TagKey = 'ws.featured.tag.vicetwice'; SubKey = 'ws.featured.sub.vicetwice'; Title = 'ViceTwice Co-op'; Accent = '#C838BDF8' },
                @{ Id = 'dws';                   TagKey = 'ws.featured.tag.dws';       SubKey = 'ws.featured.sub.dws';       Title = 'Neige & Saisons'; Accent = '#C8F43F7A' },
                @{ Id = 'spiderman-webshooters'; TagKey = 'ws.featured.tag.spiderman'; SubKey = 'ws.featured.sub.spiderman'; Title = 'Spider-Man';      Accent = '#C8F59E0B' },
                @{ Id = 'homestead';             TagKey = 'ws.featured.tag.homestead'; SubKey = 'ws.featured.sub.homestead'; Title = 'Homestead';       Accent = '#C810B981' }
            )
            $featAdded = 0
            foreach ($fs in $featSpecs) {
                $fm = $mods | Where-Object { $_.id -eq $fs.Id } | Select-Object -First 1
                if (-not $fm) { continue }
                $fst = $states[$fm.id]
                $fbmp = Get-ModThumbnailBitmap $fm.id
                $fCard = New-Object Windows.Controls.Border
                $fCard.CornerRadius = '13'; $fCard.Margin = $(if ($featAdded -eq 3) { '0,0,0,4' } else { '0,0,8,4' })
                $fCard.Background = Get-Brush '#98101626'
                $fCard.BorderBrush = Get-Brush $(if ($fst.Enabled) { '#77FF6B95' } else { '#32FFFFFF' })
                $fCard.BorderThickness = '1'; $fCard.ClipToBounds = $true

                $fStack = New-Object Windows.Controls.StackPanel
                $artGrid = New-Object Windows.Controls.Grid
                $artGrid.Height = 84
                if ($fbmp) {
                    $fImg = New-Object Windows.Controls.Image
                    $fImg.Source = $fbmp; $fImg.Stretch = 'UniformToFill'
                    [Windows.Media.RenderOptions]::SetBitmapScalingMode($fImg, [Windows.Media.BitmapScalingMode]::HighQuality)
                    [void]$artGrid.Children.Add($fImg)
                }
                $scrim = New-Object Windows.Shapes.Rectangle
                $sg = New-Object Windows.Media.LinearGradientBrush
                $sg.StartPoint = New-Object Windows.Point (0, 0); $sg.EndPoint = New-Object Windows.Point (0, 1)
                $sg.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#28080B14'), 0.0)))
                $sg.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#E80E1422'), 1.0)))
                $scrim.Fill = $sg
                [void]$artGrid.Children.Add($scrim)

                $tagPill = New-Object Windows.Controls.Border
                $tagPill.CornerRadius = '6'; $tagPill.Padding = '6,2'; $tagPill.Margin = '7,7,0,0'
                $tagPill.HorizontalAlignment = 'Left'; $tagPill.VerticalAlignment = 'Top'
                $tagPill.Background = Get-Brush $fs.Accent
                $tagPill.Child = New-Text (T $fs.TagKey) 8.5 '#FFFFFF' -Bold
                [void]$artGrid.Children.Add($tagPill)

                $stPill = New-Object Windows.Controls.Border
                $stPill.CornerRadius = '6'; $stPill.Padding = '6,2'; $stPill.Margin = '0,7,7,0'
                $stPill.HorizontalAlignment = 'Right'; $stPill.VerticalAlignment = 'Top'
                $stPill.Background = Get-Brush $(if ($fst.Enabled) { '#D810B981' } else { '#B80B0F1A' })
                $stTxt = if ($fst.Enabled) { T 'ws.badge.on' } else { "$($fm.sizeMB) Mo" }
                $stPill.Child = New-Text $stTxt 8.5 '#FFFFFF' -Bold
                [void]$artGrid.Children.Add($stPill)
                [void]$fStack.Children.Add($artGrid)

                $fBody = New-Object Windows.Controls.StackPanel
                $fBody.Margin = '10,6,10,9'
                $fTit = New-Text $(if ($isFr) { $fs.Title } else { ([string]$fm.name -replace '\s*\(.*$', '') }) 12 '#FFFFFF' -Bold
                $fTit.TextTrimming = 'CharacterEllipsis'
                [void]$fBody.Children.Add($fTit)
                $fSub = New-Text (T $fs.SubKey) 10 '#B4C0D6'
                $fSub.TextTrimming = 'CharacterEllipsis'; $fSub.Margin = '0,2,0,7'
                [void]$fBody.Children.Add($fSub)

                $fqid = "ws:mod:$($fm.id)"
                $fBusy = ($script:Install -and $script:Install.Id -eq $fqid) -or $script:InstallQueue.Contains($fqid)
                $fBtn = New-Object Windows.Controls.Button
                $fBtn.Style = $win.FindResource($(if ($fst.Enabled) { 'Ghost' } else { 'Primary' }))
                $fBtn.Padding = '8,4'; $fBtn.FontSize = 10.5; $fBtn.HorizontalAlignment = 'Stretch'
                $fBtn.IsEnabled = -not $fBusy
                $fBtn.Tag = @{ Mod = $fm; State = $fst }
                $fBtn.Content = if ($fBusy) { T 'install.working' } elseif ($fst.Enabled) { T 'ws.badge.on' } elseif ($fst.Installed -and $fst.CanToggle) { T 'ws.badge.on' } else { T 'ws.btn.install' ([int]$fm.sizeMB) }
                $fBtn.Add_Click({ param($s, $e) Invoke-Safe {
                    $info = $s.Tag; $m0 = $info.Mod; $st0 = $info.State
                    if ($st0.Installed -and $st0.CanToggle -and -not $st0.Enabled) {
                        [void](Set-WorkshopModEnabled $m0 $modsHome $repo $vhome $true)
                        $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
                        Update-All
                    } elseif (-not $st0.Installed) {
                        [void](Start-WorkshopInstall 'mod' $m0)
                    } else {
                        if ($ui.WsSearch) { $ui.WsSearch.Text = ([string]$m0.name -replace '\s*\(.*$', '') }
                    }
                } })
                [void]$fBody.Children.Add($fBtn)
                [void]$fStack.Children.Add($fBody)
                $fCard.Child = $fStack
                [void]$ui.WsFeaturedGrid.Children.Add($fCard)
                $featAdded++
            }
            $ui.WsFeaturedSection.Visibility = if ($featAdded -gt 0) { 'Visible' } else { 'Collapsed' }
        } else {
            $ui.WsFeaturedSection.Visibility = 'Collapsed'
        }
    }

    $shown = 0
    foreach ($m in $mods) {
        $st = $states[$m.id]
        if ($script:WsCategory -eq 'installed' -and -not $st.Installed) { continue }
        if ($script:WsCategory -notin @('all', 'installed') -and [string]$m.category -ne $script:WsCategory) { continue }
        $sum = if ($isFr -and $m.summaryFr) { [string]$m.summaryFr } else { [string]$m.summaryEn }
        if ($q) {
            $hay = ("$($m.name) $($m.id) $($m.category) $sum").ToLowerInvariant()
            if (-not $hay.Contains($q)) { continue }
        }
        $shown++
        $qid = "ws:mod:$($m.id)"
        $busy = ($script:Install -and $script:Install.Id -eq $qid) -or $script:InstallQueue.Contains($qid)
        $pinnedTag = if ($m.releaseTag -and [string]$m.releaseTag -ne 'latest') { [string]$m.releaseTag } else { '' }
        $feedEntry = if ($pinnedTag) { [pscustomobject]@{ sourceId = [string]$m.id; version = $pinnedTag; published = '' } } else { Get-LatestFeedEntry ([string]$m.id) $newsCache }
        $latestVer = if ($feedEntry -and $feedEntry.version) { [string]$feedEntry.version } else { '' }
        $modDiskFile = if ($st.Enabled) { $st.Active } else { $st.Disabled }
        $hasUpdate = Test-WorkshopItemHasUpdate ([bool]$st.Installed) ([string]$st.Version) ([string]$modDiskFile) $feedEntry

        $card = New-Object Windows.Controls.Border
        $card.Style = $win.FindResource('WsCard')
        if ($st.Enabled) { $card.BorderBrush = Get-Brush '#48FF6B95' }

        $grid = New-Object Windows.Controls.Grid
        $cIcon = New-Object Windows.Controls.ColumnDefinition; $cIcon.Width = 'Auto'; $grid.ColumnDefinitions.Add($cIcon)
        $grid.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $cRight = New-Object Windows.Controls.ColumnDefinition; $cRight.Width = 'Auto'; $grid.ColumnDefinitions.Add($cRight)

        $visTile = New-ModVisualTile ([string]$m.id) ([string]$m.category)
        [Windows.Controls.Grid]::SetColumn($visTile, 0)
        [void]$grid.Children.Add($visTile)

        $left = New-Object Windows.Controls.StackPanel
        [Windows.Controls.Grid]::SetColumn($left, 1)
        $hdr = New-Object Windows.Controls.WrapPanel
        [void]$hdr.Children.Add((New-Text ([string]$m.name) 13 '#FFFFFF' -Bold))
        [void]$hdr.Children.Add((New-Badge (T "ws.cat.$($m.category)") '#262B3A55' '#CBD5E1'))
        if ($st.Enabled) {
            [void]$hdr.Children.Add((New-Badge (T 'ws.badge.on') '#2A10B981' '#6EE7B7' '#5534D399'))
        } elseif ($st.NeedsSetup) {
            [void]$hdr.Children.Add((New-Badge (T 'ws.badge.needs_setup') '#38F59E0B' '#FDE68A' '#66F59E0B'))
        } elseif ($st.Installed) {
            [void]$hdr.Children.Add((New-Badge (T 'ws.badge.off') '#2A94A3B8' '#CBD5E1' '#4494A3B8'))
        } else {
            [void]$hdr.Children.Add((New-Badge (T 'ws.badge.missing') '#221E293B' '#94A3B8'))
        }
        if ($st.Installed -and $hasUpdate) {
            [void]$hdr.Children.Add((New-Badge (T 'ws.badge.update_avail' $latestVer) '#48F43F7A' '#FFD1DC' '#88FF6B95'))
        } elseif ($st.Installed -and $st.Version) {
            [void]$hdr.Children.Add((New-Badge (T 'ws.badge.uptodate' $st.Version) '#2610B981' '#A7F3D0' '#4434D399'))
        } elseif ($latestVer) {
            [void]$hdr.Children.Add((New-Badge $latestVer '#221E293B' '#CBD5E1'))
        }
        [void]$left.Children.Add($hdr)

        $sumTb = New-Text $sum 11.5 '#D5DFEE' -Wrap
        $sumTb.Margin = '0,4,12,0'
        [void]$left.Children.Add($sumTb)

        if ($st.NeedsSetup) {
            $setupRel = ([string]$m.primaryFile) -replace '/', '\'
            $setupHint = if ($setupRel -match '^(plugins|scripts)\\') { T 'ws.setup_hint_runner' $repo } else { T 'ws.setup_hint_mods' $modsDir }
            $setupTb = New-Text $setupHint 10.6 '#FDE68A' -Wrap
            $setupTb.Margin = '0,4,12,0'
            [void]$left.Children.Add($setupTb)
        }

        if ($m.deps -and $m.deps.Count -gt 0) {
            $depTb = New-Text (T 'ws.deps' (($m.deps) -join ', ')) 10.2 '#94A3B8' -Wrap
            $depTb.Margin = '0,3,0,0'
            [void]$left.Children.Add($depTb)
        }
        [void]$grid.Children.Add($left)

        $right = New-Object Windows.Controls.StackPanel
        $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'
        [Windows.Controls.Grid]::SetColumn($right, 2)

        if ($st.Installed -and $m.toggleable -and $st.CanToggle) {
            $cb = New-Object Windows.Controls.CheckBox
            $cb.Style = $win.FindResource('Switch'); $cb.IsChecked = [bool]$st.Enabled; $cb.Margin = '0,0,10,0'
            $cb.Tag = $m
            $cb.Add_Click({ param($s, $e) Invoke-Safe {
                $mod = $s.Tag; $want = [bool]$s.IsChecked
                if ($script:Running) {
                    $s.IsChecked = -not $want
                    [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'Launcher GTA VI', 'OK', 'Warning') | Out-Null
                    return
                }
                $toggled = Set-WorkshopModEnabled $mod $modsHome $repo $vhome $want
                if (-not $toggled) { $s.IsChecked = -not $want; Update-Workshop; return }
                $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
                $shortName = ([string]$mod.name -replace '\s*\(.*$', '')
                Show-ActionToast (T $(if ($want) { 'ws.toast_on' } else { 'ws.toast_off' }) $shortName)
                Update-All
            } })
            [void]$right.Children.Add($cb)
        }

        if ($st.NeedsSetup -and $st.Installer) {
            $setupBtn = New-Object Windows.Controls.Button
            $setupBtn.Style = $win.FindResource('Primary'); $setupBtn.Content = T 'ws.btn.run_setup'; $setupBtn.Margin = '0,0,6,0'; $setupBtn.Tag = $st.Installer
            $setupBtn.Add_Click({ param($s, $e) Invoke-Safe {
                if ($script:Running) {
                    [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'Launcher GTA VI', 'OK', 'Warning') | Out-Null
                    return
                }
                $instPath = [string]$s.Tag
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $instPath
                $psi.WorkingDirectory = Split-Path $instPath -Parent
                $psi.UseShellExecute = $true
                [void][System.Diagnostics.Process]::Start($psi)
            } })
            [void]$right.Children.Add($setupBtn)
        }

        $btn = New-Object Windows.Controls.Button
        $btn.Style = $win.FindResource($(if ((-not $st.Installed) -or ($hasUpdate -and -not ($st.NeedsSetup -and $st.Installer))) { 'Primary' } else { 'Ghost' }))
        $btn.Content = if ($busy) { T 'install.working' } elseif ($st.Installed) { T 'ws.btn.update' } else { T 'ws.btn.install' ([int]$m.sizeMB) }
        $btn.IsEnabled = -not $busy
        $btn.Margin = '0,0,6,0'; $btn.Tag = $m
        $btn.Add_Click({ param($s, $e) Invoke-Safe { [void](Start-WorkshopInstall 'mod' $s.Tag) } })
        [void]$right.Children.Add($btn)

        if ($st.Installed -and $m.installType -eq 'external-tool' -and (Test-Path -LiteralPath $st.Dir)) {
            $dirBtn = New-Object Windows.Controls.Button
            $dirBtn.Style = $win.FindResource('Ghost'); $dirBtn.Content = T 'ws.btn.open_dir'; $dirBtn.Margin = '0,0,6,0'; $dirBtn.Tag = $st.Dir
            $dirBtn.Add_Click({ param($s, $e) Start-Process explorer.exe ([string]$s.Tag) })
            [void]$right.Children.Add($dirBtn)
        }

        if ($m.url) {
            $urlBtn = New-Object Windows.Controls.Button
            $urlBtn.Style = $win.FindResource('Ghost'); $urlBtn.Content = T 'ws.btn.open_page'; $urlBtn.Tag = [string]$m.url
            $urlBtn.Add_Click({ param($s, $e) Start-Process ([string]$s.Tag) })
            [void]$right.Children.Add($urlBtn)
        }

        [void]$grid.Children.Add($right)
        $card.Child = $grid
        [void]$ui.WsList.Children.Add($card)
    }
    if ($shown -eq 0) {
        $empty = New-Text (T 'ws.empty') 12 '#94A3B8'
        $empty.Margin = '4,12,0,0'
        [void]$ui.WsList.Children.Add($empty)
    } elseif (-not $q) {
        Invoke-CardStagger $ui.WsList 8
    }
}

function Get-ActiveEngineInfo {
    $engines = @(Get-WorkshopCatalog 'engine' $vhome $repo | Where-Object { $_.category -eq 'engine' -and $_.installType -ne 'linux-only' })
    $instMap = Get-WorkshopInstalledMap $vhome
    $wantId = if ($script:State -and $script:State.activeEngine) { [string]$script:State.activeEngine } else { 'darner-liquid' }
    $pick = $engines | Where-Object { $_.id -eq $wantId } | Select-Object -First 1
    if ($pick) {
        $st = Get-EngineInstallState $pick $vhome $repo $instMap
        if ($st.Installed -or $pick.id -eq 'darner-liquid') {
            return @{ Id = [string]$pick.id; Eng = $pick; State = $st; ShortName = (([string]$pick.name -replace '\s*\(.*$', '').Trim()) }
        }
    }
    $fallback = $engines | Where-Object { $_.id -eq 'darner-liquid' } | Select-Object -First 1
    $fst = if ($fallback) { Get-EngineInstallState $fallback $vhome $repo $instMap } else { @{ Installed = [bool]$script:DarnerExe; Exe = $script:DarnerExe; Dir = $repo; Version = '' } }
    @{ Id = 'darner-liquid'; Eng = $fallback; State = $fst; ShortName = 'Darner Liquid' }
}

function Set-ActiveEngine([string]$engId) {
    if (-not $engId) { return }
    $script:State.activeEngine = $engId
    Save-State
    $info = Get-ActiveEngineInfo
    if ($info -and $info.Id -ne 'darner-liquid' -and $info.State.Installed) {
        $sr = Sync-WorkshopModsToEngine $info.Eng $info.State.Dir $modsHome $repo
        Show-ActionToast (T 'eng.toast_active_synced' $info.ShortName ($sr.ModsSynced + $sr.ViseSynced))
    } elseif ($info) {
        Show-ActionToast (T 'eng.toast_active' $info.ShortName)
    }
    Update-Home
    Update-Engines
}

function Start-ExternalEngine($eng, $st, [switch]$OpenConfig, [switch]$FromPlay) {
    if (-not $eng) { return }
    if ($eng.launchMode -eq 'liquid-native') {
        Show-Page 'home'
        if ($FromPlay) { Start-Game } else { Start-LaunchSequence }
        return
    }
    if (-not $st -or -not $st.Installed -or -not (Test-Path -LiteralPath $st.Exe -PathType Leaf)) {
        [void](Start-WorkshopInstall 'engine' $eng)
        return
    }
    $shortName = (([string]$eng.name -replace '\s*\(.*$', '').Trim())
    $syncRes = $null
    if ($eng.category -eq 'engine' -and $eng.installType -ne 'linux-only') {
        $syncRes = Sync-WorkshopModsToEngine $eng $st.Dir $modsHome $repo
        $extDirs = @(Find-ExternalEngineInstalls $eng $st.Dir)
        if ($extDirs.Count -gt 0) { Show-ActionToast (T 'eng.toast_external_copy' $shortName $extDirs[0]) '' 8 '#F59E0B' }
    }
    try {
        $directExe = if (-not $OpenConfig -and $eng.category -eq 'engine' -and $script:GameExe -and (Test-EngineReadyForDirectLaunch $eng $st.Dir)) { Resolve-EngineDirectExe $eng $st.Dir } else { '' }
        if ($directExe) {
            $rtDir = Get-EngineRuntimeDir $eng $st.Dir
            $console = if ($script:Plan -and $script:Plan.Profile -and $script:Plan.Profile.console -eq 'series-s') { 'series-s' } else { 'series-x' }
            $argLine = "run `"$($script:GameExe)`" --execute --console $console"
            $savedModsEnv = [Environment]::GetEnvironmentVariable('LARP_MODS_DIR', 'Process')
            try {
                if ($eng.id -ne 'darner-official' -and (Test-Path -LiteralPath (Join-Path $rtDir 'mods') -PathType Container)) {
                    Set-EnvValue 'LARP_MODS_DIR' (Join-Path $rtDir 'mods')
                }
                $proc = Start-Process -FilePath $directExe -ArgumentList $argLine -WorkingDirectory $rtDir -PassThru
            } finally {
                Set-EnvValue 'LARP_MODS_DIR' $savedModsEnv
            }
            $script:Running = @{ Proc = $proc; Started = (Get-Date); Preload = $false; Key = $null; Gone = 0; External = $true; EngineName = $shortName }
            Send-ViceHubStatsPing 'play' ([string]$eng.id)
            Set-HeroPaused $true
            Sync-DiscordPresence
            Update-DiscordUi
            $ui.HomeStatus.Text = T 'play.started_engine' $shortName
            $script:StatusHeld = $true
            Update-Home
            return
        }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $st.Exe
        $psi.WorkingDirectory = $st.Dir
        $psi.UseShellExecute = $true
        if ($eng.launchMode -eq 'darner-cli' -and $script:GameExe) {
            $psi.Arguments = "run `"$($script:GameExe)`" --execute --console series-x"
        }
        [void][System.Diagnostics.Process]::Start($psi)
        if ($syncRes -and ($syncRes.ModsSynced + $syncRes.ViseSynced) -gt 0 -and -not $OpenConfig) {
            Show-ActionToast (T 'eng.toast_setup_synced' $shortName)
        }
    } catch {
        Show-Message (T 'eng.launch_err' $_.Exception.Message) 'Warning'
    }
}

function New-EngineVisualTile([string]$engId) {
    $spec = switch ($engId) {
        'darner-liquid'    { @{ Bg = '#4CF43F7A'; Rim = '#88FF8A54'; Fg = '#FFE4EE'; Glyph = [char]0xE945 } }
        'darner-official'  { @{ Bg = '#3A6366F1'; Rim = '#66818CF8'; Fg = '#C7D2FE'; Glyph = [char]0xE950 } }
        'larp-more-better' { @{ Bg = '#3EF59E0B'; Rim = '#77FCD34D'; Fg = '#FEF08A'; Glyph = [char]0xE945 } }
        'tequila'          { @{ Bg = '#3AF59E0B'; Rim = '#66FBBF24'; Fg = '#FDE68A'; Glyph = [char]0xE734 } }
        'vodka'            { @{ Bg = '#3A06B6D4'; Rim = '#6622D3EE'; Fg = '#A5F3FC'; Glyph = [char]0xEC4A } }
        'vodka-rdna'       { @{ Bg = '#3AEF4444'; Rim = '#66F87171'; Fg = '#FECACA'; Glyph = [char]0xE945 } }
        'vodka-legacy'     { @{ Bg = '#3A8B5CF6'; Rim = '#66A78BFA'; Fg = '#DDD6FE'; Glyph = [char]0xEA18 } }
        'pengvin'          { @{ Bg = '#3414B8A6'; Rim = '#662DD4BF'; Fg = '#99F6E4'; Glyph = [char]0xE756 } }
        default            { @{ Bg = '#3410B981'; Rim = '#5534D399'; Fg = '#A7F3D0'; Glyph = [char]0xE74E } }
    }
    $tile = New-Object Windows.Controls.Border
    $tile.Width = 46; $tile.Height = 46; $tile.CornerRadius = '12'
    $tile.Margin = '0,0,13,0'; $tile.VerticalAlignment = 'Center'
    $tile.Background = Get-Brush $spec.Bg
    $tile.BorderBrush = Get-Brush $spec.Rim; $tile.BorderThickness = '1'
    $ic = New-Object Windows.Controls.TextBlock
    $ic.Text = [string]$spec.Glyph; $ic.FontFamily = New-Object Windows.Media.FontFamily 'Segoe MDL2 Assets'
    $ic.FontSize = 19; $ic.Foreground = Get-Brush $spec.Fg
    $ic.HorizontalAlignment = 'Center'; $ic.VerticalAlignment = 'Center'
    $tile.Child = $ic
    $tile
}

function Update-Engines {
    if (-not $ui.EngList) { return }
    $isFr = ([string]$script:LangTag -like 'fr*')
    $engines = @(Get-WorkshopCatalog 'engine' $vhome $repo)
    $instMap = Get-WorkshopInstalledMap $vhome
    $recId = Get-RecommendedEngineId $script:Pc
    $recEng = $engines | Where-Object { $_.id -eq $recId } | Select-Object -First 1

    # Hardware recommendation banner
    $gpuName = if ($script:Pc -and $script:Pc.Gpu -and $script:Pc.Gpu.Name) { [string]$script:Pc.Gpu.Name } else { 'GPU' }
    $vramGB = if ($script:Pc -and $script:Pc.Gpu -and $script:Pc.Gpu.VramMB) { [math]::Round($script:Pc.Gpu.VramMB / 1024.0, 1) } else { 0 }
    $ramGB = if ($script:Pc -and $script:Pc.RamGB) { [int]$script:Pc.RamGB } else { 0 }
    $recName = if ($recEng) { [string]$recEng.name } else { $recId }
    $recShort = ($recName -replace '\s*\(.*$', '').Trim()
    $ui.EngRecText.Text = T 'eng.rec_line' $recName $gpuName $vramGB $ramGB
    $ui.EngRecBtn.Tag = $recEng
    if ($recEng) {
        $recSt = Get-EngineInstallState $recEng $vhome $repo $instMap
        $ui.EngRecBtn.Content = if ($recSt.Installed) { T 'eng.rec_cta_launch' $recShort } else { T 'eng.rec_cta_install' $recShort }
    } else {
        $ui.EngRecBtn.Content = T 'eng.rec_cta'
    }

    # 12-RPF + 5-DLL game folder check
    if (-not $script:GameExe) {
        $ui.EngGameStatus.Text = T 'eng.game_missing'
        $ui.EngGameStatus.Foreground = Get-Brush '#FBBF24'
    } else {
        $chk = Test-GameRpfPack $script:GameExe
        if ($chk.Ok) {
            $ui.EngGameStatus.Text = T 'eng.game_ok' $chk.FoundRpf
            $ui.EngGameStatus.Foreground = Get-Brush '#6EE7B7'
        } else {
            $missCnt = $chk.MissingRpf.Count + $chk.MissingCore.Count
            $ui.EngGameStatus.Text = T 'eng.game_warn' $chk.FoundRpf $missCnt
            $ui.EngGameStatus.Foreground = Get-Brush '#FBBF24'
        }
    }

    $ui.EngList.Children.Clear()
    $newsCache = Read-NewsCache
    foreach ($eng in $engines) {
        $st = Get-EngineInstallState $eng $vhome $repo $instMap
        $isRec = ([string]$eng.id -eq $recId)
        $qid = "ws:engine:$($eng.id)"
        $busy = ($script:Install -and $script:Install.Id -eq $qid) -or $script:InstallQueue.Contains($qid)
        $feedEntry = Get-LatestFeedEntry ([string]$eng.id) $newsCache
        $latestVer = if ($feedEntry -and $feedEntry.version) { [string]$feedEntry.version } else { '' }
        $hasUpdate = ([string]$eng.id -ne 'darner-liquid') -and (Test-WorkshopItemHasUpdate ([bool]$st.Installed) ([string]$st.Version) ([string]$st.Exe) $feedEntry)

        $card = New-Object Windows.Controls.Border
        $card.Style = $win.FindResource('WsCard')
        $card.Padding = '15,12'; $card.Margin = '0,0,0,10'
        if ($isRec) { $card.BorderBrush = Get-Brush '#77FF6B95' }

        $grid = New-Object Windows.Controls.Grid
        $cIcon = New-Object Windows.Controls.ColumnDefinition; $cIcon.Width = 'Auto'; $grid.ColumnDefinitions.Add($cIcon)
        $grid.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $cRight = New-Object Windows.Controls.ColumnDefinition; $cRight.Width = 'Auto'; $grid.ColumnDefinitions.Add($cRight)

        $eTile = New-EngineVisualTile ([string]$eng.id)
        [Windows.Controls.Grid]::SetColumn($eTile, 0)
        [void]$grid.Children.Add($eTile)

        $left = New-Object Windows.Controls.StackPanel
        [Windows.Controls.Grid]::SetColumn($left, 1)
        $isLinuxOnly = ([string]$eng.installType -eq 'linux-only')
        $activeEngId = (Get-ActiveEngineInfo).Id
        $isActiveEng = ([string]$eng.id -eq $activeEngId)
        $hdr = New-Object Windows.Controls.WrapPanel
        [void]$hdr.Children.Add((New-Text ([string]$eng.name) 13.5 '#FFFFFF' -Bold))
        if ($isRec) { [void]$hdr.Children.Add((New-Badge (T 'eng.badge.rec') '#44F43F7A' '#FFD1DC' '#88FF6B95')) }
        if ($isLinuxOnly) { [void]$hdr.Children.Add((New-Badge (T 'eng.badge.linux_only') '#40F59E0B' '#FDE68A' '#77FBBF24')) }
        if ($eng.category -eq 'tool') { [void]$hdr.Children.Add((New-Badge (T 'eng.badge.tool') '#3038BDF8' '#BAE6FD' '#5538BDF8')) }
        if (-not $isLinuxOnly -and $st.Installed) {
            $bLbl = if ($isActiveEng) { T 'eng.badge.active' } elseif ($st.Version) { T 'ws.badge.uptodate' $st.Version } else { T 'eng.badge.installed' }
            [void]$hdr.Children.Add((New-Badge $bLbl '#2A10B981' '#6EE7B7' '#5534D399'))
            if ($hasUpdate) { [void]$hdr.Children.Add((New-Badge (T 'ws.badge.update_avail' $latestVer) '#48F43F7A' '#FFD1DC' '#88FF6B95')) }
        } elseif ($latestVer) {
            [void]$hdr.Children.Add((New-Badge $latestVer '#242B3A55' '#CBD5E1'))
        }
        [void]$left.Children.Add($hdr)

        $sum = if ($isFr -and $eng.summaryFr) { [string]$eng.summaryFr } else { [string]$eng.summaryEn }
        $sumTb = New-Text $sum 11.5 '#D5DFEE' -Wrap
        $sumTb.Margin = '0,5,12,0'
        [void]$left.Children.Add($sumTb)

        $who = if ($isFr -and $eng.recommendedFor) { [string]$eng.recommendedFor } else { [string]$eng.recommendedForEn }
        if ($who) {
            $whoTb = New-Text (T 'eng.for_who' $who) 10.5 '#94A3B8' -Wrap
            $whoTb.Margin = '0,3,12,0'
            [void]$left.Children.Add($whoTb)
        }
        [void]$grid.Children.Add($left)

        $right = New-Object Windows.Controls.StackPanel
        $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'
        [Windows.Controls.Grid]::SetColumn($right, 2)

        if (-not $isLinuxOnly) {
            if ($st.Installed) {
                $launchBtn = New-Object Windows.Controls.Button
                $launchBtn.Style = $win.FindResource('Primary'); $launchBtn.Content = T 'eng.btn.launch'; $launchBtn.Margin = '0,0,6,0'
                $launchBtn.Tag = @{ Eng = $eng; St = $st }
                $launchBtn.Add_Click({ param($s, $e) Invoke-Safe { Start-ExternalEngine $s.Tag.Eng $s.Tag.St } })
                [void]$right.Children.Add($launchBtn)

                if ($eng.category -eq 'engine' -and -not $isActiveEng) {
                    $defBtn = New-Object Windows.Controls.Button
                    $defBtn.Style = $win.FindResource('Ghost'); $defBtn.Content = T 'eng.btn.set_default'; $defBtn.Margin = '0,0,6,0'
                    $defBtn.Tag = [string]$eng.id
                    $defBtn.Add_Click({ param($s, $e) Invoke-Safe { Set-ActiveEngine ([string]$s.Tag) } })
                    [void]$right.Children.Add($defBtn)
                }

                if ($eng.launchMode -eq 'gui-launcher') {
                    $cfgBtn = New-Object Windows.Controls.Button
                    $cfgBtn.Style = $win.FindResource('Ghost'); $cfgBtn.Content = T 'eng.btn.config'; $cfgBtn.Margin = '0,0,6,0'
                    $cfgBtn.Tag = @{ Eng = $eng; St = $st }
                    $cfgBtn.Add_Click({ param($s, $e) Invoke-Safe { Start-ExternalEngine $s.Tag.Eng $s.Tag.St -OpenConfig } })
                    [void]$right.Children.Add($cfgBtn)
                }
            }

            $instBtn = New-Object Windows.Controls.Button
            $instBtn.Style = $win.FindResource($(if ($st.Installed) { 'Ghost' } else { 'Primary' }))
            $instBtn.Content = if ($busy) { T 'install.working' } elseif ($st.Installed) { T 'eng.btn.update' } else { T 'eng.btn.install' ([int]$eng.sizeMB) }
            $instBtn.IsEnabled = -not $busy; $instBtn.Margin = '0,0,6,0'; $instBtn.Tag = $eng
            $instBtn.Add_Click({ param($s, $e) Invoke-Safe { [void](Start-WorkshopInstall 'engine' $s.Tag) } })
            [void]$right.Children.Add($instBtn)

            if ($st.Installed -and (Test-Path -LiteralPath $st.Dir)) {
                $dirBtn = New-Object Windows.Controls.Button
                $dirBtn.Style = $win.FindResource('Ghost'); $dirBtn.Content = T 'eng.btn.open_dir'; $dirBtn.Margin = '0,0,6,0'; $dirBtn.Tag = $st.Dir
                $dirBtn.Add_Click({ param($s, $e) Start-Process explorer.exe ([string]$s.Tag) })
                [void]$right.Children.Add($dirBtn)
            }
        }

        if ($eng.url) {
            $urlBtn = New-Object Windows.Controls.Button
            $urlBtn.Style = $win.FindResource('Ghost'); $urlBtn.Content = if ($isLinuxOnly) { T 'eng.btn.linux_page' } else { T 'eng.btn.open_page' }; $urlBtn.Tag = [string]$eng.url
            $urlBtn.Add_Click({ param($s, $e) Start-Process ([string]$s.Tag) })
            [void]$right.Children.Add($urlBtn)
        }

        [void]$grid.Children.Add($right)
        $card.Child = $grid
        [void]$ui.EngList.Children.Add($card)
    }
    Invoke-CardStagger $ui.EngList 8
}

function Read-NewsCache {
    $p = Join-Path $vhome 'news-cache.json'
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    try { (Get-Content -LiteralPath $p -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json } catch { $null }
}

$script:EcoModUpdates = 0
$script:EcoEngUpdates = 0
$script:EcoUnreadNews = 0

function Sync-EcosystemNotifications([switch]$AllowToast) {
    $cache = Read-NewsCache
    $mods = @(Get-WorkshopCatalog 'mod' $vhome $repo)
    $engs = @(Get-WorkshopCatalog 'engine' $vhome $repo)
    $instMap = Get-WorkshopInstalledMap $vhome
    $modsDir = $modsHome

    $modUpdList = @()
    foreach ($m in $mods) {
        $st = Get-WorkshopModState $m $modsDir $repo $vhome $instMap
        if (-not $st.Installed) { continue }
        $pinnedTag = if ($m.releaseTag -and [string]$m.releaseTag -ne 'latest') { [string]$m.releaseTag } else { '' }
        $fe = if ($pinnedTag) { [pscustomobject]@{ sourceId = [string]$m.id; version = $pinnedTag; published = '' } } else { Get-LatestFeedEntry ([string]$m.id) $cache }
        $df = if ($st.Enabled) { $st.Active } else { $st.Disabled }
        if (Test-WorkshopItemHasUpdate $true ([string]$st.Version) ([string]$df) $fe) {
            $modUpdList += [pscustomobject]@{ Id = [string]$m.id; Name = [string]$m.name; Version = [string]$fe.version; TargetPage = 'workshop' }
        }
    }

    $engUpdList = @()
    foreach ($e in $engs) {
        if ([string]$e.id -eq 'darner-liquid') { continue }
        $st = Get-EngineInstallState $e $vhome $repo $instMap
        if (-not $st.Installed) { continue }
        $fe = Get-LatestFeedEntry ([string]$e.id) $cache
        if (Test-WorkshopItemHasUpdate $true ([string]$st.Version) ([string]$st.Exe) $fe) {
            $engUpdList += [pscustomobject]@{ Id = [string]$e.id; Name = [string]$e.name; Version = [string]$fe.version; TargetPage = 'engines' }
        }
    }

    $unreadNews = 0
    $seenAt = [string]$script:State.newsSeenAt
    if ($cache -and $cache.items -and $seenAt) {
        try {
            $seenDt = [DateTimeOffset]::Parse($seenAt)
            foreach ($it in $cache.items) {
                if ($it.published) {
                    try { if ([DateTimeOffset]::Parse([string]$it.published) -gt $seenDt) { $unreadNews++ } } catch { }
                }
            }
        } catch { }
    }

    $script:EcoModUpdates = $modUpdList.Count
    $script:EcoEngUpdates = $engUpdList.Count
    $script:EcoUnreadNews = $unreadNews

    if ($ui.NavWorkshop) {
        $bw = T 'nav.workshop'
        $ui.NavWorkshop.Content = if ($modUpdList.Count -gt 0) { "$bw ($($modUpdList.Count))" } else { $bw }
    }
    if ($ui.NavEngines) {
        $be = T 'nav.engines'
        $ui.NavEngines.Content = if ($engUpdList.Count -gt 0) { "$be ($($engUpdList.Count))" } else { $be }
    }
    if ($ui.NavNews) {
        $bn = T 'nav.news'
        $ui.NavNews.Content = if ($unreadNews -gt 0) { "$bn ($unreadNews)" } else { $bn }
    }

    $totalUpd = $modUpdList.Count + $engUpdList.Count
    if ($ui.TopBell) {
        if ($script:UpdateAvailable) {
            $ui.TopBell.Foreground = Get-Brush '#FF6B95'
            $ui.TopBell.ToolTip = $script:UpdateAvailable
        } elseif (($totalUpd + $unreadNews) -gt 0) {
            $ui.TopBell.Foreground = Get-Brush '#FF6B95'
            $ui.TopBell.ToolTip = T 'notif.bell_active' $totalUpd $unreadNews
        } else {
            $ui.TopBell.Foreground = Get-Brush '#F4F7FC'
            $ui.TopBell.ToolTip = T 'home.bell_tip'
        }
    }

    if (-not $AllowToast -or $Snapshot -or $script:Running -or -not $cache -or -not $cache.items) { return }

    $seenFeeds = @{}
    if ($script:State.seenFeedVersions) {
        if ($script:State.seenFeedVersions -is [hashtable]) {
            foreach ($k in $script:State.seenFeedVersions.Keys) { $seenFeeds[[string]$k] = [string]$script:State.seenFeedVersions[$k] }
        } else {
            foreach ($p in $script:State.seenFeedVersions.PSObject.Properties) { $seenFeeds[$p.Name] = [string]$p.Value }
        }
    }
    $notifiedUpd = @{}
    if ($script:State.notifiedItemUpdates) {
        if ($script:State.notifiedItemUpdates -is [hashtable]) {
            foreach ($k in $script:State.notifiedItemUpdates.Keys) { $notifiedUpd[[string]$k] = [string]$script:State.notifiedItemUpdates[$k] }
        } else {
            foreach ($p in $script:State.notifiedItemUpdates.PSObject.Properties) { $notifiedUpd[$p.Name] = [string]$p.Value }
        }
    }

    $isFirstSeed = ($seenFeeds.Count -eq 0)
    $stateDirty = $false
    $freshReleases = @()
    foreach ($it in $cache.items) {
        $sid = [string]$it.sourceId
        $ver = [string]$it.version
        if (-not $sid -or -not $ver) { continue }
        $prev = if ($seenFeeds.ContainsKey($sid)) { [string]$seenFeeds[$sid] } else { '' }
        if ((Normalize-VersionTag $prev) -ne (Normalize-VersionTag $ver)) {
            $freshReleases += $it
            $seenFeeds[$sid] = $ver
            $stateDirty = $true
        }
    }

    $allUpd = @($modUpdList + $engUpdList)
    $unseenInstalledUpd = @()
    foreach ($u in $allUpd) {
        $prevU = if ($notifiedUpd.ContainsKey($u.Id)) { [string]$notifiedUpd[$u.Id] } else { '' }
        if ((Normalize-VersionTag $prevU) -ne (Normalize-VersionTag $u.Version)) {
            $unseenInstalledUpd += $u
            $notifiedUpd[$u.Id] = $u.Version
            $stateDirty = $true
        }
    }

    if ($isFirstSeed -and -not $script:State.newsSeenAt) {
        $script:State.newsSeenAt = [DateTimeOffset]::UtcNow.ToString('o')
        $stateDirty = $true
    }

    if ($stateDirty) {
        $script:State.seenFeedVersions = $seenFeeds
        $script:State.notifiedItemUpdates = $notifiedUpd
        Save-State
    }

    if ($unseenInstalledUpd.Count -gt 0) {
        $first = $unseenInstalledUpd[0]
        $short = ($first.Name -replace '\s*\(.*$', '').Trim()
        $msg = if ($unseenInstalledUpd.Count -eq 1) {
            T 'notif.ws_update_one' $short $first.Version
        } else {
            T 'notif.ws_update_many' $short $first.Version ($unseenInstalledUpd.Count - 1)
        }
        Show-ActionToast $msg $first.TargetPage 6.8 '#FF6B95'
    } elseif ((-not $isFirstSeed) -and $freshReleases.Count -gt 0) {
        $first = $freshReleases[0]
        $short = ([string]$first.sourceName -replace '\s*\(.*$', '').Trim()
        $msg = if ($freshReleases.Count -eq 1) {
            T 'notif.news_one' $short ([string]$first.version)
        } else {
            T 'notif.news_many' $short ([string]$first.version) ($freshReleases.Count - 1)
        }
        Show-ActionToast $msg 'news' 6.2 '#38BDF8'
    }
}

function Update-NewsBadge { Sync-EcosystemNotifications }

function Start-NewsCheck([switch]$Force) {
    if ($script:NewsJob) { return }
    if ($Force -and (([DateTime]::UtcNow - $script:NewsLastRefresh).TotalSeconds -lt 15)) { return }
    $scriptPath = Join-Path $PSScriptRoot 'get-news.ps1'
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { return }
    Initialize-Home
    $cachePath = Join-Path $vhome 'news-cache.json'
    $catDir = Join-Path $repo 'catalogs'
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$scriptPath`"", '-CachePath', "`"$cachePath`"", '-CatalogDir', "`"$catDir`"")
    if ($Force) { $args += '-Force'; $script:NewsLastRefresh = [DateTime]::UtcNow }
    try {
        $proc = Start-Process -FilePath $psExe -ArgumentList $args -WindowStyle Hidden -PassThru
        $script:NewsJob = $proc
        if ($Force -and $ui.NewsMeta) { $ui.NewsMeta.Text = T 'news.refreshing' }
        if ($Force -and $ui.NewsRefreshBtn) { $ui.NewsRefreshBtn.IsEnabled = $false }
    } catch { $script:NewsJob = $null }
}

function Watch-NewsCheck {
    if (-not $script:NewsJob) { return }
    if (-not $script:NewsJob.HasExited) { return }
    $script:NewsJob = $null
    if ($ui.NewsRefreshBtn) { $ui.NewsRefreshBtn.IsEnabled = $true }
    Sync-EcosystemNotifications -AllowToast
    if ($script:Page -eq 'news') { Update-News }
    elseif ($script:Page -eq 'workshop') { Update-Workshop }
    elseif ($script:Page -eq 'engines') { Update-Engines }
}

function Update-News {
    if (-not $ui.NewsList) { return }
    $ui.NewsFilterRow.Children.Clear()
    foreach ($f in @('all', 'engine', 'mod')) {
        $p = New-Pill (T "news.cat.$f") 'newsFilter' $f ($script:NewsFilter -eq $f)
        $p.Add_Click({ param($s, $e) Invoke-Safe { $script:NewsFilter = [string]$s.Tag; Update-News } })
        [void]$ui.NewsFilterRow.Children.Add($p)
    }

    $cache = Read-NewsCache
    if ($cache -and $cache.fetchedAt) {
        $when = [string]$cache.fetchedAt
        try { $when = ([DateTimeOffset]::Parse($when)).ToLocalTime().ToString('dd/MM/yyyy HH:mm') } catch { }
        $ui.NewsMeta.Text = T 'news.updated' $when ([int]$cache.sourcesOk) (@($cache.items).Count)
    } else {
        $ui.NewsMeta.Text = T 'news.never'
    }

    $ui.NewsList.Children.Clear()
    $isFr = ([string]$script:LangTag -like 'fr*')
    if ($isFr -and $cache -and ([int]$cache.schema -lt 2)) { Start-NewsCheck }
    $catSumFr = @{}
    if ($isFr) {
        foreach ($ce in (Get-WorkshopCatalog 'engine' $vhome $repo)) { if ($ce.id -and $ce.summaryFr) { $catSumFr[[string]$ce.id] = [string]$ce.summaryFr } }
        foreach ($cm in (Get-WorkshopCatalog 'mod' $vhome $repo)) { if ($cm.id -and $cm.summaryFr) { $catSumFr[[string]$cm.id] = [string]$cm.summaryFr } }
    }
    $items = if ($cache -and $cache.items) { @($cache.items) } else { @() }
    $shown = 0
    foreach ($it in $items) {
        if ($script:NewsFilter -ne 'all' -and [string]$it.kind -ne $script:NewsFilter) { continue }
        $shown++
        $isEng = ([string]$it.kind -eq 'engine')
        $card = New-Object Windows.Controls.Border
        $card.Style = $win.FindResource('WsCard')
        if ($isEng) { $card.BorderBrush = Get-Brush '#44FF6B95' }

        $grid = New-Object Windows.Controls.Grid
        $cIcon = New-Object Windows.Controls.ColumnDefinition; $cIcon.Width = 'Auto'; $grid.ColumnDefinitions.Add($cIcon)
        $grid.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $cRight = New-Object Windows.Controls.ColumnDefinition; $cRight.Width = 'Auto'; $grid.ColumnDefinitions.Add($cRight)

        $eTile = New-EngineVisualTile ([string]$eng.id)
        [Windows.Controls.Grid]::SetColumn($eTile, 0)
        [void]$grid.Children.Add($eTile)

        $left = New-Object Windows.Controls.StackPanel
        [Windows.Controls.Grid]::SetColumn($left, 1)
        $hdr = New-Object Windows.Controls.WrapPanel
        $kindBg = if ($isEng) { '#40F43F7A' } else { '#300EA5E9' }
        $kindFg = if ($isEng) { '#FFD1DC' } else { '#BAE6FD' }
        $b = New-Badge (T "news.kind.$($it.kind)") $kindBg $kindFg
        $b.Margin = '0,0,8,0'
        [void]$hdr.Children.Add($b)
        [void]$hdr.Children.Add((New-Text ([string]$it.sourceName) 12.5 '#FFFFFF' -Bold))
        if ($it.version) {
            [void]$hdr.Children.Add((New-Badge ([string]$it.version) '#2A10B981' '#A7F3D0' '#4434D399'))
        }
        $dtStr = ''
        if ($it.published) { try { $dtStr = ([DateTimeOffset]::Parse([string]$it.published)).ToLocalTime().ToString('dd/MM/yyyy') } catch { $dtStr = [string]$it.published } }
        if ($dtStr) {
            $dtTb = New-Text ("  |  " + $dtStr) 11 '#94A3B8'
            $dtTb.VerticalAlignment = 'Center'
            [void]$hdr.Children.Add($dtTb)
        }
        [void]$left.Children.Add($hdr)

        $dispTitle = if ($isFr -and $it.titleFr) { [string]$it.titleFr } else { [string]$it.title }
        $tTb = New-Text $dispTitle 12 '#F8FAFC' -Bold -Wrap
        $tTb.Margin = '0,4,12,0'
        [void]$left.Children.Add($tTb)

        $dispSum = if ($isFr -and $it.summaryFr) {
            [string]$it.summaryFr
        } elseif ($isFr -and $catSumFr.ContainsKey([string]$it.sourceId)) {
            [string]$catSumFr[[string]$it.sourceId]
        } else {
            [string]$it.summary
        }
        if ($dispSum) {
            $sTb = New-Text $dispSum 11 '#B6C3D8' -Wrap
            $sTb.Margin = '0,3,12,0'
            [void]$left.Children.Add($sTb)
        }
        [void]$grid.Children.Add($left)

        $actions = New-Object Windows.Controls.StackPanel
        $actions.Orientation = 'Horizontal'; $actions.VerticalAlignment = 'Center'
        [Windows.Controls.Grid]::SetColumn($actions, 1)
        if ($it.sourceId) {
            $jumpBtn = New-Object Windows.Controls.Button
            $jumpBtn.Style = $win.FindResource('Ghost')
            $jumpBtn.Content = if ($isEng) { T 'news.open_engines' } else { T 'news.open_workshop' }
            $jumpBtn.Margin = '0,0,6,0'
            $jumpBtn.Tag = @{ Kind = [string]$it.kind; Name = (([string]$it.sourceName -replace '\s*\(.*$', '').Trim()) }
            $jumpBtn.Add_Click({ param($s, $e) Invoke-Safe {
                $t = $s.Tag
                if ($t.Kind -eq 'engine') { Show-Page 'engines' }
                else {
                    $script:WsCategory = 'all'
                    if ($ui.WsSearch) { $ui.WsSearch.Text = [string]$t.Name }
                    Show-Page 'workshop'
                }
            } })
            [void]$actions.Children.Add($jumpBtn)
        }
        if ($it.url) {
            $btn = New-Object Windows.Controls.Button
            $btn.Style = $win.FindResource('Ghost'); $btn.Content = T 'news.open'; $btn.Tag = [string]$it.url
            $btn.Add_Click({ param($s, $e) Start-Process ([string]$s.Tag) })
            [void]$actions.Children.Add($btn)
        }
        [void]$grid.Children.Add($actions)
        $card.Child = $grid
        [void]$ui.NewsList.Children.Add($card)
    }
    if ($shown -eq 0) {
        $empty = New-Text (T 'news.empty') 12 '#94A3B8'
        $empty.Margin = '4,12,0,0'
        [void]$ui.NewsList.Children.Add($empty)
    } else {
        Invoke-CardStagger $ui.NewsList 8
    }
    Update-NewsBadge
}

function Set-Language([string]$tag) {
    $script:State.language = $tag
    Save-State
    Import-Messages $tag
    Update-All
}

function Update-All {
    $script:Building = $true
    try { Set-StaticTexts $win } finally { $script:Building = $false }
    $script:Plan = Get-Plan $script:Pc $script:GameExe $script:DarnerExe
    Update-Side; Update-Home; Update-Auto; Update-Settings
    $script:Building = $true
    try { Update-System } finally { $script:Building = $false }
    if ($script:Page -eq 'stats') { Update-Stats }
    if ($script:Page -eq 'workshop') { Update-Workshop }
    if ($script:Page -eq 'engines') { Update-Engines }
    if ($script:Page -eq 'news') { Update-News }
    if ($script:Page -eq 'gallery') { Update-Gallery }
    Update-InstallUi
    if ($ui.TopCinema) { $ui.TopCinema.ToolTip = T 'home.cinema_tip' }
    if ($ui.TopPreview) { $ui.TopPreview.ToolTip = T 'home.preview_tip' }
    if ($ui.TopTheme) { $ui.TopTheme.ToolTip = T 'home.theme_tip' }
    if ($ui.TopFolder) { $ui.TopFolder.ToolTip = T 'home.folder_tip' }
    if ($ui.TopFullscreen) { $ui.TopFullscreen.ToolTip = if ($script:IsFullscreen) { T 'top.windowed' } else { T 'top.fullscreen' } }
    if ($ui.HeroProfilePill) { $ui.HeroProfilePill.ToolTip = T 'home.profile_tip' }
    Move-TabIndicator $script:Page -Instant
    Sync-EcosystemNotifications
    Update-SceneTooltip
    Update-AudioButton
}

function Update-Pc([switch]$ForceHardware) {
    Set-Busy (T 'busy.detect')
    try {
        $script:Pc = Get-Pc $script:GameExe $script:DarnerExe -ForceHardware:$ForceHardware
        $script:PreloadKey = $null
        Start-GameSize
    } finally { Set-Busy '' }
}

# The game folder's size, counted on another thread (a big folder takes some seconds).
function Start-GameSize {
    $script:GameSizeGB = $null
    if (-not $script:GameExe) { return }
    $dir = Split-Path $script:GameExe -Parent
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({ param($d) $sum = 0L; try { foreach ($f in [IO.Directory]::EnumerateFiles($d, '*', 'AllDirectories')) { try { $sum += (New-Object IO.FileInfo $f).Length } catch { } } } catch { }; $sum }).AddArgument($dir)
    $script:SizeJob = @{ Ps = $ps; Handle = $ps.BeginInvoke() }
}

# ---------------------------------------------------------------------------------------------------------------
# Auto-config and the start
# ---------------------------------------------------------------------------------------------------------------
function Invoke-AutoConfig {
    if (-not $script:DarnerExe) { Show-Message (Get-NoDarnerText) 'Warning'; Show-Page 'system'; return }
    Set-Busy (T 'busy.auto')
    try {
        $rig = Get-RigKeys $script:DarnerExe 'apply'
        $script:State.auto = $true
        $script:State.config = $null
        $script:State.profile = $null
        $script:State.packs = @{}
        $script:State.appliedAt = (Get-Date).ToString('o', $inv)
        $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
        $script:Plan = Get-Plan $script:Pc $script:GameExe $script:DarnerExe
        if ($script:Plan.CliMode -ne 'run') { Write-SettingsRows (Get-ProfileRows $script:Plan.Profile) }
        Save-State
        $note = if ($script:Plan.CliMode -eq 'run') { T 'auto.applied_run' } elseif (-not $rig) { T 'todo.old_darner' } elseif ($rig.Changed.Count) { T 'auto.applied_rows' $rig.Changed.Count } else { T 'auto.applied_same' }
    } finally { Set-Busy '' }
    Update-All
    $ui.HomeStatus.Text = $note
    $script:StatusHeld = $true
}

function Close-HeavyApps {
    $apps = @(Get-HeavyApps)
    if (-not $apps.Count) { return }
    Set-Busy (T 'busy.close_apps')
    foreach ($a in $apps) { foreach ($id in $a.Ids) { try { [void](Get-Process -Id $id -ErrorAction Stop).CloseMainWindow() } catch { } } }
    Start-Sleep -Seconds 3
    foreach ($a in $apps) { foreach ($id in $a.Ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue } }
    Start-Sleep -Milliseconds 800
}

function Start-Game([switch]$NoAsk) {
    if ($script:Running) { return }
    if (-not $script:GameExe) { Show-Message (T 'home.status_nogame') 'Warning'; Show-Page 'system'; return }
    $actInfo = Get-ActiveEngineInfo
    if ($actInfo -and $actInfo.Id -ne 'darner-liquid') {
        Start-ExternalEngine $actInfo.Eng $actInfo.State -FromPlay
        return
    }
    $gameCheck = Test-GameFolder $script:GameExe
    if (-not $gameCheck.Ok) {
        $ansGame = [Windows.MessageBox]::Show($win, (T 'play.game_incomplete' ($gameCheck.Missing -join ', ')), 'Launcher GTA VI', 'YesNo', 'Warning')
        if ($ansGame -ne 'Yes') { Show-Page 'system'; return }
    }
    $now = Find-Darner $script:GameExe
    if ($now -and $now -ne $script:DarnerExe) { $script:DarnerExe = $now; $script:PreloadKey = $null }
    if (-not $script:DarnerExe) { Show-Message (Get-NoDarnerText) 'Warning'; Show-Page 'system'; return }
    if (@(Get-DarnerProcesses | Where-Object { $_.Kind -eq 'game' -and -not $_.LeftBehind }).Count) { Show-Message (T 'play.already') 'Warning'; return }
    # An install under way: the game starts once it is done (Watch-Install).
    if ($script:Install) { $script:StartAfterInstall = $true; return }
    # What this card would use and is missing, asked here rather than in darner.exe's console (play.rs offer_*);
    # No is remembered (installSkip) until the player installs it from SYSTEME.
    $miss = if ($NoAsk) { @() } else { @(Get-MissingComponents $script:Pc) }
    if ($miss.Count) {
        $answer = [Windows.MessageBox]::Show($win, ((T 'play.ask_install') + "`n`n" + (Format-ComponentList $miss)), 'Launcher GTA VI', 'YesNoCancel', 'Question')
        if ($answer -eq 'Cancel') { return }
        if ($answer -eq 'Yes') { $script:StartAfterInstall = [bool](Start-Install @($miss | ForEach-Object Id)); return }
        foreach ($c in $miss) { $script:State.installSkip[$c.Id] = $true }
        Save-State
    }
    try {
        if ($script:State.closeApps) { Close-HeavyApps }
        if ($script:State.auto -and $script:State.autoOnLaunch) {
            Set-Busy (T 'busy.auto')
            [void](Get-RigKeys $script:DarnerExe 'apply')
            $script:State.appliedAt = (Get-Date).ToString('o', $inv)
        }
        Set-Busy (T 'busy.detect')
        $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
        $script:Plan = Get-Plan $script:Pc $script:GameExe $script:DarnerExe
        $script:ForcePreload = $false
        $savedRunEnv = @{}
        if ($script:Plan.CliMode -eq 'run') {
            $script:RowNotes = @()
        } else {
            $rows = Get-ProfileRows $script:Plan.Profile
            # A row this build's F1 menu does not have, or a value it does not take: said here rather than written
            # and silently ignored (Test-MenuRows). The rows are still written: the menu keeps what it knows.
            $script:RowNotes = @(Test-MenuRows $rows (Get-MenuItems $script:DarnerExe))
            Write-SettingsRows $rows
        }
        Save-State
        Set-Busy (T 'busy.start')
        Set-StartEnvironment (Get-DataDir) $script:Pc
        # The F1 menu's restarts come back to this window instead of a console of their own, but only with a
        # darner.exe that writes the file: without it those rows would end the game and nothing would start.
        $restartFile = Get-RestartFile
        Remove-Item -LiteralPath $restartFile -Force -ErrorAction SilentlyContinue
        Set-EnvValue 'DARNER_MENU_RESTART_FILE' $(if ((Get-KnownSwitches $script:DarnerExe @('DARNER_MENU_RESTART_FILE'))['DARNER_MENU_RESTART_FILE']) { $restartFile } else { '' })
        $startArgs = @($script:Plan.Args)
        $runEnv = [ordered]@{}
        if ($script:Plan.CliMode -eq 'run' -and $script:Plan.Env) {
            foreach ($k in $script:Plan.Env.Keys) { $runEnv[$k] = $script:Plan.Env[$k] }
        }
        # The frame-by-frame CSV of this run (DARNER_BENCH_CSV, bench.rs; it never writes over a file), for A/B
        # comparisons outside the window.
        if ($script:State.csv -and (Get-KnownSwitches $script:DarnerExe @('DARNER_BENCH_CSV'))['DARNER_BENCH_CSV']) {
            New-Item -ItemType Directory -Force $logsDir | Out-Null
            $csvPath = Join-Path $logsDir ('bench-launcher-{0}.csv' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
            if ($script:Plan.CliMode -eq 'run') { $runEnv['DARNER_BENCH_CSV'] = $csvPath }
            else { $startArgs += @('--set', ('DARNER_BENCH_CSV=' + $csvPath)) }
        }
        $argLine = ($startArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
        try {
            foreach ($k in $runEnv.Keys) {
                $savedRunEnv[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
                Set-EnvValue $k $runEnv[$k]
            }
            $proc = Start-Process -FilePath $script:DarnerExe -ArgumentList $argLine -WorkingDirectory (Split-Path $script:GameExe -Parent) -PassThru
        } finally {
            foreach ($k in $savedRunEnv.Keys) { Set-EnvValue $k $savedRunEnv[$k] }
        }
        $script:Running = @{ Proc = $proc; Started = (Get-Date); Preload = $script:Plan.Preload; Key = $script:Plan.PreloadKey; Gone = 0 }
        Send-ViceHubStatsPing 'play' 'darner-liquid'
        Set-HeroPaused $true
        Sync-DiscordPresence
        Update-DiscordUi
        $ui.HomeStatus.Text = if ($script:Plan.Preload) { T 'play.started_preload' } else { T 'play.started' }
        $script:StatusHeld = $true
    } finally { Set-Busy '' }
    Update-Home
}

# Every 2 s while the game runs: is any darner.exe of this start still there (the preload, the game, a restart
# from the F1 menu)? Once none has been for two ticks, the run's log is read.
function Watch-Game {
    $r = $script:Running
    if (-not $r) { return }
    if ($r.External) {
        $alive = $false
        try { if ($r.Proc -and -not $r.Proc.HasExited) { $alive = $true } } catch { }
        if ($alive) { $r.Gone = 0; return }
        $r.Gone++
        if ($r.Gone -lt 2) { return }
        $script:Running = $null
        $script:Launching = $false
        Set-HeroPaused $false
        Update-All
        Sync-DiscordPresence
        Update-DiscordUi
        $ui.HomeStatus.Text = T 'play.done'
        $script:StatusHeld = $true
        try { [void]$win.Activate() } catch { }
        return
    }
    $mine = @(Get-Process darner -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $script:DarnerExe -and $_.StartTime -ge $r.Started.AddSeconds(-2) } catch { $false } })
    if ($mine.Count) { $r.Gone = 0; return }
    $r.Gone++
    if ($r.Gone -lt 2) { return }
    # The F1 menu asked this window for the restart: do what it asked and start again. The run goes on, so no
    # log is read and nothing is counted (what follows is for a run that ended).
    $word = Read-RestartWord (Get-RestartFile)
    if ($word) {
        $script:Running = $null
        if ($word -eq 'clear') {
            foreach ($x in (Get-ShaderCacheParts $cacheDir)) { Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue }
            $script:State.preloaded = $null
        }
        $script:ForcePreload = ($word -eq 'preload')
        $ui.HomeStatus.Text = T "play.restart_$word"
        $script:StatusHeld = $true
        Start-Game -NoAsk
        return
    }
    $script:Running = $null
    $script:Launching = $false
    Set-HeroPaused $false
    $a = $null; $notes = @()
    try {
        $log = Get-RunLogs | Where-Object { $_.LastWriteTime -ge $r.Started } | Select-Object -First 1
        $a = if ($log) { Get-RunAnalysis $log.FullName } else { $null }
        $notes = @(Update-FromRun $a $r.Preload $r.Key)
        $script:LastAnalysis = $a
        $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
    } catch { }
    $script:PreloadKey = $null
    Update-All
    Sync-DiscordPresence
    Update-DiscordUi
    $ui.HomeStatus.Text = if (-not $a) { T 'play.no_log' } elseif ($notes.Count) { (T 'play.done_adjusted') + ' ' + ($notes -join ' ') } else { T 'play.done' }
    $script:StatusHeld = $true
    try { [void]$win.Activate() } catch { }
}

function Select-File([string]$filter, [string]$start) {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Filter = $filter
    if ($start -and (Test-Path -LiteralPath $start)) { $d.InitialDirectory = $start }
    if ($d.ShowDialog($win)) { return $d.FileName }
    $null
}

# ---------------------------------------------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------------------------------------------
foreach ($k in $script:NavFor.Keys) { $ui[$script:NavFor[$k]].Add_Checked({ param($s, $e) Show-Page ($script:NavFor.Keys | Where-Object { $script:NavFor[$_] -eq $s.Name } | Select-Object -First 1) }) }
foreach ($k in $script:TabFor.Keys) { $ui[$script:TabFor[$k]].Add_Checked({ param($s, $e) Show-Page ($script:TabFor.Keys | Where-Object { $script:TabFor[$_] -eq $s.Name } | Select-Object -First 1) }) }
foreach ($n in 'DragTop', 'DragSide') {
    $ui[$n].Add_MouseLeftButtonDown({
        param($s, $e)
        if ($ui.AudioSlider -and $ui.AudioSlider.IsMouseOver) { return }
        if ($e.ClickCount -eq 2 -and $s.Name -eq 'DragTop') {
            Invoke-Safe { Set-WindowFullscreen (-not $script:IsFullscreen) -Save }
            $e.Handled = $true
            return
        }
        if ($e.ButtonState -eq 'Pressed' -and -not $script:IsFullscreen) { try { $win.DragMove() } catch { } }
    })
}
if ($ui.TopCinema) { $ui.TopCinema.Add_Click({ Invoke-Safe { Set-CinemaMode (-not $script:CinemaMode) } }) }
if ($ui.CinemaExitLayer) { $ui.CinemaExitLayer.Add_MouseLeftButtonUp({ Invoke-Safe { Set-CinemaMode $false } }) }
if ($ui.IntroOverlay) { $ui.IntroOverlay.Add_MouseLeftButtonUp({ Invoke-Safe { Dismiss-IntroOverlay } }) }
if ($ui.LaunchOverlay) { $ui.LaunchOverlay.Add_MouseLeftButtonUp({ Invoke-Safe { if ($script:Launching -and $script:LaunchIsPreview) { Cancel-LaunchPreview } } }) }
if ($ui.HeroProfilePill) {
    $rimN = $win.FindResource('GlassRim')
    $rimS = $win.FindResource('GlassRimStrong')
    $ui.HeroProfilePill.Add_MouseEnter({ $ui.HeroProfilePill.BorderBrush = $rimS; $ui.HeroProfilePill.Background = Get-Brush '#AA141B2E' }.GetNewClosure())
    $ui.HeroProfilePill.Add_MouseLeave({ $ui.HeroProfilePill.BorderBrush = $rimN; $ui.HeroProfilePill.Background = Get-Brush '#880B0F1A' }.GetNewClosure())
    $ui.HeroProfilePill.Add_MouseLeftButtonUp({ Show-Page 'settings' })
}
if ($ui.HeroEnginePill) {
    $rimN2 = $win.FindResource('GlassRim')
    $rimS2 = $win.FindResource('GlassRimStrong')
    $ui.HeroEnginePill.Add_MouseEnter({ $ui.HeroEnginePill.BorderBrush = $rimS2; $ui.HeroEnginePill.Background = Get-Brush '#AA141B2E' }.GetNewClosure())
    $ui.HeroEnginePill.Add_MouseLeave({ $ui.HeroEnginePill.BorderBrush = $rimN2; $ui.HeroEnginePill.Background = Get-Brush '#880B0F1A' }.GetNewClosure())
    $ui.HeroEnginePill.Add_MouseLeftButtonUp({
        Invoke-Safe {
            $engs = @(Get-WorkshopCatalog 'engine' $vhome $repo | Where-Object { $_.category -eq 'engine' -and $_.installType -ne 'linux-only' })
            $instMap = Get-WorkshopInstalledMap $vhome
            $ready = @($engs | Where-Object { (Get-EngineInstallState $_ $vhome $repo $instMap).Installed })
            if ($ready.Count -le 1) { Show-Page 'engines'; return }
            $curId = (Get-ActiveEngineInfo).Id
            $idx = -1
            for ($i = 0; $i -lt $ready.Count; $i++) { if ($ready[$i].id -eq $curId) { $idx = $i; break } }
            $nextEng = $ready[($idx + 1) % $ready.Count]
            Set-ActiveEngine ([string]$nextEng.id)
        }
    })
}
if ($ui.ScenePill) {
    $ui.ScenePill.Add_MouseWheel({
        param($s, $e)
        Invoke-Safe {
            if ($script:ThemeScenes.Count -gt 1) {
                $delta = if ($e.Delta -lt 0) { 1 } else { -1 }
                Set-HeroScene ($script:SceneIndex + $delta) -Save
                $e.Handled = $true
            }
        }
    })
}
$win.Add_PreviewKeyDown({
    param($s, $e)
    Invoke-Safe {
        $inTextBox = ($e.OriginalSource -is [Windows.Controls.TextBox]) -or ([Windows.Input.Keyboard]::FocusedElement -is [Windows.Controls.TextBox])
        if ($e.Key -eq 'F11' -and -not $script:Launching) {
            Set-WindowFullscreen (-not $script:IsFullscreen) -Save
            $e.Handled = $true
            return
        }
        if ($e.Key -eq 'F' -and (([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) -ne 0)) {
            if ($script:Page -ne 'workshop') { Show-Page 'workshop' }
            if ($ui.WsSearch) { [void]$ui.WsSearch.Focus(); $ui.WsSearch.SelectAll() }
            $e.Handled = $true
            return
        }
        if ($e.Key -eq 'F5' -and -not $inTextBox -and -not $script:Launching) {
            if ($script:Page -eq 'workshop') { Update-Workshop }
            elseif ($script:Page -eq 'engines') { Update-Engines }
            elseif ($script:Page -eq 'news') { Start-NewsCheck -Force }
            elseif ($script:Page -eq 'gallery') { Update-Gallery }
            elseif ($script:Page -eq 'stats') { Update-Stats }
            elseif ($script:Page -eq 'system') { Update-Pc -ForceHardware; Update-All }
            else { Update-All }
            $e.Handled = $true
            return
        }
        if ($e.Key -eq 'Escape') {
            if ($ui.PresetModal -and $ui.PresetModal.Visibility -eq 'Visible') { Close-PresetModal; $e.Handled = $true; return }
            if ($ui.GalleryLightbox -and $ui.GalleryLightbox.Visibility -eq 'Visible') { Close-GalleryLightbox; $e.Handled = $true; return }
            if ($script:TourActive) { Close-GuidedTour -ReturnHome; $e.Handled = $true; return }
            if ($script:CinemaMode) { Set-CinemaMode $false; $e.Handled = $true; return }
            if (-not $script:IntroDone -and $ui.IntroOverlay -and $ui.IntroOverlay.Visibility -eq 'Visible') { Dismiss-IntroOverlay; $e.Handled = $true; return }
            if ($script:Launching -and $script:LaunchIsPreview) { Cancel-LaunchPreview; $e.Handled = $true; return }
            if ($ui.UpdateToast -and $ui.UpdateToast.Visibility -eq 'Visible') { Hide-UpdateToast; $e.Handled = $true; return }
            if ($ui.ActionToast -and $ui.ActionToast.Visibility -eq 'Visible') { $ui.ActionToast.Visibility = 'Collapsed'; $e.Handled = $true; return }
            return
        }
        if ($ui.GalleryLightbox -and $ui.GalleryLightbox.Visibility -eq 'Visible') {
            if ($e.Key -eq 'Right') { Open-GalleryLightbox ($script:LightboxIndex + 1); $e.Handled = $true }
            elseif ($e.Key -eq 'Left') { Open-GalleryLightbox ($script:LightboxIndex - 1); $e.Handled = $true }
            return
        }
        if ($script:TourActive) {
            if ($e.Key -eq 'Right' -or $e.Key -eq 'Return' -or $e.Key -eq 'Space') {
                $steps = @(Get-GuidedTourSteps)
                if ($script:TourIndex -ge ($steps.Count - 1)) { Close-GuidedTour -ReturnHome } else { Show-TourStep ($script:TourIndex + 1) 1 }
                $e.Handled = $true
            } elseif ($e.Key -eq 'Left' -and $script:TourIndex -gt 0) {
                Show-TourStep ($script:TourIndex - 1) -1
                $e.Handled = $true
            }
            return
        }
        if (-not $script:IntroDone -and $ui.IntroOverlay -and $ui.IntroOverlay.Visibility -eq 'Visible') {
            if ($e.Key -eq 'Space' -or $e.Key -eq 'Return') { Dismiss-IntroOverlay; $e.Handled = $true }
            return
        }
        if ($inTextBox) { return }
        if ($e.Key -eq 'F' -and -not $script:Launching) {
            Set-CinemaMode (-not $script:CinemaMode)
            $e.Handled = $true
        } elseif ($e.Key -eq 'M') {
            Toggle-HeroAudio
            $e.Handled = $true
        } elseif ($e.Key -eq 'N' -and -not $script:Launching) {
            Switch-HeroTrack 1
            $e.Handled = $true
        } elseif (($e.Key -eq 'Left' -or $e.Key -eq 'Right') -and $script:Page -eq 'home' -and -not $script:Launching -and $script:ThemeScenes.Count -gt 1) {
            if ($ui.AudioSlider -and $ui.AudioSlider.IsKeyboardFocusWithin) { return }
            $delta = if ($e.Key -eq 'Right') { 1 } else { -1 }
            Set-HeroScene ($script:SceneIndex + $delta) -Save
            $e.Handled = $true
        }
    }
})
$ui.TopPreview.Add_Click({ Invoke-Safe { Start-LaunchSequence -Preview } })
$ui.TopScene.Add_Click({
    Invoke-Safe {
        $script:ThemeScenes = @(Get-ThemeScenes)
        $script:ScenePosters = @{}
        for ($i = 0; $i -lt $script:ThemeScenes.Count; $i++) {
            $bmp = Load-Bitmap $script:ThemeScenes[$i].Poster
            if ($bmp) { $script:ScenePosters[$i] = $bmp }
        }
        if ($script:ThemeScenes.Count) { Set-HeroScene ($script:SceneIndex + 1) -Save }
        else { $ui.HomeStatus.Text = T 'home.scene_none'; $script:StatusHeld = $true }
    }
})
$ui.TopAudio.Add_Click({ Invoke-Safe { Toggle-HeroAudio } })
if ($ui.AudioSlider) {
    $ui.AudioSlider.Add_ValueChanged({
        param($s, $e)
        if (-not $script:UpdatingAudioUi) { Set-AudioVolume ([int][math]::Round($e.NewValue)) }
    })
    $ui.AudioSlider.Add_PreviewMouseLeftButtonUp({ Save-State })
    $ui.AudioSlider.Add_LostMouseCapture({ Save-State })
    $ui.AudioSlider.Add_KeyUp({ Save-State })
}
if ($ui.EqPill) {
    $ui.EqPill.Add_MouseLeftButtonUp({ Invoke-Safe { Toggle-HeroAudio } })
    $ui.EqPill.Add_MouseWheel({ param($s, $e) Invoke-Safe { Switch-HeroTrack $(if ($e.Delta -lt 0) { 1 } else { -1 }); $e.Handled = $true } })
}
if ($ui.BtnNextTrack) { $ui.BtnNextTrack.Add_Click({ Invoke-Safe { Switch-HeroTrack 1 } }) }
if ($ui.BtnSaveTrack) { $ui.BtnSaveTrack.Add_Click({ Invoke-Safe { Save-HeroTrack } }) }
$ui.TopTheme.Add_Click({
    $d = Get-ThemeDir
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force $d | Out-Null }
    Open-Path $d
})
$ui.TopFolder.Add_Click({ Open-Path $vhome })
$ui.TopBell.Add_Click({
    if ($script:UpdateAvailable) { Show-UpdateToast 'available' $script:UpdateAvailable }
    elseif ($script:EcoModUpdates -gt 0) { Show-Page 'workshop' }
    elseif ($script:EcoEngUpdates -gt 0) { Show-Page 'engines' }
    else { Show-Page 'news' }
})
if ($ui.ActionToast) {
    $ui.ActionToast.Add_MouseLeftButtonUp({
        Invoke-Safe {
            $dst = [string]$script:ActionToastTarget
            $script:ActionToastTarget = ''
            if ($script:ActionToastTimer) { $script:ActionToastTimer.Stop() }
            $ui.ActionToast.Visibility = 'Collapsed'
            $ui.ActionToast.IsHitTestVisible = $false
            if ($dst) { Show-Page $dst }
        }
    })
}
if ($ui.UpdateToastInstall) {
    $ui.UpdateToastInstall.Add_Click({
        Invoke-Safe {
            $m = if ($script:UpdateInfo) {
                if ((-not $script:UpdateInfo.HasLauncher) -and $script:UpdateInfo.HasMedia) { 'media' }
                elseif ((-not $script:UpdateInfo.HasLauncher) -and $script:UpdateInfo.HasEngine) { 'engine' }
                else { 'launcher' }
            } else { $script:UpdateMode }
            Start-Update $m
        }
    })
}
if ($ui.UpdateToastEngine) { $ui.UpdateToastEngine.Add_Click({ Invoke-Safe { Start-Update 'all' } }) }
if ($ui.UpdateToastLater) { $ui.UpdateToastLater.Add_Click({ Hide-UpdateToast }) }
if ($ui.UpdateToastClose) { $ui.UpdateToastClose.Add_Click({ Hide-UpdateToast }) }
$ui.TopMin.Add_Click({ $win.WindowState = 'Minimized' })
if ($ui.TopFullscreen) { $ui.TopFullscreen.Add_Click({ Invoke-Safe { Set-WindowFullscreen (-not $script:IsFullscreen) -Save } }) }
$ui.TopClose.Add_Click({ $win.Close() })
$ui.GameTile.Add_MouseLeftButtonUp({ Show-Page 'system' })
$ui.CardRun.Add_MouseLeftButtonUp({ Show-Page 'stats' })
$ui.CardFg.Add_MouseLeftButtonUp({ Show-Page 'auto' })
$ui.PlayButton.Add_Click({ Invoke-Safe { Start-LaunchSequence } })
$ui.PlayGear.Add_Click({ Show-Page 'settings' })
$ui.AutoApply.Add_Click({ Invoke-Safe { Invoke-AutoConfig } })
$ui.AutoBannerButton.Add_Click({ Invoke-Safe { Invoke-AutoConfig } })
$ui.AutoOnLaunch.Add_Click({ $script:State.autoOnLaunch = [bool]$ui.AutoOnLaunch.IsChecked; Save-State })
$ui.AutoReset.Add_Click({ Invoke-Safe { $script:State.adjust = @{}; Save-State; Update-Plan; Update-Auto } })
$ui.AutoDetails.Add_Click({ $ui.RigDetails.Visibility = if ($ui.RigDetails.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' } })
$ui.PreloadCheck.Add_Click({ Invoke-Safe { $script:State.preloadAuto = [bool]$ui.PreloadCheck.IsChecked; Save-State; Update-Plan } })
$ui.CloseAppsCheck.Add_Click({ $script:State.closeApps = [bool]$ui.CloseAppsCheck.IsChecked; Save-State })
$ui.ExtraBox.Add_LostFocus({ Invoke-Safe { if ($script:State.extra -ne $ui.ExtraBox.Text) { $script:State.extra = $ui.ExtraBox.Text; $script:State.config = $null; Save-State; Update-Plan } } })
$ui.CsvCheck.Add_Click({ $script:State.csv = [bool]$ui.CsvCheck.IsChecked; Save-State })
$ui.ConfigName.Add_TextChanged({ $ui.ConfigDelete.IsEnabled = $script:State.configs.ContainsKey(([string]$ui.ConfigName.Text).Trim()) })
$ui.ConfigSave.Add_Click({
    Invoke-Safe {
        # The extra switches as typed, even before the box lost focus.
        if ($script:State.extra -ne $ui.ExtraBox.Text) { $script:State.extra = $ui.ExtraBox.Text; Update-Plan }
        $name = ([string]$ui.ConfigName.Text).Trim()
        if (-not $name) { Show-Message (T 'set.config_noname') 'Warning'; return }
        if ($script:State.configs.ContainsKey($name) -and [Windows.MessageBox]::Show($win, (T 'set.config_replace' $name), 'Launcher GTA VI', 'YesNo', 'Question') -ne 'Yes') { return }
        Set-Manual
        [void](Save-NamedConfig $name $script:Plan.Profile $script:Plan.Packs ([string]$script:State.extra))
        Save-State; Update-Plan
        $ui.HomeStatus.Text = T 'set.config_saved' $name
        $script:StatusHeld = $true
    }
})
$ui.ConfigDelete.Add_Click({
    Invoke-Safe {
        $name = ([string]$ui.ConfigName.Text).Trim()
        if ($script:State.configs.ContainsKey($name) -and [Windows.MessageBox]::Show($win, (T 'set.config_delete_confirm' $name), 'Launcher GTA VI', 'YesNo', 'Question') -eq 'Yes') {
            [void](Remove-NamedConfig $name)
            $ui.ConfigName.Text = ''
            Save-State; Update-Plan
        }
    }
})
$ui.BrowseSaves.Add_Click({
    Invoke-Safe {
        $d = New-Object Windows.Forms.FolderBrowserDialog
        $d.Description = T 'sys.saves_pick'
        $now = (Get-DataDir).Path
        if ($now -and (Test-Path -LiteralPath $now)) { $d.SelectedPath = $now }
        if ($d.ShowDialog() -eq 'OK' -and $d.SelectedPath) { $script:State.dataDir = $d.SelectedPath; Save-State; Update-All }
    }
})
$ui.DefaultSaves.Add_Click({ Invoke-Safe { $script:State.dataDir = $null; Save-State; Update-All } })
$ui.CopyCommand.Add_Click({ try { [Windows.Clipboard]::SetText($ui.CommandBox.Text) } catch { } })
$ui.RunList.Add_SelectionChanged({
    Invoke-Safe {
        $it = $ui.RunList.SelectedItem
        if ($it) {
            $ui.Analysis.Text = T 'busy.read_log'
            Update-Screen
            $ui.Analysis.Text = Format-StreamerText (Format-Analysis (Get-RunAnalysis $it.Tag))
        }
    }
})
$ui.OpenLogs.Add_Click({ Open-Path $logsDir })
$ui.OpenGame.Add_Click({ if ($script:GameExe) { Open-Path (Split-Path $script:GameExe -Parent) } })
$ui.RefreshRuns.Add_Click({ Invoke-Safe { Update-Stats } })
$ui.BrowseGame.Add_Click({
    Invoke-Safe {
        $f = Select-File 'game_scarlett_master.exe|game_scarlett_master.exe|*.exe|*.exe' $(if ($script:GameExe) { Split-Path $script:GameExe -Parent })
        if ($f) {
            $script:GameExe = Resolve-GameExe $f
            $script:State.exe = $script:GameExe
            if (-not $script:DarnerExe) { $script:DarnerExe = Find-Darner $script:GameExe }
            Save-State; Update-Pc; Update-All
        }
    }
})
$ui.BrowseDarner.Add_Click({
    Invoke-Safe {
        $f = Select-File 'darner.exe|darner.exe|*.exe|*.exe' $(if ($script:DarnerExe) { Split-Path $script:DarnerExe -Parent })
        if ($f) {
            $own = @(Get-SourceBuilds | Where-Object { $_.FullName -eq (Get-Item -LiteralPath $f).FullName }).Count -gt 0
            $script:State.darnerManual = -not $own
            $script:State.darner = if ($own) { $null } else { $f }
            $script:DarnerExe = Find-Darner $script:GameExe
            $script:PreloadKey = $null
            Save-State; Update-Pc; Update-All
        }
    }
})
$ui.UseNearby.Add_Click({
    Invoke-Safe {
        $f = [string]$ui.NearbyRow.Tag
        if (-not $f -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { return }
        $script:State.darnerManual = $true
        $script:State.darner = $f
        $script:DarnerExe = Find-Darner $script:GameExe
        $script:PreloadKey = $null
        Save-State; Update-Pc; Update-All
    }
})
$ui.UseSourceBuild.Add_Click({
    Invoke-Safe {
        $script:State.darnerManual = $false
        $script:State.darner = $null
        $script:DarnerExe = Find-Darner $script:GameExe
        $script:PreloadKey = $null
        Save-State; Update-Pc; Update-All
    }
})
$ui.EndLeftover.Add_Click({
    Invoke-Safe {
        $stale = @(Get-DarnerProcesses | Where-Object LeftBehind)
        if ($stale.Count -and [Windows.MessageBox]::Show($win, (T 'sys.end_confirm' $stale.Count), 'Launcher GTA VI', 'YesNo', 'Question') -eq 'Yes') {
            foreach ($v in $stale) { & taskkill.exe /PID $v.Id /T /F 2>&1 | Out-Null }
            Start-Sleep -Seconds 2
            Update-Pc; Update-All
        }
    }
})
$ui.RefreshPc.Add_Click({ Invoke-Safe { Update-Pc -ForceHardware; Update-All } })
$ui.OpenHome.Add_Click({ Open-Path $vhome })
$ui.OpenSettingsFile.Add_Click({ if (Test-Path -LiteralPath $settingsFile) { Start-Process notepad.exe -ArgumentList "`"$settingsFile`"" } })
$ui.ClearShaders.Add_Click({
    Invoke-Safe {
        $cache = $cacheDir
        $parts = @(Get-ShaderCacheParts $cache)
        if ($parts.Count -and [Windows.MessageBox]::Show($win, (T 'sys.clear_confirm' $cache), 'Launcher GTA VI', 'YesNo', 'Warning') -eq 'Yes') {
            Set-Busy (T 'busy.clear')
            try { foreach ($x in $parts) { Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue } } finally { Set-Busy '' }
            $script:State.preloaded = $null; Save-State; Update-Plan
            Show-Message (T 'sys.cleared')
        }
    }
})
if ($ui.ClearDstorageBtn) {
    $ui.ClearDstorageBtn.Add_Click({
        Invoke-Safe {
            if ($script:Running) { Show-Message (T 'verify.running_err') 'Warning'; return }
            $dsDir = Get-DstorageCacheDir $cacheDir
            if (-not $dsDir -or -not (Test-Path -LiteralPath $dsDir -PathType Container)) {
                Show-ActionToast (T 'sys.clear_dstorage_empty') '' 4.0 '#38BDF8'
                return
            }
            if ([Windows.MessageBox]::Show($win, (T 'sys.clear_dstorage_confirm' $dsDir), 'Launcher GTA VI', 'YesNo', 'Question') -eq 'Yes') {
                Set-Busy (T 'busy.clear')
                try { Remove-Item -LiteralPath $dsDir -Recurse -Force -ErrorAction SilentlyContinue } finally { Set-Busy '' }
                Show-ActionToast (T 'sys.clear_dstorage_done') '' 4.5 '#34D399'
            }
        }
    })
}
function Invoke-ExportSupportZipUi {
    $desk = [Environment]::GetFolderPath('Desktop')
    $outZip = Join-Path $desk ('GTA6-Support-' + (Get-Date -Format 'yyyyMMdd-HHmm') + '.zip')
    $modsDir = $modsHome
    $lines = @(
        "GTA VI Liquid Glass Launcher - Support Diagnostic"
        "Generated : $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"
        "GPU       : $($script:Pc.Gpu.Name) ($($script:Pc.Gpu.VramMB) MB, driver $($script:Pc.Gpu.Driver))"
        "CPU / RAM : $($script:Pc.CpuName) | $([Math]::Round($script:Pc.RamGB, 1)) GB RAM ($($script:Pc.Threads) threads)"
        "OS        : Windows build $($script:Pc.Build)"
        "GameExe   : $($script:GameExe)"
        "DarnerExe : $($script:DarnerExe)"
        "Launcher  : $($script:Version.sha) ($($script:Version.uiBranch))"
        "Profile   : $($script:Plan.Profile.console) | $($script:Plan.Profile.res) | DLSS=$($script:Plan.Profile.dlss) | FG=$($script:Plan.Profile.fg)x $($script:Plan.Profile.fgType) | RT=$($script:Plan.Profile.rt)"
        ""
        "Installed Mods:"
    )
    foreach ($im in @(Get-InstalledMods $modsDir)) {
        $lines += ("  [{0}] {1} ({2})" -f $(if ($im.Enabled) { 'ON ' } else { 'OFF' }), $im.FileName, $im.Version)
    }
    $n = Export-SupportZip $outZip $logsDir $modsDir $repo ($lines -join "`r`n")
    Show-ActionToast (T 'sys.export_support_ok' $n) '' 5.5 '#34D399'
    Start-Process explorer.exe -ArgumentList "/select,`"$outZip`""
}
if ($ui.ExportSupportBtn) { $ui.ExportSupportBtn.Add_Click({ Invoke-Safe { Invoke-ExportSupportZipUi } }) }
if ($ui.CrashSupportBtn) { $ui.CrashSupportBtn.Add_Click({ Invoke-Safe { Invoke-ExportSupportZipUi } }) }
if ($ui.CrashVerifyBtn) {
    $ui.CrashVerifyBtn.Add_Click({
        Invoke-Safe {
            Show-Page 'system'
            $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
            $scan = Invoke-IntegrityScan $script:GameExe $script:DarnerExe $vhome $repo $script:Pc $modsHome
            Update-VerifyUi $scan
        }
    })
}
if ($ui.BackupSavesBtn) {
    $ui.BackupSavesBtn.Add_Click({
        Invoke-Safe {
            Set-Busy (T 'sys.backup_saves')
            try { $dst = Backup-Saves } finally { Set-Busy '' }
            if ($dst) {
                Update-SaveSlots
                Show-ActionToast (T 'sys.backup_saves_ok') '' 5.0 '#34D399'
                Open-Path $dst
            } else {
                Show-Message (T 'sys.backup_saves_empty') 'Information'
            }
        }
    })
}
if ($ui.DefenderExclBtn) {
    $ui.DefenderExclBtn.Add_Click({
        Invoke-Safe {
            $modsDir = $modsHome
            New-Item -ItemType Directory -Force $modsDir | Out-Null
            if ([Windows.MessageBox]::Show($win, (T 'sys.defender_confirm' $repo $modsDir), 'Launcher GTA VI', 'YesNo', 'Question') -ne 'Yes') { return }
            $p1 = $repo.Replace("'", "''")
            $p2 = $modsDir.Replace("'", "''")
            $cmd = "Add-MpPreference -ExclusionPath @('$p1','$p2')"
            try {
                $pr = Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd) -Verb RunAs -WindowStyle Hidden -Wait -PassThru
                if ($pr -and $pr.ExitCode -eq 0) {
                    Show-ActionToast (T 'sys.defender_ok') '' 5.0 '#34D399'
                } else {
                    Show-Message (T 'sys.defender_err') 'Warning'
                }
            } catch {
                Show-Message (T 'sys.defender_err') 'Information'
            }
        }
    })
}
if ($ui.ReplayTourBtn) { $ui.ReplayTourBtn.Add_Click({ Invoke-Safe { Start-GuidedTour 0 } }) }
if ($ui.TourSkip) { $ui.TourSkip.Add_Click({ Invoke-Safe { Close-GuidedTour -ReturnHome } }) }
if ($ui.TourPrev) { $ui.TourPrev.Add_Click({ Invoke-Safe { Show-TourStep ($script:TourIndex - 1) -1 } }) }
if ($ui.TourNext) {
    $ui.TourNext.Add_Click({
        Invoke-Safe {
            $steps = @(Get-GuidedTourSteps)
            if ($script:TourIndex -ge ($steps.Count - 1)) { Close-GuidedTour -ReturnHome }
            else { Show-TourStep ($script:TourIndex + 1) 1 }
        }
    })
}

$ui.DriverLink.Add_Click({ if ($ui.DriverLink.Tag) { Start-Process ([string]$ui.DriverLink.Tag) } })
# darner.exe comes from this repository's own build (the update installs GitHub's darner.exe of the channel; README:
# only these sources, clones with an installer are lures). Without update.ps1: that release's page.
$ui.GetDarner.Add_Click({ Invoke-Safe {
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'update.ps1') -PathType Leaf) { Start-Update 'engine' }
    else { Start-Process "https://github.com/freezouille/Darner-fix/releases/tag/latest-$(Get-Channel)" } } })
$ui.InstallMissing.Add_Click({ Invoke-Safe { [void](Start-Install @(Get-MissingComponents $script:Pc -all | ForEach-Object Id) -Confirm) } })
$ui.AutoUpdate.Add_Click({ $script:State.autoUpdate = [bool]$ui.AutoUpdate.IsChecked; Save-State })
$ui.UpdateNow.Add_Click({ Invoke-Safe { Start-Update 'launcher' } })
if ($ui.UpdateEngineNow) { $ui.UpdateEngineNow.Add_Click({ Invoke-Safe { Start-Update 'engine' } }) }
$ui.BetaChannel.Add_Click({ Invoke-Safe { Set-Channel ([bool]$ui.BetaChannel.IsChecked) } })
$script:WsSearchTimer = New-Object Windows.Threading.DispatcherTimer
$script:WsSearchTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$script:WsSearchTimer.Add_Tick({
    $script:WsSearchTimer.Stop()
    Invoke-Safe { $script:SkipCardStagger = $true; try { Update-Workshop } finally { $script:SkipCardStagger = $false } }
})
if ($ui.WsSearch) {
    $ui.WsSearch.Add_TextChanged({
        if ($ui.WsSearchHint) { $ui.WsSearchHint.Visibility = if ($ui.WsSearch.Text) { 'Collapsed' } else { 'Visible' } }
        if ($ui.WsSearchClear) { $ui.WsSearchClear.Visibility = if ($ui.WsSearch.Text) { 'Visible' } else { 'Collapsed' } }
        $script:WsSearchTimer.Stop(); $script:WsSearchTimer.Start()
    })
}
if ($ui.WsSearchClear) {
    $ui.WsSearchClear.Add_Click({
        Invoke-Safe {
            $script:WsSearchTimer.Stop()
            $script:WsCategory = 'all'
            if ($ui.WsSearch) { $ui.WsSearch.Text = '' }
            $script:WsSearchTimer.Stop()
            Update-Workshop
        }
    })
}
function Invoke-WsPresetUi([string]$mode) {
    if ($script:Running) {
        [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'Launcher GTA VI', 'OK', 'Warning') | Out-Null
        return
    }
    $mods = @(Get-WorkshopCatalog 'mod' $vhome $repo)
    $saved = @($script:State.savedModPreset | Where-Object { $_ })
    $res = Invoke-WorkshopModPreset $mode $mods $modsHome $repo $vhome $saved
    if ($mode -eq 'solo' -and $res.Captured.Count -gt 0) {
        $script:State.savedModPreset = @($res.Captured)
        Save-State
    } elseif ($mode -eq 'restore' -and $res.Changed -gt 0) {
        $script:State.savedModPreset = @()
        Save-State
    }
    $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
    Update-All
    if ($res.Changed -gt 0) {
        $tk = if ($mode -eq 'solo') { 'ws.preset.solo_done' } elseif ($mode -eq 'restore') { 'ws.preset.restore_done' } else { 'ws.preset.all_done' }
        Show-ActionToast (T $tk $res.Changed) '' 4.2 '#34D399'
    } else {
        Show-ActionToast (T 'ws.preset.none') '' 3.2 '#94A3B8'
    }
}
if ($ui.WsPresetSolo) { $ui.WsPresetSolo.Add_Click({ Invoke-Safe { Invoke-WsPresetUi 'solo' } }) }
if ($ui.WsPresetRestore) { $ui.WsPresetRestore.Add_Click({ Invoke-Safe { Invoke-WsPresetUi 'restore' } }) }
if ($ui.WsPresetAll) { $ui.WsPresetAll.Add_Click({ Invoke-Safe { Invoke-WsPresetUi 'all' } }) }

$script:ParsedImportPreset = $null
function Close-PresetModal {
    if ($ui.PresetModal) { $ui.PresetModal.Visibility = 'Collapsed' }
    $script:ParsedImportPreset = $null
}
function Update-PresetPreview {
    if (-not $ui.PresetCodeBox) { return }
    $txt = ([string]$ui.PresetCodeBox.Text).Trim()
    if ($ui.PresetCodeHint) { $ui.PresetCodeHint.Visibility = if ($txt) { 'Collapsed' } else { 'Visible' } }
    $ui.PresetPreviewList.Children.Clear()
    $script:ParsedImportPreset = $null
    $ui.PresetApplyBtn.IsEnabled = $false
    if (-not $txt) {
        $ui.PresetPreviewStatus.Text = ''
        $ui.PresetPreviewBox.Visibility = 'Collapsed'
        return
    }
    $mods = @(Get-WorkshopCatalog 'mod' $vhome $repo)
    $parsed = Import-ModPresetCode $txt $mods
    if (-not $parsed.Ok) {
        $ui.PresetPreviewStatus.Foreground = Get-Brush '#FCA5A5'
        $ui.PresetPreviewStatus.Text = if ($parsed.Reason -eq 'crc') { T 'ws.import.bad_crc' } else { T 'ws.import.bad_code' }
        $ui.PresetPreviewBox.Visibility = 'Collapsed'
        return
    }
    $instMap = Get-WorkshopInstalledMap $vhome
    $readyCount = 0; $dlCount = 0
    foreach ($m in $parsed.Mods) {
        $st = Get-WorkshopModState $m $modsHome $repo $vhome $instMap
        if ($st.Installed) { $readyCount++ } else { $dlCount++ }
        $row = New-Object Windows.Controls.Grid
        $row.Margin = '0,3,0,3'
        $row.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $cR = New-Object Windows.Controls.ColumnDefinition; $cR.Width = 'Auto'; $row.ColumnDefinitions.Add($cR)
        $nm = New-Text ([string]$m.name) 11.5 '#F4F7FC' -Bold
        $nm.TextTrimming = 'CharacterEllipsis'; $nm.VerticalAlignment = 'Center'
        [void]$row.Children.Add($nm)
        $badge = if ($st.Installed) {
            New-Badge (T 'ws.import.badge_ready') '#2A10B981' '#6EE7B7' '#5534D399'
        } else {
            New-Badge (T 'ws.import.badge_dl' ([int]$m.sizeMB)) '#3438BDF8' '#BAE6FD' '#5538BDF8'
        }
        [Windows.Controls.Grid]::SetColumn($badge, 1)
        [void]$row.Children.Add($badge)
        [void]$ui.PresetPreviewList.Children.Add($row)
    }
    $ui.PresetPreviewStatus.Foreground = Get-Brush '#6EE7B7'
    $ui.PresetPreviewStatus.Text = T 'ws.import.preview_ready' $parsed.Mods.Count $readyCount $dlCount
    $ui.PresetPreviewBox.Visibility = 'Visible'
    $script:ParsedImportPreset = $parsed
    $ui.PresetApplyBtn.IsEnabled = $true
}
function Open-PresetModal([string]$prefill = '') {
    if (-not $ui.PresetModal) { return }
    $ui.PresetCodeBox.Text = $prefill
    $ui.PresetModal.Visibility = 'Visible'
    Update-PresetPreview
    try { [void]$ui.PresetCodeBox.Focus() } catch { }
}
if ($ui.WsPresetShare) {
    $ui.WsPresetShare.Add_Click({ Invoke-Safe {
        $mods = @(Get-WorkshopCatalog 'mod' $vhome $repo)
        $instMap = Get-WorkshopInstalledMap $vhome
        $activeIds = @()
        foreach ($m in $mods) {
            if ($m.category -eq 'core') { continue }
            $st = Get-WorkshopModState $m $modsHome $repo $vhome $instMap
            if ($st.Enabled) { $activeIds += [string]$m.id }
        }
        if (-not $activeIds.Count) {
            Show-ActionToast (T 'ws.share.empty') '' 3.6 '#F59E0B'
            return
        }
        $code = Export-ModPresetCode $activeIds
        [Windows.Clipboard]::SetText($code)
        Show-ActionToast (T 'ws.share.copied' $code $activeIds.Count) '' 5.0 '#34D399'
    } })
}
if ($ui.WsPresetImport) {
    $ui.WsPresetImport.Add_Click({ Invoke-Safe {
        $clip = ''
        try {
            $rawClip = [Windows.Clipboard]::GetText()
            if ($rawClip -and $rawClip.Trim() -match '(?i)^VH1-[a-z0-9._-]+-[0-9a-f]{4}$') { $clip = $rawClip.Trim() }
        } catch { }
        Open-PresetModal $clip
    } })
}
if ($ui.PresetCodeBox) { $ui.PresetCodeBox.Add_TextChanged({ Invoke-Safe { Update-PresetPreview } }) }
if ($ui.PresetPasteBtn) {
    $ui.PresetPasteBtn.Add_Click({ Invoke-Safe {
        try { $ui.PresetCodeBox.Text = ([Windows.Clipboard]::GetText()).Trim() } catch { }
    } })
}
if ($ui.PresetCancelBtn) { $ui.PresetCancelBtn.Add_Click({ Close-PresetModal }) }
if ($ui.PresetModalClose) { $ui.PresetModalClose.Add_Click({ Close-PresetModal }) }
if ($ui.PresetApplyBtn) {
    $ui.PresetApplyBtn.Add_Click({ Invoke-Safe {
        if ($script:Running) {
            [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'VICE HUB', 'OK', 'Warning') | Out-Null
            return
        }
        $parsed = $script:ParsedImportPreset
        if (-not $parsed -or -not $parsed.Ok) { return }
        $instMap = Get-WorkshopInstalledMap $vhome
        $enabledNow = 0; $queued = 0
        $enabledFiles = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
        foreach ($m in $parsed.Mods) {
            $st = Get-WorkshopModState $m $modsHome $repo $vhome $instMap
            if ($st.Installed) {
                if ($st.CanToggle -and -not $st.Enabled) {
                    $conflict = $false
                    if ($m.conflictsWith) {
                        foreach ($cf in @($m.conflictsWith)) { if ($enabledFiles.Contains([string]$cf)) { $conflict = $true; break } }
                    }
                    if (-not $conflict -and (Set-WorkshopModEnabled $m $modsHome $repo $vhome $true)) {
                        $enabledNow++
                        if ($m.primaryFile) { [void]$enabledFiles.Add((Split-Path ([string]$m.primaryFile) -Leaf)) }
                    }
                } elseif ($st.Enabled -and $m.primaryFile) {
                    [void]$enabledFiles.Add((Split-Path ([string]$m.primaryFile) -Leaf))
                }
            } else {
                if (Start-WorkshopInstall 'mod' $m) { $queued++ }
            }
        }
        Close-PresetModal
        $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
        Update-All
        Show-ActionToast (T 'ws.import.applied' $enabledNow $queued) 'workshop' 4.5 '#34D399'
    } })
}
if ($ui.WsUpdateAll) {
    $ui.WsUpdateAll.Add_Click({ param($s, $e) Invoke-Safe {
        $list = @($s.Tag)
        if (-not $list.Count) { return }
        if ($script:Running) {
            [Windows.MessageBox]::Show($win, (T 'mod.running_err'), 'Launcher GTA VI', 'OK', 'Warning') | Out-Null
            return
        }
        $queued = 0
        foreach ($m in $list) {
            if (Start-WorkshopInstall 'mod' $m) { $queued++ }
        }
        if ($queued -gt 0) { Show-ActionToast (T 'ws.toast_update_all' $queued) 'workshop' 4.2 '#FF6B95' }
    } })
}
if ($ui.WsOpenModsDir) { $ui.WsOpenModsDir.Add_Click({ Invoke-Safe { $d = $modsHome; New-Item -ItemType Directory -Force $d | Out-Null; Start-Process explorer.exe $d } }) }
if ($ui.EngRecBtn) {
    $ui.EngRecBtn.Add_Click({ param($s, $e) Invoke-Safe {
        $eng = $s.Tag
        if (-not $eng) { return }
        $st = Get-EngineInstallState $eng $vhome $repo (Get-WorkshopInstalledMap $vhome)
        if ($st.Installed) { Start-ExternalEngine $eng $st } else { [void](Start-WorkshopInstall 'engine' $eng) }
    } })
}
if ($ui.EngPickGame) {
    $ui.EngPickGame.Add_Click({ Invoke-Safe {
        $picked = Pick-File (T 'pick.game') 'game_scarlett_master.exe|game_scarlett_master.exe|*.exe|*.exe' $(if ($script:GameExe) { Split-Path $script:GameExe -Parent } else { $null })
        if ($picked) {
            $script:GameExe = $picked; $script:State.exe = $picked; Save-State
            Update-Pc; Update-All; Update-Engines
        }
    } })
}
if ($ui.NewsRefreshBtn) { $ui.NewsRefreshBtn.Add_Click({ Invoke-Safe { Start-NewsCheck -Force } }) }
if ($ui.HeroSaveLink) { $ui.HeroSaveLink.Add_MouseLeftButtonUp({ Invoke-Safe { Show-Page 'system' } }) }
if ($ui.HeroLastLink) { $ui.HeroLastLink.Add_MouseLeftButtonUp({ Invoke-Safe { Show-Page 'stats' } }) }
if ($ui.VerifyScanBtn) {
    $ui.VerifyScanBtn.Add_Click({
        Invoke-Safe {
            $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
            $scan = Invoke-IntegrityScan $script:GameExe $script:DarnerExe $vhome $repo $script:Pc $modsHome
            Update-VerifyUi $scan
        }
    })
}
if ($ui.VerifyRepairBtn) {
    $ui.VerifyRepairBtn.Add_Click({
        Invoke-Safe {
            if ($script:Running) { Show-Message (T 'verify.running_err') 'Warning'; return }
            if (-not $script:LastVerifyScan) {
                $script:LastVerifyScan = Invoke-IntegrityScan $script:GameExe $script:DarnerExe $vhome $repo $script:Pc $modsHome
            }
            $rep = Invoke-IntegrityRepair $script:LastVerifyScan $repo
            if ($rep.QueueComponents -and $rep.QueueComponents.Count -gt 0) {
                [void](Start-Install $rep.QueueComponents -Confirm)
            }
            $script:Pc = Get-Pc $script:GameExe $script:DarnerExe
            $scan2 = Invoke-IntegrityScan $script:GameExe $script:DarnerExe $vhome $repo $script:Pc $modsHome
            Update-VerifyUi $scan2
            if ($rep.Fixed -gt 0) { Show-ActionToast (T 'verify.repaired' $rep.Fixed) '' 4.5 '#34D399' }
            elseif (-not $rep.QueueComponents.Count) { Show-ActionToast (T 'verify.nothing_to_fix') '' 4.0 '#38BDF8' }
        }
    })
}
if ($ui.SaveSlotLabel) {
    $ui.SaveSlotLabel.Add_TextChanged({ if ($ui.SaveSlotHint) { $ui.SaveSlotHint.Visibility = if ($ui.SaveSlotLabel.Text) { 'Collapsed' } else { 'Visible' } } })
}
if ($ui.SaveCreateBtn) {
    $ui.SaveCreateBtn.Add_Click({
        Invoke-Safe {
            $lbl = if ($ui.SaveSlotLabel) { [string]$ui.SaveSlotLabel.Text } else { '' }
            Set-Busy (T 'saves.btn_create')
            try { $dst = Backup-Saves $lbl } finally { Set-Busy '' }
            if ($dst) {
                if ($ui.SaveSlotLabel) { $ui.SaveSlotLabel.Text = '' }
                Update-SaveSlots
                Show-ActionToast (T 'saves.created_ok' (Split-Path $dst -Leaf)) '' 4.5 '#34D399'
            } else {
                Show-Message (T 'sys.backup_saves_empty') 'Information'
            }
        }
    })
}
if ($ui.SaveOpenBackupsBtn) {
    $ui.SaveOpenBackupsBtn.Add_Click({
        Invoke-Safe {
            $bd = Join-Path $vhome 'save-backup'
            New-Item -ItemType Directory -Force $bd | Out-Null
            Open-Path $bd
        }
    })
}
function Update-StreamerUi {
    $on = Test-StreamerMode
    if ($ui.StreamerModeCheck) { $ui.StreamerModeCheck.IsChecked = $on }
    if ($ui.StreamerDot) { $ui.StreamerDot.Visibility = if ($on) { 'Visible' } else { 'Collapsed' } }
    if ($ui.TopStreamer) {
        $ui.TopStreamer.ToolTip = if ($on) { T 'streamer.tip_on' } else { T 'streamer.tip_off' }
        $ui.TopStreamer.Foreground = Get-Brush $(if ($on) { '#22D3EE' } else { '#E6ECFA' })
    }
    if ($ui.StreamerModeDot) { $ui.StreamerModeDot.Fill = Get-Brush $(if ($on) { '#22D3EE' } else { '#94A3B8' }) }
    if ($ui.StreamerModeStatus) {
        $ui.StreamerModeStatus.Text = if ($on) { T 'streamer.status_on' } else { T 'streamer.status_off' }
    }
}

function Set-StreamerMode([bool]$on) {
    $script:State.streamerMode = $on
    Save-State
    Update-Chrome
    Update-Home
    Update-System
    Update-Auto
    if ($ui.RunList -and $ui.RunList.SelectedItem) {
        $ui.Analysis.Text = Format-StreamerText (Format-Analysis (Get-RunAnalysis $ui.RunList.SelectedItem.Tag))
    }
    Show-ActionToast (if ($on) { T 'streamer.toast_on' } else { T 'streamer.toast_off' }) '' 3.2 $(if ($on) { '#22D3EE' } else { '#94A3B8' })
}

if ($ui.DiscordRpcCheck) {
    $ui.DiscordRpcCheck.Add_Click({
        Invoke-Safe {
            $script:State.discordRpc = [bool]$ui.DiscordRpcCheck.IsChecked
            Save-State
            Sync-DiscordPresence
            Update-DiscordUi
        }
    })
}
if ($ui.StreamerModeCheck) {
    $ui.StreamerModeCheck.Add_Click({ Invoke-Safe { Set-StreamerMode ([bool]$ui.StreamerModeCheck.IsChecked) } })
}
if ($ui.TopStreamer) {
    $ui.TopStreamer.Add_Click({ Invoke-Safe { Set-StreamerMode (-not (Test-StreamerMode)) } })
}
if ($ui.GalleryRefreshBtn) { $ui.GalleryRefreshBtn.Add_Click({ Invoke-Safe { Update-Gallery } }) }
if ($ui.GalleryPickDirBtn) {
    $ui.GalleryPickDirBtn.Add_Click({
        Invoke-Safe {
            $d = New-Object Windows.Forms.FolderBrowserDialog
            $d.Description = T 'gal.pick_desc'
            if ($script:State.galleryDir -and (Test-Path -LiteralPath $script:State.galleryDir)) { $d.SelectedPath = $script:State.galleryDir }
            if ($d.ShowDialog() -eq 'OK' -and $d.SelectedPath) {
                $script:State.galleryDir = $d.SelectedPath
                Save-State
                Update-Gallery
            }
        }
    })
}
if ($ui.GalleryOpenDirBtn) {
    $ui.GalleryOpenDirBtn.Add_Click({
        Invoke-Safe {
            $dir = if ($script:State.galleryDir -and (Test-Path -LiteralPath $script:State.galleryDir)) { $script:State.galleryDir } else { Join-Path $vhome 'gallery-cache' }
            New-Item -ItemType Directory -Force $dir | Out-Null
            Open-Path $dir
        }
    })
}
if ($ui.LightboxCloseBtn) { $ui.LightboxCloseBtn.Add_Click({ Invoke-Safe { Close-GalleryLightbox } }) }
if ($ui.LightboxPrev) { $ui.LightboxPrev.Add_Click({ Invoke-Safe { Open-GalleryLightbox ($script:LightboxIndex - 1) } }) }
if ($ui.LightboxNext) { $ui.LightboxNext.Add_Click({ Invoke-Safe { Open-GalleryLightbox ($script:LightboxIndex + 1) } }) }
if ($ui.LightboxCopyBtn) {
    $ui.LightboxCopyBtn.Add_Click({
        Invoke-Safe {
            if ($script:LightboxIndex -lt 0 -or $script:LightboxIndex -ge $script:GalleryItems.Count) { return }
            $bmp = Load-BitmapSafe $script:GalleryItems[$script:LightboxIndex].Path 0
            if ($bmp) {
                [Windows.Clipboard]::SetImage($bmp)
                Show-ActionToast (T 'gal.copied_ok') '' 3.8 '#34D399'
            }
        }
    })
}
if ($ui.LightboxSaveBtn) {
    $ui.LightboxSaveBtn.Add_Click({
        Invoke-Safe {
            if ($script:LightboxIndex -lt 0 -or $script:LightboxIndex -ge $script:GalleryItems.Count) { return }
            $it = $script:GalleryItems[$script:LightboxIndex]
            $sd = New-Object Microsoft.Win32.SaveFileDialog
            $sd.Filter = 'JPEG Image (*.jpg)|*.jpg|PNG Image (*.png)|*.png'
            $sd.FileName = [IO.Path]::GetFileNameWithoutExtension($it.Name) + '.jpg'
            if ($sd.ShowDialog($win)) {
                Copy-Item -LiteralPath $it.Path -Destination $sd.FileName -Force
                Show-ActionToast (T 'gal.saved_ok' (Split-Path $sd.FileName -Leaf)) '' 4.0 '#34D399'
            }
        }
    })
}
if ($ui.LightboxOpenBtn) {
    $ui.LightboxOpenBtn.Add_Click({
        Invoke-Safe {
            if ($script:LightboxIndex -lt 0 -or $script:LightboxIndex -ge $script:GalleryItems.Count) { return }
            Start-Process explorer.exe -ArgumentList "/select,`"$($script:GalleryItems[$script:LightboxIndex].Path)`""
        }
    })
}
if ($ui.OnboardStep1) {
    $ui.OnboardStep1.Add_Click({ Invoke-Safe {
        $picked = Pick-File (T 'pick.game') 'game_scarlett_master.exe|game_scarlett_master.exe|*.exe|*.exe' $(if ($script:GameExe) { Split-Path $script:GameExe -Parent } else { $null })
        if ($picked) { $script:GameExe = $picked; $script:State.exe = $picked; Save-State; Update-Pc; Update-All }
    } })
}
if ($ui.OnboardStep2) { $ui.OnboardStep2.Add_Click({ Invoke-Safe { Show-Page 'engines' } }) }

$installTimer = New-Object Windows.Threading.DispatcherTimer
$installTimer.Interval = [TimeSpan]::FromMilliseconds(700)
$installTimer.Add_Tick({ try { Watch-Install } catch { $installTimer.Stop(); $script:Install = $null; Show-Message (T 'common.error' $_.Exception.Message) 'Warning' } })

$script:LastAutoPollUtc = [DateTime]::UtcNow
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)
$timer.Add_Tick({
    try {
        Watch-Game
        Watch-UpdateCheck
        Watch-NewsCheck
        if ((-not $script:Running) -and (([DateTime]::UtcNow - $script:LastAutoPollUtc).TotalMinutes -ge 45)) {
            $script:LastAutoPollUtc = [DateTime]::UtcNow
            Start-NewsCheck
            Start-UpdateCheck
        }
        $j = $script:SizeJob
        if ($j -and $j.Handle.IsCompleted) {
            $script:SizeJob = $null
            $sum = @($j.Ps.EndInvoke($j.Handle)) | Select-Object -Last 1
            $j.Ps.Dispose()
            if ($sum) { $script:GameSizeGB = [double]$sum / 1GB; Update-Home }
        }
    } catch { }
})

# ---------------------------------------------------------------------------------------------------------------
# Start
# ---------------------------------------------------------------------------------------------------------------
$ico = Join-Path $repo 'apps\darner\launcher-gtavi.ico'
if (-not (Test-Path -LiteralPath $ico -PathType Leaf)) { $ico = Join-Path $repo 'apps\darner\darner.ico' }
if (Test-Path -LiteralPath $ico) { try { $win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $ico)) } catch { } }
$logoPath = Join-Path $repo 'docs\darner-logo.png'
if (Test-Path -LiteralPath $logoPath) { $ui.Logo.Source = New-Object Windows.Media.Imaging.BitmapImage (New-Object Uri $logoPath) }
else { $ui.Logo.Visibility = 'Collapsed'; $ui.LogoText.Visibility = 'Visible' }
# Smaller screens: the whole window scaled down to fit (the Viewbox keeps the layout).
$wa = [Windows.SystemParameters]::WorkArea
$fit = [math]::Min(1.0, [math]::Min(($wa.Width - 40) / 1180, ($wa.Height - 40) / 720))
$win.Width = 1180 * $fit; $win.Height = 720 * $fit
Draw-Hero $ui.Hero
Start-HeroMedia
Set-StaticTexts $win
$win.Add_Closing({
    if ($script:TourActive -and -not $Snapshot) { $script:State.tourDone = $true; Save-State }
    Stop-HeroMedia
    Stop-DiscordPresence
})
$win.Add_Deactivated({ if (-not $Snapshot -and -not $script:Launching -and -not $script:Running) { Set-VisualsIdle $true } })
$win.Add_Activated({ if (-not $Snapshot -and -not $script:Running -and $win.WindowState -ne 'Minimized') { Set-VisualsIdle $false } })
$win.Add_StateChanged({
    if ($Snapshot) { return }
    if ($win.WindowState -eq 'Minimized') { Set-HeroPaused $true }
    elseif (-not $script:Running) { Set-HeroPaused $false }
})
if (-not $Snapshot -and [bool]$script:State.fullscreen) { Set-WindowFullscreen $true }

$script:Started = $false
$win.Add_ContentRendered({
    if ($script:Started) { return }
    $script:Started = $true
    # The console the .cmd started this from: hidden only once the window is drawn (the game opens a console of its
    # own). Hidden earlier, a window that failed to open left its error and the .cmd's pause in a hidden console.
    if ($env:LAUNCHER_HIDE_CONSOLE -eq '1') {
        try {
            Add-Type -Namespace LauncherNative -Name Console -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);'
            [void][LauncherNative.Console]::ShowWindow([LauncherNative.Console]::GetConsoleWindow(), 0)
        } catch { }
    }
    try {
        Update-Pc
        $script:Version = Read-Version
        $runs = Get-RunLogs
        if ($runs.Count) { $script:LastAnalysis = Get-RunAnalysis $runs[0].FullName }
        Update-All
        Show-Page 'home'
        Play-EntranceAnim
        $timer.Start()
        if ($Snapshot) { Save-Snapshots $Snapshot; $win.Close(); return }
        $updNote = Get-UpdateNote
        $note = $updNote
        if ($script:ConfigNote) { $note = (@($script:ConfigNote, $note) | Where-Object { $_ }) -join ' ' }
        if ($note) { $ui.HomeStatus.Text = $note; $script:StatusHeld = $true }
        if ($updNote) { Show-UpdateToast 'done' $updNote }
        $needsStandaloneFinish = (-not (Test-Path -LiteralPath (Join-Path $repo 'Cargo.toml') -PathType Leaf)) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'update.ps1') -PathType Leaf) -and (
            (-not (Test-Path -LiteralPath (Join-Path $repo 'Launcher-GTA-VI.exe') -PathType Leaf)) -or
            (-not (Test-Path -LiteralPath (Join-Path $repo 'catalogs\workshop.json') -PathType Leaf)) -or
            (-not (Test-Path -LiteralPath (Join-Path $repo 'catalogs\engines.json') -PathType Leaf))
        )
        if ($needsStandaloneFinish -and -not $script:Running) {
            Start-Update 'launcher'
        } else {
            Start-UpdateCheck
        }
        Sync-EcosystemNotifications
        Start-NewsCheck
        # Defer Discord NamedPipe handshake slightly so startup animations render with zero stall.
        $drTimer = New-Object Windows.Threading.DispatcherTimer
        $drTimer.Interval = [TimeSpan]::FromMilliseconds(350)
        $drTimer.Add_Tick({ param($s, $e) $s.Stop(); try { Sync-DiscordPresence; Update-DiscordUi; Update-StreamerUi; Send-ViceHubStatsPing 'open' } catch { } })
        $drTimer.Start()
    } catch {
        Set-Busy ''
        if ($Snapshot) {
            # No message box here: -Snapshot runs unattended, and a dialog would keep it open.
            [Console]::Error.WriteLine((T 'common.error' $_.Exception.Message))
            $script:ExitCode = 1
            $win.Close()
        } else { Show-Message (T 'common.error' $_.Exception.Message) 'Warning' }
    }
})

# -Snapshot: each page as a PNG (for docs and checks; never inside this repository: game-free, but text-only tree).
function Save-Snapshots([string]$dir) {
    $full = [IO.Path]::GetFullPath($dir)
    if ($full -eq $repo -or $full.StartsWith($repo.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "snapshots go outside the repository: $full" }
    New-Item -ItemType Directory -Force $full | Out-Null
    foreach ($page in @($script:Pages.Keys)) {
        Show-Page $page
        Update-Screen
        if ($page -eq 'stats') { Start-Sleep -Milliseconds 200; Update-Screen }
        $root = $ui.Root
        $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap 1180, 720, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($root)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $fs = [IO.File]::Create((Join-Path $full "launcher-$($script:LangTag)-$page.png"))
        try { $enc.Save($fs) } finally { $fs.Dispose() }
    }
    # Also capture a mid-sequence frame of the Liquid Glass Launch Overlay for visual inspection.
    Show-Page 'home'
    $ui.LaunchProfile.Text = if ($ui.HeroSummary) { $ui.HeroSummary.Text } else { '' }
    $ui.LaunchStatus.Text = T 'launch.step_profile'
    $ui.LaunchOverlay.Visibility = 'Visible'
    $ui.LaunchOverlay.Opacity = 1.0
    $ui.LaunchCrestScale.ScaleX = 1.0; $ui.LaunchCrestScale.ScaleY = 1.0
    $ui.LaunchRing1Scale.ScaleX = 1.65; $ui.LaunchRing1Scale.ScaleY = 1.65; $ui.LaunchRing1.Opacity = 0.55
    $ui.LaunchRing2Scale.ScaleX = 1.28; $ui.LaunchRing2Scale.ScaleY = 1.28; $ui.LaunchRing2.Opacity = 0.72
    if ($ui.LaunchRing3) { $ui.LaunchRing3Scale.ScaleX = 1.02; $ui.LaunchRing3Scale.ScaleY = 1.02; $ui.LaunchRing3.Opacity = 0.48 }
    if ($ui.LaunchCrestShimmer) { $ui.LaunchCrestShimmer.Opacity = 0.72; $ui.LaunchCrestShimmerX.X = 108.0 }
    $ui.LaunchTextY.Y = 0; $ui.LaunchTextBlock.Opacity = 1.0
    $ui.LaunchBarFill.Width = 195
    Update-Screen
    $bmpL = New-Object Windows.Media.Imaging.RenderTargetBitmap 1180, 720, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmpL.Render($ui.Root)
    $encL = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encL.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmpL))
    $fsL = [IO.File]::Create((Join-Path $full "launcher-$($script:LangTag)-launch.png"))
    try { $encL.Save($fsL) } finally { $fsL.Dispose() }
    $ui.LaunchOverlay.Visibility = 'Collapsed'
    $ui.LaunchOverlay.Opacity = 0.0
    if ($ui.LaunchCrestShimmer) { $ui.LaunchCrestShimmer.Opacity = 0.0; $ui.LaunchCrestShimmerX.X = 0.0 }
    # Capture step 6 (Gallery) of the interactive Guided Tour for visual verification.
    Start-GuidedTour 5
    Update-Screen
    $bmpT = New-Object Windows.Media.Imaging.RenderTargetBitmap 1180, 720, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmpT.Render($ui.Root)
    $encT = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encT.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmpT))
    $fsT = [IO.File]::Create((Join-Path $full "launcher-$($script:LangTag)-tour.png"))
    try { $encT.Save($fsT) } finally { $fsT.Dispose() }
    Close-GuidedTour
    # Also capture the Import Pack Modal on top of Workshop with a live decoded sample code.
    Show-Page 'workshop'
    $demoCode = Export-ModPresetCode @('vicetwice', 'dws', 'homestead', 'spiderman-webshooters')
    Open-PresetModal $demoCode
    Update-Screen
    $bmpP = New-Object Windows.Media.Imaging.RenderTargetBitmap 1180, 720, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmpP.Render($ui.Root)
    $encP = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encP.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmpP))
    $fsP = [IO.File]::Create((Join-Path $full "launcher-$($script:LangTag)-preset.png"))
    try { $encP.Save($fsP) } finally { $fsP.Dispose() }
    Close-PresetModal
    Show-Page 'home'
}

[void]$win.ShowDialog()
$timer.Stop()
Stop-HeroMedia
if ($script:ExitCode) { exit $script:ExitCode }
