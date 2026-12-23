# Universal Workshop installer for Liquid Glass (Engines & Mods) - ASCII only, PS 5.1 safe.
# Downloads official GitHub / gtahub.st releases with curl progress, SHA-256 verification,
# path-traversal guards, automatic backups for VISE/App Dock, and save-safe layout.

param(
    [ValidateSet('engine', 'mod')]
    [string]$Kind = 'mod',
    [string]$Id = '',
    [string]$To = (Join-Path $env:LOCALAPPDATA 'darner'),
    [string]$ModsDir = '',
    [string]$RunnerDir = (Split-Path $PSScriptRoot -Parent),
    [string]$CatalogDir = (Join-Path (Split-Path $PSScriptRoot -Parent) 'catalogs'),
    [switch]$OfflineHelperCheck
)

$ErrorActionPreference = 'Stop'

$script:AllowedHosts = @(
    'github.com',
    'api.github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'raw.githubusercontent.com',
    'git.gtahub.st'
)

function Test-AllowedUrl {
    param([string]$Url)
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    try {
        $u = [Uri]$Url
        if ($u.Scheme -ne 'https') { return $false }
        $h = $u.Host.ToLowerInvariant()
        if ($script:AllowedHosts -contains $h) { return $true }
        if ($h.EndsWith('.githubusercontent.com')) { return $true }
        return $false
    } catch {
        return $false
    }
}

function Enable-ViseOverlayForHud {
    param([string]$TargetRunnerDir)
    if (-not $TargetRunnerDir) { return }
    $iniPath = Join-Path $TargetRunnerDir 'vise.ini'
    if (-not (Test-Path -LiteralPath $iniPath -PathType Leaf)) {
        New-Item -ItemType Directory -Force -Path $TargetRunnerDir | Out-Null
        [IO.File]::WriteAllText($iniPath, "[vise]`r`ntick_hz = 30`r`ngame_tick = frame`r`npoll_interval_ms = 1000`r`nlog_level = warn`r`nenable_luau_watch = true`r`nenable_plugin_watch = false`r`nenable_overlay = true`r`nframe_gen_compat = off`r`n", [Text.UTF8Encoding]::new($false))
        return
    }
    $bakPath = Join-Path $TargetRunnerDir 'vise.ini.bak-no-overlay'
    if (-not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
        Copy-Item -LiteralPath $iniPath -Destination $bakPath -Force
    }
    $txt = Get-Content -LiteralPath $iniPath -Raw -Encoding UTF8
    if ($txt -match '(?m)^enable_overlay\s*=') {
        $txt = $txt -replace '(?m)^enable_overlay\s*=.*$', 'enable_overlay = true'
    } else {
        $txt = $txt.TrimEnd() + "`r`nenable_overlay = true"
    }
    if ($txt -match '(?m)^frame_gen_compat\s*=') {
        $txt = $txt -replace '(?m)^frame_gen_compat\s*=.*$', 'frame_gen_compat = off'
    } else {
        $txt = $txt.TrimEnd() + "`r`nframe_gen_compat = off"
    }
    [IO.File]::WriteAllText($iniPath, ($txt.TrimEnd() + "`r`n"), [Text.UTF8Encoding]::new($false))
}

function Test-SafeRelativePath {
    param([string]$Rel)
    if ([string]::IsNullOrWhiteSpace($Rel)) { return $false }
    if ($Rel.Contains('..') -or $Rel.StartsWith('\') -or $Rel.StartsWith('/') -or $Rel.Contains(':')) {
        return $false
    }
    return $true
}

function Invoke-CurlDownload {
    param(
        [string]$Url,
        [string]$DestPath,
        [switch]$Silent
    )
    if (-not (Test-AllowedUrl $Url)) {
        throw "Refused download from untrusted host: $Url"
    }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curl)) {
        throw 'curl.exe not found in System32'
    }
    $args = @('-fL', '--connect-timeout', '12', '--max-time', '600', '-A', 'LiquidGlass-GTA6-Launcher/2.0')
    if ($Silent) { $args += '-sS' } else { $args += '-#' }
    $args += @('-o', $DestPath, $Url)
    & $curl @args
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $DestPath)) {
        throw "Download failed (curl exit $LASTEXITCODE): $Url"
    }
}

# Parses GitHub's zero-quota expanded_assets HTML fragment into asset objects (name, browser_download_url, digest).
function Parse-ExpandedAssetsHtml {
    param([string]$Html)
    $list = @()
    if ([string]::IsNullOrWhiteSpace($Html)) { return $list }
    $seen = @{}
    foreach ($li in [regex]::Matches($Html, '(?is)<li\b[^>]*>.*?</li>')) {
        $block = $li.Value
        if ($block -match 'href="(/[^"]+/releases/download/[^"]+)"') {
            $relHref = $Matches[1]
            if ($seen.ContainsKey($relHref)) { continue }
            $seen[$relHref] = $true
            $fullUrl = 'https://github.com' + $relHref
            $leaf = [Uri]::UnescapeDataString((Split-Path ($relHref -replace '/','\') -Leaf))
            $dig = ''
            if ($block -match '(sha256:[0-9a-fA-F]{64})') { $dig = $Matches[1].ToLowerInvariant() }
            $list += [pscustomobject]@{
                name                 = $leaf
                browser_download_url = $fullUrl
                digest               = $dig
            }
        }
    }
    if ($list.Count -eq 0) {
        foreach ($m in [regex]::Matches($Html, 'href="(/[^"]+/releases/download/[^"]+)"')) {
            $relHref = $m.Groups[1].Value
            if ($seen.ContainsKey($relHref)) { continue }
            $seen[$relHref] = $true
            $list += [pscustomobject]@{
                name                 = [Uri]::UnescapeDataString((Split-Path ($relHref -replace '/','\') -Leaf))
                browser_download_url = 'https://github.com' + $relHref
                digest               = ''
            }
        }
    }
    return $list
}

# Resolves the latest release that actually contains an asset matching $Item.assetPattern.
# Uses zero-quota GitHub releases.atom + expanded_assets HTML first (immune to 60/hr API rate limits,
# supports prerelease-only repos like SameSky, and skips fresh tags whose CI assets are not uploaded yet).
function Resolve-ReleaseAndAsset {
    param($Item)
    $tmp = [IO.Path]::GetTempFileName()
    try {
        if ($Item.provider -eq 'gtahub') {
            $apiUrl = "https://git.gtahub.st/api/v1/repos/$($Item.repo)/releases?limit=6"
            Invoke-CurlDownload -Url $apiUrl -DestPath $tmp -Silent
            $rels = (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
            foreach ($r in @($rels)) {
                if (-not $r -or $r.draft) { continue }
                $a = @($r.assets | Where-Object { $_.name -match $Item.assetPattern }) | Select-Object -First 1
                if ($a) { return @{ Release = $r; Asset = $a; Tag = ([string]$r.tag_name) } }
            }
            throw "No matching asset ($($Item.assetPattern)) on gtahub for $($Item.repo)"
        }

        $tags = @()
        if ($Item.releaseTag -and $Item.releaseTag -ne 'latest') {
            $tags += [string]$Item.releaseTag
        } else {
            $atomUrl = "https://github.com/$($Item.repo)/releases.atom"
            try {
                Invoke-CurlDownload -Url $atomUrl -DestPath $tmp -Silent
                $atomTxt = (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8).TrimStart([char]0xFEFF)
                foreach ($tm in [regex]::Matches($atomTxt, '/releases/tag/([^"&<>]+)')) {
                    $tg = [Uri]::UnescapeDataString($tm.Groups[1].Value)
                    if ($tg -and ($tags -notcontains $tg)) { $tags += $tg }
                    if ($tags.Count -ge 4) { break }
                }
            } catch { }
        }

        foreach ($tg in $tags) {
            try {
                $eaUrl = "https://github.com/$($Item.repo)/releases/expanded_assets/$([Uri]::EscapeDataString($tg))"
                Invoke-CurlDownload -Url $eaUrl -DestPath $tmp -Silent
                $eaHtml = [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8)
                $assets = @(Parse-ExpandedAssetsHtml $eaHtml)
                $a = @($assets | Where-Object { $_.name -match $Item.assetPattern }) | Select-Object -First 1
                if ($a) {
                    $fakeRel = [pscustomobject]@{ tag_name = $tg; assets = $assets }
                    return @{ Release = $fakeRel; Asset = $a; Tag = $tg }
                }
            } catch { }
        }

        # Fallback to GitHub REST API (/releases?per_page=5 covers prereleases too)
        $apiUrl = if ($Item.releaseTag -and $Item.releaseTag -ne 'latest') {
            "https://api.github.com/repos/$($Item.repo)/releases/tags/$($Item.releaseTag)"
        } else {
            "https://api.github.com/repos/$($Item.repo)/releases?per_page=5"
        }
        Invoke-CurlDownload -Url $apiUrl -DestPath $tmp -Silent
        $parsed = (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
        $candidates = if ($parsed -is [array]) { $parsed } else { @($parsed) }
        foreach ($r in $candidates) {
            if (-not $r -or $r.draft) { continue }
            $a = @($r.assets | Where-Object { $_.name -match $Item.assetPattern }) | Select-Object -First 1
            if ($a) { return @{ Release = $r; Asset = $a; Tag = ([string]$r.tag_name) } }
        }
        throw "No matching asset ($($Item.assetPattern)) found for $($Item.repo)"
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Resolve-ExpectedSha256 {
    param($Rel, $Asset)
    # 1. Check GitHub asset digest ("sha256:...")
    if ($Asset.digest -and $Asset.digest -match '^sha256:([0-9a-fA-F]{64})$') {
        return $Matches[1].ToLowerInvariant()
    }
    # 2. Check SHA256SUMS.txt or <asset>.sha256 or build.json in same release
    $sumAsset = $Rel.assets | Where-Object { $_.name -match 'SHA256SUMS|sha256' -or $_.name -eq 'build.json' } | Select-Object -First 1
    if ($sumAsset -and $sumAsset.browser_download_url) {
        $tmp = [IO.Path]::GetTempFileName()
        try {
            Invoke-CurlDownload -Url $sumAsset.browser_download_url -DestPath $tmp -Silent
            $txt = (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8).TrimStart([char]0xFEFF)
            if ($sumAsset.name -eq 'build.json') {
                $bj = $txt | ConvertFrom-Json
                if ($bj.sha256 -and $bj.sha256 -match '^[0-9a-fA-F]{64}$') { return $bj.sha256.ToLowerInvariant() }
            } else {
                foreach ($line in ($txt -split "`r?`n")) {
                    if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') {
                        $h = $Matches[1].ToLowerInvariant()
                        $n = $Matches[2].Trim()
                        if ($n -eq $Asset.name -or (Split-Path $n -Leaf) -eq $Asset.name) { return $h }
                    }
                }
            }
        } catch {} finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
    return ''
}

function Expand-ZipSafe {
    param([string]$ZipPath, [string]$DestDir)
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
    $rootFull = [IO.Path]::GetFullPath($DestDir)
    if (-not $rootFull.EndsWith([IO.Path]::DirectorySeparatorChar)) { $rootFull += [IO.Path]::DirectorySeparatorChar }
    $zip = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $zip.Entries) {
            if ([string]::IsNullOrEmpty($entry.Name)) { continue }
            $rel = $entry.FullName.Replace('/', '\')
            if (-not (Test-SafeRelativePath $rel)) {
                throw "Blocked unsafe path in archive: $($entry.FullName)"
            }
            $target = [IO.Path]::GetFullPath((Join-Path $DestDir $rel))
            if (-not $target.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) {
                throw "Blocked path traversal in archive: $($entry.FullName)"
            }
            $parent = Split-Path $target -Parent
            if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
        }
    } finally {
        $zip.Dispose()
    }
}

function Get-SingleNestedRoot {
    param([string]$Dir)
    $dirs = @(Get-ChildItem -LiteralPath $Dir -Directory)
    $files = @(Get-ChildItem -LiteralPath $Dir -File)
    if ($dirs.Count -eq 1 -and $files.Count -eq 0) {
        return $dirs[0].FullName
    }
    return $Dir
}

function Save-InstalledRecord {
    param([string]$BaseDir, [string]$Kind, [string]$Id, [string]$Version, [string]$Path)
    $recFile = Join-Path $BaseDir 'workshop-installed.json'
    $data = @{ engines = @{}; mods = @{} }
    if (Test-Path -LiteralPath $recFile) {
        try {
            $raw = (Get-Content -LiteralPath $recFile -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
            foreach ($k in @('engines', 'mods')) {
                if ($raw.$k) {
                    foreach ($p in $raw.$k.PSObject.Properties) {
                        $data[$k][$p.Name] = $p.Value
                    }
                }
            }
        } catch {}
    }
    $bucket = if ($Kind -eq 'engine') { 'engines' } else { 'mods' }
    $data[$bucket][$Id] = [pscustomobject]@{
        version     = $Version
        installedAt = [DateTimeOffset]::UtcNow.ToString('o')
        path        = $Path
    }
    $json = $data | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($recFile, $json, [Text.UTF8Encoding]::new($false))
}

if ($OfflineHelperCheck) {
    Write-Output 'WORKSHOP_HELPER_LOADED'
    exit 0
}

if (-not $Id) { throw 'Missing -Id parameter' }

# Load catalog (prefer whichever of cached remote catalog or bundled catalog is newer)
$catFile = if ($Kind -eq 'engine') { 'engines.json' } else { 'workshop.json' }
$cachedCat = Join-Path (Join-Path $To 'catalogs') $catFile
$bundledCat = Join-Path $CatalogDir $catFile
$srcCat = $bundledCat
if ((Test-Path -LiteralPath $cachedCat) -and (Test-Path -LiteralPath $bundledCat)) {
    if ((Get-Item -LiteralPath $cachedCat).LastWriteTimeUtc -gt (Get-Item -LiteralPath $bundledCat).LastWriteTimeUtc) {
        $srcCat = $cachedCat
    }
} elseif (Test-Path -LiteralPath $cachedCat) {
    $srcCat = $cachedCat
}
if (-not (Test-Path -LiteralPath $srcCat)) { throw "Catalog not found: $srcCat" }

$cat = (Get-Content -LiteralPath $srcCat -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
$list = if ($Kind -eq 'engine') { $cat.engines } else { $cat.mods }
$item = $list | Where-Object { $_.id -eq $Id } | Select-Object -First 1
if (-not $item) { throw "Unknown $Kind id: $Id" }
if ($item.installType -eq 'linux-only') {
    throw "$($item.name) is Linux-only for now and cannot be installed on Windows"
}

Write-Output "Resolving latest release for $($item.name)..."
$resolved = Resolve-ReleaseAndAsset $item
$rel = $resolved.Release
$asset = $resolved.Asset
$tag = if ($resolved.Tag) { [string]$resolved.Tag } else { 'latest' }

$work = Join-Path ([IO.Path]::GetTempPath()) ("lg-ws-" + $Id + "-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null

try {
    $dlPath = Join-Path $work $asset.name
    Write-Output "Downloading $($asset.name) ($tag)..."
    Invoke-CurlDownload -Url $asset.browser_download_url -DestPath $dlPath

    $expectedSha = Resolve-ExpectedSha256 $rel $asset
    if ($expectedSha) {
        Write-Output 'Verifying SHA-256...'
        $actualSha = (Get-FileHash -LiteralPath $dlPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualSha -ne $expectedSha) {
            throw "SHA-256 mismatch for $($asset.name): got $actualSha expected $expectedSha"
        }
    }

    # --- ENGINE INSTALL ---
    if ($Kind -eq 'engine') {
        if ($item.installType -eq 'darner-root') {
            $dst = Join-Path $RunnerDir 'darner.exe'
            $bak = Join-Path $RunnerDir 'darner.exe.bak'
            if (Test-Path -LiteralPath $dst) { Copy-Item -LiteralPath $dst -Destination $bak -Force }
            Copy-Item -LiteralPath $dlPath -Destination $dst -Force
            Save-InstalledRecord -BaseDir $To -Kind 'engine' -Id $Id -Version $tag -Path $dst
            Write-Output "Installed $($item.name) ($tag) to $dst"
            exit 0
        }

        $engDir = Join-Path (Join-Path $To 'engines') $Id
        New-Item -ItemType Directory -Force -Path $engDir | Out-Null

        if ($item.installType -eq 'engine-exe') {
            $dst = Join-Path $engDir $item.launchExe
            Copy-Item -LiteralPath $dlPath -Destination $dst -Force
            Save-InstalledRecord -BaseDir $To -Kind 'engine' -Id $Id -Version $tag -Path $engDir
            Write-Output "Installed $($item.name) ($tag) to $engDir"
            exit 0
        }

        if ($item.installType -eq 'engine-zip') {
            $extDir = Join-Path $work 'extracted'
            Write-Output 'Extracting archive...'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $srcRoot = Get-SingleNestedRoot $extDir
            $preserve = @('settings.ini', 'launcher.json', 'vise.ini', 'lmb.toml')
            foreach ($f in Get-ChildItem -LiteralPath $srcRoot -Recurse -File) {
                $relPath = $f.FullName.Substring($srcRoot.Length).TrimStart('\')
                $dstFile = Join-Path $engDir $relPath
                if (($preserve -contains $f.Name.ToLowerInvariant()) -and (Test-Path -LiteralPath $dstFile)) {
                    continue
                }
                $dp = Split-Path $dstFile -Parent
                if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                Copy-Item -LiteralPath $f.FullName -Destination $dstFile -Force
            }
            Save-InstalledRecord -BaseDir $To -Kind 'engine' -Id $Id -Version $tag -Path $engDir
            Write-Output "Installed $($item.name) ($tag) to $engDir"
            exit 0
        }
    }

    # --- MOD INSTALL ---
    $modsDir = if ($ModsDir) { $ModsDir } else { Join-Path $To 'mods' }
    New-Item -ItemType Directory -Force -Path $modsDir | Out-Null

    # Auto-install dependencies if missing
    if ($item.deps -and $item.deps.Count -gt 0) {
        foreach ($dep in $item.deps) {
            $depReady = $false
            if ($dep -eq 'vicehook') { $depReady = Test-Path -LiteralPath (Join-Path $modsDir 'ViceHook.dll') }
            elseif ($dep -eq 'vise') { $depReady = Test-Path -LiteralPath (Join-Path $RunnerDir 'vise_core.dll') }
            elseif ($dep -eq 'phone-kit') { $depReady = Test-Path -LiteralPath (Join-Path $RunnerDir 'plugins\phone-kit.asi') }
            if (-not $depReady) {
                Write-Output "Installing dependency: $dep..."
                & $PSCommandPath -Kind mod -Id $dep -To $To -ModsDir $modsDir -RunnerDir $RunnerDir -CatalogDir $CatalogDir
            }
        }
    }

    # Handle conflicting mods cleanly (save-safe disable)
    if ($item.conflictsWith) {
        foreach ($cf in $item.conflictsWith) {
            $cp = Join-Path $modsDir $cf
            if (Test-Path -LiteralPath $cp) {
                Move-Item -LiteralPath $cp -Destination "$cp.disabled" -Force
            }
        }
    }

    switch ($item.installType) {
        'vicehook' {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $vh = Get-ChildItem -LiteralPath $extDir -Recurse -Filter 'ViceHook.dll' | Select-Object -First 1
            if (-not $vh) { throw 'ViceHook.dll not found in archive' }
            Copy-Item -LiteralPath $vh.FullName -Destination (Join-Path $modsDir 'ViceHook.dll') -Force
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path (Join-Path $modsDir 'ViceHook.dll')
        }
        'vise-core' {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
            New-Item -ItemType Directory -Force -Path (Join-Path $RunnerDir 'plugins'), (Join-Path $RunnerDir 'profiles'), (Join-Path $RunnerDir 'scripts\lib') | Out-Null
            foreach ($f in @('vise_core.dll', 'xinput1_4.dll', 'vise-bundle.json')) {
                $sf = Join-Path $root $f
                if (Test-Path -LiteralPath $sf) { Copy-Item -LiteralPath $sf -Destination (Join-Path $RunnerDir $f) -Force }
            }
            if (Test-Path -LiteralPath (Join-Path $root 'plugins\vise-luau.asi')) {
                Copy-Item -LiteralPath (Join-Path $root 'plugins\vise-luau.asi') -Destination (Join-Path $RunnerDir 'plugins\vise-luau.asi') -Force
            }
            if (Test-Path -LiteralPath (Join-Path $root 'profiles')) {
                Copy-Item -Path (Join-Path $root 'profiles\*') -Destination (Join-Path $RunnerDir 'profiles\') -Force
            }
            if (Test-Path -LiteralPath (Join-Path $root 'scripts\lib')) {
                Copy-Item -Path (Join-Path $root 'scripts\lib\*') -Destination (Join-Path $RunnerDir 'scripts\lib\') -Recurse -Force
            }
            $iniPath = Join-Path $RunnerDir 'vise.ini'
            if (-not (Test-Path -LiteralPath $iniPath)) {
                [IO.File]::WriteAllText($iniPath, "[vise]`r`ntick_hz = 30`r`ngame_tick = frame`r`npoll_interval_ms = 1000`r`nlog_level = warn`r`nenable_luau_watch = true`r`nenable_plugin_watch = false`r`nenable_overlay = false`r`n", [Text.UTF8Encoding]::new($false))
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path (Join-Path $RunnerDir 'vise_core.dll')
        }
        'phone-kit' {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
            foreach ($sub in @('plugins', 'scripts')) {
                $s = Join-Path $root $sub
                if (Test-Path -LiteralPath $s) {
                    foreach ($f in Get-ChildItem -LiteralPath $s -Recurse -File) {
                        $relPath = $f.FullName.Substring($s.Length).TrimStart('\')
                        $dst = Join-Path (Join-Path $RunnerDir $sub) $relPath
                        $dp = Split-Path $dst -Parent
                        if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                        Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
                    }
                }
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path (Join-Path $RunnerDir 'plugins\phone-kit.asi')
        }
        'app-dock' {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
            $curCore = Join-Path $RunnerDir 'vise_core.dll'
            $bakCore = Join-Path $RunnerDir 'vise_core.dll.before-appdock'
            if ((Test-Path -LiteralPath $curCore) -and -not (Test-Path -LiteralPath $bakCore)) {
                Copy-Item -LiteralPath $curCore -Destination $bakCore -Force
            }
            $newCore = Get-ChildItem -LiteralPath $root -Recurse -Filter 'vise_core.dll' | Select-Object -First 1
            $hubLuau = Get-ChildItem -LiteralPath $root -Recurse -Filter 'vodka_apps_hub.luau' | Select-Object -First 1
            if ($newCore) { Copy-Item -LiteralPath $newCore.FullName -Destination $curCore -Force }
            if ($hubLuau) {
                New-Item -ItemType Directory -Force -Path (Join-Path $RunnerDir 'scripts') | Out-Null
                Copy-Item -LiteralPath $hubLuau.FullName -Destination (Join-Path $RunnerDir 'scripts\vodka_apps_hub.luau') -Force
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path (Join-Path $RunnerDir 'scripts\vodka_apps_hub.luau')
        }
        { $_ -in @('dll-mods', 'asi-mods') } {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
            $srcMods = Join-Path $root 'mods'
            $copyFrom = if (Test-Path -LiteralPath $srcMods) { $srcMods } else { $root }
            $preserveData = @('homestead-owned.tsv', 'homestead-settings.tsv', 'homestead-ledger.tsv', 'zombiemode.ini', 'wheelbridge.ini')
            foreach ($f in Get-ChildItem -LiteralPath $copyFrom -Recurse -File) {
                if ($f.Name -match '(?i)^(ViceHook\.dll|install\.bat|install\.cmd|README.*)$') { continue }
                if (($preserveData -contains $f.Name.ToLowerInvariant()) -and (Test-Path -LiteralPath (Join-Path $modsDir $f.FullName.Substring($copyFrom.Length).TrimStart('\')))) { continue }
                $relPath = $f.FullName.Substring($copyFrom.Length).TrimStart('\')
                $dst = Join-Path $modsDir $relPath
                $dp = Split-Path $dst -Parent
                if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
            }
            $dis = Join-Path $modsDir ($item.primaryFile + '.disabled')
            if (Test-Path -LiteralPath $dis) { Remove-Item -LiteralPath $dis -Force -ErrorAction SilentlyContinue }
            if ($item.companionFiles) {
                foreach ($cp in @($item.companionFiles)) {
                    $cdis = Join-Path $modsDir ([string]$cp + '.disabled')
                    if (Test-Path -LiteralPath $cdis) { Remove-Item -LiteralPath $cdis -Force -ErrorAction SilentlyContinue }
                }
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path (Join-Path $modsDir $item.primaryFile)
        }
        { $_ -in @('asi-single', 'dll-single') } {
            $dst = Join-Path $modsDir $item.primaryFile
            Copy-Item -LiteralPath $dlPath -Destination $dst -Force
            if ($item.extraAssetPattern) {
                $ex = $rel.assets | Where-Object { $_.name -match $item.extraAssetPattern } | Select-Object -First 1
                if ($ex) {
                    $exDst = Join-Path $modsDir $ex.name
                    if (-not (Test-Path -LiteralPath $exDst)) {
                        Invoke-CurlDownload -Url $ex.browser_download_url -DestPath $exDst -Silent
                    }
                }
            }
            if ($item.defaultIni -and $item.defaultIniContent) {
                $iniDst = Join-Path $modsDir $item.defaultIni
                if (-not (Test-Path -LiteralPath $iniDst)) {
                    [IO.File]::WriteAllText($iniDst, $item.defaultIniContent, [Text.UTF8Encoding]::new($false))
                }
            }
            $dis = "$dst.disabled"
            if (Test-Path -LiteralPath $dis) { Remove-Item -LiteralPath $dis -Force -ErrorAction SilentlyContinue }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path $dst
        }
        { $_ -in @('vise-luau', 'vise-pack') } {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
            if ((-not (Test-Path -LiteralPath (Join-Path $root 'scripts'))) -and (Test-Path -LiteralPath (Join-Path $root 'bin\scripts'))) {
                $root = Join-Path $root 'bin'
            }
            $hasStructured = (Test-Path -LiteralPath (Join-Path $root 'scripts')) -or (Test-Path -LiteralPath (Join-Path $root 'plugins'))
            if ($hasStructured) {
                foreach ($sub in @('scripts', 'plugins', 'mods')) {
                    $s = Join-Path $root $sub
                    if (Test-Path -LiteralPath $s) {
                        foreach ($f in Get-ChildItem -LiteralPath $s -Recurse -File) {
                            $relPath = $f.FullName.Substring($s.Length).TrimStart('\')
                            $dst = Join-Path (Join-Path $RunnerDir $sub) $relPath
                            $dp = Split-Path $dst -Parent
                            if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                            Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
                        }
                    }
                }
            } else {
                $scriptsDir = Join-Path $RunnerDir 'scripts'
                New-Item -ItemType Directory -Force -Path $scriptsDir | Out-Null
                foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File) {
                    if ($f.Name -match '(?i)^(README|LICENSE)') { continue }
                    $relPath = $f.FullName.Substring($root.Length).TrimStart('\')
                    $dst = Join-Path $scriptsDir $relPath
                    $dp = Split-Path $dst -Parent
                    if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                    Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
                }
            }
            $primaryPath = Join-Path $RunnerDir ($item.primaryFile -replace '/', '\')
            if (Test-Path -LiteralPath "$primaryPath.disabled") { Remove-Item -LiteralPath "$primaryPath.disabled" -Force -ErrorAction SilentlyContinue }
            if ($item.companionFiles) {
                foreach ($cp in @($item.companionFiles)) {
                    $cdis = (Join-Path $RunnerDir (([string]$cp) -replace '/', '\')) + '.disabled'
                    if (Test-Path -LiteralPath $cdis) { Remove-Item -LiteralPath $cdis -Force -ErrorAction SilentlyContinue }
                }
            }
            if ($item.requiresViseOverlay) {
                Enable-ViseOverlayForHud -TargetRunnerDir $RunnerDir
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path $primaryPath
        }
        'vise-luau-single' {
            $dst = Join-Path $RunnerDir ($item.primaryFile -replace '/', '\')
            $dp = Split-Path $dst -Parent
            if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
            Copy-Item -LiteralPath $dlPath -Destination $dst -Force
            if (Test-Path -LiteralPath "$dst.disabled") { Remove-Item -LiteralPath "$dst.disabled" -Force -ErrorAction SilentlyContinue }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path $dst
        }
        'vise-plugin' {
            $pluginsDir = Join-Path $RunnerDir 'plugins'
            New-Item -ItemType Directory -Force -Path $pluginsDir | Out-Null
            $primaryPath = Join-Path $RunnerDir ($item.primaryFile -replace '/', '\')
            if ($dlPath -match '(?i)\.zip$') {
                $extDir = Join-Path $work 'ext'
                Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
                $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
                $srcDir = if (Test-Path -LiteralPath (Join-Path $root 'plugins')) { Join-Path $root 'plugins' } else { $root }
                foreach ($f in Get-ChildItem -LiteralPath $srcDir -Recurse -File) {
                    if ($f.Name -match '(?i)^(README|LICENSE)') { continue }
                    $relPath = $f.FullName.Substring($srcDir.Length).TrimStart('\')
                    $dst = Join-Path $pluginsDir $relPath
                    if (($f.Extension -ieq '.ini') -and (Test-Path -LiteralPath $dst)) { continue }
                    $dp = Split-Path $dst -Parent
                    if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                    Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
                }
            } else {
                $dp = Split-Path $primaryPath -Parent
                if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                Copy-Item -LiteralPath $dlPath -Destination $primaryPath -Force
            }
            if (Test-Path -LiteralPath "$primaryPath.disabled") { Remove-Item -LiteralPath "$primaryPath.disabled" -Force -ErrorAction SilentlyContinue }
            if ($item.requiresViseOverlay) {
                Enable-ViseOverlayForHud -TargetRunnerDir $RunnerDir
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path $primaryPath
        }
        'discord-rpc' {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
            $rpcDir = Join-Path $To 'GTA6-Discord-RPC'
            New-Item -ItemType Directory -Force -Path $rpcDir, (Join-Path $RunnerDir 'scripts') | Out-Null
            $luau = Get-ChildItem -LiteralPath $root -Recurse -Filter 'discord_rpc.luau' | Select-Object -First 1
            if ($luau) { Copy-Item -LiteralPath $luau.FullName -Destination (Join-Path $RunnerDir 'scripts\discord_rpc.luau') -Force }
            foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File) {
                if ($f.Name -eq 'config.json' -and (Test-Path -LiteralPath (Join-Path $rpcDir 'config.json'))) { continue }
                $relPath = $f.FullName.Substring($root.Length).TrimStart('\')
                $dst = Join-Path $rpcDir $relPath
                $dp = Split-Path $dst -Parent
                if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path (Join-Path $RunnerDir 'scripts\discord_rpc.luau')
        }
        'vice-living' {
            $extDir = Join-Path $work 'ext'
            Expand-ZipSafe -ZipPath $dlPath -DestDir $extDir
            $root = if ((Test-Path -LiteralPath (Join-Path $extDir 'scripts')) -or (Test-Path -LiteralPath (Join-Path $extDir 'plugins')) -or (Test-Path -LiteralPath (Join-Path $extDir 'mods'))) { $extDir } else { Get-SingleNestedRoot $extDir }
            # Copy ViceLiving.asi and data into modsDir while preserving user saves/ini
            $srcMods = Join-Path $root 'mods'
            if (Test-Path -LiteralPath $srcMods) {
                foreach ($f in Get-ChildItem -LiteralPath $srcMods -Recurse -File) {
                    $relPath = $f.FullName.Substring($srcMods.Length).TrimStart('\')
                    $dst = Join-Path $modsDir $relPath
                    $dp = Split-Path $dst -Parent
                    if ($dp) { New-Item -ItemType Directory -Force -Path $dp | Out-Null }
                    Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
                }
            }
            # Install Vice Living v1.16+ native VISE phone bridge directly (no interactive install.ps1 Read-Host)
            $vlLink = Get-ChildItem -LiteralPath $root -Recurse -Filter 'ViceLivingLink.asi' -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($vlLink) {
                New-Item -ItemType Directory -Force -Path (Join-Path $RunnerDir 'plugins') | Out-Null
                Copy-Item -LiteralPath $vlLink.FullName -Destination (Join-Path $RunnerDir 'plugins\ViceLivingLink.asi') -Force
            }
            $vlLuau = Get-ChildItem -LiteralPath $root -Recurse -Filter 'vice_living_phone.luau' -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($vlLuau) {
                New-Item -ItemType Directory -Force -Path (Join-Path $RunnerDir 'scripts') | Out-Null
                Copy-Item -LiteralPath $vlLuau.FullName -Destination (Join-Path $RunnerDir 'scripts\vice_living_phone.luau') -Force
            }
            $oldKitApps = Join-Path $RunnerDir 'scripts\phone_kit\apps'
            if ($vlLink -and $vlLuau -and (Test-Path -LiteralPath $oldKitApps -PathType Container)) {
                Get-ChildItem -LiteralPath $oldKitApps -Directory -Filter 'living-*' -ErrorAction SilentlyContinue |
                    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path (Join-Path $modsDir 'ViceLiving.asi')
        }
        'external-tool' {
            $toolDir = Join-Path (Join-Path $To 'workshop-packages') $Id
            New-Item -ItemType Directory -Force -Path $toolDir | Out-Null
            Expand-ZipSafe -ZipPath $dlPath -DestDir $toolDir
            if ($item.requiresViseOverlay) {
                Enable-ViseOverlayForHud -TargetRunnerDir $RunnerDir
            }
            Save-InstalledRecord -BaseDir $To -Kind 'mod' -Id $Id -Version $tag -Path $toolDir
            Write-Output "Extracted $($item.name) ($tag) into $toolDir (open folder to run its setup)"
        }
        default {
            throw "Unsupported installType: $($item.installType)"
        }
    }

    Write-Output "Installed $($item.name) ($tag)"
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
