# Brings this Liquid Glass Darner launcher up to date:
#   - Launcher UI, performance packs, locales and SDK helpers come from the dedicated branch "liquid" on
#     github.com/freezouille/Darner-fix (keeping the base "main" launcher separate, and never touching local
#     theme\ HD media or user files).
#   - In a standalone Discord folder (no Cargo.toml), only the launcher runtime files are synced (never Rust sources).
#   - darner.exe (when there is no local cargo build) comes from the official TrustNo1/Darner releases on
#     git.gtahub.st (e.g. v2026.12.16.01+), verified by exact size + PE header (with fallback to
#     freezouille/Darner-fix releases if gtahub is unreachable), and never downgrades a newer local darner.exe.
#
#   .\scripts\update.ps1                update now
#   .\scripts\update.ps1 -Check         only say whether there is something new (exit 0: up to date, 2: new, 1: error)
#   .\scripts\update.ps1 -Branch beta   allow pre-release darner.exe channel; -Branch main uses stable releases
#
# HTTPS only. ASCII only.
[CmdletBinding()]
param(
    [string]$To = '',
    [switch]$Check,
    [switch]$NoBuild,
    [string]$Branch = '',
    [switch]$LauncherOnly,
    [switch]$EngineOnly,
    [switch]$MediaOnly
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Repo = 'freezouille/Darner-fix'
$UiBranch = 'liquid'
$OfficialApi = 'https://git.gtahub.st/api/v1/repos/TrustNo1/Darner/releases?limit=6'
$OfficialDlPrefix = 'https://git.gtahub.st/TrustNo1/Darner/releases/download/'

# The darner.exe release channel: main (stable) or beta (includes prereleases / beta fallback).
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
$StandaloneAllow = '^(Launcher-GTA-VI\.cmd|Darner-Launcher\.cmd|Creer-Raccourci-Bureau\.cmd|\.darner-root|apps\\darner\\(darner|launcher-gtavi)\.ico|catalogs\\[a-z0-9-]+\.json|locales\\launcher\\[^\\]+\.json|scripts\\(launcher|update|get-[a-z0-9-]+)\.ps1|scripts\\LauncherStub\.cs)$'

function Get-Sha256([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }

# .darner-update.json as a hashtable (files: relative path -> SHA-256), or $null before the first update.
function Read-Manifest([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { $o = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    $files = @{}
    if ($o.files) { foreach ($p in $o.files.PSObject.Properties) { $files[$p.Name] = [string]$p.Value } }
    $exe = if ($o.exe -and ([string]$o.exe.sha256 -or [string]$o.exe.tag)) {
        @{ tag = [string]$o.exe.tag; sha = [string]$o.exe.sha; sha256 = [string]$o.exe.sha256; source = [string]$o.exe.source }
    } else { $null }
    @{ sha = [string]$o.sha; branch = [string]$o.branch; uiBranch = [string]$o.uiBranch; built = [bool]$o.built; shortcutReady = [bool]$o.shortcutReady; files = $files; exe = $exe }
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
    $last = 0
    for ($try = 1; $try -le 3; $try++) {
        $curlArgs = @('--location', '--fail', '--show-error', '--connect-timeout', '10', '--retry', '1', '--retry-delay', '2', $bar,
            '-H', 'User-Agent: darner-update', '-H', 'Accept: application/vnd.github+json')
        if ((Test-Path -LiteralPath $file -PathType Leaf) -and (Get-Item -LiteralPath $file).Length -gt 0) {
            $curlArgs += @('--continue-at', '-')
        }
        $curlArgs += @('--output', $file, $url)
        & curl.exe @curlArgs
        $last = $LASTEXITCODE
        if ($last -eq 0) { return }
        if ($last -eq 33 -or $try -eq 2) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
        if ($try -lt 3) { Start-Sleep -Seconds 1 }
    }
    throw "could not get $url (curl exit $last)"
}

# The newest commit of a branch: sha, date, the message's first line.
# Uses GitHub's zero-quota commits Atom feed first (immune to 60/hr unauthenticated API limits on shared IPs),
# falling back to api.github.com if needed.
function Get-Latest([string]$tmp, [string]$br) {
    $atomFile = Join-Path $tmp "branch-$br.atom"
    & curl.exe --location --fail --silent --connect-timeout 10 --max-time 20 -H 'User-Agent: darner-update' --output $atomFile "https://github.com/$Repo/commits/$br.atom" 2>$null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $atomFile -PathType Leaf)) {
        try {
            $rawAtom = (Get-Content -LiteralPath $atomFile -Raw -Encoding UTF8).TrimStart([char]0xFEFF)
            [xml]$doc = $rawAtom
            $entry = $doc.SelectSingleNode('//*[local-name()="entry"]')
            if ($entry) {
                $idNode = $entry.SelectSingleNode('*[local-name()="id"]')
                $tNode  = $entry.SelectSingleNode('*[local-name()="title"]')
                $uNode  = $entry.SelectSingleNode('*[local-name()="updated"]')
                if ($idNode -and $idNode.InnerText -match 'Commit/([0-9a-f]{40})') {
                    $sha = $Matches[1]
                    $dt  = if ($uNode) { $uNode.InnerText.Trim() } else { '' }
                    $msg = if ($tNode) { ($tNode.InnerText.Trim() -split "`r?`n")[0] } else { '' }
                    return @{ sha = $sha; date = $dt; message = $msg }
                }
            }
        } catch { }
    }
    $f = Join-Path $tmp "branch-$br.json"
    Save-Url "https://api.github.com/repos/$Repo/branches/$br" $f -Quiet
    $c = (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).commit
    if ([string]$c.sha -notmatch '^[0-9a-f]{40}$') { throw "GitHub named no commit for $Repo ($br)" }
    @{ sha = [string]$c.sha; date = [string]$c.commit.committer.date; message = ([string]$c.commit.message -split "`r?`n")[0] }
}

# Official Darner releases on git.gtahub.st/TrustNo1/Darner (e.g. v2026.12.16.01+).
function Get-OfficialDarnerRelease([string]$tmp, [string]$ch) {
    $f = Join-Path $tmp 'gtahub-releases.json'
    & curl.exe --location --fail --silent --connect-timeout 10 --max-time 25 --retry 2 --retry-delay 2 -H 'User-Agent: darner-update' --output $f $OfficialApi 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    try { $rels = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    if ($null -eq $rels) { return $null }
    foreach ($rel in $rels) {
        if ($rel.draft) { continue }
        if ($rel.prerelease -and $ch -ne 'beta') { continue }
        $exe = @($rel.assets | Where-Object { $_.name -eq 'darner.exe' }) | Select-Object -First 1
        if (-not $exe) { continue }
        $url = [string]$exe.browser_download_url
        if (-not $url.StartsWith($OfficialDlPrefix)) { continue }
        $built = $null
        $ts = if ($rel.published_at) { [string]$rel.published_at } else { [string]$rel.created_at }
        if ($ts) { try { $built = [datetimeoffset]::Parse($ts) } catch { $built = $null } }
        return @{ source = 'gtahub'; tag = [string]$rel.tag_name; sha = ''; sha256 = ''; url = $url; built = $built; size = [int64]$exe.size }
    }
    $null
}

# Fallback or newer curated Liquid build: darner.exe published on freezouille/Darner-fix (release latest-<channel>).
# Queries direct release CDN build.json first (zero API quota), falling back to api.github.com only if size is omitted.
function Get-GitHubReleaseBuild([string]$tmp, [string]$ch) {
    $directInfo = "https://github.com/$Repo/releases/download/latest-$ch/build.json"
    $directExe  = "https://github.com/$Repo/releases/download/latest-$ch/darner.exe"
    $g = Join-Path $tmp "build-$ch.json"
    & curl.exe --location --fail --silent --max-time 12 -H 'User-Agent: darner-update' --output $g $directInfo 2>$null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $g -PathType Leaf)) {
        try {
            $b = Get-Content -LiteralPath $g -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([string]$b.sha256 -match '^[0-9a-fA-F]{64}$' -and [string]$b.sha -match '^[0-9a-f]{40}$' -and [int64]$b.size -gt 0) {
                $built = $null
                if ($b.built) { try { $built = [datetimeoffset]::Parse([string]$b.built) } catch { $built = $null } }
                $tag = if ($b.tag) { [string]$b.tag } else { "latest-$ch" }
                $src = if ($ch -eq 'liquid') { 'github-liquid' } else { 'github' }
                return @{ source = $src; tag = $tag; sha = [string]$b.sha; sha256 = ([string]$b.sha256).ToUpperInvariant(); url = $directExe; built = $built; size = [int64]$b.size }
            }
        } catch { }
    }
    $f = Join-Path $tmp "release-$ch.json"
    & curl.exe --location --fail --silent --max-time 12 -H 'User-Agent: darner-update' -H 'Accept: application/vnd.github+json' --output $f "https://api.github.com/repos/$Repo/releases/tags/latest-$ch" 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    $rel = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
    $exe = @($rel.assets | Where-Object { $_.name -eq 'darner.exe' }) | Select-Object -First 1
    $info = @($rel.assets | Where-Object { $_.name -eq 'build.json' }) | Select-Object -First 1
    if (-not $exe -or -not $info) { return $null }
    $from = "https://github.com/$Repo/releases/download/"
    if (-not ([string]$exe.browser_download_url).StartsWith($from) -or -not ([string]$info.browser_download_url).StartsWith($from)) { return $null }
    try { Save-Url ([string]$info.browser_download_url) $g -Quiet } catch { return $null }
    $b = Get-Content -LiteralPath $g -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$b.sha256 -notmatch '^[0-9a-fA-F]{64}$' -or [string]$b.sha -notmatch '^[0-9a-f]{40}$') { return $null }
    $built = $null
    if ($b.built) { try { $built = [datetimeoffset]::Parse([string]$b.built) } catch { $built = $null } }
    $tag = if ($b.tag) { [string]$b.tag } else { "latest-$ch" }
    $src = if ($ch -eq 'liquid') { 'github-liquid' } else { 'github' }
    @{ source = $src; tag = $tag; sha = [string]$b.sha; sha256 = ([string]$b.sha256).ToUpperInvariant(); url = [string]$exe.browser_download_url; built = $built; size = [int64]$exe.size }
}

function Get-ReleaseBuild([string]$tmp, [string]$ch) {
    $off = Get-OfficialDarnerRelease $tmp $ch
    $liq = Get-GitHubReleaseBuild $tmp 'liquid'
    if ($liq -and $liq.size -ge 20MB) {
        if (-not $off -or ($liq.built -and $off.built -and $liq.built -gt $off.built)) { return $liq }
    }
    if ($off) { return $off }
    Get-GitHubReleaseBuild $tmp $ch
}

function Get-ReleaseLabel($rb) {
    if (-not $rb) { return '' }
    if ($rb.tag -and ($rb.source -eq 'gtahub' -or $rb.source -eq 'github-liquid')) { return $rb.tag }
    if ($rb.sha -and $rb.sha.Length -ge 7) { return $rb.sha.Substring(0, 7) }
    [string]$rb.tag
}

function Test-RunModeExe([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    $hasUp = $false; $hasFg = $false
    try {
        $fs = [IO.File]::OpenRead($path)
        try {
            $buf = New-Object byte[] (4MB)
            $tail = ''
            while (($n = $fs.Read($buf, 0, $buf.Length)) -gt 0) {
                $chunk = $tail + [Text.Encoding]::ASCII.GetString($buf, 0, $n)
                if (-not $hasUp -and $chunk.Contains('DARNER_UPSCALER')) { $hasUp = $true }
                if (-not $hasFg -and $chunk.Contains('DARNER_FRAME_GENERATION')) { $hasFg = $true }
                if ($hasUp -and $hasFg) { return $true }
                $tail = if ($chunk.Length -gt 64) { $chunk.Substring($chunk.Length - 64) } else { $chunk }
            }
        } finally { $fs.Dispose() }
    } catch { return $false }
    $false
}

# Whether the folder's darner.exe should be replaced by the release build. Never downgrades a newer local darner.exe
# and skips redundant downloads when the current darner.exe already matches this release.
function Test-ExeOwed($rb, [string]$prof, [string]$have, [string]$exePath = '', $oldExe = $null) {
    if (-not $rb -or $prof) { return $false }
    if ($rb.sha256 -and $rb.sha256 -eq $have) { return $false }
    if ($oldExe -and $rb.tag -and $oldExe.tag -eq $rb.tag -and $oldExe.sha256 -and $oldExe.sha256 -eq $have) { return $false }
    if (-not $have) { return $true }
    if ($rb.source -eq 'gtahub') {
        if ($oldExe -and $oldExe.sha256 -eq $have -and $oldExe.tag -ne $rb.tag) { return $true }
        if ($exePath -and (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            $item = Get-Item -LiteralPath $exePath
            if (-not (Test-RunModeExe $exePath)) { return $true }
            if ($item.Length -eq $rb.size -and $rb.built -and $item.LastWriteTimeUtc -ge $rb.built.UtcDateTime.AddHours(-1)) { return $false }
            if ($rb.built -and $item.LastWriteTimeUtc -gt $rb.built.UtcDateTime.AddHours(1)) { return $false }
            if ($rb.built -and $item.LastWriteTimeUtc -lt $rb.built.UtcDateTime.AddMinutes(-15)) { return $true }
            return $false
        }
        return $true
    }
    if ($rb.source -eq 'github-liquid') {
        if ($rb.size -gt 0 -and $rb.size -lt 20MB) { return $false }
        if ($exePath -and (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            $item = Get-Item -LiteralPath $exePath
            if ($rb.built -and $item.LastWriteTimeUtc -gt $rb.built.UtcDateTime.AddHours(1)) { return $false }
        }
        return $true
    }
    if ($oldExe -and $oldExe.source -eq 'gtahub') { return $false }
    if ($oldExe -and $oldExe.sha256 -eq $have) { return $true }
    if ($exePath -and (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        $item = Get-Item -LiteralPath $exePath
        if ((Test-RunModeExe $exePath) -and $rb.size -gt 0 -and $rb.size -lt 20MB) { return $false }
        if ($rb.built -and $item.LastWriteTimeUtc -gt $rb.built.UtcDateTime.AddHours(1)) { return $false }
    }
    $true
}

function Test-ValidPe([string]$path) {
    try {
        $fs = [IO.File]::OpenRead($path)
        try {
            $b = New-Object byte[] 2
            $n = $fs.Read($b, 0, 2)
            return ($n -eq 2 -and $b[0] -eq 0x4D -and $b[1] -eq 0x5A)
        } finally { $fs.Dispose() }
    } catch { return $false }
}

# Compiles Launcher-GTA-VI.exe locally (zero black CMD window, embedded GTA VI icon, zero Mark-of-the-Web)
# using Windows' built-in .NET 4 csc.exe from scripts\LauncherStub.cs + apps\darner\launcher-gtavi.ico.
function Build-LauncherExe([string]$to) {
    $cs = Join-Path $to 'scripts\LauncherStub.cs'
    if (-not (Test-Path -LiteralPath $cs -PathType Leaf)) { return $false }
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc -PathType Leaf)) {
        $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
    }
    if (-not (Test-Path -LiteralPath $csc -PathType Leaf)) { return $false }
    $ico = Join-Path $to 'apps\darner\launcher-gtavi.ico'
    if (-not (Test-Path -LiteralPath $ico -PathType Leaf)) { $ico = Join-Path $to 'apps\darner\darner.ico' }
    $exe = Join-Path $to 'Launcher-GTA-VI.exe'
    $tmpExe = Join-Path $to 'Launcher-GTA-VI.exe.new'
    $cscArgs = @('/nologo', '/target:winexe', '/optimize+', "/out:$tmpExe")
    if (Test-Path -LiteralPath $ico -PathType Leaf) { $cscArgs += "/win32icon:$ico" }
    $cscArgs += $cs
    try {
        & $csc @cscArgs 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmpExe -PathType Leaf) -and (Test-ValidPe $tmpExe)) {
            Move-Item -LiteralPath $tmpExe -Destination $exe -Force
            return $true
        }
    } catch { }
    Remove-Item -LiteralPath $tmpExe -Force -ErrorAction SilentlyContinue
    $false
}

# Upgrades any Desktop shortcut pointing to this folder's .cmd launcher to Launcher-GTA-VI.exe (GTA VI logo, no CMD),
# and creates "Launcher GTA VI.lnk" once when -CreateIfMissing is set and no Desktop shortcut points here yet.
function Sync-DesktopShortcut([string]$to, [string]$desktopDir = '', [switch]$CreateIfMissing) {
    $res = @{ Upgraded = 0; Created = $false; HasShortcut = $false }
    $exe = Join-Path $to 'Launcher-GTA-VI.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { return $res }
    if (-not $desktopDir) { $desktopDir = [Environment]::GetFolderPath('Desktop') }
    if (-not $desktopDir -or -not (Test-Path -LiteralPath $desktopDir -PathType Container)) { return $res }
    $cmdMain = Join-Path $to 'Launcher-GTA-VI.cmd'
    $cmdAlt  = Join-Path $to 'Darner-Launcher.cmd'
    $oldIco  = Join-Path $to 'apps\darner\darner.ico'
    $sh = $null
    try {
        $sh = New-Object -ComObject WScript.Shell
        foreach ($f in @(Get-ChildItem -LiteralPath $desktopDir -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
            try {
                $sc = $sh.CreateShortcut($f.FullName)
                $t = [string]$sc.TargetPath
                if (-not $t) { continue }
                if ($t -ieq $cmdMain -or $t -ieq $cmdAlt) {
                    $sc.TargetPath = $exe
                    $sc.WorkingDirectory = $to
                    $sc.IconLocation = "$exe,0"
                    $sc.Description = 'Launcher GTA VI (Edition Liquid Glass HD)'
                    $sc.Save()
                    $res.Upgraded++
                    $res.HasShortcut = $true
                } elseif ($t -ieq $exe) {
                    $res.HasShortcut = $true
                    $il = ([string]$sc.IconLocation -replace ',\s*0$', '')
                    if (-not $il -or $il -ieq $oldIco) {
                        $sc.IconLocation = "$exe,0"
                        $sc.Save()
                        $res.Upgraded++
                    }
                }
            } catch { }
        }
        if (-not $res.HasShortcut -and $CreateIfMissing) {
            $lnk = Join-Path $desktopDir 'Launcher GTA VI.lnk'
            if (-not (Test-Path -LiteralPath $lnk -PathType Leaf)) {
                $sc = $sh.CreateShortcut($lnk)
                $sc.TargetPath = $exe
                $sc.WorkingDirectory = $to
                $sc.IconLocation = "$exe,0"
                $sc.Description = 'Launcher GTA VI (Edition Liquid Glass HD)'
                $sc.Save()
                $res.Created = $true
                $res.HasShortcut = $true
            }
        }
    } catch { }
    if ($res.Upgraded -gt 0 -or $res.Created) {
        try {
            if (-not ('DarnerShellNotify' -as [type])) {
                Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class DarnerShellNotify { [DllImport("shell32.dll")] public static extern void SHChangeNotify(uint e, uint f, IntPtr a, IntPtr b); }'
            }
            [DarnerShellNotify]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
        } catch { }
    }
    $res
}

function Format-UpdateCheckLine([bool]$newFiles, [bool]$owed, [bool]$exeNew, [string]$short, [string]$msg, [string]$rbLabel, [string]$mediaLabel = '') {
    $hasLauncher = ($newFiles -or $owed)
    $parts = New-Object Collections.Generic.List[string]
    if ($hasLauncher) { $parts.Add("New: $short ($msg)") }
    if ($mediaLabel)  { $parts.Add("Media: $mediaLabel") }
    if ($exeNew -and $rbLabel) { $parts.Add("Engine: $rbLabel") }
    ($parts -join ' | ')
}

function Get-MediaCatalog([string]$to) {
    $p = Join-Path $to 'catalogs\media.json'
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    try { $c = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    $mUrl = [string]$c.manifestUrl
    $bUrl = ([string]$c.baseUrl).TrimEnd('/')
    $hostAllow = ([string]$c.allowedHost).Trim().ToLowerInvariant()
    if (-not $mUrl -or -not $bUrl -or -not $hostAllow) { return $null }
    if ($mUrl -notmatch '^https://' -or $bUrl -notmatch '^https://') { return $null }
    try {
        if (([Uri]$mUrl).Host.ToLowerInvariant() -ne $hostAllow) { return $null }
        if (([Uri]$bUrl).Host.ToLowerInvariant() -ne $hostAllow) { return $null }
    } catch { return $null }
    @{ manifestUrl = $mUrl; baseUrl = $bUrl; allowedHost = $hostAllow }
}

function Get-MediaPackManifest([string]$tmp, $cat) {
    if (-not $cat) { return $null }
    $f = Join-Path $tmp 'media-pack.json'
    & curl.exe --location --fail --silent --proto '=https' --max-redirs 3 --connect-timeout 6 --max-time 10 -H 'User-Agent: darner-update' --output $f $cat.manifestUrl 2>$null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { return $null }
    try {
        $mp = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $mp -or -not $mp.files) { return $null }
        return $mp
    } catch { return $null }
}

function Get-MissingMediaFiles([string]$to, $mp) {
    $missing = New-Object Collections.Generic.List[object]
    $bytes = [int64]0
    if (-not $mp -or -not $mp.files) { return @{ Items = @(); Bytes = [int64]0 } }
    $themeDir = Join-Path $to 'theme'
    foreach ($entry in @($mp.files)) {
        $name = [string]$entry.name
        $sha = ([string]$entry.sha256).ToLowerInvariant()
        $sz = [int64]$entry.size
        if ($name -notmatch '^(?:(?:fonts|mods)/)?[a-zA-Z0-9][a-zA-Z0-9._-]{0,120}$' -or $name -match '\.\.') { continue }
        if ($sha -notmatch '^[0-9a-f]{64}$' -or $sz -le 0) { continue }
        $relFs = $name -replace '/', '\'
        $ok = $false
        foreach ($cand in @((Join-Path $themeDir $relFs), (Join-Path $themeDir "$relFs.pending"))) {
            if (Test-Path -LiteralPath $cand -PathType Leaf) {
                $ci = Get-Item -LiteralPath $cand -ErrorAction SilentlyContinue
                if ($ci -and $ci.Length -eq $sz -and ((Get-Sha256 $cand).ToLowerInvariant() -eq $sha)) {
                    $ok = $true; break
                }
            }
        }
        if (-not $ok) {
            $missing.Add($entry)
            $bytes += $sz
        }
    }
    @{ Items = @($missing.ToArray()); Bytes = $bytes }
}

function Format-MediaLabel($mp, $miss) {
    if (-not $mp -or -not $miss -or -not $miss.Items.Count) { return '' }
    $ver = if ($mp.version) { "v$($mp.version)" } else { 'pack' }
    $mb = [math]::Max(1, [int][math]::Round($miss.Bytes / 1MB))
    "$ver ($($miss.Items.Count), $mb MB)"
}

function Save-MediaPart([string]$url, [string]$file, [string]$allowedHost) {
    if ($url -notmatch '^https://') { throw "refusing non-HTTPS media URL: $url" }
    if (([Uri]$url).Host.ToLowerInvariant() -ne $allowedHost) { throw "refusing untrusted media host: $url" }
    $last = 0
    for ($try = 1; $try -le 3; $try++) {
        $args = @('--location', '--fail', '--show-error', '--silent', '--proto', '=https', '--max-redirs', '3',
            '--connect-timeout', '10', '--max-time', '120', '--retry', '1', '--retry-delay', '2',
            '-H', 'User-Agent: darner-update', '--output', $file, $url)
        & curl.exe @args
        $last = $LASTEXITCODE
        if ($last -eq 0 -and (Test-Path -LiteralPath $file -PathType Leaf)) { return }
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        if ($try -lt 3) { Start-Sleep -Seconds 1 }
    }
    throw "could not download media $url (curl exit $last)"
}

function Sync-MediaPack([string]$to, [string]$tmp, $cat, $mp, $miss) {
    if (-not $cat -or -not $mp -or -not $miss -or -not $miss.Items.Count) { return @{ Installed = 0; Pending = 0 } }
    $themeDir = Join-Path $to 'theme'
    New-Item -ItemType Directory -Force $themeDir | Out-Null
    $work = Join-Path $tmp 'media'
    New-Item -ItemType Directory -Force $work | Out-Null
    $total = $miss.Items.Count
    $totalBytes = [math]::Max([int64]1, [int64]$miss.Bytes)
    $doneBytes = [int64]0
    $installed = 0
    $pending = 0
    for ($i = 0; $i -lt $total; $i++) {
        $entry = $miss.Items[$i]
        $name = [string]$entry.name
        $wantSha = ([string]$entry.sha256).ToLowerInvariant()
        $wantSize = [int64]$entry.size
        Write-Host ("Media {0}/{1}: {2} ({3:N1} MB)" -f ($i + 1), $total, $name, ($wantSize / 1MB))
        $relFs = $name -replace '/', '\'
        $staged = Join-Path $work $relFs
        $stParent = Split-Path $staged -Parent
        if ($stParent) { New-Item -ItemType Directory -Force $stParent | Out-Null }
        Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
        $parts = @(if ($entry.parts) { $entry.parts } elseif ($entry.path) { [string]$entry.path })
        if (-not $parts.Count) { throw "invalid media entry (no path/parts): $name" }
        if ($parts.Count -eq 1) {
            $rel = [string]$parts[0]
            if ($rel -notmatch '^theme/(?:(?:fonts|mods)/)?[a-zA-Z0-9][a-zA-Z0-9._-]{0,140}$' -or $rel -match '\.\.') { throw "unsafe media path: $rel" }
            Save-MediaPart "$($cat.baseUrl)/$rel" $staged $cat.allowedHost
        } else {
            $outStream = [IO.File]::Create($staged)
            try {
                for ($pi = 0; $pi -lt $parts.Count; $pi++) {
                    $rel = [string]$parts[$pi]
                    if ($rel -notmatch '^theme/(?:(?:fonts|mods)/)?[a-zA-Z0-9][a-zA-Z0-9._-]{0,140}$' -or $rel -match '\.\.') { throw "unsafe media part path: $rel" }
                    $partTmp = Join-Path $work ("part-$i-$pi.bin")
                    Save-MediaPart "$($cat.baseUrl)/$rel" $partTmp $cat.allowedHost
                    $inStream = [IO.File]::OpenRead($partTmp)
                    try { $inStream.CopyTo($outStream) } finally { $inStream.Dispose() }
                    Remove-Item -LiteralPath $partTmp -Force -ErrorAction SilentlyContinue
                }
            } finally { $outStream.Dispose() }
        }
        $stInfo = Get-Item -LiteralPath $staged -ErrorAction SilentlyContinue
        if (-not $stInfo -or $stInfo.Length -ne $wantSize) {
            Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
            throw "media size mismatch for $name"
        }
        $gotSha = (Get-Sha256 $staged).ToLowerInvariant()
        if ($gotSha -ne $wantSha) {
            Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
            throw "media SHA-256 mismatch for $name"
        }
        $dst = Join-Path $themeDir $relFs
        $dstParent = Split-Path $dst -Parent
        if ($dstParent) { New-Item -ItemType Directory -Force $dstParent | Out-Null }
        $pendDst = "$dst.pending"
        try {
            Copy-Item -LiteralPath $staged -Destination $dst -Force
            if (Test-Path -LiteralPath $pendDst -PathType Leaf) { Remove-Item -LiteralPath $pendDst -Force -ErrorAction SilentlyContinue }
            $installed++
        } catch {
            Copy-Item -LiteralPath $staged -Destination $pendDst -Force
            $pending++
        }
        Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
        $doneBytes += $wantSize
        $pct = [math]::Min(99, [int][math]::Round(($doneBytes * 100.0) / $totalBytes))
        [Console]::Error.WriteLine("$pct%")
    }
    [Console]::Error.WriteLine('100%')
    @{ Installed = $installed; Pending = $pending }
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
        if ($MediaOnly) {
            $mCat = Get-MediaCatalog $To
            if (-not $mCat) { Write-Host 'No media pack catalog configured.'; return 0 }
            $mp = Get-MediaPackManifest $tmp $mCat
            if (-not $mp) { throw "could not reach media CDN ($($mCat.allowedHost))" }
            $miss = Get-MissingMediaFiles $To $mp
            if (-not $miss.Items.Count) { Write-Host "Media pack up to date (v$($mp.version))"; return 0 }
            if ($Check) { Write-Host ("Media: " + (Format-MediaLabel $mp $miss)); return 2 }
            $ms = Sync-MediaPack $To $tmp $mCat $mp $miss
            Write-Host ("Media pack v{0} ready: {1} installed, {2} queued for restart" -f $mp.version, $ms.Installed, $ms.Pending)
            return 0
        }
        $old = Read-Manifest $manifest
        $script:Branch = Resolve-Branch $Branch $old
        $latest = Get-Latest $tmp $UiBranch
        $prof = Get-BuildProfile $To
        $short = $latest.sha.Substring(0, 7)
        $missingStandalone = $standalone -and ((@('scripts\LauncherStub.cs', 'apps\darner\launcher-gtavi.ico', 'catalogs\engines.json', 'catalogs\workshop.json', 'catalogs\media.json', 'scripts\get-workshop.ps1', 'scripts\get-news.ps1', 'scripts\get-homestead.ps1', 'scripts\get-samesky.ps1', 'scripts\get-dws.ps1', 'scripts\get-jfcontrols.ps1', 'scripts\get-vicehook.ps1') | Where-Object { -not (Test-Path -LiteralPath (Join-Path $To $_) -PathType Leaf) }).Count -gt 0 -or -not (Test-Path -LiteralPath (Join-Path $To 'Launcher-GTA-VI.exe') -PathType Leaf))
        $newFiles = (-not $EngineOnly) -and (-not $old -or $old.sha -ne $latest.sha -or $old.uiBranch -ne $UiBranch -or $missingStandalone)
        $owed = (-not $LauncherOnly) -and (-not $EngineOnly) -and [bool]($old -and -not $old.built -and $prof -and -not $NoBuild)
        $exePath = Join-Path $To 'darner.exe'
        $have = if (Test-Path -LiteralPath $exePath -PathType Leaf) { Get-Sha256 $exePath } else { '' }
        $oldExe = if ($old) { $old.exe } else { $null }
        $rb = if (-not $LauncherOnly -and -not $prof -and -not $NoBuild) { Get-ReleaseBuild $tmp $script:Branch } else { $null }
        $exeNew = (-not $LauncherOnly) -and (Test-ExeOwed $rb $prof $have $exePath $oldExe)
        $rbLabel = Get-ReleaseLabel $rb
        $mCat = if (-not $EngineOnly) { Get-MediaCatalog $To } else { $null }
        $mp = if ($mCat) { Get-MediaPackManifest $tmp $mCat } else { $null }
        $mMiss = if ($mp) { Get-MissingMediaFiles $To $mp } else { @{ Items = @(); Bytes = [int64]0 } }
        $mediaNew = [bool]($mMiss.Items.Count -gt 0)
        $mediaLabel = if ($mediaNew) { Format-MediaLabel $mp $mMiss } else { '' }
        if (-not $newFiles -and -not $owed -and -not $exeNew -and -not $mediaNew) { Write-Host "Up to date: $short ($($latest.message))"; return 0 }
        if ($Check) { Write-Host (Format-UpdateCheckLine $newFiles $owed $exeNew $short $latest.message $rbLabel $mediaLabel); return 2 }

        $r = @{ Files = $(if ($old) { $old.files } else { @{} }); Changed = @(); Kept = @() }
        $backup = Join-Path $vhome ('update-backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        if ($newFiles) {
            Write-Host "Downloading $Repo [$UiBranch] $short ($($latest.message))"
            $zip = Join-Path $tmp 'source.zip'
            Save-Url "https://codeload.github.com/$Repo/zip/$($latest.sha)" $zip
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            try {
                [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $tmp 'x'))
            } catch {
                Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
                throw "the downloaded archive is truncated or corrupt (try again): $($_.Exception.Message)"
            }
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
            if (-not $mCat) {
                $mCat = Get-MediaCatalog $To
                if ($mCat) {
                    $mp = Get-MediaPackManifest $tmp $mCat
                    if ($mp) { $mMiss = Get-MissingMediaFiles $To $mp; $mediaNew = [bool]($mMiss.Items.Count -gt 0) }
                }
            }
        }
        if ($mediaNew -and -not $EngineOnly -and $mCat -and $mp) {
            try {
                $ms = Sync-MediaPack $To $tmp $mCat $mp $mMiss
                Write-Host ("Media pack v{0} synced from Cloudflare: {1} installed, {2} queued" -f $mp.version, $ms.Installed, $ms.Pending)
            } catch {
                Write-Host ("Media pack skipped: $($_.Exception.Message)")
            }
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
            Write-Host ("Downloading darner.exe {0} ({1:N0} MB) from {2}" -f $rbLabel, ($rb.size / 1MB), $rb.source)
            $dl = Join-Path $tmp 'darner.exe'
            Save-Url $rb.url $dl
            $dlItem = Get-Item -LiteralPath $dl
            if ($rb.size -gt 0 -and $dlItem.Length -ne $rb.size) { throw "the downloaded darner.exe size ($($dlItem.Length)) does not match release ($($rb.size)): nothing was replaced" }
            if (-not (Test-ValidPe $dl)) { throw 'the downloaded darner.exe is not a valid Windows executable: nothing was replaced' }
            $dlSha = Get-Sha256 $dl
            if ($rb.sha256 -and $dlSha -ne $rb.sha256) { throw 'the downloaded darner.exe does not match its SHA-256: nothing was replaced' }
            if ($have -and -not ($exeInfo -and $exeInfo.sha256 -eq $have)) {
                New-Item -ItemType Directory -Force $backup | Out-Null
                Copy-Item -LiteralPath $exePath -Destination (Join-Path $backup 'darner.exe') -Force
                Write-Host "The previous darner.exe was kept in $backup"
            }
            try {
                Copy-Item -LiteralPath $dl -Destination $exePath -Force
                $exeInfo = @{ tag = $rb.tag; sha = $rb.sha; sha256 = $dlSha; source = $rb.source }
                Write-Host "darner.exe: $rbLabel"
            } catch { $failed = 'darner.exe is in use (is the game running?): it is replaced at the next update' }
        }
        $shortcutReady = [bool]($old -and $old.shortcutReady)
        $launcherExeBuilt = $false
        if (Test-Path -LiteralPath (Join-Path $To 'scripts\LauncherStub.cs') -PathType Leaf) {
            $needStub = (-not (Test-Path -LiteralPath (Join-Path $To 'Launcher-GTA-VI.exe') -PathType Leaf)) -or
                        ($r.Changed -contains 'scripts\LauncherStub.cs') -or
                        ($r.Changed -contains 'apps\darner\launcher-gtavi.ico')
            if ($needStub) {
                if (Build-LauncherExe $To) {
                    $launcherExeBuilt = $true
                    Write-Host 'Built Launcher-GTA-VI.exe (GTA VI logo, no CMD window)'
                }
            }
        }
        if (Test-Path -LiteralPath (Join-Path $To 'Launcher-GTA-VI.exe') -PathType Leaf) {
            $createSc = (-not $shortcutReady) -or $launcherExeBuilt
            $scRes = Sync-DesktopShortcut $To '' -CreateIfMissing:$createSc
            if ($scRes.Upgraded -gt 0) { Write-Host ("Desktop shortcut upgraded to Launcher-GTA-VI.exe ({0})" -f $scRes.Upgraded) }
            if ($scRes.Created) { Write-Host 'Desktop shortcut created: Launcher GTA VI.lnk' }
            $shortcutReady = $true
        }
        $savedSha  = if ($EngineOnly -and $old -and $old.sha) { $old.sha } else { $latest.sha }
        $savedDate = if ($EngineOnly -and $old -and $old.date) { $old.date } else { $latest.date }
        $savedMsg  = if ($EngineOnly -and $old -and $old.message) { $old.message } else { $latest.message }
        $m = [ordered]@{ repo = $Repo; branch = $script:Branch; uiBranch = $UiBranch; sha = $savedSha; date = $savedDate; message = $savedMsg; built = $built; shortcutReady = $shortcutReady
            kept = $r.Kept.Count; backup = $(if ($r.Kept.Count) { $backup } else { '' }); exe = $exeInfo; files = $r.Files }
        $m | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $manifest -Encoding UTF8
        if ($failed) { throw $failed }
        Write-Host "Done: $short ($($latest.message))"
        0
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

try { exit (Invoke-Update) }
catch { [Console]::Error.WriteLine("update: $($_.Exception.Message)"); exit 1 }
