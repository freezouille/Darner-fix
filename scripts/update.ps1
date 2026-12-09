# Brings this Darner folder up to date with its GitHub repository, github.com/freezouille/Darner-fix (branch
# main): the files of the newest commit, then a rebuild of darner.exe when its source changed and this folder has
# a build (the newest of target\release and target\fast, the one the launcher runs). The launcher runs it at each
# start (SYSTEME, "update at each start"); by hand:
#
#   .\scripts\update.ps1           update now
#   .\scripts\update.ps1 -Check    only say whether there is something new (exit 0: up to date, 2: new, 1: error)
#   .\scripts\update.ps1 -Branch beta   the beta channel (newer fixes, less tested); -Branch main goes back
#
# Without -Branch, the channel of the last update is kept (main before the first one). Only main and beta exist.
#
# A folder without a build of its own gets darner.exe from GitHub too: the exe GitHub's Actions built from the
# branch (.github\workflows\darner-exe.yml, release latest-<branch>), checked against the SHA-256 that release
# names and put beside the launcher (the darner.exe the launcher takes when there is no build). A darner.exe that
# was there before is kept in update-backup first; one in use (the game running) is replaced at the next update.
#
# Only from that repository, over HTTPS: the zip of the exact commit GitHub's API names. Files that are not in the
# repository (target\, darner.toml, your own) are never touched. A file changed here since the last update (before
# the first one: any file that differs) is first copied to %LOCALAPPDATA%\darner\update-backup\<time>\. Copied
# files are dated now, so cargo and the launcher see them as newer than the build. What is installed is written to
# .darner-update.json (commit, date, message, each file's SHA-256). A git clone is left to git. ASCII only.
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

# The channel to install: the one asked for (main or beta only), else the last update's, else main.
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

function Get-Sha256([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }

# .darner-update.json as a hashtable (files: relative path -> SHA-256), or $null before the first update.
function Read-Manifest([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { $o = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    $files = @{}
    if ($o.files) { foreach ($p in $o.files.PSObject.Properties) { $files[$p.Name] = [string]$p.Value } }
    $exe = if ($o.exe -and [string]$o.exe.sha256) { @{ sha = [string]$o.exe.sha; sha256 = [string]$o.exe.sha256 } } else { $null }
    @{ sha = [string]$o.sha; branch = [string]$o.branch; built = [bool]$o.built; files = $files; exe = $exe }
}

# Copies the tree $from over $to. $old: the files of the last update (path -> SHA-256), $null before the first.
# Files of $old no longer in $from are removed. A file of $to that the last update did not leave as it is now is
# copied to $backup before it is replaced or removed. Returns Files (the new path -> SHA-256), Changed and Kept.
function Sync-Tree([string]$from, [string]$to, $old, [string]$backup) {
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
        # Not the commit's date (the zip's): cargo rebuilds only from files newer than its last build.
        [IO.File]::SetLastWriteTime($dest, $now)
        $r.Changed.Add($rel)
    }
    if ($old) {
        foreach ($rel in @($old.Keys)) {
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

# The newest commit of the branch: sha, date, the message's first line.
function Get-Latest([string]$tmp) {
    $f = Join-Path $tmp 'branch.json'
    Save-Url "https://api.github.com/repos/$Repo/branches/$Branch" $f -Quiet
    $c = (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).commit
    if ([string]$c.sha -notmatch '^[0-9a-f]{40}$') { throw "GitHub named no commit for $Repo ($Branch)" }
    @{ sha = [string]$c.sha; date = [string]$c.commit.committer.date; message = ([string]$c.commit.message -split "`r?`n")[0] }
}

# The darner.exe GitHub built for the branch (.github\workflows\darner-exe.yml): the release latest-<branch> and
# its assets darner.exe and build.json (the commit it was built from, the exe's SHA-256). $null while there is none
# (no build yet, offline, or anything that does not look right).
function Get-ReleaseBuild([string]$tmp) {
    $f = Join-Path $tmp 'release.json'
    # No release yet is a 404: not an error worth a line.
    & curl.exe --location --fail --silent -H 'User-Agent: darner-update' -H 'Accept: application/vnd.github+json' --output $f "https://api.github.com/repos/$Repo/releases/tags/latest-$Branch" 2>$null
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
    @{ sha = [string]$b.sha; sha256 = ([string]$b.sha256).ToUpperInvariant(); url = [string]$exe.browser_download_url }
}

# Whether the folder's darner.exe should be the release's: only in a folder without a build of its own (no
# target\release or target\fast), and when the release's exe is not the one already there.
function Test-ExeOwed($rb, [string]$prof, [string]$have) {
    [bool]($rb -and -not $prof -and $rb.sha256 -ne $have)
}

function Invoke-Update {
    if (-not $To) { $To = Split-Path $PSScriptRoot -Parent }
    $To = (Resolve-Path -LiteralPath $To).Path
    if (-not (Test-Path -LiteralPath (Join-Path $To '.darner-root') -PathType Leaf)) { throw "not a Darner folder: $To" }
    if (Test-Path -LiteralPath (Join-Path $To '.git')) { throw "$To is a git clone: update it with git pull" }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw 'curl.exe was not found (Windows 10 1803 or newer has it)' }
    $vhome = if ($env:DARNER_HOME) { $env:DARNER_HOME } else { Join-Path $env:LOCALAPPDATA 'darner' }
    $manifest = Join-Path $To '.darner-update.json'
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('darner-update-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    try {
        $old = Read-Manifest $manifest
        $script:Branch = Resolve-Branch $Branch $old
        $latest = Get-Latest $tmp
        $prof = Get-BuildProfile $To
        $short = $latest.sha.Substring(0, 7)
        $newFiles = -not $old -or $old.sha -ne $latest.sha
        $owed = [bool]($old -and -not $old.built -and $prof -and -not $NoBuild)
        # Without a build here, darner.exe comes from GitHub's own build of the branch, beside the launcher.
        $exePath = Join-Path $To 'darner.exe'
        $have = if (Test-Path -LiteralPath $exePath -PathType Leaf) { Get-Sha256 $exePath } else { '' }
        $rb = if (-not $prof -and -not $NoBuild) { Get-ReleaseBuild $tmp } else { $null }
        $exeNew = Test-ExeOwed $rb $prof $have
        if (-not $newFiles -and -not $owed -and -not $exeNew) { Write-Host "Up to date: $short ($($latest.message))"; return 0 }
        if ($Check) { Write-Host "New: $short ($($latest.message))$(if ($exeNew) { ', darner.exe ' + $rb.sha.Substring(0, 7) })"; return 2 }

        $r = @{ Files = $(if ($old) { $old.files } else { @{} }); Changed = @(); Kept = @() }
        $backup = Join-Path $vhome ('update-backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        if ($newFiles) {
            Write-Host "Downloading $Repo $short ($($latest.message))"
            $zip = Join-Path $tmp 'source.zip'
            Save-Url "https://codeload.github.com/$Repo/zip/$($latest.sha)" $zip
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $tmp 'x'))
            $top = @(Get-ChildItem -LiteralPath (Join-Path $tmp 'x') -Directory)
            if ($top.Count -ne 1 -or -not (Test-Path -LiteralPath (Join-Path $top[0].FullName '.darner-root'))) { throw 'the download is not a Darner source tree' }
            Write-Host 'Copying the changed files'
            $r = Sync-Tree $top[0].FullName $To $(if ($old) { $old.files }) $backup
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
            # A darner.exe that is not the last one this script put there (one the player unpacked here) is kept aside.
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
        $m = [ordered]@{ repo = $Repo; branch = $Branch; sha = $latest.sha; date = $latest.date; message = $latest.message; built = $built
            kept = $r.Kept.Count; backup = $(if ($r.Kept.Count) { $backup } else { '' }); exe = $exeInfo; files = $r.Files }
        $m | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $manifest -Encoding UTF8
        if ($failed) { throw $failed }
        Write-Host "Done: $short ($($latest.message))"
        0
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

try { exit (Invoke-Update) }
catch { [Console]::Error.WriteLine("update: $($_.Exception.Message)"); exit 1 }
