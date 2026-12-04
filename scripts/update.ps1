# Brings this Darner folder up to date with its GitHub repository, github.com/freezouille/Darner-fix (branch
# main): the files of the newest commit, then a rebuild of darner.exe when its source changed and this folder has
# a build (the newest of target\release and target\fast, the one the launcher runs). The launcher runs it at each
# start (SYSTEME, "update at each start"); by hand:
#
#   .\scripts\update.ps1           update now
#   .\scripts\update.ps1 -Check    only say whether there is something new (exit 0: up to date, 2: new, 1: error)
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
    [switch]$NoBuild
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Repo = 'freezouille/Darner-fix'
$Branch = 'main'
# What darner.exe is built from: a change there needs a rebuild (locales\launcher\ is the launcher's only).
$BuildInputs = '^(apps|crates|\.cargo)\\|^locales\\[^\\]+\.json$|^Cargo\.(toml|lock)$|^rust-toolchain\.toml$'

function Get-Sha256([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }

# .darner-update.json as a hashtable (files: relative path -> SHA-256), or $null before the first update.
function Read-Manifest([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { $o = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    $files = @{}
    if ($o.files) { foreach ($p in $o.files.PSObject.Properties) { $files[$p.Name] = [string]$p.Value } }
    @{ sha = [string]$o.sha; built = [bool]$o.built; files = $files }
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
        $latest = Get-Latest $tmp
        $old = Read-Manifest $manifest
        $prof = Get-BuildProfile $To
        $short = $latest.sha.Substring(0, 7)
        $newFiles = -not $old -or $old.sha -ne $latest.sha
        $owed = [bool]($old -and -not $old.built -and $prof -and -not $NoBuild)
        if (-not $newFiles -and -not $owed) { Write-Host "Up to date: $short ($($latest.message))"; return 0 }
        if ($Check) { Write-Host "New: $short ($($latest.message))"; return 2 }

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
        $m = [ordered]@{ repo = $Repo; branch = $Branch; sha = $latest.sha; date = $latest.date; message = $latest.message; built = $built
            kept = $r.Kept.Count; backup = $(if ($r.Kept.Count) { $backup } else { '' }); files = $r.Files }
        $m | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $manifest -Encoding UTF8
        if ($failed) { throw $failed }
        Write-Host "Done: $short ($($latest.message))"
        0
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

try { exit (Invoke-Update) }
catch { [Console]::Error.WriteLine("update: $($_.Exception.Message)"); exit 1 }
