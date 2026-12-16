# Brings this Liquid Glass Darner launcher up to date with its GitHub repository, github.com/freezouille/Darner-fix:
#   - Launcher UI, performance packs, locales and SDK helpers come from the dedicated branch "liquid" (keeping the
#     base "main" launcher separate, and never touching local theme\ HD media or user files).
#   - In a standalone Discord folder (no Cargo.toml), only the launcher runtime files are synced (never Rust sources).
#   - darner.exe (when there is no local cargo build) comes from GitHub's release latest-<channel> (main or beta),
#     verified by SHA-256, and never downgrades a user-provided newer/official v2026.12.14+ darner.exe.
#
#   .\scripts\update.ps1                update now
#   .\scripts\update.ps1 -Check         only say whether there is something new (exit 0: up to date, 2: new, 1: error)
#   .\scripts\update.ps1 -Branch beta   use the beta darner.exe release channel; -Branch main goes back
#
# Only from that repository, over HTTPS. ASCII only.
[CmdletBinding()]
param(
    [string]$To = '',
    [switch]$Check,
    [switch]$NoBuild,
    [string]$Branch = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Repo = 'freezouille/Darner-fix'
$UiBranch = 'liquid'

# The darner.exe release channel: the one asked for (main or beta only), else the last update's, else main.
function Resolve-Branch([string]$asked, $old) {
    $channels = @('main', 'beta')
    if ($asked) {
        if ($channels -notcontains $asked) { throw "unknown branch '$asked' (main or beta)" }
        return $asked
    }
    if ($old -and $channels -contains [string]$old.branch) { return [string]$old.branch }
    'main'
}
# What darner.exe is built from: a change there needs a rebuild (locales\launcher\ is the launcher's only).
$BuildInputs = '^(apps|crates|\.cargo)\\|^locales\\[^\\]+\.json$|^Cargo\.(toml|lock)$|^rust-toolchain\.toml$'
# Files synced into a standalone Discord launcher folder (no Cargo.toml): never dumps Rust sources, never touches theme\.
$StandaloneAllow = '^(Launcher-GTA-VI\.cmd|Darner-Launcher\.cmd|Creer-Raccourci-Bureau\.cmd|\.darner-root|apps\\darner\\darner\.ico|locales\\launcher\\[^\\]+\.json|scripts\\(launcher|update|get-nvidia-sdks|get-amd-fsr|get-d3d12)\.ps1)$'

function Get-Sha256([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }

# .darner-update.json as a hashtable (files: relative path -> SHA-256), or $null before the first update.
function Read-Manifest([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { $o = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    $files = @{}
    if ($o.files) { foreach ($p in $o.files.PSObject.Properties) { $files[$p.Name] = [string]$p.Value } }
    $exe = if ($o.exe -and [string]$o.exe.sha256) { @{ sha = [string]$o.exe.sha; sha256 = [string]$o.exe.sha256 } } else { $null }
    @{ sha = [string]$o.sha; branch = [string]$o.branch; uiBranch = [string]$o.uiBranch; built = [bool]$o.built; files = $files; exe = $exe }
}

# Copies the tree $from over $to. When $filter is set (standalone launcher folder), only matching relative paths are
# synced so theme\ and user files stay untouched and Rust source files are not unpacked.
function Sync-Tree([string]$from, [string]$to, $old, [string]$backup, [string]$filter = '') {
    $from = $from.TrimEnd('\')
    $now = Get-Date
    $r = @{ Files = @{}; Changed = New-Object Collections.Generic.List[string]; Kept = New-Object Collections.Generic.List[string] }
    $keep = {
        param([string]$rel, [string]$dest, [string]$hash)
        if ($old -and $old[$rel] -eq $hash) { return }
        $b = Join-Path $backup $rel
        New-Item -ItemType Directory -Force (Split-Path $b -Parent) | Out-Null
        Copy-Item -LiteralPath $dest -Destination $b -Force
        $r.Kept.Add($rel)
    }
    foreach ($f in [IO.Directory]::EnumerateFiles($from, '*', 'AllDirectories')) {
        $rel = $f.Substring($from.Length + 1)
        if ($filter -and $rel -notmatch $filter) { continue }
        $h = Get-Sha256 $f
        $r.Files[$rel] = $h
        $dest = Join-Path $to $rel
        if (Test-Path -LiteralPath $dest -PathType Leaf) {
            $cur = Get-Sha256 $dest
            if ($cur -eq $h) { continue }
            & $keep $rel $dest $cur
        }
        New-Item -ItemType Directory -Force (Split-Path $dest -Parent) | Out-Null
        Copy-Item -LiteralPath $f -Destination $dest -Force
        # Not the commit's date (the zip's): cargo and launcher reload check LastWriteTime.
        [IO.File]::SetLastWriteTime($dest, $now)
        $r.Changed.Add($rel)
    }
    if ($old) {
        foreach ($rel in @($old.Keys)) {
            if ($filter -and $rel -notmatch $filter) { continue }
            $dest = Join-Path $to $rel
            if ($r.Files.ContainsKey($rel) -or -not (Test-Path -LiteralPath $dest -PathType Leaf)) { continue }
            & $keep $rel $dest (Get-Sha256 $dest)
            Remove-Item -LiteralPath $dest -Force
            $r.Changed.Add($rel)
        }
    }
    $r
}

# The cargo profile of this folder's newest darner.exe (release or fast), as the launcher picks it; '' without one.
function Get-BuildProfile([string]$to) {
    $target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { 'target' }
    if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $to $target }
    $b = @(foreach ($p in 'release', 'fast') { $f = Join-Path $target "$p\darner.exe"; if (Test-Path -LiteralPath $f -PathType Leaf) { Get-Item -LiteralPath $f } }) |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($b) { Split-Path $b.DirectoryName -Leaf } else { '' }
}

function Save-Url([string]$url, [string]$file, [switch]$Quiet) {
    $bar = if ($Quiet) { '--silent' } else { '--progress-bar' }
    & curl.exe --location --fail --show-error $bar -H 'User-Agent: darner-update' -H 'Accept: application/vnd.github+json' --output $file $url
    if ($LASTEXITCODE -ne 0) { throw "could not get $url (curl exit $LASTEXITCODE)" }
}

# The newest commit of a branch: sha, date, the message's first line.
function Get-Latest([string]$tmp, [string]$br) {
    $f = Join-Path $tmp "branch-$br.json"
    Save-Url "https://api.github.com/repos/$Repo/branches/$br" $f -Quiet
    $c = (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).commit
    if ([string]$c.sha -notmatch '^[0-9a-f]{40}$') { throw "GitHub named no commit for $Repo ($br)" }
    @{ sha = [string]$c.sha; date = [string]$c.commit.committer.date; message = ([string]$c.commit.message -split "`r?`n")[0] }
}

# The darner.exe GitHub built for the channel (.github\workflows\darner-exe.yml): release latest-<channel> and
# its assets darner.exe and build.json (commit, build date, SHA-256).
function Get-ReleaseBuild([string]$tmp, [string]$ch) {
    $f = Join-Path $tmp 'release.json'
    & curl.exe --location --fail --silent -H 'User-Agent: darner-update' -H 'Accept: application/vnd.github+json' --output $f "https://api.github.com/repos/$Repo/releases/tags/latest-$ch" 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    $rel = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
    $exe = @($rel.assets | Where-Object { $_.name -eq 'darner.exe' }) | Select-Object -First 1
    $info = @($rel.assets | Where-Object { $_.name -eq 'build.json' }) | Select-Object -First 1
    if (-not $exe -or -not $info) { return $null }
    $from = "https://github.com/$Repo/releases/download/"
    if (-not ([string]$exe.browser_download_url).StartsWith($from) -or -not ([string]$info.browser_download_url).StartsWith($from)) { return $null }
    $g = Join-Path $tmp 'build.json'
    try { Save-Url ([string]$info.browser_download_url) $g -Quiet } catch { return $null }
    $b = Get-Content -LiteralPath $g -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$b.sha256 -notmatch '^[0-9a-fA-F]{64}$' -or [string]$b.sha -notmatch '^[0-9a-f]{40}$') { return $null }
    $built = $null
    if ($b.built) { try { $built = [datetimeoffset]::Parse([string]$b.built) } catch { $built = $null } }
    @{ sha = [string]$b.sha; sha256 = ([string]$b.sha256).ToUpperInvariant(); url = [string]$exe.browser_download_url; built = $built; size = [int64]$exe.size }
}

# Whether the folder's darner.exe should be replaced by GitHub's release build. Never downgrades a user-provided
# newer or official v2026.12.14+ (embedded-models) darner.exe to an older GitHub release.
function Test-ExeOwed($rb, [string]$prof, [string]$have, [string]$exePath = '', $oldExe = $null) {
    if (-not $rb -or $prof -or $rb.sha256 -eq $have) { return $false }
    if (-not $have) { return $true }
    if ($oldExe -and $oldExe.sha256 -eq $have) { return $true }
    if ($exePath -and (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        $item = Get-Item -LiteralPath $exePath
        if ($item.Length -gt 80MB -and $rb.size -lt 80MB) { return $false }
        if ($rb.built -and $item.LastWriteTimeUtc -gt $rb.built.UtcDateTime.AddHours(1)) { return $false }
    }
    $true
}

function Invoke-Update {
    if (-not $To) { $To = Split-Path $PSScriptRoot -Parent }
    $To = (Resolve-Path -LiteralPath $To).Path
    if (-not (Test-Path -LiteralPath (Join-Path $To '.darner-root') -PathType Leaf)) { throw "not a Darner folder: $To" }
    if (Test-Path -LiteralPath (Join-Path $To '.git')) { throw "$To is a git clone: update it with git pull" }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw 'curl.exe was not found (Windows 10 1803 or newer has it)' }
    $vhome = if ($env:DARNER_HOME) { $env:DARNER_HOME } else { Join-Path $env:LOCALAPPDATA 'darner' }
    $manifest = Join-Path $To '.darner-update.json'
    $standalone = -not (Test-Path -LiteralPath (Join-Path $To 'Cargo.toml') -PathType Leaf)
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('darner-update-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    try {
        $old = Read-Manifest $manifest
        $script:Branch = Resolve-Branch $Branch $old
        $latest = Get-Latest $tmp $UiBranch
        $prof = Get-BuildProfile $To
        $short = $latest.sha.Substring(0, 7)
        $newFiles = -not $old -or $old.sha -ne $latest.sha -or $old.uiBranch -ne $UiBranch
        $owed = [bool]($old -and -not $old.built -and $prof -and -not $NoBuild)
        $exePath = Join-Path $To 'darner.exe'
        $have = if (Test-Path -LiteralPath $exePath -PathType Leaf) { Get-Sha256 $exePath } else { '' }
        $oldExe = if ($old) { $old.exe } else { $null }
        $rb = if (-not $prof -and -not $NoBuild) { Get-ReleaseBuild $tmp $script:Branch } else { $null }
        $exeNew = Test-ExeOwed $rb $prof $have $exePath $oldExe
        if (-not $newFiles -and -not $owed -and -not $exeNew) { Write-Host "Up to date: $short ($($latest.message))"; return 0 }
        if ($Check) { Write-Host "New: $short ($($latest.message))$(if ($exeNew) { ', darner.exe ' + $rb.sha.Substring(0, 7) })"; return 2 }

        $r = @{ Files = $(if ($old) { $old.files } else { @{} }); Changed = @(); Kept = @() }
        $backup = Join-Path $vhome ('update-backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        if ($newFiles) {
            Write-Host "Downloading $Repo [$UiBranch] $short ($($latest.message))"
            $zip = Join-Path $tmp 'source.zip'
            Save-Url "https://codeload.github.com/$Repo/zip/$($latest.sha)" $zip
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $tmp 'x'))
            $top = @(Get-ChildItem -LiteralPath (Join-Path $tmp 'x') -Directory)
            if ($top.Count -ne 1 -or -not (Test-Path -LiteralPath (Join-Path $top[0].FullName '.darner-root'))) { throw 'the download is not a Darner source tree' }
            if (-not (Test-Path -LiteralPath (Join-Path $top[0].FullName 'Launcher-GTA-VI.cmd') -PathType Leaf)) {
                throw "branch $UiBranch does not contain Launcher-GTA-VI.cmd: refusing to overwrite Liquid Glass UI"
            }
            $filter = if ($standalone) { $StandaloneAllow } else { '' }
            Write-Host $(if ($standalone) { 'Updating Liquid Glass launcher files (theme preserved)' } else { 'Copying the changed files' })
            $r = Sync-Tree $top[0].FullName $To $(if ($old) { $old.files }) $backup $filter
            Write-Host ("{0} files changed" -f $r.Changed.Count)
            if ($r.Kept.Count) { Write-Host ("{0} files changed here were kept in {1}" -f $r.Kept.Count, $backup) }
        }

        $need = $owed -or @($r.Changed | Where-Object { $_ -match $BuildInputs }).Count -gt 0
        $built = -not ($need -and $prof)
        $failed = ''
        if ($need -and $prof -and -not $NoBuild) {
            $cargo = Get-Command cargo -ErrorAction SilentlyContinue
            if (-not $cargo) { $cargo = Get-Command (Join-Path $env:USERPROFILE '.cargo\bin\cargo.exe') -ErrorAction SilentlyContinue }
            if (-not $cargo) { $failed = 'darner.exe needs a rebuild and cargo (Rust, https://rustup.rs) was not found' }
            else {
                $a = if ($prof -eq 'release') { @('build', '--release', '--locked', '-p', 'darner') } else { @('build', '--locked', '--profile', $prof, '-p', 'darner') }
                Write-Host "Building darner.exe: cargo $($a -join ' ')"
                $env:CARGO_TERM_COLOR = 'never'
                Push-Location $To
                $ErrorActionPreference = 'Continue'   # cargo writes its progress to stderr
                try { & $cargo.Source @a 2>&1 | ForEach-Object { Write-Host ([string]$_) }; $code = $LASTEXITCODE }
                finally { $ErrorActionPreference = 'Stop'; Pop-Location }
                if ($code -eq 0) { $built = $true } else { $failed = "cargo build failed (exit $code); darner.exe is still the previous build" }
            }
        }
        $exeInfo = if ($old) { $old.exe } else { $null }
        if ($exeNew) {
            Write-Host "Downloading darner.exe built from $($rb.sha.Substring(0, 7))"
            $dl = Join-Path $tmp 'darner.exe'
            Save-Url $rb.url $dl
            if ((Get-Sha256 $dl) -ne $rb.sha256) { throw 'the downloaded darner.exe does not match its SHA-256: nothing was replaced' }
            if ($have -and -not ($exeInfo -and $exeInfo.sha256 -eq $have)) {
                New-Item -ItemType Directory -Force $backup | Out-Null
                Copy-Item -LiteralPath $exePath -Destination (Join-Path $backup 'darner.exe') -Force
                Write-Host "The previous darner.exe was kept in $backup"
            }
            try {
                Copy-Item -LiteralPath $dl -Destination $exePath -Force
                $exeInfo = @{ sha = $rb.sha; sha256 = $rb.sha256 }
                Write-Host "darner.exe: $($rb.sha.Substring(0, 7))"
            } catch { $failed = 'darner.exe is in use (is the game running?): it is replaced at the next update' }
        }
        $m = [ordered]@{ repo = $Repo; branch = $script:Branch; uiBranch = $UiBranch; sha = $latest.sha; date = $latest.date; message = $latest.message; built = $built
            kept = $r.Kept.Count; backup = $(if ($r.Kept.Count) { $backup } else { '' }); exe = $exeInfo; files = $r.Files }
        $m | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $manifest -Encoding UTF8
        if ($failed) { throw $failed }
        Write-Host "Done: $short ($($latest.message))"
        0
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

try { exit (Invoke-Update) }
catch { [Console]::Error.WriteLine("update: $($_.Exception.Message)"); exit 1 }
